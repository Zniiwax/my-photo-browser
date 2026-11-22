"""命令行入口：预览 -> 确认 -> 归档 -> 日志 / 撤销。"""

from __future__ import annotations

import argparse
import os
import sys
from collections import Counter
from datetime import date
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Set

from camera_organizer import __version__
from camera_organizer.media_types import (
    DATE_SOURCE_LABEL,
    KIND_LABEL,
    VARIANT_LABEL,
    MediaKind,
    PhotoVariant,
    parse_extension_list,
)
from camera_organizer.planner import (
    CONFLICT_MODES,
    LAYOUTS,
    CameraFilePlanner,
    OrganizeOptions,
    Plan,
)
from camera_organizer.runner import RunResult, execute_plan, kind_label, undo_report
from camera_organizer.selftest import run_selftest


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="organize.py",
        description="把相机导出的文件分开（照片 / 视频）并按拍摄日期归档。",
        epilog=(
            "例子：\n"
            "  python3 organize.py ~/Downloads/导出 -d ~/Pictures/归档            # 预演+确认后移动\n"
            "  python3 organize.py ~/Downloads/导出 -d ~/Pictures/归档 --dry-run  # 只看会怎么整理\n"
            "  python3 organize.py ~/Downloads/导出 -d ~/Pictures/归档 --copy -y  # 复制一份，不动原文件\n"
            "  python3 organize.py --undo ~/Pictures/归档/.整理日志/organize-20260101-120000.json\n"
        ),
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument("sources", nargs="*", help="来源文件夹或文件（可以给多个）")
    parser.add_argument("-d", "--dest", help="归档目标文件夹（会自动创建）")
    parser.add_argument("--copy", action="store_true", help="复制而不是移动（默认移动）")
    parser.add_argument("-n", "--dry-run", action="store_true", help="只预览，不改动任何文件")
    parser.add_argument("--layout", choices=LAYOUTS, default="day", help="日期层级：day=2023-01-01（默认）")
    parser.add_argument("--no-split", action="store_true", help="照片和视频放在一起，只按日期分")
    parser.add_argument(
        "--no-split-photos",
        action="store_true",
        help="照片不再细分 HIF / RAW / iPhone（默认会细分；同一天只有一种类型时不加这层）",
    )
    parser.add_argument("--keep-live-pairs", action="store_true", help="实况照片的 .MOV 跟同名照片放一起")
    parser.add_argument("--others", action="store_true", help="非照片/视频也归档到「其他」")
    parser.add_argument("--no-recursive", action="store_true", help="只处理来源的第一层文件")
    parser.add_argument(
        "--on-conflict",
        choices=CONFLICT_MODES,
        default="rename",
        help="目标已存在同名文件时：rename=加 _1（默认）| skip=跳过 | overwrite=覆盖",
    )
    parser.add_argument("--no-skip-same", action="store_true", help="不把「同名同大小」当作已归档")
    parser.add_argument("--photo-ext", help="追加照片扩展名，如 png,webp")
    parser.add_argument("--video-ext", help="追加视频扩展名，如 insv,lrv")
    parser.add_argument("--photo-dir", default="照片", help="照片子目录名（默认 照片）")
    parser.add_argument("--video-dir", default="视频", help="视频子目录名（默认 视频）")
    parser.add_argument("--others-dir", default="其他", help="其他子目录名（默认 其他）")
    parser.add_argument("--hif-dir", default="HIF", help="索尼压缩 RAW 的子目录名（默认 HIF）")
    parser.add_argument("--raw-dir", default="RAW", help="相机 RAW 的子目录名（默认 RAW）")
    parser.add_argument("--iphone-dir", default="iPhone", help="iPhone 照片的子目录名（默认 iPhone）")
    parser.add_argument(
        "--other-photo-dir", default="普通照片", help="其它照片的子目录名（默认 普通照片）"
    )
    parser.add_argument("--report", help="日志文件路径（默认写到目标的 .整理日志/ 下）")
    parser.add_argument("--prune-empty-dirs", action="store_true", help="移动后清掉来源里的空文件夹")
    parser.add_argument("-y", "--yes", action="store_true", help="不询问，直接执行")
    parser.add_argument("-q", "--quiet", action="store_true", help="少打印一些")
    parser.add_argument("--undo", metavar="REPORT", help="按日志撤销一次移动")
    parser.add_argument("--self-test", action="store_true", help="跑一次内置自检（不动你的文件）")
    parser.add_argument("--version", action="version", version="camera-organizer {}".format(__version__))
    return parser


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = build_parser()
    args = parser.parse_args(list(argv) if argv is not None else None)

    if args.self_test:
        return run_selftest()

    if args.undo:
        return _run_undo(Path(args.undo), args.yes or not sys.stdin.isatty())

    if not args.sources:
        parser.print_help()
        return 2
    if not args.dest:
        print("❌ 缺少 --dest（归档目标文件夹）。加 --help 看用法。", file=sys.stderr)
        return 2

    sources = [Path(source).expanduser() for source in args.sources]
    options = OrganizeOptions(
        dest=Path(args.dest).expanduser(),
        layout=args.layout,
        split=not args.no_split,
        split_photos=not args.no_split_photos,
        keep_live_pairs=args.keep_live_pairs,
        include_others=args.others,
        recursive=not args.no_recursive,
        on_conflict=args.on_conflict,
        skip_same_file=not args.no_skip_same,
        photo_dir=args.photo_dir,
        video_dir=args.video_dir,
        other_dir=args.others_dir,
        hif_dir=args.hif_dir,
        raw_dir=args.raw_dir,
        iphone_dir=args.iphone_dir,
        other_photo_dir=args.other_photo_dir,
        photo_ext=parse_extension_list(args.photo_ext, ()) or None,
        video_ext=parse_extension_list(args.video_ext, ()) or None,
    )

    mode = "copy" if args.copy else "move"
    planner = CameraFilePlanner()
    progress = None if (args.quiet or not sys.stdout.isatty()) else _make_progress()

    try:
        plan = planner.plan(sources, options, progress=progress)
    except ValueError as exc:
        print("❌ {}".format(exc), file=sys.stderr)
        return 2

    _clear_progress(progress)
    _print_plan(plan, mode, quiet=args.quiet)

    if not plan.entries:
        print("\n没有需要归档的文件。")
        return 0

    if args.dry_run:
        print("\n（这是预览，没有改动任何文件。去掉 --dry-run 才会真的执行。）")
        return 0

    if not args.yes:
        if not sys.stdin.isatty():
            print("\n❌ 非交互环境请加 -y / --yes 确认执行。", file=sys.stderr)
            return 2
        answer = input("\n确认执行？输入 y 回车继续，其他键取消：").strip().lower()
        if answer not in ("y", "yes"):
            print("已取消，没有改动任何文件。")
            return 3

    print("\n开始{}…".format("复制" if mode == "copy" else "移动"))
    result = execute_plan(
        plan,
        mode=mode,
        report_path=Path(args.report).expanduser() if args.report else None,
        progress=progress,
    )
    _clear_progress(progress)
    _print_result(result)

    if args.prune_empty_dirs and mode == "move":
        removed = _prune_empty_dirs(sources, plan.dest)
        if removed and not args.quiet:
            print("🧹 清掉了 {} 个空文件夹。".format(removed))

    return 1 if result.count("failed") else 0


# ------------------------------------------------------------------ 预览 / 结果

def _print_plan(plan: Plan, mode: str, quiet: bool = False) -> None:
    print("\n📋 归档预览（还没有改动任何文件）")
    for source in plan.sources:
        print("   来源：{}".format(source))
    print("   归档到：{}".format(plan.dest))
    print("   模式：{}".format("复制（保留原文件）" if mode == "copy" else "移动（原位置的文件会被搬走）"))
    print("   结构：{}".format(_structure_hint(plan)))

    counts = plan.kind_counts()
    print("")
    for kind in (MediaKind.PHOTO, MediaKind.VIDEO, MediaKind.SIDECAR, MediaKind.OTHER):
        number = counts.get(kind, 0)
        if number:
            print("   {}{} 个".format(pad_label(KIND_LABEL[kind]), number))
    print("   合计   {} 个文件 / {}".format(len(plan.entries), human_size(plan.total_size)))
    if plan.skipped:
        print("   跳过   {} 个（原因见下）".format(len(plan.skipped)))

    _print_variants(plan)

    if not quiet:
        _print_date_distribution(plan)
        _print_date_sources(plan)
        _print_examples(plan)
        _print_skip_reasons(plan)
        _print_errors(plan)


def _structure_hint(plan: Plan) -> str:
    options = plan.options
    sample = {"day": "2023-01-01", "month": "2023-01", "year": "2023", "flat": ""}
    date_part = sample.get(options.layout, "")
    if options.split:
        parts = [options.photo_dir, options.video_dir]
        if options.include_others:
            parts.append(options.other_dir)
        hint = " / ".join("{}/{}".format(part, date_part) if date_part else part for part in parts)
        if options.split_photos:
            hint += "（照片里同一天有多种类型时会多一层：{}）".format(
                " / ".join(
                    [options.hif_dir, options.raw_dir, options.iphone_dir, options.other_photo_dir]
                )
            )
        return hint
    return "{}/ 下直接按日期".format(options.dest.name)


def _print_variants(plan: Plan) -> None:
    """照片细分的分布：让用户一眼看到 HIF / RAW / iPhone 各有多少。"""
    if not plan.options.split_photos:
        return
    counter = Counter()  # type: ignore[var-annotated]
    for entry in plan.entries:
        if entry.kind is MediaKind.PHOTO and entry.variant is not None:
            counter[entry.variant] += 1
    if not counter:
        return
    print("")
    print("   照片分类：")
    for variant, number in counter.most_common():
        print("     {}{} 个".format(pad_label(VARIANT_LABEL.get(variant, variant), 10), number))
    # 哪些天要加那一层目录
    mixed = _mixed_photo_days(plan)
    if mixed:
        print("     同一天有多种类型、要多一层目录的：{} 天".format(len(mixed)))
        for day in mixed[:5]:
            kinds = sorted(
                VARIANT_LABEL.get(variant, variant) for variant in _variants_of_day(plan, day)
            )
            print("       {}   {}".format(day.isoformat(), " / ".join(kinds)))
        if len(mixed) > 5:
            print("       … 其余 {} 天同理".format(len(mixed) - 5))
    else:
        print("     没有哪一天混着多种类型 —— 目录结构跟以前一样，不多加那一层。")


def _variants_of_day(plan: Plan, day: date) -> Set[PhotoVariant]:
    return {
        entry.variant for entry in plan.entries
        if entry.kind is MediaKind.PHOTO and entry.variant is not None and entry.date == day
    }


def _mixed_photo_days(plan: Plan) -> List[date]:
    days: Dict[date, Set[PhotoVariant]] = {}
    for entry in plan.entries:
        if entry.kind is MediaKind.PHOTO and entry.variant is not None:
            days.setdefault(entry.date, set()).add(entry.variant)
    return sorted(day for day, variants in days.items() if len(variants) > 1)


def _print_date_distribution(plan: Plan) -> None:
    counter = plan.count_by("date")
    if not counter:
        return
    top = counter.most_common(10)
    print("\n   按日期分布（文件数最多的 10 天）：")
    for value, number in top:
        print("     {}   {:>5}".format(value.isoformat(), number))
    span = plan.date_span()
    if span and len(counter) > len(top):
        print("     … 共 {} 天，范围 {} ~ {}".format(len(counter), span[0].isoformat(), span[1].isoformat()))


def _print_date_sources(plan: Plan) -> None:
    counter = plan.count_by("date_source")
    if not counter:
        return
    parts = []
    for source, number in counter.most_common():
        parts.append("{} {}".format(DATE_SOURCE_LABEL.get(source, source), number))
    print("\n   日期来源：" + " | ".join(parts))
    filetime = counter.get("filetime", 0)
    if filetime:
        print("   ⚠️  有 {} 个文件没有拍摄时间，用的是文件时间，建议抽查。".format(filetime))


def _print_examples(plan: Plan, limit: int = 8) -> None:
    if not plan.entries:
        return
    print("\n   示例：")
    for entry in plan.entries[:limit]:
        relative = _relative_to(entry.target, plan.dest) if entry.target else entry.source.name
        extra = entry.note or DATE_SOURCE_LABEL.get(entry.date_source, entry.date_source)
        print("     {:<34} ->  {}".format(entry.source.name, relative))
        if entry.note:
            print("        （{}）".format(extra))
    if len(plan.entries) > limit:
        print("     … 其余 {} 个同理".format(len(plan.entries) - limit))


def _print_skip_reasons(plan: Plan) -> None:
    if not plan.skipped:
        return
    reasons = Counter()
    for entry in plan.skipped:
        reasons[entry.skip_reason or "未知原因"] += 1
    print("\n   跳过原因：")
    for reason, number in reasons.most_common(6):
        print("     {} 个 · {}".format(number, reason))
    if len(plan.skipped) > 6:
        print("     … 共 {} 个".format(len(plan.skipped)))


def _print_errors(plan: Plan) -> None:
    if not plan.errors:
        return
    print("\n   ⚠️  有 {} 条扫描警告（前 5 条）：".format(len(plan.errors)))
    for message in plan.errors[:5]:
        print("     {}".format(message))


def _print_result(result: RunResult) -> None:
    print("\n✅ 完成")
    print("   搬动：{} 个（{}）".format(result.count_action(result.mode), human_size(result.bytes_total)))
    for kind, number in sorted(result.by_kind().items()):
        print("     {}{}".format(pad_label(kind_label(kind)), number))
    if result.count("skipped"):
        print("   跳过：{} 个".format(result.count("skipped")))
    if result.count("failed"):
        print("   失败：{} 个".format(result.count("failed")))
        for item in result.results:
            if item.status == "failed":
                print("     {} —— {}".format(item.source, item.error))
    if result.report_path:
        print("\n   📝 日志：{}".format(result.report_path))
        print("   ↩️  撤销这次操作：")
        print('      python3 "{}" --undo "{}"'.format(_script_path(), result.report_path))


def _script_path() -> str:
    return str(Path(__file__).resolve().parents[1] / "organize.py")


# ------------------------------------------------------------------ 撤销 / 工具

def _run_undo(report: Path, assume_yes: bool) -> int:
    if not assume_yes and sys.stdin.isatty():
        answer = input("按日志把文件搬回原位置？输入 y 回车继续：").strip().lower()
        if answer not in ("y", "yes"):
            print("已取消。")
            return 3
    try:
        result = undo_report(report)
    except (FileNotFoundError, ValueError) as exc:
        print("❌ {}".format(exc), file=sys.stderr)
        return 2
    print("↩️  撤销完成：搬回 {} 个，跳过 {} 个，失败 {} 个".format(
        result["restored"], result["skipped"], result["failed"]
    ))
    for message in result["messages"][:20]:
        print("   · {}".format(message))
    return 1 if result["failed"] else 0


def _prune_empty_dirs(sources: Sequence[Path], dest: Path) -> int:
    removed = 0
    dest_key = os.path.normcase(str(dest))
    for source in sources:
        root = Path(source)
        if not root.is_dir():
            continue
        for current, _dirs, _files in os.walk(root, topdown=False):
            path = Path(current)
            if path == root or os.path.normcase(str(path)).startswith(dest_key):
                continue
            try:
                if not any(path.iterdir()):
                    path.rmdir()
                    removed += 1
            except OSError:
                continue
    return removed


def human_size(size: int) -> str:
    value = float(size)
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if value < 1024 or unit == "TB":
            return "{:.0f} {}".format(value, unit) if unit == "B" else "{:.1f} {}".format(value, unit)
        value /= 1024
    return "{} B".format(size)


def pad_label(text: str, width: int = 9) -> str:
    """中英文混排时按显示宽度补空格（一个汉字算两格）。"""
    display = sum(2 if ord(char) > 0x2E80 else 1 for char in text)
    return text + " " * max(1, width - display)


def _relative_to(path: Path, root: Path) -> str:
    """相对显示；跨盘符或路径风格不一致时退回绝对路径，绝不抛异常。"""
    try:
        return str(path.relative_to(root))
    except ValueError:
        try:
            return os.path.relpath(str(path), str(root))
        except ValueError:
            return str(path)


def _make_progress():
    state = {"last": 0}

    def callback(done: int, total: int, message: str) -> None:
        if done - state["last"] < 20 and done != total:
            return
        state["last"] = done
        sys.stdout.write("\r   处理中 {}/{}  {}".format(done, total, message[:40]).ljust(70))
        sys.stdout.flush()

    return callback


def _clear_progress(progress) -> None:
    if progress:
        sys.stdout.write("\r" + " " * 70 + "\r")
        sys.stdout.flush()


if __name__ == "__main__":  # pragma: no cover
    raise SystemExit(main())
