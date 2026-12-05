#!/bin/zsh
# Prints the docklayout CLI's output for commands that never touch the live Dock,
# run on fixture layouts in a scratch folder. Compare two builds with diff.
#
#   scripts/check-cli-output.sh [command]
set -uo pipefail

cd "${0:A:h:h}"
if (( $# )); then
  cli="${1:A}"
else
  swift build --product docklayout >&2
  cli="$(swift build --show-bin-path)/docklayout"
fi

scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/layouts"
for name in Work Home; do
  cat > "$scratch/$name.json" <<JSON
{"persistent-apps": [{"tile-type": "file-tile", "tile-data": {"file-label": "$name App", "file-data": {"_CFURLString": "file:///Nonexistent/$name.app/", "_CFURLStringType": 15}}}, {"tile-type": "spacer-tile", "tile-data": {}}], "persistent-others": []}
JSON
  plutil -convert binary1 -o "$scratch/layouts/$name.plist" "$scratch/$name.json"
done

export HOME="$scratch/home" DOCKLAYOUT_DIR="$scratch" DOCKLAYOUT_RAYCAST_DIR="$scratch/raycast"
mkdir -p "$HOME"

step() {
  echo "\$ docklayout $*"
  "$cli" "$@" 2>&1 < /dev/null | sed "s#$scratch#SCRATCH#g"
  echo "exit ${pipestatus[1]}"
}

step --version
step help
step
step list
step show Work
step show Missing
step duplicate Work "Work copy"
step duplicate Work Work2
step rename Work2 Work3
step list
step raycast
for file in "$scratch"/raycast/*.sh; do
  echo "--- ${file:t}"
  sed "s#$cli#CLI#g; s#$scratch#SCRATCH#g" "$file"
done
step delete Work3
step delete Work3
step list
step raycast
ls "$scratch/raycast"
step nonsense
