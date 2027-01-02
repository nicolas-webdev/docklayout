#!/bin/zsh
# Builds "dist/RubberDock.app": the menu bar app with the docklayout CLI inside.
#
#   scripts/build-app.sh
#
# ARCHS="arm64"               build one architecture (default: arm64 x86_64, merged with lipo)
# APPLE_SIGNING_IDENTITY="Developer ID Application: …"   sign for distribution (default: ad-hoc)
# APPLE_KEYCHAIN=<file>       keychain that holds the identity (default: the usual search list)
# scripts/with-apple-signing.sh sets both of these from a certificate.
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"

VERSION="$(sed -n 's/.*current = "\(.*\)".*/\1/p' Sources/DockLayoutCore/Version.swift)"
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
SIGN_IDENTITY="${APPLE_SIGNING_IDENTITY:--}"
ARCHS=(${=ARCHS:-arm64 x86_64})

APP="$ROOT/dist/RubberDock.app"
WORK="$ROOT/.build/app"
rm -rf "$APP" "$WORK"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources/completions" "$WORK"

built=()
for arch in $ARCHS; do
  if swift build -c release --arch "$arch" --product DockLayoutApp \
     && swift build -c release --arch "$arch" --product docklayout; then
    bin="$(swift build -c release --arch "$arch" --show-bin-path)"
    mkdir -p "$WORK/$arch"
    cp "$bin/DockLayoutApp" "$bin/docklayout" "$WORK/$arch/"
    [[ "$(lipo -archs "$WORK/$arch/DockLayoutApp")" == "$arch" ]] \
      || { echo "error: $arch build produced $(lipo -archs "$WORK/$arch/DockLayoutApp")" >&2; exit 1; }
    built+=("$WORK/$arch")
  else
    echo "warning: skipping $arch, it did not build" >&2
  fi
done
(( ${#built} > 0 )) || { echo "error: nothing built" >&2; exit 1; }

lipo -create ${^built}/DockLayoutApp -output "$APP/Contents/MacOS/DockLayout"
lipo -create ${^built}/docklayout -output "$APP/Contents/Helpers/docklayout"
echo "Architectures: $(lipo -archs "$APP/Contents/MacOS/DockLayout")"

cp -R Sources/DockLayoutApp/Resources/*.lproj "$APP/Contents/Resources/"
cp Resources/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"

swift scripts/make-icon.swift "$WORK/AppIcon.iconset" docs/brand
iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cp completions/zsh/_docklayout "$APP/Contents/Resources/completions/"

sign_args=(--force --options runtime --sign "$SIGN_IDENTITY")
[[ "$SIGN_IDENTITY" != "-" ]] && sign_args+=(--timestamp)
[[ -n "${APPLE_KEYCHAIN:-}" ]] && sign_args+=(--keychain "$APPLE_KEYCHAIN")
codesign "${sign_args[@]}" "$APP/Contents/Helpers/docklayout"
codesign "${sign_args[@]}" "$APP"
codesign --verify --strict "$APP"

echo "$APP ($VERSION, build $BUILD_NUMBER)"
