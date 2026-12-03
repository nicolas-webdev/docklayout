# Changelog

## 0.5.0

- In the menu bar, choose **Language → System Default**, **English**, or **日本語**. Dock Layout remembers your choice and applies it immediately to menus and newly opened dialogs. CLI commands and saved layout and group names stay the same.
- The menu bar has a new monochrome open-shelf icon with three tiles.
- Duck Shift artwork gives the repository a new look. The shipped app is still **Dock Layout.app** with the same bundle identifier, installer and paths. GitHub disk images retain the `DockLayout-` prefix, and existing saved data carries over.

## 0.4.0

- **Cloud Sync** in the menu bar uses your existing `gh` sign-in and a dedicated private GitHub repository. Connecting checks and saves the repository choice. Saved layouts are exchanged only when you choose **Sync Now** or run `docklayout sync`. They include full app and folder paths and bookmark data.
- **Layout Groups** organize saved layouts on each Mac. Removing a group moves its layouts to **Ungrouped** and preserves the layouts. Existing saved layouts and restore points carry over.
- **Check for Updates…** finds the latest stable GitHub release and verifies the downloaded public disk image against its published size and SHA-256. You choose whether to open the verified disk image and replace the app yourself.
- The app is ad-hoc signed and the disk image is not notarized. macOS may require first-open approval in **System Settings → Privacy & Security**.

## 0.3.1

**Installing with `npx`**
- The new app is downloaded to a temporary folder, staged next to the installed copy, and checked before it takes its place: checksum, bundle ID, version, signature, and that its command runs. If that fails, the old app stays. If an install is cut off, the next one puts the old app back first.
- Apps, commands and files the installer didn't make are left alone, when installing and when uninstalling.
- Your shell profile is never edited. Tab completion for zsh is optional: the installer prints the two lines to add.

**Switching**
- Loading the layout the Dock already has does nothing: no backup, no Dock restart.
- **Restore Previous Dock…** lists the Docks replaced by the last ten switches and puts back the one you choose. The Dock you have now is backed up first, so Undo reverses it.

**Managing layouts**
- Preview, duplicate and rename saved layouts from the menu. In the terminal, use `docklayout show`, `duplicate` and `rename`. None of them changes the Dock or replaces another layout.

**Sync between Macs (optional)**
- `docklayout sync` exchanges saved layouts through one private GitHub repository of yours, using GitHub's `gh` command. It is off until you run `docklayout sync setup`, and runs only when you run it.
- Layouts contain the full paths of your apps and folders, your user name among them. Read [Sync between Macs](README.md#sync-between-macs) before you set it up.

**Signing**
- The app is ad-hoc signed. It has no Apple Developer ID signature and isn't notarized, so macOS blocks a copy downloaded in a browser the first time. Open **System Settings → Privacy & Security** and click **Open Anyway**.

**Not tested end to end**
- Sync was tested against a stand-in for GitHub, not with a real repository and sign-in.
- Switching and restoring were tested against a stand-in for the Dock, and quitting a running app during an update only with a stand-in.
- The first launch on a clean macOS account, and the app on an Intel Mac.

Homebrew installs the terminal command only, and is updated separately after each release.
