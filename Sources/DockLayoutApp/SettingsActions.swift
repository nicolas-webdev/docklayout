import AppKit
import DockLayoutCore

extension AppDelegate {
    func settingsMenu() -> NSMenuItem {
        submenu(L10n.text("settings.menu")) { menu in
            let temporary = isTemporaryLocation()
            let needsApproval = !temporary && loginNeedsApproval()
            let login = menuItem(L10n.text(needsApproval ? "login.approvalMenu" : "login.menu"), #selector(toggleLogin))
            login.state = needsApproval ? .mixed : loginIsEnabled() ? .on : .off
            // A login item registered from the disk image would point at a copy that goes away.
            login.isEnabled = !temporary
            menu.addItem(login)
            menu.addItem(submenu(L10n.text("language.menu")) { languages in
                for language in AppLanguage.allCases {
                    let item = menuItem(language.title, #selector(selectLanguage(_:)))
                    item.representedObject = language.rawValue
                    item.state = L10n.current.selection == language ? .on : .off
                    languages.addItem(item)
                }
            })
            menu.addItem(menuItem(L10n.text("cli.menu"), #selector(installCommandLineTool)))
        }
    }

    @objc func selectLanguage(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let language = AppLanguage(rawValue: value) else { return }
        L10n.current.selection = language
        refreshStatusItem()
    }

    @objc func toggleLogin() {
        if loginNeedsApproval() {
            LoginItem.openSettings()
            return
        }
        do {
            try LoginItem.setEnabled(!LoginItem.isEnabled)
        } catch {
            inform(L10n.text("login.error"), L10n.describe(error))
        }
    }

    @objc func installCommandLineTool() {
        // A link into the disk image would break as soon as it is ejected.
        guard !isTemporaryLocation() else {
            inform(L10n.text("cli.temporary"), L10n.text("cli.temporaryBody"))
            return
        }
        if CommandLineTool.isInstalled {
            manageCommandLineTool()
            return
        }
        do {
            let link = try CommandLineTool.install()
            if choose(L10n.text("cli.installed"), L10n.text("cli.installedBody", link.path),
                      [L10n.text("cli.copyPath")]) == 0 {
                copyAndConfirm(CommandLineTool.pathLine)
            }
        } catch {
            inform(L10n.text("cli.installError"), L10n.describe(error))
        }
    }

    private func manageCommandLineTool() {
        switch choose(L10n.text("cli.linked"), L10n.text("cli.installedBody", CommandLineTool.link.path),
                      [L10n.text("cli.copyPath"), L10n.text("cli.removeLink")]) {
        case 0:
            copyAndConfirm(CommandLineTool.pathLine)
        case 1:
            do {
                try CommandLineTool.removeLink()
                signal(L10n.text("cli.removed"))
            } catch {
                inform(L10n.text("cli.removeError"), L10n.describe(error))
            }
        default:
            break
        }
    }

    /// Copying shows nothing by itself, so confirm it in the menu bar.
    func copyAndConfirm(_ text: String) {
        copyText(text)
        signal(L10n.text("status.copied"))
    }
}
