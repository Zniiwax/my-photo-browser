"""文件类型判定：照片 / 视频 / 附属文件 / 其他。

只按扩展名判定（快、可预期），不解析内容。
要增删格式，直接改下面的默认清单，或用命令行 --photo-ext / --video-ext 追加。
"""

from __future__ import annotations

import re
from enum import Enum
from pathlib import Path
from typing import Optional


class MediaKind(str, Enum):
    PHOTO = "photo"
    VIDEO = "video"
    SIDECAR = "sidecar"
    OTHER = "other"


class PhotoVariant(str, Enum):
    """照片再细分：按「哪来的 / 什么格式」分。

    混在一起导出时，一眼就能看出哪张是相机 RAW、哪张是索尼的 HIF、哪张是 iPhone 拍的。
    """

    HIF = "hif"        # 索尼的压缩 RAW（.HIF）
    RAW = "raw"        # 相机 RAW
    IPHONE = "iphone"  # iPhone 拍的照片
    OTHER = "other"    # 其它照片（相机直出的 JPG 之类）


KIND_LABEL = {
    MediaKind.PHOTO: "照片",
    MediaKind.VIDEO: "视频",
    MediaKind.SIDECAR: "附属文件",
    MediaKind.OTHER: "其他",
}

VARIANT_LABEL = {
    PhotoVariant.HIF: "HIF",
    PhotoVariant.RAW: "RAW",
    PhotoVariant.IPHONE: "iPhone",
    PhotoVariant.OTHER: "普通照片",
}

DATE_SOURCE_LABEL = {
    "exif": "EXIF 拍摄时间",
    "video": "视频元数据",
    "filename": "文件名",
    "filetime": "文件时间",
}

DEFAULT_HIF_EXTENSIONS = (
    # 索尼的压缩 RAW：其实是 HEIF 容器，但扩展名是 .HIF，单独归一类
    "hif",
)

DEFAULT_RAW_EXTENSIONS = (
    # RAW（不解析内容，只负责归类）
    "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2",
    "raf", "rw2", "orf", "pef", "srw", "3fr", "erf", "mrw", "rwl",
    "x3f", "iiq", "raw", "bay", "cs1", "dc2", "dcr", "kdc", "r3d", "sti",
)

DEFAULT_PHOTO_EXTENSIONS = (
    # 常见出片格式
    "jpg", "jpeg", "jpe", "png", "heic", "heif", "webp",
    "bmp", "tif", "tiff", "gif",
) + DEFAULT_RAW_EXTENSIONS + DEFAULT_HIF_EXTENSIONS

DEFAULT_VIDEO_EXTENSIONS = (
    "mov", "mp4", "m4v", "qt", "avi", "mkv", "mts", "m2ts", "m2t",
    "mod", "tod", "mpg", "mpeg", "mpe", "3gp", "3g2", "wmv", "asf",
    "flv", "webm", "vob", "mxf",
    # 运动相机 / 全景相机
    "insv", "insp", "lrv", "braw",
)

DEFAULT_SIDECAR_EXTENSIONS = (
    "aae",   # iPhone 编辑记录
    "xmp",   # 编辑元数据
    "thm",   # GoPro / 相机缩略图
    "srt",   # 字幕 / 运动数据
)

_DUPLICATE_SUFFIX = re.compile(r"\s*\(\d+\)$")
_EDITED_STEM = re.compile(r"^(IMG|VID|DSC)_E(\d+)$", re.IGNORECASE)
# iPhone 的文件名：IMG_0001 / IMG_E0001（编辑过）/ IMG_20230915_101112（带日期）
_IPHONE_STEM = re.compile(
    r"^IMG[_-](?:E\d{4}|\d{4}|\d{8}(?:[_-]\d{6})?)$", re.IGNORECASE
)


def normalize_extension(path: Path) -> str:
    """小写、不带点的扩展名；没有扩展名时返回空串。"""
    return path.suffix[1:].lower() if path.suffix else ""


def parse_extension_list(raw: str | None, default: tuple[str, ...]) -> set[str]:
    """把 "mp4,mov mts" 这类命令行参数拼到默认清单上。"""
    extensions = {ext.lower().lstrip(".") for ext in default}
    if raw:
        for item in re.split(r"[\s,;]+", raw):
            cleaned = item.strip().lower().lstrip(".")
            if cleaned:
                extensions.add(cleaned)
    return extensions


def classify(path: Path, photo_ext: set[str], video_ext: set[str], sidecar_ext: set[str]) -> MediaKind:
    suffix = normalize_extension(path)
    if not suffix:
        return MediaKind.OTHER
    if suffix in photo_ext:
        return MediaKind.PHOTO
    if suffix in video_ext:
        return MediaKind.VIDEO
    if suffix in sidecar_ext:
        return MediaKind.SIDECAR
    return MediaKind.OTHER


def pair_key(path: Path) -> str:
    """配对键：让实况照片的 .MOV、iPhone 的 .AAE 能找到它的主角。

    - 去掉重复文件后缀："IMG_1234 (1).HEIC" -> "IMG_1234"
    - 归一化编辑版："IMG_E1234.HEIC" -> "IMG_1234"
    """
    stem = _DUPLICATE_SUFFIX.sub("", path.stem).strip()
    match = _EDITED_STEM.match(stem)
    if match:
        return "{}_{}".format(match.group(1).upper(), match.group(2))
    return stem.upper()


def classify_photo_variant(path: Path, camera_make: Optional[str] = None) -> PhotoVariant:
    """判断一张照片属于哪一类。

    判定顺序（先看格式，再看证据）：

    1. ``.hif`` → HIF（索尼的压缩 RAW）
    2. RAW 扩展名 → RAW
    3. 相机厂商是 Apple，或者文件名像 iPhone → iPhone
    4. 都不是 → 普通照片

    ``camera_make`` 来自 EXIF 的 Make 字段（要装了 Pillow 才读得到）。
    读不到时退回到文件名判断 —— iPhone 的 ``IMG_0001.HEIC`` 本身就很好认。
    """
    suffix = normalize_extension(path)
    if suffix in DEFAULT_HIF_EXTENSIONS:
        return PhotoVariant.HIF
    if suffix in DEFAULT_RAW_EXTENSIONS:
        return PhotoVariant.RAW
    if is_apple_make(camera_make) or looks_like_iphone_name(path):
        return PhotoVariant.IPHONE
    return PhotoVariant.OTHER


def is_apple_make(camera_make: Optional[str]) -> bool:
    """EXIF 里的 Make 是不是 Apple。"""
    if not camera_make:
        return False
    return str(camera_make).strip().strip("\x00").lower().startswith("apple")


def looks_like_iphone_name(path: Path) -> bool:
    """文件名像不像 iPhone 拍出来的。"""
    stem = _DUPLICATE_SUFFIX.sub("", path.stem).strip()
    return bool(_IPHONE_STEM.match(stem))
