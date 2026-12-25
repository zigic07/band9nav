#!/usr/bin/env bash
# The macOS build scripts in a copy of their folders, with a stand-in for xcodebuild, a git that can
# refuse a fetch, and a small repository in place of Vietmap's.
set -euo pipefail

project_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
work=$(mktemp -d /tmp/blueband-ios-build-test.XXXXXX)
trap 'rm -rf -- "$work"' EXIT
tools="$work/repository/tools/ios" package="$work/repository/apps/ios/Packages/VietMap"
mkdir -p "$work/bin" "$work/repository/tools" "$package"
cp -R "$project_root/tools/ios" "$tools"

library="$work/library"
mkdir -p "$library/VietMap.xcframework"
git -C "$library" init -q
echo 'library 1' >"$library/VietMap.xcframework/Info.plist"
git -C "$library" add VietMap.xcframework
git -C "$library" archive --format=zip -o "$library/VietMap.xcframework.zip" "$(git -C "$library" write-tree)"
git -C "$library" rm -rq --cached VietMap.xcframework
git -C "$library" add VietMap.xcframework.zip
git -C "$library" -c user.name=test -c user.email=test@example.invalid commit -qm library
revision=$(git -C "$library" rev-parse HEAD)
checksum=$(shasum -a 256 <"$library/VietMap.xcframework.zip" | cut -d' ' -f1)
pin() {
  sed -i.bak -e "s|^repository=.*|repository=$library|" -e "s|^revision=.*|revision=$revision|" \
    -e "s|^sha256=.*|sha256=$1|" "$tools/fetch-vietmap.sh"
}

# Call number N prints the file "failureN" and fails when that file exists.
cat >"$work/bin/xcodebuild" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE/calls"
number=$(($(wc -l <"$FAKE/calls")))
[[ -f "$FAKE/failure$number" ]] || { echo '** SUCCEEDED **'; exit 0; }
cat "$FAKE/failure$number"
exit 74
FAKE
# Refuses one fetch for every line of the file "refusals", with that line as the reason.
cat >"$work/bin/git" <<FAKE
#!/usr/bin/env bash
if [[ " \$* " == *' fetch '* ]]; then
  echo fetch >>"\$FAKE/fetches"
  if [[ -s "\$FAKE/refusals" ]]; then
    head -n 1 "\$FAKE/refusals" >&2
    sed -i.bak 1d "\$FAKE/refusals"
    exit 128
  fi
fi
exec "$(command -v git)" "\$@"
FAKE
chmod +x "$work/bin/xcodebuild" "$work/bin/git"
export PATH="$work/bin:$PATH" FAKE="$work" RESOLVE_PAUSES="0 0 0"
unset RUNNER_TEMP

refused_fetch="fatal: unable to access 'https://github.com/example/library.git/': The requested URL returned error: 429"
refusal="xcodebuild: error: Could not resolve package dependencies:
  Failed to clone repository https://github.com/example/library.git:
    Cloning into bare repository '/tmp/library'...
    $refused_fetch"

fail() { printf '%s\n--- output\n%s\n' "$1" "$output" >&2; exit 1; }
# Runs a script with the given xcodebuild failures, one per call, and keeps "output" and "code".
run() {
  local script=$1 number=0; shift
  rm -f "$work"/calls "$work"/fetches "$work"/failure*
  while [[ "${1:-}" == --fail ]]; do
    number=$((number + 1)); printf '%s\n' "$2" >"$work/failure$number"; shift 2
  done
  code=0
  output=$("$tools/$script" "$@" 2>&1) || code=$?
}
count() { if [[ -f "$work/$1" ]]; then wc -l <"$work/$1" | tr -d ' '; else echo 0; fi; }
annotations() { grep -c "^::$1 " <<<"$output" || true; }

pin 0000000000000000000000000000000000000000000000000000000000000000
run resolve-packages.sh
[[ "$code" != 0 && ! -e "$package/VietMap.xcframework" ]] || fail 'a library with another checksum must be refused'
[[ $(count fetches) == 1 && $(count calls) == 0 ]] || fail 'a wrong checksum is not a refused download'
grep '^::warning' <<<"$output" | grep -q 'SHA-256' || fail 'the wrong checksum must be named in the annotation'

pin "$checksum"
echo "$refused_fetch" >"$work/refusals"
echo "fatal: unable to access 'https://github.com/example/library.git/': Recv failure: Connection reset by peer" \
  >>"$work/refusals"
run resolve-packages.sh
[[ "$code" == 0 && $(count fetches) == 3 && $(count calls) == 1 ]] || fail 'a refused or broken fetch must be tried again'
grep '^::warning' <<<"$output" | grep -q 'returned error: 429' || fail 'the refused fetch must be reported'
[[ "$(cat "$package/VietMap.xcframework/Info.plist")" == 'library 1' ]] || fail 'the library must be in its package'

run resolve-packages.sh
[[ "$code" == 0 && $(count fetches) == 0 && $(count calls) == 1 ]] || fail 'a library that is there is not fetched again'
grep -q -- '-resolvePackageDependencies' "$work/calls" || fail 'the first step only resolves packages'
[[ $(annotations warning) == 0 ]] || fail 'a success needs no annotation'

echo older >"$package/VietMap.revision"
echo stale >"$package/VietMap.xcframework/stale"
run resolve-packages.sh
[[ "$code" == 0 && $(count fetches) == 1 && ! -e "$package/VietMap.xcframework/stale" ]] \
  || fail 'the library of another revision must be replaced'

run resolve-packages.sh --fail "$refusal" --fail "$refusal"
[[ "$code" == 0 && $(count calls) == 3 ]] || fail 'a refused download must be tried again'
[[ $(annotations warning) == 2 && $(annotations error) == 0 ]] || fail 'each refusal must be reported on one line'
grep '^::warning' <<<"$output" | grep -q 'returned error: 429' || fail 'the reason must be in the annotation'

run resolve-packages.sh --fail "$refusal" --fail "$refusal" --fail "$refusal" --fail "$refusal" --fail "$refusal"
[[ "$code" == 74 && $(count calls) == 4 ]] || fail 'a lasting refusal must end the build'
[[ $(annotations error) == 1 ]] || fail 'a lasting refusal must be reported as an error'

run resolve-packages.sh --fail "xcodebuild: error: Could not resolve package dependencies:
  product 'Missing' required by package 'app' target 'App' not found"
[[ "$code" == 74 && $(count calls) == 1 ]] || fail 'only refused downloads may be tried again'
[[ $(annotations error) == 0 ]] || fail 'the guide tells the owner to wait when a package is reported as not downloaded'
grep '^::warning' <<<"$output" | grep -q "product 'Missing'" || fail 'the lines below the summary belong to the reason'

result="$work/tests.xcresult"
run test-app.sh SIMULATOR "$result" full
[[ "$code" == 0 && $(count calls) == 1 ]] || fail 'the simulator tests must run once'
grep -q -- "-destination platform=iOS Simulator,id=SIMULATOR -resultBundlePath $result .* test\$" "$work/calls" \
  || fail 'the simulator tests need their device and result bundle'

run test-app.sh --fail "/app/Tests/ModelTests.swift:12: error: -[Tests testBattery] : \"57%\" is not \"58%\"" SIMULATOR "$result" full
[[ "$code" == 74 && $(annotations error) == 1 ]] || fail 'a failed test must fail the script and be reported'
grep '^::error' <<<"$output" | grep -q 'ModelTests.swift:12.*57%25' || fail 'the failed test must be named in the annotation'

run test-app.sh --fail "/app/App/Finder.swift:9:10: warning: this method nearly matches an optional requirement
    func locationManager(_ manager: Manager, didFailWithError error: Swift.Error) {
/app/App/Finder.swift:12:5: error: cannot find 'finder' in scope
Swift/Optional.swift:3: Fatal error: Unexpectedly found nil
clang: error: linker command failed
error: no such module 'VietMap'
  fatal: early EOF" SIMULATOR "$result" full
reasons=$(grep '^::error' <<<"$output")
[[ "$reasons" != *didFailWithError* ]] || fail 'the source line below a warning is not an error'
[[ $(grep -o '%0A' <<<"$reasons" | wc -l) == 4 ]] || fail 'every kind of error line must be reported'

export RUNNER_TEMP="$work/runner"
run resolve-packages.sh
grep -q -- "-derivedDataPath $RUNNER_TEMP/DerivedData" "$work/calls" || fail 'the workflows build in this folder'
mkdir -p "$RUNNER_TEMP/DerivedData/SourcePackages"
run test-app.sh SIMULATOR "$result" full
grep -q -- "-clonedSourcePackagesDirPath $RUNNER_TEMP/DerivedData/SourcePackages" "$work/calls" \
  || fail 'the simulator tests must reuse the resolved packages'

echo 'iOS build scripts OK'
