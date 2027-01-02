#!/bin/zsh
# Packs "dist/RubberDock.app" into dist/DockLayout-<version>.dmg.
# Run scripts/build-app.sh first.
#
# An app signed with a Developer ID is also notarized and stapled, then put in a signed,
# notarized and stapled disk image. That needs APPLE_SIGNING_IDENTITY and a notary
# account. See scripts/build-app.sh and scripts/notarize.sh.
set -euo pipefail

ROOT="${0:A:h:h}"
APP="$ROOT/dist/RubberDock.app"
[[ -d "$APP" ]] || { echo "error: run scripts/build-app.sh first" >&2; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
OUTPUT="$ROOT/dist/DockLayout-$VERSION.dmg"
DMG="$ROOT/.build/dmg-output/${OUTPUT:t}"
STAGE="$ROOT/.build/dmg"

SIGN_IDENTITY="${APPLE_SIGNING_IDENTITY:--}"
if [[ "$SIGN_IDENTITY" != "-" ]]; then
  "$ROOT/scripts/check-developer-id.sh" "$APP"
  "$ROOT/scripts/check-developer-id.sh" "$APP/Contents/Helpers/docklayout"
  # Before packing, so the copy in Applications carries its own ticket and opens offline.
  "$ROOT/scripts/notarize.sh" "$APP"
fi

rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE" "${DMG:h}"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp "$ROOT/Resources/Start-here.txt" "$STAGE/Start here・はじめに.txt"
cp "$ROOT/Resources/Upgrade-from-Dock-Layout.txt" "$STAGE/Upgrade from Dock Layout・旧版からの移行.txt"
hdiutil create -volname RubberDock -srcfolder "$STAGE" -format UDZO -ov "$DMG" >/dev/null

if [[ "$SIGN_IDENTITY" != "-" ]]; then
  sign_args=(--sign "$SIGN_IDENTITY" --timestamp)
  [[ -n "${APPLE_KEYCHAIN:-}" ]] && sign_args+=(--keychain "$APPLE_KEYCHAIN")
  codesign "${sign_args[@]}" "$DMG"
  "$ROOT/scripts/check-developer-id.sh" "$DMG"
  "$ROOT/scripts/notarize.sh" "$DMG"
  "$ROOT/scripts/check-dmg.sh" --distribution "$DMG"
fi

mv -f "$DMG" "$OUTPUT"
echo "$OUTPUT"
