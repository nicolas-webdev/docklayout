#!/bin/bash
# Passes only if Gatekeeper accepts something as notarized Developer ID software.
# spctl also succeeds while Gatekeeper is off, so the reason counts and not only the exit code.
#
#   scripts/check-gatekeeper.sh <App.app | image.dmg>
set -euo pipefail
(( $# == 1 )) || { echo "Usage: scripts/check-gatekeeper.sh <App.app | image.dmg>" >&2; exit 2; }
kind=(--type execute)
[[ -d "$1" ]] || kind=(--type open --context context:primary-signature)
accepted=0
verdict="$(spctl --assess "${kind[@]}" --verbose=4 "$1" 2>&1)" || accepted=$?
echo "$verdict"
if (( accepted != 0 )) || [[ "$verdict" != *"source=Notarized Developer ID"* || "$verdict" == *"override="* ]]; then
  echo "Gatekeeper did not accept $1 as notarized Developer ID software." >&2
  exit 1
fi
