#!/usr/bin/env python3
"""相机文件整理工具 —— 命令行入口。

    python3 organize.py ~/Downloads/导出 -d ~/Pictures/归档
    python3 organize.py --self-test
    python3 organize.py --help
"""

from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from camera_organizer.cli import main  # noqa: E402

if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
