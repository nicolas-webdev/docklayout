// Drives the menu bar app's own menu and dialogs against an in-memory Dock and
// a temporary folder. Run with scripts/check-app.sh. Nothing here reads or
// changes the real Dock, login items, or saved layouts, and no window opens.
import AppKit
import CryptoKit
import DockLayoutCore

let resourcePath = CommandLine.arguments[1]
let resources = Bundle(path: resourcePath)!
if CommandLine.arguments.count == 4, CommandLine.arguments[2] == "--read-language",
   let defaults = UserDefaults(suiteName: CommandLine.arguments[3]) {
    let localization = L10n(defaults: defaults, resources: resources, preferences: { ["ja-JP"] })
    print("\(localization.selection.rawValue):\(localization.language)")
    exit(0)
}

final class MemoryDock: DockBackend {
    var layout: Layout
    var applied = 0
    var restarts = 0
    init(_ app: String) { layout = Self.layout(app) }
    static func layout(_ app: String) -> Layout {
        ["persistent-apps": [["tile-data": ["file-label": app]]], "persistent-others": [Any]()]
    }
    func readLayout() throws -> Layout { layout }
    func apply(_ layout: Layout) throws { self.layout = layout; applied += 1 }
    func restart() throws { restarts += 1 }
}

func expect(_ condition: Bool, _ message: String) {
    print("\(condition ? "✔" : "✘") \(message)")
    if !condition { failed = true }
}

var failed = false
let languageSuite = "com.nicolaswebdev.docklayout.tests.\(UUID())"
let languageDefaults = UserDefaults(suiteName: languageSuite)!
L10n.current = L10n(defaults: languageDefaults, resources: resources, preferences: { ["en-US"] })
let folder = FileManager.default.temporaryDirectory.appendingPathComponent("docklayout-app-\(UUID().uuidString)")
let dock = MemoryDock("Now")
let layouts = DockLayouts(store: LayoutStore(baseDirectory: folder), dock: dock)
NSApplication.shared.setActivationPolicy(.prohibited)

func fixtureApp(_ layouts: DockLayouts, github: GitHubTransport = GitHubCLI(environment: [:]),
                updater: UpdateClient = UpdateClient(), installed: String = "0.3.1") -> AppDelegate {
    let app = AppDelegate(layouts: layouts, github: github, updater: updater, installedVersion: installed)
    app.dockIsRunning = { true }
    app.loginIsEnabled = { false }
    return app
}

let delegate = fixtureApp(layouts)
let menu = NSMenu()
menu.autoenablesItems = false
var informed: [String] = []
delegate.inform = { title, _ in informed.append(title) }

func item(_ title: String, in delegate: AppDelegate = delegate) -> NSMenuItem? {
    item([title], in: delegate)
}

func item(_ path: [String], in delegate: AppDelegate) -> NSMenuItem? {
    delegate.menuWillOpen(menu)
    var options = menu.items
    for (index, title) in path.enumerated() {
        guard let found = options.first(where: { $0.title == title }) else { return nil }
        if index == path.count - 1 { return found }
        options = found.submenu?.items ?? []
    }
    return nil
}

/// `layout` picks from a submenu, such as Rename Layout ▸ Focus.
func click(_ title: String, _ layout: String? = nil, in delegate: AppDelegate = delegate) {
    click([title] + (layout.map { [$0] } ?? []), in: delegate)
}

func click(_ path: [String], in delegate: AppDelegate, wait: Bool = true) {
    guard let target = item(path, in: delegate), target.isEnabled, let action = target.action else {
        return expect(false, "\(path.joined(separator: " ▸ ")) can be clicked")
    }
    NSApp.sendAction(action, to: target.target, from: target)
    if wait {
        waitFor { delegate.busy || delegate.syncProgress != nil || delegate.updateProgress != nil }
    }
}

func waitFor(_ pending: () -> Bool, limit: TimeInterval = 5) {
    let deadline = Date().addingTimeInterval(limit)
    while pending(), Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    if pending() { expect(false, "operation finished before its deadline") }
}

expect(item("Restore Previous Dock…")?.isEnabled == false, "Restore Previous Dock… is off with no backups")

let start = Date(timeIntervalSinceNow: -3600)
for (index, app) in ["Oldest", "Middle", "Newest"].enumerated() {
    // The last two share a second.
    try layouts.store.backup(MemoryDock.layout(app), at: start.addingTimeInterval(index == 0 ? 0 : 60))
}

var titles: [String] = []
delegate.chooseBackup = { backups in
    let (alert, popup) = Dialogs.backupChooser(backups)
    expect(alert.buttons.map(\.title) == ["Restore", "Cancel"], "the dialog offers Restore and Cancel")
    titles = popup.itemTitles
    popup.selectItem(at: 2)
    return popup.selectedItem?.representedObject as? Backup
}
click("Restore Previous Dock…")
titles.forEach { print("    \($0)") }
expect(titles == Backup.titles(for: layouts.backups().suffix(3), locale: L10n.current.locale) && Set(titles).count == 3,
       "backups are listed newest first, each distinct")
expect(layoutsEqual(dock.layout, MemoryDock.layout("Oldest")), "the chosen backup is on the Dock")
expect(layouts.backups().count == 4, "the replaced Dock was backed up")
expect(informed.isEmpty, "no message after a real switch")

delegate.chooseBackup = { _ in nil }
click("Restore Previous Dock…")
expect(dock.applied == 1 && layouts.backups().count == 4, "Cancel changes nothing")

click("Undo Last Switch")
expect(layoutsEqual(dock.layout, MemoryDock.layout("Now")), "Undo brings back the Dock from before the restore")

try layouts.save("Work")
click("Work")
expect(dock.applied == 2 && layouts.backups().count == 5, "choosing the active layout doesn't switch")
expect(informed == ["The Dock already matches Work"], "and says so")

// MARK: Managing saved layouts

func type(_ text: String, into prompt: NamePrompt) {
    prompt.field.stringValue = text
    // What AppKit calls on each keystroke.
    prompt.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: prompt.field))
}

/// Draws a dialog to SNAPSHOTS/<name>-light.png and -dark.png, if SNAPSHOTS is
/// set. The app's own views draw into a bitmap; no window opens.
func snapshot(_ alert: NSAlert, _ name: String) {
    guard let folder = ProcessInfo.processInfo.environment["SNAPSHOTS"] else { return }
    alert.layout()
    for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        alert.window.appearance = NSAppearance(named: appearance)
        guard let view = alert.window.contentView, let drawn = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            expect(false, "\(name) can be drawn")
            return
        }
        // The window draws its background, not the views. A layer takes a fixed colour.
        view.wantsLayer = true
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
        view.layoutSubtreeIfNeeded()
        // App icons load in the background, after the first time they are drawn.
        view.cacheDisplay(in: view.bounds, to: drawn)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        view.cacheDisplay(in: view.bounds, to: drawn)
        let image = NSImage(size: view.bounds.size)
        image.lockFocus()
        NSColor(cgColor: view.layer!.backgroundColor!)!.setFill()
        view.bounds.fill()
        drawn.draw(in: view.bounds)
        image.unlockFocus()
        let png = image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let file = URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(suffix).png")
        expect((try? png?.write(to: file)) != nil, "drew \(file.lastPathComponent)")
    }
    alert.window.appearance = nil
}

let library = folder.appendingPathComponent("library")
let shelf = DockLayouts(store: LayoutStore(baseDirectory: library), dock: dock)
let manager = fixtureApp(shelf)
informed = []
manager.inform = { title, body in informed.append("\(title): \(body)") }

func manage(_ title: String, _ layout: String) { click(title, layout, in: manager) }

let verbs = ["Preview Layout", "Duplicate Layout", "Rename Layout", "Delete Layout"]
manager.menuWillOpen(menu)
expect(verbs.allSatisfy { verb in menu.items.first { $0.title == verb }?.isEnabled == false }, "with no layouts, managing them is off")

func tile(_ type: String, _ label: String? = nil, path: String? = nil) -> [String: Any] {
    var data: [String: Any] = [:]
    data["file-label"] = label
    data["file-data"] = path.map { ["_CFURLString": URL(fileURLWithPath: $0).absoluteString, "_CFURLStringType": 15] as [String: Any] }
    return ["tile-type": type, "tile-data": data]
}
func app(_ name: String) -> [String: Any] { tile("file-tile", name, path: "/System/Applications/\(name).app") }
let full: Layout = [
    "persistent-apps": [
        app("Mail"), app("Calendar"), tile("spacer-tile"), app("Notes"), app("Music"),
        tile("small-spacer-tile"), tile("file-tile", "Old Editor", path: "/Applications/Not Here/Old Editor.app"), app("Maps"),
    ],
    "persistent-others": [tile("directory-tile", "Projects", path: folder.path)],
]
try shelf.store.write(full, as: "Full")
try shelf.store.write(["persistent-apps": [app("Notes")], "persistent-others": [Any]()], as: "Focus")
dock.layout = full
(dock.applied, dock.restarts) = (0, 0)

// Preview
var rows: [PreviewAlert.Row] = []
manager.showPreview = { preview in
    rows = preview.rows
    expect(preview.alert.buttons.map(\.title) == ["Done"], "a preview can only be closed")
    let texts = (0..<preview.table.numberOfRows).map { row in
        (preview.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue ?? "?"
    }
    expect(texts == [
        "Apps", "Mail", "Calendar", "Spacer", "Notes", "Music", "Small spacer", "Old Editor", "Maps",
        "Folders and Stacks", "Projects",
    ], "it lists apps and folders in Dock order, with spacers labelled")
    expect(preview.alert.informativeText.contains("1 item isn't where"), "it says an item is missing")
    expect(preview.table.accessibilityLabel() == "Full, in Dock order", "the list has a name for VoiceOver")
    snapshot(preview.alert, "preview")
    preview.alert.layout() // as opening it does
    let escape = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
    )!
    expect(preview.alert.window.performKeyEquivalent(with: escape), "Escape closes it")
}
manage("Preview Layout", "Full")
expect(!rows.isEmpty && dock.applied == 0 && dock.restarts == 0 && shelf.backups().isEmpty,
       "previewing the layout on the Dock applies and restarts nothing")

let empty = PreviewAlert(name: "Empty", preview: LayoutPreview([:]))
expect(empty.rows == [.header("Apps"), .empty, .header("Folders and Stacks"), .empty], "an empty layout says so")
snapshot(empty.alert, "preview-empty")
let long = PreviewAlert(name: "Long", preview: LayoutPreview(["persistent-apps": (1...40).map { tile("file-tile", "App \($0)") }]))
long.alert.layout()
let visible = long.table.enclosingScrollView?.frame.height ?? 0
expect(visible <= 290 && long.table.frame.height > visible, "a long layout scrolls instead of growing the dialog")
RunLoop.main.run(until: Date().addingTimeInterval(0.5)) // AppKit would scroll with an animation
expect(long.table.visibleRect.minY == 0, "and opens at the top")
long.table.scrollRowToVisible(40)
RunLoop.main.run(until: Date().addingTimeInterval(0.5))
expect(long.table.rows(in: long.table.visibleRect).contains(40), "and can scroll to the last app")
long.table.scrollRowToVisible(0)
snapshot(long.alert, "preview-long")

// Duplicate
manager.askName = { prompt in
    expect(prompt.name == "Full-copy" && prompt.alert.buttons[0].isEnabled, "Duplicate offers a free name")
    expect(prompt.alert.buttons.map(\.title) == ["Duplicate", "Cancel"], "with Duplicate and Cancel")
    snapshot(prompt.alert, "duplicate")
    for (typed, note) in [
        ("focus", "Another layout already uses that name."),
        ("two words", "Use only letters, numbers, dots, underscores, or hyphens."),
        ("-x", "Start with a letter or number."),
        (String(repeating: "a", count: 65), "Use 64 characters or fewer."),
        ("", ""),
    ] {
        type(typed, into: prompt)
        expect(!prompt.alert.buttons[0].isEnabled && prompt.note.stringValue == note, "\"\(typed.prefix(12))\" is refused: \(note)")
        if typed == "focus" { snapshot(prompt.alert, "duplicate-taken") }
        let room = prompt.note.sizeThatFits(NSSize(width: prompt.note.frame.width, height: .greatestFiniteMagnitude))
        expect(room.height <= prompt.note.frame.height, "and the reason fits")
    }
    type(" Compact ", into: prompt)
    expect(prompt.alert.buttons[0].isEnabled && prompt.note.stringValue.isEmpty, "a free name is accepted")
    return nil
}
manage("Duplicate Layout", "Full")
expect(shelf.names() == ["Focus", "Full"], "Cancel makes no copy")
manager.askName = { type("Compact", into: $0); return $0.name }
manage("Duplicate Layout", "Full")
expect(shelf.names() == ["Compact", "Focus", "Full"], "Duplicate adds the copy")
manager.menuWillOpen(menu)
expect(menu.items.filter { $0.state == .on && shelf.names().contains($0.title) }.map(\.title) == ["Compact", "Full"],
       "the layout and its copy are both checked")

// Rename
manager.askName = { prompt in
    expect(prompt.name == "Compact" && !prompt.alert.buttons[0].isEnabled && prompt.note.stringValue.isEmpty,
           "Rename starts with the current name and nothing to do")
    snapshot(prompt.alert, "rename")
    type("FULL", into: prompt)
    expect(!prompt.alert.buttons[0].isEnabled, "another layout's name is refused")
    type("compact", into: prompt)
    expect(prompt.alert.buttons[0].isEnabled, "changing only the case is allowed")
    return nil
}
manage("Rename Layout", "Compact")
expect(shelf.names() == ["Compact", "Focus", "Full"], "Cancel renames nothing")
manager.askName = { type("compact", into: $0); return $0.name }
manage("Rename Layout", "Compact")
expect(shelf.names() == ["compact", "Focus", "Full"], "Rename changes the case")

// Another process got there first, between the dialog and the click.
manager.askName = { prompt in
    type("Travel", into: prompt)
    try? shelf.store.write(full, as: "Travel")
    return prompt.name
}
expect(informed.isEmpty, "nothing has gone wrong so far")
manage("Rename Layout", "Focus")
expect(informed == ["Couldn't rename Focus: Layout \"Travel\" already uses that name."], "a name taken meanwhile is reported")
expect(layoutsEqual(try shelf.store.read("Travel"), full) && shelf.names().contains("Focus"), "and nothing is overwritten")

informed = []
manager.menuWillOpen(menu)
let stale = menu.items.first { $0.title == "Preview Layout" }!.submenu!.items.first { $0.title == "Travel" }!
try shelf.delete("Travel")
NSApp.sendAction(stale.action!, to: stale.target, from: stale)
expect(informed == ["Couldn't preview Travel: No saved layout \"Travel\"."], "previewing a layout that is gone says so")

manager.confirm = { _, _, _ in false }
manage("Delete Layout", "Focus")
expect(shelf.names().contains("Focus"), "Cancel deletes nothing")
manager.confirm = { _, _, _ in true }
manage("Delete Layout", "Focus")
expect(shelf.names() == ["compact", "Full"], "Delete removes the layout")
expect(dock.applied == 0 && dock.restarts == 0 && shelf.backups().isEmpty, "managing layouts never applied or restarted the Dock")

// MARK: Groups

let groupMenu = "Layout Groups"
let localLayoutsMenu = "Layouts"
let focusGroup = "Deep Work"
let move = "Move Layout to Group…"
expect(item([groupMenu, "Remove Group"], in: manager)?.isEnabled == false, "empty library of groups disables Remove Group")
manager.askName = { prompt in
    snapshot(prompt.alert, "group-new")
    type("ungrouped", into: prompt)
    expect(!prompt.alert.buttons[0].isEnabled, "Ungrouped is reserved")
    type(focusGroup, into: prompt)
    expect(prompt.alert.buttons[0].isEnabled, "a group can have spaces")
    return prompt.name
}
click([groupMenu, "New Group…"], in: manager)
expect(item([groupMenu, "Rename Group", focusGroup], in: manager)?.isEnabled == true, "empty groups can be renamed")
let originalBytes = try Data(contentsOf: shelf.store.url(for: "Full"))
manager.chooseGroup = { name, library in
    let (alert, popup) = Dialogs.groupChooser(name, library)
    expect(popup.itemTitles == ["Ungrouped", focusGroup] && alert.window.initialFirstResponder === popup,
           "the keyboard-focusable menu offers Ungrouped and the named group")
    snapshot(alert, "group-destination")
    return GroupChoice(name: focusGroup)
}
click([groupMenu, move, "Ungrouped", "Full"], in: manager)
expect(item([localLayoutsMenu, focusGroup, "Full"], in: manager)?.state == .on &&
       item([localLayoutsMenu, "Ungrouped", "compact"], in: manager) != nil,
       "the active mark follows the layout into its group")
manager.showPreview = { preview in expect(preview.alert.messageText.contains("Full"), "the grouped preview opens") }
click(["Preview Layout", focusGroup, "Full"], in: manager)
manager.askName = { _ in "Full-copy" }
click(["Duplicate Layout", focusGroup, "Full"], in: manager)
expect(item([localLayoutsMenu, focusGroup, "Full-copy"], in: manager)?.state == .on,
       "duplicate inherits membership and its active checkmark")
manager.askName = { _ in "full" }
click(["Rename Layout", focusGroup, "Full"], in: manager)
expect(item([localLayoutsMenu, focusGroup, "full"], in: manager)?.state == .on, "case-only rename retains membership")
manager.askName = { _ in "Office" }
click([groupMenu, "Rename Group", focusGroup], in: manager)
expect(item([localLayoutsMenu, "Office", "full"], in: manager)?.state == .on, "group rename retains its layouts")
manager.chooseGroup = { name, library in
    let (_, popup) = Dialogs.groupChooser(name, library)
    expect(popup.selectedItem?.title == "Office", "the chooser starts at the layout's current group")
    return GroupChoice(name: nil)
}
click([groupMenu, move, "Office", "full"], in: manager)
expect(item([localLayoutsMenu, "Ungrouped", "full"], in: manager)?.state == .on, "a grouped layout can be ungrouped")
click(["Delete Layout", "Office", "Full-copy"], in: manager)
try shelf.store.write(full, as: "Full-copy")
expect(item([localLayoutsMenu, "Ungrouped", "Full-copy"], in: manager) != nil, "the deleted layout's name inherits no group")
try shelf.moveLayout("Full-copy", toGroup: "Office")
manager.confirm = { _, _, _ in false }
click([groupMenu, "Remove Group", "Office"], in: manager)
expect(item([localLayoutsMenu, "Office", "Full-copy"], in: manager) != nil, "cancel keeps the group")
manager.confirm = { _, _, _ in true }
click([groupMenu, "Remove Group", "Office"], in: manager)
expect(item("Full-copy", in: manager) != nil, "remove group keeps and ungroups its layouts")
expect(try Data(contentsOf: shelf.store.url(for: "full")) == originalBytes, "group actions and rename preserve layout bytes")
expect(dock.applied == 0 && dock.restarts == 0 && shelf.backups().isEmpty, "group management writes no Dock or backups")

for index in 1...12 { try shelf.store.write(MemoryDock.layout("Layout\(index)"), as: "Layout\(index)") }
try Data("{damaged".utf8).write(to: library.appendingPathComponent("groups.json"))
expect(item("full", in: manager) == nil && item(["Ungrouped", "full"], in: manager)?.state == .on,
       "a long list with malformed metadata is accessible under one Ungrouped submenu")
expect(item(["Rename Layout", "Ungrouped", "Layout12"], in: manager)?.isEnabled == true,
       "management submenus also organize the long list")
click(["Ungrouped", "full"], in: manager, wait: false)
expect(item("Switching the Dock…", in: manager)?.isEnabled == false &&
       item(["Ungrouped", "full"], in: manager)?.isEnabled == false &&
       item(["Ungrouped", "full"], in: manager)?.state == .off &&
       item(["Preview Layout", "Ungrouped", "full"], in: manager)?.isEnabled == true,
       "switching disables layout actions and clears active marks; preview stays available")
waitFor { manager.busy }
expect(dock.applied == 0, "the active grouped layout still skips a Dock switch")

// MARK: Cloud Sync through the existing gh fixture

let githubFolder = folder.appendingPathComponent("fixture-github", isDirectory: true)
try FileManager.default.createDirectory(at: githubFolder, withIntermediateDirectories: true)
let githubState = githubFolder.appendingPathComponent("github.json")
let githubRequests = githubFolder.appendingPathComponent("requests.jsonl")
let gh = githubFolder.appendingPathComponent("gh")
let node = ProcessInfo.processInfo.environment["DOCKLAYOUT_FIXTURE_NODE"]!
let fixture = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Tests/sync/gh.js").path
func shellQuote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
try Data("#!/bin/sh\nexec \(shellQuote(node)) \(shellQuote(fixture)) \"$@\"\n".utf8).write(to: gh)
try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: gh.path)
let fixtureGitHub = GitHubCLI(environment: ["PATH": githubFolder.path, "FAKE_GITHUB": githubFolder.path])

func seedGitHub(privateRepo: Bool, steps: [[String: Any]] = []) throws {
    let state: [String: Any] = [
        "repos": ["41": ["full_name": "me/docks", "private": privateRepo,
                         "visibility": privateRepo ? "private" : "public", "fork": false, "files": [:]]],
        "redirects": [:], "steps": steps, "history": [],
    ]
    try JSONSerialization.data(withJSONObject: state).write(to: githubState, options: .atomic)
}
func uploads() -> Int {
    let requests = (try? String(contentsOf: githubRequests, encoding: .utf8)) ?? ""
    return requests.split(separator: "\n").filter { $0.contains("\"method\":\"PUT\"") }.count
}

let cloudDock = MemoryDock("Current")
let cloudA = DockLayouts(store: LayoutStore(baseDirectory: folder.appendingPathComponent("mac-a")), dock: cloudDock)
let cloudB = DockLayouts(store: LayoutStore(baseDirectory: folder.appendingPathComponent("mac-b")), dock: cloudDock)
try cloudA.store.write(MemoryDock.layout("Saved"), as: "Work")
try cloudA.createGroup("Projects")
try cloudA.moveLayout("Work", toGroup: "Projects")
let macA = fixtureApp(cloudA, github: fixtureGitHub)
let macB = fixtureApp(cloudB, github: fixtureGitHub)
let cloudPath = "Cloud Sync"
let configure = [cloudPath, "Configure…"]
let syncNow = [cloudPath, "Sync Now"]
let disconnect = [cloudPath, "Disconnect…"]
var cloudMessages: [String] = []
for mac in [macA, macB] {
    mac.inform = { title, body in cloudMessages.append("\(title): \(body)") }
    mac.askName = { prompt in
        expect(prompt.field.accessibilityLabel() == "GitHub repository", "the repository field has an accessible name")
        type("https://github.com/me/docks", into: prompt)
        expect(!prompt.alert.buttons[0].isEnabled, "configure accepts an owner/repository name, not a URL")
        type("me/docks", into: prompt)
        return prompt.name
    }
    mac.confirm = { _, _, _ in true }
}
expect(item([cloudPath, "Not configured"], in: macA)?.isEnabled == false &&
       item(syncNow, in: macA)?.isEnabled == false && item(disconnect, in: macA)?.isEnabled == false,
       "the unconfigured menu offers Configure and disables Sync Now and Disconnect")
try seedGitHub(privateRepo: true)
macA.confirm = { title, warning, button in
    expect(warning.contains("macOS bookmark data") && warning.contains("Git keeps every version") &&
           warning.contains("Anyone with access") && warning.contains("Nothing is uploaded now"),
           "connecting presents the privacy, access, and repository history warning")
    expect(warning == LayoutSync.setupWarning(for: "me/docks", fromMenu: true), "English consent preserves every disclosure")
    snapshot(Dialogs.confirmation(title, body: warning, button: button), "sync-opt-in")
    return false
}
click(configure, in: macA)
expect(!FileManager.default.fileExists(atPath: githubRequests.path), "cancel never contacts GitHub")
macA.confirm = { _, _, _ in true }
try seedGitHub(privateRepo: false)
click(configure, in: macA)
expect(cloudMessages.last?.contains("isn't private") == true && item(syncNow, in: macA)?.isEnabled == false,
       "the AppKit setup refuses public repositories")
try seedGitHub(privateRepo: true, steps: [["at": "GET repos/", "status": 404]])
click(configure, in: macA)
expect(cloudMessages.last?.contains("GitHub refused (HTTP 404)") == true && item(syncNow, in: macA)?.isEnabled == false,
       "the AppKit setup rejects an unverified repository")
try seedGitHub(privateRepo: true, steps: [["at": "GET repos/", "signedOut": true]])
click(configure, in: macA)
expect(cloudMessages.last?.contains("gh auth login") == true, "signed-out gh gives sign-in instructions")
try seedGitHub(privateRepo: true, steps: [["at": "GET repos/", "offline": true]])
click(configure, in: macA)
expect(cloudMessages.last?.contains("Check your connection") == true, "offline setup gives retry instructions")
let missingCLI = fixtureApp(cloudA)
missingCLI.inform = macA.inform
missingCLI.askName = { _ in "me/docks" }
missingCLI.confirm = { _, _, _ in true }
click(configure, in: missingCLI)
expect(cloudMessages.last?.contains("Install it from https://cli.github.com") == true, "missing gh gives installation instructions")

try seedGitHub(privateRepo: true)
click(configure, in: macA, wait: false)
expect(item([cloudPath, "Verifying repository…"], in: macA)?.isEnabled == false &&
       item(configure, in: macA)?.isEnabled == false, "repository validation reports progress and disables duplicate work")
waitFor { macA.syncProgress != nil }
click(configure, in: macB)
expect(uploads() == 0 && item([cloudPath, "me/docks"], in: macA) != nil && item(syncNow, in: macA)?.isEnabled == true,
       "setup displays the configured repository without any upload")
click(syncNow, in: macA)
expect(cloudMessages.last?.contains("Uploaded: 1\nDownloaded: 0") == true && uploads() == 1, "explicit Sync Now uploads and reports counts")
click(syncNow, in: macB)
let remoteBytes = try Data(contentsOf: cloudB.store.url(for: "Work"))
let localBytes = try Data(contentsOf: cloudA.store.url(for: "Work"))
expect(cloudMessages.last?.contains("Uploaded: 0\nDownloaded: 1") == true &&
       remoteBytes == localBytes &&
       cloudB.store.groupedLayouts().ungrouped == ["Work"], "the two stores exchange layout bytes while groups stay local")
try cloudA.store.write(MemoryDock.layout("Changed A"), as: "Work")
try cloudB.store.write(MemoryDock.layout("Changed B"), as: "Work")
click(syncNow, in: macA)
click(syncNow, in: macB)
let keptLocal = try cloudB.store.read("Work")
expect(cloudMessages.last?.contains("Rename Layout") == true &&
       cloudMessages.last?.contains("docklayout sync get Work") == true &&
       layoutsEqual(keptLocal, MemoryDock.layout("Changed B")) && uploads() == 2,
       "a conflicting edit is preserved and the menu tells the user how to keep both copies")
macB.confirm = { _, _, _ in false }
click(disconnect, in: macB)
expect(item(syncNow, in: macB)?.isEnabled == true, "cancel keeps the connection")
macB.confirm = { _, _, _ in true }
click(disconnect, in: macB)
expect(item(syncNow, in: macB)?.isEnabled == false && item(syncNow, in: macA)?.isEnabled == true &&
       cloudB.names() == ["Work"] && cloudDock.applied == 0 && cloudDock.restarts == 0 &&
       cloudA.backups().isEmpty && cloudB.backups().isEmpty && uploads() == 2,
       "disconnect forgets only that Mac's sync config and touches neither layouts, backups nor Dock")
let unsafeState = cloudB.store.baseDirectory.appendingPathComponent("sync.json")
try FileManager.default.createDirectory(at: unsafeState, withIntermediateDirectories: false)
let marker = unsafeState.appendingPathComponent("keep")
try Data("keep this directory".utf8).write(to: marker)
expect(item([cloudPath, "Sync settings couldn't be read"], in: macB) != nil, "unreadable configuration has a clear status")
click(disconnect, in: macB)
expect(cloudMessages.last?.contains("Couldn't disconnect Cloud Sync") == true &&
       FileManager.default.fileExists(atPath: marker.path), "disconnect cannot delete a directory at the sync state path")

// MARK: Updates

let diskImage = Data("synthetic disk image bytes".utf8)
let digest = "sha256:" + SHA256.hash(data: diskImage).map { String(format: "%02x", $0) }.joined()
let newVersion = "0.10.0"
expect(item("Quit RubberDock", in: fixtureApp(cloudA))?.keyEquivalent == "q",
       "the English menu names RubberDock and preserves the Quit shortcut")
expect(L10n.text("update.verifiedBody").contains("Dock Layout.app") &&
       L10n.text("update.verifiedBody").contains("RubberDock.app"),
       "the English update prompt names both bundles in the drag-install steps")
let updatePath = ["Check for Updates…"]
var updateMessages: [String] = []
var fetched: [URL] = []
var offered: [String] = []
var opened: [URL] = []

func releaseFixture(_ version: String, draft: Bool = false, prerelease: Bool = false, fileDigest: String? = digest,
                    present: Bool = true, url: String? = nil, size: Int = diskImage.count) -> Data {
    let filename = "DockLayout-\(version).dmg"
    let asset: [String: Any] = [
        "name": filename, "digest": fileDigest as Any? ?? NSNull(), "size": size,
        "browser_download_url": url ?? "https://github.com/nicolas-webdev/docklayout/releases/download/v\(version)/\(filename)",
    ]
    let response: [String: Any] = [
        "tag_name": "v\(version)", "draft": draft, "prerelease": prerelease, "assets": present ? [asset] : [],
    ]
    return try! JSONSerialization.data(withJSONObject: response)
}

func makeUpdateApp(_ metadata: Data, download: Data = diskImage,
                   error: URLError? = nil, client: UpdateClient? = nil, installed: String = "0.3.1") -> AppDelegate {
    let updater = client ?? UpdateClient { url, limit, cdn in
        fetched.append(url)
        if let error { throw error }
        if url == UpdateClient.latestURL {
            expect(!cdn && limit == 1 << 20, "GitHub release metadata is bounded and forbids redirects")
            return metadata
        }
        expect(cdn && limit == diskImage.count, "the versioned asset is bounded by its published size")
        return download
    }
    let app = fixtureApp(cloudA, updater: updater, installed: installed)
    app.inform = { title, body in updateMessages.append("\(title): \(body)") }
    app.confirm = { title, message, button in
        offered.append(button)
        if button == "Download Update…" { snapshot(Dialogs.confirmation(title, body: message, button: button), "update-offer") }
        return true
    }
    app.openUpdate = { url in
        opened.append(url)
        expect(url.pathExtension == "dmg", "only a disk image is handed to the system opener")
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        return true
    }
    return app
}

for earlierOrInstalled in ["0.2.9", "0.3.1"] {
    let app = makeUpdateApp(releaseFixture(earlierOrInstalled, present: false))
    click(updatePath, in: app, wait: false)
    expect(item("Checking for Updates…", in: app)?.isEnabled == false && item(updatePath, in: app) == nil,
           "checking has a visible busy state and cannot start twice")
    waitFor { app.updateProgress != nil }
    expect(updateMessages.last?.contains("up to date") == true &&
           updateMessages.last?.contains("Latest stable version: \(earlierOrInstalled)") == true && offered.isEmpty,
           "current and older stable releases show both versions and never offer a download")
}
for (name, response) in [
    ("malformed JSON", Data("{".utf8)),
    ("malformed version", releaseFixture("0.01.0")),
    ("prerelease flag", releaseFixture(newVersion, prerelease: true)),
    ("prerelease tag", releaseFixture("0.10.0-rc.1")),
    ("draft", releaseFixture(newVersion, draft: true)),
    ("missing asset", releaseFixture(newVersion, present: false)),
    ("missing checksum", releaseFixture(newVersion, fileDigest: nil)),
    ("invalid checksum", releaseFixture(newVersion, fileDigest: "sha256:0")),
    ("oversized asset", releaseFixture(newVersion, size: UpdateClient.maxDMG + 1)),
    ("untrusted host", releaseFixture(newVersion, url: "https://github.com.example.test/nicolas-webdev/docklayout")),
    ("different GitHub repo", releaseFixture(newVersion, url: "https://github.com/me/docks/releases/download/v0.10.0/DockLayout-0.10.0.dmg")),
] {
    let app = makeUpdateApp(response)
    click(updatePath, in: app)
    expect(updateMessages.last?.contains("Choose Check for Updates to retry") == true && offered.isEmpty && opened.isEmpty,
           "\(name) stops before offering a download")
}
for failure in [URLError.notConnectedToInternet, .timedOut] {
    let app = makeUpdateApp(releaseFixture(newVersion), error: URLError(failure))
    click(updatePath, in: app)
    expect(updateMessages.last?.contains("Choose Check for Updates to retry") == true && item(updatePath, in: app)?.isEnabled == true,
           "network error \(failure.rawValue) is retryable")
}
for (url, allowed) in [
    ("https://release-assets.githubusercontent.com/github-production-release-asset/fixture?key=signed", true),
    ("https://objects.githubusercontent.com/github-production-release-asset/fixture", true),
    ("https://release-assets.githubusercontent.com/other/fixture", false),
    ("https://release-assets.githubusercontent.com.example.test/github-production-release-asset/fixture", false),
    ("https://person@release-assets.githubusercontent.com/github-production-release-asset/fixture", false),
    ("http://release-assets.githubusercontent.com/github-production-release-asset/fixture", false),
] {
    expect(UpdateRequest.isReleaseCDN(URL(string: url)!) == allowed, "the redirect policy handles \(URL(string: url)!.host!)")
}

let noDownload = makeUpdateApp(releaseFixture(newVersion))
noDownload.confirm = { _, _, _ in false }
let before = fetched.count
click(updatePath, in: noDownload)
expect(fetched.count == before + 1 && opened.isEmpty, "declining the download fetches only the release metadata")

let corrupted = makeUpdateApp(releaseFixture(newVersion), download: Data(repeating: 0, count: diskImage.count))
click(updatePath, in: corrupted)
expect(offered == ["Download Update…"] && opened.isEmpty &&
       updateMessages.last?.contains("does not match the published SHA-256") == true,
       "an equal-length corrupt download never reaches the disk-image opener")
offered.removeAll()
let truncated = makeUpdateApp(releaseFixture(newVersion), download: Data(diskImage.dropLast()))
click(updatePath, in: truncated)
expect(offered == ["Download Update…"] && opened.isEmpty && updateMessages.last?.contains("unexpected size") == true,
       "a truncated download is refused")
offered.removeAll()
let verified = makeUpdateApp(releaseFixture(newVersion))
verified.openUpdate = { url in
    expect((try? Data(contentsOf: url)) == diskImage && url.lastPathComponent == "DockLayout-0.10.0.dmg",
           "the opener receives the verified versioned disk image with its exact bytes")
    expect((try? url.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties) != nil,
           "the download retains macOS quarantine metadata")
    opened.append(url)
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    return true
}
click(updatePath, in: verified)
expect(offered == ["Download Update…", "Open Disk Image"] && opened.count == 1,
       "a newer stable release requires separate download and open decisions")
let leaveClosed = makeUpdateApp(releaseFixture(newVersion))
leaveClosed.confirm = { _, _, button in button == "Download Update…" }
click(updatePath, in: leaveClosed)
expect(opened.count == 1, "declining to open a verified download leaves the disk image closed")

if ProcessInfo.processInfo.environment["LIVE_UPDATE_CHECK"] == "1" {
    let live = makeUpdateApp(Data(), client: UpdateClient(), installed: "0.0.0")
    live.confirm = { _, _, _ in true }
    live.openUpdate = { url in
        print("    GitHub delivered and verified \(url.lastPathComponent)")
        opened.append(url)
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        return true
    }
    click(updatePath, in: live, wait: false)
    waitFor({ live.updateProgress != nil }, limit: 45)
    expect(opened.count == 2, "live read-only GitHub check verifies the published DMG through the real HTTPS transport")
    if opened.count != 2 { print(updateMessages.last ?? "No update status reported") }
}

// MARK: Localization against the app's catalogs

func catalog(_ language: String) throws -> [String: String] {
    let url = resources.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil,
                            localization: language)!
    return try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as! [String: String]
}

let english = try catalog("en")
let japanese = try catalog("ja")
expect(Set(english.keys) == Set(japanese.keys) && !english.isEmpty, "English and Japanese have complete key parity")
let placeholderPattern = try NSRegularExpression(pattern: #"%[1-9][0-9]*\$(?:@|ld)"#)
func placeholders(_ value: String) -> [String] {
    placeholderPattern.matches(in: value, range: NSRange(value.startIndex..., in: value)).compactMap { match in
        Range(match.range, in: value).map { String(value[$0]) }
    }.sorted()
}
let sourceDirectory = URL(fileURLWithPath: "Sources/DockLayoutApp", isDirectory: true)
let source = try FileManager.default.contentsOfDirectory(at: sourceDirectory, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "swift" }
    .map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
let keyPattern = try NSRegularExpression(pattern: #"\b(?:text|runSync)\("([a-z]+\.[A-Za-z]+)"|(?:failure|success): "([a-z]+\.[A-Za-z]+)"|updateProgress = "(update\.[A-Za-z]+)""#)
let referenced = Set(keyPattern.matches(in: source, range: NSRange(source.startIndex..., in: source)).flatMap { match in
    (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: source).map { String(source[$0]) } }
})
expect(referenced.isSubset(of: Set(english.keys)) && english.keys.allSatisfy { source.contains("\"\($0)\"") },
       "both catalogs cover the app's referenced keys without unused entries")
let wrongFormats = english.keys.sorted().filter { key in
    guard let en = english[key], let ja = japanese[key], !en.isEmpty, !ja.isEmpty else { return true }
    return placeholders(en) != placeholders(ja) || [en, ja].contains { value in
        placeholderPattern.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value),
                                                     withTemplate: "").contains("%")
    }
}
expect(wrongFormats.isEmpty, "argument types, positions, and occurrences match: \(wrongFormats)")

func relaunchSelection() throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    process.arguments = [resourcePath, "--read-language", languageSuite]
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    expect(process.terminationStatus == 0, "the separate preference reader exits normally")
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

let languageDock = MemoryDock("Current")
let languageStore = DockLayouts(store: LayoutStore(baseDirectory: folder.appendingPathComponent("language")),
                               dock: languageDock)
let languageApp = fixtureApp(languageStore)
let longName = String(repeating: "Project-", count: 8)
let groupName = "長いグループ名・" + String(repeating: "会議と制作", count: 6)
try languageStore.store.write(full, as: longName)
try languageStore.createGroup(groupName)
try languageStore.createGroup("グループなし")
try languageStore.moveLayout(longName, toGroup: groupName)
let saved = try Data(contentsOf: languageStore.store.url(for: longName))
let groupsPath = languageStore.store.baseDirectory.appendingPathComponent("groups.json")
let savedGroups = try Data(contentsOf: groupsPath)
let networkBefore = try Data(contentsOf: githubRequests)

expect(item(["Language", "System Default"], in: languageApp)?.state == .on, "English system default is marked in the menu")
click(["Language", "日本語"], in: languageApp)
expect(item(["言語", "日本語"], in: languageApp)?.state == .on &&
       item(["言語", "English"], in: languageApp)?.state == .off &&
       item(["言語", "システムのデフォルト"], in: languageApp)?.state == .off,
       "Japanese takes effect immediately on an English system and marks exactly one choice")
expect(try relaunchSelection() == "ja:ja", "the explicit Japanese preference persists across process launches")
expect(item(["レイアウト", groupName, longName], in: languageApp)?.representedObject as? String == longName,
       "group and layout names are identical in the Japanese menu")
expect(item("直前の切り替えを取り消す", in: languageApp)?.isEnabled == false &&
       item("以前の Dock を復元…", in: languageApp)?.isEnabled == false,
       "Japanese Undo and Restore preserve enabled state")
expect(item("ログイン時に起動", in: languageApp)?.state == .off &&
       item("RubberDock を終了", in: languageApp)?.keyEquivalent == "q", "utility actions retain state and shortcut")

languageApp.askName = { prompt in
    expect(prompt.alert.messageText == "Dock レイアウトを保存" &&
           prompt.field.accessibilityLabel() == "レイアウト名" &&
           prompt.alert.buttons.map(\.title) == ["保存", "キャンセル"] &&
           prompt.alert.buttons.last?.keyEquivalent == "\u{1b}", "Japanese Save localizes its title, field, buttons and Escape")
    type("name with spaces", into: prompt)
    expect(!prompt.alert.buttons[0].isEnabled && prompt.note.stringValue.contains("半角英数字"),
           "Japanese validation keeps invalid names disabled")
    let room = prompt.note.sizeThatFits(NSSize(width: prompt.note.frame.width, height: .greatestFiniteMagnitude))
    expect(room.height <= prompt.note.frame.height,
           "Japanese validation fits the available height")
    snapshot(prompt.alert, "ja-save-validation")
    return nil
}
click("現在の Dock を保存…", in: languageApp)
languageApp.askName = { prompt in
    expect(prompt.alert.messageText.contains(longName) && prompt.alert.buttons[0].title == "複製" &&
           prompt.field.cell?.usesSingleLineMode == true,
           "Japanese Duplicate preserves the full layout name")
    snapshot(prompt.alert, "ja-duplicate-long")
    return nil
}
click(["レイアウトを複製", groupName, longName], in: languageApp)
languageApp.confirm = { title, body, button in
    expect(title == "「\(longName)」を削除しますか？" && body.contains(longName) && button == "削除",
           "Japanese Delete keeps the complete name in the confirmation")
    snapshot(Dialogs.confirmation(title, body: body, button: button), "ja-delete-long")
    return false
}
click(["レイアウトを削除", groupName, longName], in: languageApp)
languageApp.showPreview = { preview in
    expect(preview.table.accessibilityLabel() == "「\(longName)」、Dock の表示順" &&
           preview.alert.buttons.map(\.title) == ["完了"] &&
           preview.alert.informativeText.contains("1 件"), "Japanese Preview localizes its accessibility label and missing count")
    let labels = preview.rows.compactMap { row -> String? in
        if case .item(let item) = row { return item.label }
        return nil
    }
    expect(labels.contains("Mail") && labels.contains("スペーサー") && labels.contains("小さいスペーサー"),
           "Japanese Preview localizes generated spacer labels and keeps app names")
    snapshot(preview.alert, "ja-preview-long")
}
click(["レイアウトをプレビュー", groupName, longName], in: languageApp)
let (groupAlert, groupPopup) = Dialogs.groupChooser(longName, languageStore.store.groupedLayouts())
expect(groupPopup.accessibilityLabel() == "移動先のグループ" && groupPopup.selectedItem?.representedObject as? String == groupName &&
       groupPopup.itemArray.filter { $0.title == "グループなし" }.count == 2,
       "the localized chooser preserves group identity even when a saved group matches the Ungrouped label")
snapshot(groupAlert, "ja-group-long")
let (backupAlert, backupPopup) = Dialogs.backupChooser(layouts.backups())
expect(backupAlert.buttons.map(\.title) == ["復元", "キャンセル"] &&
       backupPopup.accessibilityLabel() == "以前の Dock、新しい順" &&
       backupPopup.itemTitles == Backup.titles(for: layouts.backups(), locale: Locale(identifier: "ja")) &&
       backupPopup.itemTitles != Backup.titles(for: layouts.backups(), locale: Locale(identifier: "en")) &&
       backupPopup.selectedItem?.representedObject as? Backup == layouts.backups().first,
       "Japanese Restore formats dates and retains backup identity")
snapshot(backupAlert, "ja-restore")
expect(try Data(contentsOf: languageStore.store.url(for: longName)) == saved &&
       Data(contentsOf: groupsPath) == savedGroups && Data(contentsOf: githubRequests) == networkBefore &&
       languageDock.applied == 0 && languageDock.restarts == 0 && languageStore.backups().isEmpty,
       "selection and Japanese read-only or cancelled actions leave layouts, groups, Dock and sync untouched")

macA.askName = { prompt in
    expect(prompt.field.accessibilityLabel() == "GitHub リポジトリ" && prompt.field.placeholderString == "owner/repository",
           "Japanese Cloud Sync names the field without translating its repository identifier")
    snapshot(prompt.alert, "ja-sync-configure")
    return "me/docks"
}
macA.confirm = { title, warning, button in
    expect(title == "「me/docks」を使用しますか？" && button == "接続" &&
           ["非公開", "ユーザ名", "ブックマークデータ", "誰でも", "Git の履歴", "すべての版", "後から公開または共有",
            "接続時にアップロードは行われません", "今すぐ同期", "docklayout sync"].allSatisfy(warning.contains),
           "Japanese consent preserves the repository, privacy, history, and explicit upload disclosures")
    snapshot(Dialogs.confirmation(title, body: warning, button: button), "ja-sync-opt-in")
    return false
}
click(["クラウド同期", "設定…"], in: macA)
expect(try Data(contentsOf: githubRequests) == networkBefore, "declining Japanese consent makes no GitHub request")
click(["クラウド同期", "今すぐ同期"], in: macA, wait: false)
expect(item(["クラウド同期", "レイアウトを同期中…"], in: macA)?.isEnabled == false &&
       item(["クラウド同期", "今すぐ同期"], in: macA)?.isEnabled == false, "Japanese sync shows progress and prevents duplicate work")
waitFor { macA.syncProgress != nil }
expect(cloudMessages.last?.contains("同期が完了しました: アップロード：0 件\nダウンロード：0 件") == true &&
       item(["クラウド同期", "同期が完了しました"], in: macA) != nil, "Japanese fixture sync localizes results and status")
click(["言語", "English"], in: macA)
expect(item(["Cloud Sync", "Sync Complete"], in: macA) != nil, "existing status follows a language change")
click(["Language", "日本語"], in: macA)
let conflict = L10n.describe(SyncError.conflicts([.edited("Layout-A", copy: "Layout-A-copy")]))
expect(conflict.contains("レイアウト名を変更") && conflict.contains("Layout-A-copy") &&
       conflict.contains("docklayout sync get Layout-A"), "Japanese conflicts keep the layout names and exact CLI command")
let failure = L10n.describe(SyncError.badSnapshot(.version(found: 901, supported: 2)))
expect(failure.contains("docklayout-layouts.json") && failure.contains("901") && failure.contains("2") &&
       failure.contains("変更されていません"), "Japanese snapshot guidance retains filename and version arguments")
expect(L10n.text("sync.renamed", "one/%@repo", "two/docks").contains("one/%@repo") &&
       L10n.text("sync.renamed", "one/%@repo", "two/docks").components(separatedBy: "two/docks").count == 3 &&
       L10n.text("sync.uploaded", 42) == "アップロード：42 件",
       "positional and numeric formatting preserves repeated arguments and literal percent signs")

expect(L10n.text("update.verifiedBody").contains("ゴミ箱") &&
       L10n.text("update.verifiedBody").contains("Dock Layout.app") &&
       L10n.text("update.verifiedBody").contains("RubberDock.app"),
       "the Japanese update prompt names both bundles and describes the Trash step")
let japaneseUpdate = makeUpdateApp(releaseFixture(newVersion), download: Data(repeating: 0x41, count: diskImage.count))
japaneseUpdate.confirm = { title, message, button in
    expect(title == "RubberDock 0.10.0 が利用できます" && button == "アップデートをダウンロード…" &&
           message.contains("インストール済みバージョン：0.3.1") && message.contains("最新の安定版：0.10.0"),
           "Japanese update displays both exact version identifiers before download")
    snapshot(Dialogs.confirmation(title, body: message, button: button), "ja-update-offer")
    return true
}
japaneseUpdate.inform = { title, body in
    expect(title == "アップデートをダウンロードできませんでした" && body.contains("SHA-256"),
           "Japanese update reports a checksum failure with the verification language intact")
    snapshot(Dialogs.makeAlert(title, body: body), "ja-update-checksum")
}
click(["アップデートを確認…"], in: japaneseUpdate, wait: false)
expect(item("アップデートを確認中…", in: japaneseUpdate)?.isEnabled == false, "Japanese update exposes disabled progress")
waitFor { japaneseUpdate.updateProgress != nil }

L10n.current = L10n(defaults: languageDefaults, resources: resources, preferences: { ["fr-FR", "ja-JP"] })
click(["言語", "English"], in: languageApp)
expect(item(["Language", "English"], in: languageApp)?.state == .on && L10n.current.language == "en",
       "English override wins even when Japanese is the first supported system language")
expect(try relaunchSelection() == "en:en", "the explicit English preference persists against a Japanese system")
click(["Language", "System Default"], in: languageApp)
expect(item(["言語", "システムのデフォルト"], in: languageApp)?.state == .on &&
       languageDefaults.object(forKey: L10n.preferenceKey) == nil,
       "System Default removes the app override and negotiates Japanese")
expect(try relaunchSelection() == "system:ja", "implicit system selection survives relaunch")
L10n.current = L10n(defaults: languageDefaults, resources: resources, preferences: { ["fr-FR"] })
expect(item(["Language", "System Default"], in: languageApp)?.state == .on, "an unsupported system uses English")
languageDefaults.set("invalid", forKey: L10n.preferenceKey)
expect(item(["Language", "System Default"], in: languageApp)?.state == .on && L10n.current.selection == .system,
       "an invalid stored preference behaves like System Default")
languageDefaults.removePersistentDomain(forName: languageSuite)

try? FileManager.default.removeItem(at: folder)
exit(failed ? 1 : 0)
