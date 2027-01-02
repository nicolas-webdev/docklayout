#!/bin/bash
# Prints one version's section of CHANGELOG.md, with links that work outside the repository.
#
#   scripts/release-notes.sh <version>
set -euo pipefail
(( $# == 1 )) || { echo "Usage: scripts/release-notes.sh <version>" >&2; exit 2; }
cd "$(dirname "$0")/.."
notes="$(awk -v heading="## $1" '$0 == heading { on = 1; next } /^## / { on = 0 } on' CHANGELOG.md)"
[[ -n "${notes//[[:space:]]/}" ]] || { echo "CHANGELOG.md has no notes for $1." >&2; exit 1; }
printf '%s\n' "$notes" | sed -E "s#\]\(([A-Za-z][A-Za-z0-9._/-]*\.md)#](https://github.com/nicolas-webdev/docklayout/blob/v$1/\1#g"
