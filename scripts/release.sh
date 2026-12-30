#!/bin/bash
# Makes a release of Matinee in dist/: signed, checked by Apple, ready to download.
#   Matinee-<version>.dmg   what people download
#   Matinee-<version>.zip   what Matinee's own updater takes: keep it on every release
#   SHA256SUMS
#
#   scripts/release.sh 0.2.0             makes the files, publishes nothing
#   scripts/release.sh 0.2.0 --publish   and puts them on the public releases page
#   scripts/release.sh 0.0.0 --trial     on a Mac without the certificate: shows that everything builds, for no one to use
#
# GitHub runs this when a tag is pushed (.github/workflows/release.yml). When GitHub has no Mac free, run it here with --publish.
# To publish:
#   1. Put the version in Resources/Info.plist and what is new in .github/releases/v<version>.md, and push that to main.
#   2. git tag -a v0.2.0 -m "Matinee 0.2.0" && git push origin v0.2.0
#
# Apple's key for the check comes from a folder with GithubAPIAppStore.p8, KEY_ID and ISSUER_ID (MATINEE_CERTS, else ../certs),
# or from NOTARY_KEY (its text), NOTARY_KEY_ID and NOTARY_ISSUER.
set -euo pipefail
cd "$(dirname "$0")/.."
stop() { if [ -n "${CI:-}" ]; then echo "::error::$1"; else echo "error: $1" >&2; fi; exit 1; }

# Not for the programs that build: only for the ones that talk to Apple and to the releases page.
export -n NOTARY_KEY NOTARY_KEY_ID NOTARY_ISSUER GH_TOKEN
hub() { if [ -n "${GH_TOKEN:-}" ]; then GH_TOKEN="$GH_TOKEN" gh "$@"; else gh "$@"; fi; }
VERSION="${1:-}" MODE="${2:-}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || stop "Give a version like 1.2.3."
case "$MODE" in ""|--publish|--trial) ;; *) stop "I do not know $MODE." ;; esac
PLACE="$(/usr/libexec/PlistBuddy -c 'Print :MatineeReleases' Resources/Info.plist)"
NOTES=".github/releases/v$VERSION.md"

if [ "$MODE" = "--publish" ]; then
  # A release is always exactly what is on GitHub under its tag.
  [ -z "$(git status --porcelain)" ] || stop "There are changes that are not committed."
  [ "$(git rev-parse HEAD)" = "$(git rev-parse -q --verify "refs/tags/v$VERSION^{commit}" || true)" ] || stop "This is not what the tag v$VERSION names."
  [ -n "$(git ls-remote origin "refs/tags/v$VERSION")" ] || stop "The tag v$VERSION is not on GitHub yet."
  { git fetch -q origin main && git merge-base --is-ancestor HEAD FETCH_HEAD; } || stop "What the tag names is not in main."
  [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)" = "$VERSION" ] || stop "Resources/Info.plist does not say $VERSION."
  [ -s "$NOTES" ] || stop "$NOTES is missing. Matinee shows it to people as what is new."
  # Leaves a loose word there that belongs to nothing: the only way to know that this login may write.
  hub api "repos/$PLACE/git/blobs" -f content=check --silent 2>/dev/null || stop "$PLACE is not there, or this login may not write to it."
  if hub release view "v$VERSION" -R "$PLACE" >/dev/null 2>&1; then stop "$VERSION is already out."; fi
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
APP="$WORK/Matinee.app"
# The same number wherever it is built, and always higher than before.
MATINEE_BUILD="$(git rev-list --count HEAD)"
export MATINEE_OUT="$APP" MATINEE_VERSION="$VERSION" MATINEE_BUILD MATINEE_UPDATES=on
if [ "$MODE" = "--trial" ]; then export MATINEE_SIGN_ID=-; else export MATINEE_TIMESTAMP=1; fi
scripts/build-app.sh release
TEAM="$(codesign -dv "$APP" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
if [ "$MODE" != "--trial" ]; then
  [[ "$TEAM" =~ ^[A-Z0-9]{10}$ ]] || stop "There is no Developer ID certificate here. Matinee only takes updates signed with it."
  if [ -z "${NOTARY_KEY:-}" ]; then
    CERTS="${MATINEE_CERTS:-../certs}"
    [ -f "$CERTS/GithubAPIAppStore.p8" ] || stop "Apple's key is not here (NOTARY_KEY, or a file in $CERTS)."
    NOTARY_KEY="$(cat "$CERTS/GithubAPIAppStore.p8")" NOTARY_KEY_ID="$(cat "$CERTS/KEY_ID")" NOTARY_ISSUER="$(cat "$CERTS/ISSUER_ID")"
  fi
  # A key pasted with a space or Enter at its end keeps them.
  NOTARY_KEY_ID="$(tr -d '[:space:]' <<< "${NOTARY_KEY_ID:-}")" NOTARY_ISSUER="$(tr -d '[:space:]' <<< "${NOTARY_ISSUER:-}")"
  { [ -n "$NOTARY_KEY_ID" ] && [ -n "$NOTARY_ISSUER" ]; } || stop "The key's id or the issuer's id is empty."
  (umask 077; printf '%s\n' "$NOTARY_KEY" > "$WORK/apple.p8")
fi

# Apple looks at it, so macOS opens it without a warning.
check() {
  local said id
  said="$(xcrun notarytool submit "$1" --key "$WORK/apple.p8" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER" --wait --output-format json)" || true
  if [ "$(plutil -extract status raw - <<< "$said" 2>/dev/null)" != "Accepted" ]; then
    id="$(plutil -extract id raw - <<< "$said" 2>/dev/null)" && xcrun notarytool log "$id" --key "$WORK/apple.p8" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER" >&2 || true
    stop "Apple did not accept $(basename "$1")."
  fi
}
# Apple's ticket goes on the file too, for Macs without a line. Its server drops the line now and then.
staple() { local try; for try in 1 2 3 4 5; do xcrun stapler staple -q "$1" && return 0; sleep $((try * 15)); done; return 1; }

rm -rf dist; mkdir -p dist
ZIP="dist/Matinee-$VERSION.zip" DMG="dist/Matinee-$VERSION.dmg"
if [ "$MODE" != "--trial" ]; then
  echo "Apple looks at the app…"
  ditto -c -k --keepParent "$APP" "$WORK/apple.zip"
  check "$WORK/apple.zip"
  staple "$APP" || stop "Apple's ticket did not go on the app."
  spctl --assess --type execute "$APP"
fi
ditto -c -k --keepParent "$APP" "$ZIP"
scripts/make-dmg.sh "$APP" "$DMG"
if [ "$MODE" != "--trial" ]; then
  echo "Apple looks at the installer…"
  codesign --force --timestamp ${MATINEE_KEYCHAIN:+--keychain "$MATINEE_KEYCHAIN"} --sign "${MATINEE_SIGN_ID:-$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=\(Developer ID Application: .*\)/\1/p')}" "$DMG"
  check "$DMG"
  staple "$DMG" || echo "The installer has no ticket on it. The app in it has one, so that is no trouble."
  spctl --assess --type open --context context:primary-signature "$DMG"
fi
(cd dist && shasum -a 256 Matinee-* > SHA256SUMS && cat SHA256SUMS)

# Once more what the updater looks for, in the very file it takes.
ditto -x -k "$ZIP" "$WORK/again"
codesign --verify --deep --strict "$WORK/again/Matinee.app"
for want in "CFBundleShortVersionString=$VERSION" "MatineeUpdates=on" "CFBundleIdentifier=app.matinee.desktop"; do
  [ "$(/usr/libexec/PlistBuddy -c "Print :${want%%=*}" "$WORK/again/Matinee.app/Contents/Info.plist")" = "${want#*=}" ] || stop "The file for the updater is not right: $want."
done

if [ "$MODE" = "--publish" ]; then
  # GitHub keeps it hidden until all files are there, so no Matinee sees half a release.
  hub release create "v$VERSION" dist/* -R "$PLACE" --title "Matinee $VERSION" --notes-file "$NOTES"
fi
echo "Matinee $VERSION is $([ "$MODE" = "--publish" ] && echo out || echo in dist)."
