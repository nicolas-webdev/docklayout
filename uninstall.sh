#!/bin/zsh
set -euo pipefail

# Removes RubberDock, its terminal command, and login startup.
# Does what `npx github:nicolas-webdev/docklayout uninstall` does, without Node.
# Saved layouts in ~/.config/docklayout/layouts are left in place.
# Pass --purge to delete those too, along with switch backups and the sync
# settings. Layouts synced to GitHub stay there.

BUNDLE_ID="com.nicolaswebdev.docklayout"
DIRS=("/Applications" "${HOME}/Applications")
APPS=()
for dir in $DIRS; do
  APPS+=("$dir/RubberDock.app" "$dir/Dock Layout.app")
done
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
  [[ -d "$1" && ! -L "$1" && -O "$1" ]] \
    && [[ "$(plutil -extract CFBundleIdentifier raw -o - "$1/Contents/Info.plist" 2>/dev/null)" == "$BUNDLE_ID" ]]
}

# The installer keeps temporary copies in .rubberdock-install-* folders next to
# the app; npm/cli.js describes them. Without a valid owner file, a folder that
# merely has a similar name is never touched.
OWNER="$BUNDLE_ID temporary files"
is_our_work() {
  [[ -d "$1" && ! -L "$1" && -O "$1" && -f "$1/owner" && ! -L "$1/owner" && "$(<"$1/owner")" == "$OWNER" ]]
}

# Deletes the temporary copies in $1, and the folder if nothing else is in it.
clear_work() {
  rm -rf "$1/new.app" "$1/discard.app"
  local key
  if [[ "${1:t}" == .rubberdock-install-* ]]; then
    for key in original destination candidate; do
      if [[ -f "$1/$key" && ! -L "$1/$key" ]]; then
        rm -f "$1/$key"
      fi
    done
  fi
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
  || { echo "Another RubberDock install or uninstall is already running. Wait for it, then run this again." >&2; exit 1; }

journal_app() {
  local file="$1/$2" name=""
  if [[ "${1:t}" == .docklayout-install-* ]]; then
    name="Dock Layout.app"
  elif [[ -f "$file" && ! -L "$file" ]]; then
    name="$(<"$file")"
  fi
  case "$name" in
    RubberDock.app|"Dock Layout.app") print -r -- "${1:h}/$name" ;;
    *) echo "Can't read $file. The recovery files were left in place." >&2; return 1 ;;
  esac
}

# Recover interrupted swaps before choosing what to uninstall.
for dir in $DIRS; do
  for work in "$dir"/.docklayout-install-*(N/) "$dir"/.rubberdock-install-*(N/); do
    is_our_work "$work" || continue
    previous="$work/previous.app"
    if [[ -e "$previous" || -L "$previous" ]]; then
      is_ours "$previous" || { echo "The recovery copy in $work was left alone." >&2; exit 1; }
      original="$(journal_app "$work" original)"
      app="$(journal_app "$work" destination)"
      candidate=""
      if [[ "${work:t}" == .rubberdock-install-* && -f "$work/candidate" && ! -L "$work/candidate" ]]; then
        candidate="$(<"$work/candidate")"
      fi
      if is_ours "$app" && [[ "$(stat -f %i "$app")" == "$candidate" ]] \
        && { [[ "$original" == "$app" ]] || [[ ! -e "$original" && ! -L "$original" ]]; }; then
        rm -rf "$work/discard.app"
        mv "$previous" "$work/discard.app"
      elif [[ ! -e "$original" && ! -L "$original" ]]; then
        mv "$previous" "$original"
      else
        echo "Your old app is safe in $previous. Move the copy at $original aside before retrying." >&2
        exit 1
      fi
    fi
    clear_work "$work"
  done
done

occupied=()
for app in $APPS; do
  if [[ -e "$app" || -L "$app" ]]; then
    occupied+=("$app")
  fi
done
if (( ${#occupied} > 1 )); then
  echo "Multiple install paths are occupied. Quit any old copy and move the extra app aside before trying again." >&2
  printf '%s\n' "${occupied[@]}" >&2
  exit 1
fi
for app in $occupied; do
  if is_ours "$app"; then
    before="$(stat -f %d:%i "$app")"
    quit_app "$app" >/dev/null || { echo "Couldn't quit RubberDock. Quit it from its menu, then run this again." >&2; exit 1; }
    is_ours "$app" && [[ "$(stat -f %d:%i "$app")" == "$before" ]] \
      || { echo "$app was changed by something else. It was left alone." >&2; exit 1; }
    for other in $APPS; do
      if [[ "$other" != "$app" && ( -e "$other" || -L "$other" ) ]]; then
        echo "Another install path appeared while quitting. Nothing was removed." >&2
        exit 1
      fi
    done
    work="$(mktemp -d "${app:h}/.rubberdock-install-XXXXXX")"
    print -r -- "$OWNER" > "$work/owner"
    mv "$app" "$work/discard.app"
    clear_work "$work"
  else
    echo "Left $app alone: it isn't a RubberDock install owned by this user." >&2
  fi
done

link="${HOME}/.local/bin/docklayout"
if [[ -L "$link" ]]; then
  target="$(readlink "$link")"
  if [[ "$target" == "$LEGACY/docklayout" ]]; then
    rm -f "$link"
  else
    for app in $APPS; do
      if [[ "$target" == "$app/Contents/Helpers/docklayout" && ! -e "$app" && ! -L "$app" ]]; then
        rm -f "$link"
      fi
    done
  fi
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
  rm -rf "${HOME}/.config/docklayout/layouts" "${HOME}/.config/docklayout/backups" "${HOME}/.config/docklayout/sync.json" \
    "${HOME}/.config/docklayout/last-sync"
  echo "Removed RubberDock, saved layouts, backups, and sync settings."
  exit 0
fi

echo "Removed RubberDock."
echo "Saved layouts are still in ~/.config/docklayout/layouts"
echo "Run uninstall.sh --purge to delete them."
