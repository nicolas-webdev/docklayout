#!/bin/zsh
set -euo pipefail

[[ "${CI:-}" == true ]] || { echo "error: this opens and films a window, so it only runs on CI" >&2; exit 1; }
cd "${0:A:h:h}"
WORK="$PWD/.build/demo"
rm -rf "$WORK"
mkdir -p "$WORK"

swiftc -parse-as-library -emit-library -static -emit-module -module-name DockLayoutCore \
  -emit-module-path "$WORK/DockLayoutCore.swiftmodule" -o "$WORK/libDockLayoutCore.a" \
  Sources/DockLayoutCore/*.swift
swiftc -module-name DockLayoutDemo -I "$WORK" -L "$WORK" -lDockLayoutCore -o "$WORK/demo" \
  Sources/DockLayoutApp/[A-Z]*.swift Tests/DockLayoutDemo/main.swift

"$WORK/demo" "$WORK/recording.mov"
mv "$WORK/recording.mov" "$WORK/demo.mov"
