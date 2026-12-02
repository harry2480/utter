#!/usr/bin/env bash
# コミットした Apps/iOS/Package.resolved を、xcodegen が生成した Utter.xcodeproj の中へ写す（macOS の
# scripts/install-mac-package-resolved.sh と同じ仕組み）。キーボードの文字の面が使う変換エンジン（azooKey）の
# 推移的な依存（swift-tokenizers・Jinja・swift-algorithms など）の版を固定する（docs/ビルド・配布規約.md「依存」）。
# Apps/iOS/project.yml の postGenCommand から呼ばれる（xcodegen generate のあとに自動で動く）。
#
# 依存の版を変えたとき: Apps/iOS/project.yml か Vendor/azooKey を直して xcodegen generate →
# xcodebuild -project Apps/iOS/Utter.xcodeproj -scheme UtteriOS -resolvePackageDependencies で中の Package.resolved を更新し、
# scripts/install-ios-package-resolved.sh --update で Apps/iOS/ へ書き戻してコミットする。
set -euo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
committed="$repo_root/Apps/iOS/Package.resolved"
in_project="$repo_root/Apps/iOS/Utter.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"

if [[ "${1:-}" == "--update" ]]; then
  if [[ ! -f "$in_project" ]]; then
    echo "$in_project がありません。先に xcodebuild -resolvePackageDependencies を実行してください。" >&2
    exit 1
  fi
  cp "$in_project" "$committed"
  echo "Apps/iOS/Package.resolved を更新しました。"
  exit 0
fi

if [[ ! -f "$committed" ]]; then
  echo "Apps/iOS/Package.resolved がありません。" >&2
  exit 1
fi
mkdir -p "$(dirname -- "$in_project")"
cp "$committed" "$in_project"
