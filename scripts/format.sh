#!/usr/bin/env bash
# Swiftソースを swift format で整形する。Swiftソースがなければ何もしない。
set -euo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

# Vendor/（取り込んだ azooKey）は utter のコード規約の対象外のため整形しない（Vendor/azooKey/UPSTREAM.md）
swift_sources="$(git ls-files --cached --others --exclude-standard -- '*.swift' ':(exclude)Vendor/**')"
if [[ -z "$swift_sources" ]]; then
  exit 0
fi

printf '%s\n' "$swift_sources" | xargs swift format format --in-place
