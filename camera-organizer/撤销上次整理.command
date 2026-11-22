#!/bin/bash
# 撤销一次「移动」模式的整理：把文件搬回原位置。
# 只对移动有效；复制模式不会删除归档里的文件。

cd "$(dirname "$0")" || exit 1

PY=./.venv/bin/python
[ -x "$PY" ] || PY="$(command -v python3 || true)"
[ -x "$PY" ] || PY=/usr/bin/python3

echo "======================================"
echo "  撤销上次整理（按日志把文件搬回原位）"
echo "======================================"
echo ""
read -r -p "归档文件夹（拖进来或粘贴路径）： " DEST
DEST="$(printf '%s' "$DEST" | sed -e "s/^'//" -e "s/'$//" -e 's/^"//' -e 's/"$//')"
while [ "${DEST% }" != "$DEST" ]; do DEST="${DEST% }"; done

REPORT_DIR="$DEST/.整理日志"
if [ ! -d "$REPORT_DIR" ]; then
  echo "❌ 在 $DEST 里没找到 .整理日志 目录。"
  read -n 1 -s -r -p "按任意键关闭…"
  exit 1
fi

REPORT="$(ls -1t "$REPORT_DIR"/*.json 2>/dev/null | head -n 1)"
if [ -z "$REPORT" ]; then
  echo "❌ $REPORT_DIR 里没有日志文件。"
  read -n 1 -s -r -p "按任意键关闭…"
  exit 1
fi

echo ""
echo "将使用最新日志：$REPORT"
read -r -p "确认撤销？输入 y 回车继续： " CONFIRM
case "$CONFIRM" in
  y|Y|yes|YES) ;;
  *) echo "已取消。"; read -n 1 -s -r -p "按任意键关闭…"; exit 0 ;;
esac

"$PY" organize.py --undo "$REPORT" -y
read -n 1 -s -r -p "按任意键关闭…"
