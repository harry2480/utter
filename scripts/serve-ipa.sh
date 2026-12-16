#!/usr/bin/env bash
# scripts/build-ipa.sh が作った IPA を、tailnet の中だけに HTTPS で配る。
# ローカルの HTTP サーバー（127.0.0.1 のみ）を立て、tailscale serve でポート 8443 に出す。
# 443 の既存の設定には触れない。Funnel は使わない（インターネットには公開しない）。
#
# 使い方: scripts/serve-ipa.sh start | stop | status
set -euo pipefail

local_port=8791
https_port=8443

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
public="$repo_root/build/ipa/public"
pid_file="$repo_root/build/ipa/server.pid"

# 記録した PID が、このスクリプトで立てたサーバーのままかを確かめる（PID の使い回しで別のプロセスを止めない）
server_running() {
  [[ -s "$pid_file" ]] || return 1
  local command
  command="$(ps -p "$(<"$pid_file")" -o command= 2>/dev/null)" || return 1
  [[ "$command" == *"http.server $local_port"* ]]
}

case "${1:-}" in
  start)
    if [[ ! -f "$public/utter.ipa" ]]; then
      echo "IPA がありません。先に scripts/build-ipa.sh を実行してください。" >&2
      exit 1
    fi
    if ! server_running; then
      if lsof -nP -iTCP:"$local_port" -sTCP:LISTEN >/dev/null; then
        echo "ポート $local_port は別のプロセスが使っています。" >&2
        exit 1
      fi
      nohup python3 -I -m http.server "$local_port" --bind 127.0.0.1 --directory "$public" >/dev/null 2>&1 &
      echo "$!" >"$pid_file"
    fi
    tailscale serve --bg --https="$https_port" "http://127.0.0.1:$local_port"
    ;;
  stop)
    tailscale serve --https="$https_port" off || true
    if server_running; then
      kill "$(<"$pid_file")"
    fi
    ;;
  status)
    if server_running; then echo "HTTP サーバー: 動いています"; else echo "HTTP サーバー: 止まっています"; fi
    tailscale serve status
    ;;
  *)
    echo "使い方: scripts/serve-ipa.sh start | stop | status" >&2
    exit 2
    ;;
esac
