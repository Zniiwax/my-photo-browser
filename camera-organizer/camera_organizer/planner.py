"""归档计划：扫描 -> 分类 -> 定日期 -> 算出每个文件的目标路径。

计划阶段完全不改动磁盘（只读），所以 --dry-run 和执行前的预览都是同一套逻辑。
"""

from __future__ import annotations

import os
from collections import Counter
from dataclasses import dataclass, field, replace
from datetime import date
from pathlib import Path
from typing import Callable, Dict, Iterable, List, Optional, Sequence, Set, Tuple

from camera_organizer.date_resolver import DateInfo, resolve_date
from camera_organizer.media_types import (
    DEFAULT_PHOTO_EXTENSIONS,
    DEFAULT_SIDECAR_EXTENSIONS,
    DEFAULT_VIDEO_EXTENSIONS,
    MediaKind,
    PhotoVariant,
    classify,
    classify_photo_variant,
    pair_key,
)

LAYOUTS = ("day", "month", "year", "flat")
CONFLICT_MODES = ("rename", "skip", "overwrite")

_LAYOUT_FORMAT = {"day": "%Y-%m-%d", "month": "%Y-%m", "year": "%Y"}


@dataclass
class OrganizeOptions:
    """归档规则。所有字段都能从命令行覆盖。"""

    dest: Path
    layout: str = "day"
    split: bool = True
    split_photos: bool = True
    keep_live_pairs: bool = False
    include_others: bool = False
    recursive: bool = True
    on_conflict: str = "rename"
    skip_same_file: bool = True
    photo_dir: str = "照片"
    video_dir: str = "视频"
    other_dir: str = "其他"
    hif_dir: str = "HIF"
    raw_dir: str = "RAW"
    iphone_dir: str = "iPhone"
    other_photo_dir: str = "普通照片"
    report_dir: str = ".整理日志"
    photo_ext: Optional[Set[str]] = None
    video_ext: Optional[Set[str]] = None
    sidecar_ext: Optional[Set[str]] = None

    def resolved_extensions(self) -> Tuple[Set[str], Set[str], Set[str]]:
        return (
            self.photo_ext or set(DEFAULT_PHOTO_EXTENSIONS),
            self.video_ext or set(DEFAULT_VIDEO_EXTENSIONS),
            self.sidecar_ext or set(DEFAULT_SIDECAR_EXTENSIONS),
        )

    def validate(self) -> None:
        if self.layout not in LAYOUTS:
            raise ValueError("layout 只能是 {} 之一，收到 {!r}".format("/".join(LAYOUTS), self.layout))
        if self.on_conflict not in CONFLICT_MODES:
            raise ValueError(
                "on_conflict 只能是 {} 之一，收到 {!r}".format("/".join(CONFLICT_MODES), self.on_conflict)
            )


@dataclass
class PlanEntry:
    source: Path
    kind: MediaKind
    date: date
    date_source: str
    target: Optional[Path]
    status: str = "planned"          # planned | skipped
    skip_reason: Optional[str] = None
    note: Optional[str] = None
    date_detail: Optional[str] = None
    conflict: str = "new"            # new | renamed | overwrite | skip
    size: int = 0
    variant: Optional[PhotoVariant] = None   # 照片的子类（HIF / RAW / iPhone / 普通照片）


@dataclass
class Plan:
    entries: List[PlanEntry]
    skipped: List[PlanEntry]
    sources: List[Path]
    dest: Path
    options: OrganizeOptions
    errors: List[str] = field(default_factory=list)

    @property
    def total_size(self) -> int:
        return sum(entry.size for entry in self.entries)

    def kind_counts(self) -> "Counter":
        counter = Counter()  # type: ignore[var-annotated]
        for entry in self.entries:
            counter[entry.kind] += 1
        return counter

    def count_by(self, attribute: str) -> "Counter":
        counter = Counter()  # type: ignore[var-annotated]
        for entry in self.entries:
            counter[getattr(entry, attribute)] += 1
        return counter

    def date_span(self) -> Optional[Tuple[date, date]]:
        if not self.entries:
            return None
        dates = [entry.date for entry in self.entries]
        return min(dates), max(dates)


class CameraFilePlanner:
    """把一堆导出文件算成一份可执行的归档计划。"""

    def plan(
        self,
        sources: Sequence[Path],
        options: OrganizeOptions,
        progress: Optional[Callable[[int, int, str], None]] = None,
    ) -> Plan:
        options.validate()
        photo_ext, video_ext, sidecar_ext = options.resolved_extensions()
        dest = Path(os.path.abspath(str(Path(options.dest).expanduser())))
        # 统一成绝对路径：来源用相对路径传进来时，排除归档目录、算相对路径才靠谱
        options = replace(options, dest=dest)
        sources = [Path(os.path.abspath(str(Path(source).expanduser()))) for source in sources]
        errors: List[str] = []

        files = self._collect_files(sources, dest, options, errors)
        total = len(files)

        media_kinds: Dict[Path, MediaKind] = {}
        sidecar_files: List[Path] = []
        other_files: List[Path] = []
        for index, path in enumerate(files, start=1):
            kind = classify(path, photo_ext, video_ext, sidecar_ext)
            if kind is MediaKind.SIDECAR:
                sidecar_files.append(path)
            elif kind is MediaKind.PHOTO or kind is MediaKind.VIDEO:
                media_kinds[path] = kind
            else:
                other_files.append(path)
            if progress and index % 50 == 0:
                progress(index, total, "分类 {}".format(path.name))

        # 第一遍：先把每个媒体文件的日期和照片子类算出来。
        # 照片子类要「同一天横向比较」才能决定要不要多一层目录，所以得先全部算完。
        info_of: Dict[Path, DateInfo] = {}
        variant_of: Dict[Path, PhotoVariant] = {}
        for path in sorted(media_kinds, key=lambda item: str(item).lower()):
            kind = media_kinds[path]
            info = resolve_date(path, kind)
            info_of[path] = info
            if kind is MediaKind.PHOTO:
                variant_of[path] = classify_photo_variant(path, camera_make=info.camera_make)

        # 同一天的照片有几种类型 —— 只有一种就不用多一层目录（用户要的就是「同一天不区分」）。
        variants_by_date: Dict[date, Set[PhotoVariant]] = {}
        if options.split_photos:
            for path, kind in media_kinds.items():
                if kind is MediaKind.PHOTO:
                    variants_by_date.setdefault(info_of[path].date, set()).add(variant_of[path])

        # 实况照片的 .MOV 要跟同名照片待在一起，先把照片的信息按配对键备好。
        photo_master: Dict[str, Tuple[DateInfo, PhotoVariant]] = {}
        for path, kind in media_kinds.items():
            if kind is MediaKind.PHOTO:
                photo_master[pair_key(path)] = (info_of[path], variant_of[path])

        # 第二遍：定每个文件的目标目录。
        dir_of: Dict[Path, Path] = {}
        for path, kind in media_kinds.items():
            info = info_of[path]
            variant = variant_of.get(path)
            if options.keep_live_pairs and kind is MediaKind.VIDEO:
                master = photo_master.get(pair_key(path))
                if master is not None:
                    master_info, master_variant = master
                    dir_of[path] = self._target_dir(
                        MediaKind.PHOTO, master_variant, master_info, options, variants_by_date)
                    continue
            dir_of[path] = self._target_dir(kind, variant, info, options, variants_by_date)

        entries: List[PlanEntry] = []
        skipped: List[PlanEntry] = []
        used: Set[str] = set()

        photo_keys = set(photo_master)
        by_key: Dict[str, PlanEntry] = {}

        for path in sorted(media_kinds, key=lambda item: str(item).lower()):
            kind = media_kinds[path]
            entry = self._plan_media(
                path, kind, info_of[path], variant_of.get(path),
                dir_of[path], photo_keys, options, used, skipped)
            if entry is not None and entry.status == "planned":
                entries.append(entry)
                by_key.setdefault(pair_key(path), entry)
            elif entry is not None:
                skipped.append(entry)

        for path in sorted(sidecar_files, key=lambda item: str(item).lower()):
            self._plan_sidecar(path, by_key, options, used, entries, skipped)

        for path in sorted(other_files, key=lambda item: str(item).lower()):
            self._plan_other(path, options, used, entries, skipped)

        entries.sort(key=lambda item: (item.date, item.kind.value, str(item.target).lower()))
        return Plan(
            entries=entries,
            skipped=skipped,
            sources=[Path(source) for source in sources],
            dest=dest,
            options=options,
            errors=errors,
        )

    # ------------------------------------------------------------ 扫描

    def _collect_files(
        self,
        sources: Sequence[Path],
        dest: Path,
        options: OrganizeOptions,
        errors: List[str],
    ) -> List[Path]:
        collected: List[Path] = []
        seen: Set[str] = set()
        excluded = {os.path.normcase(str(dest))}

        for source in sources:
            root = Path(source).expanduser()
            if not root.exists():
                errors.append("来源不存在：{}".format(root))
                continue
            candidates = [root] if root.is_file() else self._walk(root, options.recursive, excluded, errors)
            for path in candidates:
                key = os.path.normcase(str(path.resolve()))
                if key in seen:
                    continue
                seen.add(key)
                collected.append(path)
        return collected

    def _walk(self, root: Path, recursive: bool, excluded: Set[str], errors: List[str]) -> List[Path]:
        found: List[Path] = []
        stack = [root]
        while stack:
            current = stack.pop()
            try:
                children = sorted(current.iterdir(), key=lambda item: item.name.lower())
            except OSError as exc:
                errors.append("无法读取目录 {}：{}".format(current, exc))
                continue
            for child in children:
                if child.name.startswith("."):
                    continue  # 隐藏文件 / .DS_Store / 隐藏归档目录
                try:
                    if child.is_dir():
                        if child.is_symlink():
                            continue  # 不跟随符号链接，避免循环
                        if os.path.normcase(str(child)) in excluded:
                            continue
                        if recursive:
                            stack.append(child)
                    elif child.is_file():
                        found.append(child)
                except OSError as exc:
                    errors.append("无法访问 {}：{}".format(child, exc))
        return found

    # ------------------------------------------------------------ 单个文件

    def _plan_media(
        self,
        path: Path,
        kind: MediaKind,
        info: DateInfo,
        variant: Optional[PhotoVariant],
        folder: Path,
        photo_keys: Set[str],
        options: OrganizeOptions,
        used: Set[str],
        skipped: List[PlanEntry],
    ) -> Optional[PlanEntry]:
        try:
            size = path.stat().st_size
        except OSError as exc:
            return self._skip(path, kind, info, "无法读取文件大小：{}".format(exc))

        if size == 0:
            return self._skip(path, kind, info, "文件为空（可能仍在写入），已跳过")

        note = None
        if (
            options.keep_live_pairs
            and kind is MediaKind.VIDEO
            and pair_key(path) in photo_keys
        ):
            note = "与同名照片配对（实况照片），放在一起"

        base = folder / path.name
        target, conflict, reason = self._resolve_target(path, base, used, options, size)
        if target is None:
            return self._skip(path, kind, info, reason or "冲突策略要求跳过")

        return PlanEntry(
            source=path,
            kind=kind,
            date=info.date,
            date_source=info.source,
            date_detail=info.detail,
            target=target,
            note=note,
            conflict=conflict,
            size=size,
            variant=variant,
        )

    def _plan_sidecar(
        self,
        path: Path,
        by_key: Dict[str, PlanEntry],
        options: OrganizeOptions,
        used: Set[str],
        entries: List[PlanEntry],
        skipped: List[PlanEntry],
    ) -> None:
        info = resolve_date(path, MediaKind.OTHER)
        try:
            size = path.stat().st_size
        except OSError as exc:
            skipped.append(self._skip(path, MediaKind.SIDECAR, info, "无法读取文件大小：{}".format(exc)))
            return

        master = by_key.get(pair_key(path))
        if master is None or master.target is None:
            if options.include_others:
                self._plan_other(path, options, used, entries, skipped)
            else:
                skipped.append(
                    self._skip(path, MediaKind.SIDECAR, info, "没有找到同名照片/视频，留在原地")
                )
            return

        base = master.target.parent / path.name
        target, conflict, reason = self._resolve_target(path, base, used, options, size)
        if target is None:
            skipped.append(self._skip(path, MediaKind.SIDECAR, info, reason or "冲突策略要求跳过"))
            return
        entries.append(
            PlanEntry(
                source=path,
                kind=MediaKind.SIDECAR,
                date=master.date,
                date_source=info.source,
                date_detail=info.detail,
                target=target,
                note="跟随 {}".format(master.source.name),
                conflict=conflict,
                size=size,
            )
        )

    def _plan_other(
        self,
        path: Path,
        options: OrganizeOptions,
        used: Set[str],
        entries: List[PlanEntry],
        skipped: List[PlanEntry],
    ) -> None:
        info = resolve_date(path, MediaKind.OTHER)
        try:
            size = path.stat().st_size
        except OSError as exc:
            skipped.append(self._skip(path, MediaKind.OTHER, info, "无法读取文件大小：{}".format(exc)))
            return

        if not options.include_others:
            skipped.append(
                self._skip(path, MediaKind.OTHER, info, "不是照片/视频（加 --others 可一并归档）")
            )
            return

        base = options.dest / options.other_dir / self._date_dir(info.date, options.layout) / path.name
        target, conflict, reason = self._resolve_target(path, base, used, options, size)
        if target is None:
            skipped.append(self._skip(path, MediaKind.OTHER, info, reason or "冲突策略要求跳过"))
            return
        entries.append(
            PlanEntry(
                source=path,
                kind=MediaKind.OTHER,
                date=info.date,
                date_source=info.source,
                date_detail=info.detail,
                target=target,
                conflict=conflict,
                size=size,
            )
        )

    # ------------------------------------------------------------ 目标路径

    def _target_dir(
        self,
        kind: MediaKind,
        variant: Optional[PhotoVariant],
        info: DateInfo,
        options: OrganizeOptions,
        variants_by_date: Dict[date, Set[PhotoVariant]],
    ) -> Path:
        """算出这个文件该待的目录。

        结构是「照片 / 视频 → 日期 → [照片子类]」：

        - 照片子类这一层**只在当天有不止一种类型时**才加 ——
          一天里只有一种类型时，多一层目录纯属添乱（用户要的就是「同一天不区分」）。
        - 子类目录必须**在日期之后**：要不要加这一层，本来就是「按天」决定的。
        """
        parts: List[str] = []
        if options.split:
            parts.append(options.video_dir if kind is MediaKind.VIDEO else options.photo_dir)
        date_part = self._date_dir(info.date, options.layout)
        if date_part:
            parts.append(date_part)
        if (
            kind is MediaKind.PHOTO
            and options.split_photos
            and variant is not None
            and len(variants_by_date.get(info.date, set())) > 1
        ):
            parts.append(self._variant_dir(variant, options))
        return options.dest.joinpath(*parts)

    @staticmethod
    def _variant_dir(variant: PhotoVariant, options: OrganizeOptions) -> str:
        return {
            PhotoVariant.HIF: options.hif_dir,
            PhotoVariant.RAW: options.raw_dir,
            PhotoVariant.IPHONE: options.iphone_dir,
            PhotoVariant.OTHER: options.other_photo_dir,
        }[variant]

    @staticmethod
    def _date_dir(value: date, layout: str) -> str:
        fmt = _LAYOUT_FORMAT.get(layout)
        return value.strftime(fmt) if fmt else ""

    @staticmethod
    def _resolve_target(
        source: Path,
        base: Path,
        used: Set[str],
        options: OrganizeOptions,
        size: int,
    ) -> Tuple[Optional[Path], str, Optional[str]]:
        key = os.path.normcase(str(base))
        claimed = key in used
        exists = base.exists()
        if not claimed and not exists:
            used.add(key)
            return base, "new", None

        if options.skip_same_file and exists and base.is_file():
            try:
                if base.stat().st_size == size:
                    return None, "skip", "目标已有同名同大小文件，视为已归档"
            except OSError:
                pass

        if options.on_conflict == "skip":
            return None, "skip", "目标已存在：{}".format(base.name)
        if options.on_conflict == "overwrite":
            used.add(key)
            return base, "overwrite", None

        for index in range(1, 10000):
            candidate = base.with_name("{}_{}{}".format(base.stem, index, base.suffix))
            candidate_key = os.path.normcase(str(candidate))
            if candidate_key not in used and not candidate.exists():
                used.add(candidate_key)
                return candidate, "renamed", None
        return None, "skip", "同名文件过多，已跳过"

    @staticmethod
    def _skip(path: Path, kind: MediaKind, info, reason: str) -> PlanEntry:
        return PlanEntry(
            source=path,
            kind=kind,
            date=info.date,
            date_source=info.source,
            date_detail=info.detail,
            target=None,
            status="skipped",
            skip_reason=reason,
        )
