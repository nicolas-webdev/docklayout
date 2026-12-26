import AppKit
import DockLayoutCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let layouts: DockLayouts
    /// Replaced by scripts/check-app.sh, which has no one to click a dialog.
    var chooseBackup: ([Backup], @escaping (Backup) -> BackupSummary) -> Backup? = {
        Dialogs.chooseBackup($0, describe: $1)
    }
    var inform = Dialogs.inform
    var confirm = Dialogs.confirm
    var confirmDestructive: (String, String, String) -> Bool = Dialogs.confirmDestructive
    var choose: (_ title: String, _ body: String, _ buttons: [String]) -> Int? = Dialogs.choose
    var askName: (NamePrompt) -> String? = { $0.run() }
    /// True to switch to the previewed layout.
    var showPreview: (PreviewAlert) -> Bool = { $0.run() }
    var openUpdate: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    var openURL: (URL) -> Void = { _ = NSWorkspace.shared.open($0) }
    var copyText: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    var terminate: () -> Void = { NSApp.terminate(nil) }
    var dockIsRunning = { SystemDock.isRunning }
    var loginIsEnabled = { LoginItem.isEnabled }
    var loginNeedsApproval: () -> Bool = { LoginItem.needsApproval }
    var isTemporaryLocation: () -> Bool = { Migration.isTemporaryLocation() }
    var defaults: UserDefaults = .standard
    let cloudSync: LayoutSync
    let updater: UpdateClient
    let installedVersion: String
    let syncQueue = DispatchQueue(label: "com.nicolaswebdev.docklayout.sync")
    var syncProgress: String?
    var syncStatus: String?
    var updateProgress: String?
    let layoutRows = LayoutRowCache()
    /// The last thing `signal` said.
    private(set) var lastSignal: String?
    private var signalReset: DispatchWorkItem?
    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    private let dockQueue = DispatchQueue(label: "com.nicolaswebdev.docklayout.dock")
    /// The string key of the line at the top of the menu while busy.
    private var progress = "app.working"
    private(set) var busy = false {
        didSet { statusItem?.button?.appearsDisabled = busy }
    }

    init(layouts: DockLayouts = .system(), github: GitHubTransport = GitHubCLI.menuBar(),
         updater: UpdateClient = UpdateClient(),
         installedVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? DockLayoutVersion.current) {
        self.layouts = layouts
        self.cloudSync = LayoutSync(layouts: layouts, github: github)
        self.updater = updater
        self.installedVersion = installedVersion
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--debug-menu") {
            printDebugMenu()
            NSApp.terminate(nil)
            return
        }
        guard Migration.takeOverFromOtherInstances() else {
            NSApp.terminate(nil)
            return
        }
        MainMenu.install()
        let firstLaunch = Migration.run()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = StatusIcon.make()
        menu.delegate = self
        // We set isEnabled ourselves; NSMenu would otherwise re-enable every item.
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item
        refreshStatusItem()
        layoutRows.warm(layouts)

        // Not DispatchQueue.main: a dialog opened from it holds up the queue until it closes.
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                if self.isTemporaryLocation() {
                    self.warnTemporaryLocation()
                } else if firstLaunch, self.layouts.names().isEmpty {
                    self.showWelcome()
                }
            }
        }
    }

    /// Opening the app again is how people look for it, so show where it is.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if NSApp.modalWindow == nil {
            RunLoop.main.perform {
                MainActor.assumeIsolated { self.statusItem?.button?.performClick(nil) }
            }
        }
        return false
    }

    func refreshStatusItem() {
        statusItem?.button?.setAccessibilityLabel(L10n.text("status.accessibility"))
        statusItem?.button?.toolTip = "RubberDock"
    }

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()
        addNotices(to: menu)

        let library = layouts.store.groupedLayouts()
        let active = busy ? [] : layouts.activeNames()
        // The command may have switched the Dock, so an exact match beats what we remember.
        if !active.isEmpty { rememberLayout(from: active) }
        let remembered = busy || !active.isEmpty ? nil : lastLayout.flatMap { library.names.contains($0) ? $0 : nil }
        if library.isEmpty {
            menu.addItem(disabledItem(L10n.text("layout.empty")))
        } else {
            addSwitchRows(to: menu, library: library, active: active, remembered: remembered)
            menu.addItem(.separator())
        }
        addDockItems(to: menu, library: library, remembered: remembered)

        menu.addItem(.separator())
        menu.addItem(manageMenu(library))
        menu.addItem(cloudMenu())
        menu.addItem(.separator())
        menu.addItem(settingsMenu())
        menu.addItem(helpMenu())
        menu.addItem(menuItem(L10n.text("app.quit"), #selector(quit), key: "q"))
    }

    /// What needs attention first. Usually nothing.
    private func addNotices(to menu: NSMenu) {
        if isTemporaryLocation() {
            menu.addItem(menuItem(L10n.text("app.moveMenu"), #selector(moveToApplications)))
        }
        if busy {
            menu.addItem(disabledItem(L10n.text(progress)))
        } else if !dockIsRunning() {
            menu.addItem(menuItem(L10n.text("dock.restartMenu"), #selector(restartDock)))
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
    }

    private func addDockItems(to menu: NSMenu, library: GroupedLayouts, remembered: String?) {
        if let remembered {
            let update = menuItem(L10n.text("layout.updateMenu", remembered), #selector(updateLayout(_:)))
            update.representedObject = remembered
            menu.addItem(update)
        }
        let save = menuItem(L10n.text("layout.saveMenu"), #selector(saveLayout), key: "s")
        save.isEnabled = !busy
        menu.addItem(save)

        let hasBackups = !layouts.backups().isEmpty
        if library.isEmpty, !hasBackups { return }
        let undo = menuItem(L10n.text("backup.undoMenu"), #selector(undoSwitch), key: "z")
        undo.isEnabled = !busy && hasBackups
        menu.addItem(undo)
        let restore = menuItem(L10n.text("backup.restoreMenu"), #selector(restoreBackup))
        restore.isEnabled = undo.isEnabled
        menu.addItem(restore)
    }

    func menuItem(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    func submenu(_ title: String, enabled: Bool = true, items: (NSMenu) -> Void) -> NSMenuItem {
        let parent = disabledItem(title)
        let submenu = NSMenu(title: title)
        submenu.autoenablesItems = false
        items(submenu)
        parent.submenu = submenu
        parent.isEnabled = enabled
        return parent
    }

    func addItems(to menu: NSMenu, names: [String], action: Selector, enabled: Bool, active: [String] = []) {
        for name in names {
            let item = menuItem(name, action)
            item.representedObject = name
            item.state = active.contains(name) ? .on : .off
            item.isEnabled = enabled
            menu.addItem(item)
        }
    }

    func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    @objc private func quit() {
        terminate()
    }

    /// Runs a change that takes the Dock lock off the main thread, one at a time, and reports
    /// back on the main thread: an alert for an error, a short signal for success.
    /// `progress` is the string key the menu shows meanwhile. `unchanged` is an alert for
    /// when the Dock already had the requested layout, since nothing visible happens then.
    /// `finished` runs after any success, before `done` is shown.
    func inBackground(
        _ title: @autoclosure @escaping () -> String,
        unchanged: @autoclosure @escaping () -> String? = nil,
        progress: String = "app.working",
        done: @autoclosure @escaping () -> String? = nil,
        finished: @escaping (SwitchResult) -> Void = { _ in },
        _ work: @escaping (DockLayouts) throws -> SwitchResult
    ) {
        guard !busy else { return }
        self.progress = progress
        busy = true
        let layouts = self.layouts
        dockQueue.async {
            let result = Result { try work(layouts) }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .failure(let error):
                    self.inform(title(), L10n.describe(error))
                case .success(let outcome):
                    finished(outcome)
                    if outcome == .alreadyCurrent, let unchanged = unchanged() {
                        self.inform(unchanged, L10n.text("app.unchanged"))
                    } else if let done = done() {
                        self.signal(done)
                    }
                }
            }
        }
    }

    /// Says that something worked without asking for a click: a checkmark in the
    /// menu bar for a moment, and an announcement for VoiceOver.
    func signal(_ text: String) {
        lastSignal = text
        signalReset?.cancel()
        let reset = DispatchWorkItem { [weak self] in
            self?.statusItem?.button?.image = StatusIcon.make()
        }
        signalReset = reset
        statusItem?.button?.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: reset)
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    private func printDebugMenu() {
        let active = layouts.activeNames()
        let names = layouts.names()
        if names.isEmpty {
            print("(none)")
        }
        for name in names {
            print(active.contains(name) ? "* \(name)" : "  \(name)")
        }
    }
}
