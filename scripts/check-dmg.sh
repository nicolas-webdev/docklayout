#!/bin/zsh
# Verify the mounted installer without opening it. --distribution adds the publication checks.
set -euo pipefail
mode="${1:-}"
if [[ "$mode" == --distribution ]]; then
  shift
fi
(( $# == 1 )) || { echo "Usage: scripts/check-dmg.sh [--distribution] <disk-image>" >&2; exit 2; }
dmg="${1:A}"
mount="$(mktemp -d)"
mounted=false
trap 'if $mounted; then hdiutil detach "$mount" -quiet || exit 1; fi; rmdir "$mount"' EXIT
hdiutil attach "$dmg" -readonly -nobrowse -noautoopen -quiet -mountpoint "$mount"
mounted=true

expect() {
  [[ "$1" == "$2" ]] || { echo "Expected $2, got $1" >&2; exit 1; }
}
# spctl also succeeds while Gatekeeper is off, so the reason counts and not only the exit code.
gatekeeper() {
  local verdict
  verdict="$(spctl --assess --verbose=4 "$@" 2>&1)" || { print -r -- "$verdict" >&2; exit 1; }
  print -r -- "$verdict"
  [[ "$verdict" == *"source=Notarized Developer ID"* && "$verdict" != *"override="* ]] \
    || { echo "Gatekeeper did not accept this as notarized Developer ID software." >&2; exit 1; }
}

app="$mount/RubberDock.app"
volume="$(diskutil info -plist "$mount" | plutil -extract VolumeName raw -o - -)"
expect "$volume" RubberDock
[[ -d "$app" && ! -L "$app" && ! -e "$mount/Dock Layout.app" && ! -L "$mount/Dock Layout.app" ]]
[[ -s "$mount/Start here・はじめに.txt" ]] || { echo "The start instructions are missing." >&2; exit 1; }
[[ -f "$mount/Upgrade from Dock Layout・旧版からの移行.txt" ]]
expect "$(readlink "$mount/Applications")" /Applications
for key in CFBundleName CFBundleDisplayName; do
  expect "$(plutil -extract "$key" raw -o - "$app/Contents/Info.plist")" RubberDock
done
expect "$(plutil -extract CFBundleExecutable raw -o - "$app/Contents/Info.plist")" DockLayout
expect "$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" com.nicolaswebdev.docklayout
version="$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")"
expect "${dmg:t}" "DockLayout-$version.dmg"
codesign --verify --deep --strict --all-architectures "$app"
for binary in "$app/Contents/MacOS/DockLayout" "$app/Contents/Helpers/docklayout"; do
  case "$(lipo -archs "$binary")" in
    "arm64 x86_64"|"x86_64 arm64") ;;
    *) echo "$binary must support both arm64 and x86_64." >&2; exit 1 ;;
  esac
done
for locale in en ja; do
  plutil -lint "$app/Contents/Resources/$locale.lproj/Localizable.strings"
done

if [[ "$mode" == --distribution ]]; then
  scripts_dir="${0:A:h}"
  "$scripts_dir/check-developer-id.sh" "$dmg"
  for binary in "$app" "$app/Contents/Helpers/docklayout"; do
    "$scripts_dir/check-developer-id.sh" "$binary"
    for arch in arm64 x86_64; do
      codesign -d --arch "$arch" --verbose=2 "$binary" 2>&1 | grep -Eq '^CodeDirectory .*flags=[^ ]*\(.*runtime'
    done
  done
  xcrun stapler validate "$dmg"
  xcrun stapler validate "$app"
  gatekeeper --type open --context context:primary-signature "$dmg"
  gatekeeper --type execute "$app"
  shasum -a 256 "$dmg"
fi

echo "Verified $volume and RubberDock.app ($version)"
