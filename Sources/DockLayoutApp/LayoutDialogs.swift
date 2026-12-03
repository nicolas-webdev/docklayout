import AppKit
import DockLayoutCore
import UniformTypeIdentifiers

/// Asks for a layout name. The button stays off until the name can be used,
/// and a line under the field says what is wrong with it.
final class NamePrompt: NSObject, NSTextFieldDelegate {
    let alert: NSAlert
    let field = NSTextField(frame: NSRect(x: 0, y: 38, width: 280, height: 24))
    let note = NSTextField(wrappingLabelWithString: "")
    private let problem: (String) -> String?
    /// The name being changed. Leaving it as it is isn't an error, just nothing to do.
    private let current: String?

    init(
        _ title: String, body: String, button: String, suggestion: String = "", current: String? = nil,
        fieldLabel: String = L10n.text("layout.field"), placeholder: String = L10n.text("layout.example"),
        problem: @escaping (String) -> String?
    ) {
        alert = Dialogs.makeAlert(title, body: body)
        self.problem = problem
        self.current = current
        super.init()

        alert.addButton(withTitle: button)
        Dialogs.addCancel(to: alert)
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.stringValue = suggestion
        field.placeholderString = placeholder
        field.setAccessibilityLabel(fieldLabel)
        field.delegate = self
        note.frame = NSRect(x: 0, y: 0, width: 280, height: 32)
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 62))
        accessory.addSubview(field)
        accessory.addSubview(note)
        alert.accessoryView = accessory
        alert.window.initialFirstResponder = field
        validate()
    }

    /// The typed name, without surrounding spaces.
    var name: String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }

    func controlTextDidChange(_ notification: Notification) {
        let before = note.stringValue
        validate()
        if !note.stringValue.isEmpty, note.stringValue != before {
            NSAccessibility.post(element: note, notification: .announcementRequested, userInfo: [
                .announcement: note.stringValue, .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
    }

    private func validate() {
        let nothingToDo = name.isEmpty || name == current
        note.stringValue = nothingToDo ? "" : problem(name) ?? ""
        alert.buttons[0].isEnabled = !nothingToDo && note.stringValue.isEmpty
    }

    /// Nil if the user cancels.
    func run() -> String? {
        withExtendedLifetime(self) { alert.runModal() == .alertFirstButtonReturn ? name : nil }
    }

    static func explain(_ problem: DockLayoutError?) -> String? {
        switch problem {
        case nil: return nil
        case .invalidName(let name) where name.unicodeScalars.count > 64: return L10n.text("name.tooLong")
        case .invalidName(let name) where LayoutStore.isValidName("a" + name): return L10n.text("name.start")
        case .invalidName: return L10n.text("name.characters")
        case .nameTaken: return L10n.text("name.taken")
        case .some(let other): return L10n.describe(other)
        }
    }
}

/// Lists what a saved layout holds. Read-only: its one button closes it.
final class PreviewAlert: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    enum Row: Equatable {
        case header(String)
        case item(LayoutPreview.Item)
        case empty
    }

    let alert: NSAlert
    let table = NSTableView()
    let rows: [Row]
    private static let width: CGFloat = 320
    private static let rowHeight: CGFloat = 24

    init(name: String, preview: LayoutPreview) {
        rows = [(L10n.text("preview.apps"), preview.apps), (L10n.text("preview.folders"), preview.others)].flatMap { title, items in
            [.header(title)] + (items.isEmpty ? [.empty] : items.map(Row.item))
        }
        let missing = (preview.apps + preview.others).filter(\.isMissing).count
        var body = L10n.text("preview.body")
        if missing > 0 {
            body += "\n\n" + (missing == 1 ? L10n.text("preview.oneMissing") : L10n.text("preview.missing", missing))
        }
        alert = Dialogs.makeAlert(L10n.text("preview.title", name), body: body)
        super.init()

        alert.addButton(withTitle: L10n.text("button.done"))
        let column = NSTableColumn(identifier: .init("item"))
        column.width = Self.width
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .fullWidth
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.floatsGroupRows = false
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(L10n.text("preview.accessibility", name))

        // Long layouts scroll; short ones get a list no taller than they need.
        let height = min(CGFloat(rows.count) * Self.rowHeight + 2, 290)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: Self.width, height: height))
        scroll.contentView = OpensAtTopClipView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .lineBorder
        let accessory = EscapeClosesView(frame: scroll.frame)
        accessory.button = alert.buttons[0]
        accessory.addSubview(scroll)
        alert.accessoryView = accessory
        alert.window.initialFirstResponder = table
        table.reloadData()
    }

    func run() {
        // The table only holds its data source weakly.
        _ = withExtendedLifetime(self) { alert.runModal() }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .item = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let title):
            let cell = Self.cell(title, font: .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold))
            cell.textField?.textColor = .secondaryLabelColor
            return cell
        case .empty:
            let cell = Self.cell(L10n.text("preview.empty"))
            cell.textField?.textColor = .secondaryLabelColor
            return cell
        case .item(let item):
            let dimmed = item.isMissing || item.kind == .spacer
            let cell = Self.cell(item.label, icon: Self.icon(for: item), detail: item.isMissing ? L10n.text("preview.notFound") : nil)
            cell.textField?.textColor = dimmed ? .secondaryLabelColor : .labelColor
            cell.toolTip = item.location.map { $0.isFileURL ? $0.path : $0.absoluteString }
            return cell
        }
    }

    private static func cell(
        _ text: String, font: NSFont = .systemFont(ofSize: NSFont.systemFontSize), icon: NSImage? = nil, detail: String? = nil
    ) -> NSTableCellView {
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        var views: [NSView] = [label]
        if let icon {
            let image = NSImageView(image: icon)
            image.contentTintColor = .secondaryLabelColor
            image.imageScaling = .scaleProportionallyDown
            image.widthAnchor.constraint(equalToConstant: 18).isActive = true
            image.heightAnchor.constraint(equalToConstant: 18).isActive = true
            cell.imageView = image
            views.insert(image, at: 0)
        }
        if let detail {
            let trailing = NSTextField(labelWithString: detail)
            trailing.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            trailing.textColor = .secondaryLabelColor
            views.append(trailing)
        }
        let stack = NSStackView(views: views)
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(stack)
        cell.textField = label
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    /// Only an app's own icon is read from disk. Asking for a folder's icon can
    /// make macOS ask for permission to open Downloads or Documents.
    private static func icon(for item: LayoutPreview.Item) -> NSImage? {
        func symbol(_ name: String, _ description: String) -> NSImage? {
            NSImage(systemSymbolName: name, accessibilityDescription: description)
        }
        if item.isMissing { return symbol("questionmark.square.dashed", L10n.text("preview.notFound")) }
        let image: NSImage?
        let description: String
        switch item.kind {
        case .spacer: return symbol("arrow.left.and.right", L10n.text("preview.spacer"))
        case .unknown: return symbol("questionmark.square.dashed", L10n.text("preview.unknown"))
        case .link: return symbol("link", L10n.text("preview.link"))
        case .app:
            image = item.location.map { NSWorkspace.shared.icon(forFile: $0.path) }
                ?? NSWorkspace.shared.icon(for: .applicationBundle)
            description = L10n.text("preview.app")
        case .folder:
            image = NSWorkspace.shared.icon(for: .folder)
            description = L10n.text("preview.folder")
        case .file:
            let type = item.location.flatMap { UTType(filenameExtension: $0.pathExtension) }
            image = NSWorkspace.shared.icon(for: type ?? .data)
            description = L10n.text("preview.file")
        }
        image?.size = NSSize(width: 18, height: 18)
        image?.accessibilityDescription = description
        return image
    }
}

/// Giving a list focus can make macOS 27 reveal all of it at once, which puts a
/// long one at its middle. Ignore that one jump, from the top to the exact middle.
private final class OpensAtTopClipView: NSClipView {
    override func scroll(to newOrigin: NSPoint) {
        let middle = (documentRect.height - bounds.height) / 2
        if bounds.minY == 0, middle > 24, abs(newOrigin.y - middle) < 1 { return }
        super.scroll(to: newOrigin)
    }
}

/// An alert ties Escape to a button called Cancel. A preview has nothing to
/// cancel, so let Escape press its one button.
private final class EscapeClosesView: NSView {
    weak var button: NSButton?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.charactersIgnoringModifiers == "\u{1b}", let button else {
            return super.performKeyEquivalent(with: event)
        }
        button.performClick(nil)
        return true
    }
}
