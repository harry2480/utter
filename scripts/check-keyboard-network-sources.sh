#!/usr/bin/env bash
# キーボード拡張のソースと取り込んだコード（Vendor/）に、送る API を書いていないことを確かめる（iAC-14, iOS-03）。
# Xcode を使わないので、ubuntu の GitHub Actions（azooKey の取り込み, .github/workflows/azookey-update.yml）でも動く。
# scripts/verify.sh ios もこれを使う。バイナリの検査は verify.sh がビルドの後にする。
#
#   scripts/check-keyboard-network-sources.sh
#
# 見つかったら、ファイル・行・その行を標準エラーに出して 1 で終わる。
set -euo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

# 通信の状態を見るだけの NWPathMonitor は許す（オフラインの案内に使う）。
# 画像の読み込み（AsyncImage）・URL からの読み込み（contentsOf: URL(string:)）・http(s) の URL の組み立て・名前でのクラスの取得
# （NSClassFromString。リンクしていない送る型を実行時に探せる）も、ソースでは送る経路として扱う
network_source_pattern='URLSession|NSURLConnection|URLRequest|NWConnection|NWListener|NWBrowser|NWMulticastGroup|CFStream|CFSocket|CFHost|WKWebView|SFSafariViewController|getaddrinfo|nw_connection|nw_listener|nw_browser|AsyncImage|contentsOf: *URL\(string|URL\(string: *"https?://|NSClassFromString'
# URL を開く API。キーボード拡張では、自アプリのスキームで本体アプリを開く HostAppOpener.swift だけが使ってよい（iOS-03）
open_url_source_pattern='openURL|OpenURLAction'
open_url_allowed_source='Extensions/iOSKeyboard/Sources/HostAppOpener.swift'

network_sources="$(git ls-files --cached --others --exclude-standard -- \
  'Vendor/*.swift' 'Extensions/iOSKeyboard/*.swift')"
if [[ -n "$network_sources" ]]; then
  found_network_api="$(printf '%s\n' "$network_sources" | tr '\n' '\0' \
    | xargs -0 grep -HnE "$network_source_pattern" || true)"
  if [[ -n "$found_network_api" ]]; then
    echo "キーボード拡張か Vendor/ に送る API があります（iAC-14）:" >&2
    echo "$found_network_api" >&2
    exit 1
  fi
  # URL を開く API は HostAppOpener.swift の外で使わない。説明のコメント（// で始まる行）は除く
  found_open_url="$(printf '%s\n' "$network_sources" | grep -vxF "$open_url_allowed_source" | tr '\n' '\0' \
    | xargs -0 grep -HnE "$open_url_source_pattern" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)"
  if [[ -n "$found_open_url" ]]; then
    echo "キーボード拡張か Vendor/ が ${open_url_allowed_source} の外で URL を開いています（iOS-03, iAC-14）:" >&2
    echo "$found_open_url" >&2
    exit 1
  fi
fi
echo "ソースに送る API はありません。"
