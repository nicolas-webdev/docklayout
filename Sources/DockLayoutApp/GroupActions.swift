import AppKit
import DockLayoutCore

extension AppDelegate {
    func groupsMenu(_ library: GroupedLayouts) -> NSMenuItem {
        submenu(L10n.text("group.menu"), enabled: !busy) { menu in
            let names = library.groups.map(\.name)
            menu.addItem(menuItem(L10n.text("group.newMenu"), #selector(createGroup)))
            menu.addItem(submenu(L10n.text("group.rename"), enabled: !names.isEmpty) {
                addItems(to: $0, names: names, action: #selector(renameGroup(_:)), enabled: !busy)
            })
            menu.addItem(submenu(L10n.text("group.removeMenu"), enabled: !names.isEmpty) {
                addItems(to: $0, names: names, action: #selector(removeGroup(_:)), enabled: !busy)
            })
        }
    }

    func moveMenu(_ name: String, library: GroupedLayouts) -> NSMenuItem {
        submenu(L10n.text("group.moveMenu"), enabled: !busy && !library.groups.isEmpty) { menu in
            func add(_ title: String, _ group: String?, isCurrent: Bool) {
                let item = menuItem(title, #selector(moveLayoutToGroup(_:)))
                item.representedObject = GroupMove(layout: name, group: group)
                item.state = isCurrent ? .on : .off
                menu.addItem(item)
            }
            add(L10n.text("group.ungrouped"), nil, isCurrent: library.ungrouped.contains(name))
            for group in library.groups {
                add(group.name, group.name, isCurrent: group.layouts.contains(name))
            }
        }
    }

    @objc private func createGroup() {
        let layouts = self.layouts
        guard !busy, let name = askName(NamePrompt(
            L10n.text("group.newTitle"), body: L10n.text("group.localOnly"), button: L10n.text("button.create"),
            fieldLabel: L10n.text("group.field"), placeholder: L10n.text("group.example"),
            problem: { layouts.groupNameProblem($0).map(L10n.describe) }
        )) else { return }
        inBackground(L10n.text("group.createError"), done: L10n.text("group.created", name)) {
            try $0.createGroup(name)
            return .switched
        }
    }

    @objc private func renameGroup(_ sender: NSMenuItem) {
        let layouts = self.layouts
        guard !busy, let name = sender.representedObject as? String, let newName = askName(NamePrompt(
            L10n.text("group.rename"), body: L10n.text("group.renameBody", name), button: L10n.text("button.rename"), suggestion: name,
            current: name, fieldLabel: L10n.text("group.field"), placeholder: L10n.text("group.example"),
            problem: { layouts.groupNameProblem($0, renaming: name).map(L10n.describe) }
        )) else { return }
        inBackground(L10n.text("group.renameError"), done: L10n.text("layout.renamed", newName)) {
            try $0.renameGroup(name, to: newName)
            return .switched
        }
    }

    @objc private func removeGroup(_ sender: NSMenuItem) {
        guard !busy, let name = sender.representedObject as? String,
              confirmDestructive(L10n.text("group.removeTitle", name), L10n.text("group.removeBody"), L10n.text("button.remove"))
        else { return }
        inBackground(L10n.text("group.removeError"), done: L10n.text("group.removed", name)) {
            try $0.removeGroup(name)
            return .switched
        }
    }

    @objc private func moveLayoutToGroup(_ sender: NSMenuItem) {
        guard sender.state == .off, let move = sender.representedObject as? GroupMove else { return }
        inBackground(L10n.text("group.moveError", move.layout),
                     done: L10n.text("group.moved", move.layout, move.group ?? L10n.text("group.ungrouped"))) {
            try $0.moveLayout(move.layout, toGroup: move.group)
            return .switched
        }
    }
}
