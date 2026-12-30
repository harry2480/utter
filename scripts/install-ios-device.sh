#!/usr/bin/env bash
# iOS アプリ（キーボード拡張を含む）を開発用署名でビルドし、つないだ iPhone に入れる。
#
# 入れる前に、今のブランチが最新の origin/main を含んでいるかを確かめ、含んでいなければ止める。
# main より前に切ったブランチには、後から main で直した不具合が残っている。それを実機に入れると、
# 直したはずのクラッシュがまた起きる（#387 の後、修正を取り込む前のブランチを入れてキーボードが落ちた）。
# 意図して古い版を入れるときだけ --allow-behind を付ける。
#
# 使い方: scripts/install-ios-device.sh [-d <端末の UDID>] [--allow-behind]
#   -d を省くと、ペアリング済みの実機（シミュレータ以外の iOS 端末）がちょうど1台のときにそれを使う。
#   成果物は build/device.noindex/Build/Products/Debug-iphoneos/utter.app。
#   入れた後に、キーボード拡張のバイナリの UUID を出す。クラッシュログ（.ips の usedImages）と比べると、
#   どのビルドで落ちたかが分かる。
set -euo pipefail

usage() {
  echo "使い方: scripts/install-ios-device.sh [-d <端末の UDID>] [--allow-behind]" >&2
}

device=""
allow_behind=false
while (($# > 0)); do
  case "$1" in
    -d)
      if (($# < 2)); then
        usage
        exit 2
      fi
      device="$2"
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

if ! xcodebuild -version >/dev/null 2>&1; then
  echo "xcodebuild を実行できません。Xcode を導入し、xcode-select か DEVELOPER_DIR で Xcode を指定してください。" >&2
  exit 1
fi
if [[ ! -f Config/Local.xcconfig ]]; then
  echo "Config/Local.xcconfig がありません。Config/Local.xcconfig.example をコピーして Team ID などを書いてください。" >&2
  exit 1
fi

echo "==> 最新の main を含んでいるか確かめる"
# 取得先を明示する（remote.origin.fetch が main を含まない設定でも origin/main を更新するため）
git fetch --quiet origin +refs/heads/main:refs/remotes/origin/main
# shallow clone では祖先をたどれず、main を取り込んでいても止まるため、履歴を補ってから確かめる
if [[ "$(git rev-parse --is-shallow-repository)" == true ]]; then
  # 既定の refspec は今のブランチを指すことがあり、そのブランチが origin で消えていると失敗するため、main を明示する
  git fetch --quiet --unshallow origin +refs/heads/main:refs/remotes/origin/main
fi
if ! git merge-base --is-ancestor origin/main HEAD; then
  behind="$(git rev-list --count HEAD..origin/main)"
  if [[ "$allow_behind" == true ]]; then
    echo "注意: origin/main より ${behind} コミット遅れています（--allow-behind のため続けます）。" >&2
  else
    echo "このブランチは origin/main より ${behind} コミット遅れています。main で直した不具合が残っているおそれがあります。" >&2
    echo "git merge origin/main で取り込んでから入れてください（意図して古い版を入れるときだけ --allow-behind）。" >&2
    exit 1
  fi
fi
if [[ -n "$(git status --porcelain)" ]]; then
  echo "注意: コミットしていない変更があります。その変更も含めてビルドします。" >&2
fi

if [[ -z "$device" ]]; then
  devices_json="$(mktemp)"
  trap 'rm -f "$devices_json"' EXIT
  xcrun devicectl list devices --json-output "$devices_json" >/dev/null
  candidates="$(
    python3 -I - "$devices_json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as file:
    devices = json.load(file)["result"]["devices"]
for device in devices:
    hardware = device.get("hardwareProperties", {})
    pairing = device.get("connectionProperties", {}).get("pairingState")
    if hardware.get("reality") == "physical" and hardware.get("platform") == "iOS" and pairing == "paired":
        print(hardware.get("udid", ""))
PY
  )"
  count="$(grep -c . <<<"$candidates" || true)"
  if [[ "$count" != 1 ]]; then
    echo "ペアリング済みの iPhone が ${count} 台見つかりました。-d で UDID を指定してください（xcrun devicectl list devices）。" >&2
    exit 1
  fi
  device="$candidates"
fi

# .noindex で終わる名前は Spotlight の対象にならない（macOS の utter と並んで出ないようにする）
derived_data="build/device.noindex"
echo "==> プロジェクトを生成"
xcodegen generate --spec Apps/iOS/project.yml --quiet

echo "==> 開発用署名でビルド（$(git rev-parse --short HEAD)）"
xcodebuild \
  -project Apps/iOS/Utter.xcodeproj \
  -scheme UtteriOS \
  -configuration Debug \
  -destination "id=$device" \
  -derivedDataPath "$derived_data" \
  -allowProvisioningUpdates \
  -quiet build

app="$derived_data/Build/Products/Debug-iphoneos/utter.app"
if [[ ! -d "$app" ]]; then
  echo "ビルド成果物が見つかりません: $app" >&2
  exit 1
fi

scripts/unregister-build-app.sh "$app"

echo "==> iPhone に入れる"
xcrun devicectl device install app --device "$device" "$app" >/dev/null

echo "入れました: $(git rev-parse --short HEAD)（$(git branch --show-current)）"
for binary in "$app"/PlugIns/UtterKeyboard.appex/UtterKeyboard "$app"/PlugIns/UtterKeyboard.appex/UtterKeyboard.debug.dylib; do
  [[ -f "$binary" ]] || continue
  echo "キーボード拡張の UUID: $(dwarfdump --uuid "$binary" | awk '{print $2}') ($(basename "$binary"))"
done
