#!/bin/bash
# Builds build/Matinee.app. Use: scripts/build-app.sh [debug|release]
#   MATINEE_OUT=/some/where/Matinee.app   puts it somewhere else (test copies)
#   MATINEE_SIGN_ID="Developer ID Application: …"   picks the identity ("-" signs for this Mac only)
#   MATINEE_VERSION=0.2.0  MATINEE_BUILD=7  MATINEE_TIMESTAMP=1  MATINEE_UPDATES=on   for a release (scripts/release.sh sets them)
#   MATINEE_KEYCHAIN=/path/to.keychain-db   where the identity is, when it is not in the usual keychain
# A "Developer ID Application" certificate in the keychain is used when there is one. With the same signature every
# time, macOS keeps the yes for Screen Recording and Accessibility, and the Keychain keeps trusting the app.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
swift build -c "$CONFIG" --product Matinee
swift build -c "$CONFIG" --product matinee-cli
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

# Put together and signed outside this folder: Documents keeps adding Finder data to new folders, and signing refuses it.
OUT="${MATINEE_OUT:-build/Matinee.app}"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/Matinee.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN/Matinee" "$APP/Contents/MacOS/Matinee"
cp "$BIN/matinee-cli" "$APP/Contents/Helpers/matinee"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/Assets.car Resources/Matinee.icns "$APP/Contents/Resources/"
PLIST="$APP/Contents/Info.plist"
if [ -n "${MATINEE_VERSION:-}" ]; then /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $MATINEE_VERSION" "$PLIST"; fi
if [ -n "${MATINEE_BUILD:-}" ]; then /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $MATINEE_BUILD" "$PLIST"; fi
# Only released copies update themselves. A copy built to be worked on is never replaced by a release.
if [ "${MATINEE_UPDATES:-}" = "on" ]; then /usr/libexec/PlistBuddy -c "Add :MatineeUpdates string on" "$PLIST"; fi
xattr -cr "$APP" 2>/dev/null || true

SIGN="${MATINEE_SIGN_ID:-$(security find-identity -v -p codesigning ${MATINEE_KEYCHAIN:+"$MATINEE_KEYCHAIN"} 2>/dev/null | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | head -n 1)}"
SIGN="${SIGN:--}"
FLAGS=(--force --sign "$SIGN")
if [ "$SIGN" != "-" ]; then
  FLAGS+=(--options runtime)
  if [ "${MATINEE_TIMESTAMP:-}" = "1" ]; then FLAGS+=(--timestamp); else FLAGS+=(--timestamp=none); fi
  if [ -n "${MATINEE_KEYCHAIN:-}" ]; then FLAGS+=(--keychain "$MATINEE_KEYCHAIN"); fi
fi
codesign "${FLAGS[@]}" --identifier app.matinee.desktop.cli "$APP/Contents/Helpers/matinee"
codesign "${FLAGS[@]}" --entitlements Resources/Matinee.entitlements "$APP"
codesign --verify --deep --strict "$APP"
if [ "$SIGN" = "-" ]; then echo "Signed for this Mac only."; else echo "Signed by $SIGN"; fi
mkdir -p "$(dirname "$OUT")"
rm -rf "$OUT"
ditto "$APP" "$OUT"
echo "Built $OUT"
