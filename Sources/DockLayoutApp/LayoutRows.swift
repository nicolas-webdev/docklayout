import AppKit
import DockLayoutCore

/// What the menu shows about each layout, kept between openings. Reading a
/// layout resolves a bookmark per item, so that happens once per version of its
/// file. An app can go away or come back without the file changing, so whether
/// each item is there is checked every time, and a layout that misses one is read again.
final class LayoutRowCache {
    final class Entry {
        let preview: LayoutPreview
        fileprivate let modified: Date?
        fileprivate let language: String
        lazy var icons: NSImage? = IconStrip.make(preview)

        fileprivate init(preview: LayoutPreview, modified: Date?, language: String) {
            self.preview = preview
            self.modified = modified
            self.language = language
        }

        var items: [LayoutPreview.Item] { preview.apps + preview.others }
    }

    private var entries: [String: Entry] = [:]

    /// Nil if the layout can't be read.
    func entry(for name: String, in layouts: DockLayouts) -> Entry? {
        if let known = entries[name], known.language == L10n.current.language,
           known.modified == Self.modificationDate(name, in: layouts),
           known.items.allSatisfy({ !$0.isMissing && !Self.isMissing($0) }) {
            return known
        }
        let entry = Self.read(name, in: layouts, language: L10n.current.language, label: L10n.previewLabel)
        entries[name] = entry
        return entry
    }

    /// Reads every layout off the main thread, so the first opening is fast too.
    func warm(_ layouts: DockLayouts) {
        let language = L10n.current.language
        let kinds: [LayoutPreview.FallbackLabel] = [.spacer, .smallSpacer, .flexibleSpacer, .item]
        let labels = Dictionary(uniqueKeysWithValues: kinds.map { ($0, L10n.previewLabel($0)) })
        DispatchQueue.global(qos: .utility).async {
            let found = layouts.names().compactMap { name in
                Self.read(name, in: layouts, language: language) { labels[$0] ?? $0.english }.map { (name, $0) }
            }
            DispatchQueue.main.async {
                for (name, entry) in found where self.entries[name] == nil {
                    self.entries[name] = entry
                }
            }
        }
    }

    private static func read(
        _ name: String, in layouts: DockLayouts, language: String, label: (LayoutPreview.FallbackLabel) -> String
    ) -> Entry? {
        // Before the contents: a change in between then only costs another read.
        let modified = modificationDate(name, in: layouts)
        guard let preview = try? layouts.preview(name, fallbackLabel: label) else { return nil }
        return Entry(preview: preview, modified: modified, language: language)
    }

    private static func modificationDate(_ name: String, in layouts: DockLayouts) -> Date? {
        let path = layouts.store.url(for: name).path
        return (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    private static func isMissing(_ item: LayoutPreview.Item) -> Bool {
        guard let location = item.location, location.isFileURL else { return false }
        return !FileManager.default.fileExists(atPath: location.path)
    }
}

/// The first few apps of a layout, side by side.
enum IconStrip {
    private static let count = 4
    private static let side: CGFloat = 16
    private static let gap: CGFloat = 3
    private static var cache: [String: NSImage] = [:]

    /// Nil when none of its apps can be found.
    static func make(_ preview: LayoutPreview) -> NSImage? {
        let apps = preview.apps.filter { $0.kind == .app && !$0.isMissing && $0.location != nil }.prefix(count)
        guard !apps.isEmpty else { return nil }
        let icons = apps.compactMap { $0.location.map { icon($0.path) } }
        // Always room for all of them, so the names in the menu line up.
        let width = CGFloat(count) * side + CGFloat(count - 1) * gap
        let strip = NSImage(size: NSSize(width: width, height: side), flipped: false) { _ in
            for (index, icon) in icons.enumerated() {
                icon.draw(in: NSRect(x: CGFloat(index) * (side + gap), y: 0, width: side, height: side))
            }
            return true
        }
        strip.accessibilityDescription = L10n.list(apps.map(\.label))
        return strip
    }

    private static func icon(_ path: String) -> NSImage {
        if let known = cache[path] { return known }
        let icon = NSWorkspace.shared.icon(forFile: path)
        cache[path] = icon
        return icon
    }
}

extension AppDelegate {
    /// Longer libraries fold into one submenu per group.
    static let mostListedDirectly = 20

    /// The rows that switch the Dock. `remembered` is the layout used last, marked
    /// when the Dock has moved on from it.
    func addSwitchRows(to menu: NSMenu, library: GroupedLayouts, active: [String], remembered: String?) {
        let load = #selector(loadLayout(_:))
        addLayouts(to: menu, library: library) { name in
            let item = menuItem(name, load)
            item.representedObject = name
            item.isEnabled = !busy
            item.state = active.contains(name) ? .on : name == remembered ? .mixed : .off
            describe(item, name)
            return item
        }
        for (index, item) in menu.items.filter({ $0.action == load }).prefix(9).enumerated() {
            item.keyEquivalent = String(index + 1)
        }
    }

    /// One row per layout: ungrouped ones first, then each group under its name.
    func addLayouts(to menu: NSMenu, library: GroupedLayouts, row: (String) -> NSMenuItem) {
        guard library.names.count > Self.mostListedDirectly else {
            addRows(library.ungrouped, to: menu, row: row)
            for group in library.groups {
                menu.addItem(disabledItem(group.name))
                addGroup(group.layouts, to: menu, indent: 1, row: row)
            }
            return
        }
        if !library.ungrouped.isEmpty {
            menu.addItem(folded(L10n.text("group.ungrouped"), library.ungrouped, row: row))
        }
        for group in library.groups {
            menu.addItem(folded(group.name, group.layouts, row: row))
        }
    }

    private func folded(_ title: String, _ names: [String], row: (String) -> NSMenuItem) -> NSMenuItem {
        let parent = submenu(title) { addGroup(names, to: $0, row: row) }
        let states = parent.submenu?.items.map(\.state) ?? []
        parent.state = states.contains(.on) ? .on : states.contains(.mixed) ? .mixed : .off
        return parent
    }

    private func addGroup(_ names: [String], to menu: NSMenu, indent: Int = 0, row: (String) -> NSMenuItem) {
        if names.isEmpty {
            let empty = disabledItem(L10n.text("group.empty"))
            empty.indentationLevel = indent
            menu.addItem(empty)
        }
        addRows(names, to: menu, indent: indent, row: row)
    }

    private func addRows(_ names: [String], to menu: NSMenu, indent: Int = 0, row: (String) -> NSMenuItem) {
        for name in names {
            let item = row(name)
            item.indentationLevel = indent
            menu.addItem(item)
        }
    }

    private func describe(_ item: NSMenuItem, _ name: String) {
        guard let entry = layoutRows.entry(for: name, in: layouts) else {
            item.toolTip = L10n.text("preview.error", name)
            return
        }
        item.image = entry.icons
        item.toolTip = L10n.toolTip(entry.preview)
        let missing = entry.items.filter(\.isMissing).count
        guard missing > 0 else { return }
        let count = L10n.text("layout.missingCount", missing)
        if #available(macOS 14, *) {
            item.badge = NSMenuItemBadge(string: count)
        } else {
            let font = NSFont.menuFont(ofSize: 0)
            let title = NSMutableAttributedString(string: name, attributes: [.font: font])
            title.append(NSAttributedString(string: "   " + count, attributes: [
                .font: font, .foregroundColor: NSColor.secondaryLabelColor,
            ]))
            item.attributedTitle = title
        }
    }
}

extension GroupedLayouts {
    var names: [String] { ungrouped + groups.flatMap(\.layouts) }
}
