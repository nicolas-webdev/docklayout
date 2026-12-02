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
        item.button?.setAccessibilityLabel("Dock Layout")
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
            menu.addItem(disabledItem("Switching the Dock…"))
            menu.addItem(.separator())
        } else if !dockIsRunning() {
            menu.addItem(menuItem("The Dock isn't running. Restart It", #selector(restartDock)))
            menu.addItem(.separator())
        }
        let library = layouts.store.groupedLayouts()
        // Mid-switch the Dock is restarting; no check mark beats a wrong one.
        let active = busy ? [] : layouts.activeNames()

        if library.isEmpty {
            menu.addItem(disabledItem("No layouts yet"))
        } else if library.groups.isEmpty {
            addLayoutItems(to: menu, library: library, action: #selector(loadLayout(_:)), enabled: !busy, active: active)
        } else {
            menu.addItem(layoutMenu("Layouts", #selector(loadLayout(_:)), library: library, enabled: !busy, active: active))
        }

        menu.addItem(.separator())
        let save = menuItem("Save Current Dock…", #selector(saveLayout))
        save.isEnabled = !busy
        menu.addItem(save)
        let undo = menuItem("Undo Last Switch", #selector(undoSwitch))
        undo.isEnabled = !busy && !layouts.backups().isEmpty
        menu.addItem(undo)
        let restore = menuItem("Restore Previous Dock…", #selector(restoreBackup))
        restore.isEnabled = undo.isEnabled
        menu.addItem(restore)

        // These change or read saved layouts, never the Dock. A preview only
        // reads, so it stays available while a switch runs.
        menu.addItem(.separator())
        menu.addItem(layoutMenu("Preview Layout", #selector(previewLayout(_:)), library: library, enabled: true))
        menu.addItem(layoutMenu("Duplicate Layout", #selector(duplicateLayout(_:)), library: library, enabled: !busy))
        menu.addItem(layoutMenu("Rename Layout", #selector(renameLayout(_:)), library: library, enabled: !busy))
        menu.addItem(layoutMenu("Delete Layout", #selector(deleteLayout(_:)), library: library, enabled: !busy))
        menu.addItem(groupsMenu(library))

        menu.addItem(.separator())
        menu.addItem(cloudMenu())
        if let updateProgress {
            menu.addItem(disabledItem(updateProgress))
        } else {
            menu.addItem(menuItem("Check for Updates…", #selector(checkForUpdates)))
        }
        menu.addItem(.separator())
        menu.addItem(menuItem("Open Layouts Folder", #selector(openLayoutsFolder)))
        let cli = menuItem("Install Command Line Tool…", #selector(installCommandLineTool))
        cli.state = CommandLineTool.isInstalled ? .on : .off
        menu.addItem(cli)
        let login = menuItem("Start at Login", #selector(toggleLogin))
        login.state = loginIsEnabled() ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        menu.addItem(menuItem("Quit Dock Layout", #selector(quit), key: "q"))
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
            menu.addItem(submenu("Ungrouped", enabled: enabled) {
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

    @objc private func loadLayout(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        inBackground("Couldn't switch to \(name)", unchanged: "The Dock already matches \(name)") { try $0.load(name) }
    }

    @objc private func saveLayout() {
        guard !busy, let typed = askName(NamePrompt(
            "Save Dock layout", body: "Name this Dock. Use letters, numbers, dots, underscores, or hyphens.", button: "Save",
            // A name in use is fine here: the next question offers to replace it.
            problem: { NamePrompt.explain(LayoutStore.isValidName($0) ? nil : .invalidName($0)) }
        )) else { return }
        // "work" and "Work" are the same file on a normal macOS disk, so offer
        // to replace the existing layout under its own spelling.
        var name = typed
        if let existing = layouts.store.existingName(matching: typed) {
            guard confirm(
                "Replace \(existing)?", "This overwrites the saved Dock named \(existing).", "Replace"
            ) else { return }
            name = existing
        }
        inBackground("Couldn't save \(name)") {
            try $0.save(name)
            return .switched
        }
    }

    @objc private func restartDock() {
        inBackground("Couldn't restart the Dock") {
            try $0.restartDock()
            return .switched
        }
    }

    @objc private func undoSwitch() {
        inBackground("Couldn't undo") {
            try $0.undo()
            return .switched
        }
    }

    @objc private func restoreBackup() {
        guard !busy, let backup = chooseBackup(layouts.backups()) else { return }
        inBackground("Couldn't restore that Dock", unchanged: "The Dock already matches that backup") {
            try $0.restore(backup)
        }
    }

    @objc private func previewLayout(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        do {
            showPreview(PreviewAlert(name: name, preview: try layouts.preview(name)))
        } catch {
            inform("Couldn't preview \(name)", error.localizedDescription)
        }
    }

    @objc private func duplicateLayout(_ sender: NSMenuItem) {
        guard !busy, let name = sender.representedObject as? String else { return }
        let store = layouts.store
        guard let copy = askName(NamePrompt(
            "Duplicate \(name)", body: "Name the copy. Your Dock doesn't change.", button: "Duplicate",
            suggestion: store.suggestedCopyName(of: name),
            problem: { NamePrompt.explain(store.problem(withNewName: $0)) }
        )) else { return }
        inBackground("Couldn't duplicate \(name)") {
            try $0.duplicate(name, as: copy)
            return .switched
        }
    }

    @objc private func renameLayout(_ sender: NSMenuItem) {
        guard !busy, let name = sender.representedObject as? String else { return }
        let store = layouts.store
        guard let newName = askName(NamePrompt(
            "Rename \(name)", body: "Choose a new name. Your Dock doesn't change.", button: "Rename",
            suggestion: name, current: name,
            problem: { NamePrompt.explain(store.problem(withNewName: $0, renaming: name)) }
        )) else { return }
        inBackground("Couldn't rename \(name)") {
            try $0.rename(name, to: newName)
            return .switched
        }
    }

    @objc private func deleteLayout(_ sender: NSMenuItem) {
        guard !busy, let name = sender.representedObject as? String,
              confirm("Delete \(name)?", "The saved Dock named \(name) will be removed.", "Delete")
        else { return }
        inBackground("Couldn't delete \(name)") {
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
            Dialogs.inform(
                "Command line tool installed",
                body: "\(link.path) now points to this app.\n\n"
                    + "If your shell can't find docklayout, add this to ~/.zshrc:\n"
                    + "export PATH=\"$HOME/.local/bin:$PATH\""
            )
        } catch {
            Dialogs.inform("Couldn't install the command line tool", body: error.localizedDescription)
        }
    }

    @objc private func toggleLogin() {
        attempt("Couldn't change Start at Login") { try LoginItem.setEnabled(!LoginItem.isEnabled) }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    /// Runs a change that takes the Dock lock off the main thread, one at a time, and reports
    /// any error back on the main thread. `unchanged` is shown when the Dock
    /// already had the requested layout, since nothing visible happens then.
    func inBackground(
        _ title: String, unchanged: String? = nil, _ work: @escaping (DockLayouts) throws -> SwitchResult
    ) {
        guard !busy else { return }
        busy = true
        let layouts = self.layouts
        dockQueue.async {
            let result = Result { try work(layouts) }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .failure(let error): self.inform(title, error.localizedDescription)
                case .success(.alreadyCurrent): self.inform(unchanged ?? title, "Nothing was changed.")
                case .success(.switched): break
                }
            }
        }
    }

    private func attempt(_ title: String, _ body: () throws -> Void) {
        do {
            try body()
        } catch {
            Dialogs.inform(title, body: error.localizedDescription)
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
