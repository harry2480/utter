#!/usr/bin/env bash
# 確定した分ごとに貼り付ける方式（Realtime Direct の Pasteboard 案, AC-15）を Safari・Chrome・VS Code で計測する。
# 使い方: stream.sh [回数] [all|retry|plan|direct]（retry は Safari の1行の欄と VS Code のエディタだけ。plan は VS Code のエディタで本体と同じ経路の順を試し、二重に入らないかを見る。direct は本体の Realtime Direct と同じ順を Safari・Chrome で試す）
# 計測が1つでも失敗したら（記録の書き込みの失敗・不一致）、残りを続けたうえで、最後に 1 で終わる。
# アクセシビリティを許可したターミナルから実行する。検証用のページ・文書だけに書き、Chrome と VS Code は一時プロファイルで開く。
set -uo pipefail
cd "$(dirname -- "$0")" || exit 1
runs="${1:-5}"
scope="${2:-all}"
title="utter検証"
swift build -c release --quiet || exit 1
bin="$(swift build -c release --show-bin-path)/ax-insertion-probe"
"$bin" check || exit 1

work="$(mktemp -d)"
out="results/stream-$(date +%Y%m%d-%H%M%S)"
pids=()
failed=0
cleanup() {
  # このスクリプトが起動したアプリだけを終える
  for pid in ${pids[@]+"${pids[@]}"}; do kill "$pid" 2>/dev/null; done
}
trap cleanup EXIT

page() { # 名前 要素
  printf '<!doctype html><meta charset="utf-8"><title>%s %s</title><body style="font:20px sans-serif">%s<script>const f=document.querySelector("#f");const go=()=>f.focus();go();addEventListener("load",go);addEventListener("focus",go)</script>' \
    "$title" "$1" "$2" >"$work/$1.html"
}
page warmup '<p id="f">準備中</p>'
page input '<input id="f" type="text" size="60">'
page textarea '<textarea id="f" cols="60" rows="6"></textarea>'
page contenteditable '<div id="f" contenteditable style="border:1px solid;min-height:6em"></div>'

measure() { # pid ラベル タイトル [追加の引数]
  local pid="$1" label="$2" window="$3"
  shift 3
  [[ "$scope" == direct ]] && set -- --direct "$@"
  "$bin" stream --pid "$pid" --title "$window" --label "$label" --runs "$runs" --out "$out" "$@" ||
    failed=$((failed + 1))
}

echo "終わるまで（数分）キーボードとマウスに触れないでください"

kinds=(input textarea contenteditable)
[[ "$scope" == retry ]] && kinds=(input)
# 最初に開いたページではアドレスバーにフォーカスが残ることがあるため、先に別のページを開いておく
[[ "$scope" == plan ]] && kinds=()
if [[ "$scope" != plan ]]; then
  open -a Safari "$work/warmup.html"
  sleep 3
fi
for kind in ${kinds[@]+"${kinds[@]}"}; do
  open -a Safari "$work/$kind.html"
  sleep 2
  measure "$(pgrep -x Safari | head -1)" "Safari $kind" "$title $kind"
done

chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
if [[ ("$scope" == all || "$scope" == direct) && -x "$chrome" ]]; then
  for kind in input textarea contenteditable; do
    "$chrome" --user-data-dir="$work/chrome-$kind" --no-first-run --no-default-browser-check \
      --disable-sync --new-window "file://$work/$kind.html" >/dev/null 2>&1 &
    pid=$!
    pids+=("$pid")
    sleep 4
    measure "$pid" "Chrome $kind" "$title $kind"
    kill "$pid" 2>/dev/null
  done
fi

code_dir="/Applications/Visual Studio Code.app/Contents/MacOS"
code="$code_dir/Code"
[[ -x "$code" ]] || code="$code_dir/Electron"
if [[ "$scope" != direct && -x "$code" ]]; then
  mkdir -p "$work/code/User"
  printf '%s' '{"workbench.startupEditor":"none","update.mode":"none","telemetry.telemetryLevel":"off","chat.disableAIFeatures":true,"security.workspace.trust.enabled":false,"files.autoSave":"afterDelay","files.autoSaveDelay":100,"window.restoreWindows":"none"}' \
    >"$work/code/User/settings.json"
  : >"$work/$title.txt"
  "$code" --user-data-dir="$work/code" --extensions-dir="$work/code-ext" --disable-extensions \
    --skip-welcome --skip-release-notes --new-window "$work/$title.txt" >/dev/null 2>&1 &
  pid=$!
  pids+=("$pid")
  sleep 8
  extra=()
  [[ "$scope" == plan ]] && extra=(--plan)
  measure "$pid" "VS Code エディタ" "$title" --file "$work/$title.txt" ${extra[@]+"${extra[@]}"}
  [[ "$scope" == all ]] && measure "$pid" "VS Code 検索欄" "$title" --find
fi

echo "計測が終わりました。Safari に残った「${title}」のタブは閉じて構いません"
echo "結果: $(pwd)/$out/stream.jsonl"
if ((failed > 0)); then
  echo "失敗した計測が ${failed} 件あります（不一致か、記録の書き込みの失敗）" >&2
  exit 1
fi
