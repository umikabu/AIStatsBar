import Darwin
import Foundation
import os

public struct ClaudeCompactionConfig: Equatable, Codable, Sendable {
    public let autoCompactBufferTokens: Int
    public let default1MAutoCompactWindowTokens: Int
    public let standardContextWindowTokens: Int
    public let extendedContextWindowTokens: Int
    public let extended1MModelPatterns: [String]

    public init(
        autoCompactBufferTokens: Int,
        default1MAutoCompactWindowTokens: Int,
        standardContextWindowTokens: Int,
        extendedContextWindowTokens: Int,
        extended1MModelPatterns: [String]
    ) {
        self.autoCompactBufferTokens = autoCompactBufferTokens
        self.default1MAutoCompactWindowTokens = default1MAutoCompactWindowTokens
        self.standardContextWindowTokens = standardContextWindowTokens
        self.extendedContextWindowTokens = extendedContextWindowTokens
        self.extended1MModelPatterns = extended1MModelPatterns
    }
}

public struct ContextLimitSpec: Equatable, Codable, Sendable {
    public let contextWindowTokens: Int
    public let compactThresholdTokens: Int

    public init(contextWindowTokens: Int, compactThresholdTokens: Int) {
        self.contextWindowTokens = contextWindowTokens
        self.compactThresholdTokens = compactThresholdTokens
    }
}

public struct ModelContextRule: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let matchPatterns: [String]
    public let contextWindowTokens: Int
    public let compactThresholdTokens: Int

    public init(
        id: String,
        matchPatterns: [String],
        contextWindowTokens: Int,
        compactThresholdTokens: Int
    ) {
        self.id = id
        self.matchPatterns = matchPatterns
        self.contextWindowTokens = contextWindowTokens
        self.compactThresholdTokens = compactThresholdTokens
    }
}

public struct ModelPricingEntry: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let providerID: String
    public let matchPatterns: [String]
    public let inputPerMillionUSD: Double
    public let outputPerMillionUSD: Double
    public let cacheReadPerMillionUSD: Double?
    public let cacheWritePerMillionUSD: Double?

    public init(
        id: String,
        providerID: String,
        matchPatterns: [String],
        inputPerMillionUSD: Double,
        outputPerMillionUSD: Double,
        cacheReadPerMillionUSD: Double? = nil,
        cacheWritePerMillionUSD: Double? = nil
    ) {
        self.id = id
        self.providerID = providerID
        self.matchPatterns = matchPatterns
        self.inputPerMillionUSD = inputPerMillionUSD
        self.outputPerMillionUSD = outputPerMillionUSD
        self.cacheReadPerMillionUSD = cacheReadPerMillionUSD
        self.cacheWritePerMillionUSD = cacheWritePerMillionUSD
    }
}

public struct ProviderPresetConfig: Equatable, Codable, Sendable {
    public let providerID: String
    public let endpointURL: String
    public let apiKeyConsoleURL: String?
    public let authHeaderName: String
    public let authPrefix: String
    public let additionalHeaders: [String: String]

    public init(
        providerID: String,
        endpointURL: String,
        apiKeyConsoleURL: String? = nil,
        authHeaderName: String,
        authPrefix: String,
        additionalHeaders: [String: String] = [:]
    ) {
        self.providerID = providerID
        self.endpointURL = endpointURL
        self.apiKeyConsoleURL = apiKeyConsoleURL
        self.authHeaderName = authHeaderName
        self.authPrefix = authPrefix
        self.additionalHeaders = additionalHeaders
    }
}

public struct GoogleProductEntry: Equatable, Codable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct GoogleFeedEntry: Equatable, Codable, Sendable {
    public let feedURL: String
    public let baseURL: String
    public let products: [GoogleProductEntry]

    public init(feedURL: String, baseURL: String, products: [GoogleProductEntry]) {
        self.feedURL = feedURL
        self.baseURL = baseURL
        self.products = products
    }
}

public struct ProbeEntry: Equatable, Codable, Sendable {
    public let id: String
    public let name: String
    public let url: String

    public init(id: String, name: String, url: String) {
        self.id = id
        self.name = name
        self.url = url
    }
}

public struct ServiceStatusFeedEntry: Equatable, Codable, Sendable {
    public let providerIDs: [String]
    public let kind: String
    public let host: String?
    public let summaryURL: String?
    public let pageURL: String
    public let excludeNameSubstrings: [String]?
    public let feeds: [GoogleFeedEntry]?
    public let probes: [ProbeEntry]?

    public init(
        providerIDs: [String],
        kind: String,
        host: String? = nil,
        summaryURL: String? = nil,
        pageURL: String,
        excludeNameSubstrings: [String]? = nil,
        feeds: [GoogleFeedEntry]? = nil,
        probes: [ProbeEntry]? = nil
    ) {
        self.providerIDs = providerIDs
        self.kind = kind
        self.host = host
        self.summaryURL = summaryURL
        self.pageURL = pageURL
        self.excludeNameSubstrings = excludeNameSubstrings
        self.feeds = feeds
        self.probes = probes
    }
}

public struct ParametricCatalog: Equatable, Codable, Sendable {
    public let schemaVersion: Int
    public let catalogVersion: String
    public let updatedAt: String
    public let refreshIntervalDays: Int
    public let notes: String?
    public let effortSuffixes: [String]
    public let claudeCompaction: ClaudeCompactionConfig
    public let providerContextDefaults: [String: ContextLimitSpec]
    public let modelContextRules: [ModelContextRule]
    public let modelPricing: [ModelPricingEntry]
    public let providerPresets: [String: ProviderPresetConfig]
    public let providerDisplayNames: [String: String]
    public let serviceStatusFeeds: [ServiceStatusFeedEntry]
    public let mcpServerDescriptions: [String: String]
    public let builtInToolDescriptions: [String: String]

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case catalogVersion
        case updatedAt
        case refreshIntervalDays
        case notes
        case effortSuffixes
        case claudeCompaction
        case providerContextDefaults
        case modelContextRules
        case modelPricing
        case providerPresets
        case providerDisplayNames
        case serviceStatusFeeds
        case mcpServerDescriptions
        case builtInToolDescriptions
    }

    public init(
        schemaVersion: Int,
        catalogVersion: String,
        updatedAt: String,
        refreshIntervalDays: Int,
        notes: String? = nil,
        effortSuffixes: [String],
        claudeCompaction: ClaudeCompactionConfig,
        providerContextDefaults: [String: ContextLimitSpec],
        modelContextRules: [ModelContextRule],
        modelPricing: [ModelPricingEntry],
        providerPresets: [String: ProviderPresetConfig],
        providerDisplayNames: [String: String],
        serviceStatusFeeds: [ServiceStatusFeedEntry],
        mcpServerDescriptions: [String: String] = [:],
        builtInToolDescriptions: [String: String] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.catalogVersion = catalogVersion
        self.updatedAt = updatedAt
        self.refreshIntervalDays = refreshIntervalDays
        self.notes = notes
        self.effortSuffixes = effortSuffixes
        self.claudeCompaction = claudeCompaction
        self.providerContextDefaults = providerContextDefaults
        self.modelContextRules = modelContextRules
        self.modelPricing = modelPricing
        self.providerPresets = providerPresets
        self.providerDisplayNames = providerDisplayNames
        self.serviceStatusFeeds = serviceStatusFeeds
        self.mcpServerDescriptions = mcpServerDescriptions
        self.builtInToolDescriptions = builtInToolDescriptions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        self.catalogVersion = try container.decode(String.self, forKey: .catalogVersion)
        self.updatedAt = try container.decode(String.self, forKey: .updatedAt)
        self.refreshIntervalDays = try container.decode(Int.self, forKey: .refreshIntervalDays)
        self.notes = try container.decodeIfPresent(String.self, forKey: .notes)
        self.effortSuffixes = try container.decode([String].self, forKey: .effortSuffixes)
        self.claudeCompaction = try container.decode(ClaudeCompactionConfig.self, forKey: .claudeCompaction)
        self.providerContextDefaults = try container.decode([String: ContextLimitSpec].self, forKey: .providerContextDefaults)
        self.modelContextRules = try container.decode([ModelContextRule].self, forKey: .modelContextRules)
        self.modelPricing = try container.decode([ModelPricingEntry].self, forKey: .modelPricing)
        self.providerPresets = try container.decode([String: ProviderPresetConfig].self, forKey: .providerPresets)
        self.providerDisplayNames = try container.decode([String: String].self, forKey: .providerDisplayNames)
        self.serviceStatusFeeds = try container.decode([ServiceStatusFeedEntry].self, forKey: .serviceStatusFeeds)
        self.mcpServerDescriptions = try container.decodeIfPresent([String: String].self, forKey: .mcpServerDescriptions) ?? [:]
        self.builtInToolDescriptions = try container.decodeIfPresent([String: String].self, forKey: .builtInToolDescriptions) ?? [:]
    }

    public static let emergencyFallback = ParametricCatalog(
        schemaVersion: 1,
        catalogVersion: "2026.12.07.0",
        updatedAt: "2026-12-07T00:00:00Z",
        refreshIntervalDays: 15,
        notes: "Emergency compile-time fallback catalog",
        effortSuffixes: ["-xhigh", "-high", "-medium", "-low", "-minimal", "-thinking"],
        claudeCompaction: ClaudeCompactionConfig(
            autoCompactBufferTokens: 33_000,
            default1MAutoCompactWindowTokens: 400_000,
            standardContextWindowTokens: 200_000,
            extendedContextWindowTokens: 1_000_000,
            extended1MModelPatterns: [
                "1m",
                "claude-opus-4-6",
                "claude-opus-4-7",
                "claude-opus-4-8",
                "claude-opus-5",
                "claude-opus-6",
                "claude-sonnet-4-6",
                "claude-sonnet-4-7",
                "claude-sonnet-4-8",
                "claude-sonnet-5",
                "claude-sonnet-6",
                "claude-fable-5",
                "claude-mythos-5"
            ]
        ),
        providerContextDefaults: [
            "antigravity": ContextLimitSpec(contextWindowTokens: 1_000_000, compactThresholdTokens: 550_000),
            "gemini": ContextLimitSpec(contextWindowTokens: 1_000_000, compactThresholdTokens: 800_000),
            "codex": ContextLimitSpec(contextWindowTokens: 475_000, compactThresholdTokens: 427_500),
            "default": ContextLimitSpec(contextWindowTokens: 200_000, compactThresholdTokens: 160_000)
        ],
        modelContextRules: [
            ModelContextRule(
                id: "gemini-family",
                matchPatterns: ["gemini"],
                contextWindowTokens: 1_000_000,
                compactThresholdTokens: 800_000
            ),
            ModelContextRule(
                id: "openai-gpt5-gpt6-codex",
                matchPatterns: ["gpt-6", "gpt-5", "codex"],
                contextWindowTokens: 475_000,
                compactThresholdTokens: 427_500
            )
        ],
        modelPricing: [],
        providerPresets: [:],
        providerDisplayNames: [:],
        serviceStatusFeeds: []
    )

    public var updatedAtDate: Date? {
        QuotaFormatter.parseISO8601Date(updatedAt)
    }

    /// Validates schema version, bounds, pattern structure, and strict HTTPS URL safety.
    public func validated() throws -> ParametricCatalog {
        guard schemaVersion == 1 else {
            throw ParametricCatalogError.validationFailed("Unsupported catalog schemaVersion \(schemaVersion).")
        }
        let trimmedVersion = catalogVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedVersion.isEmpty,
              let parts = Self.parseVersionParts(trimmedVersion),
              !parts.isEmpty else {
            throw ParametricCatalogError.validationFailed("Invalid catalogVersion '\(catalogVersion)'.")
        }
        guard updatedAtDate != nil else {
            throw ParametricCatalogError.validationFailed("Invalid ISO-8601 updatedAt '\(updatedAt)'.")
        }
        guard (1...90).contains(refreshIntervalDays) else {
            throw ParametricCatalogError.validationFailed("refreshIntervalDays \(refreshIntervalDays) outside 1...90.")
        }

        // Validate Claude compaction bounds
        guard (1_000...500_000).contains(claudeCompaction.autoCompactBufferTokens),
              (100_000...10_000_000).contains(claudeCompaction.default1MAutoCompactWindowTokens),
              (4_000...10_000_000).contains(claudeCompaction.standardContextWindowTokens),
              (100_000...10_000_000).contains(claudeCompaction.extendedContextWindowTokens),
              claudeCompaction.extendedContextWindowTokens >= claudeCompaction.standardContextWindowTokens,
              claudeCompaction.default1MAutoCompactWindowTokens > claudeCompaction.autoCompactBufferTokens,
              !claudeCompaction.extended1MModelPatterns.isEmpty else {
            throw ParametricCatalogError.validationFailed("Invalid claudeCompaction parameters.")
        }

        guard providerContextDefaults["default"] != nil else {
            throw ParametricCatalogError.validationFailed("Missing 'default' entry in providerContextDefaults.")
        }
        for (providerKey, spec) in providerContextDefaults {
            guard !providerKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  (4_000...10_000_000).contains(spec.contextWindowTokens),
                  (1_000...spec.contextWindowTokens).contains(spec.compactThresholdTokens) else {
                throw ParametricCatalogError.validationFailed("Invalid context limits for provider '\(providerKey)'.")
            }
        }

        for rule in modelContextRules {
            guard !rule.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !rule.matchPatterns.isEmpty,
                  rule.matchPatterns.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  (4_000...10_000_000).contains(rule.contextWindowTokens),
                  (1_000...rule.contextWindowTokens).contains(rule.compactThresholdTokens) else {
                throw ParametricCatalogError.validationFailed("Invalid modelContextRule '\(rule.id)'.")
            }
        }

        for entry in modelPricing {
            guard !entry.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !entry.providerID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !entry.matchPatterns.isEmpty,
                  entry.matchPatterns.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  Self.isValidPrice(entry.inputPerMillionUSD),
                  Self.isValidPrice(entry.outputPerMillionUSD),
                  entry.cacheReadPerMillionUSD.map(Self.isValidPrice) ?? true,
                  entry.cacheWritePerMillionUSD.map(Self.isValidPrice) ?? true else {
                throw ParametricCatalogError.validationFailed("Invalid modelPricing entry '\(entry.id)'.")
            }
        }

        for (presetKey, preset) in providerPresets {
            guard !preset.providerID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !preset.authHeaderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  ServiceStatusParser.validatedHTTPSURL(URL(string: preset.endpointURL)) != nil else {
                throw ParametricCatalogError.validationFailed("Invalid providerPreset '\(presetKey)'.")
            }
            if let consoleRaw = preset.apiKeyConsoleURL, !consoleRaw.isEmpty {
                guard ServiceStatusParser.validatedHTTPSURL(URL(string: consoleRaw)) != nil else {
                    throw ParametricCatalogError.validationFailed("Invalid apiKeyConsoleURL in preset '\(presetKey)'.")
                }
            }
        }

        for feed in serviceStatusFeeds {
            guard !feed.providerIDs.isEmpty,
                  feed.providerIDs.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  ServiceStatusParser.validatedHTTPSURL(URL(string: feed.pageURL)) != nil else {
                throw ParametricCatalogError.validationFailed("Invalid serviceStatusFeed pageURL or providerIDs.")
            }

            switch feed.kind {
            case "incidentIO":
                guard let host = feed.host?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !host.isEmpty,
                      !host.contains("://"),
                      !host.contains("/"),
                      ServiceStatusParser.validatedHTTPSURL(URL(string: "https://\(host)")) != nil else {
                    throw ParametricCatalogError.validationFailed("Invalid incidentIO host in serviceStatusFeeds.")
                }

            case "statuspageV2":
                guard let summaryRaw = feed.summaryURL,
                      ServiceStatusParser.validatedHTTPSURL(URL(string: summaryRaw)) != nil else {
                    throw ParametricCatalogError.validationFailed("Invalid statuspageV2 summaryURL in serviceStatusFeeds.")
                }

            case "googleStatusFeeds":
                guard let subfeeds = feed.feeds, !subfeeds.isEmpty else {
                    throw ParametricCatalogError.validationFailed("Empty googleStatusFeeds array.")
                }
                for subfeed in subfeeds {
                    guard ServiceStatusParser.validatedHTTPSURL(URL(string: subfeed.feedURL)) != nil,
                          ServiceStatusParser.validatedHTTPSURL(URL(string: subfeed.baseURL)) != nil,
                          !subfeed.products.isEmpty else {
                        throw ParametricCatalogError.validationFailed("Invalid googleStatusFeeds entry.")
                    }
                }

            case "httpEndpointProbes":
                guard let probes = feed.probes, !probes.isEmpty else {
                    throw ParametricCatalogError.validationFailed("Empty httpEndpointProbes array.")
                }
                for probe in probes {
                    guard !probe.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          !probe.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          ServiceStatusParser.validatedHTTPSURL(URL(string: probe.url)) != nil else {
                        throw ParametricCatalogError.validationFailed("Invalid probe entry '\(probe.id)'.")
                    }
                }

            default:
                throw ParametricCatalogError.validationFailed("Unknown serviceStatusFeed kind '\(feed.kind)'.")
            }
        }

        for (serverKey, summary) in mcpServerDescriptions {
            let trimmedKey = serverKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty, !trimmedSummary.isEmpty, trimmedSummary.count <= 280 else {
                throw ParametricCatalogError.validationFailed("Invalid mcpServerDescriptions entry '\(serverKey)'.")
            }
        }

        for (toolKey, summary) in builtInToolDescriptions {
            let trimmedKey = toolKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty, !trimmedSummary.isEmpty, trimmedSummary.count <= 280 else {
                throw ParametricCatalogError.validationFailed("Invalid builtInToolDescriptions entry '\(toolKey)'.")
            }
        }

        return self
    }

    public static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        guard let lhsParts = parseVersionParts(lhs), let rhsParts = parseVersionParts(rhs) else {
            return lhs.compare(rhs, options: .numeric)
        }
        let maxCount = max(lhsParts.count, rhsParts.count)
        for index in 0..<maxCount {
            let lVal = index < lhsParts.count ? lhsParts[index] : 0
            let rVal = index < rhsParts.count ? rhsParts[index] : 0
            if lVal < rVal { return .orderedAscending }
            if lVal > rVal { return .orderedDescending }
        }
        return .orderedSame
    }

    public func normalizeModelName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        for suffix in effortSuffixes {
            let lowerSuffix = suffix.lowercased()
            if !lowerSuffix.isEmpty, lower.hasSuffix(lowerSuffix) {
                let cutIndex = trimmed.index(trimmed.endIndex, offsetBy: -lowerSuffix.count)
                let stripped = String(trimmed[..<cutIndex])
                return stripped.isEmpty ? trimmed : stripped
            }
        }
        return trimmed
    }

    public func pricing(forModel rawModelName: String) -> ModelPricingEntry? {
        let stripped = normalizeModelName(rawModelName)
            .lowercased()
            .replacingOccurrences(of: ".", with: "-")
        guard !stripped.isEmpty else { return nil }

        // Prefer exact pattern match first, then fall back to ordered substring match.
        for entry in modelPricing {
            for pattern in entry.matchPatterns {
                let normPattern = pattern.lowercased().replacingOccurrences(of: ".", with: "-")
                if stripped == normPattern {
                    return entry
                }
            }
        }
        for entry in modelPricing {
            for pattern in entry.matchPatterns {
                let normPattern = pattern.lowercased().replacingOccurrences(of: ".", with: "-")
                if !normPattern.isEmpty && stripped.contains(normPattern) {
                    return entry
                }
            }
        }
        return nil
    }

    public func estimateCostUSD(
        modelName: String,
        inputTokens: Int,
        cacheReadTokens: Int,
        cacheWriteTokens: Int = 0,
        cacheWrite1hTokens: Int = 0,
        outputTokens: Int
    ) -> Double? {
        guard let entry = pricing(forModel: modelName) else { return nil }
        let safeInput = Double(max(0, inputTokens))
        let safeCacheRead = Double(max(0, cacheReadTokens))
        let safeCacheWrite = Double(max(0, cacheWriteTokens))
        let safeOutput = Double(max(0, outputTokens))

        let cacheReadRate = entry.cacheReadPerMillionUSD ?? entry.inputPerMillionUSD
        let cacheWriteRate = entry.cacheWritePerMillionUSD ?? entry.inputPerMillionUSD

        let cost = (safeInput * entry.inputPerMillionUSD
            + safeCacheRead * cacheReadRate
            + safeCacheWrite * cacheWriteRate
            // 1-hour cache writes bill at 2x base input; `cacheWriteRate` is the 5-minute tier.
            + Double(max(0, cacheWrite1hTokens)) * entry.inputPerMillionUSD * 2
            + safeOutput * entry.outputPerMillionUSD) / 1_000_000.0
        return cost.isFinite ? max(0, cost) : nil
    }

    public func inferModelLimits(
        modelName: String?,
        providerID: ProviderID,
        observedUsedTokens: Int
    ) -> (window: Int, compactThreshold: Int) {
        let lower = modelName?.lowercased() ?? ""
        let normalized = lower.replacingOccurrences(of: ".", with: "-")

        if providerID == .antigravity,
           let spec = providerContextDefaults["antigravity"] {
            return (spec.contextWindowTokens, spec.compactThresholdTokens)
        }

        if providerID == .gemini || lower.contains("gemini") {
            let spec = providerContextDefaults["gemini"] ?? ContextLimitSpec(contextWindowTokens: 1_000_000, compactThresholdTokens: 800_000)
            return (spec.contextWindowTokens, spec.compactThresholdTokens)
        }

        if providerID == .claude || lower.contains("claude") {
            let matches1MPattern = claudeCompaction.extended1MModelPatterns.contains {
                normalized.contains($0.lowercased().replacingOccurrences(of: ".", with: "-"))
            }
            let is1M = matches1MPattern || observedUsedTokens > claudeCompaction.standardContextWindowTokens
            if is1M {
                if observedUsedTokens > claudeCompaction.default1MAutoCompactWindowTokens {
                    return (
                        claudeCompaction.extendedContextWindowTokens,
                        claudeCompaction.extendedContextWindowTokens - claudeCompaction.autoCompactBufferTokens
                    )
                }
                return (
                    claudeCompaction.extendedContextWindowTokens,
                    claudeCompaction.default1MAutoCompactWindowTokens - claudeCompaction.autoCompactBufferTokens
                )
            }
            return (
                claudeCompaction.standardContextWindowTokens,
                claudeCompaction.standardContextWindowTokens - claudeCompaction.autoCompactBufferTokens
            )
        }

        if providerID == .codex,
           let spec = providerContextDefaults["codex"] {
            return (spec.contextWindowTokens, spec.compactThresholdTokens)
        }

        for rule in modelContextRules {
            let matched = rule.matchPatterns.contains { pattern in
                let rawPat = pattern.lowercased()
                let normPat = rawPat.replacingOccurrences(of: ".", with: "-")
                return lower.contains(rawPat) || normalized.contains(normPat)
            }
            if matched {
                return (rule.contextWindowTokens, rule.compactThresholdTokens)
            }
        }

        if let providerSpec = providerContextDefaults[providerID.rawValue] {
            return (providerSpec.contextWindowTokens, providerSpec.compactThresholdTokens)
        }

        let fallback = providerContextDefaults["default"] ?? ContextLimitSpec(contextWindowTokens: 200_000, compactThresholdTokens: 160_000)
        return (fallback.contextWindowTokens, fallback.compactThresholdTokens)
    }

    public func statusEndpoint(for providerID: ProviderID) -> ProviderStatusEndpoint? {
        let targetID = providerID.rawValue
        guard let entry = serviceStatusFeeds.first(where: { feed in
            feed.providerIDs.contains { $0.lowercased() == targetID }
        }),
              let pageURL = ServiceStatusParser.validatedHTTPSURL(URL(string: entry.pageURL)) else {
            return nil
        }

        switch entry.kind {
        case "incidentIO":
            guard let host = entry.host?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !host.isEmpty else {
                return nil
            }
            return .incidentIO(host: host, pageURL: pageURL)

        case "statuspageV2":
            guard let summaryURL = entry.summaryURL.flatMap({ ServiceStatusParser.validatedHTTPSURL(URL(string: $0)) }) else {
                return nil
            }
            return .statuspageV2(
                summaryURL: summaryURL,
                pageURL: pageURL,
                excludeNameSubstrings: entry.excludeNameSubstrings ?? []
            )

        case "googleStatusFeeds":
            guard let rawFeeds = entry.feeds, !rawFeeds.isEmpty else { return nil }
            let specs: [GoogleStatusFeedSpec] = rawFeeds.compactMap { item in
                guard let feedURL = ServiceStatusParser.validatedHTTPSURL(URL(string: item.feedURL)),
                      let baseURL = ServiceStatusParser.validatedHTTPSURL(URL(string: item.baseURL)) else {
                    return nil
                }
                let products = item.products.map { GoogleWatchedProduct(id: $0.id, name: $0.name) }
                guard !products.isEmpty else { return nil }
                return GoogleStatusFeedSpec(feedURL: feedURL, baseURL: baseURL, products: products)
            }
            guard !specs.isEmpty else { return nil }
            return .googleStatusFeeds(feeds: specs, pageURL: pageURL)

        case "httpEndpointProbes":
            guard let rawProbes = entry.probes, !rawProbes.isEmpty else { return nil }
            let probes: [EndpointProbeSpec] = rawProbes.compactMap { item in
                guard let probeURL = ServiceStatusParser.validatedHTTPSURL(URL(string: item.url)) else {
                    return nil
                }
                return EndpointProbeSpec(id: item.id, name: item.name, url: probeURL)
            }
            guard !probes.isEmpty else { return nil }
            return .httpEndpointProbes(probes: probes, pageURL: pageURL)

        default:
            return nil
        }
    }

    public func presetOverride(for preset: CustomProviderPreset) -> ProviderPresetConfig? {
        providerPresets[preset.rawValue]
    }

    public func displayName(for rawProviderID: String) -> String? {
        providerDisplayNames[rawProviderID.lowercased()]
    }

    public func mcpServerDescription(for serverName: String) -> String? {
        let lower = serverName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        if let exact = mcpServerDescriptions[lower] {
            return exact
        }
        let hyphenated = lower.replacingOccurrences(of: "_", with: "-")
        if hyphenated != lower, let match = mcpServerDescriptions[hyphenated] {
            return match
        }
        let underscored = lower.replacingOccurrences(of: "-", with: "_")
        if underscored != lower, let match = mcpServerDescriptions[underscored] {
            return match
        }
        return nil
    }

    public func builtInToolDescription(for toolName: String) -> String? {
        let lower = toolName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        if let exact = builtInToolDescriptions[lower] {
            return exact
        }
        let underscored = lower.replacingOccurrences(of: "-", with: "_")
        if underscored != lower, let match = builtInToolDescriptions[underscored] {
            return match
        }
        return nil
    }

    private static func isValidPrice(_ value: Double) -> Bool {
        value.isFinite && value >= 0.0 && value <= 500.0
    }

    private static func parseVersionParts(_ raw: String) -> [Int]? {
        let components = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".")
        guard !components.isEmpty else { return nil }
        var ints: [Int] = []
        ints.reserveCapacity(components.count)
        for part in components {
            guard let value = Int(part), value >= 0 else { return nil }
            ints.append(value)
        }
        return ints
    }
}

public enum ParametricCatalogSource: String, Equatable, Sendable {
    case bundled
    case cachedRemote
    case fallback

    public var badgeTitle: String {
        switch self {
        case .bundled: return "Bundled"
        case .cachedRemote: return "Live"
        case .fallback: return "Fallback"
        }
    }
}

public struct ParametricCatalogRefreshResult: Equatable, Sendable {
    public let updated: Bool
    public let skippedBecauseNotDue: Bool
    public let catalog: ParametricCatalog
    public let source: ParametricCatalogSource
    public let errorMessage: String?

    public init(
        updated: Bool,
        skippedBecauseNotDue: Bool,
        catalog: ParametricCatalog,
        source: ParametricCatalogSource,
        errorMessage: String? = nil
    ) {
        self.updated = updated
        self.skippedBecauseNotDue = skippedBecauseNotDue
        self.catalog = catalog
        self.source = source
        self.errorMessage = errorMessage
    }
}

public enum ParametricCatalogError: Error, LocalizedError, Equatable, Sendable {
    case invalidRemoteURL
    case invalidHTTPStatus(Int)
    case payloadTooLarge(Int)
    case decodingFailed(String)
    case validationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRemoteURL:
            return "Catalog remote URL must be a valid HTTPS endpoint."
        case .invalidHTTPStatus(let code):
            return "Catalog fetch returned HTTP \(code)."
        case .payloadTooLarge(let bytes):
            return "Catalog payload exceeds size limit (\(bytes) bytes)."
        case .decodingFailed(let reason):
            return "Failed to decode catalog JSON: \(reason)"
        case .validationFailed(let reason):
            return "Catalog validation failed: \(reason)"
        }
    }
}

public protocol CatalogHTTPFetching: Sendable {
    func fetch(url: URL, timeout: TimeInterval) async throws -> (data: Data, statusCode: Int)
}

public struct URLSessionCatalogHTTPFetcher: CatalogHTTPFetching {
    private let acceptHeader: String
    private let maxBytes: Int

    public init(
        acceptHeader: String = "application/json",
        maxBytes: Int = 1_048_576
    ) {
        self.acceptHeader = acceptHeader
        self.maxBytes = maxBytes
    }

    public func fetch(url: URL, timeout: TimeInterval) async throws -> (data: Data, statusCode: Int) {
        guard let validated = ServiceStatusParser.validatedHTTPSURL(url) else {
            throw ParametricCatalogError.invalidRemoteURL
        }
        var request = URLRequest(
            url: validated,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: timeout
        )
        request.httpMethod = "GET"
        request.setValue(Self.userAgentString, forHTTPHeaderField: "User-Agent")
        request.setValue(acceptHeader, forHTTPHeaderField: "Accept")

        let (data, response) = try await AIStatsBarURLSession.shared.data(for: request)
        if data.count > maxBytes {
            throw ParametricCatalogError.payloadTooLarge(data.count)
        }
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (data, statusCode)
    }

    private static var userAgentString: String {
        let version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
        return "AIStatsBar/\(version)"
    }
}

internal final class LockedUserDefaults: @unchecked Sendable {
    private let lock = NSLock()
    private let defaults: UserDefaults

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
    }

    func date(forKey key: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return defaults.object(forKey: key) as? Date
    }

    func set(_ date: Date, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        defaults.set(date, forKey: key)
    }
}

/// Manages bundled baseline and HTTPS OTA updates for AIStatsBar's parametric model/pricing/status catalog.
public final class ParametricCatalogStore: Sendable {
    private final class BundleAnchor {}

    public static let shared = ParametricCatalogStore()

    public static let defaultRemoteCatalogURL = URL(
        string: "https://raw.githubusercontent.com/umikabu/AIStatsBar/main/Sources/AIStatsBarCore/Resources/catalog.json"
    )!

    private enum DefaultsKey {
        static let lastCheckedAt = "aistatsbar.catalog.lastCheckedAt"
        static let lastSyncedAt = "aistatsbar.catalog.lastSyncedAt"
    }

    private struct StoreState: Sendable {
        var activeCatalog: ParametricCatalog
        var source: ParametricCatalogSource
        var lastCheckedAt: Date?
        var lastSyncedAt: Date?
    }

    private static let logger = Logger(subsystem: "com.umikabu.aistatsbar", category: "catalog")
    private static let maxCatalogBytes = 1_048_576

    private let stateLock: OSAllocatedUnfairLock<StoreState>
    private let fetcher: any CatalogHTTPFetching
    private let remoteCatalogURL: URL?
    private let cacheFileURL: URL
    private let defaultsStore: LockedUserDefaults

    public init(
        bundledCatalogURL: URL? = nil,
        cacheFileURL: URL? = nil,
        remoteCatalogURL: URL? = nil,
        fetcher: any CatalogHTTPFetching = URLSessionCatalogHTTPFetcher(),
        defaults: UserDefaults = .standard
    ) {
        self.fetcher = fetcher
        self.defaultsStore = LockedUserDefaults(defaults)
        self.remoteCatalogURL = Self.resolveRemoteURL(override: remoteCatalogURL)
        self.cacheFileURL = cacheFileURL ?? Self.defaultCacheFileURL()

        var initialCatalog = ParametricCatalog.emergencyFallback
        var initialSource: ParametricCatalogSource = .fallback

        if let resolvedBundledURL = bundledCatalogURL ?? Self.resolveBundledCatalogURL(),
           let loadedBundled = try? Self.loadValidatedCatalog(from: resolvedBundledURL) {
            initialCatalog = loadedBundled
            initialSource = .bundled
        }

        if let cachedCatalog = try? Self.loadValidatedCatalog(from: self.cacheFileURL),
           ParametricCatalog.compareVersions(cachedCatalog.catalogVersion, initialCatalog.catalogVersion) != .orderedAscending {
            initialCatalog = cachedCatalog
            initialSource = .cachedRemote
        }

        let savedCheckedAt = defaultsStore.date(forKey: DefaultsKey.lastCheckedAt)
        let savedSyncedAt = defaultsStore.date(forKey: DefaultsKey.lastSyncedAt)
        self.stateLock = OSAllocatedUnfairLock(
            initialState: StoreState(
                activeCatalog: initialCatalog,
                source: initialSource,
                lastCheckedAt: savedCheckedAt,
                lastSyncedAt: savedSyncedAt
            )
        )
    }

    public var activeCatalog: ParametricCatalog {
        stateLock.withLock { $0.activeCatalog }
    }

    public var source: ParametricCatalogSource {
        stateLock.withLock { $0.source }
    }

    public var lastCheckedAt: Date? {
        stateLock.withLock { $0.lastCheckedAt }
    }

    public var lastSyncedAt: Date? {
        stateLock.withLock { $0.lastSyncedAt }
    }

    public func isRefreshDue(now: Date = Date()) -> Bool {
        let snapshot = stateLock.withLock { ($0.lastCheckedAt, $0.activeCatalog.refreshIntervalDays) }
        guard let lastChecked = snapshot.0 else { return true }
        let interval = TimeInterval(max(1, snapshot.1) * 86_400)
        return now.timeIntervalSince(lastChecked) >= interval
    }

    public func refreshFromRemoteIfDue(now: Date = Date()) async -> ParametricCatalogRefreshResult {
        guard isRefreshDue(now: now) else {
            let current = stateLock.withLock { ($0.activeCatalog, $0.source) }
            return ParametricCatalogRefreshResult(
                updated: false,
                skippedBecauseNotDue: true,
                catalog: current.0,
                source: current.1
            )
        }
        return await refreshFromRemoteNow(now: now)
    }

    public func refreshFromRemoteNow(now: Date = Date()) async -> ParametricCatalogRefreshResult {
        let current = stateLock.withLock { ($0.activeCatalog, $0.source) }
        guard let targetURL = remoteCatalogURL else {
            return ParametricCatalogRefreshResult(
                updated: false,
                skippedBecauseNotDue: false,
                catalog: current.0,
                source: current.1,
                errorMessage: ParametricCatalogError.invalidRemoteURL.localizedDescription
            )
        }

        do {
            let (data, statusCode) = try await fetcher.fetch(url: targetURL, timeout: 15)
            guard (200..<300).contains(statusCode) else {
                throw ParametricCatalogError.invalidHTTPStatus(statusCode)
            }
            guard data.count <= Self.maxCatalogBytes else {
                throw ParametricCatalogError.payloadTooLarge(data.count)
            }

            let decoded: ParametricCatalog
            do {
                decoded = try JSONDecoder().decode(ParametricCatalog.self, from: data)
            } catch {
                throw ParametricCatalogError.decodingFailed(error.localizedDescription)
            }
            let validated = try decoded.validated()

            defaultsStore.set(now, forKey: DefaultsKey.lastCheckedAt)

            let activeBefore = stateLock.withLock { ($0.activeCatalog, $0.source) }
            let versionOrder = ParametricCatalog.compareVersions(
                validated.catalogVersion,
                activeBefore.0.catalogVersion
            )

            if versionOrder == .orderedDescending || (versionOrder == .orderedSame && validated != activeBefore.0) {
                let encoded = try Self.canonicalJSONData(for: validated)
                try Self.writePrivateFile(encoded, to: cacheFileURL, permissions: 0o600)
                defaultsStore.set(now, forKey: DefaultsKey.lastSyncedAt)

                stateLock.withLock { state in
                    state.activeCatalog = validated
                    state.source = .cachedRemote
                    state.lastCheckedAt = now
                    state.lastSyncedAt = now
                }

                return ParametricCatalogRefreshResult(
                    updated: true,
                    skippedBecauseNotDue: false,
                    catalog: validated,
                    source: .cachedRemote
                )
            }

            stateLock.withLock { state in
                state.lastCheckedAt = now
            }

            return ParametricCatalogRefreshResult(
                updated: false,
                skippedBecauseNotDue: false,
                catalog: activeBefore.0,
                source: activeBefore.1
            )
        } catch {
            Self.logger.error("Parametric catalog refresh failed: \(error.localizedDescription, privacy: .private)")
            let latest = stateLock.withLock { ($0.activeCatalog, $0.source) }
            return ParametricCatalogRefreshResult(
                updated: false,
                skippedBecauseNotDue: false,
                catalog: latest.0,
                source: latest.1,
                errorMessage: error.localizedDescription
            )
        }
    }

    public static func resolveBundledCatalogURL() -> URL? {
        let fm = FileManager.default
        let anchorBundle = Bundle(for: BundleAnchor.self)

        // SwiftPM lays resource bundles out flat or with Contents/Resources depending on the toolchain.
        func catalogInModuleBundle(in directory: URL?) -> URL? {
            directory
                .flatMap { Bundle(url: $0.appendingPathComponent("AIStatsBar_AIStatsBarCore.bundle", isDirectory: true)) }?
                .url(forResource: "catalog", withExtension: "json")
        }

        var candidates: [URL?] = [
            Bundle.main.url(forResource: "catalog", withExtension: "json"),
            catalogInModuleBundle(in: Bundle.main.resourceURL),
            catalogInModuleBundle(in: Bundle.main.bundleURL.deletingLastPathComponent()),
            anchorBundle.url(forResource: "catalog", withExtension: "json"),
            catalogInModuleBundle(in: anchorBundle.resourceURL),
            catalogInModuleBundle(in: anchorBundle.bundleURL.deletingLastPathComponent())
        ]

        for bundle in Bundle.allBundles where bundle.bundleURL.lastPathComponent == "AIStatsBar_AIStatsBarCore.bundle" {
            candidates.append(bundle.url(forResource: "catalog", withExtension: "json"))
        }

        for candidate in candidates {
            if let url = candidate, fm.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    private static func defaultCacheFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("AIStatsBar", isDirectory: true)
            .appendingPathComponent("catalog-cache.json", isDirectory: false)
    }

    private static func resolveRemoteURL(override: URL?) -> URL? {
        if let override {
            return ServiceStatusParser.validatedHTTPSURL(override)
        }
        if let rawInfoURL = Bundle.main.infoDictionary?["AIStatsBarCatalogURL"] as? String,
           let parsed = ServiceStatusParser.validatedHTTPSURL(URL(string: rawInfoURL.trimmingCharacters(in: .whitespacesAndNewlines))) {
            return parsed
        }
        return ServiceStatusParser.validatedHTTPSURL(defaultRemoteCatalogURL)
    }

    private static func loadValidatedCatalog(from url: URL) throws -> ParametricCatalog {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        if let size = attrs[.size] as? NSNumber, size.intValue > maxCatalogBytes {
            throw ParametricCatalogError.payloadTooLarge(size.intValue)
        }
        let data = try Data(contentsOf: url)
        guard data.count <= maxCatalogBytes else {
            throw ParametricCatalogError.payloadTooLarge(data.count)
        }
        let decoded = try JSONDecoder().decode(ParametricCatalog.self, from: data)
        return try decoded.validated()
    }

    private static func canonicalJSONData(for catalog: ParametricCatalog) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(catalog)
    }

    private static func writePrivateFile(
        _ data: Data,
        to url: URL,
        permissions: mode_t
    ) throws {
        let fm = FileManager.default
        let parentDir = url.deletingLastPathComponent()
        try fm.createDirectory(
            at: parentDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parentDir.path)

        let tmpURL = parentDir.appendingPathComponent(
            ".\(url.lastPathComponent).\(UUID().uuidString.lowercased()).tmp",
            isDirectory: false
        )

        let fd = Darwin.open(tmpURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, permissions)
        guard fd >= 0 else {
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(errno),
                userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(errno))]
            )
        }

        var shouldUnlinkTemp = true
        defer {
            if shouldUnlinkTemp {
                _ = Darwin.unlink(tmpURL.path)
            }
        }

        var writeErrorCode: Int32?
        data.withUnsafeBytes { rawBuffer in
            guard let basePtr = rawBuffer.baseAddress else { return }
            var totalWritten = 0
            while totalWritten < data.count {
                let ptr = basePtr.advanced(by: totalWritten)
                let written = Darwin.write(fd, ptr, data.count - totalWritten)
                if written < 0 {
                    if errno == EINTR {
                        continue
                    }
                    writeErrorCode = errno
                    break
                }
                totalWritten += written
            }
        }

        if writeErrorCode == nil && Darwin.fchmod(fd, permissions) != 0 {
            writeErrorCode = errno
        }

        let closeResult = Darwin.close(fd)
        if writeErrorCode == nil && closeResult != 0 {
            writeErrorCode = errno
        }

        if let writeErrorCode {
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(writeErrorCode),
                userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(writeErrorCode))]
            )
        }

        guard Darwin.rename(tmpURL.path, url.path) == 0 else {
            let err = errno
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(err),
                userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(err))]
            )
        }
        shouldUnlinkTemp = false
    }
}
