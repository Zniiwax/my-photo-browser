"""执行归档计划，并留下可撤销的日志。"""

from __future__ import annotations

import json
import shutil
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path
from typing import Callable, Dict, List, Optional

from camera_organizer import __version__
from camera_organizer.media_types import MediaKind, KIND_LABEL
from camera_organizer.planner import Plan, PlanEntry

ProgressCallback = Callable[[int, int, str], None]


@dataclass
class EntryResult:
    source: str
    target: Optional[str]
    kind: str
    date: str
    date_source: str
    action: str          # move | copy | skip
    status: str          # ok | dry-run | skipped | failed
    note: Optional[str] = None
    error: Optional[str] = None
    size: int = 0
    variant: Optional[str] = None

    def as_dict(self) -> Dict[str, object]:
        return {
            "source": self.source,
            "target": self.target,
            "kind": self.kind,
            "date": self.date,
            "date_source": self.date_source,
            "action": self.action,
            "status": self.status,
            "note": self.note,
            "error": self.error,
            "size": self.size,
            "variant": self.variant,
        }


@dataclass
class RunResult:
    mode: str
    dry_run: bool
    dest: Path
    report_path: Optional[Path]
    results: List[EntryResult] = field(default_factory=list)

    def count(self, status: str) -> int:
        return sum(1 for item in self.results if item.status == status)

    def count_action(self, action: str) -> int:
        return sum(1 for item in self.results if item.action == action and item.status in ("ok", "dry-run"))

    @property
    def bytes_total(self) -> int:
        return sum(item.size for item in self.results if item.status in ("ok", "dry-run"))

    def by_kind(self) -> Dict[str, int]:
        counts: Dict[str, int] = {}
        for item in self.results:
            if item.status in ("ok", "dry-run") and item.kind in ("photo", "video"):
                counts[item.kind] = counts.get(item.kind, 0) + 1
        return counts


def execute_plan(
    plan: Plan,
    mode: str = "move",
    dry_run: bool = False,
    report_path: Optional[Path] = None,
    write_report: bool = True,
    progress: Optional[ProgressCallback] = None,
) -> RunResult:
    """按计划搬运文件；dry_run 时只返回结果、不碰磁盘。"""
    if mode not in ("move", "copy"):
        raise ValueError("mode 只能是 move 或 copy，收到 {!r}".format(mode))

    entries = list(plan.entries)
    total = len(entries)
    results: List[EntryResult] = []

    for index, entry in enumerate(entries, start=1):
        result = _run_entry(entry, mode, dry_run)
        results.append(result)
        if progress:
            progress(index, total, "{} {}".format(mode, entry.source.name))

    for entry in plan.skipped:
        results.append(
            EntryResult(
                source=str(entry.source),
                target=None,
                kind=entry.kind.value,
                date=entry.date.isoformat(),
                date_source=entry.date_source,
                action="skip",
                status="skipped",
                note=entry.skip_reason,
                size=entry.size,
            )
        )

    run_result = RunResult(mode=mode, dry_run=dry_run, dest=plan.dest, report_path=None, results=results)
    if write_report and not dry_run:
        run_result.report_path = _write_report(plan, run_result, report_path)
    return run_result


def _run_entry(entry: PlanEntry, mode: str, dry_run: bool) -> EntryResult:
    target = entry.target
    base = EntryResult(
        source=str(entry.source),
        target=str(target) if target else None,
        kind=entry.kind.value,
        date=entry.date.isoformat(),
        date_source=entry.date_source,
        action=mode,
        status="dry-run" if dry_run else "ok",
        note=entry.note,
        size=entry.size,
        variant=entry.variant.value if entry.variant is not None else None,
    )
    if target is None:
        base.action = "skip"
        base.status = "skipped"
        base.note = entry.skip_reason
        return base
    if dry_run:
        return base

    try:
        target.parent.mkdir(parents=True, exist_ok=True)
        if mode == "move":
            shutil.move(str(entry.source), str(target))
        else:
            shutil.copy2(str(entry.source), str(target))
    except (OSError, shutil.Error) as exc:
        base.status = "failed"
        base.error = "{}: {}".format(type(exc).__name__, exc)
    return base


def _report_file(plan: Plan, report_path: Optional[Path]) -> Path:
    if report_path:
        return Path(report_path).expanduser()
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    return plan.dest / plan.options.report_dir / "organize-{}.json".format(stamp)


def _write_report(plan: Plan, run_result: RunResult, report_path: Optional[Path]) -> Path:
    target = _report_file(plan, report_path)
    target.parent.mkdir(parents=True, exist_ok=True)
    payload = {
        "tool": "camera-organizer",
        "version": __version__,
        "created_at": datetime.now().isoformat(timespec="seconds"),
        "mode": run_result.mode,
        "dest": str(plan.dest),
        "sources": [str(source) for source in plan.sources],
        "layout": plan.options.layout,
        "split": plan.options.split,
        "split_photos": plan.options.split_photos,
        "stats": {
            "moved": run_result.count_action("move"),
            "copied": run_result.count_action("copy"),
            "skipped": run_result.count("skipped"),
            "failed": run_result.count("failed"),
            "bytes": run_result.bytes_total,
        },
        "entries": [item.as_dict() for item in run_result.results],
        "errors": plan.errors,
    }
    with target.open("w", encoding="utf-8") as handle:
        json.dump(payload, handle, ensure_ascii=False, indent=2)
    return target


def undo_report(
    report_path: Path,
    dry_run: bool = False,
    progress: Optional[ProgressCallback] = None,
) -> Dict[str, object]:
    """按日志把 move 过的文件搬回原位置（copy 模式无法撤销，只能手动删除）。"""
    path = Path(report_path).expanduser()
    if not path.exists():
        raise FileNotFoundError("找不到日志文件：{}".format(path))
    with path.open("r", encoding="utf-8") as handle:
        payload = json.load(handle)

    entries = [item for item in payload.get("entries", []) if item.get("action") == "move"]
    restorable = [item for item in entries if item.get("status") == "ok"]
    messages: List[str] = []
    restored = 0
    skipped = 0
    failed = 0

    for index, item in enumerate(reversed(restorable), start=1):
        source = Path(item["source"])
        target = Path(item["target"]) if item.get("target") else None
        if target is None or not target.exists():
            skipped += 1
            messages.append("目标已不存在，跳过：{}".format(item.get("target")))
            continue
        if source.exists():
            skipped += 1
            messages.append("原位置已有同名文件，跳过（不覆盖）：{}".format(source))
            continue
        if dry_run:
            restored += 1
            if progress:
                progress(index, len(restorable), "撤销 {}".format(target.name))
            continue
        try:
            source.parent.mkdir(parents=True, exist_ok=True)
            shutil.move(str(target), str(source))
            restored += 1
            _prune_empty_parents(target.parent, Path(payload.get("dest", target.parent)))
        except (OSError, shutil.Error) as exc:
            failed += 1
            messages.append("撤销失败 {}：{}".format(target, exc))
        if progress:
            progress(index, len(restorable), "撤销 {}".format(target.name))

    copy_left = sum(1 for item in payload.get("entries", []) if item.get("action") == "copy")
    if copy_left:
        messages.append("本次是复制模式，{} 个文件仍在归档目录里，如需还原请手动删除。".format(copy_left))

    return {
        "report": str(path),
        "dry_run": dry_run,
        "restorable": len(restorable),
        "restored": restored,
        "skipped": skipped,
        "failed": failed,
        "messages": messages,
    }


def _prune_empty_parents(start: Path, stop_at: Path) -> None:
    """搬走文件后顺手删掉空目录（只删空目录，且不越过归档根目录）。"""
    stop = stop_at.resolve()
    current = start
    while True:
        try:
            if current.resolve() == stop or not current.is_dir():
                return
            if any(current.iterdir()):
                return
            current.rmdir()
        except OSError:
            return
        current = current.parent


def kind_label(kind: str) -> str:
    try:
        return KIND_LABEL[MediaKind(kind)]
    except (ValueError, KeyError):
        return kind
