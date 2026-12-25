#!/usr/bin/env bash
# Puts Vietmap's map library into its local package. Vietmap's own package downloads this file from
# github.com/.../raw/main, where GitHub answers 429 (too many requests) for the shared macOS runners.
# The same file is part of the git repository, and fetching that works.
set -euo pipefail
repository=https://github.com/vietmap-company/maps-sdk-ios.git
revision=649eabcb21a36c3d0cfd871c07ccea641924fcdd
sha256=356f31d9626d9a6e4f6282b4a90ae46bd9373f9011467a67114d7cb41460f8bd
folder=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../apps/ios/Packages/VietMap" && pwd)
if [[ "$(cat "$folder/VietMap.revision" 2>/dev/null)" == "$revision" ]]; then exit 0; fi
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
git init -q "$work"
GIT_TERMINAL_PROMPT=0 git -C "$work" fetch -q --depth 1 "$repository" "$revision"
git -C "$work" show FETCH_HEAD:VietMap.xcframework.zip >"$work/library.zip"
if [[ "$(shasum -a 256 <"$work/library.zip" | cut -d' ' -f1)" != "$sha256" ]]; then
  echo 'error: Vietmap library: unexpected SHA-256' >&2
  exit 1
fi
unzip -q "$work/library.zip" -d "$work"
rm -rf -- "$folder/VietMap.xcframework"
mv "$work/VietMap.xcframework" "$folder/"
echo "$revision" >"$folder/VietMap.revision"
