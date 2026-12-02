#!/bin/zsh
set -euo pipefail

# Removes Dock Layout, its terminal command, and login startup.
# Does what `npx github:nicolas-webdev/docklayout uninstall` does, without Node.
# Saved layouts in ~/.config/docklayout/layouts are left in place.
# Pass --purge to delete those too, along with switch backups and the sync
# settings. Layouts synced to GitHub stay there.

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

is_ours() {
  [[ -d "$1" && ! -L "$1" ]] \
    && [[ "$(plutil -extract CFBundleIdentifier raw -o - "$1/Contents/Info.plist" 2>/dev/null)" == "$BUNDLE_ID" ]]
}

# The installer keeps temporary copies in .docklayout-install-* folders next to
# the app; npm/cli.js describes them. Without a valid owner file, a folder that
# merely has a similar name is never touched.
OWNER="$BUNDLE_ID temporary files"
is_our_work() {
  [[ -d "$1" && ! -L "$1" && -O "$1" && -f "$1/owner" && ! -L "$1/owner" && "$(<"$1/owner")" == "$OWNER" ]]
}

# Deletes the temporary copies in $1, and the folder if nothing else is in it.
clear_work() {
  rm -rf "$1/new.app" "$1/discard.app"
  local rest=("$1"/*(DN:t))
  if [[ "$rest" == owner ]]; then
    rm -f "$1/owner"
    rmdir "$1"
  fi
}

# Installs and uninstalls take turns. The lock ends with this process.
LOCK="${HOME}/Library/Caches/$BUNDLE_ID/install.lock"
mkdir -p "${LOCK:h}"
: >> "$LOCK"
zmodload zsh/system
zsystem flock -t 0 "$LOCK" 2>/dev/null \
  || { echo "Another Dock Layout install or uninstall is already running. Wait for it, then run this again." >&2; exit 1; }

for app in $APPS; do
  # Left by an install or uninstall that was cut off.
  for work in "${app:h}"/.docklayout-install-*(N/); do
    is_our_work "$work" || continue
    if is_ours "$work/previous.app" && { [[ ! -e "$app" && ! -L "$app" ]] || is_ours "$app"; }; then
      rm -rf "$work/discard.app"
      mv "$work/previous.app" "$work/discard.app"
    fi
    clear_work "$work"
  done

  if is_ours "$app"; then
    quit_app "$app" >/dev/null || { echo "Couldn't quit Dock Layout. Quit it from its menu, then run this again." >&2; exit 1; }
    is_ours "$app" || { echo "$app was changed by something else. It was left alone." >&2; exit 1; }
    work="$(mktemp -d "${app:h}/.docklayout-install-XXXXXX")"
    print -r -- "$OWNER" > "$work/owner"
    mv "$app" "$work/discard.app"
    clear_work "$work"
  elif [[ -e "$app" || -L "$app" ]]; then
    echo "Left $app alone: it isn't a Dock Layout app this script can remove." >&2
  fi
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
if is_ours "$LEGACY/DockLayout.app"; then
  rm -rf "$LEGACY/DockLayout.app"
fi
# The 0.2 command was a Python script that starts with this description.
if [[ -f "$LEGACY/docklayout" && ! -L "$LEGACY/docklayout" ]] \
   && grep -qF '"""Save and load macOS Dock layouts.' "$LEGACY/docklayout"; then
  rm -f "$LEGACY/docklayout"
fi
rmdir "$LEGACY" 2>/dev/null || true

if [[ "${1:-}" == "--purge" ]]; then
  rm -rf "${HOME}/.config/docklayout/layouts" "${HOME}/.config/docklayout/backups" "${HOME}/.config/docklayout/sync.json"
  echo "Removed Dock Layout, saved layouts, backups, and sync settings."
  exit 0
fi

echo "Removed Dock Layout."
echo "Saved layouts are still in ~/.config/docklayout/layouts"
echo "Run uninstall.sh --purge to delete them."
