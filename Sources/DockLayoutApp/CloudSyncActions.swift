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
        submenu(L10n.text("sync.menu")) { menu in
            var repository: String?
            var canDisconnect = false
            do {
                repository = try cloudSync.configuredRepository()
                canDisconnect = repository != nil
                menu.addItem(disabledItem(repository ?? L10n.text("sync.notConfigured")))
            } catch {
                canDisconnect = true
                menu.addItem(disabledItem(L10n.text("sync.readError")))
            }
            if let status = syncProgress ?? (repository == nil ? nil : syncStatus) {
                menu.addItem(disabledItem(L10n.text(status)))
            }
            if repository != nil { menu.addItem(disabledItem(lastSyncedTitle())) }
            menu.addItem(.separator())
            let configure = menuItem(L10n.text("sync.configureMenu"), #selector(configureSync))
            configure.isEnabled = syncProgress == nil
            menu.addItem(configure)
            let sync = menuItem(L10n.text("sync.now"), #selector(syncNow))
            sync.isEnabled = syncProgress == nil && repository != nil
            menu.addItem(sync)
            let deleted = repository == nil ? [] : cloudSync.deletedHere()
            if !deleted.isEmpty {
                menu.addItem(submenu(L10n.text("sync.bringBackMenu"), enabled: syncProgress == nil) {
                    addItems(to: $0, names: deleted, action: #selector(bringBack(_:)), enabled: syncProgress == nil)
                })
            }
            if repository != nil {
                menu.addItem(menuItem(L10n.text("sync.openMenu"), #selector(openSyncRepository)))
            }
            let disconnect = menuItem(L10n.text("sync.disconnectMenu"), #selector(disconnectSync))
            disconnect.isEnabled = syncProgress == nil && canDisconnect
            menu.addItem(disconnect)
        }
    }

    private func lastSyncedTitle() -> String {
        guard let date = cloudSync.lastSynced() else { return L10n.text("sync.neverSynced") }
        let formatter = DateFormatter()
        formatter.locale = L10n.current.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return L10n.text("sync.lastSynced", formatter.string(from: date))
    }

    @objc private func configureSync() {
        guard syncProgress == nil else { return }
        // Say so before asking for a repository that couldn't be reached anyway.
        guard cloudSync.isGitHubAvailable else {
            reportSyncError(L10n.text("sync.configureError"), SyncError.noGitHubCLI)
            return
        }
        let prompt = NamePrompt(
            L10n.text("sync.configureTitle"),
            body: L10n.text("sync.configureBody"),
            button: L10n.text("button.continue"), suggestion: (try? cloudSync.configuredRepository()) ?? "",
            fieldLabel: L10n.text("sync.field"), placeholder: "owner/repository",
            problem: { name in
                do {
                    try LayoutSync.validate(repository: name)
                    return nil
                } catch SyncError.sourceRepository {
                    return L10n.text("sync.requirePrivate")
                } catch {
                    return L10n.text("sync.repositoryFormat")
                }
            }
        )
        // With its own action the button leaves the question open, with what was
        // typed, for when the new repository exists.
        let create = prompt.alert.addButton(withTitle: L10n.text("sync.createRepository"))
        create.target = self
        create.action = #selector(createRepository)
        guard let repository = askName(prompt),
              confirm(L10n.text("sync.connectTitle", repository), L10n.text("sync.consent", repository),
                      L10n.text("button.connect"))
        else { return }
        let sync = cloudSync
        runSync("sync.verifying", failure: "sync.configureError", success: "sync.connected") {
            try sync.setUp(repository)
        } body: { _ in
            L10n.text("sync.connectedBody", repository)
        }
    }

    @objc private func createRepository() {
        openURL(URL(string: "https://github.com/new?visibility=private")!)
    }

    @objc private func openSyncRepository() {
        guard let repository = try? cloudSync.configuredRepository() else { return }
        openRepository(repository)
    }

    private func openRepository(_ name: String) {
        guard let url = URL(string: "https://github.com/\(name)") else { return }
        openURL(url)
    }

    @objc private func syncNow() {
        let sync = cloudSync
        runSync("sync.syncing", failure: "sync.syncError", success: "sync.complete") {
            try sync.sync()
        } body: {
            Self.describe($0)
        }
    }

    @objc private func bringBack(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        let sync = cloudSync
        runSync("sync.syncing", failure: "sync.bringBackError", success: "sync.complete") {
            try sync.sync(bringingBack: name)
        } body: {
            Self.describe($0)
        }
    }

    static func describe(_ report: SyncReport) -> String {
        let counts = L10n.text("sync.uploaded", report.uploaded.count) + "\n"
            + L10n.text("sync.downloaded", report.downloaded.count)
        var details: [String] = []
        if report.uploaded.isEmpty && report.downloaded.isEmpty {
            details.append(L10n.text("sync.nothingToDo"))
        }
        if !report.uploaded.isEmpty {
            details.append(L10n.text("sync.uploadedNames", L10n.list(report.uploaded, limit: 5)))
        }
        if !report.downloaded.isEmpty {
            details.append(L10n.text("sync.downloadedNames", L10n.list(report.downloaded, limit: 5)))
        }
        if !report.deletedHere.isEmpty {
            details.append(L10n.text("sync.deletedHere", L10n.list(report.deletedHere, limit: 5)))
        }
        if !report.deletedThere.isEmpty {
            details.append(L10n.text("sync.deletedThere", L10n.list(report.deletedThere, limit: 5)))
        }
        return counts + "\n\n" + details.joined(separator: "\n")
    }

    @objc private func disconnectSync() {
        guard syncProgress == nil, confirmDestructive(L10n.text("sync.disconnectTitle"),
            L10n.text("sync.disconnectBody"),
            L10n.text("button.disconnect")) else { return }
        let sync = cloudSync
        runSync("sync.disconnecting", failure: "sync.disconnectError", success: "sync.disconnected") {
            try sync.turnOff()
        } body: { _ in
            L10n.text("sync.disconnectedBody")
        }
    }

    private func runSync<Value>(
        _ progress: String, failure: String, success: String,
        work: @escaping () throws -> Value, body: @escaping (Value) -> String
    ) {
        guard syncProgress == nil else { return }
        syncProgress = progress
        syncQueue.async {
            let result = Result { try work() }
            DispatchQueue.main.async {
                self.syncProgress = nil
                switch result {
                case .success(let value):
                    self.syncStatus = success
                    self.inform(L10n.text(success), body(value))
                case .failure(let error):
                    self.syncStatus = failure
                    self.reportSyncError(L10n.text(failure), error)
                }
            }
        }
    }

    /// Offers the step an error asks for, when there is one to take from here.
    private func reportSyncError(_ title: String, _ error: Error) {
        let body = L10n.describe(error)
        let signIn = "gh auth login"
        switch error as? SyncError {
        case .noGitHubCLI:
            switch choose(title, body, [L10n.text("sync.getCLI"), L10n.text("sync.copyCommand")]) {
            case 0: openURL(URL(string: "https://cli.github.com")!)
            case 1: copyAndConfirm(signIn)
            default: break
            }
        case .notSignedIn:
            if choose(title, body, [L10n.text("sync.copyCommand")]) == 0 { copyAndConfirm(signIn) }
        case .notPrivate(let name), .notDedicated(let name, _):
            if choose(title, body, [L10n.text("sync.openRepository")]) == 0 { openRepository(name) }
        default:
            inform(title, body)
        }
    }
}
