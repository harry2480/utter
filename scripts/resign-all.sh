#!/usr/bin/env bash
# 開発用署名（無料の Personal Team は約7日で失効）のアプリを、対応する全 OS でまとめて署名し直して入れ直す。
# 中身は OS ごとの既存のスクリプト（macOS は build-local.sh、iOS は install-ios-device.sh）を順に呼ぶだけ。
# ある OS で失敗しても残りの OS は続け、最後に OS ごとの結果と新しい失効日（JST）を出す。
#
# Xcode は、手元にまだ有効なプロファイルがあればそれを使い回す。そのため失効の前に署名し直しても、
# 失効日は延びない。延ばすときは --renew を付け、手元のプロファイルをゴミ箱へ移してから新しく作らせる。
#
# 使い方: scripts/resign-all.sh [--status] [--only <OS>[,<OS>...]] [--renew] [--allow-behind] [--list] [-- <iOS の端末の UDID>]
#   --status   署名し直さずに、今入っているアプリの失効日だけを出す
#   --only     指定した OS だけを署名し直す（例: --only ios）
#   --renew    署名の前に、その OS の手元のプロファイル（Bundle ID が一致するものだけ）をゴミ箱へ移し、新しく作らせる
#   --allow-behind  最新の origin/main を含まない版でも入れる（install-ios-device.sh に渡す）。
#              署名を延ばすだけで、今入っている版（統合ブランチ）をそのまま入れ直すときに使う
#   --list     対応している OS の名前を出す
#   -- の後の値は iOS の端末の UDID（install-ios-device.sh の -d に渡す。省くと実機が1台のときにそれを使う）
#
# OS を足すとき（例: visionOS）:
#   1. 下の PLATFORMS に名前を足す
#   2. 次の4つの関数を書く
#      platform_<名前>_label     表示名
#      platform_<名前>_profile   入れたアプリの埋め込みプロファイルのパス
#      platform_<名前>_app_ids   その OS のアプリ・拡張の Bundle ID（接頭辞のあと。1行に1つ）
#      platform_<名前>_resign    ビルドして署名し、入れる（OS ごとのスクリプトを呼ぶ）
#   3. .claude/skills/resign-all/SKILL.md の対応表に1行足す
set -euo pipefail

PLATFORMS=(macos ios)

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$repo_root"

ios_device=""
allow_behind=false

# --- macOS ----------------------------------------------------------------
platform_macos_label() { echo "macOS"; }
platform_macos_profile() { echo "$HOME/Applications/utter.app/Contents/embedded.provisionprofile"; }
platform_macos_app_ids() { echo "mac"; }
platform_macos_resign() {
  # 許可（TCC）を引き継ぐため、毎回同じ場所（~/Applications/utter.app）に置き換えて入れる。
  # 起動中なら build-local.sh が止める（終了は利用者に頼む）
  scripts/build-local.sh --install --replace
}

# --- iOS ------------------------------------------------------------------
platform_ios_label() { echo "iOS"; }
platform_ios_profile() {
  local product="Build/Products/Debug-iphoneos/utter.app/embedded.mobileprovision"
  # 置き場所を build/device.noindex に変える前に入れたものは、次に入れ直すまで元の場所から読む
  if [[ ! -f "$repo_root/build/device.noindex/$product" && -f "$repo_root/build/device/$product" ]]; then
    echo "$repo_root/build/device/$product"
  else
    echo "$repo_root/build/device.noindex/$product"
  fi
}
platform_ios_app_ids() { printf '%s\n' ios ios.keyboard ios.share; }
platform_ios_resign() {
  local args=()
  if [[ -n "$ios_device" ]]; then
    args+=(-d "$ios_device")
  fi
  if [[ "$allow_behind" == true ]]; then
    args+=(--allow-behind)
  fi
  scripts/install-ios-device.sh ${args[@]+"${args[@]}"}
}

# --------------------------------------------------------------------------

usage() {
  echo "使い方: scripts/resign-all.sh [--status] [--only <OS>[,<OS>...]] [--renew] [--allow-behind] [--list] [-- <iOS の端末の UDID>]" >&2
}

is_platform() {
  local name="$1" platform
  for platform in "${PLATFORMS[@]}"; do
    [[ "$platform" == "$name" ]] && return 0
  done
  return 1
}

# プロファイルの中の値（plist のキー）を出す。読めなければ何も出さずに失敗する
profile_value() {
  security cms -D -i "$1" 2>/dev/null | plutil -extract "$2" raw -o - - 2>/dev/null
}

# 埋め込みプロファイルの失効日（UTC の ISO 形式）。なければ空
expiry_raw() {
  [[ -f "$1" ]] || return 0
  profile_value "$1" ExpirationDate || true
}

# 埋め込みプロファイルの失効日を JST で出す。読めなければ理由を出す
expiry_of() {
  local profile="$1" expiry
  if [[ ! -f "$profile" ]]; then
    echo "入っているアプリが見つかりません（$profile）"
    return 0
  fi
  expiry="$(expiry_raw "$profile")"
  if [[ -z "$expiry" ]]; then
    echo "失効日を読めません（$profile）"
    return 0
  fi
  python3 -I - "$expiry" <<'PY'
import datetime
import sys

expiry = datetime.datetime.strptime(sys.argv[1], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
jst = datetime.timezone(datetime.timedelta(hours=9))
left = expiry - datetime.datetime.now(datetime.timezone.utc)
days = left.total_seconds() / 86400
state = "失効済み" if days < 0 else f"残り {days:.1f} 日"
print(f"{expiry.astimezone(jst):%Y-%m-%d %H:%M} JST に失効（{state}）")
PY
}

# Config/Local.xcconfig の Bundle ID の接頭辞（build-local.sh と同じ読み方）
bundle_prefix() {
  sed -n 's|^[[:space:]]*UTTER_BUNDLE_ID_PREFIX[[:space:]]*=[[:space:]]*||p' Config/Local.xcconfig 2>/dev/null |
    sed -e 's|//.*$||' -e 's/[[:space:]]*$//' | tail -n 1
}

# その OS の手元のプロファイル（Xcode が使い回すもの）をゴミ箱へ移す。
# application-identifier が「<Team ID>.<接頭辞>.<その OS の Bundle ID>」に一致するものだけを移す
renew_profiles() {
  local platform="$1" prefix dir file app_id suffix moved=0
  prefix="$(bundle_prefix)"
  if [[ -z "$prefix" ]]; then
    echo "Config/Local.xcconfig の UTTER_BUNDLE_ID_PREFIX を読めないため、プロファイルを移せません。" >&2
    return 1
  fi
  for dir in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" "$HOME/Library/MobileDevice/Provisioning Profiles"; do
    [[ -d "$dir" ]] || continue
    for file in "$dir"/*.mobileprovision "$dir"/*.provisionprofile; do
      [[ -f "$file" ]] || continue
      app_id="$(profile_value "$file" Entitlements.application-identifier ||
        profile_value "$file" Entitlements.com\\.apple\\.application-identifier || true)"
      [[ -n "$app_id" ]] || continue
      while IFS= read -r suffix; do
        if [[ "${app_id#*.}" == "$prefix.$suffix" ]]; then
          echo "ゴミ箱へ移す: $app_id（$(basename "$file")）"
          trash "$file"
          moved=$((moved + 1))
          break
        fi
      done < <("platform_${platform}_app_ids")
    done
  done
  echo "移したプロファイル: ${moved} 件"
}

status_only=false
renew=false
selected=("${PLATFORMS[@]}")
while (($# > 0)); do
  case "$1" in
    --status)
      status_only=true
      shift
      ;;
    --only)
      if (($# < 2)); then
        usage
        exit 2
      fi
      IFS=',' read -r -a selected <<<"$2"
      shift 2
      ;;
    --renew)
      renew=true
      shift
      ;;
    --allow-behind)
      allow_behind=true
      shift
      ;;
    --list)
      printf '%s\n' "${PLATFORMS[@]}"
      exit 0
      ;;
    --)
      if (($# != 2)); then
        usage
        exit 2
      fi
      ios_device="$2"
      shift 2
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

for platform in "${selected[@]}"; do
  if ! is_platform "$platform"; then
    echo "対応していない OS です: $platform（対応: ${PLATFORMS[*]}）" >&2
    exit 2
  fi
done

if [[ "$status_only" == true ]]; then
  for platform in "${selected[@]}"; do
    echo "$("platform_${platform}_label"): $(expiry_of "$("platform_${platform}_profile")")"
  done
  exit 0
fi

echo "==> 署名し直す版: $(git rev-parse --short HEAD)（$(git branch --show-current)）"
results=()
failed=0
for platform in "${selected[@]}"; do
  label="$("platform_${platform}_label")"
  profile="$("platform_${platform}_profile")"
  echo
  echo "======== $label ========"
  before="$(expiry_raw "$profile")"
  if [[ "$renew" == true ]] && ! renew_profiles "$platform"; then
    results+=("$label: 失敗（プロファイルを移せませんでした）")
    failed=$((failed + 1))
    continue
  fi
  if "platform_${platform}_resign"; then
    # 入れ直した後は、置き場所が変わっていることがある
    profile="$("platform_${platform}_profile")"
    line="$label: 成功 — $(expiry_of "$profile")"
    if [[ -n "$before" && "$(expiry_raw "$profile")" == "$before" ]]; then
      line+=" ※失効日は延びていません（手元のプロファイルを使い回しました。延ばすときは --renew）"
    fi
    results+=("$line")
  else
    results+=("$label: 失敗（上の出力を見てください）")
    failed=$((failed + 1))
  fi
done

echo
echo "======== 結果 ========"
printf '%s\n' "${results[@]}"
if ((failed > 0)); then
  exit 1
fi
