import Foundation
import AIStatsBarCore

public struct ConnectedAccountItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let providerID: ProviderID
    public let snapshotKey: String
    public let displayTitle: String
    public let customTag: String?
    public let accountEmail: String?
    public let planName: String?
    public let source: String
    public let sourceKind: AccountSourceKind
    public let lowestRemainingPercent: Double?
    public let isError: Bool
    public let isActiveAccount: Bool
    public let isCLIDefault: Bool
    public let supportsCLITerminal: Bool
    public let canSwitchCLIDefault: Bool
    public let managedProfile: ManagedAccountProfile?
    public let customProvider: CustomProviderConfig?
    public let snapshot: ProviderQuotaSnapshot?

    public init(
        id: String,
        providerID: ProviderID,
        snapshotKey: String,
        displayTitle: String,
        customTag: String? = nil,
        accountEmail: String? = nil,
        planName: String? = nil,
        source: String,
        sourceKind: AccountSourceKind,
        lowestRemainingPercent: Double? = nil,
        isError: Bool = false,
        isActiveAccount: Bool = false,
        isCLIDefault: Bool = false,
        supportsCLITerminal: Bool = false,
        canSwitchCLIDefault: Bool = false,
        managedProfile: ManagedAccountProfile? = nil,
        customProvider: CustomProviderConfig? = nil,
        snapshot: ProviderQuotaSnapshot? = nil
    ) {
        self.id = id
        self.providerID = providerID
        self.snapshotKey = snapshotKey
        self.displayTitle = displayTitle
        self.customTag = customTag
        self.accountEmail = accountEmail
        self.planName = planName
        self.source = source
        self.sourceKind = sourceKind
        self.lowestRemainingPercent = lowestRemainingPercent
        self.isError = isError
        self.isActiveAccount = isActiveAccount
        self.isCLIDefault = isCLIDefault
        self.supportsCLITerminal = supportsCLITerminal
        self.canSwitchCLIDefault = canSwitchCLIDefault
        self.managedProfile = managedProfile
        self.customProvider = customProvider
        self.snapshot = snapshot
    }
}
