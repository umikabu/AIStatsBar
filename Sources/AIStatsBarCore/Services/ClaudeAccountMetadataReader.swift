import Foundation

/// Non-secret local account metadata read from Claude Code's `.claude.json` file.
public struct ClaudeLocalAccountMetadata: Equatable, Sendable {
    public let emailAddress: String?
    public let planName: String?
    public let organizationType: String?
    public let rateLimitTier: String?
    public let seatTier: String?

    public init(
        emailAddress: String? = nil,
        planName: String? = nil,
        organizationType: String? = nil,
        rateLimitTier: String? = nil,
        seatTier: String? = nil
    ) {
        self.emailAddress = Self.normalizedOptional(emailAddress)
        self.planName = Self.normalizedOptional(planName)
        self.organizationType = Self.normalizedOptional(organizationType)
        self.rateLimitTier = Self.normalizedOptional(rateLimitTier)
        self.seatTier = Self.normalizedOptional(seatTier)
    }

    /// Returns whether this local metadata safely applies to a given quota snapshot.
    /// When both sides carry emails they must match case-insensitively; if either email is absent,
    /// only `.primary` snapshots match so secondary/CLI accounts never inherit primary metadata.
    public func matchesSnapshot(accountEmail: String?, sourceKind: AccountSourceKind) -> Bool {
        let normalizedSnapEmail = Self.normalizedOptional(accountEmail)?.lowercased()
        let normalizedMetaEmail = emailAddress?.lowercased()

        if let normalizedSnapEmail, let normalizedMetaEmail {
            return normalizedSnapEmail == normalizedMetaEmail
        }
        return sourceKind == .primary
    }

    /// Returns whether a managed profile email conflicts with this directory metadata.
    public func matchesProfileEmail(_ profileEmail: String?) -> Bool {
        let normalizedProfileEmail = Self.normalizedOptional(profileEmail)?.lowercased()
        let normalizedMetaEmail = emailAddress?.lowercased()

        if let normalizedProfileEmail, let normalizedMetaEmail {
            return normalizedProfileEmail == normalizedMetaEmail
        }
        return true
    }

    private static func normalizedOptional(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

/// Reads strictly non-secret account metadata (`oauthAccount`) from Claude Code's `.claude.json`
/// to recover subscription tier badges when upstream quota endpoints omit `loginMethod`.
public enum ClaudeAccountMetadataReader {
    private struct ClaudeConfigDTO: Decodable {
        struct OAuthAccountDTO: Decodable {
            let emailAddress: String?
            let organizationType: String?
            let organizationRateLimitTier: String?
            let userRateLimitTier: String?
            let seatTier: String?
        }

        let oauthAccount: OAuthAccountDTO?
    }

    public static var defaultMetadataFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude.json", isDirectory: false)
    }

    public static func readDefaultUserMetadata() -> ClaudeLocalAccountMetadata? {
        read(fromFileURL: defaultMetadataFileURL)
    }

    public static func read(fromConfigDirectoryPath path: String) -> ClaudeLocalAccountMetadata? {
        let expanded = (path as NSString).expandingTildeInPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expanded.isEmpty else { return nil }
        let fileURL = URL(fileURLWithPath: expanded)
            .standardizedFileURL
            .appendingPathComponent(".claude.json", isDirectory: false)
        return read(fromFileURL: fileURL)
    }

    public static func read(fromFileURL url: URL) -> ClaudeLocalAccountMetadata? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let fileSize = values.fileSize,
              fileSize > 0,
              fileSize <= 16 * 1024 * 1024,
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return parse(data: data)
    }

    public static func parse(data: Data) -> ClaudeLocalAccountMetadata? {
        guard !data.isEmpty,
              let dto = try? JSONDecoder().decode(ClaudeConfigDTO.self, from: data),
              let account = dto.oauthAccount else {
            return nil
        }

        let planName = resolvePlanName(
            organizationType: account.organizationType,
            organizationRateLimitTier: account.organizationRateLimitTier,
            userRateLimitTier: account.userRateLimitTier,
            seatTier: account.seatTier
        )
        let normalizedUserTier = normalizedLowercased(account.userRateLimitTier)
        let normalizedOrgTier = normalizedLowercased(account.organizationRateLimitTier)
        let resolvedRateLimitTier: String?
        if normalizedUserTier != nil {
            resolvedRateLimitTier = account.userRateLimitTier
        } else if normalizedOrgTier != nil {
            resolvedRateLimitTier = account.organizationRateLimitTier
        } else {
            resolvedRateLimitTier = nil
        }

        return ClaudeLocalAccountMetadata(
            emailAddress: account.emailAddress,
            planName: planName,
            organizationType: account.organizationType,
            rateLimitTier: resolvedRateLimitTier,
            seatTier: account.seatTier
        )
    }

    public static func resolvePlanName(
        organizationType: String?,
        organizationRateLimitTier: String?,
        userRateLimitTier: String?,
        seatTier: String?
    ) -> String? {
        let tiers = [userRateLimitTier, organizationRateLimitTier].compactMap(normalizedLowercased)

        // Check explicit multiplier tiers first so `Max 5x` / `Max 20x` takes precedence over generic `claude_max`.
        for tier in tiers {
            if tier.contains("max_20x") || tier.contains("max20x") {
                return "Max 20x"
            }
            if tier.contains("max_5x") || tier.contains("max5x") {
                return "Max 5x"
            }
        }

        if let orgType = normalizedLowercased(organizationType) {
            if orgType == "claude_max" || orgType.contains("claude_max") {
                return "Max"
            }
            if orgType == "claude_pro" || orgType.contains("claude_pro") {
                return "Pro"
            }
            if orgType == "claude_team" || orgType.contains("claude_team") {
                return "Team"
            }
            if orgType == "claude_enterprise" || orgType.contains("claude_enterprise") {
                return "Enterprise"
            }
            if orgType == "claude_edu" || orgType.contains("claude_edu") {
                return "Edu"
            }
            if orgType == "claude_free" || orgType == "free" {
                return "Free"
            }
        }

        for tier in tiers where tier != "default_claude_ai" && tier != "default" {
            if tier.contains("claude_max") {
                return "Max"
            }
            if tier.contains("claude_pro") {
                return "Pro"
            }
            if tier.contains("claude_team") {
                return "Team"
            }
            if tier.contains("claude_enterprise") {
                return "Enterprise"
            }
        }

        if let seat = normalizedLowercased(seatTier) {
            if seat.contains("max_20x") || seat.contains("max20x") {
                return "Max 20x"
            }
            if seat.contains("max_5x") || seat.contains("max5x") {
                return "Max 5x"
            }
            if seat.contains("max") {
                return "Max"
            }
            if seat.contains("enterprise") {
                return "Enterprise"
            }
            if seat.contains("team") {
                return "Team"
            }
            if seat.contains("pro") {
                return "Pro"
            }
            if seat.contains("free") {
                return "Free"
            }
        }

        return nil
    }

    public static func enrichClaudeSnapshots(
        _ snapshots: [ProviderQuotaSnapshot],
        with metadata: ClaudeLocalAccountMetadata?
    ) -> [ProviderQuotaSnapshot] {
        guard let metadata,
              let fallbackPlan = metadata.planName,
              !fallbackPlan.isEmpty else {
            return snapshots
        }

        return snapshots.map { snapshot in
            guard snapshot.providerID == .claude,
                  snapshot.planName == nil,
                  !snapshot.status.isError,
                  metadata.matchesSnapshot(
                      accountEmail: snapshot.accountEmail,
                      sourceKind: snapshot.accountSourceKind
                  ) else {
                return snapshot
            }
            return snapshot.withPlanName(fallbackPlan)
        }
    }

    private static func normalizedLowercased(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed.lowercased()
    }
}
