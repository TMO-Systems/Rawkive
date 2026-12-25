#!/bin/bash
# Stops if something private is about to become public. Prints file names only, never the finding.
set -euo pipefail
cd "$(dirname "$0")/.."
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then list() { git ls-files -co --exclude-standard -z; }
else list() { find . -type f -not -path './.build/*' -not -path './dist/*' -print0; }; fi
bad=0
check() {
  local found
  found="$(list | xargs -0 grep -lIE -e "$2" -- 2>/dev/null | grep -v 'scripts/check-private.sh' || true)"
  if [[ -n "$found" ]]; then echo "Possible $1 in:"; echo "$found"; bad=1; fi
}
check "home folder path" '/Users/[A-Za-z0-9_.-]+/'
check "private key" 'BEGIN [A-Z ]*PRIVATE KEY'
check "access token" '(gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|sk-[A-Za-z0-9_-]{20,})'
check "e-mail address" '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.(de|com|net|org|io|systems)'
if [[ $bad == 0 ]]; then echo "Nothing private found."; fi
exit $bad
