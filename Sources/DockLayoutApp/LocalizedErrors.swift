import DockLayoutCore
import Foundation

extension L10n {
    static func describe(_ error: Error) -> String {
        switch error {
        case let problem as DockLayoutError: return describeDock(problem)
        case let problem as LayoutGroupError: return describeGroup(problem)
        case let problem as SyncError: return describeSync(problem)
        case let problem as UpdateError: return describeUpdate(problem)
        default: return error.localizedDescription
        }
    }

    static func previewLabel(_ label: LayoutPreview.FallbackLabel) -> String {
        switch label {
        case .spacer: return text("preview.spacer")
        case .smallSpacer: return text("preview.smallSpacer")
        case .flexibleSpacer: return text("preview.flexibleSpacer")
        case .item: return text("preview.item")
        }
    }

    private static func describeDock(_ error: DockLayoutError) -> String {
        switch error {
        case .invalidName(let name): return text("error.layoutName", name)
        case .nameTaken(let existing): return text("error.layoutTaken", existing)
        case .notFound(let name): return text("error.layoutMissing", name)
        case .nothingToUndo: return text("error.nothingToUndo")
        case .backupGone: return text("error.backupGone", LayoutStore.backupsKept)
        case .unreadable(let path): return text("error.unreadable", path)
        case .notAList(let key): return text("error.notAList", key)
        case .dockWriteFailed: return text("error.dockWrite")
        case .dockNotRunning: return text("error.dockNotRunning", "launchctl kickstart -k gui/$(id -u)/com.apple.Dock.agent")
        case .lockFailed(let path): return text("error.lock", path)
        }
    }

    private static func describeGroup(_ error: LayoutGroupError) -> String {
        switch error {
        case .invalidName: return text("error.groupName")
        case .nameTaken: return text("error.groupTaken")
        case .notFound: return text("error.groupMissing")
        }
    }

    private static func describeUpdate(_ error: UpdateError) -> String {
        switch error {
        case .invalidRelease: return text("error.updateRelease")
        case .missingAsset(let version): return text("error.updateAsset", version.description)
        case .http(let status): return text("error.updateHTTP", String(status))
        case .unsafeRedirect: return text("error.updateRedirect")
        case .size: return text("error.updateSize")
        case .checksum: return text("error.updateChecksum")
        }
    }

    private static func describeSync(_ error: SyncError) -> String {
        switch error {
        case .notSetUp: return text("sync.notSetUp")
        case .alreadySetUp(let name): return text("sync.alreadySetUp", name)
        case .badState: return text("sync.badState")
        case .unsafeFile(let path): return text("error.syncUnsafeFile", path)
        case .notALayout(let path): return text("error.syncNotALayout", path)
        case .tooLarge: return text("error.syncTooLarge", SyncSnapshot.maxLayouts, SyncSnapshot.maxBytes >> 20)
        case .noGitHubCLI: return text("error.syncNoCLI")
        case .notSignedIn: return text("error.syncSignIn")
        case .unreachable: return text("error.syncUnreachable")
        case .timedOut: return text("error.syncTimeout")
        case .refused(let status): return text("error.syncRefused", String(status))
        case .failed(let status): return text("error.syncFailed", String(status))
        case .unexpectedAnswer: return text("error.syncUnverified")
        case .invalidRepository(let name): return text("error.syncRepositoryName", name)
        case .sourceRepository: return text("error.syncSourceRepository")
        case .renamed(let old, let new): return text("sync.renamed", old, new)
        case .notPrivate(let name): return text("error.syncNotPrivate", name)
        case .notDedicated(let name, let found):
            let reason: String
            switch found {
            case .fork: reason = text("error.syncFork")
            case .file(let path): reason = text("error.syncOtherFile", path.debugDescription)
            }
            return text("error.syncNotDedicated", name, reason)
        case .badSnapshot(let reason): return text("error.syncSnapshot", SyncSnapshot.path, describeSnapshot(reason))
        case .snapshotGone: return text("error.syncSnapshotGone", SyncSnapshot.path)
        case .changedOnGitHub: return text("error.syncChangedRemotely")
        case .changedHere(let names): return text("error.syncChangedLocally", names.joined(separator: ", "))
        case .conflicts(let conflicts):
            return ([text("sync.resolveConflicts")] + conflicts.map(describeConflict)).joined(separator: "\n\n")
        case .savedHere(let name): return text("error.syncSavedHere", name)
        case .notOnGitHub(let name): return text("error.syncNotOnGitHub", name)
        }
    }

    private static func describeConflict(_ conflict: SyncConflict) -> String {
        switch conflict {
        case .edited(let name, let copy):
            return text("sync.conflictEdited", name, copy, "docklayout sync get \(name)")
        case .capitals(let here, let there):
            return text("sync.conflictCase", here, there)
        case .capitalsHere(let names):
            return text("sync.conflictLocalCase", names.joined(separator: ", "))
        }
    }

    private static func describeSnapshot(_ error: SyncError.SnapshotProblem) -> String {
        switch error {
        case .tooLarge: return text("error.snapshotSize")
        case .invalidFormat: return text("error.snapshotFormat")
        case .unexpectedContents: return text("error.snapshotContents")
        case .tooManyLayouts: return text("error.snapshotCount")
        case .unnamedLayout: return text("error.snapshotUnnamed")
        case .version(let found, let supported): return text("error.snapshotVersion", String(found), String(supported))
        case .duplicate(let name): return text("error.snapshotDuplicate", name)
        case .invalidLayout(let name): return text("error.snapshotLayout", name)
        }
    }
}
