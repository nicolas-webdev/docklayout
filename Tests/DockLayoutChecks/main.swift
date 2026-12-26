import DockLayoutCore
import Foundation
import os

final class FakeDock: DockBackend {
    var layout: Layout
    var applied = 0
    var restarts = 0
    var applyDelay: TimeInterval = 0
    var applyError: DockLayoutError?
    private(set) var mostAtOnce = 0
    private var inside = 0
    private let counter = NSLock()

    init(apps: [String], others: [String] = []) {
        layout = FakeDock.layout(apps: apps, others: others)
    }

    static func layout(apps: [String], others: [String] = []) -> Layout {
        func tiles(_ labels: [String]) -> [Any] {
            labels.map { label -> Any in
                label == "spacer"
                    ? ["tile-type": "spacer-tile", "tile-data": [String: Any]()]
                    : ["tile-type": "file-tile", "tile-data": ["file-label": label, "book": Data(label.utf8)]]
            }
        }
        return ["persistent-apps": tiles(apps), "persistent-others": tiles(others)]
    }

    func readLayout() throws -> Layout {
        layout.merging(["tilesize": 48, "autohide": true]) { current, _ in current }
    }

    func apply(_ layout: Layout) throws {
        if let applyError { throw applyError }
        counter.lock()
        inside += 1
        mostAtOnce = max(mostAtOnce, inside)
        counter.unlock()
        Thread.sleep(forTimeInterval: applyDelay)
        counter.lock()
        self.layout = layout
        applied += 1
        inside -= 1
        counter.unlock()
    }

    func restart() throws {
        restarts += 1
    }

    func set(apps: [String], others: [String] = []) {
        layout = FakeDock.layout(apps: apps, others: others)
    }
}

struct Fixture {
    let dock = FakeDock(apps: ["Safari", "spacer", "Mail"], others: ["Downloads"])
    let directory: URL
    let layouts: DockLayouts

    init(directory: URL) {
        self.directory = directory
        layouts = DockLayouts(store: LayoutStore(baseDirectory: directory), dock: dock)
    }
}

var issues: [String] = []

func expect(_ condition: Bool, _ message: String = "", file: StaticString = #file, line: UInt = #line) {
    if !condition {
        issues.append("line \(line)\(message.isEmpty ? "" : ": \(message)")")
    }
}

func expect<E: Error & Equatable>(throws expected: E, line: UInt = #line, _ body: () throws -> Void) {
    do {
        try body()
        issues.append("line \(line): expected \(expected) to be thrown")
    } catch let error as E where error == expected {
    } catch {
        issues.append("line \(line): expected \(expected), got \(error)")
    }
}

var checks: [(String, (Fixture) throws -> Void)] = []
func check(_ name: String, _ body: @escaping (Fixture) throws -> Void) {
    checks.append((name, body))
}

check("name validation") { _ in
    for good in ["Work", "a", "home-2", "x.y_z", String(repeating: "a", count: 64)] {
        expect(LayoutStore.isValidName(good), good)
    }
    for bad in ["", "-work", ".hidden", "has space", "a/b", "émoji", String(repeating: "a", count: 65)] {
        expect(!LayoutStore.isValidName(bad), bad)
    }
}

check("DOCKLAYOUT_DIR override") { _ in
    let store = LayoutStore(environment: ["DOCKLAYOUT_DIR": "/tmp/somewhere"])
    expect(store.layoutsDirectory.path == "/tmp/somewhere/layouts")
}

check("save stores only layout keys and lists sorted") { f in
    try f.layouts.save("work")
    try f.layouts.save("Alpha")
    expect(f.layouts.names() == ["Alpha", "work"])
    let saved = try f.layouts.store.read("work")
    expect(Set(saved.keys) == Set(layoutKeys))
    expect(layoutsEqual(saved, f.dock.layout))
}

check("save rejects a case-insensitive clash") { f in
    try f.layouts.save("Work")
    expect(throws: DockLayoutError.nameTaken(existing: "Work")) { try f.layouts.save("work") }
    try f.layouts.save("Work")
}

check("active name tracks the Dock") { f in
    expect(f.layouts.activeNames().isEmpty)
    try f.layouts.save("Work")
    expect(f.layouts.activeNames() == ["Work"])
    f.dock.set(apps: ["Safari"])
    expect(f.layouts.activeNames().isEmpty)
    try f.layouts.save("Minimal")
    expect(f.layouts.activeNames() == ["Minimal"])
}

check("different bookmark data breaks the match") { f in
    try f.layouts.save("Work")
    var changed = f.dock.layout
    var apps = changed["persistent-apps"] as! [[String: Any]]
    var tile = apps[0]["tile-data"] as! [String: Any]
    tile["book"] = Data("moved".utf8)
    apps[0]["tile-data"] = tile
    changed["persistent-apps"] = apps
    f.dock.layout = changed
    expect(f.layouts.activeNames().isEmpty)
}

check("load backs up, then applies") { f in
    try f.layouts.save("Work")
    f.dock.set(apps: ["Xcode"])
    try f.layouts.load("Work")
    expect(f.dock.applied == 1)
    expect(f.layouts.activeNames() == ["Work"])
    expect(f.layouts.store.backups().count == 1)
    let backup = try f.layouts.store.readBackup(f.layouts.store.backups()[0])
    expect(layoutsEqual(backup, FakeDock.layout(apps: ["Xcode"])))
}

check("loading the layout the Dock already has changes nothing") { f in
    try f.layouts.save("Work")
    expect(try f.layouts.load("Work") == .alreadyCurrent)
    expect(f.dock.applied == 0, "the Dock was restarted")
    expect(f.layouts.store.backups().isEmpty, "a backup was written")

    f.dock.set(apps: ["Mail", "spacer", "Safari"], others: ["Downloads"])
    expect(try f.layouts.load("Work") == .switched)
    expect(f.dock.applied == 1)
    expect(f.layouts.store.backups().count == 1)
}

check("an older backup can be restored, and undone") { f in
    let start = Date(timeIntervalSinceNow: -60)
    for (index, app) in ["One", "Two", "Three"].enumerated() {
        try f.layouts.store.backup(FakeDock.layout(apps: [app]), at: start.addingTimeInterval(Double(index)))
    }
    let before = f.dock.layout
    let backups = f.layouts.backups()
    expect(backups.map(\.date) == backups.map(\.date).sorted(by: >), "not newest first")
    expect(try f.layouts.restore(backups[2]) == .switched)
    expect(layoutsEqual(f.dock.layout, FakeDock.layout(apps: ["One"])))
    expect(layoutsEqual(try f.layouts.store.readBackup(f.layouts.backups()[0].url), before))
    expect(try f.layouts.restore(backups[2]) == .alreadyCurrent)
    expect(f.layouts.backups().count == 4)
    try f.layouts.undo()
    expect(layoutsEqual(f.dock.layout, before))
}

check("a failed restore keeps the chosen backup") { f in
    let start = Date(timeIntervalSinceNow: -60)
    for index in 0..<LayoutStore.backupsKept {
        try f.layouts.store.backup(FakeDock.layout(apps: ["\(index)"]), at: start.addingTimeInterval(Double(index)))
    }
    let oldest = f.layouts.backups().last!
    f.dock.applyError = .dockWriteFailed
    expect(throws: DockLayoutError.dockWriteFailed) { try f.layouts.restore(oldest) }
    f.dock.applyError = nil
    try f.layouts.restore(oldest)
    expect(layoutsEqual(f.dock.layout, FakeDock.layout(apps: ["0"])))
}

check("restoring a backup that is gone changes nothing") { f in
    try f.layouts.store.backup(FakeDock.layout(apps: ["One"]))
    let backup = f.layouts.backups()[0]
    try FileManager.default.removeItem(at: backup.url)
    expect(throws: DockLayoutError.backupGone) { try f.layouts.restore(backup) }
    expect(f.dock.applied == 0)
    expect(f.layouts.backups().isEmpty)
}

check("backup titles are distinct across a clock change and within a second") { _ in
    let dates = ["2026-11-01T05:30:00Z", "2026-11-01T06:30:00Z", "2026-11-01T06:30:00Z"]
        .map { ISO8601DateFormatter().date(from: $0)! }
    let titles = Backup.titles(
        for: dates.reversed().map { Backup(url: URL(fileURLWithPath: "/x"), date: $0) },
        locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "America/New_York")!
    )
    expect(Set(titles).count == 3, "\(titles)")
    expect(titles[0].hasSuffix("(2)") && titles[1].contains("EST") && titles[2].contains("EDT"), "\(titles)")
}

check("a copied backup is dated by its name") { f in
    let taken = Date(timeIntervalSince1970: 1_700_000_000)
    let url = try f.layouts.store.backup(FakeDock.layout(apps: ["One"]), at: taken)
    try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    expect(f.layouts.backups()[0].date == taken)
}

check("loading a missing layout changes nothing") { f in
    expect(throws: DockLayoutError.notFound("Nope")) { try f.layouts.load("Nope") }
    expect(f.dock.applied == 0)
    expect(f.layouts.store.backups().isEmpty)
}

check("undo toggles between the last two Docks") { f in
    expect(throws: DockLayoutError.nothingToUndo) { try f.layouts.undo() }
    try f.layouts.save("Work")
    f.dock.set(apps: ["Xcode"])
    try f.layouts.load("Work")
    try f.layouts.undo()
    expect(layoutsEqual(f.dock.layout, FakeDock.layout(apps: ["Xcode"])))
    try f.layouts.undo()
    expect(f.layouts.activeNames() == ["Work"])
}

check("backups within one second sort in order") { f in
    let now = Date()
    let first = try f.layouts.store.backup(FakeDock.layout(apps: ["One"]), at: now)
    let second = try f.layouts.store.backup(FakeDock.layout(apps: ["Two"]), at: now)
    expect(f.layouts.store.backups().map(\.lastPathComponent) == [first.lastPathComponent, second.lastPathComponent])
}

check("a burst of backups in one second keeps the newest ten, in order") { f in
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    for index in 0..<13 {
        try f.layouts.store.backup(FakeDock.layout(apps: ["\(index)"]), at: now)
    }
    let kept = try f.layouts.store.backups().map { try f.layouts.store.readBackup($0) }
    expect(kept.count == LayoutStore.backupsKept)
    for (layout, index) in zip(kept, 3..<13) {
        expect(layoutsEqual(layout, FakeDock.layout(apps: ["\(index)"])), "position of \(index)")
    }
}

check("backups stay in order when local time goes backwards") { f in
    let original = NSTimeZone.default
    defer { NSTimeZone.default = original }
    NSTimeZone.default = TimeZone(identifier: "America/New_York")!
    let beforeChange = ISO8601DateFormatter().date(from: "2026-11-01T05:30:00Z")! // 1:30 EDT
    let afterChange = ISO8601DateFormatter().date(from: "2026-11-01T06:10:00Z")! // 1:10 EST
    try f.layouts.store.backup(FakeDock.layout(apps: ["Older"]), at: beforeChange)
    try f.layouts.store.backup(FakeDock.layout(apps: ["Newer"]), at: afterChange)
    try f.layouts.undo()
    expect(layoutsEqual(f.dock.layout, FakeDock.layout(apps: ["Newer"])))
}

check("backups are pruned to ten") { f in
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    for index in 0..<13 {
        try f.layouts.store.backup(FakeDock.layout(apps: ["\(index)"]), at: start.addingTimeInterval(Double(index)))
    }
    let backups = f.layouts.store.backups()
    expect(backups.count == LayoutStore.backupsKept)
    expect(layoutsEqual(try f.layouts.store.readBackup(backups.last!), FakeDock.layout(apps: ["12"])))
}

check("delete") { f in
    try f.layouts.save("Work")
    try f.layouts.delete("Work")
    expect(f.layouts.names() == [])
    expect(throws: DockLayoutError.notFound("Work")) { try f.layouts.delete("Work") }
}

check("reads layouts written by the 0.2 Python tool") { f in
    let legacy = FakeDock.layout(apps: ["Finder", "spacer"])
    let data = try PropertyListSerialization.data(fromPropertyList: legacy, format: .binary, options: 0)
    try FileManager.default.createDirectory(at: f.layouts.store.layoutsDirectory, withIntermediateDirectories: true)
    try data.write(to: f.layouts.store.url(for: "Old"))
    expect(layoutsEqual(try f.layouts.store.read("Old"), legacy))
}

check("name clashes are found ignoring case") { f in
    try f.layouts.save("Work")
    expect(f.layouts.store.existingName(matching: "work") == "Work")
    expect(f.layouts.store.existingName(matching: "WORK") == "Work")
    expect(f.layouts.store.existingName(matching: "Home") == nil)
}

check("restart-dock goes through the backend") { f in
    try f.layouts.restartDock()
    expect(f.dock.restarts == 1)
}

check("switches from two callers never overlap") { f in
    let names = ["One", "Two", "Three", "Four"]
    for name in names {
        try f.layouts.store.write(FakeDock.layout(apps: [name]), as: name)
    }
    f.dock.applyDelay = 0.2
    let other = DockLayouts(store: LayoutStore(baseDirectory: f.directory), dock: f.dock)
    let group = DispatchGroup()
    let errors = OSAllocatedUnfairLock(initialState: [Error]())
    for (caller, name) in zip([f.layouts, other, f.layouts, other], names) {
        DispatchQueue.global().async(group: group) {
            do {
                _ = try caller.load(name)
            } catch {
                errors.withLock { $0.append(error) }
            }
        }
    }
    group.wait()
    let failures = errors.withLock { $0 }
    expect(failures.isEmpty, "\(failures)")
    expect(f.dock.applied == 4)
    expect(f.dock.mostAtOnce == 1, "\(f.dock.mostAtOnce) switches ran at once")
}

func writeOldLayout(_ name: String, in store: LayoutStore, apps: [String] = ["Finder", "spacer"]) throws -> Data {
    let old = FakeDock.layout(apps: apps, others: ["Downloads"]).merging(["version": 1]) { current, _ in current }
    let data = try PropertyListSerialization.data(fromPropertyList: old, format: .xml, options: 0)
    try FileManager.default.createDirectory(at: store.layoutsDirectory, withIntermediateDirectories: true)
    try data.write(to: store.url(for: name))
    return data
}

func filesOnDisk(_ f: Fixture) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: f.layouts.store.layoutsDirectory.path).sorted()
}

check("duplicate and rename keep an old layout's bytes and never touch the Dock") { f in
    let original = try writeOldLayout("Full", in: f.layouts.store)
    try f.layouts.duplicate("Full", as: "Focus")
    expect(try filesOnDisk(f) == ["Focus.plist", "Full.plist"])
    expect(try Data(contentsOf: f.layouts.store.url(for: "Focus")) == original)
    try f.layouts.rename("Focus", to: "Compact")
    expect(try filesOnDisk(f) == ["Compact.plist", "Full.plist"])
    expect(try Data(contentsOf: f.layouts.store.url(for: "Compact")) == original)
    expect(f.dock.applied == 0 && f.dock.restarts == 0)
    expect(f.layouts.backups().isEmpty)
}

check("duplicate and rename never overwrite a layout, whatever the case") { f in
    let full = try writeOldLayout("Full", in: f.layouts.store)
    let focus = try writeOldLayout("Focus", in: f.layouts.store, apps: ["Notes"])
    for taken in ["Focus", "focus", "FOCUS"] {
        expect(throws: DockLayoutError.nameTaken(existing: "Focus")) { try f.layouts.duplicate("Full", as: taken) }
        expect(throws: DockLayoutError.nameTaken(existing: "Focus")) { try f.layouts.rename("Full", to: taken) }
    }
    expect(throws: DockLayoutError.nameTaken(existing: "Full")) { try f.layouts.duplicate("Full", as: "full") }
    expect(throws: DockLayoutError.nameTaken(existing: "Full")) { try f.layouts.rename("Full", to: "Full") }
    expect(try filesOnDisk(f) == ["Focus.plist", "Full.plist"])
    expect(try Data(contentsOf: f.layouts.store.url(for: "Full")) == full)
    expect(try Data(contentsOf: f.layouts.store.url(for: "Focus")) == focus)
}

check("a file the list doesn't show is not overwritten either") { f in
    try f.layouts.save("Full")
    try FileManager.default.createDirectory(at: f.layouts.store.url(for: "Odd"), withIntermediateDirectories: true)
    expect(throws: DockLayoutError.nameTaken(existing: "Odd")) { try f.layouts.duplicate("Full", as: "Odd") }
    expect(throws: DockLayoutError.nameTaken(existing: "Odd")) { try f.layouts.rename("Full", to: "Odd") }
    expect(try filesOnDisk(f) == ["Full.plist", "Odd.plist"])
}

check("rename can change only the case") { f in
    let original = try writeOldLayout("focus", in: f.layouts.store)
    try f.layouts.rename("focus", to: "Focus")
    expect(try filesOnDisk(f) == ["Focus.plist"])
    expect(f.layouts.names() == ["Focus"])
    expect(try Data(contentsOf: f.layouts.store.url(for: "Focus")) == original)
}

check("duplicate and rename reject bad, missing and unreadable layouts") { f in
    try f.layouts.save("Full")
    expect(throws: DockLayoutError.invalidName("a/b")) { try f.layouts.duplicate("Full", as: "a/b") }
    expect(throws: DockLayoutError.invalidName("")) { try f.layouts.rename("Full", to: "") }
    expect(throws: DockLayoutError.invalidName("../x")) { try f.layouts.rename("../x", to: "Ok") }
    expect(throws: DockLayoutError.notFound("Gone")) { try f.layouts.duplicate("Gone", as: "New") }
    expect(throws: DockLayoutError.notFound("Gone")) { try f.layouts.rename("Gone", to: "New") }
    expect(throws: DockLayoutError.notFound("Gone")) { _ = try f.layouts.preview("Gone") }
    try Data("not a plist".utf8).write(to: f.layouts.store.url(for: "Broken"))
    var failures = 0
    do { try f.layouts.duplicate("Broken", as: "Copy") } catch { failures += 1 }
    do { _ = try f.layouts.preview("Broken") } catch { failures += 1 }
    expect(failures == 2, "a broken file is reported, not copied or shown as empty")
    expect(try filesOnDisk(f) == ["Broken.plist", "Full.plist"])
}

check("problems with a new name are known before saving it") { f in
    try f.layouts.save("Full")
    try f.layouts.save("Focus")
    let store = f.layouts.store
    expect(store.problem(withNewName: "Compact") == nil)
    expect(store.problem(withNewName: "two words") == .invalidName("two words"))
    expect(store.problem(withNewName: "full") == .nameTaken(existing: "Full"))
    expect(store.problem(withNewName: "FULL", renaming: "Full") == nil)
    expect(store.problem(withNewName: "Full", renaming: "Full") == .nameTaken(existing: "Full"))
    expect(store.problem(withNewName: "focus", renaming: "Full") == .nameTaken(existing: "Focus"))
}

check("suggested copy names are free and valid") { f in
    try f.layouts.save("Full")
    expect(f.layouts.store.suggestedCopyName(of: "Full") == "Full-copy")
    try f.layouts.save("full-COPY")
    expect(f.layouts.store.suggestedCopyName(of: "Full") == "Full-copy-2")
    let long = String(repeating: "a", count: 64)
    let suggestion = f.layouts.store.suggestedCopyName(of: long)
    expect(LayoutStore.isValidName(suggestion) && suggestion.hasSuffix("-copy"), suggestion)
}

check("every layout matching the Dock is active, so a copy doesn't take over") { f in
    try f.layouts.save("Full")
    try f.layouts.duplicate("Full", as: "Copy")
    expect(f.layouts.activeNames() == ["Copy", "Full"])
    f.dock.set(apps: ["Safari"])
    expect(f.layouts.activeNames() == [])
}

check("managing layouts waits for a switch in progress") { f in
    try f.layouts.store.write(FakeDock.layout(apps: ["Notes"]), as: "Focus")
    try f.layouts.save("Full")
    try f.layouts.save("Old")
    f.dock.applyDelay = 0.4
    let other = DockLayouts(store: LayoutStore(baseDirectory: f.directory), dock: f.dock)
    let actions: [(String, () throws -> Void)] = [
        ("duplicate", { try other.duplicate("Full", as: "Copy") }),
        ("rename", { try other.rename("Full", to: "Everything") }),
        ("delete", { try other.delete("Old") }),
    ]
    for (index, (name, action)) in actions.enumerated() {
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group) { _ = try? f.layouts.undoOrLoad("Focus") }
        Thread.sleep(forTimeInterval: 0.1)
        try action()
        expect(f.dock.applied == index + 1, "\(name) ran before the switch finished")
        group.wait()
    }
}

extension DockLayouts {
    func undoOrLoad(_ name: String) throws {
        if try load(name) == .alreadyCurrent { try undo() }
    }
}

check("preview lists apps and folders in Dock order, with spacers labelled") { f in
    let here = f.directory.appendingPathComponent("Here.app", isDirectory: true)
    try FileManager.default.createDirectory(at: here, withIntermediateDirectories: true)
    func tile(_ type: String, _ data: [String: Any]) -> [String: Any] { ["tile-type": type, "tile-data": data] }
    func file(_ url: URL) -> [String: Any] { ["_CFURLString": url.absoluteString, "_CFURLStringType": 15] }
    let layout: Layout = [
        "persistent-apps": [
            tile("file-tile", ["file-label": "Here", "file-data": file(here)]),
            tile("spacer-tile", [:]),
            tile("file-tile", ["file-label": "Gone", "file-data": file(URL(fileURLWithPath: "/nowhere/Gone.app"))]),
            tile("small-spacer-tile", [:]),
            tile("flex-spacer-tile", ["file-label": " "]),
            tile("file-tile", ["file-data": ["_CFURLString": here.path, "_CFURLStringType": 0]]),
            tile("file-tile", ["file-label": "No path"]),
            tile("mystery-tile", [:]),
            "junk",
        ] as [Any],
        "persistent-others": [
            tile("directory-tile", ["file-label": "Stuff", "file-data": file(f.directory)]),
            tile("url-tile", ["label": "Site", "url": ["_CFURLString": "https://example.com", "_CFURLStringType": 15]]),
        ],
    ]
    try f.layouts.store.write(layout, as: "Full")
    let preview = try f.layouts.preview("Full")
    expect(preview.apps.map(\.label) == [
        "Here", "Spacer", "Gone", "Small spacer", "Flexible spacer", "Here", "No path", "[mystery-tile]", "[item]",
    ], "\(preview.apps.map(\.label))")
    expect(preview.apps.map(\.kind) == [.app, .spacer, .app, .spacer, .spacer, .app, .app, .unknown, .unknown])
    expect(preview.apps.map(\.isMissing) == [false, false, true, false, false, false, false, false, false])
    expect(preview.others.map(\.label) == ["Stuff", "Site"])
    expect(preview.others.map(\.kind) == [.folder, .link])
    expect(preview.others.allSatisfy { !$0.isMissing })
}

check("preview finds an app that moved through its bookmark, as the Dock does") { f in
    let before = f.directory.appendingPathComponent("Before.app", isDirectory: true)
    try FileManager.default.createDirectory(at: before, withIntermediateDirectories: true)
    let book = try before.bookmarkData()
    try FileManager.default.moveItem(at: before, to: f.directory.appendingPathComponent("After.app"))
    let data: [String: Any] = [
        "file-label": "Moved", "book": book,
        "file-data": ["_CFURLString": before.absoluteString, "_CFURLStringType": 15],
    ]
    let item = LayoutPreview(["persistent-apps": [["tile-type": "file-tile", "tile-data": data]]]).apps.first
    expect(item?.isMissing == false && item?.location?.lastPathComponent == "After.app")
}

check("preview changes nothing, even for the layout on the Dock") { f in
    try f.layouts.save("Full")
    let before = try FileManager.default.subpathsOfDirectory(atPath: f.directory.path).sorted()
    let preview = try f.layouts.preview("Full")
    expect(preview.apps.map(\.label) == ["Safari", "Spacer", "Mail"])
    expect(f.dock.applied == 0 && f.dock.restarts == 0)
    expect(try FileManager.default.subpathsOfDirectory(atPath: f.directory.path).sorted() == before)
}

check("a gh that hangs, floods or misbehaves is stopped") { f in
    let tool = f.directory.appendingPathComponent("gh")
    try FileManager.default.createDirectory(at: f.directory, withIntermediateDirectories: true)
    func send(_ script: String, body: Data? = nil) throws -> GitHubResponse {
        try "#!/bin/sh\n\(script)\n".write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        return try GitHubCLI(environment: ["PATH": "relative:\(f.directory.path):/usr/bin:/bin"], timeout: 1)
            .send(body == nil ? "GET" : "PUT", "x", body: body)
    }
    let started = Date()
    expect(throws: SyncError.timedOut) { _ = try send("exec sleep 30") }
    expect(throws: SyncError.timedOut) { _ = try send("trap '' TERM; while :; do sleep 0.1; done") }
    expect(throws: SyncError.timedOut) { _ = try send("exec >&-; exec sleep 30") }
    expect(Date().timeIntervalSince(started) < 10)
    expect(throws: SyncError.unreachable) { _ = try send("exit 1") }
    expect(throws: SyncError.notSignedIn) { _ = try send("exit 4") }
    expect(throws: SyncError.unexpectedAnswer) { _ = try send("echo hello") }
    expect(throws: SyncError.unexpectedAnswer) { _ = try send(#"printf 'HTTP/2.0 200 OK\nA: b\r\n\r\n{'; exit 1"#) }
    let refused = try send(#"printf 'HTTP/2.0 403 Forbidden\nA: b\r\n\r\n{}'; exit 1"#, body: Data(count: 1 << 20))
    expect(refused.status == 403 && refused.body == Data("{}".utf8))
    expect(throws: SyncError.noGitHubCLI) {
        _ = try GitHubCLI(environment: ["PATH": "relative:/var/empty"]).send("GET", "x", body: nil)
    }
}

check("delete and a changed overwrite discard the old file, an identical save doesn't") { f in
    var discarded: [(name: String, data: Data)] = []
    let layouts = DockLayouts(store: LayoutStore(baseDirectory: f.directory) { url in
        discarded.append((url.lastPathComponent, try Data(contentsOf: url)))
        try FileManager.default.removeItem(at: url)
    }, dock: f.dock)
    expect(try layouts.save("Work") == .saved)
    expect(try layouts.save("Work") == .saved)
    expect(discarded.isEmpty, "an identical layout was discarded")
    let old = try Data(contentsOf: layouts.store.url(for: "Work"))

    f.dock.set(apps: ["Xcode"])
    expect(try layouts.save("Work") == .replaced)
    let name = discarded.first?.name ?? ""
    expect(name.range(of: #"^Work-replaced-\d{8}-\d{6}\.plist$"#, options: .regularExpression) != nil, name)
    expect(discarded.map(\.data) == [old])
    expect(layoutsEqual(try layouts.store.read("Work"), f.dock.layout))

    try layouts.delete("Work")
    expect(discarded.map(\.name) == [name, "Work.plist"])
    expect(try filesOnDisk(f).isEmpty)

    // The discarded file can go back into the layouts folder as it is.
    try layouts.save(String(repeating: "a", count: 64))
    f.dock.set(apps: ["Mail"])
    expect(try layouts.save(String(repeating: "a", count: 64)) == .replaced)
    let long = (discarded.last?.name ?? "") as NSString
    expect(LayoutStore.isValidName(long.deletingPathExtension) && long.length == 64 + ".plist".count, long as String)
}

check("nothing changes if the Trash refuses") { f in
    struct Refused: Error, Equatable {}
    try f.layouts.save("Work")
    try f.layouts.createGroup("Office")
    try f.layouts.moveLayout("Work", toGroup: "Office")
    let old = try Data(contentsOf: f.layouts.store.url(for: "Work"))
    let files = try FileManager.default.subpathsOfDirectory(atPath: f.directory.path).sorted()
    let layouts = DockLayouts(store: LayoutStore(baseDirectory: f.directory) { _ in throw Refused() }, dock: f.dock)
    f.dock.set(apps: ["Xcode"])
    expect(throws: Refused()) { try layouts.save("Work") }
    expect(throws: Refused()) { try layouts.delete("Work") }
    expect(try Data(contentsOf: f.layouts.store.url(for: "Work")) == old)
    expect(try FileManager.default.subpathsOfDirectory(atPath: f.directory.path).sorted() == files)
    expect(f.layouts.store.groupedLayouts().groups.first?.layouts == ["Work"])
}

check("a difference names what is added and removed, and counts repeats") { _ in
    func preview(_ apps: [String], _ others: [String] = []) -> LayoutPreview {
        LayoutPreview(FakeDock.layout(apps: apps, others: others))
    }
    let work = preview(["Safari", "spacer", "Mail"], ["Downloads"])
    let changed = LayoutDifference(from: work, to: preview(["Figma", "Safari", "Safari"], ["Downloads", "Projects"]))
    expect(changed.added == ["Figma", "Safari", "Projects"], "\(changed.added)")
    expect(changed.removed == ["Mail"], "\(changed.removed)")
    expect(!changed.isReordered)
    for same in [preview(["Mail", "spacer", "Safari"], ["Downloads"]), preview(["Safari", "Mail"], ["Downloads"])] {
        let difference = LayoutDifference(from: work, to: same)
        expect(difference.added.isEmpty && difference.removed.isEmpty && difference.isReordered)
    }
    let none = LayoutDifference(from: work, to: work)
    expect(none.added.isEmpty && none.removed.isEmpty && !none.isReordered)
}

check("a backup summary names its matches, and says when it can't be read") { f in
    try f.layouts.save("Work")
    try f.layouts.duplicate("Work", as: "Copy")
    try f.layouts.store.backup(f.dock.layout, at: Date(timeIntervalSinceNow: -60))
    try f.layouts.store.backup(FakeDock.layout(apps: ["spacer", "Xcode"]))
    let backups = f.layouts.backups()
    let known = f.layouts.summary(of: backups[1])
    expect(known.matches == ["Copy", "Work"] && known.preview?.apps.count == 3)
    let other = f.layouts.summary(of: backups[0], fallbackLabel: { _ in "Gap" })
    expect(other.matches.isEmpty && other.preview?.apps.map(\.label) == ["Gap", "Xcode"])
    try Data("not a plist".utf8).write(to: backups[0].url)
    expect(f.layouts.summary(of: backups[0]) == BackupSummary(matches: [], preview: nil))
}

check("the live preview shows the Dock and changes nothing") { f in
    let preview = try f.layouts.livePreview(fallbackLabel: { _ in "Gap" })
    expect(preview.apps.map(\.label) == ["Safari", "Gap", "Mail"] && preview.others.map(\.label) == ["Downloads"])
    expect(f.dock.applied == 0 && f.dock.restarts == 0)
}

/// A private repository that holds nothing yet.
struct EmptyGitHub: GitHubTransport {
    var isOffline = false

    func send(_ method: String, _ path: String, body: Data?) throws -> GitHubResponse {
        if isOffline { throw SyncError.unreachable }
        if path.hasSuffix("/git/trees/HEAD") {
            return GitHubResponse(status: 409, body: Data(#"{"message": "Git Repository is empty."}"#.utf8))
        }
        let answer: [String: Any] = [
            "id": 41, "full_name": "me/docks", "html_url": "https://github.com/me/docks",
            "private": true, "visibility": "private", "fork": false,
        ]
        return GitHubResponse(status: 200, body: try JSONSerialization.data(withJSONObject: answer))
    }
}

check("the last sync is remembered when it succeeds, and forgotten with the repository") { f in
    let sync = LayoutSync(layouts: f.layouts, github: EmptyGitHub())
    try sync.setUp("me/docks")
    expect(sync.lastSynced() == nil, "setting up isn't a sync")
    expect(throws: SyncError.unreachable) {
        _ = try LayoutSync(layouts: f.layouts, github: EmptyGitHub(isOffline: true)).sync()
    }
    expect(sync.lastSynced() == nil, "a failed sync was remembered")
    _ = try sync.sync()
    expect(sync.lastSynced().map { abs($0.timeIntervalSinceNow) < 60 } == true)
    try sync.turnOff()
    expect(sync.lastSynced() == nil)

    try sync.setUp("me/docks")
    let file = f.directory.appendingPathComponent("last-sync")
    try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
    _ = try sync.sync()
    expect(sync.lastSynced() == nil, "a date that can't be written doesn't fail the sync")
}

check("layouts deleted here are listed without asking GitHub") { f in
    let sync = LayoutSync(layouts: f.layouts, github: EmptyGitHub(isOffline: true))
    expect(sync.deletedHere().isEmpty)
    try f.layouts.save("Work")
    let state = #"{"version": 1, "repository": {"id": 41, "name": "me/docks"}, "synced": {"work": "a", "play": "b", "Home": "c"}}"#
    let file = f.directory.appendingPathComponent("sync.json")
    try Data(state.utf8).write(to: file)
    expect(sync.deletedHere() == ["Home", "play"], "\(sync.deletedHere())")
    try Data("{".utf8).write(to: file)
    expect(sync.deletedHere().isEmpty)
}

check("gh is available only when it is on the path") { f in
    let tool = f.directory.appendingPathComponent("gh")
    try FileManager.default.createDirectory(at: f.directory, withIntermediateDirectories: true)
    let github = GitHubCLI(environment: ["PATH": "relative:\(f.directory.path)"])
    expect(!github.isAvailable)
    expect(!LayoutSync(layouts: f.layouts, github: github).isGitHubAvailable)
    try Data("#!/bin/sh\n".utf8).write(to: tool)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
    expect(github.isAvailable)
    expect(LayoutSync(layouts: f.layouts, github: EmptyGitHub()).isGitHubAvailable, "the default is available")
}

check("suggestions are close, and none is better than a wild guess") { _ in
    let commands = ["load", "undo", "save", "list", "show", "delete", "rename", "sync"]
    for (typed, meant) in [("laod", "load"), ("lod", "load"), ("SAVE", "save"), ("dlete", "delete"), ("renmae", "rename")] {
        expect(Suggestion.closest(to: typed, in: commands) == meant, typed)
    }
    for typed in ["", "x", "nonsense", "remove"] {
        expect(Suggestion.closest(to: typed, in: commands) == nil, typed)
    }
    expect(Suggestion.closest(to: "Work", in: []) == nil)
}

var failed = 0
for (name, body) in checks {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("docklayout-checks-\(UUID().uuidString)", isDirectory: true)
    issues = []
    do {
        try body(Fixture(directory: directory))
    } catch {
        issues.append("threw \(error)")
    }
    try? FileManager.default.removeItem(at: directory)
    if issues.isEmpty {
        print("✔ \(name)")
    } else {
        failed += 1
        print("✘ \(name)")
        issues.forEach { print("    \($0)") }
    }
}
print(failed == 0 ? "\(checks.count) checks passed" : "\(failed) of \(checks.count) checks failed")
exit(failed == 0 ? 0 : 1)
