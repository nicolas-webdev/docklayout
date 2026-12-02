import AppKit
import DockLayoutCore

extension GitHubCLI {
    static func menuBar(environment: [String: String] = ProcessInfo.processInfo.environment) -> GitHubCLI {
        var environment = environment
        // Finder does not inherit an interactive shell's PATH. Look in the
        // standard Homebrew locations without sourcing shell startup files.
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        environment["GH_TOKEN"] = nil
        environment["GITHUB_TOKEN"] = nil
        return GitHubCLI(environment: environment)
    }
}

extension AppDelegate {
    func cloudMenu() -> NSMenuItem {
        // Refresh the local status on every menu opening, including CLI changes.
        submenu("Cloud Sync") { menu in
            var repository: String?
            var canDisconnect = false
            do {
                repository = try cloudSync.configuredRepository()
                canDisconnect = repository != nil
                menu.addItem(disabledItem(repository ?? "Not configured"))
            } catch {
                canDisconnect = true
                menu.addItem(disabledItem("Sync settings couldn't be read"))
            }
            if let status = syncProgress ?? (repository == nil ? nil : syncStatus) {
                menu.addItem(disabledItem(status))
            }
            menu.addItem(.separator())
            let configure = menuItem("Configure…", #selector(configureSync))
            configure.isEnabled = syncProgress == nil
            menu.addItem(configure)
            let sync = menuItem("Sync Now", #selector(syncNow))
            sync.isEnabled = syncProgress == nil && repository != nil
            menu.addItem(sync)
            let disconnect = menuItem("Disconnect…", #selector(disconnectSync))
            disconnect.isEnabled = syncProgress == nil && canDisconnect
            menu.addItem(disconnect)
        }
    }

    @objc private func configureSync() {
        guard syncProgress == nil, let repository = askName(NamePrompt(
            "Configure Cloud Sync",
            body: "Enter an existing private GitHub repository dedicated to Dock Layout. "
                + "Sync uses your GitHub CLI sign-in.",
            button: "Continue", suggestion: (try? cloudSync.configuredRepository()) ?? "",
            fieldLabel: "GitHub repository", placeholder: "owner/repository",
            problem: { name in
                do {
                    try LayoutSync.validate(repository: name)
                    return nil
                } catch SyncError.sourceRepository {
                    return "Use your own private repository."
                } catch {
                    return "Enter owner/repository."
                }
            }
        )), confirm("Use \(repository)?", LayoutSync.setupWarning(for: repository, fromMenu: true), "Connect")
        else { return }
        let sync = cloudSync
        runSync("Verifying repository…", failure: "Couldn't configure Cloud Sync") {
            try sync.setUp(repository)
            return ("Cloud Sync connected", "\(repository) is ready. Choose Cloud Sync → Sync Now to exchange layouts.")
        }
    }

    @objc private func syncNow() {
        let sync = cloudSync
        runSync("Syncing layouts…", failure: "Couldn't sync layouts") {
            let report = try sync.sync()
            return ("Sync Complete", [
                "Uploaded: \(report.uploaded.count)",
                "Downloaded: \(report.downloaded.count)",
                "Deleted here, kept on GitHub: \(report.deletedHere.count)",
                "Removed from GitHub, kept here: \(report.deletedThere.count)",
            ].joined(separator: "\n"))
        }
    }

    @objc private func disconnectSync() {
        guard syncProgress == nil, confirm("Disconnect Cloud Sync?",
            "This Mac forgets the repository and which layouts it last synced. "
                + "Your saved layouts stay on this Mac and on GitHub.",
            "Disconnect") else { return }
        let sync = cloudSync
        runSync("Disconnecting…", failure: "Couldn't disconnect Cloud Sync") {
            try sync.turnOff()
            return ("Cloud Sync disconnected", "Layouts and repository history are still in place.")
        }
    }

    private func runSync(_ progress: String, failure: String, work: @escaping () throws -> (String, String)) {
        guard syncProgress == nil else { return }
        syncProgress = progress
        syncQueue.async {
            let result = Result { try work() }
            DispatchQueue.main.async {
                self.syncProgress = nil
                switch result {
                case .success(let (title, body)):
                    self.syncStatus = title
                    self.inform(title, body)
                case .failure(let error):
                    self.syncStatus = failure
                    self.inform(failure, Self.syncHelp(error))
                }
            }
        }
    }

    private static func syncHelp(_ error: Error) -> String {
        switch error {
        case SyncError.conflicts(let conflicts):
            let guidance = conflicts.map { conflict in
                switch conflict {
                case .edited(let name, let copy):
                    return "\(name) differs on this Mac and GitHub. In Rename Layout, rename it to \(copy). "
                        + "Then run `docklayout sync get \(name)` to bring back the GitHub copy."
                case .capitals(let here, let there):
                    return "Use Rename Layout to change \(here) to \(there), then sync again."
                case .capitalsHere(let names):
                    return "\(names.joined(separator: ", ")) differ only by case. Rename one, then sync again."
                }
            }
            return (["Resolve these conflicts before syncing."] + guidance).joined(separator: "\n\n")
        case SyncError.alreadySetUp(let name):
            return "Cloud Sync already uses \(name). Choose Disconnect before connecting a different repository."
        case SyncError.renamed(_, let new):
            return error.localizedDescription + "\nIn Cloud Sync → Configure, enter \(new)."
        case SyncError.badState:
            return "The local sync settings couldn't be read. Disconnect, then configure the repository again."
        default:
            return error.localizedDescription
        }
    }
}
