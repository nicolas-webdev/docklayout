import AppKit
import DockLayoutCore

extension AppDelegate {
    func groupsMenu(_ library: GroupedLayouts) -> NSMenuItem {
        submenu("Layout Groups", enabled: !busy) { menu in
            let names = library.groups.map(\.name)
            menu.addItem(menuItem("New Group…", #selector(createGroup)))
            menu.addItem(layoutMenu("Move Layout to Group…", #selector(moveLayoutToGroup(_:)),
                                    library: library, enabled: !busy && !names.isEmpty))
            menu.addItem(submenu("Rename Group", enabled: !names.isEmpty) {
                addItems(to: $0, names: names, action: #selector(renameGroup(_:)), enabled: !busy)
            })
            menu.addItem(submenu("Remove Group", enabled: !names.isEmpty) {
                addItems(to: $0, names: names, action: #selector(removeGroup(_:)), enabled: !busy)
            })
        }
    }

    @objc private func createGroup() {
        let layouts = self.layouts
        guard !busy, let name = askName(NamePrompt(
            "New Layout Group", body: "Group assignments stay on this Mac.", button: "Create",
            fieldLabel: "Group name", placeholder: "Workspaces",
            problem: { layouts.groupNameProblem($0)?.localizedDescription }
        )) else { return }
        inBackground("Couldn't create group") {
            try $0.createGroup(name)
            return .switched
        }
    }

    @objc private func renameGroup(_ sender: NSMenuItem) {
        let layouts = self.layouts
        guard !busy, let name = sender.representedObject as? String, let newName = askName(NamePrompt(
            "Rename Group", body: "Choose a new name for \(name).", button: "Rename", suggestion: name,
            current: name, fieldLabel: "Group name", placeholder: "Workspaces",
            problem: { layouts.groupNameProblem($0, renaming: name)?.localizedDescription }
        )) else { return }
        inBackground("Couldn't rename group") {
            try $0.renameGroup(name, to: newName)
            return .switched
        }
    }

    @objc private func removeGroup(_ sender: NSMenuItem) {
        guard !busy, let name = sender.representedObject as? String,
              confirm("Remove \(name)?", "Its saved layouts move to Ungrouped.", "Remove") else { return }
        inBackground("Couldn't remove group") {
            try $0.removeGroup(name)
            return .switched
        }
    }

    @objc private func moveLayoutToGroup(_ sender: NSMenuItem) {
        guard !busy, let name = sender.representedObject as? String,
              let choice = chooseGroup(name, layouts.store.groupedLayouts()) else { return }
        inBackground("Couldn't move \(name)") {
            try $0.moveLayout(name, toGroup: choice.name)
            return .switched
        }
    }
}
