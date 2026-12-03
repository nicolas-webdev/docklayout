import AppKit
import DockLayoutCore
import ServiceManagement

enum Dialogs {
    static func chooseGroup(_ name: String, _ groups: GroupedLayouts) -> GroupChoice? {
        let (alert, popup) = groupChooser(name, groups)
        guard alert.runModal() == .alertFirstButtonReturn, popup.indexOfSelectedItem >= 0 else { return nil }
        return GroupChoice(name: popup.selectedItem?.representedObject as? String)
    }

    static func groupChooser(_ name: String, _ groups: GroupedLayouts) -> (NSAlert, NSPopUpButton) {
        let alert = makeAlert(L10n.text("group.moveTitle", name), body: L10n.text("group.localOnly"))
        alert.addButton(withTitle: L10n.text("button.move"))
        addCancel(to: alert)
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 26))
        popup.addItem(withTitle: L10n.text("group.ungrouped"))
        for group in groups.groups {
            popup.menu?.addItem(NSMenuItem(title: group.name, action: nil, keyEquivalent: ""))
            popup.lastItem?.representedObject = group.name
            if group.layouts.contains(name) { popup.select(popup.lastItem) }
        }
        let font = popup.font ?? .systemFont(ofSize: NSFont.systemFontSize)
        let widest = popup.itemTitles.map { $0.size(withAttributes: [.font: font]).width }.max() ?? 0
        popup.setFrameSize(NSSize(width: max(280, min(560, ceil(widest) + 34)), height: popup.frame.height))
        popup.setAccessibilityLabel(L10n.text("group.destination"))
        alert.accessoryView = popup
        alert.window.initialFirstResponder = popup
        return (alert, popup)
    }

    /// Asks which earlier Dock to restore. Nil if the user cancels.
    static func chooseBackup(_ backups: [Backup]) -> Backup? {
        let (alert, popup) = backupChooser(backups)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return popup.selectedItem?.representedObject as? Backup
    }

    static func backupChooser(_ backups: [Backup]) -> (NSAlert, NSPopUpButton) {
        let alert = makeAlert(
            L10n.text("backup.restoreTitle"),
            body: L10n.text("backup.restoreBody")
        )
        alert.addButton(withTitle: L10n.text("button.restore"))
        addCancel(to: alert)
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        for (backup, title) in zip(backups, Backup.titles(for: backups, locale: L10n.current.locale)) {
            popup.addItem(withTitle: title)
            popup.lastItem?.representedObject = backup
        }
        popup.setAccessibilityLabel(L10n.text("backup.accessibility"))
        alert.accessoryView = popup
        alert.window.initialFirstResponder = popup
        return (alert, popup)
    }

    static func confirm(_ title: String, body: String, button: String) -> Bool {
        confirmation(title, body: body, button: button).runModal() == .alertFirstButtonReturn
    }

    static func confirmation(_ title: String, body: String, button: String) -> NSAlert {
        let alert = makeAlert(title, body: body)
        alert.addButton(withTitle: button)
        addCancel(to: alert)
        return alert
    }

    static func inform(_ title: String, body: String) {
        let alert = makeAlert(title, body: body.trimmingCharacters(in: .whitespacesAndNewlines))
        alert.addButton(withTitle: L10n.text("button.ok"))
        alert.runModal()
    }

    static func addCancel(to alert: NSAlert) {
        alert.addButton(withTitle: L10n.text("button.cancel")).keyEquivalent = "\u{1b}"
    }

    static func makeAlert(_ title: String, body: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = body
        alert.window.level = .floating
        // A menu bar app isn't frontmost; bring the alert forward.
        NSApp.activate(ignoringOtherApps: true)
        return alert
    }
}

struct GroupChoice {
    let name: String?
}

enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
            if SMAppService.mainApp.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            }
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

/// Symlinks `~/.local/bin/docklayout` to the CLI inside this app bundle,
/// so the terminal command updates whenever the app does.
enum CommandLineTool {
    static var bundled: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/docklayout")
    }

    static var link: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/docklayout")
    }

    static var isInstalled: Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == bundled.path
    }

    /// If the link points into another copy of Dock Layout (say the build in
    /// dist/ before the app moved to /Applications), point it at this one.
    static func followThisCopy() {
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path),
              target != bundled.path,
              target.hasSuffix(".app/Contents/Helpers/docklayout")
        else { return }
        _ = try? install()
    }

    @discardableResult
    static func install() throws -> URL {
        let manager = FileManager.default
        guard manager.isExecutableFile(atPath: bundled.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: bundled.path])
        }
        try manager.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Replace an older symlink (such as the npx install's), never a real file.
        if (try? manager.destinationOfSymbolicLink(atPath: link.path)) != nil {
            try manager.removeItem(at: link)
        } else if manager.fileExists(atPath: link.path) {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: link.path])
        }
        try manager.createSymbolicLink(at: link, withDestinationURL: bundled)
        return link
    }
}

/// Cleans up after the npx-installed version (0.2 and earlier).
enum Migration {
    private static let legacyLabel = "com.nicolaswebdev.docklayout"

    /// Quits an older copy of the app running from another location.
    /// Returns false if this same app is already running, so this launch should quit.
    static func takeOverFromOtherInstances() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return true }
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != me }
        if others.contains(where: { $0.bundleURL?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL }) {
            return false
        }
        for other in others {
            other.terminate()
        }
        return true
    }

    static func run() {
        // Opened straight from the DMG or a quarantined download: Gatekeeper runs a
        // temporary copy. Wait until the app runs from where it will stay.
        let path = Bundle.main.bundlePath
        if path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/") {
            return
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let agent = home.appendingPathComponent("Library/LaunchAgents/\(legacyLabel).plist")
        let defaults = UserDefaults.standard
        let firstLaunch = !defaults.bool(forKey: "launchedBefore")
        defaults.set(true, forKey: "launchedBefore")

        let hadLegacyAgent = FileManager.default.fileExists(atPath: agent.path)
        if hadLegacyAgent {
            try? FileManager.default.removeItem(at: agent)
            // The old npx install, the Python CLI it shipped, and its PATH link.
            let legacySupport = home.appendingPathComponent("Library/Application Support/docklayout")
            if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: CommandLineTool.link.path),
               target.hasPrefix(legacySupport.path) {
                _ = try? CommandLineTool.install()
            }
            try? FileManager.default.removeItem(at: legacySupport)
        }

        CommandLineTool.followThisCopy()

        // Start at Login was on by default before; keep that for upgrades and fresh installs.
        if firstLaunch || hadLegacyAgent, !LoginItem.isEnabled {
            try? LoginItem.setEnabled(true)
        }
    }
}

enum StatusIcon {
    /// Three tiles above an open shelf, tinted by AppKit as a template image.
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let sideTileRadius: CGFloat = 0.75
            for x: CGFloat in [2, 13] {
                let tile = NSRect(x: x, y: 8, width: 3, height: 4)
                NSBezierPath(roundedRect: tile, xRadius: sideTileRadius, yRadius: sideTileRadius).fill()
            }
            let centerTile = NSRect(x: 7, y: 8, width: 4, height: 5)
            NSBezierPath(roundedRect: centerTile, xRadius: 0.85, yRadius: 0.85).fill()

            let shelf = NSBezierPath()
            shelf.move(to: NSPoint(x: 1.75, y: 7))
            shelf.curve(to: NSPoint(x: 4, y: 5.25),
                        controlPoint1: NSPoint(x: 2.25, y: 6),
                        controlPoint2: NSPoint(x: 2.8, y: 5.25))
            shelf.line(to: NSPoint(x: 14, y: 5.25))
            shelf.curve(to: NSPoint(x: 16.25, y: 7),
                        controlPoint1: NSPoint(x: 15.2, y: 5.25),
                        controlPoint2: NSPoint(x: 15.75, y: 6))
            shelf.lineWidth = 1.5
            shelf.lineCapStyle = .round
            shelf.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
