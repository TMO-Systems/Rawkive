#!/bin/bash
# Packs dist/Rawkive.app and signs the update.  Usage: scripts/package.sh 1.0.0 https://…/download/v1.0.0/ < private-key
set -euo pipefail
cd "$(dirname "$0")/.."
version="$1"; prefix="$2"; OUT="${OUT:-dist}"
rm -rf "$OUT/release"; mkdir -p "$OUT/release"
# Without these switches some unpackers leave extra files behind that break the signature.
ditto -c -k --norsrc --noextattr --keepParent "$OUT/Rawkive.app" "$OUT/release/Rawkive-$version.zip"
test="$(mktemp -d)"; trap 'rm -rf "$test"' EXIT
unzip -q "$OUT/release/Rawkive-$version.zip" -d "$test"
codesign --verify --deep --strict "$test/Rawkive.app"
.build/artifacts/sparkle/Sparkle/bin/generate_appcast --ed-key-file - --download-url-prefix "$prefix" "$OUT/release"
grep -q edSignature "$OUT/release/appcast.xml"
# The app also refuses a feed that is not signed as a whole.
grep -q 'sparkle-signatures' "$OUT/release/appcast.xml"
