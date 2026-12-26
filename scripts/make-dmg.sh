#!/bin/zsh
# Packs "dist/RubberDock.app" into dist/DockLayout-<version>.dmg.
# Run scripts/build-app.sh first.
#
# NOTARY_PROFILE=<keychain profile>   also notarize and staple (needs a Developer ID
#                                     signed build; create the profile once with
#                                     `xcrun notarytool store-credentials`)
set -euo pipefail

ROOT="${0:A:h:h}"
APP="$ROOT/dist/RubberDock.app"
[[ -d "$APP" ]] || { echo "error: run scripts/build-app.sh first" >&2; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
OUTPUT="$ROOT/dist/DockLayout-$VERSION.dmg"
DMG="$ROOT/.build/dmg-output/${OUTPUT:t}"
STAGE="$ROOT/.build/dmg"

rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE" "${DMG:h}"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp "$ROOT/Resources/Start-here.txt" "$STAGE/Start here・はじめに.txt"
cp "$ROOT/Resources/Upgrade-from-Dock-Layout.txt" "$STAGE/Upgrade from Dock Layout・旧版からの移行.txt"
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  : "${SIGN_IDENTITY:?Use the same Developer ID Application identity as build-app.sh}"
  "$ROOT/scripts/check-developer-id.sh" "$APP"
  "$ROOT/scripts/check-developer-id.sh" "$APP/Contents/Helpers/docklayout"
fi
hdiutil create -volname RubberDock -srcfolder "$STAGE" -format UDZO -ov "$DMG" >/dev/null

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  codesign --sign "$SIGN_IDENTITY" --timestamp "$DMG"
  "$ROOT/scripts/check-developer-id.sh" "$DMG"
  report="$(xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json)"
  print -r -- "$report"
  [[ "$(print -r -- "$report" | plutil -extract status raw -o - -)" == Accepted ]] \
    || { echo "Apple's notary service did not accept the disk image." >&2; exit 1; }
  xcrun stapler staple "$DMG"
  "$ROOT/scripts/check-dmg.sh" --distribution "$DMG"
fi

mv -f "$DMG" "$OUTPUT"
echo "$OUTPUT"
