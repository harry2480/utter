#!/usr/bin/env bash
# azooKey（https://github.com/azooKey/azooKey）の正式版のタグから Vendor/azooKey/upstream/ を作り直す（iOS-IME-09）。
#
#   scripts/update-azookey.sh <tag> <commit>
#   例: scripts/update-azookey.sh v3.1.1 754a9ad17cf300596d761845466b9faa652835f5
#
# 1. 上流をタグで浅く取得し、タグの指すコミットが <commit>（40桁）と同じことを確かめる（タグの付け替えで別のコードを取り込まない）。
#    サブモジュール＝Zenzai のモデル・絵文字辞書は取らない。上流のスクリプト・ビルドは実行しない
# 2. Vendor/azooKey/files.txt に並べたファイル（シンボリックリンクは拒む）と上流の LICENSE を作業用のディレクトリに写す
# 3. Vendor/azooKey/patches/*.patch を名前の順に当てる（utter の変更。目的ごとに1ファイル）
# 4. Vendor/azooKey/UPSTREAM.md のタグ・コミット・変換エンジンの revision の行を書き換える
#
# 記録したタグとコミットで実行し直すと、git diff に差分が出ない（出たら upstream/ を手で直している）。
# 新しいタグでパッチが当たらないときは、何も書き換えずに失敗する。
set -euo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
vendor_dir="$repo_root/Vendor/azooKey"
upstream_url="https://github.com/azooKey/azooKey.git"

if [[ $# -ne 2 || -z "$1" || -z "$2" ]]; then
  echo "使い方: scripts/update-azookey.sh <tag> <commit>（例: v3.1.1 754a9ad17cf300596d761845466b9faa652835f5）" >&2
  exit 2
fi
tag="$1"
expected_commit="$2"
# 正式版のタグだけを受け付ける（-beta などの prerelease を除く）
if [[ ! "$tag" =~ ^v[0-9]+(\.[0-9]+)*$ ]]; then
  echo "正式版のタグ（v3.1.1 の形）を指定してください: $tag" >&2
  exit 2
fi
if [[ ! "$expected_commit" =~ ^[0-9a-f]{40}$ ]]; then
  echo "コミットは40桁の SHA で指定してください: $expected_commit" >&2
  exit 2
fi

work_dir="$(mktemp -d)"
trap 'rm -rf -- "$work_dir"' EXIT
source_dir="$work_dir/azooKey"
staging_dir="$work_dir/upstream"

echo "==> $upstream_url の $tag を取得します（サブモジュールは取りません）"
git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$tag" --no-recurse-submodules \
  "$upstream_url" "$source_dir"
commit="$(git -C "$source_dir" rev-parse HEAD)"
echo "コミット: $commit"
if [[ "$commit" != "$expected_commit" ]]; then
  echo "$tag の指すコミット（$commit）が指定したコミット（$expected_commit）と違います。何も書き換えていません。" >&2
  exit 1
fi

echo "==> files.txt のファイルを写します"
mkdir -p "$staging_dir"
count=0
while IFS= read -r path || [[ -n "$path" ]]; do
  [[ -z "$path" || "$path" == \#* ]] && continue
  if [[ "$path" == /* || "$path" == *..* ]]; then
    echo "files.txt に使えないパスがあります: $path" >&2
    exit 1
  fi
  # シンボリックリンクは、取得したリポジトリの外を指して写してしまうおそれがあるため拒む
  if [[ -L "$source_dir/$path" ]]; then
    echo "$tag の files.txt のファイルがシンボリックリンクです: $path" >&2
    exit 1
  fi
  if [[ ! -f "$source_dir/$path" ]]; then
    echo "$tag に files.txt のファイルがありません: $path" >&2
    exit 1
  fi
  mkdir -p "$staging_dir/$(dirname -- "$path")"
  cp -- "$source_dir/$path" "$staging_dir/$path"
  count=$((count + 1))
done <"$vendor_dir/files.txt"
echo "$count ファイル"
if [[ -L "$source_dir/LICENSE" || ! -f "$source_dir/LICENSE" ]]; then
  echo "$tag に LICENSE（通常のファイル）がありません。" >&2
  exit 1
fi
cp -- "$source_dir/LICENSE" "$work_dir/LICENSE"

# 変換エンジン（AzooKeyKanaKanjiConverter）の revision は、上流の AzooKeyCore が固定しているものを使う（パッチを当てる前に読む）
converter_revision="$(sed -nE 's/.*AzooKeyKanaKanjiConverter", revision: "([0-9a-f]{40})".*/\1/p' \
  "$staging_dir/AzooKeyCore/Package.swift")"
if [[ -z "$converter_revision" || "$converter_revision" == *$'\n'* ]]; then
  echo "AzooKeyCore/Package.swift から変換エンジンの revision を1つに読み取れません。" >&2
  exit 1
fi
echo "変換エンジンの revision: $converter_revision"

echo "==> patches/ を当てます"
shopt -s nullglob
for patch in "$vendor_dir"/patches/*.patch; do
  echo "--> $(basename -- "$patch")"
  if ! git -C "$staging_dir" apply --whitespace=nowarn -- "$patch"; then
    echo "パッチが当たりません: Vendor/azooKey/patches/$(basename -- "$patch")（upstream/ は書き換えていません）" >&2
    exit 1
  fi
done

echo "==> Vendor/azooKey/ に反映します"
rm -rf -- "$vendor_dir/upstream"
mv -- "$staging_dir" "$vendor_dir/upstream"
mv -- "$work_dir/LICENSE" "$vendor_dir/LICENSE"
upstream_md="$vendor_dir/UPSTREAM.md"
if [[ -f "$upstream_md" ]]; then
  # sed -i は macOS（BSD）と ubuntu（GNU, GitHub Actions）で書き方が違うため、書き出してから置き換える
  sed -E \
    -e "s/^(- タグ：)\`[^\`]*\`/\1\`$tag\`/" \
    -e "s/^(- コミット：)\`[0-9a-f]*\`/\1\`$commit\`/" \
    -e "s/^(- 変換エンジンの revision：)\`[0-9a-f]*\`/\1\`$converter_revision\`/" \
    "$upstream_md" >"$work_dir/UPSTREAM.md"
  mv -- "$work_dir/UPSTREAM.md" "$upstream_md"
fi

echo "完了しました。git diff -- Vendor/azooKey で変更を確かめてください。"
echo "変換エンジンの revision が変わったときは、次も見直してください:"
echo "  - THIRD_PARTY_NOTICES.md と Apps/iOS/Package.resolved"
echo "  - Vendor/azooKey/UPSTREAM.md の標準辞書のコミット（変換エンジンのサブモジュール azooKey_dictionary_storage のコミット。scripts/verify.sh ios が照らし合わせる）"
echo "  - Apps/iOS/AzooKeyDictionary-outputs.xcfilelist（取得した azooKey_dictionary_storage/Dictionary のファイルの一覧から作り直す）"
