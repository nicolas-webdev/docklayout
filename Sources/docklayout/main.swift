import DockLayoutCore
import Foundation

/// One way to run docklayout, as the help shows it.
struct Command {
    let usage: String
    let summary: String

    /// The words typed as they are: ["sync", "get"] for "sync get <name>".
    var words: [String] {
        Array(usage.split(separator: " ").map(String.init).prefix { !$0.hasPrefix("<") && !$0.hasPrefix("[") })
    }

    var row: String {
        let command = "docklayout \(usage)"
        let gap = command.count < 27
            ? String(repeating: " ", count: 27 - command.count)
            : "\n" + String(repeating: " ", count: 29)
        return "  \(command)\(gap)\(summary)"
    }
}

let sections: [(title: String, commands: [Command])] = [
    ("Switch", [
        Command(usage: "", summary: "Pick a layout and switch to it"),
        Command(usage: "load <name>", summary: "Switch to a saved layout"),
        Command(usage: "undo", summary: "Restore the Dock from before the last switch"),
        Command(usage: "active", summary: "Print each layout that matches the Dock right now"),
    ]),
    ("Manage layouts", [
        Command(usage: "save <name>", summary: "Snapshot the current Dock"),
        Command(usage: "list", summary: "List saved layouts"),
        Command(usage: "show [name]", summary: "Print a layout, or the live Dock"),
        Command(usage: "duplicate <name> <new-name>", summary: "Copy a saved layout"),
        Command(usage: "rename <name> <new-name>", summary: "Rename a saved layout"),
        Command(usage: "delete <name>", summary: "Move a saved layout to the Trash"),
    ]),
    ("Sync", [
        Command(usage: "sync", summary: "Exchange layouts with your private GitHub repository"),
        Command(usage: "sync setup <owner>/<repository>", summary: "Choose the repository to keep layouts in"),
        Command(usage: "sync status", summary: "Print the repository and the last sync"),
        Command(usage: "sync get <name>", summary: "Sync, and bring back a layout deleted on this Mac"),
        Command(usage: "sync off", summary: "Forget the repository"),
    ]),
    ("Other", [
        Command(usage: "raycast", summary: "Write Raycast scripts for the saved layouts"),
        Command(usage: "restart-dock", summary: "Start the Dock again if it isn't showing"),
        Command(usage: "help", summary: "Print this help"),
    ]),
]

let usage = "docklayout \(DockLayoutVersion.current)\n\n"
    + sections.map { "\($0.title):\n" + $0.commands.map(\.row).joined(separator: "\n") + "\n\n" }.joined()
    + """
    For one command, run: docklayout <command> --help
    Layouts are stored in ~/.config/docklayout/layouts.

    """

let helpHint = "Run docklayout help for all commands."

/// Every way to run the command in `args`: one for "sync get", all five for "sync".
func commands(matching args: [String]) -> [Command] {
    let name = args.first == "current" ? "show" : args.first
    let named = sections.flatMap(\.commands).filter { $0.words.first == name }
    let exact = named.filter { $0.words.count > 1 && $0.words[1] == args.dropFirst().first }
    return exact.isEmpty ? named : exact
}

/// Why `args` can't be run: a mistyped command, or a known one with the wrong arguments.
func misuse(_ args: [String]) -> Failure {
    let found = commands(matching: args)
    let isSubcommandUnknown = found.contains { $0.words.count > 1 } && found.count > 1 && args.count > 1
    guard found.isEmpty || isSubcommandUnknown else {
        let lines = found.map { "docklayout \($0.usage)" }
        return Failure(message: "Usage: " + lines.joined(separator: "\n       ") + "\n" + helpHint)
    }
    let options = found.isEmpty
        ? sections.flatMap(\.commands).compactMap(\.words.first)
        : found.compactMap { $0.words.dropFirst().first }
    let typed = found.isEmpty ? args[0] : args[1]
    let prefix = found.isEmpty ? "" : "\(args[0]) "
    let hint = Suggestion.closest(to: typed, in: options).map { " Did you mean \(prefix)\($0)?" } ?? ""
    return Failure(message: "Unknown command: \(prefix)\(typed).\(hint)\n\(helpHint)")
}

func help(for args: [String]) throws -> String {
    let found = commands(matching: args.prefix(1) + args.dropFirst().filter { !$0.hasPrefix("-") })
    guard let first = found.first else { throw misuse(args) }
    guard found.count > 1 else { return "Usage: docklayout \(first.usage)\n\n\(first.summary)" }
    return "Usage:\n" + found.map(\.row).joined(separator: "\n")
}

struct Failure: Error {
    let message: String
}

func printError(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func format(_ layout: Layout, heading: String) -> String {
    let preview = LayoutPreview(layout)
    var lines = [heading]
    for (title, items) in [("Apps", preview.apps), ("Folders and stacks", preview.others)] {
        lines.append("\(title) (\(items.count))")
        if items.isEmpty {
            lines.append("  (empty)")
        }
        for (index, item) in items.enumerated() {
            let number = String(index + 1)
            let label = item.kind == .spacer ? "— \(item.label.lowercased()) —" : item.label
            lines.append("  \(String(repeating: " ", count: max(0, 2 - number.count)))\(number). \(label)"
                + (item.isMissing ? " (not found)" : ""))
        }
    }
    return lines.joined(separator: "\n")
}

func noLayout(_ name: String, in names: [String]) -> Failure {
    let hint = Suggestion.closest(to: name, in: names).map { " Did you mean \($0)?" } ?? ""
    return Failure(message: "No saved layout \"\(name)\".\(hint)")
}

func load(_ name: String, with layouts: DockLayouts) throws {
    let result: SwitchResult
    do {
        result = try layouts.load(name)
    } catch DockLayoutError.notFound where Suggestion.closest(to: name, in: layouts.names()) == nil {
        throw Failure(message: "No saved layout \"\(name)\". Arrange the Dock, then run: docklayout save \(name)")
    }
    switch result {
    case .switched: print("Loaded Dock layout: \(name)")
    case .alreadyCurrent: print("The Dock already matches \(name). Nothing changed.")
    }
}

func interactive(_ layouts: DockLayouts) throws {
    let names = layouts.names()
    guard !names.isEmpty else {
        throw Failure(message: "No Dock layouts saved. Arrange the Dock, then run: docklayout save Work")
    }
    let active = Set(layouts.activeNames())
    print("Dock layouts (* matches the Dock now)")
    for (index, name) in names.enumerated() {
        print("\(active.contains(name) ? "*" : " ") \(index + 1). \(name)")
    }
    print("Load (number or name, q to quit): ", terminator: "")
    guard let line = readLine() else {
        print()
        return
    }
    let choice = line.trimmingCharacters(in: .whitespaces)
    if ["", "q", "quit"].contains(choice.lowercased()) {
        return
    }
    if let number = Int(choice), choice.allSatisfy(\.isNumber) {
        guard names.indices.contains(number - 1) else { throw Failure(message: "No layout numbered \(choice).") }
        try load(names[number - 1], with: layouts)
        return
    }
    guard let match = names.first(where: { $0.lowercased() == choice.lowercased() }) else {
        throw noLayout(choice, in: names)
    }
    try load(match, with: layouts)
}

let generatedMark = "@generated by docklayout"

func raycastDirectory() -> URL {
    if let override = ProcessInfo.processInfo.environment["DOCKLAYOUT_RAYCAST_DIR"], !override.isEmpty {
        return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
    }
    return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("raycast-scripts", isDirectory: true)
}

/// Single-quotes for zsh, like Python's shlex.quote.
func shellQuote(_ text: String) -> String {
    let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@%+=:,./-_")
    if !text.isEmpty, text.unicodeScalars.allSatisfy(safe.contains) {
        return text
    }
    return "'" + text.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
}

/// The path this command was run as. Keeps a symlink unresolved so the
/// scripts follow the app (or a Homebrew upgrade) instead of a fixed copy.
func cliPath() -> String {
    let raw = CommandLine.arguments[0]
    if raw.hasPrefix("/") {
        return raw
    }
    if raw.contains("/") {
        return URL(fileURLWithPath: raw).standardizedFileURL.path
    }
    for directory in (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":") {
        let candidate = "\(directory)/\(raw)"
        if FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
    }
    return raw
}

func raycastScript(title: String, mode: String, description: String, extra: String = "", body: String) -> String {
    """
    #!/bin/zsh
    # Required parameters:
    # @raycast.schemaVersion 1
    # @raycast.title \(title)
    # @raycast.mode \(mode)

    # Optional parameters:
    # @raycast.icon 🖥️
    # @raycast.packageName Dock Layouts
    # @raycast.description \(description)
    \(extra)
    # \(generatedMark)
    \(body)

    """
}

func refreshRaycast(_ names: [String]) throws -> URL {
    let directory = raycastDirectory()
    let manager = FileManager.default
    try manager.createDirectory(at: directory, withIntermediateDirectories: true)
    let cli = shellQuote(cliPath())
    var expected: Set<String> = ["set-dock-layout.sh"]

    func write(_ name: String, _ content: String) throws {
        let url = directory.appendingPathComponent(name)
        try content.write(to: url, atomically: true, encoding: .utf8)
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    if names.isEmpty {
        try write("set-dock-layout.sh", raycastScript(
            title: "Set Dock Layout", mode: "compact",
            description: "Save a Dock layout, then run this again",
            body: "echo \"No Dock layouts yet. Arrange the Dock, then run: docklayout save Work\"\nexit 1"
        ))
    } else {
        let options = names.map { ["title": $0, "value": $0] }
        let argument: [String: Any] = ["type": "dropdown", "placeholder": "Layout", "data": options]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: argument, options: [.sortedKeys]), as: UTF8.self)
        try write("set-dock-layout.sh", raycastScript(
            title: "Set Dock Layout", mode: "compact",
            description: "Switch between saved macOS Dock layouts",
            extra: "# @raycast.argument1 \(json)\n",
            body: "exec \(cli) load \"$1\""
        ))
        for name in names {
            let file = "dock-\(name.lowercased()).sh"
            expected.insert(file)
            try write(file, raycastScript(
                title: "Dock: \(name)", mode: "silent",
                description: "Switch the Dock to the \(name) layout",
                body: "exec \(cli) load \(shellQuote(name))"
            ))
        }
    }

    for url in (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
    where url.pathExtension == "sh" && !expected.contains(url.lastPathComponent) {
        if let text = try? String(contentsOf: url, encoding: .utf8), text.contains(generatedMark) {
            try? manager.removeItem(at: url)
        }
    }
    return directory
}

func setUpSync(_ repository: String, with layouts: DockLayouts) throws {
    try LayoutSync.validate(repository: repository)
    print(LayoutSync.setupWarning(for: repository) + "\n")
    print("Type yes to use \(repository): ", terminator: "")
    guard readLine()?.trimmingCharacters(in: .whitespaces).lowercased() == "yes" else {
        throw Failure(message: "Sync was not set up.")
    }
    try LayoutSync(layouts: layouts).setUp(repository)
    print("Sync is set up with \(repository). To exchange layouts, run: docklayout sync")
}

func sync(bringingBack name: String? = nil, with layouts: DockLayouts) throws {
    let report = try LayoutSync(layouts: layouts).sync(bringingBack: name)
    for (names, text) in [
        (report.uploaded, "Uploaded"),
        (report.downloaded, "Downloaded"),
        (report.deletedHere, "Deleted here, still on GitHub"),
        (report.deletedThere, "Removed from GitHub, kept here"),
    ] where !names.isEmpty {
        print("\(text): \(names.joined(separator: ", "))")
    }
    if report.uploaded.isEmpty, report.downloaded.isEmpty {
        print("Nothing to sync.")
    }
}

func printSyncStatus(with layouts: DockLayouts) throws {
    let sync = LayoutSync(layouts: layouts)
    guard let repository = try sync.configuredRepository() else { throw SyncError.notSetUp }
    print("Repository: \(repository)")
    if let date = sync.lastSynced() {
        print("Last synced: \(DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short))")
    } else {
        print("Not synced yet on this Mac.")
    }
}

func printNames(_ layouts: DockLayouts) {
    let names = layouts.names()
    guard !names.isEmpty else {
        print("No Dock layouts saved.")
        return
    }
    // Marks are for people. Scripts and the shell completion read bare names.
    guard isatty(STDOUT_FILENO) != 0 else {
        print(names.joined(separator: "\n"))
        return
    }
    let active = Set(layouts.activeNames())
    for name in names {
        print("\(active.contains(name) ? "*" : " ") \(name)")
    }
}

func run(_ args: [String]) throws -> Int32 {
    let layouts = DockLayouts.system()

    if args.first == "--version" || args.first == "-V" {
        print(DockLayoutVersion.current)
        return 0
    }
    if args.isEmpty, isatty(STDIN_FILENO) != 0, isatty(STDOUT_FILENO) != 0 {
        try interactive(layouts)
        return 0
    }
    if args.isEmpty {
        printError(usage)
        return 1
    }
    if ["help", "-h", "--help"].contains(args[0]) {
        print(usage, terminator: "")
        return 0
    }
    // No layout name starts with a hyphen, so this can't be one.
    if args.dropFirst().contains(where: { $0 == "-h" || $0 == "--help" }) {
        print(try help(for: args))
        return 0
    }

    switch (args[0], args.count) {
    case ("save", 2):
        switch try layouts.save(args[1]) {
        case .saved: print("Saved Dock layout: \(args[1])")
        case .replaced: print("Replaced Dock layout: \(args[1]). The old version is in the Trash.")
        }
    case ("load", 2):
        try load(args[1], with: layouts)
    case ("list", 1):
        printNames(layouts)
    case ("active", 1):
        for name in layouts.activeNames() {
            print(name)
        }
    case ("show", 1), ("current", 1):
        print(format(try layouts.liveLayout(), heading: "Live Dock"))
    case ("show", 2):
        print(format(try layouts.store.read(args[1]), heading: args[1]))
    case ("duplicate", 3):
        try layouts.duplicate(args[1], as: args[2])
        print("Duplicated Dock layout: \(args[1]) → \(args[2])")
    case ("rename", 3):
        try layouts.rename(args[1], to: args[2])
        print("Renamed Dock layout: \(args[1]) → \(args[2])")
    case ("delete", 2):
        try layouts.delete(args[1])
        print("Deleted Dock layout: \(args[1])")
    case ("undo", 1):
        let restored = try layouts.undo()
        print("Restored Dock from \(restored)")
    case ("restart-dock", 1):
        try layouts.restartDock()
        print("The Dock is running.")
    case ("sync", 1):
        try sync(with: layouts)
    case ("sync", 2) where args[1] == "status":
        try printSyncStatus(with: layouts)
    case ("sync", 2) where args[1] == "off":
        try LayoutSync(layouts: layouts).turnOff()
        print("Sync is off. Your layouts are still here, and on GitHub.")
    case ("sync", 3) where args[1] == "setup":
        try setUpSync(args[2], with: layouts)
    case ("sync", 3) where args[1] == "get":
        try sync(bringingBack: args[2], with: layouts)
    case ("raycast", 1):
        print(try refreshRaycast(layouts.names()).path)
    default:
        throw misuse(args)
    }
    return 0
}

do {
    exit(try run(Array(CommandLine.arguments.dropFirst())))
} catch let failure as Failure {
    printError(failure.message)
    exit(1)
} catch DockLayoutError.notFound(let name) {
    printError(noLayout(name, in: DockLayouts.system().names()).message)
    exit(1)
} catch {
    printError(error.localizedDescription)
    exit(1)
}
