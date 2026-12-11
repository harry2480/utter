#!/bin/bash
# PR への CodeRabbit の反応を待つ（最長4時間）。
# Usage: scripts/coderabbit-wait.sh <PR番号> [この時刻より後の反応だけを見る（ISO 8601, UTC）]
#
# 次のどれかが起きたら、1行を出して終わる。
#   REVIEW <state>                     レビューが出た
#   THREAD_REPLY <comment id>          既存のスレッドに返事をした（確認を求めていることがある）
#   SUMMARY_UPDATED [unresolved-threads]
#                                      レビューを出さずに要約コメントだけを書き換えた。
#                                      unresolved-threads は、未解決のスレッドが残っていて Approve を止めている
#   RATELIMIT                          レビューの枠が切れている
#   TIMEOUT                            4時間たっても反応がない
# こちらの返信も COMMENTED のレビューとして記録されるため、見るのは coderabbitai[bot] の反応だけにする。

set -euo pipefail

pr=${1:?PR番号を指定してください}
since=${2:-$(date -u +%FT%TZ)}
repo=$(gh repo view --json nameWithOwner -q .nameWithOwner)
bot='coderabbitai[bot]'
summary_seen=""

for i in $(seq 1 240); do
  state=$(gh api "repos/$repo/pulls/$pr/reviews" --paginate \
    --jq ".[] | select(.user.login==\"$bot\" and .submitted_at > \"$since\") | .state" | head -1)
  if [ -n "$state" ]; then echo "REVIEW $state"; exit 0; fi

  reply=$(gh api "repos/$repo/pulls/$pr/comments" --paginate \
    --jq ".[] | select(.user.login==\"$bot\" and .in_reply_to_id != null and .created_at > \"$since\") | .id" | head -1)
  if [ -n "$reply" ]; then echo "THREAD_REPLY $reply"; exit 0; fi

  comments=$(gh api "repos/$repo/issues/$pr/comments" --paginate \
    --jq ".[] | select(.user.login==\"$bot\" and .updated_at > \"$since\") | .body")
  if grep -qi "rate limit" <<<"$comments"; then echo "RATELIMIT"; exit 0; fi

  # レビュー中にも要約は書き換わるため、レビューを終えた印があるときだけ数える。
  # 印はレビューの提出より先に付くことがあるので、3分ほどレビューを待ってから知らせる
  if grep -qE "must be resolved first|No actionable comments were generated|Actionable comments posted" <<<"$comments"; then
    summary_seen=${summary_seen:-$i}
    if [ $((i - summary_seen)) -ge 3 ]; then
      if grep -q "must be resolved first" <<<"$comments"; then
        echo "SUMMARY_UPDATED unresolved-threads"
      else
        echo "SUMMARY_UPDATED"
      fi
      exit 0
    fi
  fi
  sleep 60
done
echo "TIMEOUT"
