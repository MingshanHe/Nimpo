#!/bin/bash
# 编译归档，并（有 App Store Connect 密钥时）签名上传到 TestFlight。GitHub Actions 用；本机装了 Xcode 也能跑。
#
#   scripts/release.sh ios archive   iPhone 版归档，并打出给签名工具（AltStore / SideStore / Sideloadly）用的 build/Nimpo-unsigned.ipa
#   scripts/release.sh ios upload    iPhone 版签名并上传 TestFlight
#   scripts/release.sh mac archive   Mac 版（App Store 沙盒）归档
#   scripts/release.sh mac upload    Mac 版签名并上传 TestFlight
#
# 环境变量：
#   BUILD_NUMBER        构建号，每次上传都必须比上次大（Actions 里用运行次数）
#   NIMPO_BUNDLE_ID     你在苹果开发者网站注册的 bundle ID；不设时用 com.nimpo.japanese（只能侧载，不能上传）
#   NIMPO_SUPABASE_URL / NIMPO_SUPABASE_ANON_KEY            可选，同步服务器
#   APPSTORE_KEY_ID / APPSTORE_ISSUER_ID / APPSTORE_KEY_P8 / APPLE_TEAM_ID   上传 TestFlight 用
set -euo pipefail
cd "$(dirname "$0")/.."

PLATFORM=${1:-}
ACTION=${2:-}
BUNDLE_ID=${NIMPO_BUNDLE_ID:-}
BUILD_NUMBER=${BUILD_NUMBER:-1}

case "$PLATFORM" in
    ios)
        SCHEME=Nimpo-iOS; DEST='generic/platform=iOS'; ARCHIVE=build/Nimpo.xcarchive
        APP=$ARCHIVE/Products/Applications/Nimpo.app; NAME="iPhone 版" ;;
    mac)
        SCHEME=Nimpo-macOS; DEST='generic/platform=macOS'; ARCHIVE=build/Nimpo-mac.xcarchive
        APP=$ARCHIVE/Products/Applications/Nimpo.app; NAME="Mac 版" ;;
    *) echo "用法：$0 ios|mac archive|upload"; exit 2 ;;
esac

archive() {
    echo "$NAME  bundle ID: ${BUNDLE_ID:-com.nimpo.japanese（默认）}  构建号: $BUILD_NUMBER"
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

upload() {
    local missing=()
    for v in APPSTORE_KEY_ID APPSTORE_ISSUER_ID APPSTORE_KEY_P8 APPLE_TEAM_ID NIMPO_BUNDLE_ID; do
        [ -n "${!v:-}" ] || missing+=("$v")
    done
    if [ ${#missing[@]} -gt 0 ]; then
        echo "::notice title=TestFlight（$NAME）::没有上传：还没设置 ${missing[*]}（步骤见 docs/SETUP.md）"
        return 0
    fi
    [ -d "$APP" ] || { echo "没有归档，先运行 $0 $PLATFORM archive"; exit 1; }

    KEYDIR=$(mktemp -d)
    trap 'rm -rf "$KEYDIR"' EXIT
    local key=$KEYDIR/AuthKey_$APPSTORE_KEY_ID.p8
    printf '%s\n' "$APPSTORE_KEY_P8" > "$key"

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
    <key>testFlightInternalTestingOnly</key><true/>
</dict>
</plist>
EOF

    # 用 API 密钥让 Xcode 自动建描述文件，并用苹果云端管理的发布证书签名（密钥要有「管理」权限）
    scripts/ci-errors.sh xcodebuild -exportArchive \
        -archivePath "$ARCHIVE" -exportOptionsPlist "$opts" -exportPath "build/export-$PLATFORM" \
        -allowProvisioningUpdates \
        -authenticationKeyPath "$key" -authenticationKeyID "$APPSTORE_KEY_ID" -authenticationKeyIssuerID "$APPSTORE_ISSUER_ID"

    echo "::notice title=TestFlight（$NAME）::已上传构建 $BUILD_NUMBER。App Store Connect 处理完（一般 10–30 分钟）后会出现在 TestFlight 里。"
}

case "$ACTION" in
    archive) archive ;;
    upload) upload ;;
    *) echo "用法：$0 ios|mac archive|upload"; exit 2 ;;
esac
