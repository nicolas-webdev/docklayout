#!/bin/bash
# Runs a build command with an Apple Developer ID certificate and a notarization key
# that arrive in the environment, then removes both from this Mac.
#
#   scripts/with-apple-signing.sh <command> [argument...]
#
# Reads (the same five names in every repository that signs with this certificate):
#   APPLE_CERTIFICATE            Developer ID Application certificate with its private key:
#                                a .p12 file in base64
#   APPLE_CERTIFICATE_PASSWORD   password of that .p12 file
#   APPLE_API_KEY                key ID of an App Store Connect team key
#   APPLE_API_ISSUER             issuer ID shown above the list of team keys
#   APPLE_API_KEY_CONTENT        text of its .p8 file
#
# Gives the command:
#   APPLE_SIGNING_IDENTITY, APPLE_KEYCHAIN                      for codesign
#   APPLE_API_KEY, APPLE_API_ISSUER, APPLE_API_KEY_PATH         for notarytool
#
# Nothing here names an app, so another Mac project can copy this file as it is.
set -euo pipefail

fail() { echo "with-apple-signing: $*" >&2; exit 1; }
(( $# > 0 )) || { echo "Usage: scripts/with-apple-signing.sh <command> [argument...]" >&2; exit 2; }

missing=()
for name in APPLE_CERTIFICATE APPLE_CERTIFICATE_PASSWORD APPLE_API_KEY APPLE_API_ISSUER APPLE_API_KEY_CONTENT; do
  [[ -n "${!name:-}" ]] || missing+=("$name")
done
(( ${#missing[@]} == 0 )) || fail "not set: ${missing[*]}"

umask 077
work="$(mktemp -d)"
keychain="$work/signing.keychain-db"
# The user's keychain search list, one path per line. Paths may hold spaces.
searched=()
while IFS= read -r line; do
  line="${line#"${line%%[![:space:]]*}"}"
  line="${line#\"}"
  [[ -z "$line" ]] || searched+=("${line%\"}")
done < <(security list-keychains -d user)

clean_up() {
  security list-keychains -d user -s ${searched[@]+"${searched[@]}"} || true
  security delete-keychain "$keychain" 2>/dev/null || true
  rm -rf "$work"
}
trap clean_up EXIT
trap 'exit 1' HUP INT TERM

printf '%s' "$APPLE_CERTIFICATE" | base64 --decode > "$work/certificate.p12" 2>/dev/null \
  || fail "APPLE_CERTIFICATE is not base64."
printf '%s\n' "$APPLE_API_KEY_CONTENT" > "$work/key.p8"
grep -q 'BEGIN PRIVATE KEY' "$work/key.p8" || fail "APPLE_API_KEY_CONTENT is not the text of a .p8 key."

password="$(uuidgen)"
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$work/certificate.p12" -k "$keychain" -P "$APPLE_CERTIFICATE_PASSWORD" -T /usr/bin/codesign >/dev/null \
  || fail "the certificate did not import. Check APPLE_CERTIFICATE_PASSWORD."
rm -f "$work/certificate.p12"
# Lets codesign use the key without a dialog.
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" ${searched[@]+"${searched[@]}"}

# A .p12 can hold several identities. Exactly one may be a Developer ID Application.
found="$(security find-identity -p codesigning "$keychain" | awk '/"Developer ID Application: / && !seen[$2]++')"
[[ -n "$found" ]] || fail "the .p12 file holds no Developer ID Application certificate with its private key."
[[ "$(printf '%s\n' "$found" | wc -l | tr -d ' ')" == 1 ]] || fail "the .p12 file holds more than one Developer ID Application certificate."
[[ "$found" != *CERT_EXPIRED* ]] || fail "the Developer ID Application certificate has expired."

APPLE_SIGNING_IDENTITY="$(printf '%s\n' "$found" | awk '{ print $2 }')"
APPLE_KEYCHAIN="$keychain"
APPLE_API_KEY_PATH="$work/key.p8"
export APPLE_SIGNING_IDENTITY APPLE_KEYCHAIN APPLE_API_KEY APPLE_API_ISSUER APPLE_API_KEY_PATH
unset APPLE_CERTIFICATE APPLE_CERTIFICATE_PASSWORD APPLE_API_KEY_CONTENT password
umask 022

"$@"
