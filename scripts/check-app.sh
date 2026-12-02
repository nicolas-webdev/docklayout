#!/bin/zsh
# Checks the menu bar app's menu and dialogs against a fake Dock.
#
#   SNAPSHOTS=<folder>   also draw each dialog to a PNG there, without opening a window
#
# Compiles the app's sources with a different main.swift: an executable target
# can't be imported, and test targets need full Xcode.
set -euo pipefail

cd "${0:A:h:h}"
WORK="$PWD/.build/app-checks"
rm -rf "$WORK"
mkdir -p "$WORK"

swiftc -parse-as-library -emit-library -static -emit-module -module-name DockLayoutCore \
  -emit-module-path "$WORK/DockLayoutCore.swiftmodule" -o "$WORK/libDockLayoutCore.a" \
  Sources/DockLayoutCore/*.swift
swiftc -module-name DockLayoutAppChecks -I "$WORK" -L "$WORK" -lDockLayoutCore -o "$WORK/checks" \
  Sources/DockLayoutApp/[A-Z]*.swift Tests/DockLayoutAppChecks/main.swift
DOCKLAYOUT_FIXTURE_NODE="$(command -v node)" "$WORK/checks"
