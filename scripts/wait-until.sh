#!/bin/bash
# 指定した時刻まで待つ。
# Usage: scripts/wait-until.sh <時刻>
#   now                 すぐに戻る
#   HH:MM               今日のその時刻（ローカル時刻。過ぎていればすぐに戻る）
#   YYYY-MM-DDTHH:MM    その日時（ローカル時刻）
#   @<epoch 秒>         その時刻

set -euo pipefail

at=${1:?時刻を指定してください（now / HH:MM / YYYY-MM-DDTHH:MM / @epoch）}

case "$at" in
  now) exit 0 ;;
  @*) until_epoch=${at#@} ;;
  ??:??) until_epoch=$(date -j -f "%Y-%m-%d %H:%M:%S" "$(date +%Y-%m-%d) $at:00" +%s) ;;
  ????-??-??T??:??) until_epoch=$(date -j -f "%Y-%m-%dT%H:%M:%S" "$at:00" +%s) ;;
  *)
    echo "時刻の形式が分かりません: $at" >&2
    exit 2
    ;;
esac

echo "$(date -r "$until_epoch" "+%Y-%m-%d %H:%M") まで待ちます" >&2
while [ "$(date +%s)" -lt "$until_epoch" ]; do sleep 30; done
