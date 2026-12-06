#!/bin/bash
# 组装下载网页（GitHub Pages）到 build/site：site/ 里的页面 + 这次编译的网页安装版 iPhone App。
# GitHub Actions 的「下载网页」任务用；本机预览：scripts/make-site.sh 后打开 build/site/index.html
#
# 环境变量（都可以不设）：
#   REPO           用户名/仓库名，默认从 git remote 读
#   PAGE_URL       网页地址，默认 https://<用户名>.github.io/<仓库名>/
#   BUILD_NUMBER   第几版；不设时下载链接指向最新的 Release
#   ADHOC_IPA      网页安装版 .ipa（scripts/release.sh ios adhoc 打的），默认 build/Nimpo-adhoc.ipa；
#                  没有这个文件时页面上不放「安装到 iPhone」按钮，改成提示怎么登记设备
#   TESTFLIGHT_URL TestFlight 公开链接（https://testflight.apple.com/join/…）；设了就放「用 TestFlight 安装」按钮
#                  Actions 里从仓库变量 NIMPO_TESTFLIGHT_URL 读（见 docs/SETUP.md「给别人用」）
set -euo pipefail
cd "$(dirname "$0")/.."

REPO=${REPO:-$(git remote get-url origin | sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##')}
OWNER=${REPO%%/*}
REPO_NAME=${REPO#*/}
PAGE_URL=${PAGE_URL:-https://$(printf '%s' "$OWNER" | tr '[:upper:]' '[:lower:]').github.io/${REPO_NAME}/}
case "$PAGE_URL" in */) ;; *) PAGE_URL="${PAGE_URL}/" ;; esac
BUILD_NUMBER=${BUILD_NUMBER:-}
ADHOC_IPA=${ADHOC_IPA:-build/Nimpo-adhoc.ipa}
TESTFLIGHT_URL=$(printf '%s' "${TESTFLIGHT_URL:-}" | tr -d '[:space:]')
TESTFLIGHT=no
case "$TESTFLIGHT_URL" in
    https://*) TESTFLIGHT=yes ;;
    "") TESTFLIGHT_URL="#" ;;
    *) echo "::warning title=下载网页::NIMPO_TESTFLIGHT_URL 不是 https:// 开头的链接，先不放 TestFlight 按钮"; TESTFLIGHT_URL="#" ;;
esac
OUT=build/site

BUNDLE_ID=$(awk '/^ *NIMPO_BUNDLE_ID:/ {print $2; exit}' App/project.yml)
VERSION=$(awk -F'"' '/^ *MARKETING_VERSION:/ {print $2; exit}' App/project.yml)
REPO_URL=https://github.com/${REPO}
if [ -n "$BUILD_NUMBER" ]; then
    RELEASE=${REPO_URL}/releases/download/build-${BUILD_NUMBER}
    META="第 ${BUILD_NUMBER} 版 · $(TZ=Asia/Tokyo date +%Y-%m-%d) 编译"
else
    RELEASE=${REPO_URL}/releases/latest/download
    META="本机预览 · 下载链接指向最新版"
fi

# 文件大小，比如「约 20 MB」；文件不在就空着
size() { [ -f "$1" ] && echo "约 $(( ($(wc -c < "$1") + 524288) / 1048576 )) MB" || true; }
# sed 替换值里的 & | \ 要转义
esc() { printf '%s' "$1" | sed -e 's/[&|\\]/\\&/g'; }

rm -rf "$OUT"
mkdir -p "$OUT"
cp site/icon-*.png "$OUT/"
# 隐私政策、帮助与支持（App Store 的隐私政策网址和技术支持网址，App 的 设置 → 关于 也链到这里）
cp site/privacy.html site/support.html site/doc.css "$OUT/"

ADHOC=no
if [ -f "$ADHOC_IPA" ]; then
    ADHOC=yes
    cp "$ADHOC_IPA" "$OUT/Nimpo.ipa"
    # iPhone 点「安装」时读这个清单，再从这里下载 .ipa；地址必须是 https
    cat > "$OUT/manifest.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>items</key>
    <array>
        <dict>
            <key>assets</key>
            <array>
                <dict><key>kind</key><string>software-package</string><key>url</key><string>${PAGE_URL}Nimpo.ipa</string></dict>
                <dict><key>kind</key><string>display-image</string><key>url</key><string>${PAGE_URL}icon-57.png</string></dict>
                <dict><key>kind</key><string>full-size-image</string><key>url</key><string>${PAGE_URL}icon-512.png</string></dict>
            </array>
            <key>metadata</key>
            <dict>
                <key>bundle-identifier</key><string>${BUNDLE_ID}</string>
                <key>bundle-version</key><string>${VERSION}</string>
                <key>kind</key><string>software</string>
                <key>title</key><string>Nimpo 日语</string>
            </dict>
        </dict>
    </array>
</dict>
</plist>
EOF
fi

# 电脑上显示二维码，用 iPhone 扫了打开这个页面（没装 qrencode 就不显示）
if command -v qrencode >/dev/null; then
    qrencode -t SVG -m 1 -o "$OUT/qr.svg" "$PAGE_URL"
fi

# App 里的「检查更新」读这个文件（地址写在 App/project.yml 的 NIMPO_UPDATE_FEED）：
# 最新是第几版、这一版改了什么，以及各种安装方式的下载地址。本机预览（没设 BUILD_NUMBER）时不生成。
if [ -n "$BUILD_NUMBER" ]; then
    case "$BUILD_NUMBER" in *[!0-9]*) echo "BUILD_NUMBER 要是数字：${BUILD_NUMBER}"; exit 1 ;; esac
    MANIFEST=""
    [ "$ADHOC" = yes ] && MANIFEST="${PAGE_URL}manifest.plist"
    FEED_BUILD="$BUILD_NUMBER" FEED_VERSION="$VERSION" FEED_NOTES="$(git log -1 --format=%s 2>/dev/null || true)" \
    FEED_PAGE="$PAGE_URL" FEED_DMG="${RELEASE}/Nimpo.dmg" FEED_MANIFEST="$MANIFEST" FEED_IPA="${RELEASE}/Nimpo-unsigned.ipa" \
    python3 - > "$OUT/version.json" <<'PY'
import datetime, json, os
e = os.environ
feed = {
    "build": int(e["FEED_BUILD"]),
    "version": e["FEED_VERSION"],
    "published": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "notes": e["FEED_NOTES"],
    "page": e["FEED_PAGE"],
    "dmg": e["FEED_DMG"],
    "ipa": e["FEED_IPA"],
}
if e["FEED_MANIFEST"]:
    feed["manifest"] = e["FEED_MANIFEST"]
print(json.dumps(feed, ensure_ascii=False, indent=2))
PY
fi

sed -e "s|__ADHOC__|${ADHOC}|g" \
    -e "s|__TESTFLIGHT__|${TESTFLIGHT}|g" \
    -e "s|__TESTFLIGHT_URL__|$(esc "$TESTFLIGHT_URL")|g" \
    -e "s|__META__|$(esc "$META")|g" \
    -e "s|__DMG_URL__|$(esc "${RELEASE}/Nimpo.dmg")|g" \
    -e "s|__DMG_SIZE__|$(size build/Nimpo.dmg)|g" \
    -e "s|__UNSIGNED_URL__|$(esc "${RELEASE}/Nimpo-unsigned.ipa")|g" \
    -e "s|__IPA_SIZE__|$(size "$ADHOC_IPA")|g" \
    -e "s|__PAGE_URL__|$(esc "$PAGE_URL")|g" \
    -e "s|__REPO_URL__|$(esc "$REPO_URL")|g" \
    -e "s|__SETUP_URL__|$(esc "${REPO_URL}/blob/main/docs/SETUP.md")|g" \
    site/index.html > "$OUT/index.html"

if grep -o '__[A-Z_]*__' "$OUT/index.html"; then
    echo "页面里还有没替换的占位符"; exit 1
fi
echo "✓ ${OUT}（网页安装版：${ADHOC}，TestFlight 公开链接：${TESTFLIGHT}，地址 ${PAGE_URL}）"
ls -lh "$OUT"
