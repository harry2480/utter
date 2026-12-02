#!/usr/bin/env bash
# キーボードの入力欄の ID の読み方: `UITextDocumentProxy.documentIdentifier` を直接読まないことを確かめる。
#
# SDK はこのプロパティを nil にならない `UUID` として宣言しているが、キーボードを作った直後（入力欄とつながる前）は
# 実際には nil が返り、Swift の `UUID` への変換（`UUID._unconditionallyBridgeFromObjectiveC`）で拡張が落ちる
# （#387。iOS は落ちたキーボードを標準のキーボードに戻すため、utter キーボードが出なくなる）。
# 読むときは `TextDocumentProxyInserter.swift` の `currentDocumentIdentifier`（nil を nil として返す）を使う。
#
# 検出するもの: Extensions/ と Apps/iOS/ の Swift ソース（テストを除く）にある `.documentIdentifier`。
# 検出しないもの: 行全体がコメントの行（// /// /* * で始まる行）と、引数ラベル（`documentIdentifier:`。先頭にドットがない）。
# 行の中のコメント（`/* ... */` と行末の `//`）は除いてから検査する。辞書のキー（`[proxy.documentIdentifier: x]`）は検出する。
# 意図して読む行は、その行か直前の行に `check-keyboard-proxy: allow` と理由を書いて除外する。
#
# 引数でファイルを渡すと、そのファイルだけを検査する（このスクリプト自体の確認用）。
set -euo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

files=()
if (($# > 0)); then
  for file in "$@"; do
    if [[ ! -f "$file" ]]; then
      echo "ファイルがありません: $file" >&2
      exit 2
    fi
    files+=("$file")
  done
else
  cd "$repo_root"
  while IFS= read -r file; do
    files+=("$file")
  done < <(git ls-files --cached --others --exclude-standard -- 'Extensions/*.swift' 'Apps/iOS/*.swift' \
    | grep -vE '/Tests/' || true)
fi

found=0
for file in "${files[@]}"; do
  previous=""
  line_number=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line_number=$((line_number + 1))
    # 1行の中のブロックコメント（/* ... */）と行末の // コメントを除いた、コードの部分だけを検査する
    code="$line"
    while [[ "$code" == *"/*"*"*/"* ]]; do
      code="${code%%/\**}${code#*\*/}"
    done
    code="${code%%//*}"
    # 行全体がコメントの行（// と、閉じていないブロックコメントの始まり・続きの行）は飛ばす
    if [[ "$code" =~ ^[[:space:]]*(/\*|\*) || "$code" =~ ^[[:space:]]*$ ]]; then
      previous="$line"
      continue
    fi
    if [[ "$code" =~ \.documentIdentifier([^A-Za-z0-9_]|$) ]] \
      && [[ "$line" != *"check-keyboard-proxy: allow"* && "$previous" != *"check-keyboard-proxy: allow"* ]]; then
      echo "$file:$line_number: documentIdentifier を直接読んでいます。currentDocumentIdentifier を使ってください（nil で落ちる, #387）" >&2
      found=1
    fi
    previous="$line"
  done <"$file"
done

if ((found)); then
  exit 1
fi
echo "documentIdentifier を直接読む箇所はありません。"
