#!/bin/bash
# 给截图原图加标题，拼成 App Store 要的尺寸：
#   原图：build/screenshots/raw/iphone/*.png、build/screenshots/raw/mac/*.png（Actions → App Store →「截图」下载的）
#   标题：appstore/frames/captions.tsv
#   输出：appstore/screenshots/ios/zh-Hans/（1320×2868）、appstore/screenshots/mac/zh-Hans/（2880×1800）
# 用本机的 Google Chrome 无界面渲染。
set -euo pipefail
cd "$(dirname "$0")/../.."
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "要先装 Google Chrome"; exit 1; }
PROFILE=$(mktemp -d)
trap 'rm -rf "$PROFILE"' EXIT
python3 appstore/frames/make.py "$PROFILE" | while IFS=$'\t' read -r html png w h; do
    "$CHROME" --headless=new --disable-gpu --hide-scrollbars --user-data-dir="$PROFILE/chrome" \
        --window-size="$w,$h" --force-device-scale-factor=1 --virtual-time-budget=3000 \
        --screenshot="$png" "file://$html" 2>/dev/null
    echo "✓ ${png}（$(sips -g pixelWidth -g pixelHeight "$png" | awk '/pixel/ {printf "%s ", $2}')）"
done
