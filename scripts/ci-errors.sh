#!/bin/bash
# GitHub Actions 用：运行一条命令，失败时把日志里的 error 行变成运行页面上的错误提示（annotations），
# 不用翻完整日志就能看到哪里错了。用法：scripts/ci-errors.sh <命令> [参数...]
set -uo pipefail

LOG=$(mktemp)
"$@" 2>&1 | tee "$LOG"
status=${PIPESTATUS[0]}

if [ "$status" -ne 0 ]; then
    # 每条提示放 8 行，最多 10 条（GitHub 每一步最多显示 10 条错误提示）
    grep -E "error:|错误|✗|FAIL" "$LOG" | sed "s|$PWD/||g" | awk '!seen[$0]++' | head -80 > "$LOG.err" || true
    if [ ! -s "$LOG.err" ]; then tail -20 "$LOG" > "$LOG.err"; fi
    split -l 8 "$LOG.err" "$LOG.part."
    for part in "$LOG.part."*; do
        msg=$(sed -e 's/%/%25/g' -e 's/\r//g' "$part" | awk '{printf "%s%%0A", $0}')
        echo "::error title=$1 失败::$msg"
    done
fi
exit "$status"
