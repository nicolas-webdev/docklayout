#!/bin/zsh
# Checks the menu bar app's menu and dialogs against a fake Dock.
#
#   SNAPSHOTS=<folder>   also draw each dialog to a PNG there, without opening a window
#   scripts/check-app.sh ["dist/RubberDock.app"]   check the shipped catalogs and app startup
#
# Compiles the app's sources with a different main.swift: an executable target
# can't be imported, and test targets need full Xcode.
set -euo pipefail

cd "${0:A:h:h}"
WORK="$PWD/.build/app-checks"
rm -rf "$WORK"
mkdir -p "$WORK/Fixtures.bundle/Contents/Resources"
APP="${1:-}"
if [[ -n "$APP" ]]; then
  APP="${APP:A}"
else
  APP="$WORK/Fixtures.bundle"
  cp -R Sources/DockLayoutApp/Resources/*.lproj "$APP/Contents/Resources/"
fi

swiftc -whole-module-optimization -parse-as-library -emit-library -static -emit-module -module-name DockLayoutCore \
  -emit-module-path "$WORK/DockLayoutCore.swiftmodule" -o "$WORK/libDockLayoutCore.a" \
  Sources/DockLayoutCore/*.swift
swiftc -whole-module-optimization -module-name DockLayoutAppChecks -I "$WORK" -L "$WORK" -lDockLayoutCore -o "$WORK/checks" \
  Sources/DockLayoutApp/[A-Z]*.swift Tests/DockLayoutAppChecks/main.swift
DOCKLAYOUT_FIXTURE_NODE="$(command -v node)" "$WORK/checks" "$APP"

if (( $# )); then
  binary="$APP/Contents/MacOS/DockLayout"
  check_language() {
    local expected="$1"
    shift
    local actual
    actual="$("$binary" --debug-language "$@")"
    [[ "$actual" == "$expected" ]] || { echo "Incorrect packaged startup language: $actual" >&2; exit 1; }
  }
  check_language $'ja\n言語' -AppleLanguages '(en-US)' -menuLanguage ja
  check_language $'en\nLanguage' -AppleLanguages '(ja-JP)' -menuLanguage en
  check_language $'ja\n言語' -AppleLanguages '(ja-JP)' -menuLanguage system
  check_language $'en\nLanguage' -AppleLanguages '(fr-FR)' -menuLanguage system
  check_language $'ja\n言語' -AppleLanguages '(ja-JP)' -menuLanguage invalid
  echo "Packaged startup passed both overrides, system negotiation, English fallback, and invalid preference."
fi
