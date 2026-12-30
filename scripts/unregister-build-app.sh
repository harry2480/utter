#!/usr/bin/env bash
# ビルドフォルダの中の utter.app を、macOS のアプリの登録（LaunchServices）から外す。アプリ自体は消さない。
# Xcode はビルドのたびに成果物を登録するため、外さないと、普段使う utter のほかに同じ名前のアプリがいくつも出る。
# 外せなくてもビルドは使えるため、知らせるだけで失敗にしない。
#
# 使い方: scripts/unregister-build-app.sh <アプリのパス>...
set -euo pipefail

lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
for app in "$@"; do
  [[ -d "$app" ]] || continue
  # 登録は絶対パスで持っているため、絶対パスで渡す
  path="$(cd -- "$app" && pwd -P)"
  # -10814 は、もともと登録がないとき
  if ! output="$("$lsregister" -u "$path" 2>&1)" && [[ "$output" != *-10814* ]]; then
    echo "アプリの登録を外せませんでした: $path" >&2
  fi
done
