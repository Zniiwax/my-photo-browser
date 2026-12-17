#!/bin/bash
# 构建 .app 包（SwiftUI 需要打包成 bundle 才能获得正常的窗口 / 菜单 / QuickLook 行为）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${1:-release}"
APP_NAME="PhotoBrowser"
DISPLAY_NAME="摄影文件夹浏览器"

echo "==> swift build -c $CONFIG"
swift build -c "$CONFIG" --product "$APP_NAME"
swift build -c "$CONFIG" --product photobrowser-mcp

BIN_PATH="$(swift build -c "$CONFIG" --show-bin-path)/$APP_NAME"
APP="$ROOT/Dist/$APP_NAME.app"

echo "==> 组装 $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_PATH" "$APP/Contents/MacOS/$APP_NAME"
cp "$(dirname "$BIN_PATH")/photobrowser-mcp" "$APP/Contents/MacOS/photobrowser-mcp"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"

# SPM 的资源包（相框字体等）要一并搬进 App，否则 Bundle.module 在打包后找不到
RESOURCE_BUNDLE="$(dirname "$BIN_PATH")/${APP_NAME}_PhotoBrowserCore.bundle"
if [ -d "$RESOURCE_BUNDLE" ]; then
    cp -R "$RESOURCE_BUNDLE" "$APP/Contents/Resources/"
    echo "==> 已包含资源包 $(basename "$RESOURCE_BUNDLE")"
else
    echo "==> 警告：没找到资源包 $RESOURCE_BUNDLE"
fi

if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
else
    echo "==> 提示：缺少 Resources/AppIcon.icns（可运行 swift Scripts/GenerateIcon.swift 生成）"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"
chmod +x "$APP/Contents/MacOS/$APP_NAME"

if command -v codesign >/dev/null 2>&1; then
    codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1 \
        && echo "==> 已做 ad-hoc 签名" \
        || echo "==> 跳过签名（不影响本机运行）"
fi

echo "==> 完成：$APP"
echo "运行：open \"$APP\"            （或把照片文件夹拖到 App 图标）"
echo "运行：open -a \"$APP\" --args /path/to/photos"
