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

var scratchSuites: [String] = []
var openedURLs: [URL] = []
var copied: [String] = []
var quits = 0

/// Nothing in these checks may open a dialog, a browser or a file, write to the
/// pasteboard, or quit. A check that expects one of them replaces the closure.
func fixtureApp(_ layouts: DockLayouts, github: GitHubTransport = GitHubCLI(environment: [:]),
                updater: UpdateClient = UpdateClient(), installed: String = "0.3.1") -> AppDelegate {
    let app = AppDelegate(layouts: layouts, github: github, updater: updater, installedVersion: installed)
    app.dockIsRunning = { true }
    app.loginIsEnabled = { false }
    app.loginNeedsApproval = { false }
    app.isTemporaryLocation = { false }
    let suite = "\(languageSuite).app\(scratchSuites.count)"
    scratchSuites.append(suite)
    app.defaults = UserDefaults(suiteName: suite)!
    app.inform = { title, body in expect(false, "no message was expected: \(title): \(body)") }
    app.confirm = { title, _, _ in expect(false, "no question was expected: \(title)"); return false }
    app.confirmDestructive = { title, _, _ in expect(false, "no warning was expected: \(title)"); return false }
    app.choose = { title, _, _ in expect(false, "no choice was expected: \(title)"); return nil }
    app.askName = { prompt in expect(false, "no name was expected: \(prompt.alert.messageText)"); return nil }
    app.chooseBackup = { _, _ in expect(false, "no backup choice was expected"); return nil }
    app.showPreview = { preview in expect(false, "no preview was expected: \(preview.alert.messageText)"); return false }
    app.openUpdate = { url in expect(false, "no disk image was expected: \(url)"); return false }
    app.openURL = { openedURLs.append($0) }
    app.copyText = { copied.append($0) }
    app.terminate = { quits += 1 }
    return app
}

/// What the next dialog answers. Without an answer, opening one is a failure.
var dialogAnswer: NSApplication.ModalResponse?
var dialogs: [NSAlert] = []
Dialogs.run = { alert in
    dialogs.append(alert)
    guard let answer = dialogAnswer else {
        expect(false, "no dialog was expected: \(alert.messageText)")
        return .abort
    }
    return answer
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

func titles(of menu: NSMenu?) -> [String] { menu?.items.map(\.title) ?? [] }
let manageMenu = "Manage Layouts"

delegate.menuWillOpen(menu)
expect(titles(of: menu) == [
    "Arrange your Dock, then save it here", "Save Current Dock…", "", manageMenu, "Cloud Sync", "",
    "Settings", "Help", "Quit RubberDock",
], "an empty library shows a hint and Save, without Undo or Restore")
expect(menu.items[0].isEnabled == false && item("Save Current Dock…")?.isEnabled == true, "and only Save can be clicked")
expect(titles(of: item(manageMenu)?.submenu) == ["Layout Groups", "Open Layouts Folder"],
       "with no layouts, Manage Layouts holds only groups and the folder")
click([manageMenu, "Open Layouts Folder"], in: delegate)
expect(openedURLs.last?.path == layouts.store.layoutsDirectory.path, "Open Layouts Folder opens the folder")

let start = Date(timeIntervalSinceNow: -3600)
for (index, app) in ["Oldest", "Middle", "Newest"].enumerated() {
    try layouts.store.backup(MemoryDock.layout(app), at: start.addingTimeInterval(index == 0 ? 0 : 60))
}

var backupTitles: [String] = []
delegate.chooseBackup = { backups, describe in
    let (alert, popup) = Dialogs.backupChooser(backups, describe: describe)
    expect(alert.buttons.map(\.title) == ["Restore", "Cancel"], "the dialog offers Restore and Cancel")
    backupTitles = popup.itemTitles
    let summary = (alert.accessoryView as? BackupChooser)?.summary
    expect(summary?.stringValue == "1 app: Newest", "it says what the newest backup holds")
    popup.selectItem(at: 2)
    _ = popup.sendAction(popup.action, to: popup.target)
    expect(summary?.stringValue == "1 app: Oldest", "and what another one holds once chosen")
    return popup.selectedItem?.representedObject as? Backup
}
click("Restore Previous Dock…")
backupTitles.forEach { print("    \($0)") }
expect(backupTitles == Backup.titles(for: layouts.backups().suffix(3), locale: L10n.current.locale) && Set(backupTitles).count == 3,
       "backups are listed newest first, each distinct")
expect(layoutsEqual(dock.layout, MemoryDock.layout("Oldest")), "the chosen backup is on the Dock")
expect(layouts.backups().count == 4, "the replaced Dock was backed up")
expect(informed.isEmpty && delegate.lastSignal == "Previous Dock restored", "a real switch is signalled, without a message")

delegate.chooseBackup = { _, _ in nil }
click("Restore Previous Dock…")
expect(dock.applied == 1 && layouts.backups().count == 4, "Cancel changes nothing")

click("Undo Last Switch")
expect(layoutsEqual(dock.layout, MemoryDock.layout("Now")), "Undo brings back the Dock from before the restore")

try layouts.save("Work")
click("Work")
expect(dock.applied == 2 && layouts.backups().count == 5, "choosing the active layout doesn't switch")
expect(informed.isEmpty && delegate.lastSignal == "The Dock already matches Work", "and says so")

func type(_ text: String, into prompt: NamePrompt) {
    prompt.field.stringValue = text
    prompt.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: prompt.field))
}

func snapshot(_ alert: NSAlert, _ name: String) {
    guard let folder = ProcessInfo.processInfo.environment["SNAPSHOTS"] else { return }
    alert.layout()
    for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        alert.window.appearance = NSAppearance(named: appearance)
        guard let view = alert.window.contentView, let drawn = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            expect(false, "\(name) can be drawn")
            return
        }
        view.wantsLayer = true
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
        view.layoutSubtreeIfNeeded()
        view.cacheDisplay(in: view.bounds, to: drawn)
        // Let AppKit apply pending field-editor selections before capturing the dialog.
        var drained = false
        RunLoop.main.perform { drained = true }
        waitFor { !drained }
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

/// Draws a picture on a window background, the way a menu shows it: a template image takes the text color.
func render(_ image: NSImage, scale: CGFloat, appearance: NSAppearance.Name) -> NSBitmapImageRep {
    let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
        let bounds = NSRect(origin: .zero, size: size)
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        // Its own layer, so the tint only covers what the picture painted.
        context.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
        image.draw(in: bounds)
        if image.isTemplate {
            NSColor.labelColor.setFill()
            bounds.fill(using: .sourceAtop)
        }
        context.cgContext.endTransparencyLayer()
    }
    NSGraphicsContext.restoreGraphicsState()
    return bitmap
}

func snapshot(_ image: NSImage, _ name: String, scale: CGFloat) {
    guard let folder = ProcessInfo.processInfo.environment["SNAPSHOTS"] else { return }
    try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        let png = render(image, scale: scale, appearance: appearance).representation(using: .png, properties: [:])
        let file = URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(suffix).png")
        expect((try? png?.write(to: file)) != nil, "drew \(file.lastPathComponent)")
    }
}

/// Whether the picture painted anything between two fractions of its width.
func paints(_ image: NSImage, from start: CGFloat = 0, to end: CGFloat = 1) -> Bool {
    let bitmap = render(image, scale: 2, appearance: .aqua)
    let blank = render(NSImage(size: image.size), scale: 2, appearance: .aqua)
    let columns = Int(CGFloat(bitmap.pixelsWide) * start)..<Int(CGFloat(bitmap.pixelsWide) * end)
    return columns.contains { x in
        (0..<bitmap.pixelsHigh).contains { y in bitmap.colorAt(x: x, y: y) != blank.colorAt(x: x, y: y) }
    }
}

let statusIcon = StatusIcon.make()
expect(statusIcon.isTemplate && paints(statusIcon), "the menu bar icon draws and follows the menu bar's color")
snapshot(statusIcon, "status-icon", scale: 8)
expect(StatusIcon.enlarged(to: 64).size == NSSize(width: 64, height: 64) && paints(StatusIcon.enlarged(to: 64)),
       "and has a larger version for the welcome message")

let library = folder.appendingPathComponent("library")
let shelf = DockLayouts(store: LayoutStore(baseDirectory: library), dock: dock)
let manager = fixtureApp(shelf)
informed = []
manager.inform = { title, body in informed.append("\(title): \(body)") }

func manage(_ title: String, _ layout: String) { click([manageMenu, layout, title], in: manager) }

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

let fullRow = item("Full", in: manager)!
let fullIcons = fullRow.image
expect(fullRow.state == .on && item("Focus", in: manager)?.state == .off, "the layout on the Dock is checked in the menu")
expect(fullRow.keyEquivalent == "2" && item("Focus", in: manager)?.keyEquivalent == "1" &&
       fullRow.keyEquivalentModifierMask == .command, "the first layouts get ⌘1 and ⌘2")
expect(fullIcons?.size == NSSize(width: 73, height: 16) &&
       fullIcons?.accessibilityDescription == "Mail, Calendar, Notes, Music", "a row shows its first four apps")
expect((0..<4).allSatisfy { slot in
    fullIcons.map { paints($0, from: CGFloat(slot * 19) / 73, to: CGFloat(slot * 19 + 16) / 73) } == true
}, "and all four icons are drawn")
expect(item("Focus", in: manager)?.image?.size == fullIcons?.size, "a shorter layout keeps the names lined up")
if let fullIcons { snapshot(fullIcons, "row-icons", scale: 4) }
expect(fullRow.toolTip == "Mail, Calendar, Notes, Music, Old Editor, Maps\nProjects\nNot found: Old Editor",
       "pointing at a row lists everything in it and what is missing")
if #available(macOS 14, *) {
    expect(fullRow.badge?.stringValue == "1 not found" && item("Focus", in: manager)?.badge == nil,
           "a missing item is counted on its row only")
} else {
    expect(fullRow.attributedTitle?.string.hasSuffix("1 not found") == true, "a missing item is counted on its row")
}

let goneApp = folder.appendingPathComponent("Short Lived.app", isDirectory: true)
try FileManager.default.createDirectory(at: goneApp, withIntermediateDirectories: true)
let goneShelf = DockLayouts(store: LayoutStore(baseDirectory: folder.appendingPathComponent("gone")), dock: MemoryDock("Now"))
try goneShelf.store.write(["persistent-apps": [tile("file-tile", "Short Lived", path: goneApp.path)]], as: "Solo")
let goneManager = fixtureApp(goneShelf)
expect(item("Solo", in: goneManager)?.toolTip == "Short Lived", "a row describes an app that is there")
try FileManager.default.removeItem(at: goneApp)
expect(item("Solo", in: goneManager)?.toolTip == "Short Lived\nNot found: Short Lived" && item("Solo", in: goneManager)?.image == nil,
       "and notices when the app goes away, though the layout file didn't change")
try goneShelf.store.write(["persistent-apps": [app("Notes")]], as: "Solo")
expect(item("Solo", in: goneManager)?.toolTip == "Notes", "and when the layout changes")

var rows: [PreviewAlert.Row] = []
manager.showPreview = { preview in
    rows = preview.rows
    expect(preview.alert.buttons.map(\.title) == ["Done"], "previewing the layout on the Dock offers no switch")
    expect(preview.alert.informativeText.contains("This is your Dock now."), "and says why")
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
    preview.alert.layout()
    let escape = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
    )!
    expect(preview.alert.window.performKeyEquivalent(with: escape), "Escape closes it")
    return false
}
manage("Preview…", "Full")
expect(!rows.isEmpty && dock.applied == 0 && dock.restarts == 0 && shelf.backups().isEmpty,
       "previewing the layout on the Dock applies and restarts nothing")

let empty = PreviewAlert(name: "Empty", preview: LayoutPreview([:]))
expect(empty.rows == [.header("Apps"), .empty, .header("Folders and Stacks"), .empty], "an empty layout says so")
snapshot(empty.alert, "preview-empty")
let long = PreviewAlert(name: "Long", preview: LayoutPreview(["persistent-apps": (1...40).map { tile("file-tile", "App \($0)") }]))
long.alert.layout()
let visible = long.table.enclosingScrollView?.frame.height ?? 0
expect(visible <= 290 && long.table.frame.height > visible, "a long layout scrolls instead of growing the dialog")
long.table.layoutSubtreeIfNeeded()
expect(long.table.visibleRect.minY == 0, "and opens at the top")
long.table.scrollRowToVisible(40)
waitFor { !long.table.rows(in: long.table.visibleRect).contains(40) }
expect(long.table.rows(in: long.table.visibleRect).contains(40), "and can scroll to the last app")
long.table.scrollRowToVisible(0)
snapshot(long.alert, "preview-long")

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
manage("Duplicate…", "Full")
expect(shelf.names() == ["Focus", "Full"], "Cancel makes no copy")
manager.askName = { type("Compact", into: $0); return $0.name }
manage("Duplicate…", "Full")
expect(shelf.names() == ["Compact", "Focus", "Full"], "Duplicate adds the copy")
expect(manager.lastSignal == "Saved Compact", "and signals it")
manager.menuWillOpen(menu)
expect(menu.items.filter { $0.state == .on && shelf.names().contains($0.title) }.map(\.title) == ["Compact", "Full"],
       "the layout and its copy are both checked")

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
manage("Rename…", "Compact")
expect(shelf.names() == ["Compact", "Focus", "Full"], "Cancel renames nothing")
manager.askName = { type("compact", into: $0); return $0.name }
manage("Rename…", "Compact")
expect(shelf.names() == ["compact", "Focus", "Full"], "Rename changes the case")
expect(manager.lastSignal == "Renamed to compact", "and signals it")

manager.askName = { prompt in
    type("Travel", into: prompt)
    do {
        try shelf.store.write(full, as: "Travel")
    } catch {
        expect(false, "the fixture can take the proposed name before the rename")
    }
    return prompt.name
}
expect(informed.isEmpty, "nothing has gone wrong so far")
manage("Rename…", "Focus")
expect(informed == ["Couldn't rename Focus: Layout \"Travel\" already uses that name."], "a name taken meanwhile is reported")
expect(layoutsEqual(try shelf.store.read("Travel"), full) && shelf.names().contains("Focus"), "and nothing is overwritten")

informed = []
let stale = item([manageMenu, "Travel", "Preview…"], in: manager)!
try shelf.delete("Travel")
NSApp.sendAction(stale.action!, to: stale.target, from: stale)
expect(informed == ["Couldn't preview Travel: No saved layout \"Travel\"."], "previewing a layout that is gone says so")

manager.confirmDestructive = { title, body, button in
    expect(title == "Delete Focus?" && body == "It moves to the Trash. Your Dock doesn't change." && button == "Delete",
           "Delete says where the layout goes, and doesn't mention sync when it is off")
    snapshot(Dialogs.destructiveConfirmation(title, body: body, button: button), "delete")
    return false
}
manage("Delete…", "Focus")
expect(shelf.names().contains("Focus"), "Cancel deletes nothing")
manager.confirmDestructive = { _, _, _ in true }
manage("Delete…", "Focus")
expect(manager.lastSignal == "Deleted Focus", "deleting is signalled")
expect(shelf.names() == ["compact", "Full"], "Delete removes the layout")
expect(dock.applied == 0 && dock.restarts == 0 && shelf.backups().isEmpty, "managing layouts never applied or restarted the Dock")

let groupMenu = [manageMenu, "Layout Groups"]
let focusGroup = "Deep Work"
let moveMenu = "Move to Group"
expect(item(groupMenu + ["Remove Group"], in: manager)?.isEnabled == false, "empty library of groups disables Remove Group")
expect(item([manageMenu, "Full", moveMenu], in: manager)?.isEnabled == false, "and there is no group to move a layout to")

/// The layout part of the menu: "Name" for a layout, "> Name" when it is indented, "[Name]" for a disabled row.
func listed(_ app: AppDelegate) -> [String] {
    app.menuWillOpen(menu)
    return menu.items.prefix { !$0.isSeparatorItem }.map { row in
        let title = row.isEnabled ? row.title : "[\(row.title)]"
        return row.indentationLevel == 1 ? "> \(title)" : title
    }
}
manager.askName = { prompt in
    snapshot(prompt.alert, "group-new")
    type("ungrouped", into: prompt)
    expect(!prompt.alert.buttons[0].isEnabled, "Ungrouped is reserved")
    type(focusGroup, into: prompt)
    expect(prompt.alert.buttons[0].isEnabled, "a group can have spaces")
    return prompt.name
}
click(groupMenu + ["New Group…"], in: manager)
expect(manager.lastSignal == "Created Deep Work", "creating a group is signalled")
expect(listed(manager) == ["compact", "Full", "[Deep Work]", "> [Empty]"], "an empty group is listed under its name")
expect(item(groupMenu + ["Rename Group", focusGroup], in: manager)?.isEnabled == true, "empty groups can be renamed")
let originalBytes = try Data(contentsOf: shelf.store.url(for: "Full"))
let destinations = item([manageMenu, "Full", moveMenu], in: manager)?.submenu
expect(titles(of: destinations) == ["Ungrouped", focusGroup] && destinations?.items.map(\.state) == [.on, .off],
       "Move to Group offers Ungrouped and the named group, and checks the current one")
click([manageMenu, "Full", moveMenu, focusGroup], in: manager)
expect(manager.lastSignal == "Moved Full to Deep Work", "moving is signalled")
expect(listed(manager) == ["compact", "[Deep Work]", "> Full"] && item("Full", in: manager)?.state == .on,
       "the active mark follows the layout into its group")
expect(item("compact", in: manager)?.keyEquivalent == "1" && item("Full", in: manager)?.keyEquivalent == "2" &&
       item(focusGroup, in: manager)?.keyEquivalent == "", "⌘ digits count layouts across groups and skip their names")
manager.showPreview = { preview in
    expect(preview.alert.messageText.contains("Full"), "the grouped preview opens")
    return false
}
manage("Preview…", "Full")
manager.askName = { _ in "Full-copy" }
manage("Duplicate…", "Full")
expect(listed(manager) == ["compact", "[Deep Work]", "> Full", "> Full-copy"] && item("Full-copy", in: manager)?.state == .on,
       "duplicate inherits membership and its active checkmark")
manager.askName = { _ in "full" }
manage("Rename…", "Full")
expect(listed(manager).contains("> full") && item("full", in: manager)?.state == .on, "case-only rename retains membership")
manager.askName = { _ in "Office" }
click(groupMenu + ["Rename Group", focusGroup], in: manager)
expect(listed(manager) == ["compact", "[Office]", "> full", "> Full-copy"], "group rename retains its layouts")
expect(item([manageMenu, "full", moveMenu, "Office"], in: manager)?.state == .on, "Move to Group checks the layout's current group")
click([manageMenu, "full", moveMenu, "Ungrouped"], in: manager)
expect(listed(manager) == ["compact", "full", "[Office]", "> Full-copy"] && item("full", in: manager)?.state == .on,
       "a grouped layout can be ungrouped")
manage("Delete…", "Full-copy")
try shelf.store.write(full, as: "Full-copy")
expect(listed(manager) == ["compact", "full", "Full-copy", "[Office]", "> [Empty]"], "the deleted layout's name inherits no group")
try shelf.moveLayout("Full-copy", toGroup: "Office")
manager.confirmDestructive = { title, _, button in
    expect(title == "Remove Office?" && button == "Remove", "removing a group asks first")
    return false
}
click(groupMenu + ["Remove Group", "Office"], in: manager)
expect(listed(manager).contains("> Full-copy"), "cancel keeps the group")
manager.confirmDestructive = { _, _, _ in true }
click(groupMenu + ["Remove Group", "Office"], in: manager)
expect(listed(manager) == ["compact", "full", "Full-copy"], "remove group keeps and ungroups its layouts")
expect(try Data(contentsOf: shelf.store.url(for: "full")) == originalBytes, "group actions and rename preserve layout bytes")
expect(dock.applied == 0 && dock.restarts == 0 && shelf.backups().isEmpty, "group management writes no Dock or backups")

for index in 1...17 { try shelf.store.write(MemoryDock.layout("Layout\(index)"), as: "Layout\(index)") }
expect(shelf.names().count == 20 && listed(manager) == shelf.names(), "20 layouts are still listed directly")
expect(menu.items.prefix(20).map(\.keyEquivalent) == (1...9).map(String.init) + Array(repeating: "", count: 11),
       "⌘1 to ⌘9 choose the first nine")
for index in 18...20 { try shelf.store.write(MemoryDock.layout("Layout\(index)"), as: "Layout\(index)") }
try shelf.createGroup("Office")
try shelf.createGroup("Studio")
try shelf.moveLayout("full", toGroup: "Office")
expect(listed(manager) == ["Ungrouped", "Office", "Studio"] && item("Office", in: manager)?.state == .on,
       "above 20, each group folds into a submenu that carries its active mark")
expect(titles(of: item("Studio", in: manager)?.submenu) == ["Empty"] &&
       item(["Ungrouped", "compact"], in: manager)?.keyEquivalent == "" &&
       item(["Ungrouped", "compact"], in: manager)?.toolTip?.hasPrefix("Mail, ") == true,
       "a folded list has no ⌘ digits, and its rows still describe themselves")

try Data("{damaged".utf8).write(to: library.appendingPathComponent("groups.json"))
expect(item("full", in: manager) == nil && item(["Ungrouped", "full"], in: manager)?.state == .on,
       "a long list with malformed metadata is accessible under one Ungrouped submenu")
expect(item([manageMenu, "Ungrouped", "Layout12", "Rename…"], in: manager)?.isEnabled == true,
       "management submenus also organize the long list")
click(["Ungrouped", "full"], in: manager, wait: false)
expect(item("Switching the Dock…", in: manager)?.isEnabled == false &&
       item(["Ungrouped", "full"], in: manager)?.isEnabled == false &&
       item(["Ungrouped", "full"], in: manager)?.state == .off &&
       item([manageMenu, "Ungrouped", "full", "Preview…"], in: manager)?.isEnabled == true &&
       item([manageMenu, "Ungrouped", "full", "Delete…"], in: manager)?.isEnabled == false,
       "switching disables layout actions and clears active marks; preview stays available")
waitFor { manager.busy }
expect(dock.applied == 0, "the active grouped layout still skips a Dock switch")

// The layout used last, saving over it, and switching from a preview.
let usedDock = MemoryDock("A")
var discarded: [String] = []
var trashRefuses = false
let used = DockLayouts(store: LayoutStore(baseDirectory: folder.appendingPathComponent("used"), discard: { url in
    if trashRefuses { throw CocoaError(.fileWriteNoPermission) }
    discarded.append(url.lastPathComponent)
    try FileManager.default.removeItem(at: url)
}), dock: usedDock)
try used.store.write(MemoryDock.layout("A"), as: "Work")
try used.store.write(MemoryDock.layout("B"), as: "Play")
let usedApp = fixtureApp(used)
let updatePlay = "Update Play with Current Dock…"
click("Play", in: usedApp)
expect(usedApp.lastSignal == "Switched to Play" && usedDock.applied == 1 && usedApp.lastLayout == "Play",
       "a switch is signalled and remembered")
expect(item(updatePlay, in: usedApp) == nil && item("Play", in: usedApp)?.state == .on, "a layout that matches needs no update")
usedDock.layout = MemoryDock.layout("C")
usedApp.menuWillOpen(menu)
expect(titles(of: menu) == [
    "Play", "Work", "", updatePlay, "Save Current Dock…", "Undo Last Switch", "Restore Previous Dock…", "",
    manageMenu, "Cloud Sync", "", "Settings", "Help", "Quit RubberDock",
], "after the Dock changes, the layout used last can be updated")
expect(item("Play", in: usedApp)?.state == .mixed && item("Work", in: usedApp)?.state == .off, "and is marked with a dash")
expect(["Save Current Dock…", "Undo Last Switch", "Quit RubberDock"].map { item($0, in: usedApp)?.keyEquivalent } == ["s", "z", "q"],
       "⌘S, ⌘Z and ⌘Q work while the menu is open")

let playBefore = try Data(contentsOf: used.store.url(for: "Play"))
usedApp.confirm = { title, body, button in
    expect(title == "Update Play with the current Dock?" && button == "Update" && body.hasPrefix("Adds C. Removes B.") &&
           body.contains("The old version moves to the Trash."), "updating first says what changes and where the old version goes")
    snapshot(Dialogs.confirmation(title, body: body, button: button), "update-layout")
    return false
}
click(updatePlay, in: usedApp)
expect(try Data(contentsOf: used.store.url(for: "Play")) == playBefore && discarded.isEmpty, "Cancel updates nothing")

usedApp.confirm = { _, _, _ in true }
trashRefuses = true
var usedMessages: [String] = []
usedApp.inform = { title, _ in usedMessages.append(title) }
click(updatePlay, in: usedApp)
expect(try usedMessages == ["Couldn't update Play"] && usedApp.lastSignal == "Switched to Play" &&
       Data(contentsOf: used.store.url(for: "Play")) == playBefore, "if the Trash refuses, the layout stays as it was")
trashRefuses = false
click(updatePlay, in: usedApp)
expect(layoutsEqual(try used.store.read("Play"), MemoryDock.layout("C")) && usedApp.lastSignal == "Updated Play" &&
       discarded.count == 1 && discarded[0].hasPrefix("Play-replaced-"), "Update saves the Dock and discards the old version")
expect(item(updatePlay, in: usedApp) == nil && item("Play", in: usedApp)?.state == .on, "and the layout matches again")
expect(usedDock.applied == 1 && usedDock.restarts == 0 && used.backups().count == 1, "updating never writes to the Dock")

usedDock.layout = MemoryDock.layout("D")
usedApp.askName = { prompt in
    expect(prompt.field.placeholderString == "Work" && !prompt.alert.buttons[0].isEnabled, "Save starts empty, with an example")
    type("WORK", into: prompt)
    return prompt.name
}
usedApp.confirmDestructive = { title, body, button in
    expect(title == "Replace Work?" && button == "Replace" && body.contains("moves to the Trash"), "saving over a layout asks first")
    snapshot(Dialogs.destructiveConfirmation(title, body: body, button: button), "replace")
    return false
}
click("Save Current Dock…", in: usedApp)
expect(layoutsEqual(try used.store.read("Work"), MemoryDock.layout("A")) && discarded.count == 1, "Cancel replaces nothing")
usedApp.askName = { type("Fresh", into: $0); return $0.name }
click("Save Current Dock…", in: usedApp)
expect(usedApp.lastSignal == "Saved Fresh" && usedApp.lastLayout == "Fresh" && item("Fresh", in: usedApp)?.state == .on,
       "a new layout is saved and remembered")

usedDock.layout = MemoryDock.layout("E")
usedApp.askName = { type("Newest", into: $0); return $0.name }
click([manageMenu, "Fresh", "Rename…"], in: usedApp)
expect(item("Newest", in: usedApp)?.state == .mixed, "renaming the layout used last keeps its mark")
usedApp.confirmDestructive = { _, _, _ in true }
click([manageMenu, "Newest", "Delete…"], in: usedApp)
usedApp.menuWillOpen(menu)
expect(usedApp.lastLayout == nil && !titles(of: menu).contains { $0.hasPrefix("Update ") } &&
       !listed(usedApp).contains("Newest"), "deleting it leaves nothing to update")

for answer in [false, true] {
    usedApp.showPreview = { preview in
        expect(preview.alert.buttons.map(\.title) == ["Switch to This Layout", "Done"] &&
               preview.alert.buttons[1].keyEquivalent == "\u{1b}", "another layout's preview can switch to it")
        expect(preview.alert.informativeText.contains("Switching adds A and removes E."), "and says what that changes")
        if !answer { snapshot(preview.alert, "preview-switch") }
        return answer
    }
    let before = usedDock.applied
    click([manageMenu, "Work", "Preview…"], in: usedApp)
    expect(usedDock.applied == before + (answer ? 1 : 0), answer ? "Switch to This Layout switches" : "Done doesn't")
}
expect(layoutsEqual(usedDock.layout, MemoryDock.layout("A")) && usedApp.lastSignal == "Switched to Work" &&
       usedApp.lastLayout == "Work", "the previewed layout is on the Dock and remembered")

usedDock.layout = MemoryDock.layout("C") // docklayout load Play, in a terminal
usedApp.menuWillOpen(menu)
usedDock.layout = MemoryDock.layout("D")
usedApp.menuWillOpen(menu)
expect(usedApp.lastLayout == "Play" && titles(of: menu).contains(updatePlay),
       "a switch made outside the app is remembered, so Update never offers the wrong layout")
usedDock.layout = MemoryDock.layout("A")
usedApp.menuWillOpen(menu)

usedApp.dockIsRunning = { false }
click("The Dock isn't running. Restart It", in: usedApp)
expect(usedDock.restarts == 1 && usedApp.lastSignal == "Dock restarted", "a stopped Dock can be restarted from the top row")

let two = LayoutPreview(["persistent-apps": [app("Mail"), app("Notes")]])
let swapped = LayoutPreview(["persistent-apps": [app("Notes"), app("Mail")]])
expect(L10n.updating(LayoutDifference(from: two, to: swapped)).hasPrefix("The items stay the same.") &&
       L10n.switching(LayoutDifference(from: two, to: swapped)).hasPrefix("Switching keeps the same items."),
       "a new order alone is described as that")

// What the restore dialog says about a backup.
// Pin the dialog dates, including two backups made within the same second.
let someBackups = layouts.backups().enumerated().map { index, backup in
    let seconds = index < 2 ? 0 : -60 * index
    return Backup(url: backup.url, date: Date(timeIntervalSinceReferenceDate: Double(seconds)))
}
let (matching, _) = Dialogs.backupChooser(someBackups) { _ in BackupSummary(matches: ["Work"], preview: LayoutPreview(full)) }
expect((matching.accessoryView as? BackupChooser)?.summary.stringValue ==
       "Matches Work. 6 apps, 1 folder: Mail, Calendar, Notes, …" && matching.buttons[0].isEnabled,
       "a backup names the layout it matches and what it holds")
snapshot(matching, "restore")
let (unreadable, _) = Dialogs.backupChooser(someBackups) { _ in BackupSummary(matches: [], preview: nil) }
expect((unreadable.accessoryView as? BackupChooser)?.summary.stringValue == "This backup can't be read." &&
       !unreadable.buttons[0].isEnabled, "an unreadable backup can't be restored")
snapshot(unreadable, "restore-unreadable")

// Which key answers a dialog.
let destructive = Dialogs.destructiveConfirmation("Delete Work?", body: "It moves to the Trash.", button: "Delete")
destructive.layout()
expect(destructive.buttons.map(\.title) == ["Delete", "Cancel"] && destructive.buttons[0].hasDestructiveAction &&
       destructive.buttons.map(\.keyEquivalent) == ["", "\u{1b}"], "Return doesn't confirm a destructive action, and Escape cancels")
let ordinary = Dialogs.confirmation("Use it?", body: "", button: "Use")
ordinary.layout()
expect(ordinary.buttons.map(\.keyEquivalent) == ["\r", "\u{1b}"] && !ordinary.buttons[0].hasDestructiveAction,
       "Return confirms an ordinary question")
let choice = Dialogs.choice("Pick", body: "", buttons: ["One", "Two"])
expect(choice.buttons.map(\.title) == ["One", "Two", "Cancel"] && choice.buttons[2].keyEquivalent == "\u{1b}",
       "a choice ends with Cancel")
dialogAnswer = .alertFirstButtonReturn
expect(Dialogs.choose("Pick", "", ["One", "Two"]) == 0 && Dialogs.confirmDestructive("Delete?", "", "Delete") &&
       PreviewAlert(name: "Work", preview: two, canSwitch: true).run() && !PreviewAlert(name: "Work", preview: two).run(),
       "the first button is the action, except in a preview that only has Done")
dialogAnswer = .alertSecondButtonReturn
expect(Dialogs.choose("Pick", "", ["One", "Two"]) == 1 && !Dialogs.confirmDestructive("Delete?", "", "Delete") &&
       !PreviewAlert(name: "Work", preview: two, canSwitch: true).run(), "the second is the other choice, or Cancel")
dialogAnswer = .alertThirdButtonReturn
expect(Dialogs.choose("Pick", "", ["One", "Two"]) == nil, "Cancel chooses nothing")

// Launching for the first time, or from a copy that won't stay.
let newcomer = fixtureApp(DockLayouts(store: LayoutStore(baseDirectory: folder.appendingPathComponent("new")), dock: MemoryDock("Now")))
var savePrompts = 0
newcomer.askName = { _ in savePrompts += 1; return nil }
dialogs = []
dialogAnswer = .alertSecondButtonReturn
newcomer.showWelcome()
expect(dialogs.last?.messageText == "RubberDock is in your menu bar" &&
       dialogs.last?.buttons.map(\.title) == ["Save Current Dock…", "Not Now"] && savePrompts == 0, "the welcome message can be put off")
dialogAnswer = .alertFirstButtonReturn
newcomer.showWelcome()
expect(savePrompts == 1, "or leads straight to saving the Dock")
if let welcome = dialogs.last { snapshot(welcome, "welcome") }

openedURLs = []
let quitsBeforeMoving = quits
expect(item("Move RubberDock to Applications…", in: newcomer) == nil, "a copy in its place isn't asked to move")
newcomer.isTemporaryLocation = { true }
dialogAnswer = .alertSecondButtonReturn
click("Move RubberDock to Applications…", in: newcomer)
expect(dialogs.last?.buttons.map(\.title) == ["Open Applications Folder", "Continue Anyway"] && openedURLs.isEmpty &&
       quits == quitsBeforeMoving, "a temporary copy offers to move and can continue")
dialogAnswer = .alertFirstButtonReturn
click("Move RubberDock to Applications…", in: newcomer)
expect(openedURLs.map(\.path) == ["/Applications"] && quits == quitsBeforeMoving + 1,
       "moving opens the Applications folder and quits the running copy")
if let location = dialogs.last { snapshot(location, "temporary-location") }
dialogAnswer = nil
var refusals: [String] = []
newcomer.inform = { title, _ in refusals.append(title) }
click(["Settings", "Command Line Tool…"], in: newcomer)
expect(refusals == ["Move RubberDock to Applications first"] && item(["Settings", "Start at Login"], in: newcomer)?.isEnabled == false,
       "a temporary copy links no command and can't start at login")
for (path, readOnly, temporary) in [
    ("/Volumes/RubberDock/RubberDock.app", true, true), ("/Volumes/External/RubberDock.app", false, false),
    ("/private/var/folders/x/AppTranslocation/y/d/RubberDock.app", true, true), ("/Applications/RubberDock.app", false, false),
    ("/Applications/RubberDock.app", true, false),
] {
    expect(Migration.isTemporary(path: path, readOnlyVolume: readOnly) == temporary,
           "\(path)\(readOnly ? ", read-only," : "") is \(temporary ? "temporary" : "a place to stay")")
}

// The menu nobody sees, which makes ⌘V work in a name field.
let editMenu = MainMenu.make().items.first?.submenu
expect(titles(of: editMenu) == ["Undo", "Redo", "", "Cut", "Copy", "Paste", "Select All"] &&
       editMenu?.items.map(\.keyEquivalent) == ["z", "Z", "", "x", "c", "v", "a"], "the Edit menu has the usual shortcuts")
expect(editMenu?.items.filter { !$0.isSeparatorItem }.allSatisfy { row in
    row.target == nil && row.action.map { action in
        ["undo:", "redo:"].contains(NSStringFromSelector(action)) || NSTextView.instancesRespond(to: action)
    } == true
} == true, "and its actions reach the text field being edited")

// Settings and Help.
let settingsTitles = ["Start at Login", "Language", "Command Line Tool…"]
expect(titles(of: item("Settings", in: usedApp)?.submenu) == settingsTitles &&
       item(["Settings", "Start at Login"], in: usedApp)?.state == .off, "Settings holds login, language and the command line tool")
usedApp.loginNeedsApproval = { true }
expect(item(["Settings", "Start at Login (Needs Approval…)"], in: usedApp)?.state == .mixed, "a login item waiting for approval says so")
expect(titles(of: item("Help", in: usedApp)?.submenu) == [
    "About RubberDock", "Check for Updates…", "", "RubberDock on GitHub", "Report a Problem…", "Copy Diagnostics",
], "Help holds the version, updates and ways to get help")

let privateDocks = DockLayouts(store: LayoutStore(baseDirectory: folder.appendingPathComponent("private")), dock: MemoryDock("Secret-App"))
try privateDocks.store.write(MemoryDock.layout("Secret-App"), as: "Secret-Layout")
try privateDocks.createGroup("Secret Group")
try Data(#"{"version":1,"repository":{"id":41,"name":"secret-owner/secret-repo"},"synced":{}}"#.utf8)
    .write(to: privateDocks.store.baseDirectory.appendingPathComponent("sync.json"))
let reporter = fixtureApp(privateDocks)
let details = reporter.diagnostics()
expect(details.contains("RubberDock: 0.3.1") && details.contains("Layouts: 1") && details.contains("Groups: 1") &&
       details.contains("Sync configured: yes") && details.contains("Start at Login: off"), "diagnostics hold versions, counts and states")
func isPrivate(_ text: String) -> Bool {
    !text.lowercased().contains("secret") && !text.contains(NSHomeDirectory()) && !text.contains(folder.path)
}
expect(isPrivate(details), "and no layout, group, app or repository name, and no path")
copied = []
click(["Help", "Copy Diagnostics"], in: reporter)
expect(copied == [details] && reporter.lastSignal == "Copied", "Copy Diagnostics copies exactly that and says so")
openedURLs = []
reporter.confirm = { title, body, button in
    expect(button == "Open GitHub" && body.contains(details) && body.contains("Issues are public"),
           "reporting first shows what the issue will hold")
    snapshot(Dialogs.confirmation(title, body: body, button: button), "report")
    return false
}
click(["Help", "Report a Problem…"], in: reporter)
expect(openedURLs.isEmpty, "Cancel opens nothing")
reporter.confirm = { _, _, _ in true }
click(["Help", "Report a Problem…"], in: reporter)
let issue = openedURLs.first.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
let issueBody = issue?.queryItems?.first { $0.name == "body" }?.value ?? ""
expect(openedURLs.count == 1 && issue?.host == "github.com" && issue?.path == "/nicolas-webdev/docklayout/issues/new" &&
       issueBody.contains(details) && isPrivate(issueBody), "the report opens a prefilled issue with nothing private in it")
expect(AppDelegate.issueURL(body: "a+b & c").absoluteString.hasSuffix("body=a%2Bb%20%26%20c"), "and keeps special characters intact")
click(["Help", "RubberDock on GitHub"], in: reporter)
expect(openedURLs.last?.absoluteString == "https://github.com/nicolas-webdev/docklayout", "Help opens the project page")
let quitsBeforeQuit = quits
click("Quit RubberDock", in: reporter)
expect(quits == quitsBeforeQuit + 1, "Quit quits")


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
var cloudChoices: [[String]] = []
copied = []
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
    mac.confirmDestructive = { _, _, _ in true }
    mac.choose = { title, body, buttons in
        cloudMessages.append("\(title): \(body)")
        cloudChoices.append(buttons)
        return nil
    }
}
expect(!titles(of: item(cloudPath, in: macA)?.submenu).contains { $0.hasPrefix("Last synced") || $0.hasPrefix("Not synced") } &&
       item([cloudPath, "Open Repository on GitHub"], in: macA) == nil, "without a repository there is none to open and no last sync")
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
expect(cloudChoices.last == ["Open Repository"], "and offers to open the one that isn't private")
try seedGitHub(privateRepo: true, steps: [["at": "GET repos/", "status": 404]])
click(configure, in: macA)
expect(cloudMessages.last?.contains("GitHub refused (HTTP 404)") == true && item(syncNow, in: macA)?.isEnabled == false,
       "the AppKit setup rejects an unverified repository")
try seedGitHub(privateRepo: true, steps: [["at": "GET repos/", "signedOut": true]])
click(configure, in: macA)
expect(cloudMessages.last?.contains("gh auth login") == true, "signed-out gh gives sign-in instructions")
expect(cloudChoices.last == ["Copy Command"] && copied.isEmpty, "and offers the command, copying nothing by itself")
try seedGitHub(privateRepo: true, steps: [["at": "GET repos/", "offline": true]])
click(configure, in: macA)
expect(cloudMessages.last?.contains("Check your connection") == true, "offline setup gives retry instructions")
let missingCLI = fixtureApp(cloudA)
var missingAnswer: Int?
missingCLI.choose = { title, body, buttons in
    cloudMessages.append("\(title): \(body)")
    expect(buttons == ["Get GitHub CLI", "Copy Command"], "without gh, the next steps are buttons")
    if missingAnswer == nil { snapshot(Dialogs.choice(title, body: body, buttons: buttons), "sync-no-gh") }
    return missingAnswer
}
openedURLs = []
click(configure, in: missingCLI)
expect(cloudMessages.last?.contains("Install it from https://cli.github.com") == true && openedURLs.isEmpty && copied.isEmpty,
       "missing gh gives installation instructions before asking for a repository")
missingAnswer = 0
click(configure, in: missingCLI)
expect(openedURLs.map(\.absoluteString) == ["https://cli.github.com"], "Get GitHub CLI opens its page")
missingAnswer = 1
click(configure, in: missingCLI)
expect(copied == ["gh auth login"] && missingCLI.lastSignal == "Copied", "Copy Command copies the sign-in command and says so")

let firstRepository = fixtureApp(cloudB, github: fixtureGitHub)
openedURLs = []
let requestsBeforeCreate = (try? Data(contentsOf: githubRequests)) ?? Data()
firstRepository.askName = { prompt in
    expect(prompt.alert.buttons.map(\.title) == ["Continue", "Cancel", "Create a Private Repository…"],
           "setup can start from a new repository")
    snapshot(prompt.alert, "sync-configure")
    type("me/new", into: prompt)
    prompt.alert.layout()
    prompt.alert.buttons[2].performClick(nil)
    expect(prompt.name == "me/new", "opening GitHub keeps what was typed")
    return nil
}
click(configure, in: firstRepository)
expect(openedURLs.map(\.absoluteString) == ["https://github.com/new?visibility=private"] &&
       (try? Data(contentsOf: githubRequests)) == requestsBeforeCreate,
       "the new repository form starts as private, and the app itself asks GitHub for nothing")

try seedGitHub(privateRepo: true)
click(configure, in: macA, wait: false)
expect(item([cloudPath, "Verifying repository…"], in: macA)?.isEnabled == false &&
       item(configure, in: macA)?.isEnabled == false, "repository validation reports progress and disables duplicate work")
waitFor { macA.syncProgress != nil }
click(configure, in: macB)
expect(uploads() == 0 && item([cloudPath, "me/docks"], in: macA) != nil && item(syncNow, in: macA)?.isEnabled == true,
       "setup displays the configured repository without any upload")
expect(item([cloudPath, "Not synced yet on this Mac"], in: macA)?.isEnabled == false, "and that it never synced")
openedURLs = []
click([cloudPath, "Open Repository on GitHub"], in: macA)
expect(openedURLs.map(\.absoluteString) == ["https://github.com/me/docks"], "the repository can be opened from the menu")
click(syncNow, in: macA)
expect(cloudMessages.last?.contains("Uploaded: 1\nDownloaded: 0") == true && uploads() == 1, "explicit Sync Now uploads and reports counts")
expect(cloudMessages.last?.contains("Sent to GitHub: Work") == true, "and names what it sent")
expect(titles(of: item(cloudPath, in: macA)?.submenu).contains { $0.hasPrefix("Last synced: ") } &&
       item([cloudPath, "Not synced yet on this Mac"], in: macA) == nil, "the menu shows when it last synced")
expect(item([cloudPath, "Bring Back from GitHub"], in: macA) == nil, "nothing to bring back while every synced layout is here")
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
expect(cloudMessages.last?.contains("Manage Layouts → Work → Rename…") == true &&
       cloudMessages.last?.contains("Cloud Sync → Bring Back from GitHub → Work") == true &&
       layoutsEqual(keptLocal, MemoryDock.layout("Changed B")) && uploads() == 2,
       "a conflicting edit is preserved and the menu tells the user how to keep both copies")
macB.confirmDestructive = { title, body, button in
    expect(button == "Disconnect" && body.contains("stay on this Mac and on GitHub"), "Disconnect says that the layouts stay")
    snapshot(Dialogs.destructiveConfirmation(title, body: body, button: button), "sync-disconnect")
    return false
}
click(disconnect, in: macB)
expect(item(syncNow, in: macB)?.isEnabled == true, "cancel keeps the connection")
macB.confirmDestructive = { _, _, _ in true }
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
expect(macB.diagnostics().contains("Sync configured: unreadable"), "and diagnostics say so")
click(disconnect, in: macB)
expect(cloudMessages.last?.contains("Couldn't disconnect Cloud Sync") == true &&
       FileManager.default.fileExists(atPath: marker.path), "disconnect cannot delete a directory at the sync state path")

let bringBack = [cloudPath, "Bring Back from GitHub"]
let workOnGitHub = try Data(contentsOf: cloudA.store.url(for: "Work"))
macA.confirmDestructive = { _, body, _ in
    expect(body.contains("Copies on GitHub and on other Macs stay."), "with sync on, Delete says the copies stay")
    return true
}
click([manageMenu, "Work", "Delete…"], in: macA)
expect(titles(of: item(bringBack, in: macA)?.submenu) == ["Work"], "a synced layout deleted here can be brought back")
click(syncNow, in: macA)
expect(cloudMessages.last?.contains("Deleted here, kept on GitHub: Work") == true && cloudA.names().isEmpty && uploads() == 2,
       "Sync Now leaves it deleted and says where it still is")
click(bringBack + ["Work"], in: macA)
expect(try Data(contentsOf: cloudA.store.url(for: "Work")) == workOnGitHub && item(bringBack, in: macA) == nil &&
       cloudMessages.last?.contains("Saved on this Mac: Work") == true && uploads() == 2 && cloudDock.applied == 0,
       "Bring Back restores the same bytes without an upload or a Dock change")
let manyNames = AppDelegate.describe(SyncReport(uploaded: ["A", "B", "C", "D", "E", "F", "G"]))
expect(manyNames.contains("Sent to GitHub: A, B, C, D, E and 2 more"), "a long sync result is cut")
expect(AppDelegate.describe(SyncReport(deletedThere: ["Old"])).contains("Removed from GitHub, kept here: Old"),
       "a layout removed from GitHub is named")

let diskImage = Data("synthetic disk image bytes".utf8)
let digest = "sha256:" + SHA256.hash(data: diskImage).map { String(format: "%02x", $0) }.joined()
let newVersion = "0.10.0"
expect(item("Quit RubberDock", in: fixtureApp(cloudA))?.keyEquivalent == "q",
       "the English menu names RubberDock and preserves the Quit shortcut")
expect(L10n.text("update.verifiedBody").contains("Dock Layout.app") &&
       L10n.text("update.verifiedBody").contains("RubberDock.app"),
       "the English update prompt names both bundles in the drag-install steps")
let updatePath = ["Help", "Check for Updates…"]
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
    app.choose = { title, message, buttons in
        offered.append(buttons[0])
        let isOffer = buttons == ["Download Update…", "What's New"]
        expect(isOffer || buttons == ["Open Disk Image and Quit", "Open Disk Image"], "the update offers only known steps")
        snapshot(Dialogs.choice(title, body: message, buttons: buttons), isOffer ? "update-offer" : "update-verified")
        return 0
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
    expect(item(["Help", "Checking for Updates…"], in: app)?.isEnabled == false && item(updatePath, in: app) == nil,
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
noDownload.choose = { _, _, _ in nil }
let before = fetched.count
click(updatePath, in: noDownload)
expect(fetched.count == before + 1 && opened.isEmpty, "declining the download fetches only the release metadata")

let curious = makeUpdateApp(releaseFixture(newVersion))
var offers = 0
curious.choose = { _, _, _ in
    offers += 1
    return offers == 1 ? 1 : nil
}
openedURLs = []
let beforeNotes = fetched.count
click(updatePath, in: curious)
expect(openedURLs.map(\.absoluteString) == ["https://github.com/nicolas-webdev/docklayout/releases/tag/v0.10.0"] &&
       offers == 2 && fetched.count == beforeNotes + 1 && opened.isEmpty,
       "What's New opens that version's notes, then the offer returns, and nothing is downloaded")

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
let quitsBefore = quits
verified.openUpdate = { url in
    expect(quits == quitsBefore, "the app quits only after the disk image opened")
    expect((try? Data(contentsOf: url)) == diskImage && url.lastPathComponent == "DockLayout-0.10.0.dmg",
           "the opener receives the verified versioned disk image with its exact bytes")
    expect((try? url.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties) != nil,
           "the download retains macOS quarantine metadata")
    opened.append(url)
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    return true
}
click(updatePath, in: verified)
expect(offered == ["Download Update…", "Open Disk Image and Quit"] && opened.count == 1 && quits == quitsBefore + 1,
       "a newer stable release requires separate download and open decisions")
let leaveClosed = makeUpdateApp(releaseFixture(newVersion))
leaveClosed.choose = { _, _, buttons in buttons[0] == "Download Update…" ? 0 : nil }
click(updatePath, in: leaveClosed)
expect(opened.count == 1, "declining to open a verified download leaves the disk image closed")
for (answer, opens, quitting) in [(1, true, false), (0, false, false), (0, true, true)] {
    let app = makeUpdateApp(releaseFixture(newVersion))
    app.choose = { _, _, buttons in buttons[0] == "Download Update…" ? 0 : answer }
    app.openUpdate = { url in
        if opens { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        return opens
    }
    let before = quits
    click(updatePath, in: app)
    expect((quits == before + 1) == quitting && (updateMessages.last?.contains("Couldn't open the disk image") == true) == !opens,
           quitting ? "Open Disk Image and Quit quits" : opens ? "Open Disk Image keeps the app open" : "a disk image that won't open quits nothing")
    updateMessages = []
}

if ProcessInfo.processInfo.environment["LIVE_UPDATE_CHECK"] == "1" {
    let live = makeUpdateApp(Data(), client: UpdateClient(), installed: "0.0.0")
    live.choose = { _, _, _ in 0 }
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

expect(item(["Settings", "Language", "System Default"], in: languageApp)?.state == .on, "English system default is marked in the menu")
click(["Settings", "Language", "日本語"], in: languageApp)
expect(item(["設定", "言語", "日本語"], in: languageApp)?.state == .on &&
       item(["設定", "言語", "English"], in: languageApp)?.state == .off &&
       item(["設定", "言語", "システムのデフォルト"], in: languageApp)?.state == .off,
       "Japanese takes effect immediately on an English system and marks exactly one choice")
expect(try relaunchSelection() == "ja:ja", "the explicit Japanese preference persists across process launches")
expect(item(longName, in: languageApp)?.representedObject as? String == longName &&
       item(longName, in: languageApp)?.indentationLevel == 1 && item(groupName, in: languageApp)?.isEnabled == false,
       "group and layout names are identical in the Japanese menu")
expect(item("直前の切り替えを取り消す", in: languageApp)?.isEnabled == false &&
       item("以前の Dock を復元…", in: languageApp)?.isEnabled == false,
       "Japanese Undo and Restore preserve enabled state")
expect(item(["設定", "ログイン時に起動"], in: languageApp)?.state == .off &&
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
click(["レイアウトを管理", longName, "複製…"], in: languageApp)
languageApp.confirmDestructive = { title, body, button in
    expect(title == "「\(longName)」を削除しますか？" && body.contains("ゴミ箱") && button == "削除",
           "Japanese Delete keeps the complete name in the confirmation")
    snapshot(Dialogs.destructiveConfirmation(title, body: body, button: button), "ja-delete-long")
    return false
}
click(["レイアウトを管理", longName, "削除…"], in: languageApp)
languageApp.showPreview = { preview in
    expect(preview.table.accessibilityLabel() == "「\(longName)」、Dock の表示順" &&
           preview.alert.buttons.map(\.title) == ["このレイアウトに切り替える", "完了"] &&
           preview.alert.informativeText.contains("1 件"), "Japanese Preview localizes its accessibility label and missing count")
    let labels = preview.rows.compactMap { row -> String? in
        if case .item(let item) = row { return item.label }
        return nil
    }
    expect(labels.contains("Mail") && labels.contains("スペーサー") && labels.contains("小さいスペーサー"),
           "Japanese Preview localizes generated spacer labels and keeps app names")
    snapshot(preview.alert, "ja-preview-long")
    return false
}
click(["レイアウトを管理", longName, "プレビュー…"], in: languageApp)
let groupRows = item(["レイアウトを管理", longName, "グループに移動"], in: languageApp)?.submenu?.items ?? []
expect(groupRows.filter { $0.title == "グループなし" }.count == 2 &&
       groupRows.filter { $0.state == .on }.map { ($0.representedObject as? GroupMove)?.group } == [groupName] &&
       groupRows.filter { ($0.representedObject as? GroupMove)?.group == nil }.count == 1,
       "Move to Group preserves group identity even when a saved group matches the Ungrouped label")
let (backupAlert, backupPopup) = Dialogs.backupChooser(someBackups) {
    layouts.summary(of: $0, fallbackLabel: L10n.previewLabel)
}
expect(backupAlert.buttons.map(\.title) == ["復元", "キャンセル"] &&
       backupPopup.accessibilityLabel() == "以前の Dock、新しい順" &&
       backupPopup.itemTitles == Backup.titles(for: someBackups, locale: Locale(identifier: "ja")) &&
       backupPopup.itemTitles != Backup.titles(for: someBackups, locale: Locale(identifier: "en")) &&
       backupPopup.selectedItem?.representedObject as? Backup == someBackups.first,
       "Japanese Restore formats dates and retains backup identity")
expect((backupAlert.accessoryView as? BackupChooser)?.summary.stringValue.hasPrefix("アプリ 1 個：") == true,
       "and describes the chosen Dock")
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
click(["設定", "言語", "English"], in: macA)
expect(item(["Cloud Sync", "Sync Complete"], in: macA) != nil, "existing status follows a language change")
click(["Settings", "Language", "日本語"], in: macA)
let conflict = L10n.describe(SyncError.conflicts([.edited("Layout-A", copy: "Layout-A-copy")]))
expect(conflict.contains("「レイアウトを管理」→「Layout-A」→「名前を変更…」") && conflict.contains("Layout-A-copy") &&
       conflict.contains("「クラウド同期」→「GitHub から復元」→「Layout-A」"), "Japanese conflicts keep the layout names and the exact menu path")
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
expect(english["layout.example"].map(LayoutStore.isValidName) == true && japanese["layout.example"].map(LayoutStore.isValidName) == true,
       "the example name in the save dialog is one the app accepts")
let japaneseDialogs = [
    ("ja-welcome", Welcome.firstLaunch()), ("ja-temporary-location", Welcome.temporaryLocation()),
    ("ja-sync-disconnect", Dialogs.destructiveConfirmation(
        L10n.text("sync.disconnectTitle"), body: L10n.text("sync.disconnectBody"), button: L10n.text("button.disconnect"))),
    ("ja-sync-no-gh", Dialogs.choice(
        L10n.text("sync.configureError"), body: L10n.describe(SyncError.noGitHubCLI),
        buttons: [L10n.text("sync.getCLI"), L10n.text("sync.copyCommand")])),
    ("ja-report", Dialogs.confirmation(
        L10n.text("help.reportTitle"), body: L10n.text("help.reportBody", languageApp.diagnostics()), button: L10n.text("help.reportButton"))),
]
for (name, alert) in japaneseDialogs {
    expect(alert.buttons.filter { $0.keyEquivalent == "\u{1b}" }.count == 1, "\(name) closes with Escape")
    snapshot(alert, name)
}
let japaneseUpdate = makeUpdateApp(releaseFixture(newVersion), download: Data(repeating: 0x41, count: diskImage.count))
japaneseUpdate.choose = { title, message, buttons in
    expect(title == "RubberDock 0.10.0 が利用できます" && buttons == ["アップデートをダウンロード…", "新機能を見る"] &&
           message.contains("インストール済みバージョン：0.3.1") && message.contains("最新の安定版：0.10.0"),
           "Japanese update displays both exact version identifiers before download")
    snapshot(Dialogs.choice(title, body: message, buttons: buttons), "ja-update-offer")
    return 0
}
japaneseUpdate.inform = { title, body in
    expect(title == "アップデートをダウンロードできませんでした" && body.contains("SHA-256"),
           "Japanese update reports a checksum failure with the verification language intact")
    snapshot(Dialogs.makeAlert(title, body: body), "ja-update-checksum")
}
click(["ヘルプ", "アップデートを確認…"], in: japaneseUpdate, wait: false)
expect(item(["ヘルプ", "アップデートを確認中…"], in: japaneseUpdate)?.isEnabled == false, "Japanese update exposes disabled progress")
waitFor { japaneseUpdate.updateProgress != nil }

L10n.current = L10n(defaults: languageDefaults, resources: resources, preferences: { ["fr-FR", "ja-JP"] })
click(["設定", "言語", "English"], in: languageApp)
expect(item(["Settings", "Language", "English"], in: languageApp)?.state == .on && L10n.current.language == "en",
       "English override wins even when Japanese is the first supported system language")
expect(try relaunchSelection() == "en:en", "the explicit English preference persists against a Japanese system")
click(["Settings", "Language", "System Default"], in: languageApp)
expect(item(["設定", "言語", "システムのデフォルト"], in: languageApp)?.state == .on &&
       languageDefaults.object(forKey: L10n.preferenceKey) == nil,
       "System Default removes the app override and negotiates Japanese")
expect(try relaunchSelection() == "system:ja", "implicit system selection survives relaunch")
L10n.current = L10n(defaults: languageDefaults, resources: resources, preferences: { ["fr-FR"] })
expect(item(["Settings", "Language", "System Default"], in: languageApp)?.state == .on, "an unsupported system uses English")
languageDefaults.set("invalid", forKey: L10n.preferenceKey)
expect(item(["Settings", "Language", "System Default"], in: languageApp)?.state == .on && L10n.current.selection == .system,
       "an invalid stored preference behaves like System Default")
([languageSuite] + scratchSuites).forEach { languageDefaults.removePersistentDomain(forName: $0) }

try? FileManager.default.removeItem(at: folder)
exit(failed ? 1 : 0)
