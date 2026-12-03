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
            menu.addItem(.separator())
            let configure = menuItem(L10n.text("sync.configureMenu"), #selector(configureSync))
            configure.isEnabled = syncProgress == nil
            menu.addItem(configure)
            let sync = menuItem(L10n.text("sync.now"), #selector(syncNow))
            sync.isEnabled = syncProgress == nil && repository != nil
            menu.addItem(sync)
            let disconnect = menuItem(L10n.text("sync.disconnectMenu"), #selector(disconnectSync))
            disconnect.isEnabled = syncProgress == nil && canDisconnect
            menu.addItem(disconnect)
        }
    }

    @objc private func configureSync() {
        guard syncProgress == nil, let repository = askName(NamePrompt(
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
        )), confirm(L10n.text("sync.connectTitle", repository), L10n.text("sync.consent", repository),
                    L10n.text("button.connect"))
        else { return }
        let sync = cloudSync
        runSync("sync.verifying", failure: "sync.configureError", success: "sync.connected") {
            try sync.setUp(repository)
        } body: { _ in
            L10n.text("sync.connectedBody", repository)
        }
    }

    @objc private func syncNow() {
        let sync = cloudSync
        runSync("sync.syncing", failure: "sync.syncError", success: "sync.complete") {
            try sync.sync()
        } body: { report in
            [
                L10n.text("sync.uploaded", report.uploaded.count),
                L10n.text("sync.downloaded", report.downloaded.count),
                L10n.text("sync.deletedHere", report.deletedHere.count),
                L10n.text("sync.deletedThere", report.deletedThere.count),
            ].joined(separator: "\n")
        }
    }

    @objc private func disconnectSync() {
        guard syncProgress == nil, confirm(L10n.text("sync.disconnectTitle"),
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
                    self.inform(L10n.text(failure), L10n.describe(error))
                }
            }
        }
    }
}
