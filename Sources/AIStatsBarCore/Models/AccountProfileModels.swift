import Foundation

/// Origin category for an individual account snapshot under a provider.
public enum AccountSourceKind: String, Codable, Equatable, Sendable {
    case primary
    case codexBarTokenAccount
    case managedCLIProfile
    case customKeychain
}

/// Supported CLI/environment-isolated profile kinds for standalone multi-account profiles.
public enum ManagedAccountKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case claudeConfigDir
    case codexHome

    public var id: String { rawValue }

    public var providerID: ProviderID {
        switch self {
        case .claudeConfigDir:
            return .claude
        case .codexHome:
            return .codex
        }
    }

    public var title: String {
        switch self {
        case .claudeConfigDir:
            return "Claude (CLAUDE_CONFIG_DIR)"
        case .codexHome:
            return "Codex (CODEX_HOME)"
        }
    }

    public var shortProviderName: String {
        switch self {
        case .claudeConfigDir:
            return "Claude"
        case .codexHome:
            return "Codex"
        }
    }

    public var environmentVariableName: String {
        switch self {
        case .claudeConfigDir:
            return "CLAUDE_CONFIG_DIR"
        case .codexHome:
            return "CODEX_HOME"
        }
    }

    public var cliBinaryName: String {
        switch self {
        case .claudeConfigDir:
            return "claude"
        case .codexHome:
            return "codex"
        }
    }

    public var loginSubcommand: String {
        switch self {
        case .claudeConfigDir:
            return ""
        case .codexHome:
            return "login"
        }
    }
}

/// Standalone AIStatsBar-managed CLI / OAuth profile with an isolated config directory
/// and optional Keychain credential for quota polling.
public struct ManagedAccountProfile: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let providerID: ProviderID
    public let label: String
    public let kind: ManagedAccountKind
    public let configDirectoryPath: String
    public let accountEmail: String?
    public let hasKeychainCredential: Bool
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        providerID: ProviderID? = nil,
        label: String,
        kind: ManagedAccountKind,
        configDirectoryPath: String,
        accountEmail: String? = nil,
        hasKeychainCredential: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.providerID = providerID ?? kind.providerID
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        self.label = trimmedLabel.isEmpty ? "Account" : trimmedLabel
        self.kind = kind
        self.configDirectoryPath = configDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEmail = accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accountEmail = (trimmedEmail?.isEmpty == false) ? trimmedEmail : nil
        self.hasKeychainCredential = hasKeychainCredential
        self.createdAt = createdAt
    }

    public var accountKey: String {
        "profile:\(id.uuidString)"
    }

    public var secretKey: String {
        "account.\(id.uuidString)"
    }

    public var normalizedDirectoryPath: String {
        let expanded = (configDirectoryPath as NSString).expandingTildeInPath
        guard !expanded.isEmpty else { return "" }
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }

    public var shellExportCommand: String {
        "export \(kind.environmentVariableName)=\(AccountSwitchService.shellSingleQuote(normalizedDirectoryPath))"
    }

    public var terminalLaunchCommand: String {
        "\(kind.environmentVariableName)=\(AccountSwitchService.shellSingleQuote(normalizedDirectoryPath)) \(kind.cliBinaryName)"
    }

    public var terminalLoginCommand: String {
        if kind.loginSubcommand.isEmpty {
            return terminalLaunchCommand
        }
        return "\(terminalLaunchCommand) \(kind.loginSubcommand)"
    }

    public func withLabel(_ newLabel: String) -> ManagedAccountProfile {
        ManagedAccountProfile(
            id: id,
            providerID: providerID,
            label: newLabel,
            kind: kind,
            configDirectoryPath: configDirectoryPath,
            accountEmail: accountEmail,
            hasKeychainCredential: hasKeychainCredential,
            createdAt: createdAt
        )
    }

    public func withAccountEmail(_ email: String?) -> ManagedAccountProfile {
        ManagedAccountProfile(
            id: id,
            providerID: providerID,
            label: label,
            kind: kind,
            configDirectoryPath: configDirectoryPath,
            accountEmail: email,
            hasKeychainCredential: hasKeychainCredential,
            createdAt: createdAt
        )
    }

    /// Returns the user's explicit label, or substitutes a detected email when the profile still holds
    /// a generic placeholder label like `"Account"` or `"Account 2"`.
    public func resolvedDisplayLabel(emailOverride: String? = nil) -> String {
        if AccountSwitchService.isDefaultPlaceholderLabel(label) {
            if let override = emailOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
               !override.isEmpty {
                return override
            }
            if let stored = accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines),
               !stored.isEmpty {
                return stored
            }
        }
        return label
    }
}

/// Redacted token-account metadata discovered from CodexBar configuration.
public struct CodexBarTokenAccountInfo: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let providerID: ProviderID
    public let label: String
    public let externalIdentifier: String?
    public let index: Int
    public let isActive: Bool

    public init(
        id: String,
        providerID: ProviderID,
        label: String,
        externalIdentifier: String? = nil,
        index: Int,
        isActive: Bool
    ) {
        self.id = id
        self.providerID = providerID
        self.label = label
        let trimmedExt = externalIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.externalIdentifier = (trimmedExt?.isEmpty == false) ? trimmedExt : nil
        self.index = index
        self.isActive = isActive
    }

    public var normalizedAccountKey: String {
        if let externalIdentifier {
            let trimmed = externalIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed.lowercased()
            }
        }
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLabel.isEmpty {
            return trimmedLabel.lowercased()
        }
        return id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// Groups multiple account snapshots sharing the same `ProviderID` for compact single-card UI rendering.
public struct ProviderAccountGroup: Identifiable, Equatable, Sendable {
    public let providerID: ProviderID
    public let accounts: [ProviderQuotaSnapshot]

    public init(providerID: ProviderID, accounts: [ProviderQuotaSnapshot]) {
        self.providerID = providerID
        self.accounts = accounts
    }

    public var id: ProviderID { providerID }

    public var hasMultipleAccounts: Bool { accounts.count > 1 }

    public func selectedSnapshot(preferredAccountKey: String?) -> ProviderQuotaSnapshot {
        if let preferredAccountKey {
            let trimmed = preferredAccountKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if let matched = accounts.first(where: { account in
                    account.snapshotKey.caseInsensitiveCompare(trimmed) == .orderedSame ||
                        (account.accountKey?.caseInsensitiveCompare(trimmed) == .orderedSame)
                }) {
                    return matched
                }
            }
        }

        if let activeHealthy = accounts.first(where: { !$0.status.isError && $0.isActiveAccount }) {
            return activeHealthy
        }
        if let firstHealthy = accounts.first(where: { !$0.status.isError }) {
            return firstHealthy
        }
        if let first = accounts.first {
            return first
        }
        return ProviderQuotaSnapshot(
            providerID: providerID,
            source: "none",
            status: .error("No account snapshots available.")
        )
    }
}
