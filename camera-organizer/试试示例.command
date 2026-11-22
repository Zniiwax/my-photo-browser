#!/bin/bash
# 拿「示例/导出」里的假文件演示一遍：复制模式，不会碰你任何真实照片。

cd "$(dirname "$0")" || exit 1

PY=./.venv/bin/python
[ -x "$PY" ] || PY="$(command -v python3 || true)"
[ -x "$PY" ] || PY=/usr/bin/python3

echo "======================================"
echo "  示例演示（假文件，复制模式，安全）"
echo "======================================"
"$PY" organize.py "示例/导出" -d "示例/归档结果" --copy -y --keep-live-pairs
STATUS=$?

echo ""
if [ "$STATUS" -eq 0 ]; then
  echo "打开结果文件夹看看（照片和视频已经按日期分好了）："
  open "示例/归档结果" 2>/dev/null || echo "结果在：$(pwd)/示例/归档结果"
else
  echo "⚠️  出错了，看上面的输出。"
fi
read -n 1 -s -r -p "按任意键关闭…"
