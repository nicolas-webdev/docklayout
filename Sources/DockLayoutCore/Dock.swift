import Foundation

/// Where layouts are read from and applied to. The real one talks to the
/// Dock's preferences; tests use an in-memory stand-in.
public protocol DockBackend {
    func readLayout() throws -> Layout
    /// Writes the layout and restarts the Dock so it shows it.
    func apply(_ layout: Layout) throws
    /// Restarts the Dock without changing it.
    func restart() throws
}

#if os(macOS)
/// The live Dock, through CFPreferences (what `defaults` uses underneath).
public struct SystemDock: DockBackend {
    private static let domain = "com.apple.dock" as CFString

    public init() {}

    public func readLayout() throws -> Layout {
        CFPreferencesAppSynchronize(Self.domain)
        var layout: Layout = [:]
        for key in layoutKeys {
            guard let value = CFPreferencesCopyAppValue(key as CFString, Self.domain) else {
                layout[key] = [Any]()
                continue
            }
            guard let array = value as? [Any] else { throw DockLayoutError.notAList(key: key) }
            layout[key] = array
        }
        return layout
    }

    /// Replaces the two layout arrays, leaves every other Dock setting alone,
    /// then restarts the Dock so it picks them up.
    public func apply(_ layout: Layout) throws {
        for key in layoutKeys {
            let items = (layout[key] as? [Any]) ?? []
            CFPreferencesSetAppValue(key as CFString, NSArray(array: items), Self.domain)
        }
        guard CFPreferencesAppSynchronize(Self.domain) else { throw DockLayoutError.dockWriteFailed }
        try Self.restart()
    }

    public func restart() throws {
        try Self.restart()
    }

    private static var agent: String { "gui/\(getuid())/com.apple.Dock.agent" }

    /// Whether a Dock process is running for this user.
    public static var isRunning: Bool {
        run("/usr/bin/pgrep", ["-x", "-u", String(getuid()), "Dock"]) == 0
    }

    /// Restarts the Dock and waits until it's back.
    ///
    /// Don't just kill the Dock and trust launchd to bring it back: after a few
    /// quick restarts it can leave the Dock down. `kickstart -k` has launchd stop
    /// and start it in one step, and we check that it came back. Because this
    /// waits, back-to-back switches can't pile kills onto a Dock still starting.
    public static func restart() throws {
        if run("/bin/launchctl", ["kickstart", "-k", agent]) != 0 {
            if let pid = dockPID() {
                kill(pid, SIGTERM)
            }
            Thread.sleep(forTimeInterval: 1)
        }
        if waitUntilRunning(seconds: 5) {
            return
        }
        run("/bin/launchctl", ["kickstart", agent])
        guard waitUntilRunning(seconds: 5) else { throw DockLayoutError.dockNotRunning }
    }

    /// This user's Dock process, identified by its executable rather than its name.
    static func dockPID() -> pid_t? {
        let executable = "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock"
        var pids = [pid_t](repeating: 0, count: 8192)
        let size = Int32(pids.count * MemoryLayout<pid_t>.size)
        let bytes = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, size)
        return pids.prefix(max(0, Int(bytes)) / MemoryLayout<pid_t>.size).first { pid in
            var path = [CChar](repeating: 0, count: 4096)
            return pid > 0 && proc_pidpath(pid, &path, UInt32(path.count)) > 0 && String(cString: path) == executable
        }
    }

    private static func waitUntilRunning(seconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if isRunning {
                Thread.sleep(forTimeInterval: 0.5)
                return true
            }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        return false
    }

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return -1
        }
        process.waitUntilExit()
        return process.terminationStatus
    }
}
#endif

public enum SwitchResult: Equatable {
    case switched
    /// The Dock already had this layout: no backup was written and it wasn't restarted.
    case alreadyCurrent
}

/// The operations the menu bar app and the CLI share.
public struct DockLayouts {
    public let store: LayoutStore
    public let dock: DockBackend

    public init(store: LayoutStore, dock: DockBackend) {
        self.store = store
        self.dock = dock
    }

    #if os(macOS)
    public static func system() -> DockLayouts {
        let store = LayoutStore(discard: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) })
        return DockLayouts(store: store, dock: SystemDock())
    }
    #endif

    public func names() -> [String] { store.names() }

    public func liveLayout() throws -> Layout {
        let live = try dock.readLayout()
        return layoutKeys.reduce(into: Layout()) { $0[$1] = live[$1] ?? [Any]() }
    }

    /// Every saved layout matching the Dock right now. A layout and its
    /// unchanged duplicate both match, and neither is more right than the other.
    public func activeNames() -> [String] {
        guard let live = try? liveLayout() else { return [] }
        return store.names(matching: live)
    }

    @discardableResult
    public func save(_ name: String) throws -> SaveResult {
        try withDockLock {
            try store.write(try liveLayout(), as: name)
        }
    }

    /// Backs up the current Dock, then switches to `name`.
    @discardableResult
    public func load(_ name: String) throws -> SwitchResult {
        try withDockLock {
            try switchDock(to: try store.read(name))
        }
    }

    /// Docks replaced by earlier switches, newest first.
    public func backups() -> [Backup] { store.datedBackups().reversed() }

    /// Backs up the current Dock, then restores the chosen backup.
    @discardableResult
    public func restore(_ backup: Backup) throws -> SwitchResult {
        try withDockLock {
            guard FileManager.default.fileExists(atPath: backup.url.path) else { throw DockLayoutError.backupGone }
            return try switchDock(to: try store.readBackup(backup.url), keeping: backup)
        }
    }

    private func switchDock(to layout: Layout, keeping kept: Backup? = nil) throws -> SwitchResult {
        let live = try liveLayout()
        if layoutsEqual(layout, live) {
            return .alreadyCurrent
        }
        try store.backup(live, keeping: kept)
        try dock.apply(layout)
        return .switched
    }

    /// Restores the newest backup. Returns its timestamp name.
    /// The Dock being replaced is backed up first, so undo twice toggles back.
    @discardableResult
    public func undo() throws -> String {
        try withDockLock {
            guard let previous = store.backups().last else { throw DockLayoutError.nothingToUndo }
            let layout = try store.readBackup(previous)
            try store.backup(try liveLayout())
            try dock.apply(layout)
            return previous.deletingPathExtension().lastPathComponent
        }
    }

    public func restartDock() throws {
        try withDockLock {
            try dock.restart()
        }
    }

    public func delete(_ name: String) throws {
        try withDockLock { try store.delete(name) }
    }

    /// Copies a saved layout under a name that must be free.
    public func duplicate(_ name: String, as newName: String) throws {
        try withDockLock { try store.duplicate(name, as: newName) }
    }

    /// Renames a saved layout. The new name must be free, except that it may
    /// differ from the old one only in case.
    public func rename(_ name: String, to newName: String) throws {
        try withDockLock { try store.rename(name, to: newName) }
    }

    /// What a saved layout holds. Takes no lock: layout files are replaced whole.
    public func preview(
        _ name: String, fallbackLabel: (LayoutPreview.FallbackLabel) -> String = { $0.english }
    ) throws -> LayoutPreview {
        LayoutPreview(try store.read(name), fallbackLabel: fallbackLabel)
    }

    public func livePreview(
        fallbackLabel: (LayoutPreview.FallbackLabel) -> String = { $0.english }
    ) throws -> LayoutPreview {
        LayoutPreview(try liveLayout(), fallbackLabel: fallbackLabel)
    }

    public func summary(
        of backup: Backup, fallbackLabel: (LayoutPreview.FallbackLabel) -> String = { $0.english }
    ) -> BackupSummary {
        guard let layout = try? store.readBackup(backup.url) else { return BackupSummary(matches: [], preview: nil) }
        return BackupSummary(
            matches: store.names(matching: layout), preview: LayoutPreview(layout, fallbackLabel: fallbackLabel)
        )
    }

    /// Runs `body` while holding a lock shared by every docklayout process, so
    /// the menu bar app and the terminal command never restart the Dock or change
    /// layout files at the same time. A second caller waits for the first to
    /// finish. Not reentrant: call `store` inside `body`, not another method here.
    func withDockLock<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: store.baseDirectory, withIntermediateDirectories: true)
        let path = store.baseDirectory.appendingPathComponent(".dock.lock").path
        let descriptor = open(path, O_CREAT | O_RDWR, 0o644)
        guard descriptor >= 0 else { throw DockLayoutError.lockFailed(path) }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else { throw DockLayoutError.lockFailed(path) }
        }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }
}
