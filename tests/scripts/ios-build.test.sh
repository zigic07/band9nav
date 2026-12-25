#!/usr/bin/env bash
# The macOS build scripts against a stand-in for xcodebuild.
set -euo pipefail

project_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
work=$(mktemp -d /tmp/blueband-ios-build-test.XXXXXX)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/bin"
# Call number N prints the file "failureN" and fails when that file exists.
cat >"$work/bin/xcodebuild" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE/calls"
number=$(($(wc -l <"$FAKE/calls")))
[[ -f "$FAKE/failure$number" ]] || { echo '** SUCCEEDED **'; exit 0; }
cat "$FAKE/failure$number"
exit 74
FAKE
chmod +x "$work/bin/xcodebuild"
export PATH="$work/bin:$PATH" FAKE="$work" RESOLVE_PAUSES="0 0 0"
unset RUNNER_TEMP

refusal="xcodebuild: error: Could not resolve package dependencies:
  Failed to clone repository https://github.com/example/library.git:
    fatal: unable to access 'https://github.com/example/library.git/': The requested URL returned error: 429"

fail() { printf '%s\n--- output\n%s\n' "$1" "$output" >&2; exit 1; }
# Runs a script with the given failures, one per call, and keeps "output" and "code".
run() {
  local script=$1 number=0 text; shift
  rm -f "$work"/calls "$work"/failure*
  while [[ "${1:-}" == --fail ]]; do
    number=$((number + 1)); text=$2; printf '%s\n' "$text" >"$work/failure$number"; shift 2
  done
  code=0
  output=$(bash "$project_root/tools/ios/$script" "$@" 2>&1) || code=$?
}
calls() { wc -l <"$work/calls" | tr -d ' '; }
annotations() { grep -c "^::$1 " <<<"$output" || true; }

run resolve-packages.sh
[[ "$code" == 0 && $(calls) == 1 ]] || fail 'packages that are there must be resolved once'
grep -q -- '-resolvePackageDependencies' "$work/calls" || fail 'the first step only resolves packages'
[[ $(annotations warning) == 0 ]] || fail 'a success needs no annotation'

run resolve-packages.sh --fail "$refusal" --fail "$refusal"
[[ "$code" == 0 && $(calls) == 3 ]] || fail 'a refused download must be tried again'
[[ $(annotations warning) == 2 && $(annotations error) == 0 ]] || fail 'each refusal must be reported on one line'
grep '^::warning' <<<"$output" | grep -q 'returned error: 429' || fail 'the reason must be in the annotation'

run resolve-packages.sh --fail "$refusal" --fail "$refusal" --fail "$refusal" --fail "$refusal" --fail "$refusal"
[[ "$code" == 74 && $(calls) == 4 ]] || fail 'a lasting refusal must end the build'
[[ $(annotations error) == 1 ]] || fail 'a lasting refusal must be reported as an error'

run resolve-packages.sh --fail "xcodebuild: error: Could not resolve package dependencies:
  product 'Missing' required by package 'app' target 'App' not found"
[[ "$code" == 74 && $(calls) == 1 ]] || fail 'only refused downloads may be tried again'
grep '^::warning' <<<"$output" | grep -q "product 'Missing'" || fail 'the lines below the summary belong to the reason'

result="$work/tests.xcresult"
run test-app.sh SIMULATOR "$result" full
[[ "$code" == 0 && $(calls) == 1 ]] || fail 'the simulator tests must run once'
grep -q -- "-destination platform=iOS Simulator,id=SIMULATOR -resultBundlePath $result .* test\$" "$work/calls" \
  || fail 'the simulator tests need their device and result bundle'

run test-app.sh --fail "/app/Tests/ModelTests.swift:12: error: -[Tests testBattery] : \"57%\" is not \"58%\"" SIMULATOR "$result" full
[[ "$code" == 74 && $(annotations error) == 1 ]] || fail 'a failed test must fail the script and be reported'
grep '^::error' <<<"$output" | grep -q 'ModelTests.swift:12.*57%25' || fail 'the failed test must be named in the annotation'

export RUNNER_TEMP="$work/runner"
run resolve-packages.sh
grep -q -- "-derivedDataPath $RUNNER_TEMP/DerivedData" "$work/calls" || fail 'the workflows build in this folder'
mkdir -p "$RUNNER_TEMP/DerivedData/SourcePackages"
run test-app.sh SIMULATOR "$result" full
grep -q -- "-clonedSourcePackagesDirPath $RUNNER_TEMP/DerivedData/SourcePackages" "$work/calls" \
  || fail 'the simulator tests must reuse the resolved packages'

echo 'iOS build scripts OK'
