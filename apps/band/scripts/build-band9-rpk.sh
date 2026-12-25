#!/usr/bin/env bash
# Builds the package for a real Xiaomi Smart Band 9 the way v41 was built, the first one that stayed
# open there (ADR 0026): aiot-toolkit 1.1.4 on Node 16, a 192x192 icon and no config-watch.json.
# `npm run build` and its toolkit 2.0.5 are for the tests.
# Usage: build-band9-rpk.sh <versionCode> <output file>
set -euo pipefail
version=$1
output=$2
band=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=${RUNNER_TEMP:-$(mktemp -d)}/rpk-work-tk1
mkdir "$work"
trap 'rm -rf -- "$work"' EXIT

mkdir -p "$work/sign/release" "$work/sign/debug"
cp -r "$band/src" "$work/src"
cp "$band/band9/icon.png" "$work/src/common/icon.png"
rm "$work/src/config-watch.json"
printf '{"name":"tk1","version":"0.7.0","private":true}\n' >"$work/package.json"

# A throw-away key: it is deleted with the folder, so every build has another fingerprint.
openssl req -newkey rsa:2048 -nodes -keyout "$work/sign/private.pem" -x509 -days 3650 \
  -out "$work/sign/certificate.pem" -subj "/CN=BlueBandMapBand9"
cp "$work/sign/private.pem" "$work/sign/certificate.pem" "$work/sign/release"
cp "$work/sign/private.pem" "$work/sign/certificate.pem" "$work/sign/debug"

node - "$work/src" "$version" <<'JS'
const fs = require("fs")
const [source, version] = process.argv.slice(2)
function stamp(name, from, to) {
  const text = fs.readFileSync(`${source}/${name}`, "utf8")
  if (text.split(from).length !== 2) throw new Error(`${name} must contain ${from} once`)
  fs.writeFileSync(`${source}/${name}`, text.replace(from, to))
}
stamp("manifest.json", '"versionCode": 40', `"versionCode": ${version}`)
stamp("pages/index/index.ux", "RPK 0.7.0<", `RPK 0.7.0 (v${version} TK1)<`)
JS

cd "$work"
npm install --no-audit --no-fund aiot-toolkit@1.1.4
./node_modules/.bin/aiot release
unzip -q dist/*.rpk -d packed
node "$band/scripts/check-band9-rpk.mjs" packed "$version"
cp dist/*.rpk "$output"
