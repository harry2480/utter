#!/usr/bin/env bash
# 自前ビルド（AC-13）: 開発者（maintainer）の秘密情報なしで、各自の Apple ID の開発用署名（Apple Development）で
# macOS アプリをビルドする。Team ID と Bundle ID の接頭辞は Config/Local.xcconfig（gitignore 済み）から読む。
# 同じ Local.xcconfig・同じ証明書でビルドし続ければ、Accessibility・マイク等の許可（TCC）は再ビルドで外れない
# （docs/ビルド・配布規約.md「自前ビルド（固定の開発用署名）」）。
#
# 使い方: scripts/build-local.sh [-c Release|Debug] [--install [--install-dir <dir>] [--replace]]
#   既定は Release（配布物と同じ Hardened Runtime。Debug はデバッガ接続用）。
#   成果物は build/local/DerivedData.noindex/Build/Products/<構成>/utter.app
#   --install: 成果物を、ビルドフォルダを消しても残る場所（既定は ~/Applications/utter.app）にも入れる。
#     ビルドフォルダの中のアプリを使っていると、そのフォルダを消したときに許可（TCC）が「許可済み」にならなくなる（#391）。
#     既にあるアプリは --replace を付けたときだけ置き換える。Bundle ID が違うアプリ（配布版など）と、起動中のアプリは置き換えない
#     main に未マージのローカルブランチの変更が今の版に入っていなければ、ブランチ名を並べて知らせる（止めない）。
#     PR 待ちの修正を載せていない版を入れると、直したはずの不具合が実機で戻って見えるため
set -euo pipefail

usage() {
  echo "使い方: scripts/build-local.sh [-c Release|Debug] [--install [--install-dir <dir>] [--replace]]" >&2
}

configuration="Release"
install=false
install_dir="$HOME/Applications"
replace=false
while (($# > 0)); do
  case "$1" in
    -c | --configuration)
      if (($# < 2)); then
        usage
        exit 2
      fi
      configuration="$2"
      shift 2
      ;;
    --install)
      install=true
      shift
      ;;
    --install-dir)
      if (($# < 2)); then
        usage
        exit 2
      fi
      install=true
      install_dir="$2"
      shift 2
      ;;
    --replace)
      replace=true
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
if [[ "$configuration" != "Release" && "$configuration" != "Debug" ]]; then
  echo "構成は Release か Debug を指定してください: $configuration" >&2
  exit 2
fi

if [[ "$replace" == true && "$install" != true ]]; then
  echo "--replace は --install と一緒に指定してください。" >&2
  exit 2
fi

# 相対パスの --install-dir は、呼び出した場所を基準にする（下で cd する前に絶対パスにする）
if [[ "$install" == true ]]; then
  if [[ -z "$install_dir" ]]; then
    echo "--install-dir に入れる先のフォルダを指定してください。" >&2
    exit 2
  fi
  if [[ "$install_dir" != /* ]]; then
    install_dir="$PWD/$install_dir"
  fi
fi

# パスの実体（シンボリックリンクと . / .. を解決したもの）。まだないフォルダは、ある親までを解決して残りを付ける
physical_path() {
  local existing="$1" rest=""
  while [[ ! -d "$existing" ]]; do
    rest="/$(basename -- "$existing")$rest"
    existing="$(dirname -- "$existing")"
  done
  printf '%s%s\n' "$(cd -- "$existing" && pwd -P)" "$rest"
}

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$repo_root"

# 今の版に入っていない、main に未マージのローカルブランチを1行に1つ出す。
# 載せ直し・cherry-pick で入れた同じ変更は、git cherry が同じものとして数えない。
# backup/ と local/ は手元だけの控え・実機用にまとめたブランチのため見ない。git の作業ツリーでなければ何も出さない
branches_missing_from_build() {
  local base branch unmerged missing
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0
  # 取得はしない（オフラインでもビルドできるようにする）。手元の origin/main が古いと、マージ済みのブランチも出る
  if git rev-parse --verify --quiet refs/remotes/origin/main >/dev/null; then
    base="origin/main"
  elif git rev-parse --verify --quiet refs/heads/main >/dev/null; then
    base="main"
  else
    return 0
  fi
  while IFS= read -r branch; do
    case "$branch" in
      backup/* | local/*) continue ;;
    esac
    # grep -q が先に終わると pipefail で git の SIGPIPE が失敗に見えるため、一度変数に受ける
    unmerged="$(git cherry "$base" "$branch")"
    missing="$(git cherry HEAD "$branch")"
    if grep -q '^+' <<<"$unmerged" && grep -q '^+' <<<"$missing"; then
      printf '%s\n' "$branch"
    fi
  done < <(git for-each-ref --format='%(refname:short)' refs/heads)
}

# 入っていないブランチがあれば知らせる。長いビルドの出力に埋もれないよう、ビルドの前と入れた後の2回呼ぶ
warn_branches_missing_from_build() {
  [[ -n "$missing_branches" ]] || return 0
  echo "注意: 今の版に入っていない、main に未マージのローカルブランチがあります:" >&2
  local branch
  while IFS= read -r branch; do
    echo "  $branch" >&2
  done <<<"$missing_branches"
  echo "これらの修正は、入れるアプリに含まれません。含めるときは、今のブランチに取り込んでからもう一度実行してください。" >&2
}

missing_branches=""
if [[ "$install" == true ]]; then
  missing_branches="$(branches_missing_from_build)"
  warn_branches_missing_from_build
fi

# 入れる先の確認（ビルドの前に、すぐ分かる誤りで止める）
if [[ "$install" == true ]]; then
  install_dir="$(physical_path "$install_dir")"
  install_dir="${install_dir%/}"
  # リポジトリの中（build/ など）に入れると、ビルドフォルダを消したとき・git clean のときに同じことが起きる
  case "$install_dir/" in
    "$repo_root/"*)
      echo "入れる先がリポジトリの中です。リポジトリの外を指定してください: $install_dir" >&2
      exit 2
      ;;
  esac
  case "$install_dir" in
    */../* | */.. | */./* | */.)
      echo "入れる先の . や .. を解決できませんでした。ある場所からの絶対パスで指定してください: $install_dir" >&2
      exit 2
      ;;
  esac
  installed_app="$install_dir/utter.app"
  if [[ -e "$installed_app" && "$replace" != true ]]; then
    echo "$installed_app が既にあります。置き換えるときは --replace を付けてください（置き換えずに止めます）。" >&2
    exit 1
  fi
fi

# 入れる先のアプリが起動中か（起動中のアプリを置き換えると、そのアプリの許可が「許可済み」にならなくなる）。
# installed_app は実体のパスで、ps の実行ファイルのパスも実体のため、そのまま比べられる。
# pgrep -f は正規表現のため、パスの文字（. や + など）をそのまま比べられる grep -F を使う。
# grep -q が先に終わると pipefail で ps の SIGPIPE が失敗に見えるため、一度変数に受ける
installed_app_is_running() {
  local commands
  commands="$(ps -axww -o command=)"
  grep -Fq -- "$installed_app/Contents/MacOS/" <<<"$commands"
}

if [[ "$install" == true && -e "$installed_app" ]] && installed_app_is_running; then
  echo "$installed_app が起動中です。utter を終了してから、もう一度実行してください。" >&2
  exit 1
fi

local_xcconfig="Config/Local.xcconfig"
if [[ ! -f "$local_xcconfig" ]]; then
  echo "$local_xcconfig がありません。雛形をコピーし、自分の Team ID と Bundle ID の接頭辞を書いてください:" >&2
  echo "  cp Config/Local.xcconfig.example $local_xcconfig" >&2
  exit 1
fi

# xcconfig の「KEY = value」の最後の定義を読む（// 以降のコメントと前後の空白を除く）
xcconfig_value() {
  sed -n "s|^[[:space:]]*$1[[:space:]]*=[[:space:]]*||p" "$local_xcconfig" |
    sed -e 's|//.*$||' -e 's/[[:space:]]*$//' | tail -n 1
}

team_id="$(xcconfig_value DEVELOPMENT_TEAM)"
bundle_prefix="$(xcconfig_value UTTER_BUNDLE_ID_PREFIX)"
if [[ ! "$team_id" =~ ^[A-Z0-9]{10}$ || "$team_id" == "XXXXXXXXXX" ]]; then
  echo "$local_xcconfig の DEVELOPMENT_TEAM に自分の Team ID（英大文字・数字10桁）を書いてください。" >&2
  echo "Team ID は Xcode > Settings > Accounts で Apple ID を追加すると確認できます（無料の Personal Team でよい）。" >&2
  exit 1
fi
if [[ -z "$bundle_prefix" || "$bundle_prefix" == "com.example.yourname.utter" || "$bundle_prefix" == "invalid.utter" ]]; then
  echo "$local_xcconfig の UTTER_BUNDLE_ID_PREFIX に、他人と重ならない逆ドメインを書いてください（例: io.github.<GitHub ユーザー名>.utter）。" >&2
  exit 1
fi

bundle_id() {
  /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null || true
}

# 既にあるアプリが別のアプリ（配布版の utter など）なら、ビルドの前に止める。ビルドの後にも成果物の Bundle ID で確かめ直す
if [[ "$install" == true && -e "$installed_app" ]]; then
  existing_bundle_id="$(bundle_id "$installed_app")"
  if [[ "$existing_bundle_id" != "$bundle_prefix.mac" ]]; then
    echo "$installed_app は別のアプリ（Bundle ID: ${existing_bundle_id:-不明}）のため置き換えません。" >&2
    echo "配布版の utter などと分けるため、--install-dir で別の場所を指定してください。" >&2
    exit 1
  fi
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen が見つかりません。brew install xcodegen で導入してください。" >&2
  exit 1
fi
if ! xcodebuild -version >/dev/null 2>&1; then
  echo "xcodebuild を実行できません。Xcode を導入し、xcode-select か DEVELOPER_DIR で Xcode を指定してください。" >&2
  exit 1
fi

# .noindex で終わる名前は Spotlight の対象にならない（入れたアプリと並んで出ないようにする）
derived_data="build/local/DerivedData.noindex"
echo "==> プロジェクトを生成"
xcodegen generate --spec Apps/macOS/project.yml --quiet

echo "==> $configuration 構成を開発用署名でビルド（Team ID: ${team_id}）"
# 自動署名。Xcode に Apple ID を追加してあれば、開発用証明書とプロファイルを必要に応じて作る。
# プロファイルを新しく作るには、この Mac がチームの端末として登録されている必要がある。
# 「どの Mac でも」（generic/platform=macOS）では登録できず「Your team has no devices」で失敗するため、
# この Mac を指定し、必要なら登録させる（Release は ONLY_ACTIVE_ARCH が NO のため、対応するアーキテクチャは変わらない）
xcodebuild \
  -project Apps/macOS/Utter.xcodeproj \
  -scheme UtterMac \
  -configuration "$configuration" \
  -destination "platform=macOS,arch=$(uname -m)" \
  -derivedDataPath "$derived_data" \
  -disableAutomaticPackageResolution \
  -allowProvisioningUpdates \
  -allowProvisioningDeviceRegistration \
  -quiet build

app="$derived_data/Build/Products/$configuration/utter.app"
if [[ ! -d "$app" ]]; then
  echo "ビルド成果物が見つかりません: $app" >&2
  exit 1
fi

# Xcode がビルドのときにした登録を外す（入れたアプリと二重に出ないようにする）
scripts/unregister-build-app.sh "$app"

echo "==> 署名を確認"
codesign --verify --strict "$app"
signature_info="$(codesign -dvv "$app" 2>&1)"
if grep -q '^Signature=adhoc' <<<"$signature_info"; then
  echo "Ad Hoc 署名になっています。再ビルドのたびに許可（TCC）が外れるため使いません。" >&2
  echo "Xcode > Settings > Accounts に Team ID $team_id の Apple ID を追加してから、もう一度実行してください。" >&2
  exit 1
fi
authority="$(sed -n 's/^Authority=//p' <<<"$signature_info" | head -n 1)"
echo "署名: $authority"
echo "designated requirement（同じ値なら再ビルドしても許可は外れない）:"
codesign -d -r- "$app" 2>&1 | sed -n 's/^designated => /  /p'

if [[ "$install" != true ]]; then
  echo "完了: $app"
  echo "起動: open \"$app\""
  echo "ビルドフォルダを消しても残る場所に入れるときは --install を付けます（ビルドフォルダの中のアプリを使ったままフォルダを消すと、許可が「許可済み」にならなくなる）。"
  exit 0
fi

echo "==> $installed_app に入れる"
mkdir -p "$install_dir"
# 同じ入れる先への同時の実行を止める（最後の確認から入れ替えまでの間に、ほかの実行が入れないようにする）
lock_dir="$install_dir/.utter-install.lock"
if ! mkdir "$lock_dir" 2>/dev/null; then
  echo "ほかの scripts/build-local.sh が $install_dir に入れています。終わってから、もう一度実行してください。" >&2
  echo "（ほかに実行していないときは、残っている $lock_dir を消してください）" >&2
  exit 1
fi
staging=""
keep_staging=false
cleanup() {
  if [[ -n "$staging" && "$keep_staging" != true ]]; then
    rm -rf "$staging"
  fi
  rmdir "$lock_dir" 2>/dev/null || true
}
trap cleanup EXIT

built_bundle_id="$(bundle_id "$app")"
if [[ -e "$installed_app" ]]; then
  # ビルドの間にほかの実行が入れたときも、--replace がなければ置き換えない
  if [[ "$replace" != true ]]; then
    echo "$installed_app が既にあります。置き換えるときは --replace を付けてください（置き換えずに止めます）。" >&2
    exit 1
  fi
  existing_bundle_id="$(bundle_id "$installed_app")"
  if [[ -z "$existing_bundle_id" || "$existing_bundle_id" != "$built_bundle_id" ]]; then
    echo "$installed_app は別のアプリ（Bundle ID: ${existing_bundle_id:-不明}）のため置き換えません。" >&2
    echo "配布版の utter などと分けるため、--install-dir で別の場所を指定してください。" >&2
    exit 1
  fi
fi
# 同じフォルダに写してから入れ替える。既存のアプリは消さずに退避し、入れ替えに失敗したら戻す。
# 退避したものは、入れ替えか戻すことに成功したときだけ消す（戻せなかったときは残して場所を示す）
staging="$(mktemp -d "$install_dir/.utter-install.XXXXXX")"
ditto "$app" "$staging/utter.app"
codesign --verify --strict "$staging/utter.app"
if [[ -e "$installed_app" ]]; then
  # ビルド・複製の間に起動したときのため、退避の直前にもう一度確かめる
  # （確かめてから退避するまでの短い間に起動されることは防げない）
  if installed_app_is_running; then
    echo "$installed_app が起動中です。utter を終了してから、もう一度実行してください。" >&2
    exit 1
  fi
  mv "$installed_app" "$staging/previous.app"
fi
if ! mv "$staging/utter.app" "$installed_app"; then
  if [[ -e "$staging/previous.app" ]]; then
    if ! mv "$staging/previous.app" "$installed_app"; then
      keep_staging=true
      echo "$installed_app に入れられず、既存のアプリも元に戻せませんでした。" >&2
      echo "既存のアプリは $staging/previous.app に残しています。$installed_app に移して戻してください。" >&2
      exit 1
    fi
    echo "$installed_app に入れられませんでした。既存のアプリは元に戻しました。" >&2
  else
    echo "$installed_app に入れられませんでした。" >&2
  fi
  exit 1
fi

echo "完了: $installed_app"
warn_branches_missing_from_build
echo "起動: open \"$installed_app\""
echo "許可（TCC）は designated requirement が同じなら引き継がれます。ビルドフォルダの中のアプリを使っていたときは、そちらを終了してから起動してください。"
