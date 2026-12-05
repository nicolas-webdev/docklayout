#!/bin/zsh
set -euo pipefail

cd "${0:A:h:h}"
if (( $# )); then
  cli="${1:A}"
else
  swift build --product docklayout
  cli="$(swift build --show-bin-path)/docklayout"
fi
DOCKLAYOUT_CLI="$cli" node --test Tests/sync/sync.test.js
