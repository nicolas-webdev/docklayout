// Drives the menu bar app's own menu and dialog against an in-memory Dock and
// a temporary folder. Run with scripts/check-app.sh. Nothing here reads or
// changes the real Dock, login items, or saved layouts, and no window opens.
import AppKit
import DockLayoutCore

final class MemoryDock: DockBackend {
    var layout: Layout
    var applied = 0
    init(_ app: String) { layout = Self.layout(app) }
    static func layout(_ app: String) -> Layout {
        ["persistent-apps": [["tile-data": ["file-label": app]]], "persistent-others": [Any]()]
    }
    func readLayout() throws -> Layout { layout }
    func apply(_ layout: Layout) throws { self.layout = layout; applied += 1 }
    func restart() throws {}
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

func item(_ title: String) -> NSMenuItem? {
    delegate.menuWillOpen(menu)
    return menu.items.first { $0.title == title }
}

func click(_ title: String) {
    guard let item = item(title), item.isEnabled, let action = item.action else {
        return expect(false, "\(title) can be clicked")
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

try? FileManager.default.removeItem(at: folder)
exit(failed ? 1 : 0)
