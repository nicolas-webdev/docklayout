// Drives the menu bar app's own menu and dialogs against an in-memory Dock and
// a temporary folder. Run with scripts/check-app.sh. Nothing here reads or
// changes the real Dock, login items, or saved layouts, and no window opens.
import AppKit
import DockLayoutCore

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

/// main.swift in the app defines the real one.
enum StatusIcon {
    static func make() -> NSImage { NSImage() }
}

func expect(_ condition: Bool, _ message: String) {
    print("\(condition ? "✔" : "✘") \(message)")
    if !condition { failed = true }
}

var failed = false
let folder = FileManager.default.temporaryDirectory.appendingPathComponent("docklayout-app-\(UUID().uuidString)")
let dock = MemoryDock("Now")
let layouts = DockLayouts(store: LayoutStore(baseDirectory: folder), dock: dock)
NSApplication.shared.setActivationPolicy(.prohibited)

let delegate = AppDelegate(layouts: layouts)
let menu = NSMenu()
menu.autoenablesItems = false
var informed: [String] = []
delegate.inform = { title, _ in informed.append(title) }

func item(_ title: String, in delegate: AppDelegate = delegate) -> NSMenuItem? {
    delegate.menuWillOpen(menu)
    return menu.items.first { $0.title == title }
}

/// `layout` picks from a submenu, such as Rename Layout ▸ Focus.
func click(_ title: String, _ layout: String? = nil, in delegate: AppDelegate = delegate) {
    let parent = item(title, in: delegate)
    let target = layout.map { name in parent?.submenu?.items.first { $0.title == name } } ?? parent
    guard parent?.isEnabled == true, let item = target, item.isEnabled, let action = item.action else {
        return expect(false, "\(title) \(layout ?? "") can be clicked")
    }
    NSApp.sendAction(action, to: item.target, from: item)
    let deadline = Date().addingTimeInterval(5)
    while delegate.busy, Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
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
expect(titles == Backup.titles(for: layouts.backups().suffix(3)) && Set(titles).count == 3, "backups are listed newest first, each distinct")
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
let manager = AppDelegate(layouts: shelf)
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

try? FileManager.default.removeItem(at: folder)
exit(failed ? 1 : 0)
