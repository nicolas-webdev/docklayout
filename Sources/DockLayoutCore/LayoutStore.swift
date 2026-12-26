import Foundation

/// The two Dock preference arrays a layout holds. Size, autohide,
/// magnification and hot corners live in other keys and are never touched.
public let layoutKeys = ["persistent-apps", "persistent-others"]

/// A snapshot of `persistent-apps` and `persistent-others`, exactly as the
/// Dock stores them. Tile bookmark data is kept as-is.
public typealias Layout = [String: Any]

public enum DockLayoutError: LocalizedError, Equatable {
    case invalidName(String)
    case nameTaken(existing: String)
    case notFound(String)
    case nothingToUndo
    case backupGone
    case unreadable(String)
    case notAList(key: String)
    case dockWriteFailed
    case dockNotRunning
    case lockFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidName(let name):
            return "Invalid layout name: \(name)\n"
                + "Use letters, numbers, dots, underscores, or hyphens "
                + "(max 64 characters, must start with a letter or number)."
        case .nameTaken(let existing):
            return "Layout \"\(existing)\" already uses that name."
        case .notFound(let name):
            return "No saved layout \"\(name)\"."
        case .nothingToUndo:
            return "Nothing to undo yet. A backup is taken each time a layout is loaded."
        case .backupGone:
            return "That backup is no longer there. Only the newest \(LayoutStore.backupsKept) are kept."
        case .unreadable(let path):
            return "Unexpected plist: \(path)"
        case .notAList(let key):
            return "Dock preference \(key) is not a list"
        case .dockWriteFailed:
            return "Couldn't write the Dock preferences."
        case .lockFailed(let path):
            return "Couldn't lock \(path) to switch the Dock safely."
        case .dockNotRunning:
            return "The Dock didn't come back after restarting. Your layout was saved to its settings.\n"
                + "Bring it back with: launchctl kickstart -k gui/$(id -u)/com.apple.Dock.agent"
        }
    }
}

/// A Dock that was replaced by a switch, and when.
public struct Backup: Equatable {
    public let url: URL
    public let date: Date

    public init(url: URL, date: Date) {
        self.url = url
        self.date = date
    }

    /// One distinct title per backup, for a list ordered newest first. Titles
    /// carry seconds and the time zone, and "(2)" marks the second backup
    /// written within the same second.
    public static func titles(
        for newestFirst: [Backup], locale: Locale = .current, timeZone: TimeZone = .current
    ) -> [String] {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .long
        var seen: [String: Int] = [:]
        let oldestFirst = newestFirst.reversed().map { backup -> String in
            let title = formatter.string(from: backup.date)
            seen[title, default: 0] += 1
            return seen[title] == 1 ? title : "\(title) (\(seen[title]!))"
        }
        return oldestFirst.reversed()
    }
}

public enum SaveResult: Equatable {
    case saved
    /// A layout with that name held something else. The old version was discarded.
    case replaced
}

/// Reads and writes layout files under `~/.config/docklayout`
/// (or `$DOCKLAYOUT_DIR`). The on-disk format is a binary plist per layout,
/// the same format the original Python tool wrote, so old layouts load as-is.
public struct LayoutStore {
    public static let backupsKept = 10

    public let baseDirectory: URL
    /// Takes away a deleted or replaced layout. The real one uses the Trash.
    private let discard: (URL) throws -> Void

    public init(
        baseDirectory: URL,
        discard: @escaping (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
    ) {
        self.baseDirectory = baseDirectory
        self.discard = discard
    }

    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        discard: @escaping (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
    ) {
        if let override = environment["DOCKLAYOUT_DIR"], !override.isEmpty {
            let path = (override as NSString).expandingTildeInPath
            self.init(baseDirectory: URL(fileURLWithPath: path, isDirectory: true), discard: discard)
        } else {
            self.init(baseDirectory: FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config/docklayout", isDirectory: true), discard: discard)
        }
    }

    public var layoutsDirectory: URL { baseDirectory.appendingPathComponent("layouts", isDirectory: true) }
    public var backupsDirectory: URL { baseDirectory.appendingPathComponent("backups", isDirectory: true) }

    /// Letters, digits, `.`, `_`, `-`; starts with a letter or digit; 1–64 characters.
    public static func isValidName(_ name: String) -> Bool {
        let scalars = Array(name.unicodeScalars)
        guard (1...64).contains(scalars.count), isAlphanumeric(scalars[0]) else { return false }
        return scalars.allSatisfy { isAlphanumeric($0) || $0 == "." || $0 == "_" || $0 == "-" }
    }

    private static func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "A"..."Z", "0"..."9": return true
        default: return false
        }
    }

    public static func validate(_ name: String) throws {
        guard isValidName(name) else { throw DockLayoutError.invalidName(name) }
    }

    public func url(for name: String) -> URL {
        layoutsDirectory.appendingPathComponent("\(name).plist")
    }

    public func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: url(for: name).path)
    }

    /// The saved name that `name` would collide with, ignoring case
    /// (macOS disks usually do), or nil if it's free.
    public func existingName(matching name: String) -> String? {
        names().first { $0.lowercased() == name.lowercased() }
    }

    /// Saved layout names, sorted case-insensitively.
    public func names() -> [String] {
        plistFiles(in: layoutsDirectory)
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted { $0.lowercased() < $1.lowercased() }
    }

    public func read(_ name: String) throws -> Layout {
        try Self.validate(name)
        guard exists(name) else { throw DockLayoutError.notFound(name) }
        return try readPlist(url(for: name))
    }

    @discardableResult
    public func write(_ layout: Layout, as name: String) throws -> SaveResult {
        try Self.validate(name)
        if let clash = existingName(matching: name), clash != name {
            throw DockLayoutError.nameTaken(existing: clash)
        }
        guard exists(name) else {
            try updateGroups({ $0.assignments[name] = nil }) {
                try writePlist(layout, to: url(for: name))
            }
            return .saved
        }
        let isChanged = (try? readPlist(url(for: name))).map { !layoutsEqual($0, layout) } ?? true
        if isChanged {
            try discardCopy(of: name)
        }
        try writePlist(layout, to: url(for: name))
        return isChanged ? .replaced : .saved
    }

    /// Discards a copy, so the layout itself stays in place if that fails. The
    /// copy is made outside the layouts folder, where a sync would trip over it.
    private func discardCopy(of name: String) throws {
        let stamp = Self.stampFormatter().string(from: Date())
        // A valid layout name, so the file works again once it is moved back.
        let suffix = "-replaced-\(stamp)"
        let copy = baseDirectory.appendingPathComponent("\(name.prefix(64 - suffix.count))\(suffix).plist")
        try Data(contentsOf: url(for: name)).write(to: copy, options: .atomic)
        do {
            try discard(copy)
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
    }

    public func delete(_ name: String) throws {
        try Self.validate(name)
        guard exists(name) else { throw DockLayoutError.notFound(name) }
        let source = savedSpelling(of: name)
        try updateGroups({ $0.assignments[source] = nil }) {
            try discard(url(for: source))
        }
    }

    /// Why a layout can't take `newName`, or nil if it can. When `source` is
    /// being renamed, a new name that differs from it only in case is free.
    public func problem(withNewName newName: String, renaming source: String? = nil) -> DockLayoutError? {
        guard Self.isValidName(newName) else { return .invalidName(newName) }
        let clash = names().first { $0.lowercased() == newName.lowercased() && ($0 != source || $0 == newName) }
        return clash.map { .nameTaken(existing: $0) }
    }

    /// A free name to offer for a copy: "Work-copy", then "Work-copy-2".
    public func suggestedCopyName(of name: String) -> String {
        var number = 1
        while true {
            let suffix = number == 1 ? "-copy" : "-copy-\(number)"
            let candidate = String(name.prefix(64 - suffix.count)) + suffix
            if existingName(matching: candidate) == nil { return candidate }
            number += 1
        }
    }

    /// Copies the file's bytes, so anything in it this version doesn't know survives.
    func duplicate(_ name: String, as newName: String) throws {
        if let problem = problem(withNewName: newName) { throw problem }
        _ = try read(name)
        let source = savedSpelling(of: name)
        let data = try Data(contentsOf: url(for: source))
        try updateGroups({ $0.assignments[newName] = $0.assignments[source] }) {
            try add(data, as: newName)
        }
    }

    /// Writes a layout file's bytes as they are, replacing the layout with that name if there is one.
    func writeFile(_ data: Data, as name: String) throws {
        try Self.validate(name)
        try FileManager.default.createDirectory(at: layoutsDirectory, withIntermediateDirectories: true)
        if exists(name) {
            try data.write(to: url(for: name), options: .atomic)
        } else {
            try updateGroups({ $0.assignments[name] = nil }) {
                try add(data, as: name)
            }
        }
    }

    private func add(_ data: Data, as newName: String) throws {
        let staged = layoutsDirectory.appendingPathComponent(".\(newName).\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: staged) }
        try data.write(to: staged, options: .withoutOverwriting)
        try move(staged, to: newName)
    }

    func rename(_ name: String, to newName: String) throws {
        try Self.validate(name)
        guard exists(name) else { throw DockLayoutError.notFound(name) }
        let source = savedSpelling(of: name)
        if let problem = problem(withNewName: newName, renaming: source) { throw problem }
        try updateGroups({ metadata in
            let group = metadata.assignments.removeValue(forKey: source)
            metadata.assignments[newName] = group
        }) {
            try move(url(for: source), to: newName)
        }
    }

    private func savedSpelling(of name: String) -> String {
        let saved = names()
        return saved.contains(name) ? name : saved.first { $0.lowercased() == name.lowercased() } ?? name
    }

    private func move(_ file: URL, to newName: String) throws {
        let target = url(for: newName)
        if renamex_np(file.path, target.path, UInt32(RENAME_EXCL)) == 0 { return }
        let code = errno
        guard code == EEXIST || code == ENOTSUP || code == EINVAL else {
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        let occupant = Self.fileID(target)
        let onlyCase = file.lastPathComponent.lowercased() == target.lastPathComponent.lowercased()
            && occupant == Self.fileID(file)
        guard occupant == nil || onlyCase else { throw DockLayoutError.nameTaken(existing: newName) }
        guard Darwin.rename(file.path, target.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private static func fileID(_ url: URL) -> [UInt64]? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return [UInt64(bitPattern: Int64(info.st_dev)), info.st_ino]
    }

    /// The saved layouts whose apps and folders match `live` exactly.
    public func names(matching live: Layout) -> [String] {
        names().filter { name in
            guard let saved = try? readPlist(url(for: name)) else { return false }
            return layoutsEqual(saved, live)
        }
    }

    /// Writes `layout` as a timestamped backup and prunes all but the newest ten.
    /// `kept` is never pruned, so a backup being restored survives a failed switch.
    @discardableResult
    public func backup(_ layout: Layout, at date: Date = Date(), keeping kept: Backup? = nil) throws -> URL {
        let stamp = Self.stampFormatter().string(from: date)
        let used = plistFiles(in: backupsDirectory).map(Self.parseStem).filter { $0.stamp == stamp }.map(\.suffix)
        let name = used.max().map { "\(stamp)-\($0 + 1)" } ?? stamp
        let target = backupsDirectory.appendingPathComponent("\(name).plist")
        try writePlist(layout, to: target)
        try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: target.path)

        for old in backups().dropLast(Self.backupsKept) where old.lastPathComponent != kept?.url.lastPathComponent {
            try? FileManager.default.removeItem(at: old)
        }
        return target
    }

    /// Backup files, oldest first.
    public func backups() -> [URL] {
        datedBackups().map(\.url)
    }

    /// Backups with the time each was taken, oldest first.
    public func datedBackups() -> [Backup] {
        let formatter = Self.stampFormatter()
        return plistFiles(in: backupsDirectory)
            .map { url in
                let (stamp, suffix) = Self.parseStem(url)
                return (backup: Backup(url: url, date: Self.date(of: url, named: formatter.date(from: stamp))), suffix: suffix)
            }
            .sorted { ($0.backup.date, $0.suffix) < ($1.backup.date, $1.suffix) }
            .map(\.backup)
    }

    private static func date(of url: URL, named: Date?) -> Date {
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        guard let named else { return modified ?? .distantPast }
        guard let modified, abs(modified.timeIntervalSince(named)) <= 26 * 3600 else { return named }
        return modified
    }

    private static func parseStem(_ url: URL) -> (stamp: String, suffix: Int) {
        let stem = url.deletingPathExtension().lastPathComponent
        let parts = stem.split(separator: "-")
        guard parts.count == 3, let suffix = Int(parts[2]) else { return (stem, 0) }
        return ("\(parts[0])-\(parts[1])", suffix)
    }

    private static func stampFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }

    public func readBackup(_ url: URL) throws -> Layout {
        try readPlist(url)
    }

    private func plistFiles(in directory: URL) -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return contents.filter {
            $0.pathExtension == "plist"
                && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    private func readPlist(_ url: URL) throws -> Layout {
        let data = try Data(contentsOf: url)
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? Layout else {
            throw DockLayoutError.unreadable(url.path)
        }
        return plist
    }

    private func writePlist(_ layout: Layout, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try PropertyListSerialization.data(fromPropertyList: layout, format: .binary, options: 0)
        try data.write(to: url, options: .atomic)
    }
}

/// Deep comparison of the layout keys. Bookmark `Data` compares by bytes.
public func layoutsEqual(_ lhs: Layout, _ rhs: Layout) -> Bool {
    layoutKeys.allSatisfy { key in
        let left = (lhs[key] as? [Any]) ?? []
        let right = (rhs[key] as? [Any]) ?? []
        return NSArray(array: left).isEqual(to: right)
    }
}
