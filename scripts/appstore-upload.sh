#!/bin/bash
# 把 appstore/metadata/（文字）和截图传到 App Store Connect 的待发布版本上（fastlane deliver）。
# 不上传构建（构建由 build.yml 上传），不提交审核。GitHub Actions 的「App Store」任务用。
#
# 环境变量：
#   PLATFORM   ios 或 osx
#   SHOTS      截图文件夹（里面是 zh-Hans/*.png）；文件夹不在就不传截图
#   VERSION    版本号，比如 1.0（App Store Connect 上没有这个版本时会新建）
#   NIMPO_BUNDLE_ID（可选） / APPSTORE_KEY_ID / APPSTORE_ISSUER_ID / APPSTORE_KEY_P8
set -Eeuo pipefail
cd "$(dirname "$0")/.."
trap 'echo "::error title=appstore-upload.sh 出错::第 $LINENO 行：$BASH_COMMAND"' ERR

BUNDLE_ID=$(printf '%s' "${NIMPO_BUNDLE_ID:-}" | tr -d '[:space:]')
[ -n "$BUNDLE_ID" ] || BUNDLE_ID=$(awk '/^ *NIMPO_BUNDLE_ID:/ {print $2; exit}' App/project.yml)
for v in APPSTORE_KEY_ID APPSTORE_ISSUER_ID APPSTORE_KEY_P8; do
    [ -n "${!v:-}" ] || { echo "::error title=上传商店资料::还没设置 $v（见 docs/SETUP.md）"; exit 1; }
done

KEYDIR=$(mktemp -d)
trap 'rm -rf "$KEYDIR"' EXIT
# fastlane 的 API 密钥文件（JSON，.p8 内容原样放进去）
python3 - "$KEYDIR/key.json" <<'PY'
import json, os, sys
json.dump({"key_id": os.environ["APPSTORE_KEY_ID"].strip(),
           "issuer_id": os.environ["APPSTORE_ISSUER_ID"].strip(),
           "key": os.environ["APPSTORE_KEY_P8"].strip() + "\n",
           "in_house": False}, open(sys.argv[1], "w"))
PY

SHOT_ARGS=(--skip_screenshots true)
if [ -n "${SHOTS:-}" ] && ls "$SHOTS"/*/*.png >/dev/null 2>&1; then
    SHOT_ARGS=(--screenshots_path "$SHOTS" --overwrite_screenshots true)
    echo "截图：$(ls "$SHOTS"/*/*.png | wc -l | tr -d ' ') 张"
else
    echo "::notice title=上传商店资料（${PLATFORM}）::${SHOTS:-（没设）} 里没有截图，这次只传文字"
fi

fastlane deliver \
    --api_key_path "$KEYDIR/key.json" \
    --app_identifier "$BUNDLE_ID" \
    --platform "$PLATFORM" \
    --app_version "${VERSION:-1.0}" \
    --metadata_path appstore/metadata \
    "${SHOT_ARGS[@]}" \
    --skip_binary_upload true \
    --submit_for_review false \
    --automatic_release false \
    --force true \
    --precheck_include_in_app_purchases false \
    --run_precheck_before_submit false

echo "::notice title=上传商店资料（${PLATFORM}）::已传到 App Store Connect 的 ${VERSION:-1.0} 版本（还没提交审核）"
