"""归档工具的行为测试：日期解析、分类、计划、执行、冲突、撤销。"""

from __future__ import annotations

import os
from datetime import date, datetime
from pathlib import Path

import pytest

from camera_organizer.date_resolver import PILLOW_AVAILABLE, resolve_date
from camera_organizer.media_types import MediaKind, pair_key, parse_extension_list
from camera_organizer.planner import CameraFilePlanner, OrganizeOptions
from camera_organizer.runner import execute_plan, undo_report
from camera_organizer.selftest import build_sample_tree, make_jpeg_with_exif, make_mov_bytes


def plan_for(source: Path, dest: Path, **kwargs):
    return CameraFilePlanner().plan([source], OrganizeOptions(dest=dest, **kwargs))


def targets(plan) -> dict:
    return {entry.source.name: entry.target for entry in plan.entries}


# ------------------------------------------------------------------ 日期解析

def test_video_date_from_container(tmp_path: Path) -> None:
    path = tmp_path / "GX010001.MP4"
    path.write_bytes(make_mov_bytes(datetime(2023, 5, 4, 2, 11, 12)))  # UTC -> 本地 +8
    info = resolve_date(path, MediaKind.VIDEO)
    assert info.source == "video"
    assert info.date == date(2023, 5, 4)


@pytest.mark.skipif(not PILLOW_AVAILABLE, reason="需要 Pillow 才能写 EXIF")
def test_photo_date_from_exif(tmp_path: Path) -> None:
    path = tmp_path / "IMG_0001.JPG"
    assert make_jpeg_with_exif(path, datetime(2022, 11, 12, 13, 14, 15))
    info = resolve_date(path, MediaKind.PHOTO)
    assert info.source == "exif"
    assert info.date == date(2022, 11, 12)


@pytest.mark.parametrize(
    "name,expected",
    [
        ("IMG_20230101_123456.jpg", date(2023, 1, 1)),
        ("PXL_20231224_235959999.jpg", date(2023, 12, 24)),
        ("VID_20240229_120000.mp4", date(2024, 2, 29)),
        ("2023-05-04 10.11.12.jpg", date(2023, 5, 4)),
        ("Screenshot 2021.07.08 at 09.10.11.png", date(2021, 7, 8)),
    ],
)
def test_filename_date_patterns(tmp_path: Path, name: str, expected: date) -> None:
    path = tmp_path / name
    path.write_bytes(b"fake")
    info = resolve_date(path, MediaKind.PHOTO)
    assert info.source == "filename"
    assert info.date == expected


def test_filename_without_date_falls_back_to_filetime(tmp_path: Path) -> None:
    path = tmp_path / "DSC_0001.JPG"
    path.write_bytes(b"fake")
    stamp = datetime(2019, 3, 4, 5, 6, 7).timestamp()
    os.utime(path, (stamp, stamp))
    info = resolve_date(path, MediaKind.PHOTO)
    assert info.source == "filetime"
    assert info.date == date(2019, 3, 4)


def test_broken_photo_does_not_raise(tmp_path: Path) -> None:
    path = tmp_path / "broken.jpg"
    path.write_bytes(b"not-an-image")
    info = resolve_date(path, MediaKind.PHOTO)
    assert info.date.year >= 1990


def test_invalid_filename_date_is_rejected(tmp_path: Path) -> None:
    path = tmp_path / "IMG_20991340_999999.jpg"  # 月份/日期非法
    path.write_bytes(b"fake")
    info = resolve_date(path, MediaKind.PHOTO)
    assert info.source == "filetime"


# ------------------------------------------------------------------ 分类与配对

def test_extension_classification() -> None:
    from camera_organizer.media_types import (
        DEFAULT_PHOTO_EXTENSIONS,
        DEFAULT_SIDECAR_EXTENSIONS,
        DEFAULT_VIDEO_EXTENSIONS,
        classify,
    )

    photo = set(DEFAULT_PHOTO_EXTENSIONS)
    video = set(DEFAULT_VIDEO_EXTENSIONS)
    sidecar = set(DEFAULT_SIDECAR_EXTENSIONS)
    assert classify(Path("a.HEIC"), photo, video, sidecar) is MediaKind.PHOTO
    assert classify(Path("a.CR3"), photo, video, sidecar) is MediaKind.PHOTO
    assert classify(Path("a.MOV"), photo, video, sidecar) is MediaKind.VIDEO
    assert classify(Path("a.insv"), photo, video, sidecar) is MediaKind.VIDEO
    assert classify(Path("a.AAE"), photo, video, sidecar) is MediaKind.SIDECAR
    assert classify(Path("a.txt"), photo, video, sidecar) is MediaKind.OTHER


def test_parse_extension_list_merges() -> None:
    assert "aaa" in parse_extension_list("aaa, bbb", ("jpg",))
    assert "jpg" in parse_extension_list(None, ("jpg",))


def test_pair_key_matches_edited_and_duplicate_names() -> None:
    assert pair_key(Path("IMG_1234.HEIC")) == pair_key(Path("IMG_1234.MOV"))
    assert pair_key(Path("IMG_E1234.HEIC")) == pair_key(Path("IMG_1234.MOV"))
    assert pair_key(Path("IMG_1234 (1).HEIC")) == pair_key(Path("IMG_1234.HEIC"))
    assert pair_key(Path("IMG_1234.MOV")) != pair_key(Path("IMG_5678.MOV"))


# ------------------------------------------------------------------ 照片细分

def test_photo_variant_by_extension() -> None:
    from camera_organizer.media_types import PhotoVariant, classify_photo_variant

    assert classify_photo_variant(Path("DSC00001.HIF")) is PhotoVariant.HIF
    assert classify_photo_variant(Path("DSC00001.ARW")) is PhotoVariant.RAW
    assert classify_photo_variant(Path("DSC00001.CR3")) is PhotoVariant.RAW
    assert classify_photo_variant(Path("DSC00001.NEF")) is PhotoVariant.RAW


def test_iphone_detected_by_file_name() -> None:
    from camera_organizer.media_types import PhotoVariant, classify_photo_variant

    assert classify_photo_variant(Path("IMG_0001.HEIC")) is PhotoVariant.IPHONE
    assert classify_photo_variant(Path("IMG_E0001.HEIC")) is PhotoVariant.IPHONE
    assert classify_photo_variant(Path("IMG_20230915_101112.HEIC")) is PhotoVariant.IPHONE
    assert classify_photo_variant(Path("IMG_0001 (1).HEIC")) is PhotoVariant.IPHONE
    # 相机直出的 JPG 不是 iPhone 拍的
    assert classify_photo_variant(Path("DSC00001.JPG")) is PhotoVariant.OTHER
    assert classify_photo_variant(Path("PXL_20230101_123456789.jpg")) is PhotoVariant.OTHER


def test_iphone_detected_by_exif_make() -> None:
    from camera_organizer.media_types import PhotoVariant, classify_photo_variant

    # 文件名看不出是 iPhone，但 EXIF 里写着 Apple
    assert classify_photo_variant(Path("weird_name.jpg"), camera_make="Apple") is PhotoVariant.IPHONE
    assert classify_photo_variant(Path("weird_name.jpg"), camera_make="SONY") is PhotoVariant.OTHER


@pytest.mark.skipif(not PILLOW_AVAILABLE, reason="需要 Pillow 才能写 EXIF")
def test_exif_make_is_read_from_photo(tmp_path: Path) -> None:
    path = tmp_path / "unknown_name.jpg"
    assert make_jpeg_with_exif(path, datetime(2023, 5, 4, 10, 11, 12), make="Apple")
    info = resolve_date(path, MediaKind.PHOTO)
    assert info.camera_make == "Apple"


def _build_tiff_exif(path: Path, make: str, model: str, taken: str) -> None:
    """造一个最小可解析的相机 RAW（TIFF 变体），带 EXIF 拍摄时间。

    相机 RAW 打不开 Pillow，但 EXIF 就在 TIFF 的 IFD 里 ——
    工具要能直接读出来。
    """
    import struct

    def ascii_entry(tag: int, text: str) -> bytes:
        return struct.pack("<HHI", tag, 2, len(text) + 1) + b"\x00\x00\x00\x00"

    make_b = make.encode("ascii") + b"\x00"
    model_b = model.encode("ascii") + b"\x00"
    date_b = taken.encode("ascii") + b"\x00"

    # 头部 8 字节 + IFD0(4 项 → 2 + 48 + 4) + Exif IFD(1 项 → 2 + 12 + 4) + 数据区
    ifd0_offset = 8
    ifd0_size = 2 + 4 * 12 + 4
    exif_offset = ifd0_offset + ifd0_size
    exif_size = 2 + 1 * 12 + 4
    data_offset = exif_offset + exif_size

    data = bytearray()
    offsets = {}

    def put(key: bytes) -> int:
        offset = data_offset + len(data)
        offsets[key] = offset
        data.extend(key)
        if len(key) % 4:
            data.extend(b"\x00" * (4 - len(key) % 4))
        return offset

    make_offset = put(make_b)
    model_offset = put(model_b)
    date_offset = put(date_b)

    ifd0 = struct.pack("<H", 4)
    ifd0 += struct.pack("<HHI", 0x010F, 2, len(make_b)) + struct.pack("<I", make_offset)
    ifd0 += struct.pack("<HHI", 0x0110, 2, len(model_b)) + struct.pack("<I", model_offset)
    ifd0 += struct.pack("<HHI", 0x0132, 2, len(date_b)) + struct.pack("<I", date_offset)
    ifd0 += struct.pack("<HHI", 0x8769, 4, 1) + struct.pack("<I", exif_offset)
    ifd0 += struct.pack("<I", 0)

    exif = struct.pack("<H", 1)
    exif += struct.pack("<HHI", 0x9003, 2, len(date_b)) + struct.pack("<I", date_offset)
    exif += struct.pack("<I", 0)

    blob = b"II" + struct.pack("<HI", 42, ifd0_offset) + ifd0 + exif + bytes(data)
    path.write_bytes(blob)


def test_camera_raw_exif_is_read_without_pillow(tmp_path: Path) -> None:
    """相机 RAW 的 EXIF 要读得到 —— 不然 RAW 会按「拷贝到电脑的那天」归档。"""
    path = tmp_path / "DSC00001.ARW"
    _build_tiff_exif(path, "SONY", "ILCE-6700", "2026:11:10 13:10:39")

    info = resolve_date(path, MediaKind.PHOTO)
    assert info.source == "exif"
    assert info.date == date(2026, 11, 10)
    assert info.camera_make == "SONY"


def test_broken_raw_does_not_raise(tmp_path: Path) -> None:
    path = tmp_path / "DSC00002.ARW"
    path.write_bytes(b"II\x2a\x00" + b"\xff" * 64)  # 像 TIFF 头，但后面是乱的
    info = resolve_date(path, MediaKind.PHOTO)
    assert info.date.year >= 1990


def test_mixed_day_splits_photos_by_variant(tmp_path: Path) -> None:
    source = tmp_path / "导出"
    source.mkdir()
    (source / "IMG_20230915_101112.HEIC").write_bytes(b"fake-heic")
    (source / "DSC_20230915_101500.HIF").write_bytes(b"fake-hif")
    (source / "DSC_20230915_101600.ARW").write_bytes(b"fake-raw")
    dest = tmp_path / "归档"

    mapping = targets(plan_for(source, dest))
    assert mapping["IMG_20230915_101112.HEIC"] == dest / "照片" / "2023-09-15" / "iPhone" / "IMG_20230915_101112.HEIC"
    assert mapping["DSC_20230915_101500.HIF"] == dest / "照片" / "2023-09-15" / "HIF" / "DSC_20230915_101500.HIF"
    assert mapping["DSC_20230915_101600.ARW"] == dest / "照片" / "2023-09-15" / "RAW" / "DSC_20230915_101600.ARW"


def test_single_type_day_gets_no_extra_folder(tmp_path: Path) -> None:
    source = tmp_path / "导出"
    source.mkdir()
    (source / "IMG_20230504_101112.HEIC").write_bytes(b"fake-heic")
    (source / "IMG_20230504_101113.HEIC").write_bytes(b"fake-heic")
    dest = tmp_path / "归档"

    mapping = targets(plan_for(source, dest))
    # 同一天只有一种类型 —— 不多加那一层
    assert mapping["IMG_20230504_101112.HEIC"] == dest / "照片" / "2023-05-04" / "IMG_20230504_101112.HEIC"
    assert not (dest / "照片" / "2023-05-04" / "iPhone").exists()


def test_split_photos_can_be_turned_off(tmp_path: Path) -> None:
    source = tmp_path / "导出"
    source.mkdir()
    (source / "IMG_20230915_101112.HEIC").write_bytes(b"fake-heic")
    (source / "DSC_20230915_101500.HIF").write_bytes(b"fake-hif")
    dest = tmp_path / "归档"

    mapping = targets(plan_for(source, dest, split_photos=False))
    assert mapping["IMG_20230915_101112.HEIC"] == dest / "照片" / "2023-09-15" / "IMG_20230915_101112.HEIC"
    assert mapping["DSC_20230915_101500.HIF"] == dest / "照片" / "2023-09-15" / "DSC_20230915_101500.HIF"


def test_videos_are_not_split_by_variant(tmp_path: Path) -> None:
    """视频不细分：iPhone 的 MOV 和相机的 MP4 放同一个视频目录。"""
    source = tmp_path / "导出"
    source.mkdir()
    (source / "IMG_20230915_101112.MOV").write_bytes(make_mov_bytes(datetime(2023, 9, 15, 2, 11, 12)))
    (source / "GX010001.MP4").write_bytes(make_mov_bytes(datetime(2023, 9, 15, 3, 0, 0)))
    dest = tmp_path / "归档"

    mapping = targets(plan_for(source, dest))
    assert mapping["IMG_20230915_101112.MOV"] == dest / "视频" / "2023-09-15" / "IMG_20230915_101112.MOV"
    assert mapping["GX010001.MP4"] == dest / "视频" / "2023-09-15" / "GX010001.MP4"


def test_live_pair_follows_photo_into_same_variant_folder(tmp_path: Path) -> None:
    """实况照片的 .MOV 要跟同名照片待在同一层（含分类目录）。"""
    source = tmp_path / "导出"
    source.mkdir()
    (source / "IMG_20230915_101112.HEIC").write_bytes(b"fake-heic")
    (source / "IMG_20230915_101112.MOV").write_bytes(make_mov_bytes(datetime(2023, 9, 15, 2, 11, 12)))
    (source / "DSC_20230915_101500.HIF").write_bytes(b"fake-hif")
    dest = tmp_path / "归档"

    mapping = targets(plan_for(source, dest, keep_live_pairs=True))
    assert mapping["IMG_20230915_101112.HEIC"] == dest / "照片" / "2023-09-15" / "iPhone" / "IMG_20230915_101112.HEIC"
    assert mapping["IMG_20230915_101112.MOV"] == dest / "照片" / "2023-09-15" / "iPhone" / "IMG_20230915_101112.MOV"


def test_variant_folder_names_are_configurable(tmp_path: Path) -> None:
    source = tmp_path / "导出"
    source.mkdir()
    (source / "IMG_20230915_101112.HEIC").write_bytes(b"fake-heic")
    (source / "DSC_20230915_101500.HIF").write_bytes(b"fake-hif")
    dest = tmp_path / "归档"

    mapping = targets(plan_for(source, dest, hif_dir="索尼", iphone_dir="手机"))
    assert mapping["DSC_20230915_101500.HIF"] == dest / "照片" / "2023-09-15" / "索尼" / "DSC_20230915_101500.HIF"
    assert mapping["IMG_20230915_101112.HEIC"] == dest / "照片" / "2023-09-15" / "手机" / "IMG_20230915_101112.HEIC"


def test_sidecar_follows_photo_into_variant_folder(tmp_path: Path) -> None:
    source = tmp_path / "导出"
    source.mkdir()
    (source / "IMG_20230915_101112.HEIC").write_bytes(b"fake-heic")
    (source / "IMG_20230915_101112.AAE").write_text("edit log", encoding="utf-8")
    (source / "DSC_20230915_101500.HIF").write_bytes(b"fake-hif")
    dest = tmp_path / "归档"

    mapping = targets(plan_for(source, dest))
    assert mapping["IMG_20230915_101112.AAE"] == dest / "照片" / "2023-09-15" / "iPhone" / "IMG_20230915_101112.AAE"


# ------------------------------------------------------------------ 归档计划

def test_default_layout_splits_photos_and_videos(tmp_path: Path) -> None:
    source = build_sample_tree(tmp_path / "导出")
    dest = tmp_path / "归档"
    plan = plan_for(source, dest, keep_live_pairs=False)
    mapping = targets(plan)

    assert mapping["IMG_20230504_101112.JPG"] == dest / "照片" / "2023-05-04" / "IMG_20230504_101112.JPG"
    assert mapping["IMG_20230504_101112.MOV"] == dest / "视频" / "2023-05-04" / "IMG_20230504_101112.MOV"
    assert mapping["PXL_20230101_123456789.jpg"] == dest / "照片" / "2023-01-01" / "PXL_20230101_123456789.jpg"
    assert mapping["VID_20240229_120000.mov"] == dest / "视频" / "2024-02-29" / "VID_20240229_120000.mov"


def test_month_and_year_layouts(tmp_path: Path) -> None:
    source = build_sample_tree(tmp_path / "导出")
    month_plan = plan_for(source, tmp_path / "m", layout="month")
    assert month_plan.entries[0].target.parent.name in ("2021-06", "2022-12", "2023-01", "2023-05", "2024-02")

    flat_plan = plan_for(source, tmp_path / "f", layout="flat")
    assert flat_plan.entries[0].target.parent.name == "照片"


def test_no_split_puts_everything_under_date(tmp_path: Path) -> None:
    source = build_sample_tree(tmp_path / "导出")
    dest = tmp_path / "归档"
    plan = plan_for(source, dest, split=False)
    assert (dest / "2023-05-04" / "IMG_20230504_101112.MOV") in [entry.target for entry in plan.entries]
    assert not any("视频" in str(entry.target) for entry in plan.entries)


def test_live_photo_pair_can_stay_together(tmp_path: Path) -> None:
    source = build_sample_tree(tmp_path / "导出")
    dest = tmp_path / "归档"
    plan = plan_for(source, dest, keep_live_pairs=True)
    entry = next(item for item in plan.entries if item.source.name == "IMG_20230504_101112.MOV")
    assert entry.target.parent == dest / "照片" / "2023-05-04"
    assert entry.note and "实况照片" in entry.note


def test_sidecar_follows_its_photo(tmp_path: Path) -> None:
    source = build_sample_tree(tmp_path / "导出")
    dest = tmp_path / "归档"
    plan = plan_for(source, dest)
    entry = next(item for item in plan.entries if item.source.name == "IMG_20230504_101112.AAE")
    assert entry.target == dest / "照片" / "2023-05-04" / "IMG_20230504_101112.AAE"


def test_orphan_sidecar_is_skipped(tmp_path: Path) -> None:
    source = tmp_path / "导出"
    source.mkdir()
    (source / "LONELY.AAE").write_text("x", encoding="utf-8")
    plan = plan_for(source, tmp_path / "归档")
    assert not plan.entries
    assert "没有找到同名" in plan.skipped[0].skip_reason


def test_unknown_type_skipped_unless_others(tmp_path: Path) -> None:
    source = build_sample_tree(tmp_path / "导出")
    dest = tmp_path / "归档"
    assert not any(entry.source.name == "notes.txt" for entry in plan_for(source, dest).entries)

    with_others = plan_for(source, dest, include_others=True)
    entry = next(item for item in with_others.entries if item.source.name == "notes.txt")
    assert entry.target.parent.parent.name == "其他"
    assert entry.target.parent.name.startswith("20")  # 其他文件也按日期分层


def test_empty_file_is_skipped(tmp_path: Path) -> None:
    source = tmp_path / "导出"
    source.mkdir()
    (source / "IMG_20230101_000000.jpg").touch()
    plan = plan_for(source, tmp_path / "归档")
    assert not plan.entries
    assert "文件为空" in plan.skipped[0].skip_reason


def test_dest_inside_source_is_not_rescanned(tmp_path: Path) -> None:
    source = build_sample_tree(tmp_path / "导出")
    dest = source / "归档"
    first = plan_for(source, dest)
    execute_plan(first, mode="copy")
    second = plan_for(source, dest)
    assert len(second.entries) == 0  # 归档目录里的副本不会再被整理一遍


def test_no_recursive_only_top_level(tmp_path: Path) -> None:
    source = build_sample_tree(tmp_path / "导出")
    plan = plan_for(source, tmp_path / "归档", recursive=False)
    assert not any(entry.source.name == "VID_20240229_120000.mov" for entry in plan.entries)


def test_plan_is_deterministic(tmp_path: Path) -> None:
    source = build_sample_tree(tmp_path / "导出")
    first = plan_for(source, tmp_path / "归档")
    second = plan_for(source, tmp_path / "归档")
    assert [entry.source for entry in first.entries] == [entry.source for entry in second.entries]


# ------------------------------------------------------------------ 执行

def test_move_mode_moves_and_leaves_report(tmp_path: Path) -> None:
    source = build_sample_tree(tmp_path / "导出")
    dest = tmp_path / "归档"
    plan = plan_for(source, dest)
    result = execute_plan(plan, mode="move")

    assert result.count("failed") == 0
    assert result.report_path.exists()
    assert not (source / "IMG_20230504_101112.JPG").exists()
    assert (dest / "照片" / "2023-05-04" / "IMG_20230504_101112.JPG").exists()
    assert (source / "notes.txt").exists()  # 未识别类型保持原样


def test_copy_mode_keeps_source(tmp_path: Path) -> None:
    source = build_sample_tree(tmp_path / "导出")
    dest = tmp_path / "归档"
    result = execute_plan(plan_for(source, dest), mode="copy")
    assert result.count("failed") == 0
    assert (source / "IMG_20230504_101112.JPG").exists()
    assert (dest / "照片" / "2023-05-04" / "IMG_20230504_101112.JPG").exists()


def test_dry_run_touches_nothing(tmp_path: Path) -> None:
    source = build_sample_tree(tmp_path / "导出")
    dest = tmp_path / "归档"
    result = execute_plan(plan_for(source, dest), mode="move", dry_run=True)
    assert result.count("failed") == 0
    assert result.report_path is None
    assert not dest.exists()
    assert (source / "IMG_20230504_101112.JPG").exists()


def test_conflict_rename_and_skip_and_overwrite(tmp_path: Path) -> None:
    source = tmp_path / "导出"
    source.mkdir()
    (source / "IMG_20230101_000000.jpg").write_bytes(b"aaaa")
    dest = tmp_path / "归档"

    first = plan_for(source, dest)
    execute_plan(first, mode="copy")

    # 同名不同大小 -> 默认改名
    (source / "IMG_20230101_000000.jpg").write_bytes(b"bbbbbb")
    renamed = plan_for(source, dest)
    assert renamed.entries[0].target.name == "IMG_20230101_000000_1.jpg"

    skipped = plan_for(source, dest, on_conflict="skip")
    assert not skipped.entries
    assert "目标已存在" in skipped.skipped[0].skip_reason

    overwritten = plan_for(source, dest, on_conflict="overwrite", skip_same_file=False)
    assert overwritten.entries[0].target.name == "IMG_20230101_000000.jpg"
    execute_plan(overwritten, mode="copy")
    assert (dest / "照片" / "2023-01-01" / "IMG_20230101_000000.jpg").stat().st_size == 6


def test_skip_same_file_is_idempotent(tmp_path: Path) -> None:
    source = tmp_path / "导出"
    source.mkdir()
    (source / "IMG_20230101_000000.jpg").write_bytes(b"same-bytes")
    dest = tmp_path / "归档"
    execute_plan(plan_for(source, dest), mode="copy")

    again = plan_for(source, dest)
    assert not again.entries
    assert "已归档" in again.skipped[0].skip_reason


def test_unknown_conflict_creates_multiple_suffixes(tmp_path: Path) -> None:
    source = tmp_path / "导出"
    source.mkdir()
    dest = tmp_path / "归档"
    for index, payload in enumerate((b"a", b"bb", b"ccc"), start=1):
        (source / "IMG_20230101_000000.jpg").write_bytes(payload)
        plan = plan_for(source, dest, skip_same_file=False)
        execute_plan(plan, mode="copy")
    names = sorted(item.name for item in (dest / "照片" / "2023-01-01").iterdir())
    assert names == [
        "IMG_20230101_000000.jpg",
        "IMG_20230101_000000_1.jpg",
        "IMG_20230101_000000_2.jpg",
    ]


def test_chinese_paths_and_names(tmp_path: Path) -> None:
    source = tmp_path / "导出 2023"
    source.mkdir()
    (source / "中文照片_20230101_101010.jpg").write_bytes(b"fake")
    dest = tmp_path / "我的归档"
    result = execute_plan(plan_for(source, dest), mode="move")
    assert result.count("failed") == 0
    assert (dest / "照片" / "2023-01-01" / "中文照片_20230101_101010.jpg").exists()


def test_multiple_sources_and_dedupe(tmp_path: Path) -> None:
    first = tmp_path / "导出A"
    first.mkdir()
    (first / "IMG_20230101_000000.jpg").write_bytes(b"a")
    plan = CameraFilePlanner().plan(
        [first, first], OrganizeOptions(dest=tmp_path / "归档")
    )
    assert len(plan.entries) == 1


def test_missing_source_is_reported(tmp_path: Path) -> None:
    plan = CameraFilePlanner().plan(
        [tmp_path / "不存在"], OrganizeOptions(dest=tmp_path / "归档")
    )
    assert plan.errors and "来源不存在" in plan.errors[0]


# ------------------------------------------------------------------ 撤销

def test_undo_restores_files_and_removes_empty_dirs(tmp_path: Path) -> None:
    source = build_sample_tree(tmp_path / "导出")
    dest = tmp_path / "归档"
    result = execute_plan(plan_for(source, dest), mode="move")
    undo = undo_report(result.report_path)

    assert undo["failed"] == 0
    assert undo["restored"] >= 6
    assert (source / "IMG_20230504_101112.JPG").exists()
    assert (source / "子目录" / "VID_20240229_120000.mov").exists()
    assert not (dest / "照片" / "2023-05-04").exists()


def test_undo_skips_when_original_is_back(tmp_path: Path) -> None:
    source = tmp_path / "导出"
    source.mkdir()
    (source / "IMG_20230101_000000.jpg").write_bytes(b"a")
    dest = tmp_path / "归档"
    result = execute_plan(plan_for(source, dest), mode="move")
    (source / "IMG_20230101_000000.jpg").write_bytes("新文件占位".encode("utf-8"))

    undo = undo_report(result.report_path)
    assert undo["restored"] == 0
    assert undo["skipped"] == 1
    assert "不覆盖" in undo["messages"][0]


def test_undo_ignores_copy_mode(tmp_path: Path) -> None:
    source = tmp_path / "导出"
    source.mkdir()
    (source / "IMG_20230101_000000.jpg").write_bytes(b"a")
    dest = tmp_path / "归档"
    result = execute_plan(plan_for(source, dest), mode="copy")
    undo = undo_report(result.report_path)
    assert undo["restored"] == 0
    assert any("复制模式" in message for message in undo["messages"])


def test_undo_missing_report_raises(tmp_path: Path) -> None:
    with pytest.raises(FileNotFoundError):
        undo_report(tmp_path / "nope.json")


# ------------------------------------------------------------------ 体验

def test_selftest_passes() -> None:
    from camera_organizer.selftest import run_selftest

    assert run_selftest(verbose=False) == 0


def test_plan_can_be_reported_as_dict(tmp_path: Path) -> None:
    source = build_sample_tree(tmp_path / "导出")
    plan = plan_for(source, tmp_path / "归档")
    counts = plan.kind_counts()
    assert counts[MediaKind.PHOTO] >= 2
    assert counts[MediaKind.VIDEO] >= 3
    assert plan.date_span() is not None


def test_runner_rejects_bad_mode(tmp_path: Path) -> None:
    source = tmp_path / "导出"
    source.mkdir()
    (source / "IMG_20230101_000000.jpg").write_bytes(b"a")
    plan = plan_for(source, tmp_path / "归档")
    with pytest.raises(ValueError):
        execute_plan(plan, mode="teleport")


def test_options_reject_bad_layout(tmp_path: Path) -> None:
    source = tmp_path / "导出"
    source.mkdir()
    with pytest.raises(ValueError):
        CameraFilePlanner().plan([source], OrganizeOptions(dest=tmp_path / "d", layout="hour"))


# ------------------------------------------------------------------ 相对路径

def test_relative_source_and_dest_are_normalized(tmp_path: Path, monkeypatch) -> None:
    """命令行里给相对路径时不能崩（曾经在预览算相对路径时抛 ValueError）。"""
    monkeypatch.chdir(tmp_path)
    build_sample_tree(Path("导出"))

    plan = CameraFilePlanner().plan([Path("导出")], OrganizeOptions(dest=Path("归档")))
    assert plan.dest.is_absolute()
    assert plan.dest == tmp_path / "归档"
    assert all(entry.target.is_absolute() for entry in plan.entries)
    assert all(str(entry.source).startswith(str(tmp_path)) for entry in plan.entries)
    assert all(str(entry.target).startswith(str(tmp_path)) for entry in plan.entries)


def test_relative_paths_still_exclude_dest_inside_source(tmp_path: Path, monkeypatch) -> None:
    monkeypatch.chdir(tmp_path)
    build_sample_tree(Path("导出"))
    plan = CameraFilePlanner().plan([Path("导出")], OrganizeOptions(dest=Path("导出/归档")))
    execute_plan(plan, mode="copy")
    again = CameraFilePlanner().plan([Path("导出")], OrganizeOptions(dest=Path("导出/归档")))
    assert not again.entries


def test_cli_dry_run_with_relative_paths(tmp_path: Path, monkeypatch, capsys) -> None:
    monkeypatch.chdir(tmp_path)
    build_sample_tree(Path("导出"))
    from camera_organizer.cli import main

    assert main(["导出", "-d", "归档", "--dry-run"]) == 0
    output = capsys.readouterr().out
    assert "归档预览" in output
    assert "示例：" in output
    assert "照片/" in output


def test_cli_relative_paths_execute_and_report(tmp_path: Path, monkeypatch, capsys) -> None:
    monkeypatch.chdir(tmp_path)
    build_sample_tree(Path("导出"))
    from camera_organizer.cli import main

    assert main(["导出", "-d", "归档", "--copy", "-y"]) == 0
    capsys.readouterr()
    assert (tmp_path / "归档" / "照片" / "2023-05-04" / "IMG_20230504_101112.JPG").exists()
    assert (tmp_path / "导出" / "IMG_20230504_101112.JPG").exists()
