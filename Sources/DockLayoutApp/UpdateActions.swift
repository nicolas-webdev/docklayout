import AppKit

extension AppDelegate {
    @MainActor @objc func checkForUpdates() {
        guard updateProgress == nil else { return }
        updateProgress = "update.checking"
        Task {
            defer { updateProgress = nil }
            var latest: ReleaseVersion?
            func versions() -> String {
                let installed = L10n.text("update.installed", installedVersion)
                guard let latest else { return installed }
                return installed + "\n" + L10n.text("update.latest", latest.description)
            }
            do {
                let release = try await updater.check(installed: installedVersion)
                latest = release.latest
                guard let asset = release.asset else {
                    inform(L10n.text("update.upToDate"), versions())
                    return
                }
                guard wantsUpdate(release.latest, versions()) else { return }
                updateProgress = "update.downloading"
                let verified = try await updater.download(asset)
                let choice = choose(L10n.text("update.verified"), L10n.text("update.verifiedBody"),
                                    [L10n.text("update.openDiskQuit"), L10n.text("update.openDisk")])
                if choice != nil {
                    if openUpdate(verified) {
                        if choice == 0 { terminate() }
                        return
                    }
                    inform(L10n.text("update.openError"), L10n.text("update.openRetry"))
                }
                try? FileManager.default.removeItem(at: verified.deletingLastPathComponent())
            } catch {
                let failure = updateProgress == "update.downloading" ? "update.downloadError" : "update.checkError"
                inform(L10n.text(failure), [versions(), L10n.describe(error), L10n.text("update.retry")].joined(separator: "\n\n"))
            }
        }
    }

    /// Reading the release notes doesn't answer the offer, so it is made again.
    private func wantsUpdate(_ version: ReleaseVersion, _ versions: String) -> Bool {
        while true {
            switch choose(L10n.text("update.available", version.description), versions,
                          [L10n.text("update.download"), L10n.text("update.whatsNew")]) {
            case 0: return true
            case 1: openURL(UpdateClient.releaseNotes(for: version))
            default: return false
            }
        }
    }
}
