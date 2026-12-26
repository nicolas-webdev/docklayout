#!/bin/zsh
# Runs docklayout commands that never touch the live Dock on fixture layouts in a
# scratch folder, and diffs the output against Tests/cli-output.golden.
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

golden="$PWD/Tests/cli-output.golden"
exec 3>&1 >"$scratch/actual"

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
step laod Work
step sync stauts
step sync status
step save
step duplicate Work
step save --help
step sync --help
step sync get --help

exec >&3
diff -u "$golden" "$scratch/actual" && echo "CLI output matches the golden."
