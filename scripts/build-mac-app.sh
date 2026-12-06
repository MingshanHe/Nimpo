#!/bin/bash
# 打包 Mac 版：build/Nimpo.app（本机 ad-hoc 签名，不需要 Apple 开发者账号）。
# 用法：scripts/build-mac-app.sh            # release
#       CONFIG=debug scripts/build-mac-app.sh
# 可选：NIMPO_SUPABASE_URL、NIMPO_SUPABASE_ANON_KEY 写进 Info.plist（也可以在 App 的设置里填）。
#       BUILD_NUMBER 第几版（GitHub 编译时是编译序号，App 的「检查更新」拿它和下载网页上的比）；
#       本机编译默认用日期时间，比网页上的都大，所以本机编译的不会提示更新。
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
VERSION="${VERSION:-$(awk -F'"' '/^ *MARKETING_VERSION:/ {print $2; exit}' App/project.yml)}"
UPDATE_FEED="${NIMPO_UPDATE_FEED:-$(awk '/^ *NIMPO_UPDATE_FEED:/ {print $2; exit}' App/project.yml)}"
WEBSITE="${NIMPO_WEBSITE:-$(awk '/^ *NIMPO_WEBSITE:/ {print $2; exit}' App/project.yml)}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
APP="build/Nimpo.app"

echo "▸ swift build ($CONFIG)"
swift build -c "$CONFIG" --product NimpoMac
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

echo "▸ 组装 $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/NimpoMac" "$APP/Contents/MacOS/Nimpo"
# 课程和音频（SwiftPM 资源包）放在 Contents/Resources，ContentLocator 会在这里找
cp -R "$BIN/Nimpo_NimpoKit.bundle" "$APP/Contents/Resources/"

# 图标
ICONSET="build/AppIcon.iconset"
if [ ! -f build/AppIcon.icns ] || [ scripts/make-icon.swift -nt build/AppIcon.icns ]; then
  rm -rf "$ICONSET"
  swift scripts/make-icon.swift "$ICONSET" >/dev/null
  iconutil -c icns "$ICONSET" -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

SUPA_KEYS=""
if [ -n "${NIMPO_SUPABASE_URL:-}" ] && [ -n "${NIMPO_SUPABASE_ANON_KEY:-}" ]; then
  SUPA_KEYS="  <key>NimpoSupabaseURL</key><string>${NIMPO_SUPABASE_URL}</string>
  <key>NimpoSupabaseAnonKey</key><string>${NIMPO_SUPABASE_ANON_KEY}</string>"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.nimpo.japanese</string>
  <key>CFBundleName</key><string>Nimpo</string>
  <key>CFBundleDisplayName</key><string>Nimpo 日语</string>
  <key>CFBundleExecutable</key><string>Nimpo</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.education</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSMicrophoneUsageDescription</key><string>开口题需要用麦克风听你说日语。</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>用语音识别判断你说的日语对不对；支持的设备上只在本机识别。</string>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key><string>com.nimpo.japanese.login</string>
      <key>CFBundleURLSchemes</key><array><string>nimpo</string></array>
    </dict>
  </array>
  <key>NimpoUpdateFeed</key><string>${UPDATE_FEED}</string>
  <key>NimpoWebsite</key><string>${WEBSITE}</string>
${SUPA_KEYS}
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "▸ ad-hoc 签名"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"

SIZE=$(du -sh "$APP" | cut -f1)
echo "✓ $APP ($SIZE)"
echo "  打开：open \"$APP\"    安装：拖到「应用程序」文件夹"
