#!/bin/bash
# App Store 截图的原图：用演示模式（启动参数 -NimpoDemo，内存里的两周学习记录）打开各个界面，截下来。
# GitHub Actions 的「App Store 截图」任务用（.github/workflows/appstore.yml）；本机装了 Xcode 也能跑。
#
#   scripts/screenshots.sh ios   编译模拟器版，在 6.9 寸 iPhone 模拟器上截 → build/screenshots/raw/iphone/
#   scripts/screenshots.sh mac   用 scripts/build-mac-app.sh 打好的 build/Nimpo.app 截窗口 → build/screenshots/raw/mac/
#
# 截好的原图再用 appstore/frames/render.sh 加上标题，拼成 App Store 要的尺寸。
set -Eeuo pipefail
cd "$(dirname "$0")/.."
trap 'echo "::error title=screenshots.sh $* 出错::第 $LINENO 行：$BASH_COMMAND"' ERR

# 每张截图：文件名 界面（界面的写法见 AppModel.showDemoScreen）
IOS_SHOTS="1-learn:learn 2-order:lesson:order 3-speak:lesson:speak 4-listening:listening 5-stats:stats 6-practice:practice"
MAC_SHOTS="1-learn:learn 2-speak:lesson:speak 3-stats:stats 4-practice:practice"

BUNDLE_ID=$(printf '%s' "${NIMPO_BUNDLE_ID:-}" | tr -d '[:space:]')
[ -n "$BUNDLE_ID" ] || BUNDLE_ID=$(awk '/^ *NIMPO_BUNDLE_ID:/ {print $2; exit}' App/project.yml)

ios() {
    local out=build/screenshots/raw/iphone
    rm -rf "$out"; mkdir -p "$out"

    # 6.9 寸（App Store 必须有这个尺寸）：挑最新系统里的 Pro Max
    local udid
    udid=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
d = json.load(sys.stdin)["devices"]
best = None
for rt, devs in d.items():
    m = re.search(r"iOS-(\d+)-(\d+)", rt)
    if not m: continue
    ver = (int(m.group(1)), int(m.group(2)))
    for x in devs:
        if "Pro Max" in x["name"]:
            n = int((re.search(r"iPhone (\d+)", x["name"]) or [0, 0])[1])
            key = (ver, n)
            if best is None or key > best[0]: best = (key, x["udid"], x["name"], rt)
if not best: sys.exit("没有 Pro Max 模拟器")
print(best[1]); print(best[2], best[3], file=sys.stderr)
')
    echo "模拟器：$udid"

    echo "== 编译模拟器版"
    scripts/ci-errors.sh xcodebuild build \
        -project App/Nimpo.xcodeproj -scheme Nimpo-iOS -configuration Release \
        -destination "generic/platform=iOS Simulator" -derivedDataPath build/dd-sim \
        NIMPO_BUNDLE_ID="$BUNDLE_ID" CODE_SIGNING_ALLOWED=NO -quiet
    local app=build/dd-sim/Build/Products/Release-iphonesimulator/Nimpo.app

    # 系统语言设成简体中文（系统弹窗、日期跟着变），再开机
    xcrun simctl shutdown "$udid" 2>/dev/null || true
    xcrun simctl boot "$udid"
    xcrun simctl spawn "$udid" defaults write -g AppleLanguages -array zh-Hans
    xcrun simctl spawn "$udid" defaults write -g AppleLocale -string zh_CN
    xcrun simctl shutdown "$udid"
    xcrun simctl boot "$udid"
    xcrun simctl bootstatus "$udid" -b >/dev/null
    xcrun simctl status_bar "$udid" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 \
        --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
    xcrun simctl install "$udid" "$app"

    for item in $IOS_SHOTS; do
        local name=${item%%:*} screen=${item#*:}
        xcrun simctl terminate "$udid" "$BUNDLE_ID" 2>/dev/null || true
        xcrun simctl launch "$udid" "$BUNDLE_ID" -NimpoDemo -NimpoDemoScreen "$screen" >/dev/null
        sleep 7
        xcrun simctl io "$udid" screenshot --type=png "$out/$name.png" >/dev/null
        echo "✓ ${name}（${screen}）"
    done
    xcrun simctl terminate "$udid" "$BUNDLE_ID" 2>/dev/null || true
    sips -g pixelWidth -g pixelHeight "$out"/1-*.png | tail -2
}

mac() {
    local out=build/screenshots/raw/mac app=build/Nimpo.app
    [ -d "$app" ] || { echo "先运行 scripts/build-mac-app.sh"; exit 1; }
    rm -rf "$out"; mkdir -p "$out"
    local abs
    abs=$(cd "$out" && pwd)
    for item in $MAC_SHOTS; do
        local name=${item%%:*} screen=${item#*:}
        # App 自己把窗口画成 PNG 后退出（不需要屏幕录制权限）
        open -n -W "$app" --args -NimpoDemo -NimpoDemoScreen "$screen" -NimpoDemoSnapshot "$abs/$name.png" -ApplePersistenceIgnoreState YES &
        local waiter=$!
        for _ in $(seq 1 40); do [ -f "$abs/$name.png" ] || [ -f "$abs/$name.png.txt" ] || [ -f "$abs/$name.png.wid" ] && break; sleep 1; done
        # App 自己截不到时留下窗口编号，用 screencapture 截（要有屏幕录制权限）
        if [ ! -f "$abs/$name.png" ] && [ -f "$abs/$name.png.wid" ]; then
            screencapture -o -x -l"$(cat "$abs/$name.png.wid")" "$abs/$name.png" || true
        fi
        if [ -f "$abs/$name.png" ]; then
            echo "✓ ${name}（${screen}）"
        else
            echo "::warning title=Mac 截图::${name} 没截到；整个屏幕存成 ${name}-screen.png 看看"
            cat "$abs/$name.png.txt" 2>/dev/null || true
            screencapture -x "$abs/$name-screen.png" || true
        fi
        # App 截完会自己退出；没退出（比如窗口没出来）就关掉，免得卡住
        for _ in $(seq 1 10); do kill -0 "$waiter" 2>/dev/null || break; sleep 1; done
        pkill -f "$app/Contents/MacOS/" 2>/dev/null || true
        wait "$waiter" 2>/dev/null || true
    done
    ls -l "$out"
}

case "${1:-}" in
    ios) ios ;;
    mac) mac ;;
    *) echo "用法：$0 ios|mac"; exit 2 ;;
esac
