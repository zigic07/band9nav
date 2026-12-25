#!/usr/bin/env bash
# Runs xcodebuild. A failure repeats its first errors as a GitHub annotation, because the log of a
# workflow can be read only after signing in. XCODEBUILD_LOG keeps the output, and
# XCODEBUILD_ANNOTATION is the level, "error" unless set.
set -uo pipefail
log=${XCODEBUILD_LOG:-$(mktemp)}
xcodebuild "$@" 2>&1 | tee "$log"
code=${PIPESTATUS[0]}
if [[ "$code" != 0 ]]; then
  reason=$(tr -d '\r' <"$log" | awk '
    /Could not resolve package dependencies/ { follow = 6 }
    (/(error|fatal): / || follow-- > 0) && !seen[$0]++ && ++count <= 10 {
      line = substr($0, 1, 300); gsub(/%/, "%25", line)
      printf "%s%s", separator, line; separator = "%0A"
    }')
  echo "::${XCODEBUILD_ANNOTATION:-error} title=xcodebuild exit $code::${reason:-No error line in the log.}"
fi
exit "$code"
