#!/bin/bash
# Runs the tests. Works with Xcode and with the Command Line Tools alone.
set -euo pipefail
cd "$(dirname "$0")/.."
flags=()
dev="$(xcode-select -p)"
if [[ "$dev" == *CommandLineTools* ]]; then
  fw="$dev/Library/Developer/Frameworks"
  lib="$dev/Library/Developer/usr/lib"
  flags=(-Xswiftc -F -Xswiftc "$fw" -Xlinker -F -Xlinker "$fw" -Xlinker -rpath -Xlinker "$fw" -Xlinker -rpath -Xlinker "$lib")
fi
swift test ${flags[@]+"${flags[@]}"} "$@"
