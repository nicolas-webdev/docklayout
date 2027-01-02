#!/bin/bash
# Puts the download page together in dist/site: site/ plus the artwork it uses from docs/brand.
#
#   scripts/build-site.sh
set -euo pipefail
cd "$(dirname "$0")/.."
rm -rf dist/site
mkdir -p dist
cp -R site dist/site
rm dist/site/README.md
cp docs/brand/{mark,lockup-dark}.svg docs/brand/{share,avatar,favicon-32}.png dist/site/
echo dist/site
