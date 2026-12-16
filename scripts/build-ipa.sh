#!/usr/bin/env bash
# iOS アプリ（キーボード拡張を含む）を SideStore で入れるための IPA にする。
# 署名は SideStore が iPhone 上で付け直すので、ここでは開発用署名もプロファイルも使わない。
#
# SideStore（無料の Apple ID）は、署名し直すときに次を書き換える。
#   - Bundle ID は <元の ID>.<Team ID>（拡張はアプリの ID の後ろに続ける）
#   - App Group は <元の ID>.<Team ID>。どれを使うかは、バイナリの署名に入っている Entitlement から読む
#   - アプリの Info.plist に書いた App Group ID は書き換えない
# そのため App Group を使う設定のときは、Entitlement（元の ID）を ad-hoc 署名で埋め込み、
# Info.plist の App Group ID は書き換え後の値にする。
#
# 使い方: scripts/build-ipa.sh [--team <SideStore で使う Apple ID の Team ID>] [--allow-behind]
#   --team を省くと Config/Local.xcconfig の DEVELOPMENT_TEAM を使う（SideStore に同じ Apple ID でサインインする前提）。
#   成果物は build/ipa/public/utter.ipa。配るときは scripts/serve-ipa.sh。
set -euo pipefail

usage() {
  echo "使い方: scripts/build-ipa.sh [--team <Team ID>] [--allow-behind]" >&2
}

team=""
allow_behind=false
while (($# > 0)); do
  case "$1" in
    --team)
      if (($# < 2)); then
        usage
        exit 2
      fi
      team="$2"
      shift 2
      ;;
    --allow-behind)
      allow_behind=true
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      usage
      exit 2
      ;;
  esac
done

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

if [[ ! -f Config/Local.xcconfig ]]; then
  echo "Config/Local.xcconfig がありません。Config/Local.xcconfig.example をコピーして書き換えてください。" >&2
  exit 1
fi

# main で直した不具合が残った版を配らない（理由は scripts/install-ios-device.sh と同じ）
git fetch --quiet origin +refs/heads/main:refs/remotes/origin/main
if [[ "$allow_behind" != true ]] && ! git merge-base --is-ancestor origin/main HEAD; then
  echo "このブランチは最新の origin/main を含んでいません。取り込むか --allow-behind を付けてください。" >&2
  exit 1
fi

derived_data="build/ipa/derived"
echo "==> プロジェクトを生成"
xcodegen generate --spec Apps/iOS/project.yml --quiet

echo "==> 署名なしでビルド（$(git rev-parse --short HEAD)）"
xcodebuild \
  -project Apps/iOS/Utter.xcodeproj \
  -scheme UtteriOS \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$derived_data" \
  CODE_SIGNING_ALLOWED=NO \
  -quiet build

built="$derived_data/Build/Products/Release-iphoneos/utter.app"
if [[ ! -d "$built" ]]; then
  echo "ビルド成果物が見つかりません: $built" >&2
  exit 1
fi

# 前回の作業用ディレクトリはゴミ箱へ移す
work="build/ipa/stage"
if [[ -e "$work" ]]; then
  /usr/bin/trash "$work"
fi
mkdir -p "$work/Payload"
ditto "$built" "$work/Payload/utter.app"
app="$work/Payload/utter.app"
appex="$app/PlugIns/UtterKeyboard.appex"

plist_value() {
  /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true
}

group="$(plist_value "$app/Info.plist" UtterAppGroupIdentifier)"
entitlements="build/ipa/entitlements.plist"
if [[ -n "$group" ]]; then
  if [[ -z "$team" ]]; then
    team="$(sed -nE 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*([A-Z0-9]+).*/\1/p' Config/Local.xcconfig | tail -n 1)"
  fi
  if [[ ! "$team" =~ ^[A-Z0-9]{10}$ ]]; then
    echo "Team ID が分かりません。--team で指定してください。" >&2
    exit 1
  fi
  plutil -create xml1 "$entitlements"
  /usr/libexec/PlistBuddy \
    -c 'Add :com.apple.security.application-groups array' \
    -c "Add :com.apple.security.application-groups:0 string $group" \
    "$entitlements" >/dev/null
  /usr/libexec/PlistBuddy -c "Set :UtterAppGroupIdentifier $group.$team" "$app/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :UtterAppGroupID $group.$team" "$appex/Info.plist"
fi

# 拡張を先に、アプリを後に署名する（アプリの署名は中の拡張を含むため）
for bundle in "$appex" "$app"; do
  if [[ -n "$group" ]]; then
    codesign --force --sign - --generate-entitlement-der --entitlements "$entitlements" "$bundle"
  else
    codesign --force --sign - "$bundle"
  fi
done

output="build/ipa/public"
mkdir -p "$output"
ditto -c -k --norsrc --keepParent "$work/Payload" "$output/utter.ipa"

built_at="$(TZ=Asia/Tokyo date '+%Y-%m-%d %H:%M JST')"
revision="$(git rev-parse --short HEAD)"
[[ -z "$(git status --porcelain)" ]] || revision="$revision（未コミットの変更あり）"
cat >"$output/index.html" <<HTML
<!DOCTYPE html>
<html lang="ja">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>utter</title>
<p><a href="utter.ipa" download>utter.ipa をダウンロード</a></p>
<p>$revision / $built_at</p>
</html>
HTML

echo "作りました: $output/utter.ipa（$revision）"
