#!/bin/bash
# 编译归档，并（有 App Store Connect 密钥时）签名上传到 TestFlight。GitHub Actions 用；本机装了 Xcode 也能跑。
#
#   scripts/release.sh ios archive   iPhone 版归档，并打出给签名工具（AltStore / SideStore / Sideloadly）用的 build/Nimpo-unsigned.ipa
#   scripts/release.sh ios upload    iPhone 版签名并上传 TestFlight
#   scripts/release.sh ios adhoc     iPhone 版签成「登记设备」版（ad hoc），打出 build/Nimpo-adhoc.ipa，
#                                    放到下载网页上，登记过的 iPhone 用 Safari 点一下就能装（见 docs/SETUP.md）
#   scripts/release.sh mac archive   Mac 版（App Store 沙盒）归档
#   scripts/release.sh mac upload    Mac 版签名并上传 TestFlight
#
# 环境变量：
#   BUILD_NUMBER        构建号，每次上传都必须比上次大（Actions 里用运行次数）
#   NIMPO_BUNDLE_ID     可选；不设时用 App/project.yml 里的 NIMPO_BUNDLE_ID
#   NIMPO_SUPABASE_URL / NIMPO_SUPABASE_ANON_KEY            可选，同步服务器
#   APPSTORE_KEY_ID / APPSTORE_ISSUER_ID / APPSTORE_KEY_P8 / APPLE_TEAM_ID   上传 TestFlight 用
set -Eeuo pipefail
cd "$(dirname "$0")/.."
# 出错时把行号和命令显示在 Actions 运行页面的 Annotations 里（不登录 GitHub 看不到完整日志）
trap 'echo "::error title=release.sh $* 出错::第 $LINENO 行：$BASH_COMMAND"' ERR

PLATFORM=${1:-}
ACTION=${2:-}
# 去掉粘贴时带进来的空格和换行
BUNDLE_ID=$(printf '%s' "${NIMPO_BUNDLE_ID:-}" | tr -d '[:space:]')
[ -n "$BUNDLE_ID" ] || BUNDLE_ID=$(awk '/^ *NIMPO_BUNDLE_ID:/ {print $2; exit}' App/project.yml)
APPLE_TEAM_ID=$(printf '%s' "${APPLE_TEAM_ID:-}" | tr -d '[:space:]')
APPSTORE_KEY_ID=$(printf '%s' "${APPSTORE_KEY_ID:-}" | tr -d '[:space:]')
APPSTORE_ISSUER_ID=$(printf '%s' "${APPSTORE_ISSUER_ID:-}" | tr -d '[:space:]')
BUILD_NUMBER=${BUILD_NUMBER:-1}

case "$PLATFORM" in
    ios)
        SCHEME=Nimpo-iOS; DEST='generic/platform=iOS'; ARCHIVE=build/Nimpo.xcarchive
        APP=$ARCHIVE/Products/Applications/Nimpo.app; NAME="iPhone 版" ;;
    mac)
        SCHEME=Nimpo-macOS; DEST='generic/platform=macOS'; ARCHIVE=build/Nimpo-mac.xcarchive
        APP=$ARCHIVE/Products/Applications/Nimpo.app; NAME="Mac 版" ;;
    *) echo "用法：$0 ios|mac archive|upload|adhoc"; exit 2 ;;
esac

archive() {
    echo "$NAME  bundle ID: ${BUNDLE_ID}  构建号: $BUILD_NUMBER"
    # 用临时签名（-）归档：不需要任何证书，但会把 App Group、沙盒等权限写进签名；
    # 上传时再由苹果云端管理的发布证书换成正式签名。
    scripts/ci-errors.sh xcodebuild archive \
        -project App/Nimpo.xcodeproj -scheme "$SCHEME" -configuration Release \
        -destination "$DEST" -archivePath "$ARCHIVE" -derivedDataPath "build/dd-$PLATFORM" \
        ${BUNDLE_ID:+NIMPO_BUNDLE_ID="$BUNDLE_ID"} \
        ${APPLE_TEAM_ID:+DEVELOPMENT_TEAM="$APPLE_TEAM_ID"} \
        CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
        CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- AD_HOC_CODE_SIGNING_ALLOWED=YES \
        CODE_SIGNING_REQUIRED=NO PROVISIONING_PROFILE_SPECIFIER= \
        NIMPO_SUPABASE_URL="${NIMPO_SUPABASE_URL:-}" NIMPO_SUPABASE_ANON_KEY="${NIMPO_SUPABASE_ANON_KEY:-}" \
        -quiet

    local built
    built=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/$( [ "$PLATFORM" = mac ] && echo Contents/ )Info.plist")
    echo "::notice title=$NAME 归档::bundle ID ${built}（${#built} 个字符），构建号 $BUILD_NUMBER"
    echo "== $NAME 的权限"
    codesign -d --entitlements - --xml "$APP" 2>/dev/null | plutil -p - || echo "（没有）"
    if [ "$PLATFORM" = ios ]; then
        echo "== 小组件的权限"
        codesign -d --entitlements - --xml "$APP/PlugIns/NimpoWidget.appex" 2>/dev/null | plutil -p - || echo "（没有）"
        rm -rf build/Payload build/Nimpo-unsigned.ipa
        mkdir -p build/Payload
        cp -R "$APP" build/Payload/
        (cd build && zip -qry Nimpo-unsigned.ipa Payload)
        ls -lh build/Nimpo-unsigned.ipa
    fi
}

# 检查密钥，写出临时 .p8；缺密钥时返回 1（调用方决定怎么提示）
setup_key() {
    local what=$1 missing=""
    [ -n "$APPSTORE_KEY_ID" ] || missing="$missing APPSTORE_KEY_ID"
    [ -n "$APPSTORE_ISSUER_ID" ] || missing="$missing APPSTORE_ISSUER_ID"
    [ -n "${APPSTORE_KEY_P8:-}" ] || missing="$missing APPSTORE_KEY_P8"
    [ -n "$APPLE_TEAM_ID" ] || missing="$missing APPLE_TEAM_ID"
    if [ -n "$missing" ]; then
        echo "::notice title=${what}（${NAME}）::跳过：还没设置${missing}（步骤见 docs/SETUP.md）"
        return 1
    fi
    echo "::notice title=${what}（${NAME}）::准备签名：bundle ID ${#BUNDLE_ID} 个字符，Team ID ${#APPLE_TEAM_ID} 个字符，密钥 ID ${#APPSTORE_KEY_ID} 个字符，Issuer ID ${#APPSTORE_ISSUER_ID} 个字符，.p8 共 $(printf '%s\n' "$APPSTORE_KEY_P8" | wc -l | tr -d ' ') 行；归档$( [ -d "$APP" ] && echo 在 || echo 不在)"
    if [ ! -d "$APP" ]; then
        echo "::error title=${what}（${NAME}）::找不到归档 ${APP}（build 里有：$(ls build 2>/dev/null | tr '\n' ' ')）"
        exit 1
    fi
    KEYDIR=$(mktemp -d)
    trap 'rm -rf "$KEYDIR"' EXIT
    KEY=$KEYDIR/AuthKey_$APPSTORE_KEY_ID.p8
    printf '%s\n' "$APPSTORE_KEY_P8" > "$KEY"
}

# 用 API 密钥让 Xcode 自动建描述文件，并用苹果云端管理的发布证书签名（密钥要有「管理」权限）
export_archive() {
    local opts=$1 out=$2
    scripts/ci-errors.sh xcodebuild -exportArchive \
        -archivePath "$ARCHIVE" -exportOptionsPlist "$opts" -exportPath "$out" \
        -allowProvisioningUpdates \
        -authenticationKeyPath "$KEY" -authenticationKeyID "$APPSTORE_KEY_ID" -authenticationKeyIssuerID "$APPSTORE_ISSUER_ID"
}

upload() {
    setup_key TestFlight || return 0

    # testFlightInternalTestingOnly=false：构建也能加进外部测试群组，用公开链接给别人装（见 docs/SETUP.md）
    local opts=build/ExportOptions-$PLATFORM.plist
    cat > "$opts" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>app-store-connect</string>
    <key>destination</key><string>upload</string>
    <key>signingStyle</key><string>automatic</string>
    <key>teamID</key><string>$APPLE_TEAM_ID</string>
    <key>manageAppVersionAndBuildNumber</key><false/>
    <key>uploadSymbols</key><true/>
    <key>testFlightInternalTestingOnly</key><false/>
</dict>
</plist>
EOF

    export_archive "$opts" "build/export-$PLATFORM"

    echo "::notice title=TestFlight（${NAME}）::已上传构建 ${BUILD_NUMBER}。App Store Connect 处理完（一般 10–30 分钟）后会出现在 TestFlight 里。"
}

adhoc() {
    [ "$PLATFORM" = ios ] || { echo "adhoc 只用于 iPhone 版"; exit 2; }
    setup_key "网页安装版" || return 0

    local opts=build/ExportOptions-adhoc.plist out=build/export-adhoc
    cat > "$opts" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>release-testing</string>
    <key>destination</key><string>export</string>
    <key>signingStyle</key><string>automatic</string>
    <key>teamID</key><string>$APPLE_TEAM_ID</string>
    <key>manageAppVersionAndBuildNumber</key><false/>
    <key>thinning</key><string>&lt;none&gt;</string>
</dict>
</plist>
EOF

    rm -rf "$out" build/Nimpo-adhoc.ipa
    # 描述文件里只包含开发者网站上登记过的设备；一台都没登记时苹果不给建，这里会失败
    if ! export_archive "$opts" "$out"; then
        echo "::warning title=网页安装版（${NAME}）::没导出来。如果上面是「Communication with Apple failed」和「No profiles for … were found」，多半是开发者账号里还没登记设备：先登记 iPhone 的 UDID，再重新跑一次（步骤见 docs/SETUP.md「网页直接安装」）。"
        exit 1
    fi
    local ipa
    ipa=$(ls "$out"/*.ipa | head -1)
    mv "$ipa" build/Nimpo-adhoc.ipa
    ls -lh build/Nimpo-adhoc.ipa
    echo "::notice title=网页安装版（${NAME}）::已导出构建 ${BUILD_NUMBER}，登记过的 iPhone 可以在下载网页上直接安装。"
}

case "$ACTION" in
    archive) archive ;;
    upload) upload ;;
    adhoc) adhoc ;;
    *) echo "用法：$0 ios|mac archive|upload|adhoc"; exit 2 ;;
esac
