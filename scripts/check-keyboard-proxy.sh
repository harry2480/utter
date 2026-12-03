#!/usr/bin/env bash
# キーボードの入力欄の ID の読み方: `UITextDocumentProxy.documentIdentifier` を直接読まないことを確かめる。
#
# SDK はこのプロパティを nil にならない `UUID` として宣言しているが、キーボードを作った直後（入力欄とつながる前）は
# 実際には nil が返り、Swift の `UUID` への変換（`UUID._unconditionallyBridgeFromObjectiveC`）で拡張が落ちる
# （#387。iOS は落ちたキーボードを標準のキーボードに戻すため、utter キーボードが出なくなる）。
# 読むときは `TextDocumentProxyInserter.swift` の `currentDocumentIdentifier`（nil を nil として返す）を使う。
#
# 検出するもの: Extensions/ と Apps/iOS/ の Swift ソース（テストを除く）にある `.documentIdentifier`。
# 検出しないもの: コメント（// と /* */。行をまたぐもの・入れ子を含む）と文字列リテラルの中、引数ラベル（`documentIdentifier:`。先頭にドットがない）。
# コメントと文字列は字句として読んで除く（文字列の中の // や /* はコメントとみなさない。補間 \(...) の中はコードとして検査し、拡張文字列 #"..."# の区切りも見分ける）。辞書のキー（`[proxy.documentIdentifier: x]`）は検出する。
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

# Swift のソースを1文字ずつ読み、コメントと文字列リテラルの中身を除いたコードの部分を行ごとに出す。
# 字句の入れ子はスタックで追う（コード → 文字列 → 補間 \(...) の中のコード → その中の文字列 …）。
# - ブロックコメント（入れ子を含む）と複数行の文字列（"""）は行をまたいで追う。文字列の中の // や /* はコメントとみなさない。
# - 拡張文字列（#"..."#）は区切りの # の個数を覚え、同じ個数の \#( だけを補間、\# だけをエスケープ、"# だけを終わりとみなす。
# - 補間の中はコードとして検査する。補間の中の文字列・コメントも同じ規則で除き、補間の閉じはコードの括弧だけで数える。
# 出力は「行番号<TAB>元の行に除外の印があれば 1<TAB>コードの部分」。コードの部分は空になりうるため最後に置く（read は空の欄を詰めるため）。
strip_comments_and_strings() {
  awk '
    function hashes(count,   result, k) { result = ""; for (k = 0; k < count; k++) result = result "#"; return result }
    BEGIN {
      depth = 0
      # スタックの底（1）は最上位のコード。kind は "code"（補間の中を含む）か "string"。
      sp = 1; kind[1] = "code"; paren[1] = 0
    }
    {
      line = $0
      code = ""
      n = length(line)
      i = 1
      while (i <= n) {
        c = substr(line, i, 1)
        two = substr(line, i, 2)
        if (depth > 0) {
          if (two == "/*") { depth++; i += 2; continue }
          if (two == "*/") { depth--; i += 2; continue }
          i++; continue
        }
        if (kind[sp] == "string") {
          marks = hashes(pound[sp])
          if (substr(line, i, 2 + pound[sp]) == "\\" marks "(") {
            sp++; kind[sp] = "code"; paren[sp] = 1
            code = code " "; i += 2 + pound[sp - 1]; continue
          }
          if (substr(line, i, 1 + pound[sp]) == "\\" marks) { i += 2 + pound[sp]; continue }
          if (multiline[sp] && substr(line, i, 3 + pound[sp]) == "\"\"\"" marks) {
            i += 3 + pound[sp]; sp--; code = code "\"\""; continue
          }
          if (!multiline[sp] && substr(line, i, 1 + pound[sp]) == "\"" marks) {
            i += 1 + pound[sp]; sp--; code = code "\"\""; continue
          }
          i++; continue
        }
        if (two == "//") { break }
        if (two == "/*") { depth = 1; i += 2; continue }
        j = i
        while (substr(line, j, 1) == "#") j++
        if (substr(line, j, 1) == "\"") {
          sp++; kind[sp] = "string"; pound[sp] = j - i
          if (substr(line, j, 3) == "\"\"\"") { multiline[sp] = 1; i = j + 3 } else { multiline[sp] = 0; i = j + 1 }
          continue
        }
        if (sp > 1) {
          if (c == "(") paren[sp]++
          if (c == ")") { paren[sp]--; if (paren[sp] == 0) { sp--; i++; continue } }
        }
        code = code (c == "\t" ? " " : c)
        i++
      }
      # 1行の文字列の中身は行をまたがないので、行末が閉じていない1行の文字列の中なら、その文字列だけを捨てる
      # （補間の中のコードや複数行の文字列は行をまたいでよいので、外側の1行の文字列ごと残す）
      while (sp > 1 && kind[sp] == "string" && !multiline[sp]) sp--
      allow = (index(line, "check-keyboard-proxy: allow") > 0) ? 1 : 0
      printf "%d\t%d\t%s\n", NR, allow, code
    }
  ' "$1"
}

found=0
for file in "${files[@]}"; do
  previous_allow=0
  while IFS=$'\t' read -r line_number allow code; do
    if [[ "$code" =~ \.documentIdentifier([^A-Za-z0-9_]|$) ]] && ((allow == 0 && previous_allow == 0)); then
      echo "$file:$line_number: documentIdentifier を直接読んでいます。currentDocumentIdentifier を使ってください（nil で落ちる, #387）" >&2
      found=1
    fi
    previous_allow=$allow
  done < <(strip_comments_and_strings "$file")
done

if ((found)); then
  exit 1
fi
echo "documentIdentifier を直接読む箇所はありません。"
