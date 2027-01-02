# Changelog

## 0.6.1

RubberDock now opens like any other app. It is signed with an Apple Developer ID and notarized by Apple, so macOS no longer sends you to **System Settings → Privacy & Security** the first time. It still asks once whether to open an app downloaded from the Internet.

The app itself works exactly as in 0.6.0. Your layouts, backups, and sync settings carry over.

**When you update**
- From 0.6.0, drag the new RubberDock over the old one, then check that **Settings → Start at Login** is still on.
- From Dock Layout (0.5.0 or earlier), follow [Upgrading from Dock Layout](README.md#upgrade).

## 0.6.0

The app is now named **RubberDock**. It keeps the same bundle identifier, layouts, backups, and sync settings. See [Upgrading from Dock Layout](README.md#upgrade).

**Menu**
- Layouts are listed directly in the menu, with their first four app icons and a note when an item can't be found. Grouped layouts sit under their group's name, and lists of more than 20 fold into submenus.
- With 20 layouts or fewer, ⌘1 to ⌘9 choose one while the menu is open. ⌘S saves and ⌘Z undoes the last switch.
- **Update … with Current Dock…** saves your changes to the layout you used last, after showing what is added and removed.
- **Manage Layouts** holds preview, rename, duplicate, move to group, and delete for each layout. **Settings** and **Help** hold the rest.
- **Preview…** can switch to the layout. **Restore Previous Dock…** shows what each earlier Dock holds.
- A check mark in the menu bar confirms a save or a switch.

**First launch and help**
- A welcome message says where the app is. Opening RubberDock again opens its menu.
- If you run the app from the disk image, it asks you to move it to Applications first.
- **Help** has the version, the update check, **Report a Problem…**, and **Copy Diagnostics**. Diagnostics leave out layout names, paths, and the sync repository, and the app sends nothing by itself.
- The update messages offer **What's New** and **Open Disk Image and Quit**.
- The disk image has start instructions in English and Japanese, and there is a [Japanese README](README.ja.md).

**Safer changes**
- Deleted layouts go to the Trash, and so does the old version when you replace one. If the Trash refuses it, nothing changes.
- Return no longer confirms deleting, replacing, removing a group, or disconnecting.
- ⌘X, ⌘C, ⌘V, ⌘A, and ⌘Z work in name fields.

**Sync**
- **Cloud Sync** shows when this Mac last synced. **Bring Back from GitHub** restores a layout you deleted here.
- The sync result names the layouts it sent and saved. Setup offers buttons to get the GitHub CLI and to create a private repository.

**Terminal**
- `docklayout sync status` prints the repository and the last sync without using the network.
- `docklayout save` says when it replaced a layout. Mistyped commands and names get a suggestion, and every command accepts `--help`.
- `docklayout list` marks the active layout with `*` in a terminal. Piped output is unchanged.
- The `npx` installer prints the path of the app it installed.

**Look**
- The app icon is now the RubberDock duck on cobalt.

**Signing**
- The app is ad-hoc signed and the disk image is not notarized, as in v0.5.0. macOS blocks the first open of a downloaded copy. Open **System Settings → Privacy & Security** and click **Open Anyway**.

**Not tested by hand**
- VoiceOver announcements, pasting into name fields, the login item approval, and the prefilled GitHub issue page.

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
