#!/bin/bash
# Prints what CHANGELOG.md says about a version.  Usage: scripts/notes.sh 1.0.0
set -euo pipefail
cd "$(dirname "$0")/.."
text="$(awk -v v="## $1" '/^## /{on = ($0 == v || index($0, v " ") == 1); next} on' CHANGELOG.md | sed -e '/./,$!d')"
[[ -n "$text" ]] || { echo "CHANGELOG.md has no section \"## $1\"." >&2; exit 1; }
printf '%s\n' "$text"
