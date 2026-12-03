import AppKit
import DockLayoutCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let layouts: DockLayouts
    /// Replaced by scripts/check-app.sh, which has no one to click a dialog.
    var chooseBackup = Dialogs.chooseBackup
    var inform = Dialogs.inform
    var confirm = Dialogs.confirm
    var askName: (NamePrompt) -> String? = { $0.run() }
    var showPreview: (PreviewAlert) -> Void = { $0.run() }
    var chooseGroup = Dialogs.chooseGroup
    var openUpdate: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    var dockIsRunning = { SystemDock.isRunning }
    var loginIsEnabled = { LoginItem.isEnabled }
    let cloudSync: LayoutSync
    let updater: UpdateClient
    let installedVersion: String
    let syncQueue = DispatchQueue(label: "com.nicolaswebdev.docklayout.sync")
    var syncProgress: String?
    var syncStatus: String?
    var updateProgress: String?
    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    /// Switching restarts the Dock and waits for it, which can take seconds,
    /// so it runs here instead of freezing the menu bar.
    private let dockQueue = DispatchQueue(label: "com.nicolaswebdev.docklayout.dock")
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
        Migration.run()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = StatusIcon.make()
        item.button?.setAccessibilityLabel(L10n.text("status.accessibility"))
        menu.delegate = self
        // We set isEnabled ourselves; NSMenu would otherwise re-enable every item.
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item
    }

    // MARK: Menu

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()
        if busy {
            menu.addItem(disabledItem(L10n.text("dock.switching")))
            menu.addItem(.separator())
        } else if !dockIsRunning() {
            menu.addItem(menuItem(L10n.text("dock.restartMenu"), #selector(restartDock)))
            menu.addItem(.separator())
        }
        let library = layouts.store.groupedLayouts()
        // Mid-switch the Dock is restarting; no check mark beats a wrong one.
        let active = busy ? [] : layouts.activeNames()

        if library.isEmpty {
            menu.addItem(disabledItem(L10n.text("layout.empty")))
        } else if library.groups.isEmpty {
            addLayoutItems(to: menu, library: library, action: #selector(loadLayout(_:)), enabled: !busy, active: active)
        } else {
            menu.addItem(layoutMenu(L10n.text("layout.menu"), #selector(loadLayout(_:)), library: library, enabled: !busy, active: active))
        }

        menu.addItem(.separator())
        let save = menuItem(L10n.text("layout.saveMenu"), #selector(saveLayout))
        save.isEnabled = !busy
        menu.addItem(save)
        let undo = menuItem(L10n.text("backup.undoMenu"), #selector(undoSwitch))
        undo.isEnabled = !busy && !layouts.backups().isEmpty
        menu.addItem(undo)
        let restore = menuItem(L10n.text("backup.restoreMenu"), #selector(restoreBackup))
        restore.isEnabled = undo.isEnabled
        menu.addItem(restore)

        // These change or read saved layouts, never the Dock. A preview only
        // reads, so it stays available while a switch runs.
        menu.addItem(.separator())
        menu.addItem(layoutMenu(L10n.text("layout.previewMenu"), #selector(previewLayout(_:)), library: library, enabled: true))
        menu.addItem(layoutMenu(L10n.text("layout.duplicateMenu"), #selector(duplicateLayout(_:)), library: library, enabled: !busy))
        menu.addItem(layoutMenu(L10n.text("layout.renameMenu"), #selector(renameLayout(_:)), library: library, enabled: !busy))
        menu.addItem(layoutMenu(L10n.text("layout.deleteMenu"), #selector(deleteLayout(_:)), library: library, enabled: !busy))
        menu.addItem(groupsMenu(library))

        menu.addItem(.separator())
        menu.addItem(cloudMenu())
        if let updateProgress {
            menu.addItem(disabledItem(L10n.text(updateProgress)))
        } else {
            menu.addItem(menuItem(L10n.text("update.checkMenu"), #selector(checkForUpdates)))
        }
        menu.addItem(.separator())
        menu.addItem(menuItem(L10n.text("layout.openFolder"), #selector(openLayoutsFolder)))
        let cli = menuItem(L10n.text("cli.installMenu"), #selector(installCommandLineTool))
        cli.state = CommandLineTool.isInstalled ? .on : .off
        menu.addItem(cli)
        let login = menuItem(L10n.text("login.menu"), #selector(toggleLogin))
        login.state = loginIsEnabled() ? .on : .off
        menu.addItem(login)
        menu.addItem(submenu(L10n.text("language.menu")) { languages in
            for language in AppLanguage.allCases {
                let item = menuItem(language.title, #selector(selectLanguage(_:)))
                item.representedObject = language.rawValue
                item.state = L10n.current.selection == language ? .on : .off
                languages.addItem(item)
            }
        })

        menu.addItem(.separator())
        menu.addItem(menuItem(L10n.text("app.quit"), #selector(quit), key: "q"))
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

    func layoutMenu(_ title: String, _ action: Selector, library: GroupedLayouts, enabled: Bool,
                    active: [String] = []) -> NSMenuItem {
        submenu(title, enabled: enabled && !library.isEmpty) {
            addLayoutItems(to: $0, library: library, action: action, enabled: enabled, active: active)
        }
    }

    private func addLayoutItems(to menu: NSMenu, library: GroupedLayouts, action: Selector, enabled: Bool,
                                active: [String]) {
        for group in library.groups where !group.layouts.isEmpty {
            menu.addItem(submenu(group.name, enabled: enabled) {
                addItems(to: $0, names: group.layouts, action: action, enabled: enabled, active: active)
            })
        }
        guard !library.ungrouped.isEmpty else { return }
        if !library.groups.isEmpty || library.ungrouped.count > 8 {
            menu.addItem(submenu(L10n.text("group.ungrouped"), enabled: enabled) {
                addItems(to: $0, names: library.ungrouped, action: action, enabled: enabled, active: active)
            })
        } else {
            addItems(to: menu, names: library.ungrouped, action: action, enabled: enabled, active: active)
        }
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

    // MARK: Actions

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let language = AppLanguage(rawValue: value) else { return }
        L10n.current.selection = language
        statusItem?.button?.setAccessibilityLabel(L10n.text("status.accessibility"))
        // AppKit closes the menu after the click and rebuilds it on the next opening.
    }

    @objc private func loadLayout(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        inBackground(L10n.text("dock.switchError", name), unchanged: L10n.text("dock.alreadyLayout", name)) { try $0.load(name) }
    }

    @objc private func saveLayout() {
        guard !busy, let typed = askName(NamePrompt(
            L10n.text("layout.saveTitle"), body: L10n.text("layout.saveBody"), button: L10n.text("button.save"),
            // A name in use is fine here: the next question offers to replace it.
            problem: { NamePrompt.explain(LayoutStore.isValidName($0) ? nil : .invalidName($0)) }
        )) else { return }
        // "work" and "Work" are the same file on a normal macOS disk, so offer
        // to replace the existing layout under its own spelling.
        var name = typed
        if let existing = layouts.store.existingName(matching: typed) {
            guard confirm(
                L10n.text("layout.replaceTitle", existing), L10n.text("layout.replaceBody", existing), L10n.text("button.replace")
            ) else { return }
            name = existing
        }
        inBackground(L10n.text("layout.saveError", name)) {
            try $0.save(name)
            return .switched
        }
    }

    @objc private func restartDock() {
        inBackground(L10n.text("dock.restartError")) {
            try $0.restartDock()
            return .switched
        }
    }

    @objc private func undoSwitch() {
        inBackground(L10n.text("backup.undoError")) {
            try $0.undo()
            return .switched
        }
    }

    @objc private func restoreBackup() {
        guard !busy, let backup = chooseBackup(layouts.backups()) else { return }
        inBackground(L10n.text("backup.restoreError"), unchanged: L10n.text("backup.already")) {
            try $0.restore(backup)
        }
    }

    @objc private func previewLayout(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        do {
            showPreview(PreviewAlert(name: name, preview: try layouts.preview(name, fallbackLabel: L10n.previewLabel)))
        } catch {
            inform(L10n.text("preview.error", name), L10n.describe(error))
        }
    }

    @objc private func duplicateLayout(_ sender: NSMenuItem) {
        guard !busy, let name = sender.representedObject as? String else { return }
        let store = layouts.store
        guard let copy = askName(NamePrompt(
            L10n.text("layout.duplicateTitle", name), body: L10n.text("layout.duplicateBody"), button: L10n.text("button.duplicate"),
            suggestion: store.suggestedCopyName(of: name),
            problem: { NamePrompt.explain(store.problem(withNewName: $0)) }
        )) else { return }
        inBackground(L10n.text("layout.duplicateError", name)) {
            try $0.duplicate(name, as: copy)
            return .switched
        }
    }

    @objc private func renameLayout(_ sender: NSMenuItem) {
        guard !busy, let name = sender.representedObject as? String else { return }
        let store = layouts.store
        guard let newName = askName(NamePrompt(
            L10n.text("layout.renameTitle", name), body: L10n.text("layout.renameBody"), button: L10n.text("button.rename"),
            suggestion: name, current: name,
            problem: { NamePrompt.explain(store.problem(withNewName: $0, renaming: name)) }
        )) else { return }
        inBackground(L10n.text("layout.renameError", name)) {
            try $0.rename(name, to: newName)
            return .switched
        }
    }

    @objc private func deleteLayout(_ sender: NSMenuItem) {
        guard !busy, let name = sender.representedObject as? String,
              confirm(L10n.text("layout.deleteTitle", name), L10n.text("layout.deleteBody", name), L10n.text("button.delete"))
        else { return }
        inBackground(L10n.text("layout.deleteError", name)) {
            try $0.delete(name)
            return .switched
        }
    }

    @objc private func openLayoutsFolder() {
        let folder = layouts.store.layoutsDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    @objc private func installCommandLineTool() {
        do {
            let link = try CommandLineTool.install()
            inform(L10n.text("cli.installed"), L10n.text("cli.installedBody", link.path))
        } catch {
            inform(L10n.text("cli.installError"), L10n.describe(error))
        }
    }

    @objc private func toggleLogin() {
        attempt(L10n.text("login.error")) { try LoginItem.setEnabled(!LoginItem.isEnabled) }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    /// Runs a change that takes the Dock lock off the main thread, one at a time, and reports
    /// any error back on the main thread. `unchanged` is shown when the Dock
    /// already had the requested layout, since nothing visible happens then.
    func inBackground(
        _ title: @autoclosure @escaping () -> String,
        unchanged: @autoclosure @escaping () -> String? = nil,
        _ work: @escaping (DockLayouts) throws -> SwitchResult
    ) {
        guard !busy else { return }
        busy = true
        let layouts = self.layouts
        dockQueue.async {
            let result = Result { try work(layouts) }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .failure(let error): self.inform(title(), L10n.describe(error))
                case .success(.alreadyCurrent): self.inform(unchanged() ?? title(), L10n.text("app.unchanged"))
                case .success(.switched): break
                }
            }
        }
    }

    private func attempt(_ title: String, _ body: () throws -> Void) {
        do {
            try body()
        } catch {
            inform(title, L10n.describe(error))
        }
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
