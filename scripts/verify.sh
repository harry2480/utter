#!/usr/bin/env bash
# 品質チェック: format lint → ログ出力の検査 → Swift Package の build/test → アプリの署名なしビルド・テスト → Release の署名設定の検査
#   → シェルスクリプト lint → ワークフロー lint → iOS 最低バージョンの一致 → iOS Simulator 向けの署名なしビルド（Package と Apps/iOS・キーボード拡張）
# アプリターゲット（Apps/, Extensions/, Workers/）は xcodegen で生成し、署名なしの xcodebuild でビルドする。
# 新しいターゲットを作ったら「アプリの署名なしビルド・テスト」に追加する。
#
# 引数で一部だけを実行できる（CI は macos-packages・macos-app・ios を別のジョブで並列に動かす。省略時は all）
#   macos:          macos-packages と macos-app の両方
#   macos-packages: format lint・ログ出力の検査・入力欄の ID の読み方の検査・Package の build/test
#                   （UTTER_VERIFY_COVERAGE=1 なら、テストをカバレッジ付きで流し、coverage/*.lcov も出す。CI はこれを Codecov へ送る）
#   macos-app:      macOS アプリ・Release の署名設定・shellcheck・actionlint
#   ios:            iOS の最低バージョンの一致・Vendor の送る API の検査・iOS Simulator 向けのビルド（Package と Apps/iOS・キーボード拡張）
#
# Vendor/（取り込んだ azooKey, Vendor/azooKey/UPSTREAM.md）は utter のコード規約の対象外で、swift format の lint をしない。
# 代わりに、送る API がないこと・キーボード拡張に UtterSpeech・UtterAI が入らないことを確かめる（iAC-08, iAC-14）
set -euo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

# ビルド先は、名前を .noindex で終わらせて Spotlight の対象から外す（普段使う utter と並んで出ないようにする）。
# Xcode がビルドのたびにするアプリの登録は、途中で失敗したときも含めて最後に外す
mac_derived_data="build/DerivedData.noindex"
ios_derived_data="$repo_root/build/DerivedData-iOS.noindex"
unregister_built_apps() {
  scripts/unregister-build-app.sh \
    "$mac_derived_data/Build/Products/Debug/utter.app" \
    "$ios_derived_data/App/Build/Products/Debug-iphonesimulator/utter.app" || true
}
trap unregister_built_apps EXIT

swift_sources="$(git ls-files --cached --others --exclude-standard -- '*.swift' ':(exclude)Vendor/**')"

# 送る API（iAC-14）。キーボード拡張のソース（Vendor/ を含む）は scripts/check-keyboard-network-sources.sh が確かめ、
# バイナリ（取り込んだ azooKey・変換エンジンとその依存を含む）はビルドの後にここで確かめる
network_symbol_pattern='URLSession|NSURLConnection|NSURLRequest|NWConnection|NWListener|NWBrowser|NWMulticastGroup|nw_connection|nw_listener|nw_browser|CFStreamCreate|CFReadStreamCreate|CFWriteStreamCreate|CFSocket|CFHost|WKWebView|SFSafariViewController|_getaddrinfo$|_connect$|_sendto$|_sendmsg$'

part="${1:-all}"
case "$part" in
  all | macos | macos-packages | macos-app | ios) ;;
  *)
    echo "使い方: scripts/verify.sh [all|macos|macos-packages|macos-app|ios]" >&2
    exit 2
    ;;
esac
# 引数の part で、この区分を動かすか。macos は macos-packages と macos-app を含む
runs() {
  [[ "$part" == all || "$part" == "$1" ]] && return 0
  [[ "$part" == macos && ("$1" == macos-packages || "$1" == macos-app) ]]
}

shopt -s nullglob
# Apps/*/*/Package.swift はアプリのうち OS の API を使わずにテストできる部分（Apps/iOS/UtteriOSKit）
packages=(Packages/*/Package.swift Apps/*/*/Package.swift)

# xcodegen はアプリをビルドする部分（macos-app・ios）でだけ使う
if (runs macos-app || runs ios) && ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen が見つかりません。brew install xcodegen で導入してください。" >&2
  exit 1
fi
if ! xcodebuild -version >/dev/null 2>&1; then
  echo "xcodebuild を実行できません。Xcode を導入し、xcode-select か DEVELOPER_DIR で Xcode を指定してください" >&2
  echo "（例: DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer scripts/verify.sh）。" >&2
  exit 1
fi

if runs macos-packages; then
  echo "==> swift format lint"
  if [[ -z "$swift_sources" ]]; then
    echo "Swiftソースがないためスキップします。"
  else
    printf '%s\n' "$swift_sources" | xargs swift format lint --strict
  fi

  echo "==> ログ出力の検査（iAC-10）"
  scripts/check-logging.sh

  echo "==> キーボードの入力欄の ID の読み方の検査（#387）"
  scripts/check-keyboard-proxy.sh

  echo "==> 不具合の自動検知のテスト"
  python3 -B scripts/tests/test_report_defects.py

  echo "==> 使っていないビルドの片付けのテスト"
  python3 -B scripts/tests/test_clean_builds.py

  echo "==> Swift Package build / test"
  if (( ${#packages[@]} == 0 )); then
    echo "Packages/ にSwift Packageがないためスキップします。"
  else
    for manifest in "${packages[@]}"; do
      package_dir="$(dirname -- "$manifest")"
      echo "--> $package_dir"
      # 先に swift build を流さない。swift test が実行ファイルを含む全ターゲットをビルドするうえ、
      # カバレッジ付きではビルドの設定が変わり、先に作った分をすべて作り直すため
      if [[ "${UTTER_VERIFY_COVERAGE:-}" == 1 ]]; then
        swift test --package-path "$package_dir" --enable-code-coverage
      else
        swift test --package-path "$package_dir"
      fi
    done
    if [[ "${UTTER_VERIFY_COVERAGE:-}" == 1 ]]; then
      echo "==> カバレッジの書き出し（coverage/*.lcov）"
      scripts/coverage.sh --no-test
    fi
  fi
fi

if runs macos-app; then
  echo "==> アプリの署名なしビルド・テスト（xcodegen → xcodebuild）"
  derived_data="$mac_derived_data"
  echo "--> Apps/macOS"
  xcodegen generate --spec Apps/macOS/project.yml --quiet
  xcodebuild \
    -project Apps/macOS/Utter.xcodeproj \
    -scheme UtterMac \
    -configuration Debug \
    -destination 'generic/platform=macOS' \
    -derivedDataPath "$derived_data" \
    -disableAutomaticPackageResolution \
    CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=NO \
    UTTER_SPARKLE_FEED_URL= UTTER_SPARKLE_PUBLIC_ED_KEY= UTTER_MAC_STT_ENGINE= \
    -quiet build
  # アプリの純粋なロジックのユニットテスト（アプリは起動しない）。
  # -quiet では失敗した期待値がログに出ないため、結果を xcresult に残す（CI は失敗時に artifact として上げる）
  mac_test_results="build/TestResults/UtterMac.xcresult"
  rm -rf "$mac_test_results"
  mkdir -p "$(dirname -- "$mac_test_results")"
  xcodebuild \
    -project Apps/macOS/Utter.xcodeproj \
    -scheme UtterMac \
    -configuration Debug \
    -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath "$derived_data" \
    -resultBundlePath "$mac_test_results" \
    -disableAutomaticPackageResolution \
    CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=NO \
    UTTER_SPARKLE_FEED_URL= UTTER_SPARKLE_PUBLIC_ED_KEY= UTTER_MAC_STT_ENGINE= \
    -quiet test
  # メニューバー常駐で Dock に出さない設定と、マイクの用途説明が入っていることを確かめる（アプリは起動しない）
  mac_info_plist="$derived_data/Build/Products/Debug/utter.app/Contents/Info.plist"
  if [[ ! -f "$mac_info_plist" ]]; then
    echo "macOS アプリのビルド成果物が見つかりません: $mac_info_plist" >&2
    exit 1
  fi
  if [[ "$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$mac_info_plist")" != "true" ]]; then
    echo "macOS アプリの Info.plist に LSUIElement = YES がありません。" >&2
    exit 1
  fi
  # マイクの用途説明がないと、録音を始めたときに OS がアプリを終了させる（PERM-01）
  if ! /usr/libexec/PlistBuddy -c 'Print :NSMicrophoneUsageDescription' "$mac_info_plist" >/dev/null 2>&1; then
    echo "macOS アプリの Info.plist に NSMicrophoneUsageDescription がありません。" >&2
    exit 1
  fi
  # XPC STT Worker がアプリに組み込まれ、アプリ側が接続する名前（アプリの Bundle ID + .stt-worker）になっていることを確かめる
  worker_info_plist="$derived_data/Build/Products/Debug/utter.app/Contents/XPCServices/UtterSTTWorker.xpc/Contents/Info.plist"
  if [[ ! -f "$worker_info_plist" ]]; then
    echo "XPC STT Worker がアプリに組み込まれていません: $worker_info_plist" >&2
    exit 1
  fi
  mac_bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$mac_info_plist")"
  if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$worker_info_plist")" != "$mac_bundle_id.stt-worker" ]]; then
    echo "XPC STT Worker の Bundle ID が $mac_bundle_id.stt-worker ではありません。" >&2
    exit 1
  fi
  if [[ "$(/usr/libexec/PlistBuddy -c 'Print :XPCService:ServiceType' "$worker_info_plist")" != "Application" ]]; then
    echo "XPC STT Worker の Info.plist に XPCService.ServiceType = Application がありません。" >&2
    exit 1
  fi
  # 自動更新（Sparkle）: URL と公開鍵を空にした（Local.xcconfig の値を上書きした）ビルドで、Info.plist に空のまま入り、アプリは Sparkle を起動しない。
  # 低頻度の確認・システムプロファイルを送らない・自動インストールを選べないことも確かめる（Apps/macOS/Info.plist）
  # STT エンジン（UtterSTTEngine）も同じく空にしたビルドで、既定のエンジンを持たない（未選択）ことを確かめる（#48 / #49 の判定待ち）
  mac_plist_value() {
    /usr/libexec/PlistBuddy -c "Print :$1" "$mac_info_plist" 2>/dev/null || echo "<なし>"
  }
  for key_and_expected in "SUFeedURL=" "SUPublicEDKey=" "SUScheduledCheckInterval=604800" \
    "SUEnableSystemProfiling=false" "SUAllowsAutomaticUpdates=false" "UtterSTTEngine="; do
    key="${key_and_expected%%=*}"
    expected="${key_and_expected#*=}"
    if [[ "$(mac_plist_value "$key")" != "$expected" ]]; then
      echo "macOS アプリの Info.plist の $key が想定（${expected:-空}）と違います: $(mac_plist_value "$key")" >&2
      exit 1
    fi
  done
  # 同梱する Sparkle のライセンス表示が、取得した版の LICENSE と同じで、アプリに入っていること
  sparkle_license="$derived_data/SourcePackages/artifacts/sparkle/Sparkle/LICENSE"
  bundled_license="$derived_data/Build/Products/Debug/utter.app/Contents/Resources/Licenses/Sparkle-LICENSE.txt"
  if ! cmp -s "$sparkle_license" Apps/macOS/Licenses/Sparkle-LICENSE.txt; then
    echo "Apps/macOS/Licenses/Sparkle-LICENSE.txt が取得した Sparkle の LICENSE と違います。差し替えてください: $sparkle_license" >&2
    exit 1
  fi
  if [[ ! -f "$bundled_license" ]]; then
    echo "アプリに Sparkle のライセンス表示が入っていません: $bundled_license" >&2
    exit 1
  fi
  if /usr/libexec/PlistBuddy -c 'Print :SUEnableAutomaticChecks' "$mac_info_plist" >/dev/null 2>&1; then
    echo "SUEnableAutomaticChecks は Info.plist に置かない（初回に Sparkle が利用者に確かめる）。" >&2
    exit 1
  fi

  echo "==> 配布用（Release）の署名設定の検査"
  scripts/check-release-config.sh

  echo "==> shellcheck"
  if command -v shellcheck >/dev/null 2>&1; then
    # Verification/ の計測スクリプトも対象にする（Swift のビルドは verify に含めない。各 README を参照）
    shell_scripts=(scripts/*.sh Verification/*/scripts/*.sh)
    shellcheck "${shell_scripts[@]}"
  elif [[ "${CI:-}" == true ]]; then
    echo "CI では shellcheck が必要です（brew install shellcheck）。" >&2
    exit 1
  else
    echo "shellcheck が見つからないためスキップします（brew install shellcheck）。"
  fi

  echo "==> actionlint"
  if command -v actionlint >/dev/null 2>&1; then
    # .github/workflows/*.yml の構文・式・run のシェル（shellcheck があれば併用）を検査する
    actionlint
  elif [[ "${CI:-}" == true ]]; then
    echo "CI では actionlint が必要です（brew install actionlint）。" >&2
    exit 1
  else
    echo "actionlint が見つからないためスキップします（brew install actionlint）。"
  fi
fi

if runs ios; then
  echo "==> iOS の最低バージョンの一致（Package.swift と Apps/iOS/project.yml）"
  # 仮置きの値（#54 で確定）を変えるときに、片方だけ直して食い違わないようにする。
  # 版数は「メジャー.マイナー」にそろえて比べる（project.yml の "26.0" / "18.4"、Package.swift の .v26 / .v18_4 / "18.4"）
  normalize_version() {
    local major="${1%%.*}" minor="0"
    [[ "$1" == *.* ]] && minor="${1#*.}"
    echo "${major}.${minor%%.*}"
  }
  ios_app_lines="$(sed -nE 's/^[[:space:]]*iOS:[[:space:]]*"?([0-9]+(\.[0-9]+)*)"?[[:space:]]*$/\1/p' Apps/iOS/project.yml)"
  if [[ -z "$ios_app_lines" || "$ios_app_lines" == *$'\n'* ]]; then
    echo "Apps/iOS/project.yml から iOS の deploymentTarget を1つに読み取れません（options.deploymentTarget だけに書き、ターゲット側で上書きしない）。" >&2
    exit 1
  fi
  ios_app_target="$(normalize_version "$ios_app_lines")"
  ios_packages=()
  for manifest in ${packages[@]+"${packages[@]}"}; do
    # コメント行を除いて、iOS を宣言しているかと版数を読み取れたかを分けて判定する（読めない形は黙って外さない）
    manifest_code="$(grep -vE '^[[:space:]]*//' "$manifest")"
    grep -q '\.iOS(' <<<"$manifest_code" || continue
    package_ios_values="$(sed -nE -e 's/.*\.iOS\(\.v([0-9]+(_[0-9]+)*)\).*/\1/p' -e 's/.*\.iOS\("([0-9]+(\.[0-9]+)*)"\).*/\1/p' <<<"$manifest_code" | tr '_' '.' | sort -u)"
    if [[ -z "$package_ios_values" || "$package_ios_values" == *$'\n'* ]]; then
      echo "${manifest} の iOS 最低バージョンを1つに読み取れません（.iOS(.vNN) / .iOS(.vNN_M) / .iOS(\"NN.M\") の形で1か所に書く）。" >&2
      exit 1
    fi
    package_ios="$(normalize_version "$package_ios_values")"
    ios_packages+=("$(dirname -- "$manifest")")
    if [[ "$package_ios" != "$ios_app_target" ]]; then
      echo "${manifest} の iOS 最低バージョン（${package_ios}）が Apps/iOS/project.yml（${ios_app_target}）と一致しません。" >&2
      exit 1
    fi
  done
  echo "iOS ${ios_app_target}（Apps/iOS と ${#ios_packages[@]} Package）"

  echo "==> キーボード拡張と Vendor の送る API の検査（iAC-14）"
  # 取り込んだコード（Vendor/）とキーボード拡張のソースに、送る API を書いていないこと。バイナリはビルドの後に確かめる
  scripts/check-keyboard-network-sources.sh

  echo "==> iOS Simulator 向けの署名なしビルド（Package と Apps/iOS・キーボード拡張）"
  available_sdks="$(xcodebuild -showsdks 2>/dev/null || true)"
  if ! grep -q -- '-sdk iphonesimulator' <<<"$available_sdks"; then
    # CI（macos-26 ランナー）には iOS Simulator SDK があるため、CI で無いのは異常として落とす
    if [[ "${CI:-}" == "true" ]]; then
      echo "iOS Simulator SDK が見つかりません（CI では必須）。" >&2
      exit 1
    fi
    echo "iOS Simulator SDK が見つからないためスキップします（Xcode > Settings > Components で iOS を導入してください）。"
  else
    # この Mac の CPU 向けだけを作る。generic の行き先は arm64 と x86_64（Intel Mac のシミュレータ）の両方を作り、
    # ビルドの量が約2倍になるため。x86_64 は iPhone には使わない
    ios_simulator_arch="$(uname -m)"
    # Package 用と App 用で DerivedData を分ける（Package ごとに作られるワークスペースと App のプロジェクトで、ビルド設定のキャッシュを混ぜない）
    for package_dir in ${ios_packages[@]+"${ios_packages[@]}"}; do
      echo "--> ${package_dir}（iOS Simulator）"
      # Package のディレクトリで実行すると、Package 名のスキームが自動で作られる
      (cd "$package_dir" && xcodebuild \
        -scheme "$(basename -- "$package_dir")" \
        -destination 'generic/platform=iOS Simulator' \
        -derivedDataPath "$ios_derived_data/Packages" \
        ARCHS="$ios_simulator_arch" \
        CODE_SIGNING_ALLOWED=NO \
        -quiet build)
    done
    echo "--> Apps/iOS"
    xcodegen generate --spec Apps/iOS/project.yml --quiet
    xcodebuild \
      -project Apps/iOS/Utter.xcodeproj \
      -scheme UtteriOS \
      -configuration Debug \
      -destination 'generic/platform=iOS Simulator' \
      -derivedDataPath "$ios_derived_data/App" \
      -disableAutomaticPackageResolution \
      ARCHS="$ios_simulator_arch" \
      CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=NO \
      UTTER_APP_GROUP_ENABLED=NO UTTER_HOST_APP_URL_SCHEME= \
      -quiet build
    ios_info_plist="$ios_derived_data/App/Build/Products/Debug-iphonesimulator/utter.app/Info.plist"
    if [[ ! -f "$ios_info_plist" ]]; then
      echo "iOS アプリのビルド成果物が見つかりません: $ios_info_plist" >&2
      exit 1
    fi
    # ビルド結果の最低バージョンも、上で確かめた値と同じであること（ターゲット側の上書きを検出する）
    ios_built_minimum="$(normalize_version "$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$ios_info_plist")")"
    if [[ "$ios_built_minimum" != "$ios_app_target" ]]; then
      echo "iOS アプリの MinimumOSVersion（${ios_built_minimum}）が ${ios_app_target} と一致しません。" >&2
      exit 1
    fi
    plist_value() { /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true; }
    # 本体アプリも App Group（#56 の判定待ち）は既定で無効。既定のビルドでは App Group ID を持たず、
    # 共有結果・本体アプリの状態を App Group に書かない
    # Info.plist の結線が壊れていないこと（キーがあること）も確かめる
    if ! /usr/libexec/PlistBuddy -c 'Print :UtterAppGroupIdentifier' "$ios_info_plist" >/dev/null 2>&1; then
      echo "iOS アプリの Info.plist に UtterAppGroupIdentifier がありません。" >&2
      exit 1
    fi
    if [[ -n "$(plist_value "$ios_info_plist" UtterAppGroupIdentifier)" ]]; then
      echo "既定のビルドで iOS アプリに App Group ID が入っています（Config/Local.xcconfig で有効にしたときだけ入れる）。" >&2
      exit 1
    fi
    # キーボード拡張（Extensions/iOSKeyboard）は本体アプリに埋め込まれてビルドされる
    keyboard_appex="$ios_derived_data/App/Build/Products/Debug-iphonesimulator/utter.app/PlugIns/UtterKeyboard.appex"
    keyboard_info_plist="$keyboard_appex/Info.plist"
    if [[ ! -f "$keyboard_info_plist" ]]; then
      echo "キーボード拡張のビルド成果物が見つかりません: $keyboard_info_plist" >&2
      exit 1
    fi
    if [[ "$(plist_value "$keyboard_info_plist" NSExtension:NSExtensionPointIdentifier)" != "com.apple.keyboard-service" ]]; then
      echo "キーボード拡張の NSExtensionPointIdentifier が com.apple.keyboard-service ではありません。" >&2
      exit 1
    fi
    if [[ "$(normalize_version "$(plist_value "$keyboard_info_plist" MinimumOSVersion)")" != "$ios_app_target" ]]; then
      echo "キーボード拡張の MinimumOSVersion が ${ios_app_target} と一致しません。" >&2
      exit 1
    fi
    # App Group（#56 の判定待ち）は既定で無効。既定のビルドではフルアクセスを要求せず、App Group ID も持たない
    # （上のビルドは Local.xcconfig で有効にした開発機でも既定値に固定している）
    if [[ "$(plist_value "$keyboard_info_plist" NSExtension:NSExtensionAttributes:RequestsOpenAccess)" != "false" ]]; then
      echo "既定のビルドでキーボード拡張の RequestsOpenAccess が false ではありません（App Group を有効にしたときだけ true）。" >&2
      exit 1
    fi
    if [[ -n "$(plist_value "$keyboard_info_plist" UtterAppGroupID)" ]]; then
      echo "既定のビルドでキーボード拡張に App Group ID が入っています（Config/Local.xcconfig で有効にしたときだけ入れる）。" >&2
      exit 1
    fi
    # 共有拡張（Extensions/iOSShare, iTRN-15）も本体アプリに埋め込まれる。既定のビルドでは App Group ID を持たず、
    # 共有メニューに出さない（出す条件が FALSEPREDICATE）
    share_info_plist="$ios_derived_data/App/Build/Products/Debug-iphonesimulator/utter.app/PlugIns/UtterShare.appex/Info.plist"
    if [[ ! -f "$share_info_plist" ]]; then
      echo "共有拡張のビルド成果物が見つかりません: $share_info_plist" >&2
      exit 1
    fi
    if [[ "$(plist_value "$share_info_plist" NSExtension:NSExtensionPointIdentifier)" != "com.apple.share-services" ]]; then
      echo "共有拡張の NSExtensionPointIdentifier が com.apple.share-services ではありません。" >&2
      exit 1
    fi
    if [[ "$(plist_value "$share_info_plist" NSExtension:NSExtensionAttributes:NSExtensionActivationRule)" != "FALSEPREDICATE" ]]; then
      echo "既定のビルドで共有拡張が共有メニューに出ます（App Group を有効にしたときだけ出す）。" >&2
      exit 1
    fi
    if [[ -n "$(plist_value "$share_info_plist" UtterAppGroupID)" ]]; then
      echo "既定のビルドで共有拡張に App Group ID が入っています（Config/Local.xcconfig で有効にしたときだけ入れる）。" >&2
      exit 1
    fi
    # キーボード拡張は UtterCore と UtterPersistence だけに依存する（iAC-08: STT・クラウド AI を持たない）。
    # Swift のシンボルに UtterSpeech / UtterAI のモジュール名が出ないことを確かめる。
    # 拡張の中のすべての Mach-O（入れ子のフレームワークを含む）と、拡張が @rpath で読みうる本体アプリの Frameworks/ をすべて見る
    keyboard_binaries=0
    ios_app_frameworks="$ios_derived_data/App/Build/Products/Debug-iphonesimulator/utter.app/Frameworks"
    keyboard_scan_roots=("$keyboard_appex")
    [[ -d "$ios_app_frameworks" ]] && keyboard_scan_roots+=("$ios_app_frameworks")
    while IFS= read -r -d '' binary; do
      [[ "$(file -b "$binary")" == *Mach-O* ]] || continue
      [[ "$binary" == "$keyboard_appex"/* ]] && keyboard_binaries=$((keyboard_binaries + 1))
      # grep -q が先に終わると nm が SIGPIPE になり pipefail で見逃すため、出力を受け取ってから調べる
      # モジュールの先頭として現れる形（$s11UtterSpeech / $s7UtterAI）だけを見る（UtterAIProviderID などに一致させない）
      if grep -qE '[$]s(11UtterSpeech|7UtterAI)' <<<"$(nm "$binary" 2>/dev/null || true)"; then
        echo "キーボード拡張に UtterSpeech / UtterAI がリンクされています: $binary" >&2
        exit 1
      fi
      # 送る API を参照していないこと（取り込んだ azooKey・変換エンジンとその依存を含む, iAC-14）
      found_network_symbols="$(grep -E "$network_symbol_pattern" <<<"$(nm -u "$binary" 2>/dev/null || true)" || true)"
      if [[ -n "$found_network_symbols" ]]; then
        echo "キーボード拡張のバイナリが送る API を参照しています（iAC-14）: $binary" >&2
        echo "$found_network_symbols" >&2
        exit 1
      fi
    done < <(find "${keyboard_scan_roots[@]}" -type f -print0)
    if ((keyboard_binaries == 0)); then
      echo "キーボード拡張のバイナリが見つかりません: $keyboard_appex" >&2
      exit 1
    fi
    # 文字の面の標準辞書（azooKey, Apache-2.0）が入り、絵文字辞書（LICENSE がない）と Zenzai（llama.cpp・モデル）は入らないこと
    # （iOS-IME-05・08, D-10）
    if [[ ! -f "$keyboard_appex/AzooKeyDictionary/louds/charID.chid" || ! -f "$keyboard_appex/AzooKeyDictionary/LICENSE" ]]; then
      echo "キーボード拡張に azooKey の標準辞書（AzooKeyDictionary と LICENSE）が入っていません。" >&2
      exit 1
    fi
    ios_app_bundle="$ios_derived_data/App/Build/Products/Debug-iphonesimulator/utter.app"
    unexpected_files="$(find "$ios_app_bundle" \( -iname '*emoji*' -o -iname '*llama*' -o -iname '*zenz*' -o -iname '*.gguf' \) -print)"
    if [[ -n "$unexpected_files" ]]; then
      echo "アプリに絵文字辞書・Zenzai のファイルが入っています（iOS-IME-05・08）:" >&2
      echo "$unexpected_files" >&2
      exit 1
    fi
    # 標準辞書は、変換エンジンの revision が固定するサブモジュールのコミットのもの（Vendor/azooKey/UPSTREAM.md）
    converter_checkout="$ios_derived_data/App/SourcePackages/checkouts/AzooKeyKanaKanjiConverter"
    dictionary_commit="$(git -C "$converter_checkout" ls-tree HEAD \
      Sources/KanaKanjiConverterModuleWithDefaultDictionary/azooKey_dictionary_storage | awk '{print $3}')"
    if [[ -z "$dictionary_commit" ]] || ! grep -qF "\`$dictionary_commit\`" Vendor/azooKey/UPSTREAM.md; then
      echo "取得した標準辞書のコミット（${dictionary_commit:-不明}）が Vendor/azooKey/UPSTREAM.md の記録と違います。" >&2
      exit 1
    fi
    echo "キーボード拡張に送る API・UtterSpeech・UtterAI はありません。標準辞書が入っています。"
  fi
fi

# 3日以上使っていないビルド結果を、手元では1日に1回だけ片付ける。片付けに失敗しても検証の結果は変えない
if [[ "${CI:-}" != "true" ]]; then
  echo "==> 使っていないビルドの片付け"
  python3 -B scripts/clean-builds.py --daily || echo "ビルドの片付けに失敗しました（品質チェックの結果には影響しません）。" >&2
fi

if [[ "$part" == all ]]; then
  echo "すべての品質チェックに成功しました。"
else
  echo "品質チェック（${part}）に成功しました。"
fi
