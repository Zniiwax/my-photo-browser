"""拍摄 / 录制日期解析。

优先级（拿到合理日期即停止）：
1. 照片 EXIF：DateTimeOriginal -> DateTimeDigitized -> DateTime
2. 视频容器：MOV/MP4 的 mvhd 创建时间（UTC 转本机时区）-> moov 中的 ISO 时间串
3. 文件名：IMG_20230101_123456 / PXL_20230101_123456789 / 2023-01-01 / 2023.01.01
4. 文件时间：mtime 与创建时间取较早者（macOS 有 st_birthtime）

Pillow 是可选依赖：装了就优先读 EXIF，没装则跳过第 1 步，功能仍然可用。
"""

from __future__ import annotations

import re
import struct
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Dict, Optional, Tuple

from camera_organizer.media_types import MediaKind

try:  # Pillow 可选
    from PIL import ExifTags, Image  # type: ignore

    PILLOW_AVAILABLE = True
except Exception:  # pragma: no cover - 没装 Pillow 时走文件名 / 文件时间
    ExifTags = None  # type: ignore
    Image = None  # type: ignore
    PILLOW_AVAILABLE = False

try:  # HEIC/HEIF 解码（可选）
    import pillow_heif  # type: ignore

    pillow_heif.register_heif_opener()
except Exception:  # pragma: no cover
    pass

_EPOCH_1904 = datetime(1904, 1, 1, tzinfo=timezone.utc)
_MIN_YEAR = 1990
_MAX_YEAR = 2099

_EXIF_DATETIME_FORMATS = ("%Y:%m:%d %H:%M:%S", "%Y-%m-%d %H:%M:%S", "%Y:%m:%d %H:%M")
_EXIF_IFD_POINTER = 0x8769

_FILENAME_DATE = re.compile(
    r"(?<!\d)((?:19|20)\d{2})[-_.]?(0[1-9]|1[0-2])[-_.]?(0[1-9]|[12]\d|3[01])(?!\d)"
)
_FILENAME_TIME = re.compile(r"[-_.]?(\d{2})[-_.:]?(\d{2})[-_.:]?(\d{2})(?!\d)")
_ISO_DATETIME = re.compile(rb"((?:19|20)\d{2}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})")
_MAX_MOOV_SCAN = 8 * 1024 * 1024


@dataclass(frozen=True)
class DateInfo:
    """日期 + 来源，来源用于让用户核对（EXIF / 视频元数据 / 文件名 / 文件时间）。

    ``camera_make`` 是 EXIF 里的相机厂商（Apple / SONY / Canon…），
    用来判断这张照片是不是 iPhone 拍的；读不到就是 None。
    """

    date: date
    source: str
    detail: Optional[str] = None
    camera_make: Optional[str] = None


def resolve_date(path: Path, kind: MediaKind) -> DateInfo:
    if kind is MediaKind.PHOTO:
        found, make, opened = _photo_exif(path)
        if not opened:
            # Pillow 打不开相机 RAW（ARW / CR2 / NEF…），直接读它自己的 EXIF。
            found, make, _model = _read_raw_tiff_exif(path)
        if found is not None:
            return DateInfo(found.date(), "exif", found.isoformat(sep=" "), camera_make=make)

        found = _filename_datetime(path.name)
        if found is not None:
            return DateInfo(found.date(), "filename", found.isoformat(sep=" "), camera_make=make)

        found = _file_datetime(path)
        return DateInfo(found.date(), "filetime", found.isoformat(sep=" "), camera_make=make)

    if kind is MediaKind.VIDEO:
        found = _video_datetime(path)
        if found is not None:
            return DateInfo(found.date(), "video", found.isoformat(sep=" "))

    found = _filename_datetime(path.name)
    if found is not None:
        return DateInfo(found.date(), "filename", found.isoformat(sep=" "))

    found = _file_datetime(path)
    return DateInfo(found.date(), "filetime", found.isoformat(sep=" "))


# ---------------------------------------------------------------- 照片 EXIF

def _photo_exif(path: Path) -> Tuple[Optional[datetime], Optional[str], bool]:
    """读一张照片的 EXIF：返回 (拍摄时间, 相机厂商, 是不是成功打开了)。

    时间和厂商都可能读不到（文件损坏、格式不支持、压根没有 EXIF），
    这时退回文件名和文件时间判断日期。
    """
    if not PILLOW_AVAILABLE:
        return None, None, False
    try:
        with Image.open(path) as img:
            exif = img.getexif()
            if not exif:
                return None, None, True
            ifd0 = _named_tags(exif.items())
            sub = _named_tags(_safe_sub_ifd(exif).items())
    except Exception:  # 损坏图片 / 不支持的格式：降级到文件名与文件时间
        return None, None, False

    make = _clean_text(ifd0.get("Make"))

    for tag in ("DateTimeOriginal", "DateTimeDigitized", "DateTime"):
        parsed = _parse_exif_datetime(sub.get(tag)) or _parse_exif_datetime(ifd0.get(tag))
        if parsed is not None:
            return parsed, make, True
    return None, make, True


def _clean_text(value) -> Optional[str]:
    if value is None:
        return None
    if isinstance(value, bytes):
        value = value.decode("utf-8", errors="ignore")
    text = str(value).strip().strip("\x00")
    return text or None


# ---------------------------------------------------------------- 相机 RAW 的 EXIF

_TIFF_TYPE_SIZE = {1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 6: 1, 7: 1, 8: 2, 9: 4, 10: 8, 11: 4, 12: 8}

_TIFF_TAG_MAKE = 0x010F
_TIFF_TAG_MODEL = 0x0110
_TIFF_TAG_DATETIME = 0x0132
_TIFF_TAG_EXIF_IFD = 0x8769
_EXIF_TAG_DATETIME_ORIGINAL = 0x9003
_EXIF_TAG_DATETIME_DIGITIZED = 0x9004

_MAX_TIFF_ENTRIES = 4096


def _read_raw_tiff_exif(path: Path) -> Tuple[Optional[datetime], Optional[str], Optional[str]]:
    """直接读相机 RAW 里的 EXIF（Pillow 打不开它们时用）。

    相机 RAW（ARW / CR2 / NEF / RAF…）基本都是 TIFF 变体：开头是 TIFF 头，
    IFD0 里有 Make / Model / DateTime，Exif 子 IFD（0x8769 指向）里有 DateTimeOriginal。

    只取需要的几个标签，**不解码传感器数据** —— 很快，也不依赖任何第三方库。
    没有 Pillow 也能用，所以这一层永远开着。
    """
    try:
        with path.open("rb") as handle:
            header = handle.read(8)
            if len(header) < 8:
                return None, None, None
            if header[:2] == b"II":
                endian = "<"
            elif header[:2] == b"MM":
                endian = ">"
            else:
                return None, None, None
            if struct.unpack(endian + "H", header[2:4])[0] != 42:
                return None, None, None
            ifd_offset = struct.unpack(endian + "I", header[4:8])[0]
            ifd0 = _read_tiff_ifd(handle, endian, ifd_offset)
            if not ifd0:
                return None, None, None

            make = _clean_text(ifd0.get(_TIFF_TAG_MAKE))
            model = _clean_text(ifd0.get(_TIFF_TAG_MODEL))

            taken = None
            exif_offset = ifd0.get(_TIFF_TAG_EXIF_IFD)
            if isinstance(exif_offset, int):
                sub = _read_tiff_ifd(handle, endian, exif_offset)
                if sub:
                    for tag in (_EXIF_TAG_DATETIME_ORIGINAL, _EXIF_TAG_DATETIME_DIGITIZED):
                        taken = _parse_exif_datetime(sub.get(tag))
                        if taken is not None:
                            break
            if taken is None:
                taken = _parse_exif_datetime(ifd0.get(_TIFF_TAG_DATETIME))
            return taken, make, model
    except (OSError, struct.error, ValueError):
        return None, None, None


def _read_tiff_ifd(handle, endian: str, offset: int) -> Optional[Dict[int, object]]:
    """读一个 TIFF IFD，返回 {标签号: 值}。"""
    if offset <= 0:
        return None
    try:
        handle.seek(offset)
        count_data = handle.read(2)
        if len(count_data) < 2:
            return None
        count = struct.unpack(endian + "H", count_data)[0]
        if count > _MAX_TIFF_ENTRIES:  # 明显不对，放弃（坏文件不该把工具拖死）
            return None
        body = handle.read(count * 12)
        if len(body) < count * 12:
            return None

        tags: Dict[int, object] = {}
        for index in range(count):
            base = index * 12
            tag, ttype, tcount = struct.unpack(endian + "HHI", body[base:base + 8])
            size = _TIFF_TYPE_SIZE.get(ttype)
            if size is None:
                continue
            total = size * tcount
            if total <= 4:
                raw = body[base + 8:base + 8 + total]
            else:
                value_offset = struct.unpack(endian + "I", body[base + 8:base + 12])[0]
                try:
                    handle.seek(value_offset)
                    raw = handle.read(total)
                except OSError:
                    continue
                if len(raw) < total:
                    continue
            value = _tiff_value(ttype, raw, endian)
            if value is not None:
                tags[tag] = value
        return tags
    except (OSError, struct.error):
        return None


def _tiff_value(ttype: int, raw: bytes, endian: str):
    if ttype == 2:  # ASCII
        return raw.split(b"\x00")[0].decode("utf-8", errors="ignore")
    if ttype == 3:  # SHORT
        return struct.unpack(endian + "H", raw[:2])[0]
    if ttype == 4:  # LONG
        return struct.unpack(endian + "I", raw[:4])[0]
    if ttype == 1:  # BYTE
        return raw
    return None


# ---------------------------------------------------------------- 照片 EXIF

def _named_tags(items):
    tags = {}
    for key, value in items:
        name = ExifTags.TAGS.get(key, key) if ExifTags is not None else key
        tags[name] = value
    return tags


def _safe_sub_ifd(exif):
    try:
        return exif.get_ifd(_EXIF_IFD_POINTER)
    except Exception:
        return {}


def _parse_exif_datetime(value) -> Optional[datetime]:
    if not value:
        return None
    if isinstance(value, bytes):
        value = value.decode("utf-8", errors="ignore")
    text = str(value).strip().strip("\x00")
    if not text or text.startswith("0000"):
        return None
    for fmt in _EXIF_DATETIME_FORMATS:
        try:
            parsed = datetime.strptime(text, fmt)
        except ValueError:
            continue
        if _is_plausible(parsed):
            return parsed
    return None


# ---------------------------------------------------------------- 视频容器

def _video_datetime(path: Path) -> Optional[datetime]:
    try:
        with path.open("rb") as handle:
            creation = _mvhd_creation_time(handle)
            if creation is not None:
                return creation
            return _moov_iso_datetime(handle)
    except OSError:
        return None


def _iter_boxes(handle, start: int, end: int):
    """遍历 ISO BMFF（MP4/MOV）盒子，yield (类型, 负载起, 负载止)。"""
    position = start
    while position + 8 <= end:
        handle.seek(position)
        header = handle.read(8)
        if len(header) < 8:
            return
        size, box_type = struct.unpack(">I4s", header)
        header_size = 8
        if size == 1:
            extended = handle.read(8)
            if len(extended) < 8:
                return
            size = struct.unpack(">Q", extended)[0]
            header_size = 16
        elif size == 0:
            size = end - position
        if size < header_size or position + size > end:
            size = end - position  # 截断文件：把剩余区域当最后一个盒子，避免死循环
            if size < header_size:
                return
        yield box_type, position + header_size, position + size
        position += size


def _find_box(handle, start: int, end: int, wanted: bytes):
    for box_type, payload_start, payload_end in _iter_boxes(handle, start, end):
        if box_type == wanted:
            return payload_start, payload_end
    return None


def _mvhd_creation_time(handle) -> Optional[datetime]:
    handle.seek(0, 2)
    moov = _find_box(handle, 0, handle.tell(), b"moov")
    if moov is None:
        return None
    mvhd = _find_box(handle, moov[0], moov[1], b"mvhd")
    if mvhd is None:
        return None

    handle.seek(mvhd[0])
    head = handle.read(4)
    if len(head) < 4:
        return None
    version = head[0]
    width = 8 if version == 1 else 4
    raw = handle.read(width)
    if len(raw) < width:
        return None
    seconds = struct.unpack(">Q", raw)[0] if version == 1 else struct.unpack(">I", raw)[0]
    if seconds in (0, 0xFFFFFFFF, 0xFFFFFFFFFFFFFFFF):
        return None

    try:
        # mvhd 存 UTC，转本机时区才和"拍摄当天"一致（跨零点尤其重要）
        local = (_EPOCH_1904 + timedelta(seconds=seconds)).astimezone().replace(tzinfo=None)
    except (OverflowError, OSError, ValueError):
        return None
    return local if _is_plausible(local) else None


def _moov_iso_datetime(handle) -> Optional[datetime]:
    """兜底：部分相机把拍摄时间写在 moov 的 ©day 等字段里。"""
    handle.seek(0, 2)
    moov = _find_box(handle, 0, handle.tell(), b"moov")
    if moov is None:
        return None
    handle.seek(moov[0])
    blob = handle.read(min(moov[1] - moov[0], _MAX_MOOV_SCAN))
    match = _ISO_DATETIME.search(blob)
    if not match:
        return None
    try:
        parsed = datetime.strptime(match.group(1).decode("ascii"), "%Y-%m-%dT%H:%M:%S")
    except (UnicodeDecodeError, ValueError):
        return None
    return parsed if _is_plausible(parsed) else None


# ---------------------------------------------------------------- 文件名 / 文件时间

def _filename_datetime(name: str) -> Optional[datetime]:
    for match in _FILENAME_DATE.finditer(name):
        year, month, day = (int(part) for part in match.groups())
        time_parts = _filename_time(name[match.end():])
        try:
            candidate = datetime(year, month, day, *time_parts)
        except ValueError:
            continue
        if _is_plausible(candidate):
            return candidate
    return None


def _filename_time(tail: str) -> Tuple[int, int, int]:
    match = _FILENAME_TIME.match(tail[:20])
    if not match:
        return (0, 0, 0)
    hour, minute, second = (int(part) for part in match.groups())
    if hour > 23 or minute > 59 or second > 59:
        return (0, 0, 0)
    return (hour, minute, second)


def _file_datetime(path: Path) -> datetime:
    stat = path.stat()
    candidates = [datetime.fromtimestamp(stat.st_mtime)]
    birth = getattr(stat, "st_birthtime", None)  # macOS 才有
    if birth:
        candidates.append(datetime.fromtimestamp(birth))
    return min(candidates)


def _is_plausible(value: datetime) -> bool:
    return _MIN_YEAR <= value.year <= _MAX_YEAR
