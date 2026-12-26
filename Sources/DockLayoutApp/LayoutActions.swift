import AppKit
import DockLayoutCore

/// A row under Move to Group. `group` is nil for Ungrouped.
struct GroupMove {
    let layout: String
    let group: String?
}

extension AppDelegate {
    func manageMenu(_ library: GroupedLayouts) -> NSMenuItem {
        submenu(L10n.text("manage.menu")) { menu in
            if !library.isEmpty {
                addLayouts(to: menu, library: library) { manageItem($0, library: library) }
                menu.addItem(.separator())
            }
            menu.addItem(groupsMenu(library))
            menu.addItem(menuItem(L10n.text("layout.openFolder"), #selector(openLayoutsFolder)))
        }
    }

    private func manageItem(_ name: String, library: GroupedLayouts) -> NSMenuItem {
        submenu(name) { menu in
            func add(_ title: String, _ action: Selector, enabled: Bool) {
                let item = menuItem(title, action)
                item.representedObject = name
                item.isEnabled = enabled
                menu.addItem(item)
            }
            add(L10n.text("layout.previewMenu"), #selector(previewLayout(_:)), enabled: true)
            add(L10n.text("layout.renameMenu"), #selector(renameLayout(_:)), enabled: !busy)
            add(L10n.text("layout.duplicateMenu"), #selector(duplicateLayout(_:)), enabled: !busy)
            menu.addItem(moveMenu(name, library: library))
            menu.addItem(.separator())
            add(L10n.text("layout.deleteMenu"), #selector(deleteLayout(_:)), enabled: !busy)
        }
    }

    // MARK: The layout used last

    /// Kept so a rearranged Dock can be saved back in one step.
    var lastLayout: String? {
        get { defaults.string(forKey: "lastLayout") }
        set { defaults.set(newValue, forKey: "lastLayout") }
    }

    /// After Undo or Restore the Dock may be any earlier one. Remembering the old
    /// layout then would offer to overwrite it with something unrelated.
    private func rememberMatchingLayout() {
        rememberLayout(from: layouts.activeNames())
    }

    func rememberLayout(from matches: [String]) {
        if let last = lastLayout, matches.contains(last) { return }
        lastLayout = matches.first
    }

    // MARK: Switching

    @objc func loadLayout(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        switchDock(to: name)
    }

    private func switchDock(to name: String) {
        inBackground(L10n.text("dock.switchError", name), progress: "dock.switching", finished: { result in
            self.lastLayout = name
            self.signal(result == .switched ? L10n.text("dock.switched", name) : L10n.text("dock.alreadyLayout", name))
        }) { try $0.load(name) }
    }

    @objc func undoSwitch() {
        inBackground(L10n.text("backup.undoError"), progress: "dock.switching", done: L10n.text("backup.restored"),
                     finished: { _ in self.rememberMatchingLayout() }) {
            try $0.undo()
            return .switched
        }
    }

    @objc func restoreBackup() {
        let layouts = self.layouts
        guard !busy, let backup = chooseBackup(layouts.backups(), {
            layouts.summary(of: $0, fallbackLabel: L10n.previewLabel)
        }) else { return }
        inBackground(L10n.text("backup.restoreError"), unchanged: L10n.text("backup.already"),
                     progress: "dock.switching", done: L10n.text("backup.restored"),
                     finished: { _ in self.rememberMatchingLayout() }) {
            try $0.restore(backup)
        }
    }

    @objc func restartDock() {
        inBackground(L10n.text("dock.restartError"), done: L10n.text("dock.restarted")) {
            try $0.restartDock()
            return .switched
        }
    }

    // MARK: Saving

    @objc func saveLayout() {
        guard !busy, let typed = askName(NamePrompt(
            L10n.text("layout.saveTitle"), body: L10n.text("layout.saveBody"), button: L10n.text("button.save"),
            problem: { NamePrompt.explain(LayoutStore.isValidName($0) ? nil : .invalidName($0)) }
        )) else { return }
        var name = typed
        if let existing = layouts.store.existingName(matching: typed) {
            guard confirmDestructive(
                L10n.text("layout.replaceTitle", existing), L10n.text("layout.replaceBody"), L10n.text("button.replace")
            ) else { return }
            name = existing
        }
        save(name, failure: L10n.text("layout.saveError", name), done: L10n.text("layout.saved", name))
    }

    @objc func updateLayout(_ sender: NSMenuItem) {
        guard !busy, let name = sender.representedObject as? String else { return }
        let failure = L10n.text("layout.updateError", name)
        let change: LayoutDifference
        do {
            change = LayoutDifference(from: try layouts.preview(name, fallbackLabel: L10n.previewLabel),
                                      to: try layouts.livePreview(fallbackLabel: L10n.previewLabel))
        } catch {
            inform(failure, L10n.describe(error))
            return
        }
        guard confirm(
            L10n.text("layout.updateTitle", name), L10n.updating(change) + "\n\n" + L10n.text("layout.replaceBody"),
            L10n.text("button.update")
        ) else { return }
        save(name, failure: failure, done: L10n.text("layout.updated", name))
    }

    private func save(_ name: String, failure: String, done: String) {
        inBackground(failure, done: done, finished: { _ in self.lastLayout = name }) {
            try $0.save(name)
            return .switched
        }
    }

    // MARK: Managing

    @objc func previewLayout(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        do {
            let preview = try layouts.preview(name, fallbackLabel: L10n.previewLabel)
            if showPreview(previewAlert(name, preview)) { switchDock(to: name) }
        } catch {
            inform(L10n.text("preview.error", name), L10n.describe(error))
        }
    }

    private func previewAlert(_ name: String, _ preview: LayoutPreview) -> PreviewAlert {
        if busy { return PreviewAlert(name: name, preview: preview) }
        if layouts.activeNames().contains(name) {
            return PreviewAlert(name: name, preview: preview, note: L10n.text("preview.active"))
        }
        let live = try? layouts.livePreview(fallbackLabel: L10n.previewLabel)
        return PreviewAlert(
            name: name, preview: preview,
            note: live.map { L10n.switching(LayoutDifference(from: $0, to: preview)) }, canSwitch: true
        )
    }

    @objc func duplicateLayout(_ sender: NSMenuItem) {
        guard !busy, let name = sender.representedObject as? String else { return }
        let store = layouts.store
        guard let copy = askName(NamePrompt(
            L10n.text("layout.duplicateTitle", name), body: L10n.text("layout.duplicateBody"), button: L10n.text("button.duplicate"),
            suggestion: store.suggestedCopyName(of: name),
            problem: { NamePrompt.explain(store.problem(withNewName: $0)) }
        )) else { return }
        inBackground(L10n.text("layout.duplicateError", name), done: L10n.text("layout.saved", copy)) {
            try $0.duplicate(name, as: copy)
            return .switched
        }
    }

    @objc func renameLayout(_ sender: NSMenuItem) {
        guard !busy, let name = sender.representedObject as? String else { return }
        let store = layouts.store
        guard let newName = askName(NamePrompt(
            L10n.text("layout.renameTitle", name), body: L10n.text("layout.renameBody"), button: L10n.text("button.rename"),
            suggestion: name, current: name,
            problem: { NamePrompt.explain(store.problem(withNewName: $0, renaming: name)) }
        )) else { return }
        inBackground(L10n.text("layout.renameError", name), done: L10n.text("layout.renamed", newName), finished: { _ in
            if self.lastLayout == name { self.lastLayout = newName }
        }) {
            try $0.rename(name, to: newName)
            return .switched
        }
    }

    @objc func deleteLayout(_ sender: NSMenuItem) {
        guard !busy, let name = sender.representedObject as? String else { return }
        var body = L10n.text("layout.deleteBody")
        if (try? cloudSync.configuredRepository()) != nil {
            body += "\n\n" + L10n.text("layout.deleteSynced")
        }
        guard confirmDestructive(L10n.text("layout.deleteTitle", name), body, L10n.text("button.delete")) else { return }
        inBackground(L10n.text("layout.deleteError", name), done: L10n.text("layout.deleted", name), finished: { _ in
            if self.lastLayout == name { self.lastLayout = nil }
        }) {
            try $0.delete(name)
            return .switched
        }
    }

    @objc func openLayoutsFolder() {
        let folder = layouts.store.layoutsDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        openURL(folder)
    }
}
