import Foundation

public enum SyncError: LocalizedError, Equatable {
    public enum RepositoryContents: Equatable, CustomStringConvertible {
        case fork
        case file(String)

        public var description: String {
            switch self {
            case .fork: return "it is a fork"
            case .file(let path): return "it holds \(path.debugDescription)"
            }
        }
    }

    public enum SnapshotProblem: Equatable, CustomStringConvertible {
        case tooLarge, invalidFormat, unexpectedContents, tooManyLayouts, unnamedLayout
        case version(found: Int, supported: Int)
        case duplicate(String)
        case invalidLayout(String)

        public var description: String {
            switch self {
            case .tooLarge: return "it is too large"
            case .invalidFormat: return "it isn't a Dock Layout file"
            case .unexpectedContents: return "it has unexpected contents"
            case .tooManyLayouts: return "it holds too many layouts"
            case .unnamedLayout: return "it has an entry that isn't a named layout"
            case .version(let found, let supported): return "it has version \(found), and this docklayout reads version \(supported)"
            case .duplicate(let name): return "it holds \(name) twice"
            case .invalidLayout(let name): return "\(name) isn't a Dock layout"
            }
        }
    }

    case notSetUp
    case alreadySetUp(String)
    case badState(String)
    case unsafeFile(String)
    case notALayout(String)
    case tooLarge
    case noGitHubCLI
    case notSignedIn
    case unreachable
    case timedOut
    case refused(status: Int)
    case failed(status: Int)
    case unexpectedAnswer
    case invalidRepository(String)
    case sourceRepository
    case renamed(from: String, to: String)
    case notPrivate(String)
    case notDedicated(String, found: RepositoryContents)
    case badSnapshot(SnapshotProblem)
    case snapshotGone
    case changedOnGitHub
    case changedHere([String])
    case conflicts([SyncConflict])
    case savedHere(String)
    case notOnGitHub(String)

    public var errorDescription: String? {
        switch self {
        case .notSetUp:
            return "Sync isn't set up. To use a private GitHub repository: docklayout sync setup <owner>/<repository>"
        case .alreadySetUp(let name):
            return "Sync already uses \(name). To change it, run this first: docklayout sync off"
        case .badState(let path):
            return "Couldn't read the sync settings in \(path). Nothing was synced.\n"
                + "To start over: docklayout sync off, then docklayout sync setup <owner>/<repository>"
        case .unsafeFile(let path):
            return "\(path) isn't an ordinary file, or is too large. Nothing was synced."
        case .notALayout(let path):
            return "\(path) isn't a Dock layout saved by docklayout. Move it out of the folder, then sync again. Nothing was synced."
        case .tooLarge:
            return "There are too many layouts to sync: the limit is \(SyncSnapshot.maxLayouts) layouts"
                + " and \(SyncSnapshot.maxBytes >> 20) MB. Nothing was uploaded."
        case .noGitHubCLI:
            return "Sync needs the GitHub command line tool, gh. Install it from https://cli.github.com, then run: gh auth login"
        case .notSignedIn:
            return "GitHub didn't accept your sign-in. Run: gh auth login"
        case .unreachable:
            return "Couldn't reach GitHub. No layout here was changed. Check your connection and `gh auth status`, then sync again."
        case .timedOut:
            return "GitHub didn't answer in time. No layout here was changed. It's safe to sync again."
        case .refused(let status):
            return "GitHub refused (HTTP \(status)). The repository may not exist, or your sign-in may not have access to it."
        case .failed(let status):
            return "GitHub couldn't do that (HTTP \(status)). No layout here was changed. Try again later."
        case .unexpectedAnswer:
            return "GitHub gave an answer docklayout can't verify. No layout here was changed."
        case .invalidRepository(let name):
            return "Not a GitHub repository name: \(name)\nUse the form <owner>/<repository>."
        case .sourceRepository:
            return "That is docklayout's own source repository. Use a private repository kept only for your layouts."
        case .renamed(let old, let new):
            return "\(old) is called \(new) on GitHub. Nothing was uploaded.\n"
                + "If that is the repository you want: docklayout sync setup \(new)"
        case .notPrivate(let name):
            return "\(name) isn't private, so nothing was uploaded. Layouts hold file paths from your Mac."
        case .notDedicated(let name, let found):
            return "\(name) isn't kept only for layouts: \(found). Nothing was uploaded. Use a new private repository."
        case .badSnapshot(let reason):
            return "\(SyncSnapshot.path) on GitHub can't be used: \(reason). Nothing was changed here or there."
        case .snapshotGone:
            return "\(SyncSnapshot.path) is no longer on GitHub. Nothing was changed.\n"
                + "To upload the layouts here again: docklayout sync off, then docklayout sync setup <owner>/<repository>"
        case .changedOnGitHub:
            return "GitHub didn't take the upload, most likely because another Mac synced first. Nothing was overwritten. Sync again."
        case .changedHere(let names):
            return "Changed on this Mac during the sync, and kept as it is now: \(names.joined(separator: ", ")). Sync again."
        case .conflicts(let conflicts):
            return "Nothing was changed, here or on GitHub.\n" + conflicts.map(\.explanation).joined(separator: "\n")
        case .savedHere(let name):
            return "\(name) is already saved on this Mac. Rename it first, or run: docklayout sync"
        case .notOnGitHub(let name):
            return "GitHub has no layout \"\(name)\"."
        }
    }
}

/// A layout that can't be synced without losing one of two versions.
public enum SyncConflict: Equatable {
    /// `copy` is a free name for the version on this Mac.
    case edited(String, copy: String)
    case capitals(here: String, there: String)
    case capitalsHere([String])

    var explanation: String {
        switch self {
        case .edited(let name, let copy):
            return "\(name) differs here and on GitHub. To keep both:\n"
                + "  docklayout rename \(name) \(copy)\n  docklayout sync get \(name)"
        case .capitals(let here, let there):
            return "\(here) here and \(there) on GitHub differ only in capital letters. Use the same name:\n"
                + "  docklayout rename \(here) \(there)"
        case .capitalsHere(let names):
            return "\(names.joined(separator: " and ")) differ only in capital letters. Rename one of them."
        }
    }
}

public struct SyncReport: Equatable {
    public var uploaded: [String] = []
    public var downloaded: [String] = []
    /// Still on GitHub, but deleted or renamed on this Mac, so not brought back.
    public var deletedHere: [String] = []
    /// Still on this Mac, but removed from GitHub, so not uploaded again.
    public var deletedThere: [String] = []

    public init(
        uploaded: [String] = [], downloaded: [String] = [], deletedHere: [String] = [], deletedThere: [String] = []
    ) {
        self.uploaded = uploaded
        self.downloaded = downloaded
        self.deletedHere = deletedHere
        self.deletedThere = deletedThere
    }
}

/// What this Mac and GitHub last agreed on, in `sync.json`. It lets a sync tell
/// an edit from a conflict, and a deleted layout from one it hasn't seen yet.
struct SyncState: Codable, Equatable {
    static let currentVersion = 1

    var version = SyncState.currentVersion
    var repository: SyncRepository
    /// Fingerprints by layout name.
    var synced: [String: String] = [:]
}

/// Decides what a sync does, from this Mac, GitHub, and the last time they agreed.
struct SyncPlan {
    var uploads: [String: LayoutFile] = [:]
    var downloads: [String: LayoutFile] = [:]
    /// What to remember once the uploads are done. Downloads are added as they are written.
    var synced: [String: String] = [:]
    var report = SyncReport()

    init(
        here: [String: LayoutFile], there: [String: LayoutFile], synced base: [String: String],
        copyName: (String) -> String
    ) throws {
        var conflicts: [SyncConflict] = []
        for (_, names) in Dictionary(grouping: Set(here.keys).union(there.keys), by: { $0.lowercased() })
        where names.count > 1 {
            let mine = names.filter { here[$0] != nil }.sorted()
            if mine.count == 1, let other = names.first(where: { $0 != mine[0] }) {
                conflicts.append(.capitals(here: mine[0], there: other))
            } else {
                conflicts.append(.capitalsHere(mine))
            }
        }

        for name in Set(here.keys).union(there.keys).union(base.keys).sorted() {
            let last = base[name]
            switch (here[name], there[name]) {
            case (nil, nil):
                break
            case (let mine?, nil):
                synced[name] = last ?? mine.fingerprint
                if last == nil { uploads[name] = mine } else { report.deletedThere.append(name) }
            case (nil, let theirs?):
                synced[name] = last
                if last == nil { downloads[name] = theirs } else { report.deletedHere.append(name) }
            case (let mine?, let theirs?):
                if mine.fingerprint == theirs.fingerprint || theirs.fingerprint == last {
                    synced[name] = mine.fingerprint
                    if mine.fingerprint != theirs.fingerprint { uploads[name] = mine }
                } else if mine.fingerprint == last {
                    synced[name] = last
                    downloads[name] = theirs
                } else {
                    conflicts.append(.edited(name, copy: copyName(name)))
                }
            }
        }
        guard conflicts.isEmpty else {
            throw SyncError.conflicts(conflicts.sorted { $0.explanation < $1.explanation })
        }
        report.uploaded = uploads.keys.sorted()
        report.downloaded = downloads.keys.sorted()
    }
}

/// Keeps the saved layouts of several Macs in one private GitHub repository.
/// It only reads and writes layout files: the Dock itself is never touched.
///
/// Layout files are read and written under the lock every other change takes.
/// The lock is never held while waiting for GitHub, so each step that follows a
/// request first checks that nothing here changed in the meantime.
public struct LayoutSync {
    private let layouts: DockLayouts
    private let remote: SyncRemote
    private var store: LayoutStore { layouts.store }
    private var stateURL: URL { store.baseDirectory.appendingPathComponent("sync.json") }
    private var lastSyncURL: URL { store.baseDirectory.appendingPathComponent("last-sync") }

    public init(layouts: DockLayouts, github: GitHubTransport = GitHubCLI()) {
        self.layouts = layouts
        remote = SyncRemote(transport: github)
    }

    public static func validate(repository: String) throws {
        try SyncRemote.validate(name: repository)
    }

    /// Terminal consent text, also used to check the app's English wording.
    public static func setupWarning(for repository: String, fromMenu: Bool = false) -> String {
        let warning = """
        This keeps your saved layouts in \(repository) on GitHub, through your own gh sign-in.

        - `docklayout sync` uploads every saved layout. Layouts hold the paths of apps and
          folders on this Mac, your user name among them, and macOS bookmark data.
        - Anyone with access to the repository can read them. Git keeps every version that
          was uploaded, also after you delete a layout.
        - docklayout checks that the repository is private before each upload. It can't help
          if you make the repository public or share it later.

        Nothing is uploaded now, and only \(fromMenu ? "Sync Now or `docklayout sync`" : "`docklayout sync`") uploads later.
        """
        guard fromMenu else { return warning }
        return warning.replacingOccurrences(of: "\n  ", with: " ")
            .replacingOccurrences(of: "\n- ", with: "\n• ")
            .replacingOccurrences(of: "`", with: "")
    }

    /// Reads the atomically replaced local configuration without contacting GitHub.
    public func configuredRepository() throws -> String? {
        try readState()?.state.repository.name
    }

    /// Whether the GitHub command line tool was found.
    public var isGitHubAvailable: Bool { remote.transport.isAvailable }

    /// When this Mac last finished a sync, or nil if it hasn't yet.
    public func lastSynced() -> Date? {
        guard let text = try? String(contentsOf: lastSyncURL, encoding: .utf8) else { return nil }
        return ISO8601DateFormatter().date(from: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Synced layouts that were deleted or renamed on this Mac, without asking
    /// GitHub, so one may be gone from there too.
    public func deletedHere() -> [String] {
        guard let state = try? readState()?.state else { return [] }
        let here = Set(store.names().map { $0.lowercased() })
        return state.synced.keys.filter { !here.contains($0.lowercased()) }.sorted { $0.lowercased() < $1.lowercased() }
    }

    /// Checks the repository and remembers it. Uploads nothing.
    public func setUp(_ name: String) throws {
        let repository = try remote.find(name)
        _ = try remote.fetch(repository)
        try layouts.withDockLock {
            var state = try readState()?.state ?? SyncState(repository: repository)
            guard state.repository.id == repository.id else { throw SyncError.alreadySetUp(state.repository.name) }
            state.repository = repository
            try write(state)
        }
    }

    /// Forgets the repository. Layouts stay as they are, here and on GitHub.
    public func turnOff() throws {
        try layouts.withDockLock {
            guard unlink(stateURL.path) == 0 else {
                if errno == ENOENT { throw SyncError.notSetUp }
                throw SyncError.unsafeFile(stateURL.path)
            }
            unlink(lastSyncURL.path)
        }
    }

    /// Uploads what changed here and downloads what changed on GitHub.
    /// `wanted` is also downloaded if it was deleted here earlier.
    public func sync(bringingBack wanted: String? = nil) throws -> SyncReport {
        let start = try layouts.withDockLock { (try readState(), try layoutFiles()) }
        guard let (stateData, state) = start.0 else { throw SyncError.notSetUp }
        let here = start.1
        var base = state.synced
        if let wanted {
            try LayoutStore.validate(wanted)
            if let saved = here.keys.first(where: { $0.lowercased() == wanted.lowercased() }) {
                throw SyncError.savedHere(saved)
            }
            base[wanted] = nil
        }

        try remote.verify(state.repository)
        let snapshot = try remote.fetch(state.repository)
        guard snapshot != nil || state.synced.isEmpty else { throw SyncError.snapshotGone }
        let there = snapshot?.layouts ?? [:]
        if let wanted, there[wanted] == nil { throw SyncError.notOnGitHub(wanted) }
        var plan = try SyncPlan(here: here, there: there, synced: base, copyName: store.suggestedCopyName)

        if !plan.uploads.isEmpty {
            let merged = try SyncSnapshot.encode(there.merging(plan.uploads) { $1 })
            try layouts.withDockLock {
                let now = try layoutFiles()
                let changed = Set(here.keys).union(now.keys).filter { here[$0]?.fingerprint != now[$0]?.fingerprint }
                guard changed.isEmpty else { throw SyncError.changedHere(changed.sorted()) }
                guard try readState()?.data == stateData else { throw SyncError.changedHere(["sync settings"]) }
            }
            try remote.verify(state.repository)
            try remote.upload(merged, to: state.repository, replacing: snapshot?.sha)
        }

        return try layouts.withDockLock {
            guard try readState()?.data == stateData else { throw SyncError.changedHere(["sync settings"]) }
            let now = try layoutFiles()
            var skipped: [String] = []
            var failure: Error?
            for (name, file) in plan.downloads.sorted(by: { $0.key < $1.key }) {
                let clash = now.keys.contains { $0 != name && $0.lowercased() == name.lowercased() }
                if failure == nil, !clash, now[name]?.fingerprint == here[name]?.fingerprint {
                    do {
                        try store.writeFile(file.data, as: name)
                        plan.synced[name] = file.fingerprint
                        continue
                    } catch {
                        failure = error
                    }
                }
                skipped.append(name)
                plan.synced[name] = state.synced[name]
            }
            if plan.synced != state.synced {
                try write(SyncState(repository: state.repository, synced: plan.synced))
            }
            if let failure { throw failure }
            guard skipped.isEmpty else { throw SyncError.changedHere(skipped) }
            try? Data(ISO8601DateFormatter().string(from: Date()).utf8).write(to: lastSyncURL, options: .atomic)
            return plan.report
        }
    }

    private func layoutFiles() throws -> [String: LayoutFile] {
        let files: [String]
        do {
            files = try FileManager.default.contentsOfDirectory(atPath: store.layoutsDirectory.path)
        } catch CocoaError.fileReadNoSuchFile {
            return [:]
        }
        var layouts: [String: LayoutFile] = [:]
        for file in files where file.hasSuffix(".plist") && !file.hasPrefix(".") {
            let url = store.layoutsDirectory.appendingPathComponent(file)
            let name = String(file.dropLast(".plist".count))
            guard LayoutStore.isValidName(name), let data = try Self.readFile(url, limit: LayoutFile.maxBytes),
                  let layout = LayoutFile(data)
            else { throw SyncError.notALayout(url.path) }
            layouts[name] = layout
        }
        return layouts
    }

    private func readState() throws -> (data: Data, state: SyncState)? {
        guard let data = try Self.readFile(stateURL, limit: 1 << 20) else { return nil }
        guard let state = try? JSONDecoder().decode(SyncState.self, from: data),
              state.version == SyncState.currentVersion, state.repository.id > 0,
              (try? SyncRemote.validate(name: state.repository.name)) != nil,
              state.synced.keys.allSatisfy(LayoutStore.isValidName)
        else { throw SyncError.badState(stateURL.path) }
        return (data, state)
    }

    private func write(_ state: SyncState) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(state).write(to: stateURL, options: .atomic)
    }

    private static func readFile(_ url: URL, limit: Int) throws -> Data? {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            if errno == ENOENT { return nil }
            throw SyncError.unsafeFile(url.path)
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit
        else { throw SyncError.unsafeFile(url.path) }
        return try handle.read(upToCount: limit + 1) ?? Data()
    }
}
