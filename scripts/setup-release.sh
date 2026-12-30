#!/bin/bash
# Once: gives GitHub what it needs to make releases by itself. Run it in Terminal: it asks for two things only you have.
#   scripts/setup-release.sh [folder with Apple's files]     (else ../certs)
# Nothing is shown or kept here. GitHub keeps them locked: they can be used there, not read.
set -euo pipefail
cd "$(dirname "$0")/.."
CERTS="${1:-../certs}" CODE="$(gh repo view --json nameWithOwner --jq .nameWithOwner)"
PLACE="$(/usr/libexec/PlistBuddy -c 'Print :MatineeReleases' Resources/Info.plist)"
stop() { echo "$1" >&2; exit 1; }
[ -t 0 ] || stop "Run this in Terminal, so that you can type."
P12="$(ls "$CERTS"/*.p12 2>/dev/null | head -n 1)"
for f in "$P12" "$CERTS/GithubAPIAppStore.p8" "$CERTS/KEY_ID" "$CERTS/ISSUER_ID"; do [ -s "$f" ] || stop "Missing in $CERTS: the .p12, GithubAPIAppStore.p8, KEY_ID or ISSUER_ID."; done
gh api "repos/$PLACE" >/dev/null 2>&1 || stop "$PLACE is not on GitHub yet. Make it first."
put() { gh secret set "$1" -R "$CODE" >/dev/null && echo "  ✓ $1"; }

echo "1 of 2. The password of $(basename "$P12"), typed unseen:"
while true; do
  read -rs PASSWORD
  if printf '%s' "$PASSWORD" | openssl pkcs12 -in "$P12" -noout -passin stdin 2>/dev/null; then break; fi
  echo "That does not open it. Once more:"
done
base64 -i "$P12" | put MACOS_CERTIFICATE
printf '%s' "$PASSWORD" | put MACOS_CERTIFICATE_PASSWORD
put APPLE_NOTARY_KEY < "$CERTS/GithubAPIAppStore.p8"
tr -d '[:space:]' < "$CERTS/KEY_ID" | put APPLE_NOTARY_KEY_ID
tr -d '[:space:]' < "$CERTS/ISSUER_ID" | put APPLE_NOTARY_ISSUER

echo
echo "2 of 2. A token that may write to $PLACE and nothing else. The page opens now:"
echo "   Repository access › Only select repositories › ${PLACE#*/}, then Generate token, then copy it."
open "https://github.com/settings/personal-access-tokens/new?name=${PLACE#*/}&description=Publishes+new+versions&target_name=${PLACE%/*}&expires_in=366&contents=write"
echo "Paste it here, unseen, and press Enter:"
while true; do
  read -rs TOKEN
  # Leaves a loose word there that belongs to nothing: the only way to know that it may write.
  if [ -n "$TOKEN" ] && GH_TOKEN="$TOKEN" gh api "repos/$PLACE/git/blobs" -f content=check --silent 2>/dev/null; then break; fi
  echo "That one may not write to $PLACE. Once more:"
done
printf '%s' "$TOKEN" | put RELEASES_TOKEN
echo
echo "Done. From now on a pushed tag like v0.1.0 makes a release. The token ends in a year: run this again then."
