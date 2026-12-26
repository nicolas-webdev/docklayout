import DockLayoutCore
import Foundation

/// Sentences about what a layout holds or changes, shared by the menu and the dialogs.
extension L10n {
    /// "Figma, Slack", cut after a few names so a dialog stays readable.
    static func list(_ names: [String], limit: Int = 6) -> String {
        let shown = names.prefix(limit).joined(separator: text("list.separator"))
        return names.count > limit ? text("list.more", shown, names.count - limit) : shown
    }

    /// "10 apps, 1 folder: Finder, Safari, Mail, …"
    static func contents(_ preview: LayoutPreview) -> String {
        let apps = named(preview.apps), others = named(preview.others)
        var counts: [String] = []
        if !apps.isEmpty {
            counts.append(apps.count == 1 ? text("content.oneApp") : text("content.apps", apps.count))
        }
        if !others.isEmpty, others.allSatisfy({ $0.kind == .folder }) {
            counts.append(others.count == 1 ? text("content.oneFolder") : text("content.folders", others.count))
        } else if !others.isEmpty {
            counts.append(others.count == 1 ? text("content.oneItem") : text("content.items", others.count))
        }
        guard !counts.isEmpty else { return text("content.empty") }
        let labels = (apps + others).map(\.label)
        let shown = Array(labels.prefix(3)) + (labels.count > 3 ? ["…"] : [])
        let separator = text("list.separator")
        return text("content.summary", counts.joined(separator: separator), shown.joined(separator: separator))
    }

    static func summary(_ backup: BackupSummary) -> String {
        guard let preview = backup.preview else { return text("backup.unreadable") }
        let held = contents(preview)
        return backup.matches.isEmpty ? held : text("backup.matches", list(backup.matches), held)
    }

    /// What replacing a saved layout with the Dock would do to it.
    static func updating(_ change: LayoutDifference) -> String {
        switch (change.added.isEmpty, change.removed.isEmpty) {
        case (false, false): return text("change.both", list(change.added), list(change.removed))
        case (false, true): return text("change.adds", list(change.added))
        case (true, false): return text("change.removes", list(change.removed))
        case (true, true): return text("change.order")
        }
    }

    /// What switching to a layout would do to the Dock.
    static func switching(_ change: LayoutDifference) -> String {
        switch (change.added.isEmpty, change.removed.isEmpty) {
        case (false, false): return text("preview.switchBoth", list(change.added), list(change.removed))
        case (false, true): return text("preview.switchAdds", list(change.added))
        case (true, false): return text("preview.switchRemoves", list(change.removed))
        case (true, true): return text("preview.switchOrder")
        }
    }

    /// Every item by name, then the ones that are gone.
    static func toolTip(_ preview: LayoutPreview) -> String {
        let separator = text("list.separator")
        let sections = [preview.apps, preview.others].map { named($0).map(\.label) }.filter { !$0.isEmpty }
        var lines = sections.map { $0.joined(separator: separator) }
        if lines.isEmpty { lines.append(text("content.empty")) }
        let missing = (preview.apps + preview.others).filter(\.isMissing).map(\.label)
        if !missing.isEmpty { lines.append(text("layout.missing", missing.joined(separator: separator))) }
        return lines.joined(separator: "\n")
    }

    private static func named(_ items: [LayoutPreview.Item]) -> [LayoutPreview.Item] {
        items.filter { $0.kind != .spacer }
    }
}
