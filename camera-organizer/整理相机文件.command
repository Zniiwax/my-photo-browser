#!/bin/bash
# 相机文件整理 —— 双击即可运行；也可以把导出的文件夹直接拖到这个文件图标上。
#
# 流程：问来源 -> 问归档位置 -> 问移动还是复制 -> 先预览 -> 确认后执行。

cd "$(dirname "$0")" || exit 1

pick_python() {
  local candidates=()
  [ -x "./.venv/bin/python" ] && candidates+=("./.venv/bin/python")
  # 旁边如果有现成的虚拟环境（例如装了 Pillow），借来用
  [ -x "../.venv/bin/python" ] && candidates+=("../.venv/bin/python")
  # Anaconda 的 base 环境通常自带 Pillow，能读照片 EXIF
  [ -x "/opt/anaconda3/bin/python3" ] && candidates+=("/opt/anaconda3/bin/python3")
  command -v python3 >/dev/null 2>&1 && candidates+=("$(command -v python3)")
  [ -x "/opt/homebrew/bin/python3" ] && candidates+=("/opt/homebrew/bin/python3")
  [ -x "/usr/bin/python3" ] && candidates+=("/usr/bin/python3")

  local fallback=""
  for py in "${candidates[@]}"; do
    "$py" -c "import sys" >/dev/null 2>&1 || continue
    [ -z "$fallback" ] && fallback="$py"
    # 优先挑装了 Pillow 的解释器（能读照片 EXIF 拍摄时间）
    if "$py" -c "import PIL" >/dev/null 2>&1; then
      echo "$py"
      return 0
    fi
  done
  [ -n "$fallback" ] && echo "$fallback" && return 0
  return 1
}

clean_path() {
  local value="$1"
  value="$(printf '%s' "$value" | sed -e "s/^'//" -e "s/'$//" -e 's/^"//' -e 's/"$//')"
  while [ "${value% }" != "$value" ]; do value="${value% }"; done
  printf '%s' "$value"
}

PY="$(pick_python)"
if [ -z "$PY" ]; then
  echo "❌ 没有找到 python3，请先安装 Python 3。"
  read -n 1 -s -r -p "按任意键关闭…"
  exit 1
fi

echo "======================================"
echo "  相机文件整理：照片 / 视频分开 + 按日期归档"
echo "  （照片还能按 HIF / RAW / iPhone 再分一层）"
echo "======================================"
echo "  使用解释器：$PY"
if "$PY" -c "import PIL" >/dev/null 2>&1; then
  echo "  照片 EXIF 拍摄时间：可读 ✅"
else
  echo "  照片 EXIF 拍摄时间：读不到 ⚠️（将用文件名 / 文件时间判断日期）"
  echo "  想要更准，在终端执行：$PY -m pip install pillow pillow-heif"
fi
echo ""

SOURCES=()
if [ "$#" -gt 0 ]; then
  for item in "$@"; do
    SOURCES+=("$(clean_path "$item")")
  done
else
  while true; do
    read -r -p "1) 把「导出的文件夹」拖到这里（或粘贴路径），回车： " INPUT
    INPUT="$(clean_path "$INPUT")"
    if [ -d "$INPUT" ] || [ -f "$INPUT" ]; then
      SOURCES+=("$INPUT")
      break
    fi
    echo "   ⚠️  这个路径不存在：$INPUT，再试一次。"
  done
fi

DEFAULT_DEST="$HOME/Pictures/相机归档"
echo ""
read -r -p "2) 归档到哪个文件夹？（直接回车 = $DEFAULT_DEST）： " DEST_INPUT
DEST_INPUT="$(clean_path "$DEST_INPUT")"
DEST="${DEST_INPUT:-$DEFAULT_DEST}"

echo ""
echo "3) 怎么处理原文件？"
echo "   [1] 移动（推荐：原位置的文件会被搬进归档，可一键撤销）"
echo "   [2] 复制（原文件保留，占双份空间）"
read -r -p "   选择 1 或 2（默认 1）： " MODE_INPUT

MODE_FLAG=""
case "$MODE_INPUT" in
  2|copy|复制) MODE_FLAG="--copy" ;;
  *) MODE_FLAG="" ;;
esac

echo ""
echo "4) 照片要不要按来源再分一层（HIF / RAW / iPhone）？"
echo "   [1] 分（推荐：同一天只有一种类型时不会多这层目录）"
echo "   [2] 不分（所有照片平铺在日期目录里）"
read -r -p "   选择 1 或 2（默认 1）： " SPLIT_INPUT

SPLIT_FLAG=""
case "$SPLIT_INPUT" in
  2|不分|不分) SPLIT_FLAG="--no-split-photos" ;;
  *) SPLIT_FLAG="" ;;
esac

echo ""
echo "--------------------------------------"
"$PY" organize.py "${SOURCES[@]}" --dest "$DEST" --dry-run --prune-empty-dirs $MODE_FLAG $SPLIT_FLAG
PREVIEW_STATUS=$?
if [ "$PREVIEW_STATUS" -ne 0 ]; then
  echo ""
  echo "❌ 预览失败（退出码 $PREVIEW_STATUS）。"
  read -n 1 -s -r -p "按任意键关闭…"
  exit "$PREVIEW_STATUS"
fi

echo ""
read -r -p "5) 确认执行吗？输入 y 回车开始，其他键取消： " CONFIRM
case "$CONFIRM" in
  y|Y|yes|YES) ;;
  *) echo "已取消，没有改动任何文件。"; read -n 1 -s -r -p "按任意键关闭…"; exit 0 ;;
esac

echo ""
"$PY" organize.py "${SOURCES[@]}" --dest "$DEST" --prune-empty-dirs -y $MODE_FLAG $SPLIT_FLAG
FINAL_STATUS=$?

echo ""
if [ "$FINAL_STATUS" -eq 0 ]; then
  echo "全部完成 ✅  在访达里打开归档文件夹看看："
  open "$DEST" 2>/dev/null || echo "（归档位置：$DEST）"
else
  echo "⚠️  有文件没处理成功，请看上面的输出。"
fi
read -n 1 -s -r -p "按任意键关闭…"
