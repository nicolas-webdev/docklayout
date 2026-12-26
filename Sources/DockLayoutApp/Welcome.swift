import AppKit

/// The two messages a launch can open with. Without them a menu bar app
/// starts with nothing on screen.
enum Welcome {
    static func firstLaunch() -> NSAlert {
        let alert = Dialogs.makeAlert(L10n.text("welcome.title"), body: L10n.text("welcome.body"))
        alert.icon = StatusIcon.enlarged(to: 64)
        alert.addButton(withTitle: L10n.text("layout.saveMenu"))
        alert.addButton(withTitle: L10n.text("welcome.later")).keyEquivalent = "\u{1b}"
        return alert
    }

    static func temporaryLocation() -> NSAlert {
        let alert = Dialogs.makeAlert(L10n.text("location.title"), body: L10n.text("location.body"))
        alert.addButton(withTitle: L10n.text("location.openFolder"))
        alert.addButton(withTitle: L10n.text("location.continue")).keyEquivalent = "\u{1b}"
        return alert
    }
}

extension AppDelegate {
    func showWelcome() {
        if Dialogs.run(Welcome.firstLaunch()) == .alertFirstButtonReturn { saveLayout() }
    }

    /// The app never moves itself: the user drags it, so the copy that
    /// is running has to quit first.
    func warnTemporaryLocation() {
        guard Dialogs.run(Welcome.temporaryLocation()) == .alertFirstButtonReturn else { return }
        openURL(URL(fileURLWithPath: "/Applications", isDirectory: true))
        terminate()
    }

    @objc func moveToApplications() {
        warnTemporaryLocation()
    }
}
