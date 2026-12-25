#!/usr/bin/env bash
# Downloads the libraries. XcodeGen runs this after writing the project, so that the builds after it
# need no network. GitHub refuses some downloads from the shared macOS runners for a while, and
# xcodebuild gives up at the first refusal (exit 74); here a refused or broken download is tried again.
set -euo pipefail
command -v xcodebuild >/dev/null || exit 0
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
arguments=(-resolvePackageDependencies -project "$here/../../apps/ios/BlueBandMap.xcodeproj" -scheme BlueBandMap)
# The folder that the workflows build in; test-app.sh reuses its packages too.
if [[ -n "${RUNNER_TEMP:-}" ]]; then arguments+=(-derivedDataPath "$RUNNER_TEMP/DerivedData"); fi
# What git says then. A repository or revision that does not exist reads differently.
refused='unable to access|could not read Username|RPC failed|early EOF|unexpected disconnect'
log=$(mktemp)
trap 'rm -f -- "$log"' EXIT
export ANNOTATE_LOG=$log ANNOTATE_LEVEL=warning
for pause in ${RESOLVE_PAUSES:-30 90 180} ''; do
  code=0
  { "$here/annotate.sh" "$here/fetch-vietmap.sh" && "$here/annotate.sh" xcodebuild "${arguments[@]}"; } || code=$?
  if [[ "$code" == 0 ]]; then exit 0; fi
  # Waiting does not help against any other error. Its annotation has the reason already.
  grep -Eq "$refused" "$log" || exit "$code"
  if [[ -z "$pause" ]]; then break; fi
  echo "The download was refused; trying again in $pause s."
  sleep "$pause"
done
echo '::error title=Swift packages::Not downloaded. The warnings of this step give the reason.'
exit "$code"
