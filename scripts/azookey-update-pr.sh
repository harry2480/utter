#!/usr/bin/env bash
# azooKey の新しい正式版を取り込む PR を作る（iOS-IME-09）。.github/workflows/azookey-update.yml から呼ぶ。自動ではマージしない。
#
#   scripts/azookey-update-pr.sh [tag]
#
# 1. タグを決める（指定がなければ azooKey の GitHub Releases の prerelease でない最新版）。
#    Vendor/azooKey/UPSTREAM.md のタグと同じなら何もしない。同じタグの PR か Issue が開いていれば2つ目を作らない
# 2. タグをコミットの SHA に解決し、scripts/update-azookey.sh <tag> <commit> で Vendor/azooKey/ を作り直す
# 3. scripts/check-keyboard-network-sources.sh で送る API がないことを確かめる
# 4. ブランチ deps/azookey-<tag> にコミットして push し、PR（dependencies・loop:human）を作って、そのブランチで CI を起動する
# パッチが当たらない・送る API が見つかったときは、PR を作らずに理由を書いた Issue（dependencies・loop:human）を作る。
# Actions に PR の作成が許されていない（リポジトリの設定）ときは、push したブランチから PR を作るよう案内する Issue を作る。
#
# 上流のコードはビルドも実行もしない（取得して写し、パッチを当てるだけ）。
#
# 環境変数:
#   GH_TOKEN           gh が使うトークン（Actions では GITHUB_TOKEN）
#   GITHUB_REPOSITORY  PR・Issue を作るリポジトリ（owner/name）。未設定なら gh が作業コピーから決める
#   AZOOKEY_UPDATE_DRY_RUN=1  push・PR・Issue・CI の起動をせず、作るものを表示する（手元で試すとき）
set -euo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

upstream_repo="azooKey/azooKey"
upstream_md="Vendor/azooKey/UPSTREAM.md"
labels="dependencies,loop:human"
dry_run="${AZOOKEY_UPDATE_DRY_RUN:-0}"
# 手元では作業コピーのリポジトリを使う。macOS の bash 3.2 は set -u で空の配列を展開できないため、必ず値を入れる
repository="${GITHUB_REPOSITORY:-$(gh repo view --json nameWithOwner --jq .nameWithOwner)}"
repo_args=(--repo "$repository")

work_dir="$(mktemp -d)"
trap 'rm -rf -- "$work_dir"' EXIT

# UPSTREAM.md の「- <見出し>：`値`」の値を読む
recorded() {
  sed -nE "s/^- $1：\`([^\`]*)\`.*/\\1/p" "$upstream_md" | head -n 1
}

# 書き込む gh の操作。試すときは表示だけにする
write_gh() {
  if [[ "$dry_run" == 1 ]]; then
    echo "[dry-run] gh $*"
    return 0
  fi
  gh "$@"
}

# 取り込めなかった理由の Issue を作る（$1=タイトル, $2=本文のファイル）
open_issue() {
  if [[ "$dry_run" == 1 ]]; then
    echo "[dry-run] Issue を作ります: $1"
    cat -- "$2"
    return 0
  fi
  gh issue create "${repo_args[@]}" --title "$1" --body-file "$2" --label "$labels"
}

# --- 1. タグを決める ---
# 指定されたタグは、API のパスに入れる前に形を確かめる
is_release_tag() {
  [[ "$1" =~ ^v[0-9]+(\.[0-9]+)*$ ]]
}
requested_tag="${1:-}"
if [[ -n "$requested_tag" ]]; then
  if ! is_release_tag "$requested_tag"; then
    echo "正式版のタグ（v3.1.1 の形）を指定してください: $requested_tag" >&2
    exit 1
  fi
  tag="$requested_tag"
  prerelease="$(gh api "repos/$upstream_repo/releases/tags/$tag" --jq '.prerelease')"
  if [[ "$prerelease" != false ]]; then
    echo "$tag は azooKey の正式版のリリースではありません（prerelease: $prerelease）。" >&2
    exit 1
  fi
else
  # releases/latest は draft と prerelease を除いた最新のリリースを返す
  tag="$(gh api "repos/$upstream_repo/releases/latest" --jq '.tag_name')"
fi
if ! is_release_tag "$tag"; then
  echo "正式版のタグ（v3.1.1 の形）ではありません: $tag" >&2
  exit 1
fi

old_tag="$(recorded タグ)"
old_commit="$(recorded コミット)"
old_revision="$(recorded '変換エンジンの revision')"
echo "記録しているタグ: ${old_tag:-不明}、取り込む候補: $tag"
if [[ "$tag" == "$old_tag" ]]; then
  echo "取り込み済みの版です。何もしません。"
  exit 0
fi
# 古い系統の修正版が後から最新のリリースになっても、前の版へ戻す PR は作らない
if [[ -n "$old_tag" ]] \
  && [[ "$(printf '%s\n' "${old_tag#v}" "${tag#v}" | sort -V | tail -n 1)" != "${tag#v}" ]]; then
  echo "$tag は取り込み済みの $old_tag より古い版です。何もしません。"
  exit 0
fi

branch="deps/azookey-$tag"
pr_title="依存: azooKey $tag を取り込む（iOS-IME-09）"
issue_title="依存: azooKey $tag を取り込めない（iOS-IME-09）"
open_prs="$(gh pr list "${repo_args[@]}" --state open --head "$branch" --json number --jq 'length')"
open_issues="$(gh issue list "${repo_args[@]}" --state open --label dependencies --limit 100 --json title \
  --jq "[.[] | select(.title | contains(\"azooKey $tag \"))] | length")"
if [[ "$open_prs" != 0 || "$open_issues" != 0 ]]; then
  echo "$tag の PR か Issue が開いています（PR: $open_prs、Issue: $open_issues）。2つ目は作りません。"
  exit 0
fi

# --- 2. タグをコミットに解決して作り直す ---
# タグとして解決する（同じ名前のブランチと取り違えない）。注釈付きのタグは ^{} の行がコミットを指す
tag_refs="$(git ls-remote --tags "https://github.com/$upstream_repo.git" "refs/tags/$tag" "refs/tags/$tag^{}")"
commit="$(awk -v ref="refs/tags/$tag^{}" '$2 == ref { print $1 }' <<<"$tag_refs")"
if [[ -z "$commit" ]]; then
  commit="$(awk -v ref="refs/tags/$tag" '$2 == ref { print $1 }' <<<"$tag_refs")"
fi
if [[ ! "$commit" =~ ^[0-9a-f]{40}$ ]]; then
  echo "$tag をコミットの SHA に解決できません: $commit" >&2
  exit 1
fi
echo "$tag のコミット: $commit"

release_url="https://github.com/$upstream_repo/releases/tag/$tag"
update_log="$work_dir/update.log"
if ! scripts/update-azookey.sh "$tag" "$commit" >"$update_log" 2>&1; then
  cat -- "$update_log"
  {
    echo "azooKey の正式版 [$tag]($release_url)（コミット \`$commit\`）を、取り込みのスクリプトで作り直せませんでした。PR は作っていません。"
    echo
    echo "## 理由"
    echo
    echo "\`scripts/update-azookey.sh $tag $commit\` が失敗しました。当たらないパッチ・見つからないファイルは次の出力の最後にあります。"
    echo
    echo '```'
    tail -n 40 -- "$update_log"
    echo '```'
    echo
    echo "## 次にすること"
    echo
    echo "- [ ] 当たらないパッチ（\`Vendor/azooKey/patches/\`）を新しい版に合わせて直すか、\`Vendor/azooKey/files.txt\` を直す"
    echo "- [ ] 手元で \`scripts/update-azookey.sh $tag $commit\` を実行して PR を作る（手順は docs/ビルド・配布規約.md）"
    echo
    echo "GitHub Actions（\`.github/workflows/azookey-update.yml\`）が作った Issue です。"
  } >"$work_dir/issue.md"
  open_issue "$issue_title" "$work_dir/issue.md"
  exit 0
fi
cat -- "$update_log"

# --- 3. 送る API がないことを確かめる ---
network_log="$work_dir/network.log"
if ! scripts/check-keyboard-network-sources.sh >"$network_log" 2>&1; then
  cat -- "$network_log"
  {
    echo "azooKey の正式版 [$tag]($release_url)（コミット \`$commit\`）を取り込むと、キーボード拡張に送る API が入ります（iAC-14）。PR は作っていません。"
    echo
    echo "## 理由"
    echo
    echo "\`scripts/check-keyboard-network-sources.sh\` が次の箇所を見つけました。"
    echo
    echo '```'
    tail -n 40 -- "$network_log"
    echo '```'
    echo
    echo "## 次にすること"
    echo
    echo "- [ ] 上流の変更を読み、送る機能を外すパッチ（\`Vendor/azooKey/patches/0002-remove-network.patch\` など）を足す"
    echo "- [ ] 手元で \`scripts/update-azookey.sh $tag $commit\` を実行して PR を作る（手順は docs/ビルド・配布規約.md）"
    echo
    echo "GitHub Actions（\`.github/workflows/azookey-update.yml\`）が作った Issue です。"
  } >"$work_dir/issue.md"
  open_issue "$issue_title" "$work_dir/issue.md"
  exit 0
fi
cat -- "$network_log"

new_revision="$(recorded '変換エンジンの revision')"

# --- 4. コミットして PR を作る ---
git switch --quiet -C "$branch"
git add -A -- Vendor/azooKey
if git diff --cached --quiet; then
  echo "作り直しても差分がありません。何もしません。"
  exit 0
fi
git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
  commit --quiet -m "依存: azooKey を $tag に更新する（iOS-IME-09）

$release_url
コミット: $old_commit → $commit
変換エンジンの revision: $old_revision → $new_revision"
git --no-pager log --oneline -1

{
  echo "## 概要"
  echo
  echo "azooKey の正式版 [$tag]($release_url) を \`Vendor/azooKey/\` に取り込みます（iOS-IME-09）。"
  echo "GitHub Actions（\`.github/workflows/azookey-update.yml\`）が \`scripts/update-azookey.sh $tag $commit\` で作った PR です。**自動ではマージしません。** 人が確かめてからマージしてください。"
  echo
  echo "## 変わる範囲"
  echo
  echo "| | 前 | 新しい |"
  echo "|---|---|---|"
  echo "| タグ | \`$old_tag\` | \`$tag\` |"
  echo "| コミット | \`$old_commit\` | \`$commit\` |"
  echo "| 変換エンジンの revision | \`$old_revision\` | \`$new_revision\` |"
  echo
  echo "- 上流の差分: https://github.com/$upstream_repo/compare/$old_commit...$commit"
  if [[ "$old_revision" == "$new_revision" ]]; then
    echo "- 変換エンジンの revision は変わりません。"
  else
    echo "- 変換エンジンの差分: https://github.com/azooKey/AzooKeyKanaKanjiConverter/compare/$old_revision...$new_revision"
  fi
  echo "- パッチ（\`Vendor/azooKey/patches/\`）はすべて当たり、キーボード拡張と \`Vendor/\` のソースに送る API はありません（\`scripts/check-keyboard-network-sources.sh\`）。"
  echo
  echo "## 人が確かめること"
  echo
  echo "- [ ] CI が通る（このワークフローがブランチ \`$branch\` で起動した CI の結果が、この PR のチェックに出る）"
  echo "- [ ] 上流の差分に、新しい通信・入力した文字の出力（\`print\` など）・送る経路がない（\`Vendor/azooKey/upstream/\` の差分と上流の差分を読む）"
  if [[ "$old_revision" != "$new_revision" ]]; then
    echo "- [ ] 変換エンジンの revision が変わったので、下の項目を直すまで CI（\`検証（ios）\`）は失敗する見込み。\`THIRD_PARTY_NOTICES.md\`・\`Apps/iOS/Package.resolved\`・\`Vendor/azooKey/UPSTREAM.md\` の標準辞書のコミット・\`Apps/iOS/AzooKeyDictionary-outputs.xcfilelist\` を見直す（\`scripts/verify.sh ios\` が標準辞書のコミットを照らし合わせる）"
  fi
  echo "- [ ] 必要なら実機でキーボードの文字の面（入力・変換・候補）を確かめる"
} >"$work_dir/pr.md"

if [[ "$dry_run" == 1 ]]; then
  echo "[dry-run] git push --force origin HEAD:refs/heads/$branch"
  echo "[dry-run] PR を作ります: $pr_title"
  cat -- "$work_dir/pr.md"
else
  # 閉じた PR のブランチが残っていれば、作り直した内容で上書きする
  git push --quiet --force origin "HEAD:refs/heads/$branch"
  if ! gh pr create "${repo_args[@]}" --base main --head "$branch" --title "$pr_title" \
    --body-file "$work_dir/pr.md" --label "$labels" 2>"$work_dir/pr-create.log"; then
    cat -- "$work_dir/pr-create.log" >&2
    # 設定で許されていないとき以外（一時的な API の失敗など）は、ワークフローを失敗させて人が気づけるようにする
    if ! grep -qi 'not permitted to create or approve pull requests' -- "$work_dir/pr-create.log"; then
      exit 1
    fi
    # リポジトリの設定（Settings → Actions → General の「Allow GitHub Actions to create and approve pull requests」）が
    # オフだと、GITHUB_TOKEN では PR を作れない。ブランチは push したので、人が PR を作れるよう Issue で案内する
    {
      echo "azooKey の正式版 [$tag]($release_url) を取り込んだブランチ \`$branch\` を push しましたが、PR を作れませんでした。"
      echo "リポジトリの設定で GitHub Actions に PR の作成が許されていない可能性があります（Settings → Actions → General）。"
      echo
      echo "- [ ] ブランチ \`$branch\` から main への PR を作る（本文は次のとおり）"
      echo
      cat -- "$work_dir/pr.md"
      echo
      echo "GitHub Actions（\`.github/workflows/azookey-update.yml\`）が作った Issue です。"
    } >"$work_dir/issue.md"
    gh issue create "${repo_args[@]}" --title "依存: azooKey $tag の PR を作る（iOS-IME-09）" \
      --body-file "$work_dir/issue.md" --label "$labels"
  fi
fi
# GITHUB_TOKEN で作った PR・push では pull_request の CI が動かないため、workflow_dispatch で起動する。
# 結果は同じコミットのチェックとして PR に出る
write_gh workflow run ci.yml "${repo_args[@]}" --ref "$branch"
