#!/usr/bin/env bash
# Builds the packages for a real Xiaomi Smart Band 9 the way v41 was built, the first one that
# stayed open there (ADR 0026): aiot-toolkit 1.1.4 on Node 16, a 192x192 icon and no
# config-watch.json. `npm run build` and its toolkit 2.0.5 are for the tests.
#
# It makes two packages: the main one, and with the next version code a spare one that declares
# neither system.brightness nor system.vibrator, for a Band that does not open the main one
# (ADR 0027). They share one key, so that one can be installed over the other.
# Usage: build-band9-rpk.sh <versionCode> <output directory>
set -euo pipefail
version=$1
output=$(cd "$2" && pwd)
band=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=${RUNNER_TEMP:-$(mktemp -d)}/rpk-work-tk1
mkdir "$work"
trap 'rm -rf -- "$work"' EXIT

mkdir -p "$work/sign/release" "$work/sign/debug"
printf '{"name":"tk1","version":"0.7.0","private":true}\n' >"$work/package.json"

# A throw-away key: it is deleted with the folder, so every build has another fingerprint.
openssl req -newkey rsa:2048 -nodes -keyout "$work/sign/private.pem" -x509 -days 3650 \
  -out "$work/sign/certificate.pem" -subj "/CN=BlueBandMapBand9"
cp "$work/sign/private.pem" "$work/sign/certificate.pem" "$work/sign/release"
cp "$work/sign/private.pem" "$work/sign/certificate.pem" "$work/sign/debug"

cd "$work"
npm install --no-audit --no-fund aiot-toolkit@1.1.4

# package <versionCode> <main|spare> <file>
package() {
  rm -rf src build dist packed
  cp -r "$band/src" src
  cp "$band/band9/icon.png" src/common/icon.png
  rm src/config-watch.json
  node "$band/scripts/stamp-band9-source.mjs" src "$1" "$2"
  ./node_modules/.bin/aiot release
  unzip -q dist/*.rpk -d packed
  node "$band/scripts/check-band9-rpk.mjs" packed "$1" "$2"
  cp dist/*.rpk "$output/$3"
}
package "$version" main "bluebandmap-band9-v$version.rpk"
package "$((version + 1))" spare "bluebandmap-band9-v$((version + 1))-du-phong.rpk"
