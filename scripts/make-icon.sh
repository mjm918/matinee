#!/bin/bash
# Makes the app icon: draws its two layers, then packs Resources/Matinee.icon into Assets.car and Matinee.icns.
# Needs Xcode 26 or later. The results are in the repo, so building Matinee does not need this.
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
swift build --product Matinee >/dev/null
.build/debug/Matinee --lab icon Resources/Matinee.icon/Assets
mkdir "$WORK/out"
xcrun actool Resources/Matinee.icon --compile "$WORK/out" --app-icon Matinee --output-partial-info-plist "$WORK/part.plist" \
  --platform macosx --minimum-deployment-target 26.0 --errors --warnings --output-format human-readable-text >/dev/null
cp "$WORK/out/Assets.car" "$WORK/out/Matinee.icns" Resources/
if [ -n "${1:-}" ]; then
  "$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool" Resources/Matinee.icon --export-image --output-file "$1" --platform macOS --rendition Default --width 512 --height 512 --scale 2 >/dev/null
fi
echo "Made Resources/Assets.car and Resources/Matinee.icns"
