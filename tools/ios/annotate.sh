#!/usr/bin/env bash
# Runs a command. A failure repeats its first errors as a GitHub annotation, because the log of a
# workflow can be read only after signing in. ANNOTATE_LOG keeps the output, and ANNOTATE_LEVEL is
# "error" unless set.
set -uo pipefail
log=${ANNOTATE_LOG:-$(mktemp)}
"$@" 2>&1 | tee "$log"
code=${PIPESTATUS[0]}
if [[ "$code" != 0 ]]; then
  reason=$(tr -d '\r' <"$log" | awk '
    /Could not resolve package dependencies/ { follow = 6 }
    # Not the source lines that Xcode prints below a warning, such as "withError error: Swift.Error".
    (/^ *(error|fatal): / || /: ([Ff]atal )?(error|fatal): / || follow-- > 0) && !seen[$0]++ && ++count <= 10 {
      line = substr($0, 1, 300); gsub(/%/, "%25", line)
      printf "%s%s", separator, line; separator = "%0A"
    }')
  echo "::${ANNOTATE_LEVEL:-error} title=$(basename "$1") exit $code::${reason:-No error line in the log.}"
fi
exit "$code"
