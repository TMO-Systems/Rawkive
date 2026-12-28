#!/bin/bash
# Stops if something private is about to become public. Prints file names only, never the finding.
#   --history   also checks every commit: files and messages, and the address you commit with
# The names and addresses of other contributors are their own choice and are not checked.
# Words that only you know can go into .git/private-words, one per line. That file never leaves your Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
self='scripts/check-private.sh'
home='/(Users|home)/[A-Za-z0-9_.-]+/'
key='BEGIN [A-Z ]*PRIVATE KEY'
token='(gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|sk-[A-Za-z0-9_-]{20,}|xox[abprs]-[A-Za-z0-9-]{10,}|glpat-[A-Za-z0-9_-]{20,}|SPARKLE_PRIVATE_KEY=[A-Za-z0-9+/]{20,})'
mail='[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}'
# Addresses that belong to nobody, and names of images such as icon_16x16@2x.png.
fine='@(users\.noreply\.github\.com|noreply\.github\.com|example\.(com|org))|git@github\.com|@[23]x\.'
words=""; [[ -s .git/private-words ]] && words="$(grep -v '^ *$' .git/private-words | paste -sd '|' -)"

# The account name in your noreply address is public anyway, so it may be the name of your commits.
login="$(git config user.email 2>/dev/null | sed -nE 's/^[0-9]+\+([A-Za-z0-9-]+)@users\.noreply\.github\.com$/\1/p' || true)"
people() { git log -1 --format='%an%n%ae%n%cn%n%ce' "$1" | if [[ -n "$login" ]]; then sed -E "s/^([0-9]+\+$login@users\.noreply\.github\.com|$login)$//"; else cat; fi; }

bad=0
report() { if [[ -n "$2" ]]; then echo "Possible $1 in:"; echo "$2" | sort -u; bad=1; fi; }

if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then list() { git ls-files -co --exclude-standard -z; }
else list() { find . -type f -not -path './.build/*' -not -path './dist/*' -print0; }; fi
existing() { list | while IFS= read -r -d '' f; do [[ -f "$f" && "$f" != "$self" ]] && printf '%s\0' "$f"; done; true; }
# Images can carry paths and names, too, so these checks read every kind of file.
check() { report "$1" "$(existing | LC_ALL=C xargs -0 grep -alE${3:-} -e "$2" -- /dev/null 2>/dev/null || true)"; }
check "home folder path" "$home"
check "private key" "$key"
check "access token" "$token"
[[ -z "$words" ]] || check "private word" "$words" i
report "e-mail address" "$(existing | LC_ALL=C xargs -0 grep -IoHE -e "$mail" -- /dev/null 2>/dev/null | grep -vE "$fine" | cut -d: -f1 || true)"

if [[ "${1:-}" == --history ]]; then
  while read -r c; do
    for p in "$home" "$key" "$token"; do report "private content of commit ${c:0:9}" "$(git grep -alE -e "$p" "$c" -- ":!$self" | cut -d: -f2- || true)"; done
    [[ -z "$words" ]] || report "private word of commit ${c:0:9}" "$(git grep -aliE -e "$words" "$c" -- ":!$self" | cut -d: -f2- || true)"
    report "e-mail address of commit ${c:0:9}" "$(git grep -IoE -e "$mail" "$c" -- ":!$self" | grep -vE "$fine" | cut -d: -f2 || true)"
    text="$(git log -1 --format='%B' "$c" | grep -viE '^(signed-off|reported|reviewed|tested|suggested|co-authored)-by:' || true)"
    who="$(people "$c"; git log -1 --format='%B' "$c")"
    if grep -oE "$mail" <<<"$text" | grep -qvE "$fine" || grep -qE "$home|$token" <<<"$text" || { [[ -n "$words" ]] && grep -qiE "$words" <<<"$who"; }; then
      report "private data" "the message or author of commit ${c:0:9}"
    fi
  done < <(git rev-list --all)
  # Only on your own Mac: your next commit would publish this address.
  own="$(git config user.email || true)"
  if [[ -z "${CI:-}" && -n "$own" ]] && ! grep -qE "$fine" <<<"$own"; then report "private address" "git config user.email (GitHub shows your noreply address under Settings, Emails)"; fi
fi
if [[ $bad == 0 ]]; then echo "Nothing private found."; fi
exit $bad
