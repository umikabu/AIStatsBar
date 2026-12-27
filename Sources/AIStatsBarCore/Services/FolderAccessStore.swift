import Foundation
import os
import Security

/// A place macOS guards with its own permission dialog.
public struct ProtectedFolder: Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let path: String

    public init(id: String, title: String, path: String) {
        self.id = id
        self.title = title
        self.path = path
    }
}

public enum FolderAccessState: String, Equatable, Sendable {
    case notAsked
    case skipped
    case granted
    case denied
}

/// Remembers which guarded folders the user has allowed.
///
/// macOS can't be asked about these folders without risking its dialog, and `git` started in the
/// background triggers that dialog too. Scanners therefore check here first and leave a folder alone
/// until the user presses Allow.
public final class FolderAccessStore: Sendable {
    /// Whether a folder can be listed; `nil` when the answer says nothing about permission.
    public typealias Probe = @Sendable (_ path: String) -> Bool?

    public static let shared = FolderAccessStore()

    private struct State {
        var decisions: [String: FolderAccessState]
        var inUse: Set<String>
    }

    private static let decisionsKey = "aistatsbar.folderAccess"
    private static let signatureKey = "aistatsbar.folderAccessSignature"
    private static let volumePrefix = "volume:"

    private let standardFolders: [ProtectedFolder]
    private nonisolated(unsafe) let defaults: UserDefaults
    private let signature: String
    private let probe: Probe
    private let state: OSAllocatedUnfairLock<State>

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        defaults: UserDefaults = .standard,
        signature: String = CodeSignatureIdentity.current,
        probe: @escaping Probe = FolderAccessStore.listFolder
    ) {
        let home = LocalGitRepositoryScanner.normalizePath(homeDirectory.path)
        self.standardFolders = [
            ProtectedFolder(id: "documents", title: "Documents", path: home + "/Documents"),
            ProtectedFolder(id: "desktop", title: "Desktop", path: home + "/Desktop"),
            ProtectedFolder(id: "downloads", title: "Downloads", path: home + "/Downloads"),
            ProtectedFolder(
                id: "icloud", title: "iCloud Drive", path: home + "/Library/Mobile Documents/com~apple~CloudDocs"
            )
        ]
        self.defaults = defaults
        self.signature = signature
        self.probe = probe

        var decisions = (defaults.dictionary(forKey: Self.decisionsKey) as? [String: String] ?? [:])
            .compactMapValues(FolderAccessState.init(rawValue:))
        var inUse: Set<String> = []
        if defaults.string(forKey: Self.signatureKey) != signature {
            // macOS ties its answer to the app's signature, so an answer given to another build is void.
            inUse = Set(decisions.filter { $0.value == .granted }.keys)
            decisions = decisions.compactMapValues { $0 == .granted ? nil : .skipped }
        }
        self.state = OSAllocatedUnfairLock(initialState: State(decisions: decisions, inUse: inUse))
    }

    /// The guarded folder containing `path`, if any.
    public func folder(containing path: String) -> ProtectedFolder? {
        let normalized = LocalGitRepositoryScanner.normalizePath(path)
        if let match = standardFolders.first(where: { Self.contains($0.path, normalized) }) {
            return match
        }
        let parts = normalized.split(separator: "/")
        guard parts.count >= 2, parts[0] == "Volumes" else { return nil }
        return Self.volume(named: String(parts[1]))
    }

    /// Whether `path` can be read without macOS showing a dialog. A refusal marks its folder as in use.
    public func allowsReading(_ path: String) -> Bool {
        guard let folder = folder(containing: path) else { return true }
        return state.withLock { state in
            state.inUse.insert(folder.id)
            return state.decisions[folder.id] == .granted
        }
    }

    /// Guarded folders that hold the user's projects, or that they already answered for.
    public var relevantFolders: [ProtectedFolder] {
        let ids = state.withLock { $0.inUse.union($0.decisions.keys) }
        let volumes = ids
            .filter { $0.hasPrefix(Self.volumePrefix) }
            .sorted()
            .map { Self.volume(named: String($0.dropFirst(Self.volumePrefix.count))) }
        return standardFolders.filter { ids.contains($0.id) } + volumes
    }

    public func state(of folder: ProtectedFolder) -> FolderAccessState {
        state.withLock { $0.decisions[folder.id] ?? .notAsked }
    }

    /// Reads the folder, which makes macOS show its dialog if the user hasn't answered yet.
    /// Blocks until they do, so call it off the main thread and only in response to a click.
    @discardableResult
    public func requestAccess(to folder: ProtectedFolder) -> FolderAccessState {
        if let allowed = probe(folder.path) {
            record([folder.id: allowed ? .granted : .denied])
        }
        return state(of: folder)
    }

    /// Picks up changes made in System Settings. Only folders macOS already has an answer for are read.
    public func recheckAnsweredFolders() {
        for folder in relevantFolders where [.granted, .denied].contains(state(of: folder)) {
            requestAccess(to: folder)
        }
    }

    /// The user moved on without allowing these; don't bring them up again.
    public func skipUnansweredFolders() {
        let unanswered = relevantFolders.filter { state(of: $0) == .notAsked }
        record(Dictionary(uniqueKeysWithValues: unanswered.map { ($0.id, .skipped) }))
    }

    private func record(_ changes: [String: FolderAccessState]) {
        state.withLock { state in
            state.decisions.merge(changes) { _, new in new }
            defaults.set(state.decisions.mapValues(\.rawValue), forKey: Self.decisionsKey)
            defaults.set(signature, forKey: Self.signatureKey)
        }
    }

    private static func contains(_ root: String, _ path: String) -> Bool {
        let root = root.lowercased(), path = path.lowercased()
        return path == root || path.hasPrefix(root + "/")
    }

    private static func volume(named name: String) -> ProtectedFolder {
        ProtectedFolder(id: volumePrefix + name, title: name, path: "/Volumes/" + name)
    }

    public static let listFolder: Probe = { path in
        guard let directory = opendir(path) else {
            return errno == EPERM || errno == EACCES ? false : nil
        }
        defer { closedir(directory) }
        errno = 0
        if readdir(directory) == nil, errno == EPERM || errno == EACCES {
            return false
        }
        return true
    }
}

/// The identity macOS stores next to a permission. It stays the same across builds signed with one
/// certificate and changes on every build that is signed ad hoc.
public enum CodeSignatureIdentity {
    public static let current: String = {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var requirement: SecRequirement?
        var text: CFString?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopyDesignatedRequirement(staticCode, [], &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text else {
            return "unsigned"
        }
        return text as String
    }()
}
