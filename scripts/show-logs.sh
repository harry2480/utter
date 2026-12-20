#!/usr/bin/env bash
# utter のログ（OSLog）を読む。失敗したときに、何がどこで起きたかを追うのに使う。
#
# 使い方:
#   scripts/show-logs.sh            # 直近1時間
#   scripts/show-logs.sh 15m        # 直近15分（log show の --last の書き方: 30s / 15m / 2h / 1d）
#   scripts/show-logs.sh 2h ai      # 直近2時間の、サブシステム utter.ai（クラウドへの送信・応答）だけ
#
# 既定ではアプリ（utter.mac）とパッケージ（utter.ai）のログを出す。性能計測の signpost（utter.perf）は出さない
#
# ログには本文・音声・URL・API キーを出さない（Apps/macOS/Sources/AppLog.swift の方針）。
# 残るのは操作の始まりと終わり・失敗の理由の区分・HTTP の状態・文字数・時間だけ。
set -euo pipefail

last="${1:-1h}"
scope="${2:-}"

if [[ ! "$last" =~ ^[0-9]+[smhd]$ ]]; then
  echo "期間は 30s・15m・2h・1d の形で指定してください: $last" >&2
  exit 2
fi

case "$scope" in
  "") predicate='subsystem == "utter.mac" OR subsystem == "utter.ai"' ;;
  mac | ai) predicate="subsystem == \"utter.$scope\"" ;;
  *)
    echo "絞り込みは mac か ai を指定してください: $scope" >&2
    exit 2
    ;;
esac

log show --last "$last" --info --style compact --predicate "$predicate"
