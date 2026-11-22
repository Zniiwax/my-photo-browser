"""自带的一次性自检：造一批假文件 -> 归档 -> 核对结果。

用途：没有 pytest 也能验证工具是否正常（python3 organize.py --self-test）。
测试代码也复用这里的 build_sample_tree。
"""

from __future__ import annotations

import os
import shutil
import struct
import tempfile
from datetime import datetime
from pathlib import Path
from typing import List, Tuple

from camera_organizer.date_resolver import PILLOW_AVAILABLE
from camera_organizer.planner import CameraFilePlanner, OrganizeOptions
from camera_organizer.runner import execute_plan, undo_report

QUICKTIME_EPOCH = datetime(1904, 1, 1)


def quicktime_seconds(moment: datetime) -> int:
    """把 datetime 转成 QuickTime 时间戳（1904-01-01 起算的秒数）。"""
    return int((moment - QUICKTIME_EPOCH).total_seconds())


def make_mov_bytes(creation: datetime) -> bytes:
    """最小可解析的 MOV：ftyp + moov(mvhd)。"""
    def box(box_type: bytes, payload: bytes) -> bytes:
        return struct.pack(">I", len(payload) + 8) + box_type + payload

    mvhd_payload = (
        b"\x00\x00\x00\x00"
        + struct.pack(">II", quicktime_seconds(creation), 0)
        + struct.pack(">II", 1000, 0)
        + b"\x00\x01\x00\x00\x01\x00"
        + b"\x00" * 60
    )
    ftyp = box(b"ftyp", b"qt  \x00\x00\x02\x00qt  ")
    return ftyp + box(b"moov", box(b"mvhd", mvhd_payload))


def make_jpeg_with_exif(path: Path, taken: datetime, make: str = "SelfTestCam") -> bool:
    """写一张带 EXIF 拍摄时间的 JPEG；没装 Pillow 时返回 False。

    ``make`` 是相机厂商（EXIF 的 Make 字段），用来判断是不是 iPhone 拍的。
    """
    if not PILLOW_AVAILABLE:
        return False
    from PIL import Image

    image = Image.new("RGB", (48, 32), (90, 120, 160))
    exif = Image.Exif()
    exif[0x010F] = make          # Make
    exif[0x0110] = "SelfTestCam"  # Model
    exif[36867] = taken.strftime("%Y:%m:%d %H:%M:%S")
    image.save(path, exif=exif)
    return True


def build_sample_tree(root: Path) -> Path:
    """造一批覆盖各种情况的假导出文件。"""
    root.mkdir(parents=True, exist_ok=True)

    # 实况照片：同名的照片 + 视频 + iPhone 编辑记录（日期写在文件名里，不依赖 Pillow）
    (root / "IMG_20230504_101112.JPG").write_bytes(b"fake-jpeg")
    (root / "IMG_20230504_101112.MOV").write_bytes(make_mov_bytes(datetime(2023, 5, 4, 2, 11, 12)))
    (root / "IMG_20230504_101112.AAE").write_text("edit log", encoding="utf-8")

    # 同一天混着三种照片类型：iPhone / 索尼 HIF / 相机 RAW。
    # 只有这一天会多一层目录；2023-05-04 只有一种类型，不该多一层。
    (root / "IMG_20230915_101112.HEIC").write_bytes(b"fake-heic")
    (root / "DSC_20230915_101500.HIF").write_bytes(b"fake-hif")
    (root / "DSC_20230915_101600.ARW").write_bytes(b"fake-raw")

    # 带 EXIF 的照片：只有装了 Pillow 才会生成
    make_jpeg_with_exif(root / "IMG_0001.JPG", datetime(2023, 7, 8, 9, 10, 11))

    # 文件名带日期（相机直出常见）
    (root / "PXL_20230101_123456789.jpg").write_bytes(b"fake-jpeg")
    # 视频元数据
    (root / "GX010001.MP4").write_bytes(make_mov_bytes(datetime(2022, 12, 31, 15, 30, 0)))
    # 递归子目录
    nested = root / "子目录"
    nested.mkdir(exist_ok=True)
    (nested / "VID_20240229_120000.mov").write_bytes(make_mov_bytes(datetime(2024, 2, 29, 4, 0, 0)))
    # 损坏图片：只能靠文件时间
    broken = root / "broken.jpg"
    broken.write_bytes(b"not-an-image")
    stamp = datetime(2021, 6, 7, 8, 9, 10).timestamp()
    os.utime(broken, (stamp, stamp))
    # 非照片视频
    (root / "notes.txt").write_text("说明文件", encoding="utf-8")
    return root


def run_selftest(verbose: bool = True) -> int:
    """跑一遍完整流程，返回退出码（0 = 通过）。"""
    lines: List[str] = []
    ok = True

    def check(condition: bool, message: str) -> None:
        nonlocal ok
        lines.append("{} {}".format("✅" if condition else "❌", message))
        if not condition:
            ok = False

    workspace = Path(tempfile.mkdtemp(prefix="camera-organizer-selftest-"))
    try:
        source = build_sample_tree(workspace / "导出")
        dest = workspace / "归档"
        plan = CameraFilePlanner().plan([source], OrganizeOptions(dest=dest))

        lines.append(
            "Pillow：{}".format("已安装（会读 EXIF）" if PILLOW_AVAILABLE else "未安装（用文件名 / 文件时间）")
        )
        lines.append("计划：{} 个待归档，{} 个跳过".format(len(plan.entries), len(plan.skipped)))

        result = execute_plan(plan, mode="copy", report_path=workspace / "report.json")
        check(result.count("failed") == 0, "复制阶段没有失败")
        check((dest / "照片" / "2023-05-04" / "IMG_20230504_101112.JPG").exists(), "照片按日期归档")
        check((dest / "视频" / "2023-05-04" / "IMG_20230504_101112.MOV").exists(), "视频按容器时间归档")
        check((dest / "照片" / "2023-01-01" / "PXL_20230101_123456789.jpg").exists(), "文件名日期可用")
        check((dest / "视频" / "2022-12-31" / "GX010001.MP4").exists(), "视频元数据日期可用")
        check((dest / "视频" / "2024-02-29" / "VID_20240229_120000.mov").exists(), "子目录文件被一起整理")
        check((dest / "照片" / "2023-05-04" / "IMG_20230504_101112.AAE").exists(), "AAE 跟随同名照片")
        check((dest / "照片" / "2021-06-07" / "broken.jpg").exists(), "坏文件退回文件时间")
        check(not (dest / "其他").exists(), "未知类型默认留在原地")
        check((source / "notes.txt").exists(), "未知类型确实没被动")
        if PILLOW_AVAILABLE:
            check((dest / "照片" / "2023-07-08" / "IMG_0001.JPG").exists(), "照片按 EXIF 日期归档")

        # 同一天混着多种类型时，照片要多一层分类目录
        check(
            (dest / "照片" / "2023-09-15" / "iPhone" / "IMG_20230915_101112.HEIC").exists(),
            "同一天多种类型时，iPhone 照片单独一层",
        )
        check(
            (dest / "照片" / "2023-09-15" / "HIF" / "DSC_20230915_101500.HIF").exists(),
            "HIF 单独一层",
        )
        check(
            (dest / "照片" / "2023-09-15" / "RAW" / "DSC_20230915_101600.ARW").exists(),
            "RAW 单独一层",
        )
        # 同一天只有一种类型时，不该多一层
        check(
            (dest / "照片" / "2023-05-04" / "IMG_20230504_101112.JPG").exists(),
            "同一天只有一种类型时不多加一层目录",
        )
        check(
            not (dest / "照片" / "2023-05-04" / "iPhone").exists(),
            "只有一种类型时不生成空分类目录",
        )

        move_source = build_sample_tree(workspace / "导出2")
        move_dest = workspace / "归档2"
        move_plan = CameraFilePlanner().plan([move_source], OrganizeOptions(dest=move_dest))
        move_result = execute_plan(move_plan, mode="move")
        check(move_result.report_path is not None and move_result.report_path.exists(), "移动模式留下日志")
        check(not (move_source / "IMG_20230504_101112.JPG").exists(), "移动模式确实搬走了文件")
        undo = undo_report(move_result.report_path)
        check(undo["restored"] > 0, "撤销搬回了文件")
        check((move_source / "IMG_20230504_101112.JPG").exists(), "撤销后原文件回到原位")

        again = execute_plan(CameraFilePlanner().plan([source], OrganizeOptions(dest=dest)), mode="copy")
        check(again.count("failed") == 0, "重复运行没有报错")
        check(not list(dest.rglob("*_1.*")), "重复运行不会产生 _1 副本（同名同大小自动跳过）")
    finally:
        shutil.rmtree(workspace, ignore_errors=True)

    if verbose:
        for line in lines:
            print(line)
        print("")
        print("自检通过 ✅" if ok else "自检失败 ❌")
    return 0 if ok else 1


def sample_summary(root: Path) -> Tuple[int, int]:
    """给测试用：返回 (照片数, 视频数)。"""
    photos = [p for p in root.rglob("*") if p.suffix.lower() in (".jpg", ".jpeg", ".heic", ".png")]
    videos = [p for p in root.rglob("*") if p.suffix.lower() in (".mov", ".mp4", ".m4v")]
    return len(photos), len(videos)
