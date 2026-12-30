import Foundation

/// Identifies an AI usage provider tracked by AIStatsBar.
public struct ProviderID: RawRepresentable, Hashable, Codable, Sendable, Comparable, Identifiable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue.lowercased()
    }

    public init(_ rawValue: String) {
        self.init(rawValue: rawValue)
    }

    public var id: String { rawValue }

    public static let codex = ProviderID("codex")
    public static let claude = ProviderID("claude")
    public static let zai = ProviderID("zai")
    public static let antigravity = ProviderID("antigravity")
    public static let gemini = ProviderID("gemini")
    public static let copilot = ProviderID("copilot")
    public static let kimi = ProviderID("kimi")
    public static let moonshot = ProviderID("moonshot")
    public static let cursor = ProviderID("cursor")
    public static let windsurf = ProviderID("windsurf")
    public static let minimax = ProviderID("minimax")
    public static let openrouter = ProviderID("openrouter")
    public static let deepseek = ProviderID("deepseek")
    public static let perplexity = ProviderID("perplexity")
    public static let grok = ProviderID("grok")
    public static let groq = ProviderID("groq")
    public static let xai = ProviderID("xai")
    public static let mistral = ProviderID("mistral")
    public static let ollama = ProviderID("ollama")
    public static let huggingface = ProviderID("huggingface")
    public static let vercel = ProviderID("vercel")
    public static let v0 = ProviderID("v0")
    public static let vertexai = ProviderID("vertexai")
    public static let bedrock = ProviderID("bedrock")
    public static let fireworks = ProviderID("fireworks")
    public static let replicate = ProviderID("replicate")
    public static let poe = ProviderID("poe")
    public static let manus = ProviderID("manus")
    public static let stepfun = ProviderID("stepfun")
    public static let doubao = ProviderID("doubao")
    public static let notion = ProviderID("notion")
    public static let fal = ProviderID("fal")
    public static let exa = ProviderID("exa")
    public static let tavily = ProviderID("tavily")
    public static let elevenlabs = ProviderID("elevenlabs")
    public static let deepinfra = ProviderID("deepinfra")
    public static let azureopenai = ProviderID("azureopenai")

    public static func < (lhs: ProviderID, rhs: ProviderID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var displayName: String {
        if let name = ParametricCatalogStore.shared.activeCatalog.displayName(for: rawValue) {
            return name
        }
        switch rawValue {
        case "codex": return "Codex"
        case "claude": return "Claude"
        case "zai": return "Z.AI"
        case "antigravity": return "Antigravity"
        case "gemini": return "Gemini"
        case "copilot": return "Copilot"
        case "openai": return "OpenAI"
        case "anthropic": return "Anthropic"
        case "openrouter": return "OpenRouter"
        case "deepseek": return "DeepSeek"
        case "kimi": return "Kimi Code"
        case "moonshot": return "Moonshot / Kimi"
        case "cursor": return "Cursor"
        case "windsurf": return "Windsurf"
        case "minimax": return "MiniMax"
        case "perplexity": return "Perplexity"
        case "grok": return "Grok"
        case "groq", "groqcloud": return "Groq"
        case "xai": return "xAI"
        case "mistral": return "Mistral"
        case "ollama": return "Ollama"
        case "huggingface": return "Hugging Face"
        case "vercel": return "Vercel AI Gateway"
        case "v0": return "v0"
        case "alibaba": return "Alibaba"
        case "alibabatokenplan": return "Alibaba Token Plan"
        case "qwencloud": return "Qwen Cloud"
        case "vertexai": return "Vertex AI"
        case "bedrock": return "AWS Bedrock"
        case "fireworks": return "Fireworks"
        case "replicate": return "Replicate"
        case "poe": return "Poe"
        case "manus": return "Manus"
        case "stepfun": return "StepFun"
        case "doubao": return "Doubao"
        case "notion": return "Notion AI"
        case "fal": return "fal"
        case "exa": return "Exa"
        case "tavily": return "Tavily"
        case "elevenlabs": return "ElevenLabs"
        case "deepinfra": return "DeepInfra"
        case "azureopenai", "azure-openai": return "Azure OpenAI"
        case "zed": return "Zed"
        case "warp": return "Warp"
        case "jetbrains": return "JetBrains AI"
        case "kiro": return "Kiro"
        case "kilo": return "Kilo"
        case "opencode": return "OpenCode"
        case "opencodego": return "OpenCode Go"
        case "amp": return "Amp"
        case "augment": return "Augment"
        case "devin": return "Devin"
        case "claudeplatform": return "Claude Platform"
        case "coderabbit": return "CodeRabbit"
        case "siliconflow": return "SiliconFlow"
        case "factory": return "Droid"
        default:
            return rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }

    public var symbolName: String {
        switch rawValue {
        case "codex": return "terminal"
        case "claude", "claudeplatform": return "sparkles"
        case "zai": return "bolt.circle"
        case "antigravity": return "atom"
        case "gemini", "vertexai": return "diamond"
        case "copilot", "cursor", "windsurf", "zed", "opencode", "opencodego", "factory":
            return "chevron.left.forwardslash.chevron.right"
        case "kimi", "moonshot": return "moon.stars"
        case "perplexity": return "magnifyingglass.circle"
        case "grok", "xai": return "flame"
        case "elevenlabs": return "waveform"
        case "huggingface": return "face.smiling"
        case "bedrock": return "server.rack"
        case "vercel", "v0": return "triangle"
        case "notion": return "doc.text"
        default: return "cpu"
        }
    }
}

/// Visual threshold bucket for remaining quota percentage.
public enum QuotaSeverity: String, Equatable, Codable, Sendable {
    case healthy
    case warning
    case critical
}

/// Pace classification comparing actual remaining quota against linear time-elapsed expectation.
public enum RateWindowPaceStatus: String, Codable, Sendable {
    case reserve
    case onPace
    case deficit
    case depleted
}

/// Sustainable pace and linear run-out projection for a single rate-limit window.
public struct RateWindowPaceProjection: Equatable, Sendable {
    public let expectedRemainingPercent: Double
    public let expectedRemainingFraction: Double
    /// Remaining minus expected remaining percentage points (`> 0` reserve, `< 0` deficit).
    public let deltaPercent: Double
    public let elapsedFraction: Double
    /// Linearly projected seconds until quota reaches 0% when burning faster than sustainable pace.
    public let projectedDepletionSeconds: TimeInterval?
    public let status: RateWindowPaceStatus
    public let showsMarker: Bool
    public let summaryText: String
    public let tooltipText: String
}

/// A single rate-limit window (e.g. 5-hour session, weekly pool, MCP monthly quota).
public struct RateWindow: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let title: String
    public let usedPercent: Double
    public let remainingPercent: Double
    public let windowMinutes: Int?
    public let resetsAt: Date?
    public let resetDescription: String?

    public init(
        id: String,
        title: String,
        usedPercent: Double,
        windowMinutes: Int? = nil,
        resetsAt: Date? = nil,
        resetDescription: String? = nil
    ) {
        let clampedUsed = max(0, min(100, usedPercent))
        self.id = id
        self.title = title
        self.usedPercent = clampedUsed
        self.remainingPercent = max(0, min(100, 100 - clampedUsed))
        self.windowMinutes = windowMinutes
        self.resetsAt = resetsAt
        self.resetDescription = resetDescription
    }

    /// Computes sustainable pace benchmark and estimated depletion countdown relative to `now`.
    public func paceProjection(now: Date = Date()) -> RateWindowPaceProjection? {
        guard usedPercent > 0.5 else { return nil }
        guard let resetsAt else { return nil }
        guard let effectiveMinutes = resolvedWindowMinutes, effectiveMinutes > 0 else { return nil }

        let totalSeconds = TimeInterval(effectiveMinutes) * 60
        let timeUntilReset = resetsAt.timeIntervalSince(now)
        guard timeUntilReset > 0, timeUntilReset <= totalSeconds else { return nil }

        let elapsedSeconds = max(0, totalSeconds - timeUntilReset)
        let elapsedFraction = max(0, min(1, elapsedSeconds / totalSeconds))
        let expectedRemainingPercent = max(0, min(100, (timeUntilReset / totalSeconds) * 100.0))
        let expectedRemainingFraction = max(0, min(1, expectedRemainingPercent / 100.0))
        let deltaPercent = remainingPercent - expectedRemainingPercent
        let roundedDelta = Int(abs(deltaPercent).rounded())

        let status: RateWindowPaceStatus
        let projectedDepletionSeconds: TimeInterval?
        let summaryText: String

        if remainingPercent <= 0.05 {
            status = .depleted
            projectedDepletionSeconds = nil
            summaryText = "Depleted · Resets \(QuotaFormatter.durationText(seconds: timeUntilReset))"
        } else if abs(deltaPercent) < 1.0 || roundedDelta == 0 {
            status = .onPace
            projectedDepletionSeconds = nil
            summaryText = "On pace · Lasts until reset"
        } else if deltaPercent > 0 {
            status = .reserve
            projectedDepletionSeconds = nil
            summaryText = "\(roundedDelta)% reserve · Lasts until reset"
        } else {
            status = .deficit
            // Avoid dividing by tiny elapsed intervals right after reset.
            if elapsedSeconds >= 120 {
                let secondsToEmpty = elapsedSeconds * (remainingPercent / usedPercent)
                projectedDepletionSeconds = secondsToEmpty
                summaryText = "\(roundedDelta)% deficit · Runs out in ~\(QuotaFormatter.durationText(seconds: secondsToEmpty))"
            } else {
                projectedDepletionSeconds = nil
                summaryText = "\(roundedDelta)% behind pace"
            }
        }

        let showsMarker = expectedRemainingFraction > 0.002 && expectedRemainingFraction < 0.998
        let expectedText = "\(Int(expectedRemainingPercent.rounded()))%"
        let elapsedText = "\(Int((elapsedFraction * 100).rounded()))%"
        let tooltipText = "Sustainable pace: \(expectedText) left (\(elapsedText) of window elapsed) · \(summaryText)"

        return RateWindowPaceProjection(
            expectedRemainingPercent: expectedRemainingPercent,
            expectedRemainingFraction: expectedRemainingFraction,
            deltaPercent: deltaPercent,
            elapsedFraction: elapsedFraction,
            projectedDepletionSeconds: projectedDepletionSeconds,
            status: status,
            showsMarker: showsMarker,
            summaryText: summaryText,
            tooltipText: tooltipText
        )
    }

    private var resolvedWindowMinutes: Int? {
        if let windowMinutes, windowMinutes > 0 {
            return windowMinutes
        }
        let lower = title.lowercased()
        if lower.contains("5-hour") || lower.contains("5h") || lower.contains("session") {
            return 300
        }
        if lower.contains("weekly") || lower.contains("7-day") || lower.contains("7d") {
            return 10_080
        }
        if lower.contains("monthly") || lower.contains("30-day") || lower.contains("mcp") {
            return 43_200
        }
        return nil
    }
}

/// Supplementary key-value metadata row returned by a provider (e.g. Z.AI tool usage).
public struct QuotaDetailRow: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let label: String
    public let value: String
    public let secondaryValue: String?

    public init(
        id: String,
        label: String,
        value: String,
        secondaryValue: String? = nil
    ) {
        self.id = id
        self.label = label
        self.value = value
        self.secondaryValue = secondaryValue
    }
}

/// Completeness and health state of a provider's latest snapshot.
public enum SnapshotStatus: Equatable, Codable, Sendable {
    case ok
    case partial(String)
    case error(String)

    public var isError: Bool {
        if case .error = self {
            return true
        }
        return false
    }

    public var noticeMessage: String? {
        switch self {
        case .ok:
            return nil
        case .partial(let message), .error(let message):
            return message
        }
    }
}

/// Normalized quota snapshot for a single provider account.
public struct ProviderQuotaSnapshot: Identifiable, Equatable, Codable, Sendable {
    public var id: String { snapshotKey }

    public let providerID: ProviderID
    public let displayName: String
    public let accountEmail: String?
    public let accountOrganization: String?
    public let planName: String?
    public let source: String
    public let rateWindows: [RateWindow]
    public let details: [QuotaDetailRow]
    public let paceSummary: String?
    public let resetCreditsCount: Int?
    public let resetCreditsExpiresAt: Date?
    public let updatedAt: Date?
    public let status: SnapshotStatus
    public let accountKey: String?
    public let accountLabel: String?
    public let accountSourceKind: AccountSourceKind
    public let isActiveAccount: Bool
    public let reportedCostSnapshot: ProviderCostSnapshot?

    enum CodingKeys: String, CodingKey {
        case providerID
        case displayName
        case accountEmail
        case accountOrganization
        case planName
        case source
        case rateWindows
        case details
        case paceSummary
        case resetCreditsCount
        case resetCreditsExpiresAt
        case updatedAt
        case status
        case accountKey
        case accountLabel
        case accountSourceKind
        case isActiveAccount
        case reportedCostSnapshot
    }

    public init(
        providerID: ProviderID,
        displayName: String? = nil,
        accountEmail: String? = nil,
        accountOrganization: String? = nil,
        planName: String? = nil,
        source: String,
        rateWindows: [RateWindow] = [],
        details: [QuotaDetailRow] = [],
        paceSummary: String? = nil,
        resetCreditsCount: Int? = nil,
        resetCreditsExpiresAt: Date? = nil,
        updatedAt: Date? = nil,
        status: SnapshotStatus = .ok,
        accountKey: String? = nil,
        accountLabel: String? = nil,
        accountSourceKind: AccountSourceKind = .primary,
        isActiveAccount: Bool = false,
        reportedCostSnapshot: ProviderCostSnapshot? = nil
    ) {
        self.providerID = providerID
        self.displayName = displayName ?? providerID.displayName
        self.accountEmail = accountEmail
        self.accountOrganization = accountOrganization
        self.planName = planName
        self.source = source
        self.rateWindows = rateWindows
        self.details = details
        self.paceSummary = paceSummary
        self.resetCreditsCount = resetCreditsCount
        self.resetCreditsExpiresAt = resetCreditsExpiresAt
        self.updatedAt = updatedAt
        self.status = status
        let trimmedKey = accountKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accountKey = (trimmedKey?.isEmpty == false) ? trimmedKey : nil
        let trimmedLabel = accountLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accountLabel = (trimmedLabel?.isEmpty == false) ? trimmedLabel : nil
        self.accountSourceKind = accountSourceKind
        self.isActiveAccount = isActiveAccount
        self.reportedCostSnapshot = reportedCostSnapshot
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let providerID = try container.decode(ProviderID.self, forKey: .providerID)
        let displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
        let accountEmail = try container.decodeIfPresent(String.self, forKey: .accountEmail)
        let accountOrganization = try container.decodeIfPresent(String.self, forKey: .accountOrganization)
        let planName = try container.decodeIfPresent(String.self, forKey: .planName)
        let source = try container.decode(String.self, forKey: .source)
        let rateWindows = try container.decodeIfPresent([RateWindow].self, forKey: .rateWindows) ?? []
        let details = try container.decodeIfPresent([QuotaDetailRow].self, forKey: .details) ?? []
        let paceSummary = try container.decodeIfPresent(String.self, forKey: .paceSummary)
        let resetCreditsCount = try container.decodeIfPresent(Int.self, forKey: .resetCreditsCount)
        let resetCreditsExpiresAt = try container.decodeIfPresent(Date.self, forKey: .resetCreditsExpiresAt)
        let updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        let status = try container.decodeIfPresent(SnapshotStatus.self, forKey: .status) ?? .ok
        let accountKey = try container.decodeIfPresent(String.self, forKey: .accountKey)
        let accountLabel = try container.decodeIfPresent(String.self, forKey: .accountLabel)
        let accountSourceKind = try container.decodeIfPresent(AccountSourceKind.self, forKey: .accountSourceKind) ?? .primary
        let isActiveAccount = try container.decodeIfPresent(Bool.self, forKey: .isActiveAccount) ?? false
        let reportedCostSnapshot = try container.decodeIfPresent(ProviderCostSnapshot.self, forKey: .reportedCostSnapshot)

        self.init(
            providerID: providerID,
            displayName: displayName,
            accountEmail: accountEmail,
            accountOrganization: accountOrganization,
            planName: planName,
            source: source,
            rateWindows: rateWindows,
            details: details,
            paceSummary: paceSummary,
            resetCreditsCount: resetCreditsCount,
            resetCreditsExpiresAt: resetCreditsExpiresAt,
            updatedAt: updatedAt,
            status: status,
            accountKey: accountKey,
            accountLabel: accountLabel,
            accountSourceKind: accountSourceKind,
            isActiveAccount: isActiveAccount,
            reportedCostSnapshot: reportedCostSnapshot
        )
    }

    /// Trimmed lowercased `accountKey`, if present.
    public var normalizedAccountKey: String? {
        guard let accountKey else { return nil }
        let trimmed = accountKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed.lowercased()
    }

    /// Composite provider + account identifier (`providerID` when single/unkeyed).
    public var snapshotKey: String {
        normalizedAccountKey.map { "\(providerID.rawValue)#\($0)" } ?? providerID.rawValue
    }

    /// Short human-friendly account badge text used inside multi-account pills.
    public var compactAccountLabel: String {
        if let accountLabel {
            let trimmed = accountLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        if let accountEmail {
            let trimmed = accountEmail.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if let atIndex = trimmed.firstIndex(of: "@") {
                    let localPart = String(trimmed[..<atIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !localPart.isEmpty {
                        return localPart
                    }
                }
                return trimmed
            }
        }
        if let accountOrganization {
            let trimmed = accountOrganization.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        if let planName {
            let trimmed = planName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return "Default"
    }

    /// Lowest remaining percentage across all active rate windows, if any.
    public var lowestRemainingPercent: Double? {
        guard !status.isError else { return nil }
        return rateWindows.map(\.remainingPercent).min()
    }

    public func withAccountLabel(_ newLabel: String?) -> ProviderQuotaSnapshot {
        ProviderQuotaSnapshot(
            providerID: providerID,
            displayName: displayName,
            accountEmail: accountEmail,
            accountOrganization: accountOrganization,
            planName: planName,
            source: source,
            rateWindows: rateWindows,
            details: details,
            paceSummary: paceSummary,
            resetCreditsCount: resetCreditsCount,
            resetCreditsExpiresAt: resetCreditsExpiresAt,
            updatedAt: updatedAt,
            status: status,
            accountKey: accountKey,
            accountLabel: newLabel,
            accountSourceKind: accountSourceKind,
            isActiveAccount: isActiveAccount,
            reportedCostSnapshot: reportedCostSnapshot
        )
    }

    public func withDisplayName(_ newDisplayName: String) -> ProviderQuotaSnapshot {
        ProviderQuotaSnapshot(
            providerID: providerID,
            displayName: newDisplayName,
            accountEmail: accountEmail,
            accountOrganization: accountOrganization,
            planName: planName,
            source: source,
            rateWindows: rateWindows,
            details: details,
            paceSummary: paceSummary,
            resetCreditsCount: resetCreditsCount,
            resetCreditsExpiresAt: resetCreditsExpiresAt,
            updatedAt: updatedAt,
            status: status,
            accountKey: accountKey,
            accountLabel: accountLabel,
            accountSourceKind: accountSourceKind,
            isActiveAccount: isActiveAccount,
            reportedCostSnapshot: reportedCostSnapshot
        )
    }

    public func withPlanName(_ newPlanName: String?) -> ProviderQuotaSnapshot {
        ProviderQuotaSnapshot(
            providerID: providerID,
            displayName: displayName,
            accountEmail: accountEmail,
            accountOrganization: accountOrganization,
            planName: newPlanName,
            source: source,
            rateWindows: rateWindows,
            details: details,
            paceSummary: paceSummary,
            resetCreditsCount: resetCreditsCount,
            resetCreditsExpiresAt: resetCreditsExpiresAt,
            updatedAt: updatedAt,
            status: status,
            accountKey: accountKey,
            accountLabel: accountLabel,
            accountSourceKind: accountSourceKind,
            isActiveAccount: isActiveAccount,
            reportedCostSnapshot: reportedCostSnapshot
        )
    }

    /// Resolves a user-assigned custom tag for a snapshot in priority order:
    /// exact `snapshotKey`, provider+email fallback, and single-account primary fallback.
    public static func resolvedCustomTag(
        for snapshot: ProviderQuotaSnapshot,
        tagsBySnapshotKey: [String: String],
        providerAccountCount: Int
    ) -> String? {
        guard !tagsBySnapshotKey.isEmpty else { return nil }

        if let exact = tagsBySnapshotKey[snapshot.snapshotKey.lowercased()]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !exact.isEmpty {
            return exact
        }

        if let email = snapshot.accountEmail?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !email.isEmpty {
            let emailKey = "\(snapshot.providerID.rawValue)#\(email)".lowercased()
            if let matched = tagsBySnapshotKey[emailKey]?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !matched.isEmpty {
                return matched
            }
        }

        if providerAccountCount == 1 && snapshot.accountSourceKind == .primary {
            let primaryKey = snapshot.providerID.rawValue.lowercased()
            if let fallback = tagsBySnapshotKey[primaryKey]?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !fallback.isEmpty {
                return fallback
            }
        }

        return nil
    }

    /// Applies user-configured account tags onto matching snapshots immutably.
    ///
    /// API-key accounts (`customKeychain`) carry generated config names such as
    /// "Z.AI (Account 2)"; their user tag is the account's real name, so it also
    /// becomes the snapshot's display name — the title every stand-in surface
    /// (filter tabs, provider pin picker, detail headers) reads. Built-in and
    /// CLI-profile accounts keep their provider display name so their tabs
    /// stay stable.
    public static func applyingAccountTags(
        _ snapshots: [ProviderQuotaSnapshot],
        tagsBySnapshotKey: [String: String]
    ) -> [ProviderQuotaSnapshot] {
        guard !tagsBySnapshotKey.isEmpty, !snapshots.isEmpty else {
            return snapshots
        }

        var countsByProvider: [ProviderID: Int] = [:]
        for snapshot in snapshots {
            countsByProvider[snapshot.providerID, default: 0] += 1
        }

        return snapshots.map { snapshot in
            let providerCount = countsByProvider[snapshot.providerID, default: 1]
            guard let customTag = resolvedCustomTag(
                for: snapshot,
                tagsBySnapshotKey: tagsBySnapshotKey,
                providerAccountCount: providerCount
            ) else {
                return snapshot
            }
            let tagged = snapshot.withAccountLabel(customTag)
            if snapshot.accountSourceKind == .customKeychain {
                return tagged.withDisplayName(customTag)
            }
            return tagged
        }
    }

    /// Groups rate windows into logical pools (e.g. Antigravity's Gemini vs. Claude/GPT pools),
    /// pairing short-term (5h/Session) and long-term (Weekly/MCP) limits for ring & breakdown rendering.
    public var poolGroups: [QuotaPoolGroup] {
        guard !rateWindows.isEmpty else { return [] }

        if providerID == .antigravity {
            var geminiWindows: [RateWindow] = []
            var thirdPartyWindows: [RateWindow] = []
            var otherWindows: [RateWindow] = []

            for window in rateWindows {
                let lowerID = window.id.lowercased()
                let lowerTitle = window.title.lowercased()
                if lowerID.hasPrefix("gemini") || lowerTitle.hasPrefix("gemini") {
                    geminiWindows.append(window)
                } else if lowerID.hasPrefix("3p") ||
                    lowerID.contains("-3p-") ||
                    lowerTitle.contains("claude") ||
                    lowerTitle.contains("gpt") {
                    thirdPartyWindows.append(window)
                } else {
                    otherWindows.append(window)
                }
            }

            var groups: [QuotaPoolGroup] = []
            if !geminiWindows.isEmpty {
                groups.append(
                    Self.pairPoolGroup(
                        id: "gemini",
                        title: "Gemini",
                        subtitle: nil,
                        iconHint: .gemini,
                        windows: geminiWindows
                    )
                )
            }
            if !thirdPartyWindows.isEmpty {
                groups.append(
                    Self.pairPoolGroup(
                        id: "3p",
                        title: "Claude & GPT",
                        subtitle: nil,
                        iconHint: .claude,
                        windows: thirdPartyWindows
                    )
                )
            }
            if !otherWindows.isEmpty {
                groups.append(
                    Self.pairPoolGroup(
                        id: "other",
                        title: groups.isEmpty ? nil : "Other Models",
                        subtitle: nil,
                        iconHint: nil,
                        windows: otherWindows
                    )
                )
            }
            return groups
        }

        return [
            Self.pairPoolGroup(
                id: "default",
                title: nil,
                subtitle: nil,
                iconHint: nil,
                windows: rateWindows
            )
        ]
    }

    /// Short-term (`5h` / `Session`) window with the lowest remaining quota across active pools.
    public var primaryShortTermWindow: RateWindow? {
        guard !status.isError else { return nil }
        return Self.pickLowestWindow(poolGroups.compactMap(\.shortTermWindow))
    }

    /// Long-term (`Weekly` / `MCP`) window with the lowest remaining quota across active pools.
    public var primaryLongTermWindow: RateWindow? {
        guard !status.isError else { return nil }
        return Self.pickLowestWindow(poolGroups.compactMap(\.longTermWindow))
    }

    /// Lowest remaining short-term (5h / Session) percentage across active pools.
    public var primaryShortTermRemainingPercent: Double? {
        primaryShortTermWindow?.remainingPercent
    }

    /// Lowest remaining long-term (Weekly / MCP) percentage across active pools.
    public var primaryLongTermRemainingPercent: Double? {
        primaryLongTermWindow?.remainingPercent
    }

    private static func pickLowestWindow(_ windows: [RateWindow]) -> RateWindow? {
        windows.min { lhs, rhs in
            if abs(lhs.remainingPercent - rhs.remainingPercent) > 1e-6 {
                return lhs.remainingPercent < rhs.remainingPercent
            }
            switch (lhs.resetsAt, rhs.resetsAt) {
            case (.some(let lDate), .some(let rDate)):
                return lDate < rDate
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                return false
            }
        }
    }

    private static func pairPoolGroup(
        id: String,
        title: String?,
        subtitle: String?,
        iconHint: ProviderID?,
        windows: [RateWindow]
    ) -> QuotaPoolGroup {
        var shortTerm: RateWindow?
        var longTerm: RateWindow?
        var extras: [RateWindow] = []
        var unclassified: [RateWindow] = []

        for window in windows {
            let lowerTitle = window.title.lowercased()
            let isExplicitShort: Bool
            let isExplicitLong: Bool

            if let minutes = window.windowMinutes {
                isExplicitShort = minutes <= 1440
                isExplicitLong = minutes > 1440
            } else {
                isExplicitShort = lowerTitle.contains("5-hour") ||
                    lowerTitle.contains("5h") ||
                    lowerTitle.contains("five hour") ||
                    lowerTitle.contains("session")
                isExplicitLong = lowerTitle.contains("weekly") ||
                    lowerTitle.contains("month") ||
                    lowerTitle.contains("mcp")
            }

            if isExplicitShort {
                if shortTerm == nil {
                    shortTerm = window
                } else {
                    extras.append(window)
                }
            } else if isExplicitLong {
                if longTerm == nil {
                    longTerm = window
                } else {
                    extras.append(window)
                }
            } else {
                unclassified.append(window)
            }
        }

        for window in unclassified {
            if shortTerm == nil {
                shortTerm = window
            } else if longTerm == nil {
                longTerm = window
            } else {
                extras.append(window)
            }
        }

        return QuotaPoolGroup(
            id: id,
            title: title,
            subtitle: subtitle,
            iconHint: iconHint,
            shortTermWindow: shortTerm,
            longTermWindow: longTerm,
            extraWindows: extras
        )
    }
}

/// Logical pool grouping pairing a short-term (5h/Session) window with a long-term (Weekly/MCP) window.
public struct QuotaPoolGroup: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let title: String?
    public let subtitle: String?
    public let iconHint: ProviderID?
    public let shortTermWindow: RateWindow?
    public let longTermWindow: RateWindow?
    public let extraWindows: [RateWindow]

    public init(
        id: String,
        title: String? = nil,
        subtitle: String? = nil,
        iconHint: ProviderID? = nil,
        shortTermWindow: RateWindow? = nil,
        longTermWindow: RateWindow? = nil,
        extraWindows: [RateWindow] = []
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.iconHint = iconHint
        self.shortTermWindow = shortTermWindow
        self.longTermWindow = longTermWindow
        self.extraWindows = extraWindows
    }
}
