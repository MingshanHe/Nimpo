#!/bin/bash
# 把 build/Nimpo.app 做成 build/Nimpo.dmg：打开后把 Nimpo 拖进「应用程序」就装好了。
# 先运行 scripts/build-mac-app.sh。
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/Nimpo.app
DMG=build/Nimpo.dmg
[ -d "$APP" ] || { echo "没有 ${APP}，先运行 scripts/build-mac-app.sh"; exit 1; }

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Nimpo.app"          # ditto 保留签名和扩展属性
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create -volname "Nimpo" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
hdiutil verify "$DMG" >/dev/null
echo "✓ $DMG ($(du -h "$DMG" | cut -f1))"
