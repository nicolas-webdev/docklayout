import AppKit
import DockLayoutCore
import ServiceManagement

enum Dialogs {
    /// Replaced by scripts/check-app.sh, which has no one to click a dialog.
    static var run: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }

    static func confirm(_ title: String, body: String, button: String) -> Bool {
        run(confirmation(title, body: body, button: button)) == .alertFirstButtonReturn
    }

    static func confirmation(_ title: String, body: String, button: String) -> NSAlert {
        let alert = makeAlert(title, body: body)
        alert.addButton(withTitle: button)
        addCancel(to: alert)
        return alert
    }

    static func confirmDestructive(_ title: String, _ body: String, _ button: String) -> Bool {
        run(destructiveConfirmation(title, body: body, button: button)) == .alertFirstButtonReturn
    }

    static func destructiveConfirmation(_ title: String, body: String, button: String) -> NSAlert {
        let alert = confirmation(title, body: body, button: button)
        alert.buttons[0].hasDestructiveAction = true
        // The first button answers Return unless told otherwise.
        alert.buttons[0].keyEquivalent = ""
        return alert
    }

    /// The index of the clicked button. Nil for the Cancel button added after them.
    static func choose(_ title: String, _ body: String, _ buttons: [String]) -> Int? {
        let clicked = run(choice(title, body: body, buttons: buttons)).rawValue
            - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return buttons.indices.contains(clicked) ? clicked : nil
    }

    static func choice(_ title: String, body: String, buttons: [String]) -> NSAlert {
        let alert = makeAlert(title, body: body)
        for button in buttons { alert.addButton(withTitle: button) }
        addCancel(to: alert)
        return alert
    }

    static func inform(_ title: String, body: String) {
        let alert = makeAlert(title, body: body.trimmingCharacters(in: .whitespacesAndNewlines))
        alert.addButton(withTitle: L10n.text("button.ok"))
        _ = run(alert)
    }

    static func addCancel(to alert: NSAlert) {
        alert.addButton(withTitle: L10n.text("button.cancel")).keyEquivalent = "\u{1b}"
    }

    static func makeAlert(_ title: String, body: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = body
        alert.window.level = .floating
        // The copy in Applications asks this one to quit, which an open alert would refuse.
        alert.window.preventsApplicationTerminationWhenModal = false
        // A menu bar app isn't frontmost; bring the alert forward.
        NSApp.activate(ignoringOtherApps: true)
        return alert
    }
}

/// Key equivalents reach a text field through the main menu, so without an Edit
/// menu ⌘V does nothing in a name field. A menu bar app never shows this menu.
enum MainMenu {
    static func install() {
        NSApp.mainMenu = make()
    }

    static func make() -> NSMenu {
        let edit = NSMenu(title: L10n.text("edit.menu"))
        edit.addItem(withTitle: L10n.text("edit.undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L10n.text("edit.redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: L10n.text("edit.cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L10n.text("edit.copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L10n.text("edit.paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L10n.text("edit.selectAll"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let menu = NSMenu()
        let item = NSMenuItem(title: edit.title, action: nil, keyEquivalent: "")
        item.submenu = edit
        menu.addItem(item)
        return menu
    }
}

enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Registered, but switched off in System Settings.
    static var needsApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static func openSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
            if needsApproval { openSettings() }
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

/// Symlinks `~/.local/bin/docklayout` to the CLI inside this app bundle,
/// so the terminal command updates whenever the app does.
enum CommandLineTool {
    static let pathLine = #"export PATH="$HOME/.local/bin:$PATH""#

    static var bundled: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/docklayout")
    }

    static var link: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/docklayout")
    }

    static var isInstalled: Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == bundled.path
    }

    /// Removes the link only while it points at this app: any other file there
    /// belongs to someone else.
    static func removeLink() throws {
        guard isInstalled else { return }
        try FileManager.default.removeItem(at: link)
    }

    /// Follow a managed application link after a move, including the old
    /// Applications name after a Finder upgrade.
    static func followThisCopy() {
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path),
              target != bundled.path, ownsLink(to: target)
        else { return }
        _ = try? install()
    }

    private static func ownsLink(to target: String) -> Bool {
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser
        let resolved = URL(fileURLWithPath: target, relativeTo: link.deletingLastPathComponent()).standardizedFileURL
        if resolved == home.appendingPathComponent("Library/Application Support/docklayout/docklayout") {
            return true
        }
        let helperPath = "/Contents/Helpers/docklayout"
        guard resolved.path.hasSuffix(helperPath) else { return false }
        let app = URL(fileURLWithPath: String(resolved.path.dropLast(helperPath.count)), isDirectory: true)
        if let id = Bundle.main.bundleIdentifier, Bundle(url: app)?.bundleIdentifier == id { return true }
        let knownDirectory = ["/Applications", home.appendingPathComponent("Applications").path]
            .contains(app.deletingLastPathComponent().path)
        let knownName = ["RubberDock.app", "Dock Layout.app"].contains(app.lastPathComponent)
        return knownDirectory && knownName && !manager.fileExists(atPath: app.path) &&
            (try? manager.destinationOfSymbolicLink(atPath: app.path)) == nil
    }

    @discardableResult
    static func install() throws -> URL {
        let manager = FileManager.default
        guard manager.isExecutableFile(atPath: bundled.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: bundled.path])
        }
        try manager.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let target = try? manager.destinationOfSymbolicLink(atPath: link.path) {
            if target == bundled.path { return link }
            guard ownsLink(to: target) else {
                throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: link.path])
            }
            let replacement = link.deletingLastPathComponent().appendingPathComponent(".docklayout-" + UUID().uuidString)
            try manager.createSymbolicLink(at: replacement, withDestinationURL: bundled)
            defer { try? manager.removeItem(at: replacement) }
            guard rename(replacement.path, link.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } else {
            try manager.createSymbolicLink(at: link, withDestinationURL: bundled)
        }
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

    static func isTemporaryLocation() -> Bool {
        let app = Bundle.main.bundleURL
        let volume = try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey])
        return isTemporary(path: app.path, readOnlyVolume: volume?.volumeIsReadOnly ?? false)
    }

    /// Gatekeeper's temporary copy, or a mounted disk image. An external disk
    /// can be written to, and is a fine place to keep the app.
    static func isTemporary(path: String, readOnlyVolume: Bool) -> Bool {
        path.contains("/AppTranslocation/") || (path.hasPrefix("/Volumes/") && readOnlyVolume)
    }

    /// Returns true on the first launch of a new installation.
    @discardableResult
    static func run() -> Bool {
        // Opened straight from the DMG or a quarantined download: Gatekeeper runs a
        // temporary copy. Wait until the app runs from where it will stay.
        let path = Bundle.main.bundlePath
        if path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/") {
            return false
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let agent = home.appendingPathComponent("Library/LaunchAgents/\(legacyLabel).plist")
        let defaults = UserDefaults.standard
        let firstLaunch = !defaults.bool(forKey: "launchedBefore")
        defaults.set(true, forKey: "launchedBefore")

        let manager = FileManager.default
        let hadLegacyAgent = manager.fileExists(atPath: agent.path)
        let legacySupport = home.appendingPathComponent("Library/Application Support/docklayout")
        if hadLegacyAgent {
            try? manager.removeItem(at: agent)
        }
        if hadLegacyAgent, (try? manager.destinationOfSymbolicLink(atPath: legacySupport.path)) == nil {
            let command = legacySupport.appendingPathComponent("docklayout")
            let oldApp = legacySupport.appendingPathComponent("DockLayout.app")
            if Bundle(url: oldApp)?.bundleIdentifier == legacyLabel,
               (try? manager.destinationOfSymbolicLink(atPath: oldApp.path)) == nil {
                try? manager.removeItem(at: oldApp)
            }
            if (try? manager.destinationOfSymbolicLink(atPath: command.path)) == nil,
               (try? String(contentsOf: command, encoding: .utf8))?.contains(#""""Save and load macOS Dock layouts."#) == true {
                try? manager.removeItem(at: command)
            }
            if (try? manager.contentsOfDirectory(atPath: legacySupport.path))?.isEmpty == true {
                try? manager.removeItem(at: legacySupport)
            }
        }

        CommandLineTool.followThisCopy()

        if firstLaunch || hadLegacyAgent, !LoginItem.isEnabled {
            try? LoginItem.setEnabled(true)
        }
        return firstLaunch && !hadLegacyAgent
    }
}

enum StatusIcon {
    /// Three tiles above an open shelf, tinted by AppKit as a template image.
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            StatusIcon.draw(.black)
            return true
        }
        image.isTemplate = true
        return image
    }

    /// The same picture, large enough in a dialog to know it again in the menu bar.
    static func enlarged(to size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { bounds in
            let scale = NSAffineTransform()
            scale.scale(by: bounds.width / StatusIcon.side)
            scale.concat()
            StatusIcon.draw(.labelColor)
            return true
        }
    }

    private static let side: CGFloat = 18

    private static func draw(_ color: NSColor) {
        color.set()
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
    }
}
