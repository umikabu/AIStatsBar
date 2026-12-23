import AppKit
import Darwin
import Foundation
import Observation
import os
import AIStatsBarCore

public enum ProviderFilter: Hashable, Sendable {
    case all
    case provider(ProviderID)
}

public enum PopoverDestination: Equatable, Sendable {
    case quotas
    case addAccount
    case addProvider
    case settings
}

public enum ProviderManagerTab: String, CaseIterable, Identifiable, Sendable {
    case providers = "Providers"
    case apiKey = "API Key"
    case oauthCLI = "OAuth / CLI"
    case codexBarImport = "Import"

    public var id: String { rawValue }
}

@MainActor
@Observable
public final class UsageStore {
    private enum DefaultsKey {
        static let refreshIntervalMinutes = "aistatsbar.refreshIntervalMinutes"
        static let refreshOnPopoverOpen = "aistatsbar.refreshOnPopoverOpen"
        static let hideErroredProviders = "aistatsbar.hideErroredProviders"
        static let menuBarSourceMode = "aistatsbar.menuBarSourceMode"
        static let menuBarMultiProviderIDs = "aistatsbar.menuBarMultiProviderIDs"
        static let menuBarIconStyle = "aistatsbar.menuBarIconStyle"
        static let menuBarPercentStyle = "aistatsbar.menuBarPercentStyle"
        static let legacyMenuBarDisplayMode = "aistatsbar.menuBarDisplayMode"
        static let pinnedProviderID = "aistatsbar.pinnedProviderID"
        static let selectedFilter = "aistatsbar.selectedFilter"
        static let lastSelectedProviderID = "aistatsbar.lastSelectedProviderID"
        static let legacyShowDualPercentagesInMenuBar = "aistatsbar.showDualPercentagesInMenuBar"
        static let showResetCountdownsInMenuBar = "aistatsbar.showResetCountdownsInMenuBar"
        static let showContextPercentInMenuBar = "aistatsbar.showContextPercentInMenuBar"
        static let allTabContextPlacement = "aistatsbar.allTabContextPlacement"
        static let allTabHubCardOrder = "aistatsbar.allTabHubCardOrder"
        static let showMCPActivity = "aistatsbar.showMCPActivity"
        static let showBuiltInTools = "aistatsbar.showBuiltInTools"
        static let mcpCardPlacement = "aistatsbar.mcpCardPlacement"
        static let showSourceControl = "aistatsbar.showSourceControl"
        static let sourceControlCardPlacement = "aistatsbar.sourceControlCardPlacement"
        static let manualRepositoryPaths = "aistatsbar.manualRepositoryPaths"
        static let hiddenRepositoryPaths = "aistatsbar.hiddenRepositoryPaths"
        static let disabledProviderIDs = "aistatsbar.disabledProviderIDs"
        static let importFromCodexBarEnabled = "aistatsbar.importFromCodexBarEnabled"
        static let migratedPresentationV3 = "aistatsbar.migratedPresentationV3"
        static let customProviders = "aistatsbar.customProviders"
        static let managedAccountProfiles = "aistatsbar.managedAccountProfiles"
        static let selectedAccountKeyByProvider = "aistatsbar.selectedAccountKeyByProvider"
        static let activeCLIDefaultProfileIDByProvider = "aistatsbar.activeCLIDefaultProfileIDByProvider"
        static let accountTagsByKey = "aistatsbar.accountTagsByKey"
    }

    public static let quickAccountTags: [String] = ["Personal", "Work", "Side", "Team"]
    public static let maxMultiBarProviders: Int = 6

    private static let logger = Logger(subsystem: "com.umikabu.aistatsbar", category: "refresh")

    public private(set) var snapshots: [ProviderQuotaSnapshot] = []
    public private(set) var costSnapshotsByProvider: [ProviderID: ProviderCostSnapshot] = [:]
    public private(set) var conversationsByProvider: [ProviderID: [ConversationCostSummary]] = [:]
    public private(set) var loadingConversationProviders: Set<ProviderID> = []
    public private(set) var activeSessions: [SessionContextSnapshot] = []
    public private(set) var mcpSummaries: [ProviderMCPSummary] = []
    public private(set) var gitRepositories: [GitRepositorySnapshot] = []
    public private(set) var isLoadingSourceControl: Bool = false
    public private(set) var commitStatsByHash: [String: GitCommitStats] = [:]
    public private(set) var serviceStatusByProvider: [ProviderID: ProviderServiceStatus] = [:]
    public private(set) var loadingServiceStatusProviders: Set<ProviderID> = []
    public private(set) var adapterStatuses: [String: String] = [:]
    public private(set) var customProviders: [CustomProviderConfig] = []
    public private(set) var managedAccountProfiles: [ManagedAccountProfile] = []
    public private(set) var selectedAccountKeyByProvider: [ProviderID: String] = [:]
    public private(set) var activeCLIDefaultProfileIDByProvider: [ProviderID: UUID] = [:]
    public private(set) var accountTagsByKey: [String: String] = [:]
    public private(set) var codexBarTokenAccountsByProvider: [ProviderID: [CodexBarTokenAccountInfo]] = [:]
    public private(set) var disabledProviderIDs: Set<ProviderID> = []
    public private(set) var localProviderDetections: [ProviderID: BuiltInProviderDetection] = [:]
    public private(set) var isRefreshing: Bool = false
    public private(set) var isLoadingCosts: Bool = false
    public private(set) var lastUpdated: Date?
    public private(set) var lastError: String?
    public private(set) var now: Date = Date()
    public private(set) var isPopoverOpen: Bool = false
    public private(set) var codexBarExecutablePath: String?
    public private(set) var antigravityExecutablePath: String?
    public private(set) var isClaudeCLIInstalled: Bool = false
    public private(set) var isCodexCLIInstalled: Bool = false
    public private(set) var isGeminiCLIInstalled: Bool = false
    public private(set) var isCodexBarAppInstalled: Bool = false
    public private(set) var pendingSignIn: PendingAccountSignIn?
    public private(set) var isShellHookInstalled: Bool = false
    public var showShellHookPromptBanner: Bool = false
    public var transientBannerMessage: String?
#if DEBUG
    public var isShowcaseMode: Bool = false
#endif

    public private(set) var catalogVersion: String
    public private(set) var catalogSource: ParametricCatalogSource
    public private(set) var catalogModelCount: Int
    public private(set) var catalogStatusFeedCount: Int
    public private(set) var catalogUpdatedAt: Date?
    public private(set) var isRefreshingCatalog: Bool = false
    public private(set) var catalogSyncMessage: String?
    public private(set) var appUpdateStatus: AppUpdateStatus = .idle

    public var appVersionDisplay: String {
        appUpdateService.currentVersion
    }

    public var appBuildNumber: String? {
        guard let raw = Bundle.main.infoDictionary?["CFBundleVersion"] as? String else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public var developerName: String {
        "umikabu"
    }

    public var appCopyrightText: String {
        if let raw = Bundle.main.infoDictionary?["NSHumanReadableCopyright"] as? String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return "Copyright © 2026 \(developerName). All rights reserved."
    }

    public var githubRepositoryURL: URL {
        if let raw = Bundle.main.infoDictionary?["AIStatsBarRepositoryURL"] as? String,
           let parsed = ServiceStatusParser.validatedHTTPSURL(
               URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines))
           ),
           let host = parsed.host?.lowercased(),
           host == "github.com" || host == "www.github.com" {
            return parsed
        }
        return URL(string: "https://github.com/umikabu/AIStatsBar")!
    }

    public var activeDestination: PopoverDestination = .quotas
    public var initialProviderManagerTab: ProviderManagerTab = .providers
    public var preselectedAddAccountProviderID: ProviderID?

    public var selectedFilter: ProviderFilter {
        didSet {
            switch selectedFilter {
            case .all:
                defaults.set("all", forKey: DefaultsKey.selectedFilter)
            case .provider(let id):
                defaults.set("provider:\(id.rawValue)", forKey: DefaultsKey.selectedFilter)
                lastSelectedProviderID = id
                if serviceStatusByProvider[id] == nil,
                   hasServiceStatusSupport(for: id),
                   !isLoadingServiceStatus(for: id) {
                    Task { [weak self] in
                        await self?.refreshServiceStatuses(for: [id])
                    }
                }
            }
        }
    }

    public var lastSelectedProviderID: ProviderID {
        didSet {
            defaults.set(lastSelectedProviderID.rawValue, forKey: DefaultsKey.lastSelectedProviderID)
        }
    }

    public var refreshIntervalMinutes: Int {
        didSet {
            defaults.set(refreshIntervalMinutes, forKey: DefaultsKey.refreshIntervalMinutes)
            restartAutoRefreshLoop()
        }
    }

    public var refreshOnPopoverOpen: Bool {
        didSet {
            defaults.set(refreshOnPopoverOpen, forKey: DefaultsKey.refreshOnPopoverOpen)
        }
    }

    public var hideErroredProviders: Bool {
        didSet {
            defaults.set(hideErroredProviders, forKey: DefaultsKey.hideErroredProviders)
            if hideErroredProviders,
               case .provider(let filteredID) = selectedFilter {
                let matching = snapshots.filter { $0.providerID == filteredID }
                if !matching.isEmpty && matching.allSatisfy(\.status.isError) {
                    selectedFilter = .all
                }
            }
        }
    }

    public var menuBarSourceMode: MenuBarSourceMode {
        didSet {
            defaults.set(menuBarSourceMode.rawValue, forKey: DefaultsKey.menuBarSourceMode)
            if menuBarSourceMode == .multipleProviders,
               menuBarMultiProviderIDs.isEmpty,
               !enabledSnapshots.isEmpty {
                menuBarMultiProviderIDs = MenuBarPresentationResolver.defaultMultiProviderIDs(from: enabledSnapshots)
            }
        }
    }

    public var menuBarMultiProviderIDs: [ProviderID] {
        didSet {
            defaults.set(menuBarMultiProviderIDs.map(\.rawValue), forKey: DefaultsKey.menuBarMultiProviderIDs)
        }
    }

    public var menuBarIconStyle: MenuBarIconStyle {
        didSet {
            defaults.set(menuBarIconStyle.rawValue, forKey: DefaultsKey.menuBarIconStyle)
        }
    }

    public var menuBarPercentStyle: MenuBarPercentStyle {
        didSet {
            defaults.set(menuBarPercentStyle.rawValue, forKey: DefaultsKey.menuBarPercentStyle)
        }
    }

    public var showResetCountdownsInMenuBar: Bool {
        didSet {
            defaults.set(showResetCountdownsInMenuBar, forKey: DefaultsKey.showResetCountdownsInMenuBar)
        }
    }

    public var showContextPercentInMenuBar: Bool {
        didSet {
            defaults.set(showContextPercentInMenuBar, forKey: DefaultsKey.showContextPercentInMenuBar)
            guard oldValue != showContextPercentInMenuBar else { return }
            restartContextLoop()
            if showContextPercentInMenuBar {
                Task { [weak self] in
                    await self?.refreshSessionContexts(force: true)
                }
            }
        }
    }

    public var allTabContextPlacement: AllTabContextPlacement {
        didSet {
            defaults.set(allTabContextPlacement.rawValue, forKey: DefaultsKey.allTabContextPlacement)
        }
    }

    public var allTabHubCardOrder: [AllTabHubCard] {
        didSet {
            defaults.set(allTabHubCardOrder.map(\.rawValue), forKey: DefaultsKey.allTabHubCardOrder)
        }
    }

    public var showMCPActivity: Bool {
        didSet {
            defaults.set(showMCPActivity, forKey: DefaultsKey.showMCPActivity)
            if showMCPActivity && !oldValue {
                Task { [weak self] in
                    await self?.refreshMCPUsage(force: true)
                }
            }
        }
    }

    public var mcpCardPlacement: MCPCardPlacement {
        didSet {
            defaults.set(mcpCardPlacement.rawValue, forKey: DefaultsKey.mcpCardPlacement)
        }
    }

    public var showBuiltInTools: Bool {
        didSet {
            defaults.set(showBuiltInTools, forKey: DefaultsKey.showBuiltInTools)
        }
    }

    public var showSourceControl: Bool {
        didSet {
            defaults.set(showSourceControl, forKey: DefaultsKey.showSourceControl)
            if showSourceControl && !oldValue {
                Task { [weak self] in
                    await self?.refreshSourceControl(force: true)
                }
            }
        }
    }

    public var sourceControlCardPlacement: SourceControlCardPlacement {
        didSet {
            defaults.set(sourceControlCardPlacement.rawValue, forKey: DefaultsKey.sourceControlCardPlacement)
        }
    }

    public var manualRepositoryPaths: [String] {
        didSet {
            defaults.set(manualRepositoryPaths, forKey: DefaultsKey.manualRepositoryPaths)
        }
    }

    public var hiddenRepositoryPaths: [String] {
        didSet {
            defaults.set(hiddenRepositoryPaths, forKey: DefaultsKey.hiddenRepositoryPaths)
        }
    }

    public var pinnedProviderID: ProviderID {
        didSet {
            defaults.set(pinnedProviderID.rawValue, forKey: DefaultsKey.pinnedProviderID)
        }
    }

    public var importFromCodexBarEnabled: Bool {
        didSet {
            defaults.set(importFromCodexBarEnabled, forKey: DefaultsKey.importFromCodexBarEnabled)
            guard oldValue != importFromCodexBarEnabled else { return }
            if !importFromCodexBarEnabled {
                costSnapshotsByProvider = [:]
                freshConversationProviders.removeAll()
                codexBarProviders = []
                codexBarCatalogError = nil
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.importFromCodexBarEnabled && self.codexBarExecutablePath != nil {
                    await self.loadCodexBarProviders()
                }
                await self.refresh()
            }
        }
    }

    public var codexBarProviders: [CodexBarProviderEntry] = []
    public var isLoadingCodexBarProviders = false
    public var codexBarCatalogError: String?

    public var launchAtLoginEnabled: Bool {
        didSet {
            guard !isSyncingLaunchAtLogin, oldValue != launchAtLoginEnabled else { return }
            applyLaunchAtLoginToggle()
        }
    }
    public private(set) var launchAtLoginStatus: LaunchAtLoginSystemStatus = .notRegistered
    public private(set) var launchAtLoginError: String?

    private let customAdaptersOverride: [any UsageProviderAdapter]?
    private let standaloneAdapters: [any UsageProviderAdapter]
    private let codexBarAdapter: CodexBarCLIAdapter
    private let costAdapter: CodexBarCostAdapter
    private let conversationCostService: ConversationCostService
    private let codexBarConfigManager: CodexBarConfigManager
    private let sessionContextScanner: LocalSessionContextScanner
    private let mcpUsageScanner: LocalMCPUsageScanner
    private let gitRepositoryScanner: LocalGitRepositoryScanner
    private let serviceStatusService: ServiceStatusService
    private let launchAtLoginService: LaunchAtLoginService
    private let accountSwitchService: AccountSwitchService
    private let secretStore: SecretStoring
    private let catalogStore: ParametricCatalogStore
    private let appUpdateService: AppUpdateService
    private let defaults: UserDefaults
    private let customConfigsLock: OSAllocatedUnfairLock<[CustomProviderConfig]>
    private let managedProfilesLock: OSAllocatedUnfairLock<[ManagedAccountProfile]>
    private let activeCLIDefaultsLock: OSAllocatedUnfairLock<[ProviderID: UUID]>
    private let oauthAuthenticator = LoopbackOAuthAuthenticator()
    private var isSyncingLaunchAtLogin = false
    private var freshConversationProviders: Set<ProviderID> = []
    private var pendingSourceControlRescan = false
    private var isLoadingSessionContexts = false
    private var isLoadingMCPUsage = false
    private var isRefreshingLocalDetections = false
    private var lastSessionContextScanAt: Date?
    private var lastMCPScanAt: Date?
    private var lastSourceControlScanAt: Date?
    private var hasStarted = false
    private var refreshLoopTask: Task<Void, Never>?
    private var contextLoopTask: Task<Void, Never>?
    private var activeBackgroundLoginSession: BackgroundLoginSession?
    private var signInWatchTask: Task<Void, Never>?
    private var transientBannerTask: Task<Void, Never>?
    private var rawSnapshots: [ProviderQuotaSnapshot] = []

    public init(
        adapters: [any UsageProviderAdapter]? = nil,
        costAdapter: CodexBarCostAdapter = CodexBarCostAdapter(),
        conversationCostService: ConversationCostService = ConversationCostService(),
        codexBarConfigManager: CodexBarConfigManager = CodexBarConfigManager(),
        sessionContextScanner: LocalSessionContextScanner = LocalSessionContextScanner(),
        mcpUsageScanner: LocalMCPUsageScanner = LocalMCPUsageScanner(),
        gitRepositoryScanner: LocalGitRepositoryScanner = LocalGitRepositoryScanner(),
        serviceStatusService: ServiceStatusService = ServiceStatusService(),
        launchAtLoginService: LaunchAtLoginService? = nil,
        accountSwitchService: AccountSwitchService = AccountSwitchService(),
        secretStore: SecretStoring = KeychainStore(),
        catalogStore: ParametricCatalogStore = .shared,
        appUpdateService: AppUpdateService = AppUpdateService(),
        defaults: UserDefaults = .standard
    ) {
        let resolvedLaunchService = launchAtLoginService ?? LaunchAtLoginService(defaults: defaults)
        self.costAdapter = costAdapter
        self.conversationCostService = conversationCostService
        self.codexBarConfigManager = codexBarConfigManager
        self.sessionContextScanner = sessionContextScanner
        self.mcpUsageScanner = mcpUsageScanner
        self.gitRepositoryScanner = gitRepositoryScanner
        self.serviceStatusService = serviceStatusService
        self.launchAtLoginService = resolvedLaunchService
        self.accountSwitchService = accountSwitchService
        self.secretStore = secretStore
        self.catalogStore = catalogStore
        self.appUpdateService = appUpdateService
        self.defaults = defaults

        let initialCatalog = catalogStore.activeCatalog
        self.catalogVersion = initialCatalog.catalogVersion
        self.catalogSource = catalogStore.source
        self.catalogModelCount = initialCatalog.modelPricing.count
        self.catalogStatusFeedCount = initialCatalog.serviceStatusFeeds.count
        self.catalogUpdatedAt = initialCatalog.updatedAtDate ?? catalogStore.lastSyncedAt
        self.launchAtLoginEnabled = resolvedLaunchService.storedPreference
        self.launchAtLoginStatus = resolvedLaunchService.refreshSystemStatus()
        self.isShellHookInstalled = accountSwitchService.isShellHookInstalled()

        let loadedConfigs: [CustomProviderConfig]
        if let rawData = defaults.data(forKey: DefaultsKey.customProviders),
           let decoded = try? JSONDecoder().decode([CustomProviderConfig].self, from: rawData) {
            loadedConfigs = decoded
        } else {
            loadedConfigs = []
        }
        self.customProviders = loadedConfigs
        let configsLock = OSAllocatedUnfairLock(initialState: loadedConfigs)
        self.customConfigsLock = configsLock

        let loadedProfiles: [ManagedAccountProfile]
        if let rawProfileData = defaults.data(forKey: DefaultsKey.managedAccountProfiles),
           let decodedProfiles = try? JSONDecoder().decode([ManagedAccountProfile].self, from: rawProfileData) {
            loadedProfiles = decodedProfiles
        } else {
            loadedProfiles = []
        }
        self.managedAccountProfiles = loadedProfiles
        let profilesLock = OSAllocatedUnfairLock(initialState: loadedProfiles)
        self.managedProfilesLock = profilesLock

        if let rawSelectedAccounts = defaults.dictionary(forKey: DefaultsKey.selectedAccountKeyByProvider) as? [String: String] {
            var parsedSelected: [ProviderID: String] = [:]
            for (rawPID, key) in rawSelectedAccounts where !rawPID.isEmpty && !key.isEmpty {
                parsedSelected[ProviderID(rawPID)] = key
            }
            self.selectedAccountKeyByProvider = parsedSelected
        } else {
            self.selectedAccountKeyByProvider = [:]
        }

        var loadedActiveDefaults: [ProviderID: UUID] = [:]
        if let rawActiveDefaults = defaults.dictionary(forKey: DefaultsKey.activeCLIDefaultProfileIDByProvider) as? [String: String] {
            for (rawPID, rawUUID) in rawActiveDefaults {
                if !rawPID.isEmpty, let uuid = UUID(uuidString: rawUUID) {
                    loadedActiveDefaults[ProviderID(rawPID)] = uuid
                }
            }
        }
        self.activeCLIDefaultProfileIDByProvider = loadedActiveDefaults
        let activeDefaultsLock = OSAllocatedUnfairLock(initialState: loadedActiveDefaults)
        self.activeCLIDefaultsLock = activeDefaultsLock

        var loadedTags: [String: String] = [:]
        if let rawTags = defaults.dictionary(forKey: DefaultsKey.accountTagsByKey) as? [String: String] {
            for (key, value) in rawTags {
                let normKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let trimmedVal = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !normKey.isEmpty && !trimmedVal.isEmpty {
                    loadedTags[normKey] = trimmedVal
                }
            }
        }
        self.accountTagsByKey = loadedTags

        let customAdapter = CustomProviderAdapter(
            configsProvider: { configsLock.withLock { $0 } },
            secretStore: secretStore
        )
        let managedProfileAdapter = ManagedAccountProfileAdapter(
            profilesProvider: { profilesLock.withLock { $0 } },
            activeCLIDefaultsProvider: { activeDefaultsLock.withLock { $0 } },
            secretStore: secretStore,
            switchService: accountSwitchService
        )
        self.customAdaptersOverride = adapters
        self.standaloneAdapters = [AntigravityCLIAdapter(), customAdapter, managedProfileAdapter]
        self.codexBarAdapter = CodexBarCLIAdapter()

        let rawDisabled = defaults.stringArray(forKey: DefaultsKey.disabledProviderIDs) ?? []
        self.disabledProviderIDs = Set(rawDisabled.map { ProviderID($0) })

        if defaults.object(forKey: DefaultsKey.importFromCodexBarEnabled) != nil {
            self.importFromCodexBarEnabled = defaults.bool(forKey: DefaultsKey.importFromCodexBarEnabled)
        } else {
            self.importFromCodexBarEnabled = CodexBarCLIAdapter.resolveExecutablePath() != nil
        }

        let savedInterval = defaults.integer(forKey: DefaultsKey.refreshIntervalMinutes)
        self.refreshIntervalMinutes = [1, 2, 5, 10].contains(savedInterval) ? savedInterval : 2

        if defaults.object(forKey: DefaultsKey.refreshOnPopoverOpen) != nil {
            self.refreshOnPopoverOpen = defaults.bool(forKey: DefaultsKey.refreshOnPopoverOpen)
        } else {
            self.refreshOnPopoverOpen = false
        }

        if defaults.object(forKey: DefaultsKey.hideErroredProviders) != nil {
            self.hideErroredProviders = defaults.bool(forKey: DefaultsKey.hideErroredProviders)
        } else {
            self.hideErroredProviders = true
        }

        if let rawLastProvider = defaults.string(forKey: DefaultsKey.lastSelectedProviderID),
           !rawLastProvider.isEmpty {
            self.lastSelectedProviderID = ProviderID(rawLastProvider)
        } else {
            self.lastSelectedProviderID = .antigravity
        }

        if let rawFilter = defaults.string(forKey: DefaultsKey.selectedFilter),
           rawFilter.hasPrefix("provider:") {
            let rawID = String(rawFilter.dropFirst("provider:".count))
            self.selectedFilter = rawID.isEmpty ? .all : .provider(ProviderID(rawID))
        } else {
            self.selectedFilter = .all
        }

        let rawMultiProviderIDs = defaults.stringArray(forKey: DefaultsKey.menuBarMultiProviderIDs) ?? []
        var loadedMultiProviderIDs: [ProviderID] = []
        var seenMultiIDs = Set<ProviderID>()
        for rawID in rawMultiProviderIDs {
            let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let providerID = ProviderID(trimmed)
            if seenMultiIDs.insert(providerID).inserted {
                loadedMultiProviderIDs.append(providerID)
            }
        }
        self.menuBarMultiProviderIDs = loadedMultiProviderIDs

        if !defaults.bool(forKey: DefaultsKey.migratedPresentationV3) {
            let legacyMode = defaults.string(forKey: DefaultsKey.legacyMenuBarDisplayMode)
            let migratedSource: MenuBarSourceMode
            switch legacyMode {
            case "pinnedProvider":
                migratedSource = .pinnedProvider
            case "lowestRemaining":
                migratedSource = .lowestAcrossAll
            default:
                migratedSource = .lastClicked
            }

            let migratedPercent: MenuBarPercentStyle
            if legacyMode == "iconOnly" {
                migratedPercent = .hidden
            } else if defaults.object(forKey: DefaultsKey.legacyShowDualPercentagesInMenuBar) != nil {
                migratedPercent = defaults.bool(forKey: DefaultsKey.legacyShowDualPercentagesInMenuBar)
                    ? .dual5hWeekly
                    : .singleLowest
            } else {
                migratedPercent = .dual5hWeekly
            }

            self.menuBarSourceMode = migratedSource
            self.menuBarIconStyle = .logoAndRing
            self.menuBarPercentStyle = migratedPercent

            defaults.set(migratedSource.rawValue, forKey: DefaultsKey.menuBarSourceMode)
            defaults.set(MenuBarIconStyle.logoAndRing.rawValue, forKey: DefaultsKey.menuBarIconStyle)
            defaults.set(migratedPercent.rawValue, forKey: DefaultsKey.menuBarPercentStyle)
            defaults.set(true, forKey: DefaultsKey.migratedPresentationV3)
        } else {
            if let rawSource = defaults.string(forKey: DefaultsKey.menuBarSourceMode),
               let parsedSource = MenuBarSourceMode(rawValue: rawSource) {
                self.menuBarSourceMode = parsedSource
            } else {
                self.menuBarSourceMode = .lastClicked
            }

            if let rawIconStyle = defaults.string(forKey: DefaultsKey.menuBarIconStyle),
               let parsedIconStyle = MenuBarIconStyle(rawValue: rawIconStyle) {
                self.menuBarIconStyle = parsedIconStyle
            } else {
                self.menuBarIconStyle = .logoAndRing
            }

            if let rawPercentStyle = defaults.string(forKey: DefaultsKey.menuBarPercentStyle),
               let parsedPercentStyle = MenuBarPercentStyle(rawValue: rawPercentStyle) {
                self.menuBarPercentStyle = parsedPercentStyle
            } else {
                self.menuBarPercentStyle = .dual5hWeekly
            }
        }

        if defaults.object(forKey: DefaultsKey.showResetCountdownsInMenuBar) != nil {
            self.showResetCountdownsInMenuBar = defaults.bool(forKey: DefaultsKey.showResetCountdownsInMenuBar)
        } else {
            self.showResetCountdownsInMenuBar = false
        }

        if defaults.object(forKey: DefaultsKey.showContextPercentInMenuBar) != nil {
            self.showContextPercentInMenuBar = defaults.bool(forKey: DefaultsKey.showContextPercentInMenuBar)
        } else {
            self.showContextPercentInMenuBar = true
        }

        if let rawPlacement = defaults.string(forKey: DefaultsKey.allTabContextPlacement),
           let parsedPlacement = AllTabContextPlacement(rawValue: rawPlacement) {
            self.allTabContextPlacement = parsedPlacement
        } else {
            self.allTabContextPlacement = .topSummary
        }

        let rawCardOrder = defaults.stringArray(forKey: DefaultsKey.allTabHubCardOrder) ?? []
        self.allTabHubCardOrder = AllTabHubCard.normalizedOrder(
            rawCardOrder.compactMap(AllTabHubCard.init(rawValue:))
        )

        if let storedShowMCP = defaults.object(forKey: DefaultsKey.showMCPActivity) as? Bool {
            self.showMCPActivity = storedShowMCP
        } else if let rawMCPPlacement = defaults.string(forKey: DefaultsKey.mcpCardPlacement),
                  let parsedLegacyPlacement = MCPCardPlacement(rawValue: rawMCPPlacement),
                  parsedLegacyPlacement == .hidden {
            // Migrate legacy `.hidden` placement to the explicit toggle being OFF.
            self.showMCPActivity = false
        } else {
            self.showMCPActivity = true
        }

        if let rawMCPPlacement = defaults.string(forKey: DefaultsKey.mcpCardPlacement),
           let parsedMCPPlacement = MCPCardPlacement(rawValue: rawMCPPlacement),
           parsedMCPPlacement != .hidden {
            self.mcpCardPlacement = parsedMCPPlacement
        } else {
            self.mcpCardPlacement = .belowActiveSessions
        }

        if let storedShowBuiltInTools = defaults.object(forKey: DefaultsKey.showBuiltInTools) as? Bool {
            self.showBuiltInTools = storedShowBuiltInTools
        } else {
            self.showBuiltInTools = true
        }

        if let storedShowSourceControl = defaults.object(forKey: DefaultsKey.showSourceControl) as? Bool {
            self.showSourceControl = storedShowSourceControl
        } else if let rawSCPlacement = defaults.string(forKey: DefaultsKey.sourceControlCardPlacement),
                  let parsedLegacySC = SourceControlCardPlacement(rawValue: rawSCPlacement),
                  parsedLegacySC == .hidden {
            self.showSourceControl = false
        } else {
            self.showSourceControl = true
        }

        if let rawSCPlacement = defaults.string(forKey: DefaultsKey.sourceControlCardPlacement),
           let parsedSCPlacement = SourceControlCardPlacement(rawValue: rawSCPlacement),
           parsedSCPlacement != .hidden {
            self.sourceControlCardPlacement = parsedSCPlacement
        } else {
            self.sourceControlCardPlacement = .belowMCP
        }

        self.manualRepositoryPaths = defaults.stringArray(forKey: DefaultsKey.manualRepositoryPaths) ?? []
        self.hiddenRepositoryPaths = defaults.stringArray(forKey: DefaultsKey.hiddenRepositoryPaths) ?? []

        if let rawPinned = defaults.string(forKey: DefaultsKey.pinnedProviderID), !rawPinned.isEmpty {
            self.pinnedProviderID = ProviderID(rawPinned)
        } else {
            self.pinnedProviderID = .antigravity
        }
    }

    public func start() {
#if DEBUG
        if isShowcaseMode { return }
#endif
        guard !hasStarted else { return }
        hasStarted = true
        syncLaunchAtLoginAtStartup()
        restartAutoRefreshLoop()
        restartContextLoop()
        Task { [weak self] in
            guard let self else { return }
            await self.refreshLocalProviderDetectionsAsync()
            if self.importFromCodexBarEnabled && self.codexBarExecutablePath != nil {
                Task { [weak self] in
                    await self?.loadCodexBarProviders()
                }
            }
            await self.refresh()
        }
        Task(priority: .utility) { [weak self] in
            guard let self else { return }
            await self.refreshCatalogIfDue()
            await self.checkForAppUpdatesIfDue()
        }
    }

    public func refreshCatalogIfDue() async {
        guard !isRefreshingCatalog else { return }
        let storeRef = catalogStore
        let result = await Task.detached(priority: .utility) {
            await storeRef.refreshFromRemoteIfDue()
        }.value
        await applyCatalogRefreshResult(result, userInitiated: false)
    }

    public func refreshCatalogNow() async {
        guard !isRefreshingCatalog else { return }
        isRefreshingCatalog = true
        catalogSyncMessage = nil
        let storeRef = catalogStore
        let result = await Task.detached(priority: .utility) {
            await storeRef.refreshFromRemoteNow()
        }.value
        isRefreshingCatalog = false
        await applyCatalogRefreshResult(result, userInitiated: true)
    }

    private func applyCatalogRefreshResult(_ result: ParametricCatalogRefreshResult, userInitiated: Bool) async {
        catalogVersion = result.catalog.catalogVersion
        catalogSource = result.source
        catalogModelCount = result.catalog.modelPricing.count
        catalogStatusFeedCount = result.catalog.serviceStatusFeeds.count
        catalogUpdatedAt = result.catalog.updatedAtDate ?? catalogStore.lastSyncedAt

        if let error = result.errorMessage {
            if userInitiated {
                catalogSyncMessage = error
            }
            return
        }

        if result.updated {
            catalogSyncMessage = "Updated to v\(result.catalog.catalogVersion)"
            freshConversationProviders.removeAll()
            if importFromCodexBarEnabled {
                await refreshCostSnapshots()
            }
            await refreshSessionContexts(force: true)
            await refreshServiceStatuses()
        } else if userInitiated && !result.skippedBecauseNotDue {
            catalogSyncMessage = "Catalog v\(result.catalog.catalogVersion) is up to date."
        }
    }

    public func checkForAppUpdatesIfDue() async {
        guard case .idle = appUpdateStatus else { return }
        let service = appUpdateService
        let fetched = await Task.detached(priority: .utility) {
            await service.checkIfDue()
        }.value
        guard let result = fetched else {
            return
        }
        appUpdateStatus = result
    }

    public func checkForAppUpdatesNow() async {
        if case .checking = appUpdateStatus {
            return
        }
        appUpdateStatus = .checking
        let service = appUpdateService
        let result = await Task.detached(priority: .utility) {
            await service.checkNow()
        }.value
        appUpdateStatus = result
    }

    public func openUpdateDownloadURL(_ url: URL) {
        guard let validated = ServiceStatusParser.validatedHTTPSURL(url),
              let host = validated.host?.lowercased(),
              host == "github.com" || host == "www.github.com" else {
            return
        }
        NSWorkspace.shared.open(validated)
    }

    public func refreshLaunchAtLoginStatus() {
        let updated = launchAtLoginService.refreshSystemStatus()
        launchAtLoginStatus = updated
        if updated == .enabled {
            launchAtLoginError = nil
        }
    }

    public func openLoginItemsSettings() {
        launchAtLoginService.openSystemSettingsLoginItems()
    }

    private func syncLaunchAtLoginAtStartup() {
        applyLaunchAtLoginResult(launchAtLoginService.syncAtLaunch())
    }

    private func applyLaunchAtLoginToggle() {
        applyLaunchAtLoginResult(launchAtLoginService.setEnabled(launchAtLoginEnabled))
    }

    private func applyLaunchAtLoginResult(_ result: LaunchAtLoginSyncResult) {
        launchAtLoginStatus = result.systemStatus
        launchAtLoginError = result.errorMessage
        if launchAtLoginEnabled != result.isEnabled {
            isSyncingLaunchAtLogin = true
            launchAtLoginEnabled = result.isEnabled
            isSyncingLaunchAtLogin = false
        }
    }

    public func setPopoverOpen(_ open: Bool) {
        isPopoverOpen = open
        if open {
            now = Date()
        }
        restartContextLoop()
    }

    private func advanceClockIfNeeded(force: Bool = false) {
        let current = Date()
        if force || isPopoverOpen {
            now = current
            return
        }
        if showResetCountdownsInMenuBar {
            let oldMinute = Int(now.timeIntervalSince1970 / 60.0)
            let newMinute = Int(current.timeIntervalSince1970 / 60.0)
            if oldMinute != newMinute {
                now = current
            }
        }
    }

    public func refreshLocalProviderDetections() {
        Task { [weak self] in
            await self?.refreshLocalProviderDetectionsAsync()
        }
    }

    public func refreshLocalProviderDetectionsAsync() async {
        guard !isRefreshingLocalDetections else { return }
        isRefreshingLocalDetections = true
        defer { isRefreshingLocalDetections = false }

        let result = await Task.detached(priority: .utility) {
            (
                detections: BuiltInProviderCatalog.detectLocalEnvironment(),
                codexBarPath: CodexBarCLIAdapter.resolveExecutablePath(),
                antigravityPath: AntigravityCLIAdapter.resolveExecutablePath(),
                claudeInstalled: ProcessRunner.resolveExecutable(named: "claude") != nil,
                codexInstalled: ProcessRunner.resolveExecutable(named: "codex") != nil,
                geminiInstalled: ProcessRunner.resolveExecutable(named: "gemini") != nil,
                codexBarAppInstalled: FileManager.default.fileExists(atPath: "/Applications/CodexBar.app")
            )
        }.value

        localProviderDetections = result.detections
        codexBarExecutablePath = result.codexBarPath
        antigravityExecutablePath = result.antigravityPath
        isClaudeCLIInstalled = result.claudeInstalled
        isCodexCLIInstalled = result.codexInstalled
        isGeminiCLIInstalled = result.geminiInstalled
        isCodexBarAppInstalled = result.codexBarAppInstalled
    }

    public func openProviderManager(tab: ProviderManagerTab) {
        initialProviderManagerTab = tab
        activeDestination = .addProvider
    }

    public func isProviderEnabled(_ providerID: ProviderID) -> Bool {
        !disabledProviderIDs.contains(providerID)
    }

    public func setProviderEnabled(_ providerID: ProviderID, enabled: Bool) {
        if enabled {
            disabledProviderIDs.remove(providerID)
        } else {
            disabledProviderIDs.insert(providerID)
            if case .provider(let filteredID) = selectedFilter, filteredID == providerID {
                selectedFilter = .all
            }
        }
        let persisted = disabledProviderIDs.map(\.rawValue).sorted()
        defaults.set(persisted, forKey: DefaultsKey.disabledProviderIDs)
    }

    private var activeAdapters: [any UsageProviderAdapter] {
        if let customAdaptersOverride {
            return customAdaptersOverride
        }
        if importFromCodexBarEnabled {
            return standaloneAdapters + [codexBarAdapter]
        }
        return standaloneAdapters
    }

    public func stop() {
        refreshLoopTask?.cancel()
        refreshLoopTask = nil
        contextLoopTask?.cancel()
        contextLoopTask = nil
        activeBackgroundLoginSession?.cancel()
        activeBackgroundLoginSession = nil
        signInWatchTask?.cancel()
        signInWatchTask = nil
        transientBannerTask?.cancel()
        transientBannerTask = nil
        hasStarted = false
    }

    public func refreshSessionContexts(force: Bool = false) async {
#if DEBUG
        if isShowcaseMode { return }
#endif
        guard !isLoadingSessionContexts else { return }
        if !force,
           let lastSessionContextScanAt,
           Date().timeIntervalSince(lastSessionContextScanAt) < 3.0 {
            advanceClockIfNeeded()
            return
        }
        isLoadingSessionContexts = true
        defer { isLoadingSessionContexts = false }

        let scanner = sessionContextScanner
        let scanned = await Task.detached(priority: .utility) {
            scanner.scanActiveSessions()
        }.value
        lastSessionContextScanAt = Date()
        if activeSessions != scanned {
            activeSessions = scanned
        }
        advanceClockIfNeeded()
    }

    public func refreshMCPUsage(force: Bool = false) async {
#if DEBUG
        if isShowcaseMode { return }
#endif
        guard showMCPActivity, !isLoadingMCPUsage else { return }
        if !force,
           let lastMCPScanAt,
           Date().timeIntervalSince(lastMCPScanAt) < 15.0 {
            return
        }
        isLoadingMCPUsage = true
        defer { isLoadingMCPUsage = false }

        let scanner = mcpUsageScanner
        let scanned = await Task.detached(priority: .utility) {
            scanner.scanAllProviders()
        }.value
        lastMCPScanAt = Date()
        guard showMCPActivity else { return }
        if mcpSummaries != scanned {
            mcpSummaries = scanned
        }
        advanceClockIfNeeded()
    }

    public func refreshSourceControl(force: Bool = false) async {
#if DEBUG
        if isShowcaseMode { return }
#endif
        guard showSourceControl else { return }
        if isLoadingSourceControl {
            pendingSourceControlRescan = true
            return
        }
        if !force,
           let lastSourceControlScanAt,
           Date().timeIntervalSince(lastSourceControlScanAt) < 15.0 {
            return
        }

        isLoadingSourceControl = true
        let scanner = gitRepositoryScanner
        let manual = manualRepositoryPaths
        let hidden = hiddenRepositoryPaths

        let scanned = await Task.detached(priority: .utility) {
            await scanner.scanRepositories(manualPaths: manual, hiddenPaths: hidden)
        }.value

        lastSourceControlScanAt = Date()
        isLoadingSourceControl = false
        if showSourceControl {
            if gitRepositories != scanned {
                gitRepositories = scanned
            }
            advanceClockIfNeeded()
        }

        if pendingSourceControlRescan {
            pendingSourceControlRescan = false
            await refreshSourceControl(force: true)
        }
    }

    public func commitStats(rootPath: String, commitHash: String) -> GitCommitStats? {
        commitStatsByHash["\(rootPath):\(commitHash)"]
    }

    public func loadCommitStatsIfNeeded(rootPath: String, commitHash: String) async {
        let key = "\(rootPath):\(commitHash)"
        if commitStatsByHash[key] != nil {
            return
        }
        let scanner = gitRepositoryScanner
        let stats = await Task.detached(priority: .utility) {
            await scanner.fetchCommitStats(rootPath: rootPath, commitHash: commitHash)
        }.value
        if let stats {
            commitStatsByHash[key] = stats
        }
    }

    public func addManualRepository(path: String) {
        let normalized = Self.normalizeRepositoryPath(path)
        guard !normalized.isEmpty else { return }
        hiddenRepositoryPaths.removeAll { Self.normalizeRepositoryPath($0) == normalized }
        if !manualRepositoryPaths.contains(where: { Self.normalizeRepositoryPath($0) == normalized }) {
            manualRepositoryPaths.append(normalized)
        }
        Task { [weak self] in
            await self?.refreshSourceControl(force: true)
        }
    }

    public func removeManualRepository(path: String) {
        let normalized = Self.normalizeRepositoryPath(path)
        guard !normalized.isEmpty else { return }
        manualRepositoryPaths.removeAll { Self.normalizeRepositoryPath($0) == normalized }
        Task { [weak self] in
            await self?.refreshSourceControl(force: true)
        }
    }

    public func hideRepository(rootPath: String) {
        let normalized = Self.normalizeRepositoryPath(rootPath)
        guard !normalized.isEmpty else { return }
        manualRepositoryPaths.removeAll { Self.normalizeRepositoryPath($0) == normalized }
        if !hiddenRepositoryPaths.contains(where: { Self.normalizeRepositoryPath($0) == normalized }) {
            hiddenRepositoryPaths.append(normalized)
        }
        gitRepositories.removeAll { Self.normalizeRepositoryPath($0.rootPath) == normalized }
        Task { [weak self] in
            await self?.refreshSourceControl(force: true)
        }
    }

    public func unhideRepository(rootPath: String) {
        let normalized = Self.normalizeRepositoryPath(rootPath)
        guard !normalized.isEmpty else { return }
        hiddenRepositoryPaths.removeAll { Self.normalizeRepositoryPath($0) == normalized }
        Task { [weak self] in
            await self?.refreshSourceControl(force: true)
        }
    }

    private static func normalizeRepositoryPath(_ rawPath: String) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return URL(fileURLWithPath: trimmed)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
    }

    public func activeSessions(for providerID: ProviderID) -> [SessionContextSnapshot] {
        activeSessions.filter { $0.providerID == providerID }
    }

    public func activeSession(for providerID: ProviderID) -> SessionContextSnapshot? {
        activeSessions(for: providerID).first
    }

    public func costSnapshot(for providerID: ProviderID) -> ProviderCostSnapshot? {
        costSnapshotsByProvider[providerID]
    }

    public func conversations(for providerID: ProviderID) -> [ConversationCostSummary] {
        conversationsByProvider[providerID] ?? []
    }

    public func isLoadingConversations(for providerID: ProviderID) -> Bool {
        loadingConversationProviders.contains(providerID)
    }

    public func loadConversationsIfNeeded(for providerID: ProviderID, force: Bool = false) async {
#if DEBUG
        if isShowcaseMode { return }
#endif
        guard !loadingConversationProviders.contains(providerID) else { return }
        if !force && freshConversationProviders.contains(providerID) {
            return
        }

        if providerID != .antigravity && !importFromCodexBarEnabled {
            conversationsByProvider[providerID] = []
            freshConversationProviders.insert(providerID)
            return
        }

        loadingConversationProviders.insert(providerID)
        defer { loadingConversationProviders.remove(providerID) }

        let service = conversationCostService
        let snapshot = costSnapshot(for: providerID)
        let loaded = await Task.detached(priority: .utility) {
            await service.fetchConversations(for: providerID, costSnapshot: snapshot)
        }.value

        conversationsByProvider[providerID] = loaded
        freshConversationProviders.insert(providerID)
    }

    public func refreshCostSnapshots() async {
#if DEBUG
        if isShowcaseMode { return }
#endif
        guard importFromCodexBarEnabled else {
            costSnapshotsByProvider = [:]
            return
        }
        guard !isLoadingCosts else { return }
        isLoadingCosts = true
        defer { isLoadingCosts = false }

        do {
            let costSnapshots = try await costAdapter.fetchCostSnapshots()
            let activeCatalog = catalogStore.activeCatalog
            var mapped: [ProviderID: ProviderCostSnapshot] = [:]
            for item in costSnapshots {
                mapped[item.providerID] = item.fillingMissingCosts(using: activeCatalog)
            }
            costSnapshotsByProvider = mapped
        } catch {
            Self.logger.error("Cost snapshot refresh failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    public func serviceStatus(for providerID: ProviderID) -> ProviderServiceStatus? {
        serviceStatusByProvider[providerID]
    }

    public func hasServiceStatusSupport(for providerID: ProviderID) -> Bool {
        ProviderStatusCatalog.endpoint(for: providerID) != nil
    }

    public func isLoadingServiceStatus(for providerID: ProviderID) -> Bool {
        loadingServiceStatusProviders.contains(providerID)
    }

    public func refreshServiceStatuses(for providerIDs: [ProviderID]? = nil) async {
#if DEBUG
        if isShowcaseMode { return }
#endif
        let rawTargets = providerIDs ?? enabledSnapshots.map(\.providerID)
        var targets: [ProviderID] = []
        var seen: Set<ProviderID> = []
        for id in rawTargets where seen.insert(id).inserted {
            guard !disabledProviderIDs.contains(id),
                  hasServiceStatusSupport(for: id),
                  !loadingServiceStatusProviders.contains(id) else {
                continue
            }
            targets.append(id)
        }

        for disabledID in disabledProviderIDs {
            serviceStatusByProvider.removeValue(forKey: disabledID)
        }

        guard !targets.isEmpty else { return }

        loadingServiceStatusProviders.formUnion(targets)
        defer { loadingServiceStatusProviders.subtract(targets) }

        let fetched = await serviceStatusService.fetchStatuses(for: targets)

        for (providerID, status) in fetched {
            guard !disabledProviderIDs.contains(providerID) else { continue }
            serviceStatusByProvider[providerID] = status
        }
        now = Date()
    }

    public func refresh() async {
#if DEBUG
        if isShowcaseMode { return }
#endif
        guard !isRefreshing else { return }
        isRefreshing = true
        advanceClockIfNeeded()
        defer { isRefreshing = false }

        var preRefreshIDs = enabledSnapshots.map(\.providerID)
        if case .provider(let activeID) = selectedFilter, !preRefreshIDs.contains(activeID) {
            preRefreshIDs.append(activeID)
        }

        async let detectionsRefresh: Void = refreshLocalProviderDetectionsAsync()
        async let localScans: Void = { [self] in
            await self.refreshSessionContexts(force: true)
            await self.refreshMCPUsage(force: true)
            await self.refreshSourceControl(force: true)
        }()
        async let costRefresh: Void = refreshCostSnapshots()
        async let statusRefresh: Void = refreshServiceStatuses(for: preRefreshIDs)
        var collectedGroups: [[ProviderQuotaSnapshot]] = []
        var adapterErrors: [String] = []
        var updatedStatuses: [String: String] = [:]

        let currentAdapters = activeAdapters
        await withTaskGroup(of: (String, Result<[ProviderQuotaSnapshot], Error>).self) { group in
            for adapter in currentAdapters {
                group.addTask {
                    do {
                        let items = try await adapter.fetchSnapshots()
                        return (adapter.adapterName, .success(items))
                    } catch {
                        return (adapter.adapterName, .failure(error))
                    }
                }
            }

            for await (name, result) in group {
                switch result {
                case .success(let items):
                    collectedGroups.append(items)
                    let statusSummary = Self.summarizeAdapterResult(name: name, items: items)
                    updatedStatuses[name] = statusSummary
                    Self.logger.info("Adapter \(name, privacy: .public): \(statusSummary, privacy: .public)")
                case .failure(let error):
                    let message = error.localizedDescription
                    adapterErrors.append("\(name): \(message)")
                    updatedStatuses[name] = "Error: \(message)"
                    Self.logger.error("Adapter \(name, privacy: .public) failed: \(message, privacy: .private)")
                }
            }
        }

        adapterStatuses = updatedStatuses

        let merged = SnapshotMerger.merge(collectedGroups)
        let activeProfileKeys = Set(managedAccountProfiles.map { $0.accountKey.lowercased() })
        let activeCustomKeys = Set(customProviders.map { "custom:\($0.id.uuidString)".lowercased() })
        let filteredMerged = merged.filter { snap in
            switch snap.accountSourceKind {
            case .managedCLIProfile:
                guard let key = snap.accountKey?.lowercased() else { return false }
                return activeProfileKeys.contains(key)
            case .customKeychain:
                guard let key = snap.accountKey?.lowercased() else { return false }
                return activeCustomKeys.contains(key)
            case .primary, .codexBarTokenAccount:
                return true
            }
        }
        if !filteredMerged.isEmpty || adapterErrors.isEmpty {
            syncManagedProfileMetadata(from: filteredMerged)
            rawSnapshots = filteredMerged
            snapshots = ProviderQuotaSnapshot.applyingAccountTags(filteredMerged, tagsBySnapshotKey: accountTagsByKey)
            lastUpdated = Date()
            advanceClockIfNeeded()
            if case .provider(let filteredID) = selectedFilter,
               hideErroredProviders {
                let matching = filteredMerged.filter { $0.providerID == filteredID }
                if !matching.isEmpty && matching.allSatisfy(\.status.isError) {
                    selectedFilter = .all
                }
            }
        }

        _ = await detectionsRefresh

        if importFromCodexBarEnabled && codexBarExecutablePath != nil {
            if let dump = try? await codexBarConfigManager.fetchConfigDump() {
                codexBarTokenAccountsByProvider = dump.tokenAccountsByProvider
            }
        } else {
            codexBarTokenAccountsByProvider = [:]
        }

        _ = await localScans
        _ = await costRefresh
        _ = await statusRefresh

        let preRefreshSet = Set(preRefreshIDs)
        let newlyDiscoveredIDs = enabledSnapshots
            .map(\.providerID)
            .filter { !preRefreshSet.contains($0) }
        if !newlyDiscoveredIDs.isEmpty {
            await refreshServiceStatuses(for: newlyDiscoveredIDs)
        }
        for disabledID in disabledProviderIDs {
            serviceStatusByProvider.removeValue(forKey: disabledID)
        }

        freshConversationProviders.removeAll()

        if adapterErrors.isEmpty {
            lastError = nil
        } else {
            lastError = adapterErrors.joined(separator: " | ")
        }

        Task.detached(priority: .background) {
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    // MARK: - CodexBar Provider Catalog

    public func loadCodexBarProviders() async {
        guard !isLoadingCodexBarProviders else { return }
        guard codexBarExecutablePath != nil else {
            codexBarProviders = []
            codexBarCatalogError = nil
            return
        }

        isLoadingCodexBarProviders = true
        defer { isLoadingCodexBarProviders = false }

        do {
            async let providersTask = codexBarConfigManager.fetchProviders()
            async let dumpTask: CodexBarConfigDumpResult? = try? await codexBarConfigManager.fetchConfigDump()
            codexBarProviders = try await providersTask
            if let dump = await dumpTask {
                codexBarTokenAccountsByProvider = dump.tokenAccountsByProvider
            }
            codexBarCatalogError = nil
        } catch {
            codexBarCatalogError = error.localizedDescription
            Self.logger.error("CodexBar catalog load failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    public func toggleCodexBarProvider(slug: String, enabled: Bool) async throws {
        try await codexBarConfigManager.setEnabled(provider: slug, enabled: enabled)
        await loadCodexBarProviders()
        await refresh()
    }

    public func setCodexBarProviderSource(slug: String, source: String) async throws {
        try await codexBarConfigManager.setSource(provider: slug, source: source)
        await loadCodexBarProviders()
        await refresh()
    }

    public func saveCodexBarAPIKey(
        slug: String,
        apiKey: String,
        label: String? = nil,
        usageScope: String? = nil,
        organizationID: String? = nil,
        workspaceID: String? = nil
    ) async throws {
        try await codexBarConfigManager.setAPIKey(
            provider: slug,
            apiKey: apiKey,
            label: label,
            usageScope: usageScope,
            organizationID: organizationID,
            workspaceID: workspaceID
        )
        await loadCodexBarProviders()
        selectedFilter = .provider(ProviderID(slug))
        await refresh()
    }

    public func saveCodexBarCookie(slug: String, cookieHeader: String) async throws {
        try await codexBarConfigManager.setCookie(provider: slug, cookieHeader: cookieHeader)
        await loadCodexBarProviders()
        selectedFilter = .provider(ProviderID(slug))
        await refresh()
    }

    public func clearCodexBarCredential(
        slug: String,
        apiKey: Bool = false,
        cookie: Bool = false
    ) async throws {
        try await codexBarConfigManager.clearCredential(
            provider: slug,
            apiKey: apiKey,
            cookie: cookie
        )
        await loadCodexBarProviders()
        await refresh()
    }

    // MARK: - Custom Providers & OAuth

    public func testCustomProvider(
        config: CustomProviderConfig,
        secret: String
    ) async throws -> ProviderQuotaSnapshot {
        let adapter = CustomProviderAdapter(
            configsProvider: { [config] },
            secretStore: secretStore
        )
        return try await adapter.testConnection(config: config, secret: secret)
    }

    public func saveCustomProvider(
        config: CustomProviderConfig,
        secret: String
    ) throws {
        try secretStore.save(secret: secret, forKey: config.secretKey)
        customProviders.append(config)
        persistCustomProviders()
        selectedAccountKeyByProvider[config.providerID] = "custom:\(config.id.uuidString)"
        lastSelectedProviderID = config.providerID
        persistSelectedAccountKeys()
        selectedFilter = .provider(config.providerID)
        activeDestination = .quotas
        showTransientBanner("Connected \(config.displayName)")
        Task { [weak self] in
            await self?.refresh()
        }
    }

    public func removeCustomProvider(id: UUID) {
        let removedExisting = customProviders.first(where: { $0.id == id })
        if let existing = removedExisting {
            do {
                try secretStore.delete(forKey: existing.secretKey)
                try secretStore.delete(forKey: existing.refreshSecretKey)
            } catch {
                Self.logger.error("Failed to remove Keychain secret: \(error.localizedDescription, privacy: .public)")
            }
            let tagKey = "\(existing.providerID.rawValue)#custom:\(existing.id.uuidString)".lowercased()
            if accountTagsByKey.removeValue(forKey: tagKey) != nil {
                persistAccountTags()
            }
            let rawAccountKey = "custom:\(existing.id.uuidString)".lowercased()
            if let selectedKey = selectedAccountKeyByProvider[existing.providerID]?.lowercased(),
               selectedKey == rawAccountKey || selectedKey == tagKey {
                selectedAccountKeyByProvider.removeValue(forKey: existing.providerID)
                persistSelectedAccountKeys()
            }
        }
        customProviders.removeAll { $0.id == id }
        persistCustomProviders()

        let removedRawKey = "custom:\(id.uuidString)".lowercased()
        rawSnapshots.removeAll { snap in
            snap.accountSourceKind == .customKeychain &&
                snap.accountKey?.lowercased() == removedRawKey
        }
        snapshots = ProviderQuotaSnapshot.applyingAccountTags(rawSnapshots, tagsBySnapshotKey: accountTagsByKey)

        if let existing = removedExisting {
            showTransientBanner("Removed \(existing.displayName)")
        }
        Task { [weak self] in
            await self?.refresh()
        }
    }

    public func startOAuthPKCEFlow(config: CustomProviderConfig) async throws {
        guard let authorizeURL = config.oauthAuthorizeURL,
              let tokenURL = config.oauthTokenURL,
              let clientID = config.oauthClientID,
              !clientID.isEmpty else {
            throw OAuthPKCEError.invalidURL("Missing OAuth client ID or endpoints.")
        }

        let tokens = try await oauthAuthenticator.authenticate(
            authorizeEndpoint: authorizeURL,
            tokenEndpoint: tokenURL,
            clientID: clientID,
            scopes: config.oauthScopes
        ) { url in
            await MainActor.run {
                _ = NSWorkspace.shared.open(url)
            }
        }

        try secretStore.save(secret: tokens.accessToken, forKey: config.secretKey)
        if let refresh = tokens.refreshToken, !refresh.isEmpty {
            try secretStore.save(secret: refresh, forKey: config.refreshSecretKey)
        }
        customProviders.append(config)
        persistCustomProviders()
        selectedFilter = .provider(config.providerID)
        activeDestination = .quotas
        await refresh()
    }

    @discardableResult
    public func launchTerminalSignIn(
        command: String,
        title: String = "AIStatsBar Sign-In",
        subtitle: String? = "Complete sign-in in your browser, then you can close this window.",
        workingDirectory: String? = nil
    ) -> Bool {
        do {
            let scriptURL = try accountSwitchService.createTemporaryTerminalCommandFile(
                command: command,
                title: title,
                subtitle: subtitle,
                workingDirectory: workingDirectory
            )
            let terminalURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
                ?? URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")

            if FileManager.default.fileExists(atPath: terminalURL.path) {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                let logger = Self.logger
                NSWorkspace.shared.open(
                    [scriptURL],
                    withApplicationAt: terminalURL,
                    configuration: configuration
                ) { _, error in
                    if let error {
                        logger.error("Failed to open Terminal sign-in script: \(error.localizedDescription, privacy: .public)")
                    }
                }
                return true
            }

            if NSWorkspace.shared.open(scriptURL) {
                return true
            }
        } catch {
            Self.logger.error("Failed to create Terminal sign-in script: \(error.localizedDescription, privacy: .public)")
        }

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        return false
    }

    @discardableResult
    public func launchAccountTerminal(
        providerID: ProviderID,
        profile: ManagedAccountProfile?,
        displayLabel: String,
        workingDirectory: String? = nil
    ) -> Bool {
        guard let command = profile?.terminalLaunchCommand
                ?? AccountSwitchService.primaryTerminalLaunchCommand(for: providerID) else {
            return false
        }
        let title = "AIStatsBar — \(providerID.displayName) (\(displayLabel))"
        let subtitle: String
        if let workingDirectory = workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
           !workingDirectory.isEmpty {
            subtitle = "Directory: \(workingDirectory)"
        } else {
            subtitle = "Directory: ~"
        }
        return launchTerminalSignIn(
            command: command,
            title: title,
            subtitle: subtitle,
            workingDirectory: workingDirectory
        )
    }

    public func chooseProjectFolderAndLaunchTerminal(
        providerID: ProviderID,
        profile: ManagedAccountProfile?,
        displayLabel: String
    ) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Choose Project Folder"
        panel.prompt = "Open Here"
        panel.message = "Open \(providerID.displayName) (\(displayLabel)) in Terminal inside this folder."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.level = .floating
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                _ = self?.launchAccountTerminal(
                    providerID: providerID,
                    profile: profile,
                    displayLabel: displayLabel,
                    workingDirectory: url.path
                )
            }
        }
    }

    public func copyShellExport(providerID: ProviderID, profile: ManagedAccountProfile?) {
        if let profile {
            copyToClipboard(profile.shellExportCommand)
        } else if let resetCommand = AccountSwitchService.primaryShellResetCommand(for: providerID) {
            copyToClipboard(resetCommand)
        }
    }

    public func openCodexBarApp() -> Bool {
        let url = URL(fileURLWithPath: "/Applications/CodexBar.app")
        guard FileManager.default.fileExists(atPath: url.path) else {
            return false
        }
        NSWorkspace.shared.open(url)
        return true
    }

    // MARK: - Multi-Account & Easy Switch

    public var shellHookSnippet: String {
        accountSwitchService.shellSourceSnippet
    }

    public func refreshShellHookStatus() {
        isShellHookInstalled = accountSwitchService.isShellHookInstalled()
    }

    public func installShellHook() throws {
        try accountSwitchService.installShellHook()
        isShellHookInstalled = true
        showShellHookPromptBanner = false
        showTransientBanner("Terminal Auto-Switch enabled (~/.zshrc)")
    }

    public func uninstallShellHook() throws {
        try accountSwitchService.uninstallShellHook()
        isShellHookInstalled = false
    }

    public func showTransientBanner(_ message: String) {
        transientBannerTask?.cancel()
        transientBannerMessage = message
        transientBannerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.transientBannerMessage = nil
        }
    }

    public func shellExportCommand(for profile: ManagedAccountProfile) -> String {
        profile.shellExportCommand
    }

    public func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    public func selectAccount(providerID: ProviderID, snapshot: ProviderQuotaSnapshot) {
        selectedAccountKeyByProvider[providerID] = snapshot.snapshotKey
        lastSelectedProviderID = providerID
        persistSelectedAccountKeys()
    }

    public func customTag(for snapshot: ProviderQuotaSnapshot) -> String? {
        let count = snapshots.filter { $0.providerID == snapshot.providerID }.count
        return ProviderQuotaSnapshot.resolvedCustomTag(
            for: snapshot,
            tagsBySnapshotKey: accountTagsByKey,
            providerAccountCount: max(1, count)
        )
    }

    public func customTag(
        forSnapshotKey snapshotKey: String,
        providerID: ProviderID,
        accountEmail: String? = nil,
        sourceKind: AccountSourceKind = .primary
    ) -> String? {
        let normalized = snapshotKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let exact = accountTagsByKey[normalized]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !exact.isEmpty {
            return exact
        }
        if let email = accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
            let emailKey = "\(providerID.rawValue)#\(email)".lowercased()
            if let matched = accountTagsByKey[emailKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !matched.isEmpty {
                return matched
            }
        }
        let count = snapshots.filter { $0.providerID == providerID }.count
        if count <= 1 && sourceKind == .primary {
            let primaryKey = providerID.rawValue.lowercased()
            if let fallback = accountTagsByKey[primaryKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !fallback.isEmpty {
                return fallback
            }
        }
        return nil
    }

    public func setAccountTag(_ rawTag: String?, for snapshot: ProviderQuotaSnapshot) {
        setAccountTag(
            rawTag,
            snapshotKey: snapshot.snapshotKey,
            providerID: snapshot.providerID,
            accountEmail: snapshot.accountEmail,
            sourceKind: snapshot.accountSourceKind,
            managedProfileID: managedProfile(for: snapshot)?.id
        )
    }

    public func setAccountTag(
        _ rawTag: String?,
        snapshotKey: String,
        providerID: ProviderID,
        accountEmail: String? = nil,
        sourceKind: AccountSourceKind = .primary,
        managedProfileID: UUID? = nil
    ) {
        let trimmed = rawTag?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let normalizedKey = snapshotKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedKey.isEmpty else { return }

        if trimmed.isEmpty {
            accountTagsByKey.removeValue(forKey: normalizedKey)
            if let email = accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
                accountTagsByKey.removeValue(forKey: "\(providerID.rawValue)#\(email)".lowercased())
            }
            let count = snapshots.filter { $0.providerID == providerID }.count
            if sourceKind == .primary && count <= 1 {
                accountTagsByKey.removeValue(forKey: providerID.rawValue.lowercased())
            }
        } else {
            accountTagsByKey[normalizedKey] = trimmed
            if let profileID = managedProfileID,
               let index = managedAccountProfiles.firstIndex(where: { $0.id == profileID }) {
                managedAccountProfiles[index] = managedAccountProfiles[index].withLabel(trimmed)
                persistManagedAccountProfiles()
            }
        }

        persistAccountTags()
        snapshots = ProviderQuotaSnapshot.applyingAccountTags(rawSnapshots, tagsBySnapshotKey: accountTagsByKey)
    }

    public func connectedAccounts(for providerID: ProviderID? = nil) -> [ConnectedAccountItem] {
        var items: [ConnectedAccountItem] = []
        var seenKeys: Set<String> = []

        for snapshot in snapshots {
            if let providerID {
                guard snapshot.providerID == providerID else { continue }
            } else if disabledProviderIDs.contains(snapshot.providerID) {
                continue
            }

            let isUserConfigured = snapshot.accountSourceKind == .managedCLIProfile ||
                snapshot.accountSourceKind == .customKeychain
            guard !snapshot.status.isError || isUserConfigured else {
                continue
            }

            let key = snapshot.snapshotKey.lowercased()
            guard seenKeys.insert(key).inserted else { continue }

            let profile = managedProfile(for: snapshot)
            if snapshot.accountSourceKind == .managedCLIProfile && profile == nil {
                continue
            }
            let customConfig: CustomProviderConfig? = {
                guard snapshot.accountSourceKind == .customKeychain,
                      let accountKey = snapshot.accountKey else {
                    return nil
                }
                return customProviders.first {
                    "custom:\($0.id.uuidString)".caseInsensitiveCompare(accountKey) == .orderedSame
                }
            }()
            if snapshot.accountSourceKind == .customKeychain && customConfig == nil {
                continue
            }

            let tag = customTag(for: snapshot)
            let trimmedEmail = snapshot.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines)
            let nonEmptyEmail = (trimmedEmail?.isEmpty == false) ? trimmedEmail : nil
            let title = tag ?? nonEmptyEmail ?? snapshot.compactAccountLabel
            let hasManagedForProvider = managedAccountProfiles.contains { $0.providerID == snapshot.providerID }
            let supportsCLITerminal = (profile != nil) ||
                (snapshot.accountSourceKind == .primary && AccountSwitchService.supportsCLIEasySwitch(for: snapshot.providerID))
            let canSwitchCLIDefault = (profile != nil) ||
                (snapshot.accountSourceKind == .primary &&
                 AccountSwitchService.supportsCLIEasySwitch(for: snapshot.providerID) &&
                 hasManagedForProvider)

            items.append(
                ConnectedAccountItem(
                    id: key,
                    providerID: snapshot.providerID,
                    snapshotKey: snapshot.snapshotKey,
                    displayTitle: title,
                    customTag: tag,
                    accountEmail: nonEmptyEmail,
                    planName: snapshot.planName,
                    source: snapshot.source,
                    sourceKind: snapshot.accountSourceKind,
                    lowestRemainingPercent: snapshot.lowestRemainingPercent,
                    isError: snapshot.status.isError,
                    isActiveAccount: snapshot.isActiveAccount,
                    isCLIDefault: isActiveCLIDefault(for: snapshot),
                    supportsCLITerminal: supportsCLITerminal,
                    canSwitchCLIDefault: canSwitchCLIDefault,
                    managedProfile: profile,
                    customProvider: customConfig,
                    snapshot: snapshot
                )
            )
        }

        for profile in managedAccountProfiles {
            if let providerID {
                guard profile.providerID == providerID else { continue }
            } else if disabledProviderIDs.contains(profile.providerID) {
                continue
            }

            let snapshotKey = "\(profile.providerID.rawValue)#\(profile.accountKey.lowercased())"
            guard seenKeys.insert(snapshotKey).inserted else { continue }

            let tag = customTag(
                forSnapshotKey: snapshotKey,
                providerID: profile.providerID,
                accountEmail: profile.accountEmail,
                sourceKind: .managedCLIProfile
            )

            items.append(
                ConnectedAccountItem(
                    id: snapshotKey,
                    providerID: profile.providerID,
                    snapshotKey: snapshotKey,
                    displayTitle: tag ?? profile.resolvedDisplayLabel(),
                    customTag: tag,
                    accountEmail: profile.accountEmail,
                    planName: "CLI Profile",
                    source: "profile",
                    sourceKind: .managedCLIProfile,
                    lowestRemainingPercent: nil,
                    isError: false,
                    isActiveAccount: false,
                    isCLIDefault: activeCLIDefaultProfileIDByProvider[profile.providerID] == profile.id,
                    supportsCLITerminal: true,
                    canSwitchCLIDefault: true,
                    managedProfile: profile,
                    customProvider: nil,
                    snapshot: nil
                )
            )
        }

        for config in customProviders {
            if let providerID {
                guard config.providerID == providerID else { continue }
            } else if disabledProviderIDs.contains(config.providerID) {
                continue
            }

            let snapshotKey = "\(config.providerID.rawValue)#custom:\(config.id.uuidString.lowercased())"
            guard seenKeys.insert(snapshotKey).inserted else { continue }

            let tag = customTag(
                forSnapshotKey: snapshotKey,
                providerID: config.providerID,
                accountEmail: nil,
                sourceKind: .customKeychain
            )

            items.append(
                ConnectedAccountItem(
                    id: snapshotKey,
                    providerID: config.providerID,
                    snapshotKey: snapshotKey,
                    displayTitle: tag ?? config.displayName,
                    customTag: tag,
                    accountEmail: nil,
                    planName: config.authMethod.badgeTitle,
                    source: config.authMethod.badgeTitle.lowercased(),
                    sourceKind: .customKeychain,
                    lowestRemainingPercent: nil,
                    isError: false,
                    isActiveAccount: false,
                    isCLIDefault: false,
                    managedProfile: nil,
                    customProvider: config,
                    snapshot: nil
                )
            )
        }

        let priorityOrder: [String: Int] = [
            "antigravity": 0,
            "claude": 1,
            "codex": 2,
            "zai": 3,
            "moonshot": 4,
            "openrouter": 5,
            "deepseek": 6,
            "gemini": 7
        ]

        return items.sorted { lhs, rhs in
            if lhs.providerID != rhs.providerID {
                let lhsRank = priorityOrder[lhs.providerID.rawValue] ?? Int.max
                let rhsRank = priorityOrder[rhs.providerID.rawValue] ?? Int.max
                if lhsRank != rhsRank {
                    return lhsRank < rhsRank
                }
                return lhs.providerID.displayName.localizedCaseInsensitiveCompare(rhs.providerID.displayName) == .orderedAscending
            }
            if lhs.isActiveAccount != rhs.isActiveAccount {
                return lhs.isActiveAccount && !rhs.isActiveAccount
            }
            return lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
        }
    }

    public func openAddAccount(for providerID: ProviderID? = nil) {
        preselectedAddAccountProviderID = providerID
        activeDestination = .addAccount
    }

    public func suggestedNextLabel(for providerID: ProviderID) -> String {
        var existing: [String] = []
        existing.append(contentsOf: snapshots.filter { $0.providerID == providerID }.compactMap(\.accountLabel))
        existing.append(contentsOf: managedAccountProfiles.filter { $0.providerID == providerID }.map(\.label))
        existing.append(contentsOf: customProviders.filter { $0.providerID == providerID }.map(\.displayName))
        return AccountSwitchService.suggestNextAccountLabel(existingLabels: existing)
    }

    public func beginManagedProfileSignIn(
        kind: ManagedAccountKind,
        label: String,
        customDirectoryPath: String? = nil,
        credentialSecret: String? = nil
    ) throws {
        cancelPendingSignIn()

        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveLabel = trimmedLabel.isEmpty ? suggestedNextLabel(for: kind.providerID) : trimmedLabel
        let trimmedDir = customDirectoryPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isAutoCreated = trimmedDir.isEmpty
        let trimmedSecret = credentialSecret?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if kind == .claudeConfigDir && !trimmedSecret.isEmpty {
            let profile = try addManagedAccountProfile(
                kind: kind,
                label: effectiveLabel,
                customDirectoryPath: isAutoCreated ? nil : trimmedDir,
                credentialSecret: trimmedSecret,
                triggerRefresh: true
            )
            selectedFilter = .provider(.claude)
            activeDestination = .quotas
            showTransientBanner("Connected Claude (\(profile.label))")
            return
        }

        let profileID = UUID()
        let resolvedDirPath: String
        if !trimmedDir.isEmpty {
            let expanded = (trimmedDir as NSString).expandingTildeInPath
            let standardized = URL(fileURLWithPath: expanded).standardizedFileURL.path
            guard AccountSwitchService.isSafeCustomProfileDirectory(standardized) else {
                throw NSError(
                    domain: "com.umikabu.aistatsbar.profile",
                    code: 1,
                    userInfo: [
                        NSLocalizedDescriptionKey: "Choose a dedicated subfolder rather than Home or a system directory."
                    ]
                )
            }
            try FileManager.default.createDirectory(
                atPath: standardized,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            resolvedDirPath = standardized
        } else {
            resolvedDirPath = try accountSwitchService.createProfileDirectory(
                for: kind,
                label: effectiveLabel,
                id: profileID
            )
        }

        let quotedDir = AccountSwitchService.shellSingleQuote(resolvedDirPath)
        let shellCommand: String
        let copyableCommand: String
        switch kind {
        case .codexHome:
            shellCommand = """
            if ! command -v codex >/dev/null 2>&1; then
              echo "Codex CLI ('codex') was not found in your PATH."
              echo "Install Codex CLI first, then retry sign-in."
              exit 1
            fi
            CODEX_HOME=\(quotedDir) codex login
            """
            copyableCommand = "CODEX_HOME=\(quotedDir) codex login"
        case .claudeConfigDir:
            shellCommand = """
            if ! command -v claude >/dev/null 2>&1; then
              echo "Claude Code CLI ('claude') was not found in your PATH."
              echo "Install Claude Code first, then retry sign-in."
              exit 1
            fi
            CLAUDE_CONFIG_DIR=\(quotedDir) claude
            """
            copyableCommand = "CLAUDE_CONFIG_DIR=\(quotedDir) claude"
        }

        let launched = launchTerminalSignIn(
            command: shellCommand,
            title: "AIStatsBar — Sign in to \(kind.shortProviderName) (\(effectiveLabel))"
        )

        let signInID = UUID()
        pendingSignIn = PendingAccountSignIn(
            id: signInID,
            providerID: kind.providerID,
            profileID: profileID,
            managedKind: kind,
            label: effectiveLabel,
            hasCustomLabel: !trimmedLabel.isEmpty,
            directoryPath: resolvedDirPath,
            usesBackgroundBrowserFlow: false,
            isAutoCreatedDirectory: isAutoCreated,
            discoveredLoginURL: nil,
            terminalCommand: shellCommand,
            copyableCommand: copyableCommand,
            status: launched
                ? .waiting
                : .failed("Could not open Terminal automatically. Copy the command below and run it in Terminal."),
            startedAt: Date()
        )
        if launched {
            startSignInWatchLoop(signInID: signInID)
        }
    }

    public func beginGeminiSignIn() {
        cancelPendingSignIn()

        let credsURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/oauth_creds.json", isDirectory: false)
        let baselineMtime = (try? FileManager.default.attributesOfItem(atPath: credsURL.path)[.modificationDate] as? Date)
            ?? .distantPast
        let startedAt = Date()
        let thresholdDate = max(baselineMtime, startedAt.addingTimeInterval(-1))

        let launched = launchTerminalSignIn(
            command: "gemini",
            title: "AIStatsBar — Sign in to Gemini"
        )

        let signInID = UUID()
        pendingSignIn = PendingAccountSignIn(
            id: signInID,
            providerID: .gemini,
            profileID: nil,
            managedKind: nil,
            label: "Gemini",
            directoryPath: credsURL.path,
            usesBackgroundBrowserFlow: false,
            isAutoCreatedDirectory: false,
            discoveredLoginURL: nil,
            terminalCommand: "gemini",
            copyableCommand: "gemini",
            status: launched
                ? .waiting
                : .failed("Could not open Terminal automatically. Copy the command below and run it in Terminal."),
            startedAt: startedAt
        )

        guard launched else { return }

        signInWatchTask?.cancel()
        signInWatchTask = Task { [weak self] in
            for _ in 0..<250 {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard !Task.isCancelled, let self, self.pendingSignIn?.id == signInID else { return }
                if let attrs = try? FileManager.default.attributesOfItem(atPath: credsURL.path),
                   let modDate = attrs[.modificationDate] as? Date,
                   modDate > thresholdDate {
                    await self.finishPendingSignIn(detectedEmail: nil)
                    return
                }
            }
        }
    }

    public func reopenPendingSignInTerminal() {
        guard let pending = pendingSignIn,
              let command = pending.terminalCommand else {
            return
        }
        let title = "AIStatsBar — Sign in to \(pending.providerID.displayName) (\(pending.label))"
        let launched = launchTerminalSignIn(command: command, title: title)
        pendingSignIn?.usesBackgroundBrowserFlow = false
        pendingSignIn?.status = launched
            ? .waiting
            : .failed("Could not open Terminal automatically. Copy the command below and run it in Terminal.")
        if launched, pending.managedKind != nil {
            startSignInWatchLoop(signInID: pending.id)
        }
    }

    public func copyPendingSignInCommand() {
        guard let pending = pendingSignIn,
              let command = pending.copyableCommand ?? pending.terminalCommand else {
            return
        }
        copyToClipboard(command)
    }

    public func fallbackPendingSignInToTerminal() {
        reopenPendingSignInTerminal()
    }

    public func confirmPendingSignInManually() {
        guard let pending = pendingSignIn else { return }
        activeBackgroundLoginSession?.cancel()
        activeBackgroundLoginSession = nil
        signInWatchTask?.cancel()
        signInWatchTask = nil

        let detectedEmail: String?
        if let kind = pending.managedKind, let dirPath = pending.directoryPath {
            detectedEmail = accountSwitchService.inspectProfileDirectory(dirPath, kind: kind).detectedAccountEmail
        } else {
            detectedEmail = nil
        }

        Task { [weak self] in
            await self?.finishPendingSignIn(detectedEmail: detectedEmail)
        }
    }

    public func cancelPendingSignIn() {
        activeBackgroundLoginSession?.cancel()
        activeBackgroundLoginSession = nil
        signInWatchTask?.cancel()
        signInWatchTask = nil

        if let pending = pendingSignIn {
            if case .connected = pending.status {
                // Already finalized; clear pending card only.
            } else {
                if let profileID = pending.profileID,
                   managedAccountProfiles.contains(where: { $0.id == profileID }) {
                    removeManagedAccountProfile(id: profileID)
                }
                if pending.isAutoCreatedDirectory,
                   let dirPath = pending.directoryPath {
                    accountSwitchService.removeManagedProfileDirectoryIfOwned(dirPath)
                }
            }
        }
        pendingSignIn = nil
    }

    private func startSignInWatchLoop(signInID: UUID) {
        signInWatchTask?.cancel()
        signInWatchTask = Task { [weak self] in
            for _ in 0..<250 {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard !Task.isCancelled, let self else { return }
                guard let pending = self.pendingSignIn,
                      pending.id == signInID,
                      pending.status == .waiting,
                      let kind = pending.managedKind,
                      let dirPath = pending.directoryPath else {
                    return
                }
                let dirStatus = self.accountSwitchService.inspectProfileDirectory(dirPath, kind: kind)
                if dirStatus.hasConfirmedSignIn {
                    await self.finishPendingSignIn(detectedEmail: dirStatus.detectedAccountEmail)
                    return
                }
            }
        }
    }

    private func handleBackgroundLoginExit(exitCode: Int32, summary: String) async {
        activeBackgroundLoginSession = nil
        guard let pending = pendingSignIn,
              pending.status == .waiting,
              let kind = pending.managedKind,
              let dirPath = pending.directoryPath else {
            return
        }

        let dirStatus = accountSwitchService.inspectProfileDirectory(dirPath, kind: kind)
        if dirStatus.hasConfirmedSignIn {
            await finishPendingSignIn(detectedEmail: dirStatus.detectedAccountEmail)
            return
        }

        if exitCode == 0 {
            try? await Task.sleep(nanoseconds: 400_000_000)
            let retryStatus = accountSwitchService.inspectProfileDirectory(dirPath, kind: kind)
            if retryStatus.hasConfirmedSignIn {
                await finishPendingSignIn(detectedEmail: retryStatus.detectedAccountEmail)
                return
            }
        }

        signInWatchTask?.cancel()
        signInWatchTask = nil
        Self.logger.error("Background login exited (\(exitCode)): \(summary, privacy: .private)")
        pendingSignIn?.status = .failed("Browser sign-in did not complete. Try opening in Terminal.")
    }

    private func finishPendingSignIn(detectedEmail: String?) async {
        guard let pending = pendingSignIn else { return }
        activeBackgroundLoginSession?.cancel()
        activeBackgroundLoginSession = nil
        signInWatchTask?.cancel()
        signInWatchTask = nil

        if let profileID = pending.profileID,
           let kind = pending.managedKind,
           let dirPath = pending.directoryPath {
            let trimmedEmail = detectedEmail?.trimmingCharacters(in: .whitespacesAndNewlines)
            let nonEmptyEmail = (trimmedEmail?.isEmpty == false) ? trimmedEmail : nil
            if let index = managedAccountProfiles.firstIndex(where: { $0.id == profileID }) {
                var updated = managedAccountProfiles[index]
                var didChange = false
                if let nonEmptyEmail {
                    if updated.accountEmail != nonEmptyEmail {
                        updated = updated.withAccountEmail(nonEmptyEmail)
                        didChange = true
                    }
                    if !pending.hasCustomLabel || AccountSwitchService.isDefaultPlaceholderLabel(updated.label) {
                        if updated.label != nonEmptyEmail {
                            updated = updated.withLabel(nonEmptyEmail)
                            didChange = true
                        }
                    }
                }
                if didChange {
                    managedAccountProfiles[index] = updated
                    persistManagedAccountProfiles()
                }
            } else {
                let effectiveLabel = (!pending.hasCustomLabel && nonEmptyEmail != nil) ? nonEmptyEmail! : pending.label
                let committed = ManagedAccountProfile(
                    id: profileID,
                    providerID: kind.providerID,
                    label: effectiveLabel,
                    kind: kind,
                    configDirectoryPath: dirPath,
                    accountEmail: nonEmptyEmail,
                    hasKeychainCredential: false
                )
                managedAccountProfiles.append(committed)
                persistManagedAccountProfiles()
                selectedAccountKeyByProvider[committed.providerID] = committed.accountKey
                lastSelectedProviderID = committed.providerID
                persistSelectedAccountKeys()
            }
        }

        for _ in 0..<50 {
            if !isRefreshing { break }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        await refresh()

        var finalEmail = detectedEmail
        if let profileID = pending.profileID,
           let index = managedAccountProfiles.firstIndex(where: { $0.id == profileID }) {
            var profile = managedAccountProfiles[index]
            if let matchedSnapshot = snapshots.first(where: { $0.accountKey == profile.accountKey }),
               let snapshotEmail = matchedSnapshot.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines),
               !snapshotEmail.isEmpty {
                var didChange = false
                if profile.accountEmail != snapshotEmail {
                    profile = profile.withAccountEmail(snapshotEmail)
                    didChange = true
                }
                if (!pending.hasCustomLabel || AccountSwitchService.isDefaultPlaceholderLabel(profile.label)),
                   profile.label != snapshotEmail {
                    profile = profile.withLabel(snapshotEmail)
                    didChange = true
                }
                if didChange {
                    managedAccountProfiles[index] = profile
                    persistManagedAccountProfiles()
                }
                finalEmail = snapshotEmail
            } else {
                finalEmail = finalEmail ?? profile.accountEmail
            }
            selectedAccountKeyByProvider[profile.providerID] = profile.accountKey
            lastSelectedProviderID = profile.providerID
            persistSelectedAccountKeys()
        } else if pending.providerID == .gemini,
                  let snapshotEmail = snapshots.first(where: { $0.providerID == .gemini })?.accountEmail {
            finalEmail = snapshotEmail
        }

        guard pendingSignIn?.id == pending.id else { return }
        pendingSignIn?.status = .connected(email: finalEmail)

        try? await Task.sleep(nanoseconds: 850_000_000)
        guard pendingSignIn?.id == pending.id else { return }

        let displaySuffix = finalEmail.map { " (\($0))" } ?? " (\(pending.label))"
        pendingSignIn = nil
        selectedFilter = .provider(pending.providerID)
        activeDestination = .quotas
        showTransientBanner("Connected \(pending.providerID.displayName)\(displaySuffix)")
    }

    @discardableResult
    public func addManagedAccountProfile(
        kind: ManagedAccountKind,
        label: String,
        customDirectoryPath: String? = nil,
        credentialSecret: String? = nil,
        triggerRefresh: Bool = true
    ) throws -> ManagedAccountProfile {
        let id = UUID()
        let trimmedDir = customDirectoryPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedDirPath: String
        if !trimmedDir.isEmpty {
            let expanded = (trimmedDir as NSString).expandingTildeInPath
            let standardized = URL(fileURLWithPath: expanded).standardizedFileURL.path
            guard AccountSwitchService.isSafeCustomProfileDirectory(standardized) else {
                throw NSError(
                    domain: "com.umikabu.aistatsbar.profile",
                    code: 1,
                    userInfo: [
                        NSLocalizedDescriptionKey: "Choose a dedicated subfolder rather than Home or a system directory."
                    ]
                )
            }
            try FileManager.default.createDirectory(
                atPath: standardized,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            resolvedDirPath = standardized
        } else {
            resolvedDirPath = try accountSwitchService.createProfileDirectory(
                for: kind,
                label: label,
                id: id
            )
        }

        let trimmedSecret = credentialSecret?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasSecret = !trimmedSecret.isEmpty
        let profile = ManagedAccountProfile(
            id: id,
            providerID: kind.providerID,
            label: label,
            kind: kind,
            configDirectoryPath: resolvedDirPath,
            hasKeychainCredential: hasSecret
        )

        if hasSecret {
            try secretStore.save(secret: trimmedSecret, forKey: profile.secretKey)
        }

        managedAccountProfiles.append(profile)
        persistManagedAccountProfiles()
        selectedAccountKeyByProvider[kind.providerID] = profile.accountKey
        lastSelectedProviderID = kind.providerID
        persistSelectedAccountKeys()

        if triggerRefresh {
            Task { [weak self] in
                await self?.refresh()
            }
        }
        return profile
    }

    public func removeAccount(for snapshot: ProviderQuotaSnapshot) {
        switch snapshot.accountSourceKind {
        case .managedCLIProfile:
            if let profile = managedProfile(for: snapshot) {
                removeManagedAccountProfile(id: profile.id)
            }
        case .customKeychain:
            if let accountKey = snapshot.accountKey,
               let custom = customProviders.first(where: {
                   "custom:\($0.id.uuidString)".caseInsensitiveCompare(accountKey) == .orderedSame
               }) {
                removeCustomProvider(id: custom.id)
            }
        case .primary, .codexBarTokenAccount:
            break
        }
    }

    public func removeManagedAccountProfile(id: UUID) {
        guard let existing = managedAccountProfiles.first(where: { $0.id == id }) else {
            return
        }

        do {
            try secretStore.delete(forKey: existing.secretKey)
        } catch {
            Self.logger.error("Failed to remove managed profile secret: \(error.localizedDescription, privacy: .public)")
        }

        managedAccountProfiles.removeAll { $0.id == id }
        persistManagedAccountProfiles()
        accountSwitchService.removeManagedProfileDirectoryIfOwned(existing.normalizedDirectoryPath)

        let tagKey = "\(existing.providerID.rawValue)#\(existing.accountKey)".lowercased()
        if accountTagsByKey.removeValue(forKey: tagKey) != nil {
            persistAccountTags()
        }

        let removedAccountKey = existing.accountKey.lowercased()
        if let selectedKey = selectedAccountKeyByProvider[existing.providerID]?.lowercased(),
           selectedKey == removedAccountKey || selectedKey == tagKey {
            selectedAccountKeyByProvider.removeValue(forKey: existing.providerID)
            persistSelectedAccountKeys()
        }

        if activeCLIDefaultProfileIDByProvider[existing.providerID] == id {
            activeCLIDefaultProfileIDByProvider.removeValue(forKey: existing.providerID)
            persistActiveCLIDefaults()
            _ = try? accountSwitchService.writeActiveShellProfile(
                activeProfilesByProvider: activeProfilesMapForShell()
            )
        }

        rawSnapshots.removeAll { snap in
            snap.providerID == existing.providerID && (
                snap.accountKey?.lowercased() == removedAccountKey ||
                snap.snapshotKey.lowercased() == tagKey
            )
        }
        snapshots = ProviderQuotaSnapshot.applyingAccountTags(rawSnapshots, tagsBySnapshotKey: accountTagsByKey)

        showTransientBanner("Removed \(existing.label)")
        Task { [weak self] in
            await self?.refresh()
        }
    }

    public func setActiveCLIDefaultProfile(
        _ profile: ManagedAccountProfile?,
        for providerID: ProviderID? = nil
    ) throws {
        guard let targetProviderID = profile?.providerID ?? providerID else {
            return
        }

        if let profile {
            activeCLIDefaultProfileIDByProvider[targetProviderID] = profile.id
            selectedAccountKeyByProvider[targetProviderID] = profile.accountKey
            lastSelectedProviderID = targetProviderID
            persistSelectedAccountKeys()
        } else {
            activeCLIDefaultProfileIDByProvider.removeValue(forKey: targetProviderID)
        }

        persistActiveCLIDefaults()
        try accountSwitchService.writeActiveShellProfile(
            activeProfilesByProvider: activeProfilesMapForShell()
        )
        refreshShellHookStatus()
        if profile != nil && !isShellHookInstalled {
            showShellHookPromptBanner = true
        }

        Task { [weak self] in
            await self?.refresh()
        }
    }

    public func selectCLIDefault(for item: ConnectedAccountItem) throws {
        if let profile = item.managedProfile {
            try setActiveCLIDefaultProfile(item.isCLIDefault ? nil : profile, for: profile.providerID)
        } else if !item.isCLIDefault {
            try setActiveCLIDefaultProfile(nil, for: item.providerID)
        } else {
            showTransientBanner("System Default is already active for \(item.providerID.displayName) CLI")
        }
    }

    private func activeProfilesMapForShell() -> [ProviderID: ManagedAccountProfile] {
        var result: [ProviderID: ManagedAccountProfile] = [:]
        for (providerID, profileID) in activeCLIDefaultProfileIDByProvider {
            if let match = managedAccountProfiles.first(where: { $0.id == profileID }) {
                result[providerID] = match
            }
        }
        return result
    }

    private func syncManagedProfileMetadata(from mergedSnapshots: [ProviderQuotaSnapshot]) {
        var didChange = false
        for index in managedAccountProfiles.indices {
            var profile = managedAccountProfiles[index]
            let targetKey = profile.accountKey.lowercased()
            guard let matchedSnapshot = mergedSnapshots.first(where: {
                $0.accountSourceKind == .managedCLIProfile &&
                    $0.accountKey?.lowercased() == targetKey
            }),
            let email = matchedSnapshot.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines),
            !email.isEmpty else {
                continue
            }
            if profile.accountEmail != email {
                profile = profile.withAccountEmail(email)
                didChange = true
            }
            if AccountSwitchService.isDefaultPlaceholderLabel(profile.label),
               profile.label != email {
                profile = profile.withLabel(email)
                didChange = true
            }
            managedAccountProfiles[index] = profile
        }
        if didChange {
            persistManagedAccountProfiles()
        }
    }

    private func persistManagedAccountProfiles() {
        let current = managedAccountProfiles
        managedProfilesLock.withLock { $0 = current }
        if let data = try? JSONEncoder().encode(current) {
            defaults.set(data, forKey: DefaultsKey.managedAccountProfiles)
        }
    }

    private func persistAccountTags() {
        defaults.set(accountTagsByKey, forKey: DefaultsKey.accountTagsByKey)
    }

    private func persistSelectedAccountKeys() {
        let rawMap = Dictionary(
            uniqueKeysWithValues: selectedAccountKeyByProvider.map { ($0.key.rawValue, $0.value) }
        )
        defaults.set(rawMap, forKey: DefaultsKey.selectedAccountKeyByProvider)
    }

    private func persistActiveCLIDefaults() {
        let current = activeCLIDefaultProfileIDByProvider
        activeCLIDefaultsLock.withLock { $0 = current }
        let rawMap = Dictionary(
            uniqueKeysWithValues: current.map { ($0.key.rawValue, $0.value.uuidString) }
        )
        defaults.set(rawMap, forKey: DefaultsKey.activeCLIDefaultProfileIDByProvider)
    }

    private func persistCustomProviders() {
        let currentProviders = customProviders
        customConfigsLock.withLock { $0 = currentProviders }
        if let data = try? JSONEncoder().encode(currentProviders) {
            defaults.set(data, forKey: DefaultsKey.customProviders)
        }
    }

    private static func summarizeAdapterResult(name: String, items: [ProviderQuotaSnapshot]) -> String {
        if items.isEmpty {
            return "No snapshots returned"
        }
        if items.count == 1, let single = items.first {
            switch single.status {
            case .ok:
                return "OK · \(single.rateWindows.count) windows (\(single.source))"
            case .partial(let message):
                return "Partial · \(message)"
            case .error(let message):
                return "Error · \(message)"
            }
        }
        let okCount = items.filter { !$0.status.isError }.count
        return "OK · \(okCount)/\(items.count) providers active"
    }

    // MARK: - Derived UI State

    public var visibleActiveSessions: [SessionContextSnapshot] {
        activeSessions.filter { !disabledProviderIDs.contains($0.providerID) }
    }

    public var showsSummarySessionsCardOnAllTab: Bool {
        selectedFilter == .all
            && !visibleActiveSessions.isEmpty
            && (allTabContextPlacement == .topSummary || allTabContextPlacement == .bottomSummary)
    }

    public var visibleMCPSummaries: [ProviderMCPSummary] {
        mcpSummaries.filter { summary in
            guard !disabledProviderIDs.contains(summary.providerID) else { return false }
            if !showBuiltInTools && summary.servers.isEmpty {
                return false
            }
            switch selectedFilter {
            case .all:
                return true
            case .provider(let filterID):
                return summary.providerID == filterID
            }
        }
    }

    public var hasAnyMCPSurface: Bool {
        showMCPActivity && mcpCardPlacement != .hidden && !visibleMCPSummaries.isEmpty
    }

    public var showsMCPCard: Bool {
        guard hasAnyMCPSurface else { return false }
        if selectedFilter == .all && mcpCardPlacement == .insideProviderCards {
            return false
        }
        return true
    }

    public var visibleGitRepositories: [GitRepositorySnapshot] {
        switch selectedFilter {
        case .all:
            return gitRepositories
        case .provider(let filterID):
            return gitRepositories.filter { $0.associatedProviders.contains(filterID) }
        }
    }

    public var hasAnySourceControlSurface: Bool {
        showSourceControl && sourceControlCardPlacement != .hidden && !visibleGitRepositories.isEmpty
    }

    public var showsSourceControlCard: Bool {
        guard hasAnySourceControlSurface else { return false }
        if selectedFilter == .all && sourceControlCardPlacement == .insideProviderCards {
            return false
        }
        return true
    }

    public func moveAllTabHubCard(_ card: AllTabHubCard, direction: Int) {
        guard direction != 0,
              let currentIndex = allTabHubCardOrder.firstIndex(of: card) else {
            return
        }
        let targetIndex = currentIndex + (direction < 0 ? -1 : 1)
        guard targetIndex >= 0 && targetIndex < allTabHubCardOrder.count else {
            return
        }
        var updated = allTabHubCardOrder
        updated.swapAt(currentIndex, targetIndex)
        allTabHubCardOrder = updated
    }

    public func allTabHubCards(inTopZone: Bool) -> [AllTabHubCard] {
        allTabHubCardOrder.filter { card in
            switch card {
            case .activeSessions:
                if inTopZone {
                    return allTabContextPlacement == .topSummary
                }
                return allTabContextPlacement == .bottomSummary

            case .toolsAndMCP:
                guard showMCPActivity else { return false }
                if inTopZone {
                    return mcpCardPlacement == .belowActiveSessions
                }
                return mcpCardPlacement == .bottomSummary

            case .sourceControl:
                guard showSourceControl else { return false }
                if inTopZone {
                    return sourceControlCardPlacement == .belowMCP
                }
                return sourceControlCardPlacement == .bottomSummary
            }
        }
    }

    public func setMCPAllTabMode(show: Bool, placement: MCPCardPlacement) {
        if show {
            mcpCardPlacement = placement
            showMCPActivity = true
        } else {
            showMCPActivity = false
        }
    }

    public func setSourceControlAllTabMode(show: Bool, placement: SourceControlCardPlacement) {
        if show {
            sourceControlCardPlacement = placement
            showSourceControl = true
        } else {
            showSourceControl = false
        }
    }

    /// Aggregated cost and token totals across providers shown on the All tab (deduplicated by ProviderID).
    public var allTabCostSummary: AggregatedCostSummary? {
        guard selectedFilter == .all else { return nil }
        let groups = visibleProviderGroups
        let candidates: [ProviderCostSnapshot]
        if groups.isEmpty {
            candidates = costSnapshotsByProvider.values.filter { !disabledProviderIDs.contains($0.providerID) }
        } else {
            candidates = groups.compactMap { costSnapshotsByProvider[$0.providerID] }
        }
        return AggregatedCostSummary.aggregate(candidates, referenceDate: now)
    }

    public func cardSessionContexts(for providerID: ProviderID) -> [SessionContextSnapshot] {
        guard !disabledProviderIDs.contains(providerID) else { return [] }
        switch selectedFilter {
        case .all:
            return allTabContextPlacement == .insideProviderCards ? activeSessions(for: providerID) : []
        case .provider:
            return activeSessions(for: providerID)
        }
    }

    public func cardSessionContext(for providerID: ProviderID) -> SessionContextSnapshot? {
        cardSessionContexts(for: providerID).first
    }

    public func cardMCPSummary(for providerID: ProviderID) -> ProviderMCPSummary? {
        guard selectedFilter == .all,
              showMCPActivity,
              mcpCardPlacement == .insideProviderCards,
              !disabledProviderIDs.contains(providerID) else {
            return nil
        }
        guard let summary = mcpSummaries.first(where: { $0.providerID == providerID }),
              summary.hasAnyActivity else {
            return nil
        }
        if !showBuiltInTools && summary.servers.isEmpty {
            return nil
        }
        return summary
    }

    public func cardGitRepositories(for providerID: ProviderID) -> [GitRepositorySnapshot] {
        guard selectedFilter == .all,
              showSourceControl,
              sourceControlCardPlacement == .insideProviderCards,
              !disabledProviderIDs.contains(providerID) else {
            return []
        }
        return gitRepositories.filter { $0.associatedProviders.contains(providerID) }
    }

    public func recentProjectRepositories(
        for providerID: ProviderID? = nil,
        limit: Int = 6
    ) -> [GitRepositorySnapshot] {
        guard limit > 0 else { return [] }
        let fileManager = FileManager.default
        let existing = gitRepositories.filter { repo in
            var isDirectory: ObjCBool = false
            return fileManager.fileExists(atPath: repo.rootPath, isDirectory: &isDirectory) && isDirectory.boolValue
        }

        var ordered: [GitRepositorySnapshot] = []
        var seenPaths: Set<String> = []

        if let providerID {
            for repo in existing where repo.associatedProviders.contains(providerID) {
                if seenPaths.insert(repo.rootPath).inserted {
                    ordered.append(repo)
                }
            }
        }

        for repo in existing where seenPaths.insert(repo.rootPath).inserted {
            ordered.append(repo)
        }

        return Array(ordered.prefix(limit))
    }

    private var enabledSnapshots: [ProviderQuotaSnapshot] {
        snapshots.filter { !disabledProviderIDs.contains($0.providerID) }
    }

    public var visibleProviderGroups: [ProviderAccountGroup] {
        let groups = SnapshotMerger.groupByProvider(enabledSnapshots).compactMap { group -> ProviderAccountGroup? in
            let accounts = hideErroredProviders
                ? group.accounts.filter { !$0.status.isError }
                : group.accounts
            guard !accounts.isEmpty else { return nil }
            return ProviderAccountGroup(providerID: group.providerID, accounts: accounts)
        }

        switch selectedFilter {
        case .all:
            return groups
        case .provider(let id):
            return groups.filter { $0.providerID == id }
        }
    }

    public func selectedSnapshot(for group: ProviderAccountGroup) -> ProviderQuotaSnapshot {
        group.selectedSnapshot(preferredAccountKey: selectedAccountKeyByProvider[group.providerID])
    }

    public func selectedSnapshot(for providerID: ProviderID) -> ProviderQuotaSnapshot? {
        let matching = enabledSnapshots.filter { $0.providerID == providerID }
        guard !matching.isEmpty else { return nil }
        let group = ProviderAccountGroup(providerID: providerID, accounts: matching)
        return selectedSnapshot(for: group)
    }

    public func managedProfile(for snapshot: ProviderQuotaSnapshot) -> ManagedAccountProfile? {
        guard snapshot.accountSourceKind == .managedCLIProfile,
              let key = snapshot.accountKey else {
            return nil
        }
        return managedAccountProfiles.first { $0.accountKey == key }
    }

    public func isActiveCLIDefault(for snapshot: ProviderQuotaSnapshot) -> Bool {
        if let profile = managedProfile(for: snapshot) {
            return activeCLIDefaultProfileIDByProvider[snapshot.providerID] == profile.id
        }
        if snapshot.accountSourceKind == .primary,
           AccountSwitchService.supportsCLIEasySwitch(for: snapshot.providerID),
           managedAccountProfiles.contains(where: { $0.providerID == snapshot.providerID }) {
            return activeCLIDefaultProfileIDByProvider[snapshot.providerID] == nil
        }
        return false
    }

    public var visibleSnapshots: [ProviderQuotaSnapshot] {
        visibleProviderGroups.flatMap(\.accounts)
    }

    public var filterProviders: [ProviderQuotaSnapshot] {
        SnapshotMerger.groupByProvider(enabledSnapshots).compactMap { group in
            let filtered = hideErroredProviders
                ? group.accounts.filter { !$0.status.isError }
                : group.accounts
            guard !filtered.isEmpty else { return nil }
            let filteredGroup = ProviderAccountGroup(providerID: group.providerID, accounts: filtered)
            return selectedSnapshot(for: filteredGroup)
        }
    }

    public var availablePinCandidates: [ProviderQuotaSnapshot] {
        SnapshotMerger.groupByProvider(enabledSnapshots).compactMap { group in
            let healthy = group.accounts.filter { !$0.status.isError }
            guard !healthy.isEmpty else { return nil }
            let healthyGroup = ProviderAccountGroup(providerID: group.providerID, accounts: healthy)
            return selectedSnapshot(for: healthyGroup)
        }
    }

    public var effectiveMultiProviderIDs: [ProviderID] {
        let filtered = menuBarMultiProviderIDs.filter { !disabledProviderIDs.contains($0) }
        if !filtered.isEmpty {
            return filtered
        }
        return MenuBarPresentationResolver.defaultMultiProviderIDs(from: enabledSnapshots)
    }

    public var availableMultiProviderCandidates: [ProviderID] {
        var candidates: [ProviderID] = []
        var seen = Set<ProviderID>()
        for group in SnapshotMerger.groupByProvider(enabledSnapshots) {
            let hasHealthy = group.accounts.contains { !$0.status.isError }
            guard hasHealthy || !hideErroredProviders else { continue }
            if seen.insert(group.providerID).inserted {
                candidates.append(group.providerID)
            }
        }
        for id in menuBarMultiProviderIDs where !disabledProviderIDs.contains(id) {
            if seen.insert(id).inserted {
                candidates.append(id)
            }
        }
        if candidates.isEmpty {
            return [.antigravity, .claude, .codex]
        }
        return candidates
    }

    public func isMultiProviderSelected(_ providerID: ProviderID) -> Bool {
        effectiveMultiProviderIDs.contains(providerID)
    }

    public func toggleMultiProvider(_ providerID: ProviderID) {
        var updated = effectiveMultiProviderIDs
        if let index = updated.firstIndex(of: providerID) {
            guard updated.count > 1 else { return }
            updated.remove(at: index)
        } else {
            guard updated.count < Self.maxMultiBarProviders else { return }
            updated.append(providerID)
        }
        menuBarMultiProviderIDs = updated
    }

    public func moveMultiProvider(_ providerID: ProviderID, direction: Int) {
        var updated = effectiveMultiProviderIDs
        guard let index = updated.firstIndex(of: providerID) else { return }
        let targetIndex = index + direction
        guard updated.indices.contains(targetIndex) else { return }
        updated.swapAt(index, targetIndex)
        menuBarMultiProviderIDs = updated
    }

    public var hiddenErrorCount: Int {
        guard hideErroredProviders else { return 0 }
        return enabledSnapshots.filter { $0.status.isError }.count
    }

    /// Resolved presentation model combining provider source, concentric ring percentages, and label text.
    public var menuBarPresentation: MenuBarPresentation {
        MenuBarPresentationResolver.resolve(
            snapshots: enabledSnapshots,
            sourceMode: menuBarSourceMode,
            lastSelectedProviderID: lastSelectedProviderID,
            pinnedProviderID: pinnedProviderID,
            percentStyle: menuBarPercentStyle,
            activeSessions: visibleActiveSessions,
            showContextPercent: showContextPercentInMenuBar,
            showResetCountdowns: showResetCountdownsInMenuBar,
            selectedAccountKeysByProvider: selectedAccountKeyByProvider,
            multiProviderIDs: effectiveMultiProviderIDs,
            now: now
        )
    }

    private func restartAutoRefreshLoop() {
        refreshLoopTask?.cancel()
        let intervalSeconds = UInt64(max(1, refreshIntervalMinutes)) * 60
        refreshLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: intervalSeconds * 1_000_000_000)
                guard !Task.isCancelled else { break }
                await self?.refresh()
            }
        }
    }

    private func restartContextLoop() {
        contextLoopTask?.cancel()
        contextLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let shouldPollTranscripts = self.isPopoverOpen || self.showContextPercentInMenuBar
                let sleepSeconds: UInt64 = shouldPollTranscripts ? 10 : 30
                try? await Task.sleep(nanoseconds: sleepSeconds * 1_000_000_000)
                guard !Task.isCancelled else { break }
                if self.isPopoverOpen || self.showContextPercentInMenuBar {
                    await self.refreshSessionContexts()
                } else {
                    self.advanceClockIfNeeded()
                }
            }
        }
    }

#if DEBUG
    public func applyShowcaseDemoState(
        now: Date,
        lastUpdated: Date,
        snapshots: [ProviderQuotaSnapshot],
        costSnapshotsByProvider: [ProviderID: ProviderCostSnapshot],
        conversationsByProvider: [ProviderID: [ConversationCostSummary]],
        activeSessions: [SessionContextSnapshot],
        mcpSummaries: [ProviderMCPSummary],
        gitRepositories: [GitRepositorySnapshot],
        commitStatsByHash: [String: GitCommitStats],
        serviceStatusByProvider: [ProviderID: ProviderServiceStatus],
        accountTagsByKey: [String: String],
        selectedAccountKeyByProvider: [ProviderID: String],
        multiProviderIDs: [ProviderID]
    ) {
        self.isShowcaseMode = true
        self.now = now
        self.lastUpdated = lastUpdated
        self.lastError = nil
        self.isRefreshing = false
        self.isLoadingCosts = false
        self.isLoadingSourceControl = false
        self.importFromCodexBarEnabled = true
        self.disabledProviderIDs = []
        self.hideErroredProviders = true
        self.showResetCountdownsInMenuBar = true
        self.showContextPercentInMenuBar = true
        self.menuBarSourceMode = .multipleProviders
        self.menuBarIconStyle = .logoAndRing
        self.menuBarPercentStyle = .singleLowest
        self.menuBarMultiProviderIDs = multiProviderIDs
        self.allTabContextPlacement = .topSummary
        self.allTabHubCardOrder = AllTabHubCard.defaultOrder
        self.showMCPActivity = true
        self.showBuiltInTools = true
        self.mcpCardPlacement = .bottomSummary
        self.showSourceControl = true
        self.sourceControlCardPlacement = .bottomSummary
        self.accountTagsByKey = accountTagsByKey
        self.selectedAccountKeyByProvider = selectedAccountKeyByProvider
        self.rawSnapshots = snapshots
        self.snapshots = ProviderQuotaSnapshot.applyingAccountTags(snapshots, tagsBySnapshotKey: accountTagsByKey)
        self.costSnapshotsByProvider = costSnapshotsByProvider
        self.conversationsByProvider = conversationsByProvider
        self.freshConversationProviders = Set(conversationsByProvider.keys)
        self.activeSessions = activeSessions
        self.mcpSummaries = mcpSummaries
        self.gitRepositories = gitRepositories
        self.commitStatsByHash = commitStatsByHash
        self.serviceStatusByProvider = serviceStatusByProvider
        self.selectedFilter = .all
        self.activeDestination = .quotas
        self.lastSelectedProviderID = snapshots.first?.providerID ?? .antigravity
    }
#endif
}
