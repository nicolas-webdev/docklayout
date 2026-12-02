#!/bin/zsh
# Checks `docklayout sync` with scratch folders for Macs and a stand-in for GitHub.
#
#   scripts/check-sync.sh [command]
#
# [command] is a docklayout to check instead of a fresh debug build, such as
# "dist/Dock Layout.app/Contents/Helpers/docklayout".
set -euo pipefail

cd "${0:A:h:h}"
if (( $# )); then
  cli="${1:A}"
else
  swift build --product docklayout
  cli="$(swift build --show-bin-path)/docklayout"
fi
DOCKLAYOUT_CLI="$cli" node --test Tests/sync/sync.test.js
