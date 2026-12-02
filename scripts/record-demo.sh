#!/bin/zsh
# Records the README demo to .build/demo/demo.mov, on a CI runner only: it
# films part of the screen, so it needs a clean desktop that nobody is using.
# Only the demo's own window is in the picture; the demo stops if anything covers it.
set -euo pipefail

[[ "${CI:-}" == true ]] || { echo "error: this films the screen, so it only runs on CI" >&2; exit 1; }
cd "${0:A:h:h}"
WORK="$PWD/.build/demo"
rm -rf "$WORK"
mkdir -p "$WORK"

# Asks whether recording is already allowed. Never asks for permission.
print 'import CoreGraphics; import Foundation; exit(CGPreflightScreenCaptureAccess() ? 0 : 1)' > "$WORK/allowed.swift"
swiftc "$WORK/allowed.swift" -o "$WORK/allowed"
"$WORK/allowed" || { echo "error: screen recording isn't allowed here" >&2; exit 1; }

swiftc -parse-as-library -emit-library -static -emit-module -module-name DockLayoutCore \
  -emit-module-path "$WORK/DockLayoutCore.swiftmodule" -o "$WORK/libDockLayoutCore.a" \
  Sources/DockLayoutCore/*.swift
swiftc -module-name DockLayoutDemo -I "$WORK" -L "$WORK" -lDockLayoutCore -o "$WORK/demo" \
  Sources/DockLayoutApp/{AppDelegate,LayoutDialogs,Support}.swift Tests/DockLayoutDemo/main.swift

"$WORK/demo" "$WORK/region" &
demo=$!
for _ in {1..50}; do [[ -s "$WORK/region" ]] && break; sleep 0.1; done
sleep 1.5
screencapture -x -v -V 21 -R "$(<"$WORK/region")" "$WORK/recording.mov" &
recorder=$!
# The file is only named demo.mov once the demo says every step worked.
wait $demo || { kill $recorder 2>/dev/null || true; rm -f "$WORK/recording.mov"; exit 1; }
wait $recorder
mv "$WORK/recording.mov" "$WORK/demo.mov"
