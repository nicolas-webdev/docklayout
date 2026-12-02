#!/bin/zsh
set -euo pipefail

# Removes Dock Layout, its terminal command, and login startup.
# Does what `npx github:nicolas-webdev/docklayout uninstall` does, without Node.
# Saved layouts in ~/.config/docklayout/layouts are left in place.
# Pass --purge to delete those too, along with switch backups.

BUNDLE_ID="com.nicolaswebdev.docklayout"
APPS=("/Applications/Dock Layout.app" "${HOME}/Applications/Dock Layout.app")
LEGACY="${HOME}/Library/Application Support/docklayout"

# Asks the copy running from this exact bundle to quit, and waits for it.
quit_app() {
  osascript -l JavaScript -e 'ObjC.import("AppKit");
function run([id, bundle]) {
  const resolve = (url) => url.URLByResolvingSymlinksInPath.path.js;
  const target = resolve($.NSURL.fileURLWithPath(bundle));
  const find = () => $.NSRunningApplication.runningApplicationsWithBundleIdentifier(id).js
    .filter((app) => !app.bundleURL.isNil() && resolve(app.bundleURL) === target);
  find().forEach((app) => app.terminate);
  for (let i = 0; i < 100 && find().length > 0; i++) {
    $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.1));
  }
  if (find().length > 0) throw new Error("still running");
}' "$BUNDLE_ID" "$1"
}

for app in $APPS; do
  if [[ -d "$app" && ! -L "$app" ]] \
     && [[ "$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist" 2>/dev/null)" == "$BUNDLE_ID" ]]; then
    quit_app "$app" >/dev/null || { echo "Couldn't quit Dock Layout. Quit it from its menu, then run this again." >&2; exit 1; }
    rm -rf "$app"
  elif [[ -e "$app" || -L "$app" ]]; then
    echo "Left $app alone: it isn't a Dock Layout app this script can remove." >&2
  fi
  # The old copy, if an update was cut off while deleting it.
  rm -rf "${app:h}/.Dock Layout.previous"
done

link="${HOME}/.local/bin/docklayout"
if [[ -L "$link" ]]; then
  target="$(readlink "$link")"
  for owned in "${APPS[1]}/Contents/Helpers/docklayout" "${APPS[2]}/Contents/Helpers/docklayout" "$LEGACY/docklayout"; do
    if [[ "$target" == "$owned" ]]; then
      rm -f "$link"
    fi
  done
fi

completion="${HOME}/.config/docklayout/zsh/_docklayout"
if [[ -f "$completion" && ! -L "$completion" && "$(head -n 1 "$completion")" == "#compdef docklayout"* ]]; then
  rm -f "$completion"
fi
rmdir "${completion:h}" 2>/dev/null || true

# Left behind by the npx install (0.2 and earlier).
launchctl bootout "gui/$(id -u)/$BUNDLE_ID" 2>/dev/null || true
rm -f "${HOME}/Library/LaunchAgents/$BUNDLE_ID.plist"
rm -rf "$LEGACY/DockLayout.app"
rm -f "$LEGACY/docklayout"
rmdir "$LEGACY" 2>/dev/null || true

if [[ "${1:-}" == "--purge" ]]; then
  rm -rf "${HOME}/.config/docklayout/layouts" "${HOME}/.config/docklayout/backups"
  echo "Removed Dock Layout, saved layouts, and backups."
  exit 0
fi

echo "Removed Dock Layout."
echo "Saved layouts are still in ~/.config/docklayout/layouts"
echo "Run uninstall.sh --purge to delete them."
