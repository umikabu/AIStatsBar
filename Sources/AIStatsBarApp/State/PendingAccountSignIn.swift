import Foundation
import AIStatsBarCore

public enum PendingSignInStatus: Equatable, Sendable {
    case waiting
    case connected(email: String?)
    case failed(String)
}

public struct PendingAccountSignIn: Equatable, Sendable {
    public let id: UUID
    public let providerID: ProviderID
    public let profileID: UUID?
    public let managedKind: ManagedAccountKind?
    public let label: String
    public let hasCustomLabel: Bool
    public let directoryPath: String?
    public var usesBackgroundBrowserFlow: Bool
    public let isAutoCreatedDirectory: Bool
    public var discoveredLoginURL: URL?
    public let terminalCommand: String?
    public let copyableCommand: String?
    public var status: PendingSignInStatus
    public let startedAt: Date

    public init(
        id: UUID = UUID(),
        providerID: ProviderID,
        profileID: UUID? = nil,
        managedKind: ManagedAccountKind? = nil,
        label: String,
        hasCustomLabel: Bool = true,
        directoryPath: String? = nil,
        usesBackgroundBrowserFlow: Bool = false,
        isAutoCreatedDirectory: Bool = false,
        discoveredLoginURL: URL? = nil,
        terminalCommand: String? = nil,
        copyableCommand: String? = nil,
        status: PendingSignInStatus = .waiting,
        startedAt: Date = Date()
    ) {
        self.id = id
        self.providerID = providerID
        self.profileID = profileID
        self.managedKind = managedKind
        self.label = label
        self.hasCustomLabel = hasCustomLabel
        self.directoryPath = directoryPath
        self.usesBackgroundBrowserFlow = usesBackgroundBrowserFlow
        self.isAutoCreatedDirectory = isAutoCreatedDirectory
        self.discoveredLoginURL = discoveredLoginURL
        self.terminalCommand = terminalCommand
        self.copyableCommand = copyableCommand
        self.status = status
        self.startedAt = startedAt
    }
}
