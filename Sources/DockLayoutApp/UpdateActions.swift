import AppKit

extension AppDelegate {
    @MainActor @objc func checkForUpdates() {
        guard updateProgress == nil else { return }
        updateProgress = "Checking for Updates…"
        Task {
            defer { updateProgress = nil }
            var versions = "Installed version: \(installedVersion)"
            var failure = "Couldn't check for updates"
            do {
                let release = try await updater.check(installed: installedVersion)
                versions += "\nLatest stable version: \(release.latest)"
                guard let asset = release.asset else {
                    inform("Dock Layout is up to date", versions)
                    return
                }
                guard confirm("Dock Layout \(release.latest) is available", versions, "Download Update…") else { return }
                updateProgress = "Downloading Update…"
                failure = "Couldn't download the update"
                let verified = try await updater.download(asset)
                if confirm("Update Verified", "Open the disk image to replace Dock Layout in Applications.",
                           "Open Disk Image") {
                    if openUpdate(verified) { return }
                    inform("Couldn't open the disk image", "To retry, choose Check for Updates again.")
                }
                try? FileManager.default.removeItem(at: verified.deletingLastPathComponent())
            } catch {
                inform(failure, "\(versions)\n\n\(error.localizedDescription)\n\nChoose Check for Updates to retry.")
            }
        }
    }
}
