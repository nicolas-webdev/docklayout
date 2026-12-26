import Foundation

/// What a layout puts on the Dock, in order, for people to read. Building one
/// only looks at the files it names; it never touches the Dock.
public struct LayoutPreview: Equatable {
    public enum FallbackLabel {
        case spacer, smallSpacer, flexibleSpacer, item

        public var english: String {
            switch self {
            case .spacer: return "Spacer"
            case .smallSpacer: return "Small spacer"
            case .flexibleSpacer: return "Flexible spacer"
            case .item: return "[item]"
            }
        }
    }

    public struct Item: Equatable {
        public enum Kind: Equatable { case app, folder, file, link, spacer, unknown }

        public let kind: Kind
        public let label: String
        /// Where the item is now, or where it was saved if it can't be found.
        public let location: URL?
        /// The layout says where the item was, and it isn't there any more.
        public let isMissing: Bool
    }

    public let apps: [Item]
    /// Folders, stacks, files and links, right of the Dock's divider.
    public let others: [Item]

    public init(_ layout: Layout, fallbackLabel: (FallbackLabel) -> String = { $0.english }) {
        apps = (layout["persistent-apps"] as? [Any] ?? []).map { Item(tile: $0, fallbackLabel: fallbackLabel) }
        others = (layout["persistent-others"] as? [Any] ?? []).map { Item(tile: $0, fallbackLabel: fallbackLabel) }
    }
}

/// What changes on the Dock when it goes from one layout to another, by label.
public struct LayoutDifference: Equatable {
    public let added: [String]
    public let removed: [String]
    /// The same items, but in another order or with other details or spacers.
    public let isReordered: Bool

    public init(from old: LayoutPreview, to new: LayoutPreview) {
        added = Self.labels(of: new, without: old)
        removed = Self.labels(of: old, without: new)
        isReordered = added.isEmpty && removed.isEmpty && old != new
    }

    /// Counts repeats: a second Mail is an addition.
    private static func labels(of preview: LayoutPreview, without other: LayoutPreview) -> [String] {
        var known = Dictionary(labels(of: other).map { ($0, 1) }, uniquingKeysWith: +)
        return labels(of: preview).filter { label in
            guard let count = known[label], count > 0 else { return true }
            known[label] = count - 1
            return false
        }
    }

    private static func labels(of preview: LayoutPreview) -> [String] {
        (preview.apps + preview.others).filter { $0.kind != .spacer }.map(\.label)
    }
}

/// What a backup holds, and the saved layouts it is the same as.
public struct BackupSummary: Equatable {
    public let matches: [String]
    /// Nil if the backup can't be read.
    public let preview: LayoutPreview?

    public init(matches: [String], preview: LayoutPreview?) {
        self.matches = matches
        self.preview = preview
    }
}

extension LayoutPreview.Item {
    init(tile: Any, fallbackLabel: (LayoutPreview.FallbackLabel) -> String) {
        let tile = tile as? [String: Any] ?? [:]
        let data = tile["tile-data"] as? [String: Any] ?? [:]
        let type = tile["tile-type"] as? String
        let saved = Self.url(data["file-data"]) ?? Self.url(data["url"])
        let name = ["file-label", "label"].lazy
            .compactMap { data[$0] as? String }
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

        let spacers: [String: LayoutPreview.FallbackLabel] = [
            "spacer-tile": .spacer, "small-spacer-tile": .smallSpacer, "flex-spacer-tile": .flexibleSpacer,
        ]
        if let type, let spacer = spacers[type] {
            self.init(kind: .spacer, label: name ?? fallbackLabel(spacer), location: nil, isMissing: false)
            return
        }

        let bookmarked = (data["book"] as? Data).flatMap { Self.resolve($0) }
        let location = bookmarked ?? saved
        let kind: Kind
        switch type {
        case "directory-tile": kind = .folder
        case "url-tile": kind = .link
        case "file-tile": kind = location.map { $0.pathExtension == "app" } ?? true ? .app : .file
        default: kind = .unknown
        }
        self.init(
            kind: kind,
            label: name ?? location.map { $0.deletingPathExtension().lastPathComponent }
                ?? type.map { "[\($0)]" } ?? fallbackLabel(.item),
            location: location,
            isMissing: location.map { $0.isFileURL && !FileManager.default.fileExists(atPath: $0.path) } ?? false
        )
    }

    private static func url(_ value: Any?) -> URL? {
        guard let text = (value as? [String: Any])?["_CFURLString"] as? String, !text.isEmpty else { return nil }
        return text.hasPrefix("/") ? URL(fileURLWithPath: text) : URL(string: text)
    }

    private static func resolve(_ bookmark: Data) -> URL? {
        var isStale = false
        let url = try? URL(
            resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &isStale
        )
        return url.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }
}
