import AppKit
import DockLayoutCore

extension AppDelegate {
    static let repositoryURL = URL(string: "https://github.com/\(UpdateClient.repository)")!

    func helpMenu() -> NSMenuItem {
        submenu(L10n.text("help.menu")) { menu in
            menu.addItem(menuItem(L10n.text("help.about"), #selector(showAbout)))
            if let updateProgress {
                menu.addItem(disabledItem(L10n.text(updateProgress)))
            } else {
                menu.addItem(menuItem(L10n.text("update.checkMenu"), #selector(checkForUpdates)))
            }
            menu.addItem(.separator())
            menu.addItem(menuItem(L10n.text("help.repository"), #selector(openProjectPage)))
            menu.addItem(menuItem(L10n.text("help.report"), #selector(reportProblem)))
            menu.addItem(menuItem(L10n.text("help.copyDiagnostics"), #selector(copyDiagnostics)))
        }
    }

    @objc private func showAbout() {
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        let link = NSAttributedString(string: "github.com/\(UpdateClient.repository)", attributes: [
            .link: Self.repositoryURL,
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .paragraphStyle: centered,
        ])
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.applicationVersion: installedVersion, .credits: link])
    }

    @objc private func openProjectPage() {
        openURL(Self.repositoryURL)
    }

    @objc private func reportProblem() {
        let details = diagnostics()
        guard confirm(L10n.text("help.reportTitle"), L10n.text("help.reportBody", details),
                      L10n.text("help.reportButton")) else { return }
        openURL(Self.issueURL(body: L10n.text("help.issueBody", details)))
    }

    @objc private func copyDiagnostics() {
        copyAndConfirm(diagnostics())
    }

    /// Goes into a public issue: counts and states only, never layout or group
    /// names, paths, or the sync repository. In English for whoever reads the issue.
    func diagnostics() -> String {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let library = layouts.store.groupedLayouts()
        let sync: String
        do {
            sync = try cloudSync.configuredRepository() == nil ? "no" : "yes"
        } catch {
            sync = "unreadable"
        }
        let login = loginNeedsApproval() ? "needs approval" : loginIsEnabled() ? "on" : "off"
        return [
            "RubberDock: \(installedVersion)",
            "macOS: \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)",
            "Architecture: \(Self.architecture)",
            "Language: \(L10n.current.language)",
            "Layouts: \(layouts.names().count)",
            "Groups: \(library.groups.count)",
            "Sync configured: \(sync)",
            "Start at Login: \(login)",
            "Command line tool: \(CommandLineTool.isInstalled ? "linked" : "not linked")",
        ].joined(separator: "\n")
    }

    static func issueURL(body: String) -> URL {
        var parts = URLComponents(url: repositoryURL.appendingPathComponent("issues/new"), resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "body", value: body)]
        // URLComponents leaves "+" alone, and GitHub would read it as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }

    private static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }
}
