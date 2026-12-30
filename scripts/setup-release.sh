#!/bin/bash
# Once: gives GitHub what it needs to make releases by itself. Run it in Terminal: it asks for the one thing only you know.
#   scripts/setup-release.sh [folder with Apple's files]     (else ../certs)
# Nothing is shown or kept here. GitHub keeps them locked: they can be used there, not read.
set -euo pipefail
cd "$(dirname "$0")/.."
CERTS="${1:-../certs}" CODE="$(gh repo view --json nameWithOwner --jq .nameWithOwner)"
stop() { echo "$1" >&2; exit 1; }
[ -t 0 ] || stop "Run this in Terminal, so that you can type."
P12="$(ls "$CERTS"/*.p12 2>/dev/null | head -n 1)"
for f in "$P12" "$CERTS/GithubAPIAppStore.p8" "$CERTS/KEY_ID" "$CERTS/ISSUER_ID"; do [ -s "$f" ] || stop "Missing in $CERTS: the .p12, GithubAPIAppStore.p8, KEY_ID or ISSUER_ID."; done
put() { gh secret set "$1" -R "$CODE" >/dev/null && echo "  ✓ $1"; }

echo "The password of $(basename "$P12"), typed unseen:"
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

echo "Done. From now on a pushed tag like v0.2.0 makes a release."
