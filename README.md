<picture>
  <source media="(max-width: 600px)" srcset="docs/brand/hero-compact.svg">
  <img src="docs/brand/hero-wide.svg" width="838" alt="RubberDock, a yellow rubber duck riding a cobalt ripple">
</picture>

# Save and switch your macOS Dock layouts

[Download](https://github.com/nicolas-webdev/docklayout/releases) · [Watch the demo](#demo)

RubberDock snapshots the apps, folders, stacks, and spacers on your Dock. Choose a saved layout from the menu bar or the terminal to restore that exact row. RubberDock leaves icon size, autohide, magnification, and hot corners as you set them.

*Formerly Dock Layout. Current downloads still appear as Dock Layout on macOS.*

<a name="demo"></a>

<img src="docs/demo.gif" width="720" alt="The Dock holds ten apps and a folder. Choosing Focus in the Dock Layout menu leaves three apps. Choosing Undo Last Switch brings all ten and the folder back.">

*Full, then Focus, then Undo, in 20 seconds. This is the app's own menu and switching code in a demo build: the layouts are made up, and the Dock is a drawing of one held in memory. On your Mac the real Dock changes, and disappears for a moment while it restarts.*

## Install

You need macOS 13 or newer, on Apple silicon or Intel. Pick either way; both install the same app.

**From the terminal** (needs Node 18 or newer):

```bash
npx github:nicolas-webdev/docklayout
```

This downloads the latest release into Applications, opens it, and links the `docklayout` command into `~/.local/bin`. Run it again to update. The new app is checked before it replaces the old one, and if anything fails the old one stays. Your shell profile is never edited.

**Or download it:**

1. Download `DockLayout-<version>.dmg` from [Releases](https://github.com/nicolas-webdev/docklayout/releases).
2. Drag **Dock Layout** into Applications and open it.

The app isn't notarized yet, so a downloaded copy is blocked the first time. Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to Dock Layout. You only do this once. The `npx` install skips this step.

A dock icon appears in the menu bar. Click it to switch layouts, or to save the Dock you have arranged right now. It starts again when you log in. Open **Language** in the menu bar menu to choose **System Default**, **English**, or **日本語**.

Coming from an older `npx` install? Install either way and open the app once. It quits the old version, removes its login agent and Python script, and takes over Start at Login and the `docklayout` command.

## Menu bar

- Choose a saved layout and the Dock switches. Short lists are right in the menu. Longer lists are under **Ungrouped**, and grouped libraries are under **Layouts**. The Dock disappears for a moment while it restarts, and the app waits until it's back.
- If the Dock ever isn't running, the menu shows **Restart It** at the top.
- The menu and the terminal take turns: a switch started in one waits for a switch running in the other.
- A check mark sits on each layout that matches the Dock right now. An unchanged copy matches too.
- **Save Current Dock…** asks for a name and snapshots whatever is on screen, including folders and spacers.
- **Undo Last Switch** puts back the Dock you had before the last switch.
- **Restore Previous Dock…** lists the Docks replaced by earlier switches, newest first, and puts back the one you choose. The Dock you have now is backed up first, so Undo reverses it.
- **Preview Layout** lists what a saved layout holds, in Dock order, with spacers labeled and missing apps marked. It only reads the file, so your Dock stays as it is.
- **Duplicate Layout** copies a saved layout under a new name, and **Rename Layout** gives it another one. Neither touches the Dock or replaces a layout that already has the name.
- **Delete Layout** removes a saved layout.
- **Layout Groups** creates, renames, and removes groups, and moves a saved layout between a group and **Ungrouped**. Removing a group moves its layouts to **Ungrouped**. An assignment follows its layout when renamed, and a duplicate starts in the same group. Group assignments stay on each Mac.
- **Cloud Sync** shows your connected repository and lets you configure, sync, or disconnect. See [Sync between Macs](#sync-between-macs).
- **Check for Updates…** compares your installed version with the latest stable GitHub release. If there's a newer release, **Download Update…** downloads its disk image and checks the published SHA-256. Choose **Open Disk Image** to replace the app yourself.
- **Open Layouts Folder** shows the saved files in Finder.
- **Install Command Line Tool…** links `docklayout` into `~/.local/bin` (see below).
- **Start at Login** is on after install. It also appears in System Settings → General → Login Items.
- **Quit Dock Layout** removes the icon until the next login.

## Terminal

The terminal command ships inside the app. The `npx` install links it for you; otherwise choose **Install Command Line Tool…** in the menu to link it to `~/.local/bin/docklayout`. The link follows the app, so updating the app updates the command too.

```bash
docklayout save Work
docklayout load Personal
```

Run `docklayout` with no arguments to pick from a numbered list.

| Command | What it does |
| --- | --- |
| `docklayout save <name>` | Snapshot the current Dock |
| `docklayout load <name>` | Switch to a saved layout |
| `docklayout list` | List saved layouts |
| `docklayout active` | Print each layout that matches the Dock right now |
| `docklayout show [name]` | Print a layout, or the live Dock |
| `docklayout duplicate <name> <new-name>` | Copy a saved layout |
| `docklayout rename <name> <new-name>` | Rename a saved layout |
| `docklayout delete <name>` | Delete a saved layout |
| `docklayout undo` | Restore the Dock from before the last switch |
| `docklayout restart-dock` | Start the Dock again if it isn't showing |
| `docklayout sync` | Exchange layouts with your private GitHub repository (see [Sync between Macs](#sync-between-macs)) |

Names are letters, numbers, `.`, `_`, and `-`, up to 64 characters.

Every switch keeps a backup of the Dock you had a moment earlier. `docklayout undo` puts that back. The ten most recent backups stay in `~/.config/docklayout/backups`. Loading the layout the Dock already has does nothing: no backup, no restart.

### Tab completion for zsh

Nothing turns this on for you. If you want it, add two lines to `~/.zshrc` yourself. After the `npx` install, which keeps a copy of the completion up to date:

```zsh
fpath=(~/.config/docklayout/zsh $fpath)
autoload -Uz compinit && compinit
```

If you installed from the DMG, use the copy inside the app instead:

```zsh
fpath=("/Applications/Dock Layout.app/Contents/Resources/completions" $fpath)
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

You need [GitHub's `gh` command](https://cli.github.com), signed in with `gh auth login`, and a private repository dedicated to Dock Layout. Dock Layout uses that sign-in through `gh`. Create the repository [on GitHub](https://github.com/new), then choose **Cloud Sync → Configure…** on each Mac. Read the opt-in warning and connect. Choose **Sync Now** whenever you want to exchange layouts.

The same setup is available in the terminal:

```bash
docklayout sync setup <owner>/<repository>
docklayout sync
```

Setup checks the repository. Uploads happen only when you choose **Sync Now** or run `docklayout sync`. Your Dock stays as it is until you load a layout. Group assignments stay on each Mac.

- **Edited on one Mac:** the other one gets the new version at its next sync.
- **Edited on both**, or two different layouts with the same name at the first sync: the sync stops before changing anything, and prints the commands that keep both.
- **Deleted or renamed:** this stays on the Mac where you did it. The layout under its old name remains on GitHub and on your other Macs, and isn't brought back to this one. Delete it on each Mac. `docklayout sync get <name>` brings it back. To remove it from GitHub's current version too, delete its entry from `docklayout-layouts.json` there. A Mac that still has it keeps it, and doesn't upload it again. Changing only capitals in a name stops the sync until you change it back.
- **Interrupted, offline, or two Macs at once:** nothing is overwritten. Run it again.
- **Repository renamed or moved:** sync stops until you run setup with the new name.

**Disconnect…** or `docklayout sync off` forgets the repository on that Mac and leaves all layouts where they are. If you set it up again later, layouts you had deleted on this Mac come back. A repository can hold 200 layouts, 8 MB in all.

## What is saved

Two arrays from the Dock preferences, and nothing else:

- `persistent-apps`, the app side, including spacers
- `persistent-others`, folders and stacks

Each tile's bookmark data is stored as-is. The tool does not rebuild the Dock from a list of app names, so order and spacers survive.

Saved layouts live in `~/.config/docklayout/layouts/<name>.plist` on your Mac. They can contain paths to apps on that computer. Dock Layout uploads them only when you set up [sync](#sync-between-macs) and choose **Sync Now** or run `docklayout sync`.

```bash
export DOCKLAYOUT_DIR="$HOME/.config/docklayout"
```


Layouts saved by the earlier Python version load as they are.

## Remove it

```bash
npx github:nicolas-webdev/docklayout uninstall
```

Or quit Dock Layout and move it to the Trash. Without Node, `./uninstall.sh` from this repository does the same as the command above.

Only what the installer made is removed. A different `docklayout` command, such as Homebrew's, is left alone, and so is `~/.zshrc`.

Saved layouts stay in `~/.config/docklayout/layouts`. Delete that folder if you want them gone too.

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
scripts/build-app.sh         # → dist/Dock Layout.app
scripts/make-dmg.sh          # → dist/DockLayout-<version>.dmg
```

`build-app.sh` builds for Apple silicon and Intel and merges them. Set `ARCHS=arm64` to build one. If an architecture can't be linked on your machine it is skipped with a warning. Builds are ad-hoc signed unless you set `SIGN_IDENTITY` to a Developer ID. `make-dmg.sh` notarizes when `NOTARY_PROFILE` is set.

The version lives in `Sources/DockLayoutCore/Version.swift`. Pushing a `v*` tag builds the DMG on GitHub Actions and attaches it to a release.

| Path | What it is |
| --- | --- |
| `Sources/DockLayoutCore` | Reads and writes the Dock preferences and the layout files |
| `Sources/DockLayoutApp` | The menu bar app |
| `Sources/docklayout` | The terminal command |
| `Tests/DockLayoutDemo` | The demo above. `scripts/record-demo.sh` records it, on a macOS 15 CI runner only |

## License

MIT. See [LICENSE](LICENSE).

The [RubberDock brand kit](docs/brand/) includes editable artwork and export guidance.
