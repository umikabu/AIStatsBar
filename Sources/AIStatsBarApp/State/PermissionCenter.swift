import AppKit
import Observation
import AIStatsBarCore

/// Everything AIStatsBar needs the user to allow, and the only place that asks for it.
@MainActor
@Observable
final class PermissionCenter {
    struct FolderItem: Identifiable, Equatable {
        let folder: ProtectedFolder
        let state: FolderAccessState
        var id: String { folder.id }
    }

    enum KeychainState {
        case notNeeded
        case needed
        case allowed
    }

    private enum DefaultsKey {
        static let didOnboard = "aistatsbar.didOnboard"
        static let shownForSignature = "aistatsbar.permissionsShownForSignature"
    }

    private(set) var folders: [FolderItem] = []
    private(set) var keychain: KeychainState = .notNeeded
    /// The Keychain dialog was answered with "Allow", which macOS forgets right away.
    private(set) var keychainNeedsAlwaysAllow = false
    private(set) var hasLookedForProjects = false
    private(set) var isAsking = false

    @ObservationIgnored var onChange: () -> Void = {}

    private let folderAccess: FolderAccessStore
    private let secretStore: SecretStoring
    private let scanner: LocalGitRepositoryScanner
    private let secretKeys: @Sendable () -> [String]
    private let defaults: UserDefaults

    init(
        folderAccess: FolderAccessStore,
        secretStore: SecretStoring,
        scanner: LocalGitRepositoryScanner,
        secretKeys: @escaping @Sendable () -> [String],
        defaults: UserDefaults
    ) {
        self.folderAccess = folderAccess
        self.secretStore = secretStore
        self.scanner = scanner
        self.secretKeys = secretKeys
        self.defaults = defaults
    }

    var isFirstLaunch: Bool { !defaults.bool(forKey: DefaultsKey.didOnboard) }

    /// Something stopped working or was found after setup, and the user hasn't said no to it.
    var needsAttention: Bool {
        !isFirstLaunch && (keychain == .needed || folders.contains { $0.state == .notAsked })
    }

    /// Shows the window by itself at most once per app signature, so a declined request isn't repeated.
    var shouldShowReview: Bool {
        needsAttention && defaults.string(forKey: DefaultsKey.shownForSignature) != CodeSignatureIdentity.current
    }

    func markShown() {
        defaults.set(CodeSignatureIdentity.current, forKey: DefaultsKey.shownForSignature)
    }

    func finish() {
        defaults.set(true, forKey: DefaultsKey.didOnboard)
        folderAccess.skipUnansweredFolders()
        reloadFolders()
    }

    // MARK: - Checking (never shows a system dialog)

    func refresh() async {
        let folderAccess = folderAccess
        await Task.detached(priority: .userInitiated) { folderAccess.recheckAnsweredFolders() }.value
        reloadFolders()
        await refreshKeychain()
    }

    func reloadFolders() {
        let current = folderAccess.relevantFolders.map { FolderItem(folder: $0, state: folderAccess.state(of: $0)) }
        if current != folders { folders = current }
    }

    func lookForProjects() async {
        let scanner = scanner
        await Task.detached(priority: .userInitiated) { scanner.findProtectedProjectFolders() }.value
        reloadFolders()
        hasLookedForProjects = true
    }

    private func refreshKeychain() async {
        let store = secretStore
        let keys = secretKeys()
        let isBlocked = await Task.detached(priority: .userInitiated) {
            keys.contains { key in
                do {
                    _ = try store.load(forKey: key)
                    return false
                } catch {
                    return error as? KeychainStoreError == .accessNotAllowed
                }
            }
        }.value
        keychain = keys.isEmpty ? .notNeeded : (isBlocked ? .needed : .allowed)
        if keychain != .needed { keychainNeedsAlwaysAllow = false }
    }

    // MARK: - Asking (only from a click)

    func allow(_ folder: ProtectedFolder) async {
        if folderAccess.state(of: folder) == .denied {
            // macOS asks once; after a No, only System Settings can change the answer.
            openFolderSettings()
            return
        }
        guard !isAsking else { return }
        isAsking = true
        let folderAccess = folderAccess
        let result = await Task.detached(priority: .userInitiated) { folderAccess.requestAccess(to: folder) }.value
        isAsking = false
        reloadFolders()
        if result == .granted { onChange() }
    }

    /// For a repository the user just picked: its folder is asked for right then.
    func allowFolder(containing path: String) async {
        guard let folder = folderAccess.folder(containing: path),
              ![.granted, .denied].contains(folderAccess.state(of: folder)) else { return }
        await allow(folder)
    }

    func allowKeychain() async {
        guard !isAsking else { return }
        isAsking = true
        let store = secretStore
        let keys = secretKeys()
        let wasAnswered = await Task.detached(priority: .userInitiated) {
            for key in keys where (try? store.load(forKey: key)) == nil {
                do {
                    _ = try store.loadAskingUser(forKey: key)
                } catch {
                    return false
                }
            }
            return true
        }.value
        await refreshKeychain()
        keychainNeedsAlwaysAllow = wasAnswered && keychain == .needed
        isAsking = false
        if keychain == .allowed { onChange() }
    }

    private func openFolderSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders"
        ) else { return }
        NSWorkspace.shared.open(url)
    }

#if DEBUG
    func setDemoState(folders: [FolderItem], keychain: KeychainState) {
        self.folders = folders
        self.keychain = keychain
        hasLookedForProjects = true
    }
#endif
}
