#!/bin/bash
# 指定した時刻に CodeRabbit へ再レビューを依頼し、反応を待つ。
# CodeRabbit のレビューの枠（1時間に1回）が戻る時刻を指定する。
# Usage: scripts/coderabbit-rereview.sh <PR番号> [時刻（scripts/wait-until.sh と同じ形式。既定は now）]

set -euo pipefail

pr=${1:?PR番号を指定してください}
dir=$(cd "$(dirname "$0")" && pwd)

"$dir/wait-until.sh" "${2:-now}"

# 予約している間に、現在の head への Approve が届いていれば依頼しない
repo=$(gh repo view --json nameWithOwner -q .nameWithOwner)
latest=$(gh api "repos/$repo/pulls/$pr/reviews" --paginate \
  --jq '.[] | select(.user.login=="coderabbitai[bot]") | "\(.state) \(.commit_id)"' | tail -1)
# レビューを読んでいる間に push されても取り違えないよう、head は後で取る
head=$(gh pr view "$pr" --json headRefOid -q .headRefOid)
if [ "$latest" = "APPROVED $head" ]; then echo "REVIEW APPROVED"; exit 0; fi

since=$(date -u +%FT%TZ)
gh pr comment "$pr" --body "@coderabbitai review" >/dev/null
exec "$dir/coderabbit-wait.sh" "$pr" "$since"
