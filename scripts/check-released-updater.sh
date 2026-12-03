#!/bin/zsh
# Compile the exact updater released in v0.5.0 and feed it the next release's metadata.
set -euo pipefail
(( $# == 1 )) || { echo "Usage: scripts/check-released-updater.sh <disk-image>" >&2; exit 2; }
dmg="${1:A}"
cd "${0:A:h:h}"
work="$(mktemp -d)"
trap 'rm -f "$work/Updates.swift" "$work/check"; rmdir "$work"' EXIT
git show e09890df80826bf01cc6da6c016ac8d0d62f464f:Sources/DockLayoutApp/Updates.swift > "$work/Updates.swift"
swiftc "$work/Updates.swift" Tests/ReleasedUpdaterCheck.swift -o "$work/check"
"$work/check" "$dmg"
