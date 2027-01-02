#!/bin/bash
# Sends a signed app or disk image to Apple's notary service, waits for the answer,
# prints Apple's log, and staples the ticket.
#
#   scripts/notarize.sh <App.app | image.dmg>
#
# Signs in with APPLE_API_KEY, APPLE_API_ISSUER and APPLE_API_KEY_PATH, which
# with-apple-signing.sh sets, or with NOTARY_PROFILE, a keychain profile made once with
# `xcrun notarytool store-credentials`.
set -euo pipefail
if (( $# != 1 )) || [[ ! -e "$1" ]]; then
  echo "Usage: scripts/notarize.sh <App.app | image.dmg>" >&2
  exit 2
fi
target="$1"

if [[ -n "${APPLE_API_KEY_PATH:-}" ]]; then
  account=(--key "$APPLE_API_KEY_PATH" --key-id "$APPLE_API_KEY" --issuer "$APPLE_API_ISSUER")
elif [[ -n "${NOTARY_PROFILE:-}" ]]; then
  account=(--keychain-profile "$NOTARY_PROFILE")
else
  echo "notarize: set APPLE_API_KEY_PATH, APPLE_API_KEY and APPLE_API_ISSUER, or NOTARY_PROFILE." >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
upload="$target"
if [[ -d "$target" ]]; then
  # The service takes archives, not folders. The ticket is for the app inside.
  upload="$work/$(basename "$target").zip"
  ditto -c -k --keepParent "$target" "$upload"
fi

value() { plutil -extract "$1" raw -o - "$work/report.json" 2>/dev/null || true; }

echo "Notarizing $(basename "$target")"
submitted=0
xcrun notarytool submit "$upload" "${account[@]}" --wait --output-format json > "$work/report.json" || submitted=$?
id="$(value id)"
status="$(value status)"
if [[ -n "$id" ]]; then
  # The log also holds warnings about builds that Apple accepts.
  xcrun notarytool log "$id" "${account[@]}" || echo "notarize: no log yet for $id" >&2
fi
if (( submitted != 0 )) || [[ "$status" != Accepted ]]; then
  cat "$work/report.json" >&2
  echo "Apple's notary service did not accept $(basename "$target") (${status:-no answer})." >&2
  exit 1
fi
xcrun stapler staple "$target"
xcrun stapler validate "$target"
