#!/bin/bash
# Builds dist/Rawkive.app.
#   VERSION=1.0.0        version shown to users
#   BUILD=1              must grow with every release, Sparkle compares it
#   UNIVERSAL=1          Apple silicon and Intel
#   FEED_URL, PUBLIC_KEY turn on automatic updates
#   SIGN_IDENTITY        "Developer ID Application: …" (default: ad-hoc, no Apple account needed)
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-0.0.0}"; BUILD="${BUILD:-1}"; SIGN_IDENTITY="${SIGN_IDENTITY:--}"
FEED_URL="${FEED_URL:-}"; PUBLIC_KEY="${PUBLIC_KEY:-}"
OUT="${OUT:-dist}"; APP="$OUT/Rawkive.app"

# Keep the builder's folder names out of the published app.
hide=(-Xswiftc -file-prefix-map -Xswiftc "$PWD=.")
archs=("$(uname -m)"); [[ "${UNIVERSAL:-0}" == 1 ]] && archs=(arm64 x86_64)
bins=()
for a in "${archs[@]}"; do
  swift build -c release --triple "$a-apple-macosx14.0" --product Rawkive "${hide[@]}"
  bins+=("$(swift build -c release --triple "$a-apple-macosx14.0" --show-bin-path)/Rawkive")
done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources"
lipo -create "${bins[@]}" -output "$APP/Contents/MacOS/Rawkive"
strip -Sx "$APP/Contents/MacOS/Rawkive"
ditto .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$APP/Contents/Frameworks/Sparkle.framework"
cp LICENSE "$APP/Contents/Resources/" 2>/dev/null || true
cp .build/checkouts/Sparkle/LICENSE "$APP/Contents/Resources/Sparkle-LICENSE.txt"
mkdir -p "$APP/Contents/Resources/Fonts"
cp assets/fonts/* "$APP/Contents/Resources/Fonts/"
ditto assets/lightroom/Rawkive.lrplugin "$APP/Contents/Resources/Rawkive.lrplugin"
icons="$(mktemp -d)"
swift scripts/make-icon.swift assets/rawkive-app-icon.svg "$icons/Rawkive.iconset"
iconutil -c icns "$icons/Rawkive.iconset" -o "$APP/Contents/Resources/Rawkive.icns"
rm -rf "$icons"

sed -e "s|@VERSION@|$VERSION|" -e "s|@BUILD@|$BUILD|" -e "s|@FEED_URL@|$FEED_URL|" -e "s|@PUBLIC_KEY@|$PUBLIC_KEY|" scripts/Info.plist > "$APP/Contents/Info.plist"
for l in de en; do
  mkdir -p "$APP/Contents/Resources/$l.lproj"
  cp "scripts/$l.strings" "$APP/Contents/Resources/$l.lproj/InfoPlist.strings"
done
plutil -lint -s "$APP/Contents/Info.plist"

# Sign from the inside out. The hardened runtime keeps other programs from loading their code into Rawkive.
opts=(--force --sign "$SIGN_IDENTITY" --options runtime); own=()
if [[ "$SIGN_IDENTITY" != "-" ]]; then opts+=(--timestamp); else
  # Without an Apple account, nothing tells macOS that Rawkive and Sparkle come from the same maker.
  own=(--entitlements scripts/ad-hoc.entitlements)
fi
fw="$APP/Contents/Frameworks/Sparkle.framework"
for part in XPCServices/Installer.xpc XPCServices/Downloader.xpc Autoupdate Updater.app; do
  codesign "${opts[@]}" --preserve-metadata=entitlements "$fw/Versions/B/$part"
done
codesign "${opts[@]}" "$fw"
codesign "${opts[@]}" ${own[@]+"${own[@]}"} "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP $VERSION ($BUILD)"
