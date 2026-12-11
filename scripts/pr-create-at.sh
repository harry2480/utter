#!/bin/bash
# 指定した時刻に PR を作り、CodeRabbit の反応を待つ。
# GitHub が 500 などで失敗することがあるため、作れなければ3分おきに作り直す（最大5回）。
# Usage: scripts/pr-create-at.sh <時刻> <ブランチ> <タイトル> <本文のファイル>
#   時刻は scripts/wait-until.sh と同じ形式。本文に @coderabbitai ignore があれば待たずに終わる

set -euo pipefail

at=${1:?時刻を指定してください}
branch=${2:?ブランチを指定してください}
title=${3:?タイトルを指定してください}
body=${4:?本文のファイルを指定してください}
dir=$(cd "$(dirname "$0")" && pwd)

"$dir/wait-until.sh" "$at"
since=$(date -u +%FT%TZ)
url=""
for attempt in 1 2 3 4 5; do
  if url=$(gh pr create --base main --head "$branch" --title "$title" --body-file "$body"); then
    break
  fi
  # 失敗しても PR ができていることがあるため、作り直す前に確かめる
  url=$(gh pr list --head "$branch" --json url -q '.[0].url')
  if [ -n "$url" ]; then break; fi
  echo "PR を作れませんでした（${attempt}回目）。3分後に作り直します" >&2
  sleep 180
done
if [ -z "$url" ]; then
  echo "PR を作れませんでした" >&2
  exit 1
fi
echo "PR $url"
if grep -q "@coderabbitai ignore" "$body"; then exit 0; fi
exec "$dir/coderabbit-wait.sh" "${url##*/}" "$since"
