#!/bin/zsh
# Verify against Apple's Developer ID Application certificate requirement.
set -euo pipefail
(( $# == 1 )) || exit 2
requirement='anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
if ! codesign --verify --strict --all-architectures -R "=$requirement" "$1"; then
  echo "Developer ID Application signing is required for $1." >&2
  exit 1
fi
