#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="HuixinPortHunter"
APP_DIR="$HOME/Applications/${APP_NAME}.app"

echo "1/4 准备应用目录..."
pkill -x "$APP_NAME" 2>/dev/null || true
sleep 0.3
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

echo "2/4 编译原生 Swift 应用 (零 Electron 依赖)..."
swiftc -O -swift-version 5 \
  -framework AppKit \
  -framework SwiftUI \
  -framework Combine \
  "$ROOT_DIR/src/HuixinPortHunter.swift" \
  -o "$APP_DIR/Contents/MacOS/${APP_NAME}"

if [ -f "$ROOT_DIR/assets/AppIcon.icns" ]; then
  cp "$ROOT_DIR/assets/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi

cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>汇芯进程猎手</string>
    <key>CFBundleExecutable</key>
    <string>HuixinPortHunter</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.huixin.port-hunter</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>汇芯进程猎手</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

echo "3/4 本地签名并刷新图标缓存..."
codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DIR" 2>/dev/null || true

echo "4/4 启动汇芯进程猎手..."
open "$APP_DIR"
echo "安装完成：$APP_DIR"
