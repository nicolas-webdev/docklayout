<picture>
  <source media="(max-width: 600px)" srcset="docs/brand/hero-compact.svg">
  <img src="docs/brand/hero-wide.svg" width="838" alt="RubberDock, a yellow rubber duck riding a cobalt ripple">
</picture>

English · [日本語](README.ja.md)

# Save and switch your macOS Dock layouts

RubberDock is a menu bar app. Arrange your Dock, save it under a name, and switch back to that exact row of apps, folders, stacks, and spacers whenever you like. Undo puts back the Dock you had before. There is a terminal command too.

**[Download RubberDock](https://github.com/nicolas-webdev/docklayout/releases/latest)** · macOS 13 or newer, Apple silicon and Intel · free, MIT license

*Formerly Dock Layout. The v0.5.0 and earlier downloads still appear as Dock Layout on macOS.*

<a name="demo"></a>

<img src="docs/demo.gif" width="720" alt="The Dock holds ten apps and a folder. Choosing Focus in the menu leaves three apps. Choosing Undo Last Switch brings all ten and the folder back.">

*Full, then Focus, then Undo, in 15 seconds. This is the app's own menu and switching code in a demo build: the layouts are made up, and the Dock is a drawing of one held in memory. On your Mac the real Dock changes, and disappears for a moment while it restarts.*

## Install

1. [Download the latest disk image](https://github.com/nicolas-webdev/docklayout/releases/latest), `DockLayout-<version>.dmg`, and open it.
2. Drag the app onto **Applications**. It is named **RubberDock**, or **Dock Layout** in v0.5.0.
3. Open it from **Applications**, then look for three tiles on a shelf in the menu bar.

Already have **Dock Layout**? Read [Upgrading from Dock Layout](#upgrade) first.

### If macOS blocks it

The app is ad-hoc signed and not notarized by Apple, so macOS blocks a copy downloaded in a browser or by **Check for Updates…** the first time. In v0.5.0 it appears as **Dock Layout**.

1. Open the app once, then close the message.
2. Go to **System Settings → Privacy & Security** and scroll down to **Security**.
3. Click **Open Anyway** next to the app's name, and confirm.

### Or install from the terminal

You need Node 18 or newer.

```bash
npx github:nicolas-webdev/docklayout
```

This downloads the latest release, checks it, replaces the previous app, opens the new one, and links the `docklayout` command into `~/.local/bin`. Run it again to update.

<a name="upgrade"></a>

<details>
<summary><strong>Upgrading from Dock Layout, and installer details</strong></summary>

Your layouts, backups, and private sync settings are stored in `~/.config/docklayout` and carry over. Upgrade in either of these ways. RubberDock starts with v0.6.0.

**With the disk image**

1. If the disk image opens as **RubberDock** and you have **Dock Layout.app**, follow the **Upgrade from Dock Layout** instructions inside the image before dragging the app. Quit the old copy and move it to the Trash first. Check both `/Applications` and `~/Applications` if you have both folders. Keep the old app in the Trash until the new app opens.
2. Drag **RubberDock.app** into Applications and open it from there.
3. Check **Settings → Start at Login**, and choose **Settings → Command Line Tool…** if you need to link the command again.

For the archived v0.5.0 image, the old bundle is named **Dock Layout.app**. Those older artifacts were ad-hoc signed and can be rejected by Gatekeeper.

The file on GitHub stays `DockLayout-<version>.dmg` so **Check for Updates…** in v0.5.0 can download the new image. Its v0.5.0 prompt still says to replace Dock Layout. Use the migration instructions in the mounted image when the bundle names differ.

**With `npx`**

Use the unpinned `npx` command above. If the swap fails, the installer restores the old app at its original path. If both app names are present, the installer asks you to move the extra copy aside before retrying.

The bootstrap pinned to `npx github:nicolas-webdev/docklayout#v0.5.0` still asks GitHub for the latest release, then requires a literal `Dock Layout.app` inside the DMG. It fails before replacing the old copy when the DMG contains `RubberDock.app`. The pinned bootstrap can forward commands only to the old bundle name, and its uninstall only understands the old bundle path and link. It can still remove shared installer files such as the zsh completion. Use the unpinned command to manage RubberDock.

</details>

## First use

1. Arrange your Dock the way you want it.
2. Click the menu bar icon and choose **Save Current Dock…**. Give it a name, such as `Work`.
3. Rearrange the Dock and save it under another name.
4. Click the icon and choose a name to switch. The Dock disappears for a moment while it restarts.

Changed your mind? Choose **Undo Last Switch**. RubberDock leaves icon size, autohide, magnification, and hot corners as you set them, and starts again when you log in.

## Menu

This is the menu from v0.6.0 on. v0.5.0 has an earlier one, with most of these commands in one longer list.

**Your layouts** come first. Click one to switch.

- A check mark sits on each layout that matches the Dock right now. An unchanged copy matches too. A dash marks the layout you used last when nothing matches.
- Each row shows the layout's first four app icons, and how many items can't be found, if any. Point at a row to see everything in it.
- Grouped layouts are listed under their group's name. Above 20 layouts, each group and **Ungrouped** becomes a submenu.
- While the menu is open, ⌘1 to ⌘9 choose the first nine layouts (with 20 layouts or fewer), ⌘S saves, and ⌘Z undoes.

| Menu item | What it does |
| --- | --- |
| **Update … with Current Dock…** | Saves the Dock you have now over the layout you used last, which the row names. Shown only when the Dock matches no layout |
| **Save Current Dock…** | Asks for a name and saves the Dock as it is, folders and spacers included |
| **Undo Last Switch** | Puts back the Dock you had before the last switch |
| **Restore Previous Dock…** | Lists the Docks replaced by earlier switches, newest first, with what each one holds. The Dock you have now is backed up first, so Undo reverses it |
| **Manage Layouts** | For each layout: **Preview…**, **Rename…**, **Duplicate…**, **Move to Group**, **Delete…**. Also **Layout Groups** and **Open Layouts Folder** |
| **Cloud Sync** | Shows your repository and the last sync, and lets you configure, sync, bring back a deleted layout, or disconnect. See [Sync between Macs](#sync-between-macs) |
| **Settings** | **Start at Login** (on after install, also in System Settings → General → Login Items), **Language** (**System Default**, **English**, or **日本語**), and **Command Line Tool…**, which links `docklayout` into `~/.local/bin` |
| **Help** | **About RubberDock**, **Check for Updates…**, **RubberDock on GitHub**, **Report a Problem…**, and **Copy Diagnostics** |
| **Quit RubberDock** | Removes the icon until the next login |

Good to know:

- **Preview…** lists what a layout holds, in Dock order, with spacers labeled and missing apps marked. It only reads the file, and you can switch from there.
- **Rename…** and **Duplicate…** don't touch the Dock or replace a layout that already has the name.
- A deleted layout goes to the Trash. So does the old version when you save over one.
- Removing a group moves its layouts to **Ungrouped**. A renamed layout keeps its group, and a duplicate starts in the same one. Groups stay on each Mac.
- **Check for Updates…** compares your version with the latest stable GitHub release. **Download Update…** downloads its disk image and checks the published SHA-256. You open the image and replace the app yourself.
- If the Dock ever isn't running, the menu shows **Restart It** at the top.
- The menu and the terminal take turns: a switch started in one waits for a switch running in the other, and the app waits until the Dock is back.

## Terminal

The terminal command ships inside the app. The `npx` install links it for you; otherwise choose **Settings → Command Line Tool…** in the menu to link it to `~/.local/bin/docklayout`. The link follows the app, so updating the app updates the command too.

```bash
docklayout save Work
docklayout load Personal
```

Run `docklayout` with no arguments to pick from a numbered list.

| Command | What it does |
| --- | --- |
| `docklayout save <name>` | Snapshot the current Dock |
| `docklayout load <name>` | Switch to a saved layout |
| `docklayout list` | List saved layouts. In a terminal, `*` marks the one on the Dock now |
| `docklayout active` | Print each layout that matches the Dock right now |
| `docklayout show [name]` | Print a layout, or the live Dock |
| `docklayout duplicate <name> <new-name>` | Copy a saved layout |
| `docklayout rename <name> <new-name>` | Rename a saved layout |
| `docklayout delete <name>` | Move a saved layout to the Trash |
| `docklayout undo` | Restore the Dock from before the last switch |
| `docklayout restart-dock` | Start the Dock again if it isn't showing |
| `docklayout sync` | Exchange layouts with your private GitHub repository (see [Sync between Macs](#sync-between-macs)) |
| `docklayout sync status` | Print the repository and the last sync |
| `docklayout help` | List every command. Add `--help` to a command for its usage |

Names are letters, numbers, `.`, `_`, and `-`, up to 64 characters. Saving under a name you already use replaces that layout and moves the old version to the Trash.

This describes v0.6.0 and later. In v0.5.0, deleting or replacing a layout is **permanent**, and `sync status`, the `*` in `list`, and `--help` after a command don't exist yet.

Every switch keeps a backup of the Dock you had a moment earlier. `docklayout undo` puts that back. The ten most recent backups stay in `~/.config/docklayout/backups`. Loading the layout the Dock already has does nothing: no backup, no restart.

### Tab completion for zsh

Nothing turns this on for you. If you want it, add two lines to `~/.zshrc` yourself. After the `npx` install, which keeps a copy of the completion up to date:

```zsh
fpath=(~/.config/docklayout/zsh $fpath)
autoload -Uz compinit && compinit
```

If you installed from the DMG, use the copy inside the app instead:

```zsh
fpath=("/Applications/RubberDock.app/Contents/Resources/completions" $fpath)
autoload -Uz compinit && compinit
```

Homebrew sets up completion itself. Earlier versions of the `npx` installer added the first pair of lines to `~/.zshrc`; they still work.

## Sync between Macs

Optional, and off until you set it up. `docklayout sync` keeps your saved layouts in one private GitHub repository of yours and exchanges them with your other Macs. There is no server, no account besides GitHub, and nothing that runs by itself.

**Before you set it up**, know what leaves your Mac:

- Every saved layout is uploaded. A layout holds the full paths of its apps and folders, your user name among them, and macOS bookmark data.
- Anyone who can read the repository can read them. Git keeps every version that was uploaded, also after you delete a layout.
- docklayout checks that the repository is private before every upload. It can't help if you make it public or add people later.
- Backups, settings, and the Dock you have now are never uploaded.

You need [GitHub's `gh` command](https://cli.github.com), signed in with `gh auth login`, and a private repository dedicated to RubberDock. RubberDock uses that sign-in through `gh`. Create the repository [on GitHub](https://github.com/new), then choose **Cloud Sync → Configure…** on each Mac. Read the opt-in warning and connect. Choose **Sync Now** whenever you want to exchange layouts.

The same setup is available in the terminal:

```bash
docklayout sync setup <owner>/<repository>
docklayout sync
```

Setup checks the repository. Uploads happen only when you choose **Sync Now** or run `docklayout sync`. Your Dock stays as it is until you load a layout. Group assignments stay on each Mac.

- **Edited on one Mac:** the other one gets the new version at its next sync.
- **Edited on both**, or two different layouts with the same name at the first sync: the sync stops before changing anything, and prints the commands that keep both.
- **Deleted or renamed:** this stays on the Mac where you did it. The layout under its old name remains on GitHub and on your other Macs, and isn't brought back to this one. Delete it on each Mac. **Cloud Sync → Bring Back from GitHub** or `docklayout sync get <name>` brings it back. To remove it from GitHub's current version too, delete its entry from `docklayout-layouts.json` there. A Mac that still has it keeps it, and doesn't upload it again. Changing only capitals in a name stops the sync until you change it back.
- **Interrupted, offline, or two Macs at once:** nothing is overwritten. Run it again.
- **Repository renamed or moved:** sync stops until you run setup with the new name.

**Disconnect…** or `docklayout sync off` forgets the repository on that Mac and leaves all layouts where they are. If you set it up again later, layouts you had deleted on this Mac come back. A repository can hold 200 layouts, 8 MB in all.

## What is saved

Two arrays from the Dock preferences, and nothing else:

- `persistent-apps`, the app side, including spacers
- `persistent-others`, folders and stacks

Each tile's bookmark data is stored as-is. The tool does not rebuild the Dock from a list of app names, so order and spacers survive.

Saved layouts live in `~/.config/docklayout/layouts/<name>.plist` on your Mac. They can contain paths to apps on that computer. RubberDock uploads them only when you set up [sync](#sync-between-macs) and choose **Sync Now** or run `docklayout sync`.

Set `DOCKLAYOUT_DIR` to keep them in another folder for the terminal command. This is the default:

```bash
export DOCKLAYOUT_DIR="$HOME/.config/docklayout"
```

Layouts saved by the earlier Python version load as they are.

## Remove it

```bash
npx github:nicolas-webdev/docklayout uninstall
```

Or quit RubberDock and move it to the Trash. Without Node, `./uninstall.sh` from this repository does the same as the command above. `./uninstall.sh --purge` also deletes your saved layouts, backups, and sync settings on this Mac.

Only what the installer made is removed. A different `docklayout` command, such as Homebrew's, is left alone, and so is `~/.zshrc`.

Saved layouts stay in `~/.config/docklayout/layouts`. Delete that folder if you want them gone too.

## Get help

Choose **Help → Report a Problem…** in the menu (not in v0.5.0). It shows you a short summary first: versions, settings, and counts, with no layout names or paths. Then it opens a GitHub issue in your browser, and nothing is sent until you submit it there.

You can also [open an issue](https://github.com/nicolas-webdev/docklayout/issues) yourself. Issues are public, so leave out names and paths you don't want to share.

## Raycast

This is not part of the install. To generate script commands for the layouts you already saved:

```bash
docklayout raycast
```

Then add `~/raycast-scripts` once in Raycast Settings → Extensions → Script Commands.

## Build from source

You need Swift 6: Xcode 16 or newer, or just its Command Line Tools.

```bash
swift run DockLayoutChecks   # core checks
scripts/check-app.sh         # menu and dialogs, against a fake Dock
scripts/check-sync.sh        # sync, against a stand-in for GitHub
npm test                     # installer and uninstaller, in scratch folders
scripts/build-app.sh         # → dist/RubberDock.app
scripts/make-dmg.sh          # → dist/DockLayout-<version>.dmg
```

`build-app.sh` builds for Apple silicon and Intel and merges them. Set `ARCHS=arm64` for a single-architecture development build. If an architecture can't be linked, the build emits a warning. `scripts/check-dmg.sh` checks that the resulting installer contains both architectures. CI builds ad-hoc signed development artifacts, including on tag pushes. Follow the [distribution guide](docs/distribution.md) to publish a signed and notarized candidate.

The release version lives in `Sources/DockLayoutCore/Version.swift` and `package.json`.

| Path | What it is |
| --- | --- |
| `Sources/DockLayoutCore` | Reads and writes the Dock preferences and the layout files |
| `Sources/DockLayoutApp` | The menu bar app |
| `Sources/docklayout` | The terminal command |
| `Tests/DockLayoutDemo` | The demo above. `scripts/record-demo.sh` records it, on a macOS 15 CI runner only |

## License

MIT. See [LICENSE](LICENSE).

The [RubberDock brand kit](docs/brand/) includes editable artwork and export guidance.
