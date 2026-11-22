"""相机文件整理工具（独立版）。

与 AI 策展项目无关：只做「照片 / 视频分开 + 按拍摄日期归档」这件确定性的事。
"""

__version__ = "1.1.0"

from camera_organizer.date_resolver import DateInfo, resolve_date  # noqa: E402
from camera_organizer.media_types import (  # noqa: E402
    MediaKind,
    PhotoVariant,
    classify,
    classify_photo_variant,
)
from camera_organizer.planner import (  # noqa: E402
    CameraFilePlanner,
    OrganizeOptions,
    Plan,
    PlanEntry,
)
from camera_organizer.runner import RunResult, execute_plan, undo_report  # noqa: E402

__all__ = [
    "CameraFilePlanner",
    "DateInfo",
    "MediaKind",
    "OrganizeOptions",
    "PhotoVariant",
    "Plan",
    "PlanEntry",
    "RunResult",
    "classify",
    "classify_photo_variant",
    "execute_plan",
    "resolve_date",
    "undo_report",
]
