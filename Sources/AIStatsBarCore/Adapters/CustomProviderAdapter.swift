import Foundation

public enum CustomProviderAdapterError: Error, LocalizedError, Equatable, Sendable {
    case invalidEndpointURL(String)
    case invalidHeader(String)
    case missingCredential(String)
    case httpError(statusCode: Int, body: String)
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpointURL(let url):
            return "Invalid endpoint URL (must use https:// or localhost): \(url)"
        case .invalidHeader(let reason):
            return "Invalid HTTP header: \(reason)"
        case .missingCredential(let name):
            return "Credential missing in Keychain for \(name)."
        case .httpError(let statusCode, let body):
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty
                ? "HTTP \(statusCode)"
                : "HTTP \(statusCode): \(String(trimmed.prefix(160)))"
        case .invalidResponse(let reason):
            return "Invalid response from provider: \(reason)"
        }
    }
}

/// Strictly typed scalar JSON representation (avoids untyped `Any` decoding).
private enum JSONScalarValue: Decodable, Sendable {
    case string(String)
    case double(Double)
    case bool(Bool)
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else if let int = try? container.decode(Int.self) {
            self = .double(Double(int))
        } else if let double = try? container.decode(Double.self) {
            self = .double(double)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else {
            throw DecodingError.typeMismatch(
                JSONScalarValue.self,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Non-scalar JSON value")
            )
        }
    }

    var formatted: String {
        switch self {
        case .string(let s): return s
        case .double(let d):
            if abs(d - d.rounded()) < 0.0001 {
                return "\(Int(d.rounded()))"
            }
            return String(format: "%.2f", d)
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        }
    }
}

/// Pure parsers for user-configured API & OAuth provider endpoints.
public enum CustomProviderResponseParser {
    private struct OpenRouterEnvelopeDTO: Decodable {
        let data: OpenRouterKeyDTO
    }

    private struct OpenRouterKeyDTO: Decodable {
        let label: String?
        let limit: Double?
        let limitRemaining: Double?
        let limitReset: String?
        let usage: Double?
        let usageDaily: Double?
        let usageWeekly: Double?
        let usageMonthly: Double?
        let isFreeTier: Bool?

        enum CodingKeys: String, CodingKey {
            case label
            case limit
            case limitRemaining = "limit_remaining"
            case limitReset = "limit_reset"
            case usage
            case usageDaily = "usage_daily"
            case usageWeekly = "usage_weekly"
            case usageMonthly = "usage_monthly"
            case isFreeTier = "is_free_tier"
        }
    }

    private struct DeepSeekBalanceDTO: Decodable {
        let isAvailable: Bool
        let balanceInfos: [DeepSeekCurrencyDTO]

        enum CodingKeys: String, CodingKey {
            case isAvailable = "is_available"
            case balanceInfos = "balance_infos"
        }
    }

    private struct DeepSeekCurrencyDTO: Decodable {
        let currency: String
        let totalBalance: String
        let grantedBalance: String
        let toppedUpBalance: String

        enum CodingKeys: String, CodingKey {
            case currency
            case totalBalance = "total_balance"
            case grantedBalance = "granted_balance"
            case toppedUpBalance = "topped_up_balance"
        }
    }

    private struct ZaiQuotaEnvelopeDTO: Decodable {
        let code: Int?
        let msg: String?
        let success: Bool?
        let data: ZaiQuotaDataDTO?
    }

    private struct ZaiQuotaDataDTO: Decodable {
        let level: String?
        let limits: [ZaiLimitDTO]?
    }

    private struct ZaiLimitDTO: Decodable {
        let type: String
        let unit: Int?
        let number: Int?
        let usage: Double?
        let currentValue: Double?
        let remaining: Double?
        let percentage: Double?
        let nextResetTime: Double?
    }

    private struct MoonshotBalanceEnvelopeDTO: Decodable {
        let code: Int?
        let msg: String?
        let status: Bool?
        let data: MoonshotBalanceDataDTO?
    }

    private struct MoonshotBalanceDataDTO: Decodable {
        let availableBalance: Double?
        let voucherBalance: Double?
        let cashBalance: Double?

        enum CodingKeys: String, CodingKey {
            case availableBalance = "available_balance"
            case voucherBalance = "voucher_balance"
            case cashBalance = "cash_balance"
        }
    }

    private struct ModelsListDTO: Decodable {
        struct ModelEntryDTO: Decodable {
            let id: String
        }
        let data: [ModelEntryDTO]?
    }

    private struct GenericQuotaDTO: Decodable {
        struct GenericWindowDTO: Decodable {
            let id: String?
            let title: String?
            let usedPercent: Double?
            let remainingPercent: Double?
            let windowMinutes: Int?
            let resetsAt: String?

            enum CodingKeys: String, CodingKey {
                case id
                case title
                case usedPercent = "used_percent"
                case remainingPercent = "remaining_percent"
                case windowMinutes = "window_minutes"
                case resetsAt = "resets_at"
            }
        }

        let remainingPercent: Double?
        let usedPercent: Double?
        let windows: [GenericWindowDTO]?

        enum CodingKeys: String, CodingKey {
            case remainingPercent = "remaining_percent"
            case usedPercent = "used_percent"
            case windows
        }
    }

    public static func parse(
        data: Data,
        httpResponse: HTTPURLResponse?,
        config: CustomProviderConfig
    ) throws -> ProviderQuotaSnapshot {
        switch config.preset {
        case .zai:
            return try parseZai(data: data, config: config)
        case .moonshot:
            return try parseMoonshot(data: data, config: config)
        case .openRouter:
            return try parseOpenRouter(data: data, config: config)
        case .deepSeek:
            return try parseDeepSeek(data: data, config: config)
        case .openAI, .anthropic:
            return parseModelsRateHeaders(response: httpResponse, data: data, config: config)
        case .custom:
            return try parseGenericJSON(data: data, config: config)
        }
    }

    public static func parseZai(
        data: Data,
        config: CustomProviderConfig
    ) throws -> ProviderQuotaSnapshot {
        let envelope: ZaiQuotaEnvelopeDTO
        do {
            envelope = try JSONDecoder().decode(ZaiQuotaEnvelopeDTO.self, from: data)
        } catch {
            throw CustomProviderAdapterError.invalidResponse(error.localizedDescription)
        }

        if envelope.success == false {
            throw CustomProviderAdapterError.invalidResponse(envelope.msg ?? "Z.AI quota request failed.")
        }
        guard let payload = envelope.data else {
            throw CustomProviderAdapterError.invalidResponse(envelope.msg ?? "Z.AI payload omitted quota data.")
        }

        var windows: [RateWindow] = []
        var details: [QuotaDetailRow] = []

        for (index, limit) in (payload.limits ?? []).enumerated() {
            let usedPercent: Double?
            if let pct = limit.percentage {
                usedPercent = pct
            } else if let usage = limit.usage, usage > 0, let remaining = limit.remaining {
                usedPercent = ((usage - remaining) / usage) * 100.0
            } else if let usage = limit.usage, usage > 0, let current = limit.currentValue {
                usedPercent = (current / usage) * 100.0
            } else {
                usedPercent = nil
            }

            let windowMinutes: Int?
            let title: String
            switch limit.type.uppercased() {
            case "TOKENS_LIMIT":
                if limit.unit == 3 {
                    windowMinutes = (limit.number ?? 5) * 60
                } else {
                    windowMinutes = 300
                }
                title = (windowMinutes == 300) ? "5-hour Tokens" : "Tokens Limit"
            case "TIME_LIMIT":
                if limit.unit == 4 {
                    windowMinutes = (limit.number ?? 1) * 10080
                    title = "Weekly Time Limit"
                } else {
                    windowMinutes = (limit.number ?? 1) * 43200
                    title = "MCP / Time Limit"
                }
            case "CREDIT_LIMIT":
                windowMinutes = nil
                title = "Credit Limit"
            default:
                windowMinutes = nil
                title = limit.type
            }

            let resetsAt = limit.nextResetTime.map { Date(timeIntervalSince1970: $0 / 1000.0) }
            if let usedPercent {
                let resetDesc: String? = {
                    if let remaining = limit.remaining, let usage = limit.usage {
                        return "\(formatCount(remaining)) / \(formatCount(usage)) left"
                    }
                    return nil
                }()
                windows.append(
                    RateWindow(
                        id: "\(config.id.uuidString)-zai-\(limit.type.lowercased())-\(index)",
                        title: title,
                        usedPercent: usedPercent,
                        windowMinutes: windowMinutes,
                        resetsAt: resetsAt,
                        resetDescription: resetDesc
                    )
                )
            }

            if let remaining = limit.remaining, let usage = limit.usage {
                details.append(
                    QuotaDetailRow(
                        id: "zai-detail-\(index)",
                        label: title,
                        value: "\(formatCount(remaining)) left of \(formatCount(usage))"
                    )
                )
            }
        }

        let planName = payload.level?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n")
            .first
            .map(String.init)
            .flatMap { $0.isEmpty ? nil : $0.capitalized }
        let status: SnapshotStatus = windows.isEmpty
            ? .partial("No Z.AI quota limits reported.")
            : .ok

        return ProviderQuotaSnapshot(
            providerID: config.providerID,
            displayName: config.displayName,
            planName: planName,
            source: config.authMethod.badgeTitle.lowercased(),
            rateWindows: windows,
            details: details,
            updatedAt: Date(),
            status: status,
            accountKey: "custom:\(config.id.uuidString)",
            accountLabel: config.displayName,
            accountSourceKind: .customKeychain
        )
    }

    public static func parseMoonshot(
        data: Data,
        config: CustomProviderConfig
    ) throws -> ProviderQuotaSnapshot {
        let envelope: MoonshotBalanceEnvelopeDTO
        do {
            envelope = try JSONDecoder().decode(MoonshotBalanceEnvelopeDTO.self, from: data)
        } catch {
            throw CustomProviderAdapterError.invalidResponse(error.localizedDescription)
        }

        if let code = envelope.code, code != 0 {
            throw CustomProviderAdapterError.invalidResponse(envelope.msg ?? "Moonshot returned error code \(code).")
        }
        guard let balance = envelope.data else {
            throw CustomProviderAdapterError.invalidResponse(envelope.msg ?? "Moonshot payload omitted balance data.")
        }

        var details: [QuotaDetailRow] = []
        if let available = balance.availableBalance {
            details.append(QuotaDetailRow(
                id: "moonshot-available",
                label: "Available Balance",
                value: String(format: "$%.2f", available)
            ))
        }
        if let cash = balance.cashBalance {
            details.append(QuotaDetailRow(
                id: "moonshot-cash",
                label: "Cash Balance",
                value: String(format: "$%.2f", cash)
            ))
        }
        if let voucher = balance.voucherBalance {
            details.append(QuotaDetailRow(
                id: "moonshot-voucher",
                label: "Voucher Balance",
                value: String(format: "$%.2f", voucher)
            ))
        }

        let available = balance.availableBalance ?? 0
        let planName = balance.availableBalance.map { String(format: "$%.2f", $0) }
        let status: SnapshotStatus = available <= 0
            ? .partial("Moonshot balance is depleted.")
            : .ok

        return ProviderQuotaSnapshot(
            providerID: config.providerID,
            displayName: config.displayName,
            planName: planName,
            source: config.authMethod.badgeTitle.lowercased(),
            rateWindows: [],
            details: details,
            updatedAt: Date(),
            status: status,
            accountKey: "custom:\(config.id.uuidString)",
            accountLabel: config.displayName,
            accountSourceKind: .customKeychain
        )
    }

    private static func formatCount(_ value: Double) -> String {
        if abs(value - value.rounded()) < 0.0001 {
            return "\(Int64(value.rounded()))"
        }
        return String(format: "%.2f", value)
    }

    public static func parseOpenRouter(
        data: Data,
        config: CustomProviderConfig
    ) throws -> ProviderQuotaSnapshot {
        let dto: OpenRouterKeyDTO
        do {
            dto = try JSONDecoder().decode(OpenRouterEnvelopeDTO.self, from: data).data
        } catch {
            throw CustomProviderAdapterError.invalidResponse(error.localizedDescription)
        }

        var windows: [RateWindow] = []
        if let limit = dto.limit, limit > 0, let remaining = dto.limitRemaining {
            let clampedRemaining = max(0, min(limit, remaining))
            let usedPercent = ((limit - clampedRemaining) / limit) * 100.0
            let resetKind = dto.limitReset?.trimmingCharacters(in: .whitespacesAndNewlines)
            let windowMinutes: Int? = {
                switch resetKind?.lowercased() {
                case "daily": return 1440
                case "weekly": return 10080
                case "monthly": return 43200
                default: return nil
                }
            }()
            let title = resetKind.map { "\($0.capitalized) Limit" } ?? "Credit Limit"
            windows.append(
                RateWindow(
                    id: "\(config.id.uuidString)-credit",
                    title: title,
                    usedPercent: usedPercent,
                    windowMinutes: windowMinutes,
                    resetDescription: String(format: "$%.2f / $%.2f left", clampedRemaining, limit)
                )
            )
        }

        var details: [QuotaDetailRow] = []
        if let remaining = dto.limitRemaining {
            details.append(QuotaDetailRow(id: "or-rem", label: "Limit Remaining", value: String(format: "$%.2f", remaining)))
        }
        if let daily = dto.usageDaily {
            details.append(QuotaDetailRow(id: "or-day", label: "Daily Usage", value: String(format: "$%.2f", daily)))
        }
        if let weekly = dto.usageWeekly {
            details.append(QuotaDetailRow(id: "or-week", label: "Weekly Usage", value: String(format: "$%.2f", weekly)))
        }
        if let total = dto.usage {
            details.append(QuotaDetailRow(id: "or-total", label: "All-time Usage", value: String(format: "$%.2f", total)))
        }
        if let label = dto.label, !label.isEmpty {
            details.append(QuotaDetailRow(id: "or-key", label: "API Key", value: label))
        }

        let now = Date()
        let reportedCost: ProviderCostSnapshot? = {
            guard dto.usageDaily != nil || dto.usageMonthly != nil || dto.usage != nil else {
                return nil
            }
            return ProviderCostSnapshot(
                providerID: config.providerID,
                source: "api",
                currencyCode: "USD",
                provenance: "providerReported",
                todayCostUSD: dto.usageDaily,
                last30DaysCostUSD: dto.usageMonthly ?? dto.usage,
                allTimeCostUSD: dto.usage,
                updatedAt: now
            )
        }()

        let planName = dto.isFreeTier == true ? "Free Tier" : (dto.limit != nil ? "Capped Key" : "Pay-as-you-go")
        let status: SnapshotStatus = windows.isEmpty
            ? .partial("No per-key credit cap set (unlimited account balance).")
            : .ok

        return ProviderQuotaSnapshot(
            providerID: config.providerID,
            displayName: config.displayName,
            planName: planName,
            source: config.authMethod.badgeTitle.lowercased(),
            rateWindows: windows,
            details: details,
            updatedAt: now,
            status: status,
            accountKey: "custom:\(config.id.uuidString)",
            accountLabel: config.displayName,
            accountSourceKind: .customKeychain,
            reportedCostSnapshot: reportedCost
        )
    }

    public static func parseDeepSeek(
        data: Data,
        config: CustomProviderConfig
    ) throws -> ProviderQuotaSnapshot {
        let dto: DeepSeekBalanceDTO
        do {
            dto = try JSONDecoder().decode(DeepSeekBalanceDTO.self, from: data)
        } catch {
            throw CustomProviderAdapterError.invalidResponse(error.localizedDescription)
        }

        var details: [QuotaDetailRow] = [
            QuotaDetailRow(
                id: "ds-avail",
                label: "API Available",
                value: dto.isAvailable ? "Yes" : "No"
            )
        ]

        for (index, info) in dto.balanceInfos.enumerated() {
            details.append(
                QuotaDetailRow(
                    id: "ds-total-\(index)",
                    label: "Total Balance (\(info.currency))",
                    value: "\(info.totalBalance) \(info.currency)"
                )
            )
            details.append(
                QuotaDetailRow(
                    id: "ds-topup-\(index)",
                    label: "Topped-up / Granted",
                    value: "\(info.toppedUpBalance) / \(info.grantedBalance) \(info.currency)"
                )
            )
        }

        var windows: [RateWindow] = []
        if let first = dto.balanceInfos.first,
           let total = Double(first.totalBalance),
           let granted = Double(first.grantedBalance),
           let topped = Double(first.toppedUpBalance),
           (granted + topped) > 0 {
            let cap = max(total, granted + topped)
            let usedPercent = max(0, min(100, ((cap - total) / cap) * 100.0))
            windows.append(
                RateWindow(
                    id: "\(config.id.uuidString)-balance",
                    title: "Balance (\(first.currency))",
                    usedPercent: usedPercent,
                    resetDescription: "\(first.totalBalance) \(first.currency) left"
                )
            )
        }

        let status: SnapshotStatus = dto.isAvailable
            ? (windows.isEmpty ? .ok : .ok)
            : .partial("DeepSeek account balance depleted or unavailable.")

        return ProviderQuotaSnapshot(
            providerID: config.providerID,
            displayName: config.displayName,
            planName: dto.balanceInfos.first.map { "\($0.totalBalance) \($0.currency)" },
            source: config.authMethod.badgeTitle.lowercased(),
            rateWindows: windows,
            details: details,
            updatedAt: Date(),
            status: status,
            accountKey: "custom:\(config.id.uuidString)",
            accountLabel: config.displayName,
            accountSourceKind: .customKeychain
        )
    }

    public static func parseModelsRateHeaders(
        response: HTTPURLResponse?,
        data: Data,
        config: CustomProviderConfig
    ) -> ProviderQuotaSnapshot {
        var windows: [RateWindow] = []
        var details: [QuotaDetailRow] = [
            QuotaDetailRow(id: "conn", label: "Connection", value: "HTTP \(response?.statusCode ?? 200) (OK)")
        ]

        if let headers = response?.allHeaderFields {
            let normalized = Dictionary(
                headers.compactMap { key, value -> (String, String)? in
                    guard let k = key as? String else { return nil }
                    return (k.lowercased(), "\(value)")
                },
                uniquingKeysWith: { first, _ in first }
            )

            if let limitStr = normalized["x-ratelimit-limit-requests"] ?? normalized["anthropic-ratelimit-requests-limit"],
               let remStr = normalized["x-ratelimit-remaining-requests"] ?? normalized["anthropic-ratelimit-requests-remaining"],
               let limit = Double(limitStr), limit > 0, let rem = Double(remStr) {
                let usedPercent = max(0, min(100, ((limit - rem) / limit) * 100.0))
                let resetDesc = normalized["x-ratelimit-reset-requests"] ?? normalized["anthropic-ratelimit-requests-reset"]
                windows.append(
                    RateWindow(
                        id: "\(config.id.uuidString)-rpm",
                        title: "Requests",
                        usedPercent: usedPercent,
                        resetDescription: resetDesc.map { "Reset \($0)" } ?? "\(Int(rem))/\(Int(limit))"
                    )
                )
            }

            if let limitStr = normalized["x-ratelimit-limit-tokens"] ?? normalized["anthropic-ratelimit-tokens-limit"],
               let remStr = normalized["x-ratelimit-remaining-tokens"] ?? normalized["anthropic-ratelimit-tokens-remaining"],
               let limit = Double(limitStr), limit > 0, let rem = Double(remStr) {
                let usedPercent = max(0, min(100, ((limit - rem) / limit) * 100.0))
                windows.append(
                    RateWindow(
                        id: "\(config.id.uuidString)-tpm",
                        title: "Tokens",
                        usedPercent: usedPercent,
                        resetDescription: "\(Int(rem))/\(Int(limit))"
                    )
                )
            }
        }

        if let modelsList = try? JSONDecoder().decode(ModelsListDTO.self, from: data),
           let models = modelsList.data {
            details.append(QuotaDetailRow(id: "models-count", label: "Models Available", value: "\(models.count)"))
        }

        let status: SnapshotStatus = windows.isEmpty
            ? .partial("Connected via API Key. Endpoint does not expose rolling quota headers.")
            : .ok

        return ProviderQuotaSnapshot(
            providerID: config.providerID,
            displayName: config.displayName,
            planName: "API Connected",
            source: config.authMethod.badgeTitle.lowercased(),
            rateWindows: windows,
            details: details,
            updatedAt: Date(),
            status: status,
            accountKey: "custom:\(config.id.uuidString)",
            accountLabel: config.displayName,
            accountSourceKind: .customKeychain
        )
    }

    public static func parseGenericJSON(
        data: Data,
        config: CustomProviderConfig
    ) throws -> ProviderQuotaSnapshot {
        var windows: [RateWindow] = []
        if let generic = try? JSONDecoder().decode(GenericQuotaDTO.self, from: data) {
            if let dtoWindows = generic.windows {
                for (index, item) in dtoWindows.enumerated() {
                    let used: Double?
                    if let u = item.usedPercent {
                        used = u
                    } else if let r = item.remainingPercent {
                        used = 100.0 - r
                    } else {
                        used = nil
                    }
                    if let used {
                        windows.append(
                            RateWindow(
                                id: item.id ?? "\(config.id.uuidString)-w-\(index)",
                                title: item.title ?? "Quota \(index + 1)",
                                usedPercent: used,
                                windowMinutes: item.windowMinutes,
                                resetsAt: QuotaFormatter.parseISO8601Date(item.resetsAt)
                            )
                        )
                    }
                }
            } else if let rem = generic.remainingPercent {
                windows.append(
                    RateWindow(
                        id: "\(config.id.uuidString)-rem",
                        title: "Quota",
                        usedPercent: 100.0 - rem
                    )
                )
            } else if let used = generic.usedPercent {
                windows.append(
                    RateWindow(
                        id: "\(config.id.uuidString)-used",
                        title: "Quota",
                        usedPercent: used
                    )
                )
            }
        }

        var details: [QuotaDetailRow] = []
        if let scalarMap = try? JSONDecoder().decode([String: JSONScalarValue].self, from: data) {
            for key in scalarMap.keys.sorted().prefix(8) {
                if let val = scalarMap[key], case .null = val { continue }
                if let val = scalarMap[key] {
                    details.append(QuotaDetailRow(id: "gen-\(key)", label: key, value: val.formatted))
                }
            }
        }

        if windows.isEmpty && details.isEmpty {
            guard !data.isEmpty else {
                throw CustomProviderAdapterError.invalidResponse("Empty response body.")
            }
            details.append(QuotaDetailRow(id: "gen-ok", label: "Status", value: "Connected (JSON payload received)"))
        }

        return ProviderQuotaSnapshot(
            providerID: config.providerID,
            displayName: config.displayName,
            source: config.authMethod.badgeTitle.lowercased(),
            rateWindows: windows,
            details: details,
            updatedAt: Date(),
            status: windows.isEmpty ? .partial("Connected; scalar metrics shown in details.") : .ok,
            accountKey: "custom:\(config.id.uuidString)",
            accountLabel: config.displayName,
            accountSourceKind: .customKeychain
        )
    }
}

/// Fetches usage/balance snapshots for all user-added API key and OAuth PKCE providers.
public struct CustomProviderAdapter: UsageProviderAdapter {
    public let adapterName = "Custom Providers (API / OAuth)"

    private let configsProvider: @Sendable () -> [CustomProviderConfig]
    private let secretStore: SecretStoring
    private let session: URLSession

    public init(
        configsProvider: @escaping @Sendable () -> [CustomProviderConfig],
        secretStore: SecretStoring = KeychainStore(),
        session: URLSession = AIStatsBarURLSession.shared
    ) {
        self.configsProvider = configsProvider
        self.secretStore = secretStore
        self.session = session
    }

    private static let forbiddenHeaderNames: Set<String> = [
        "host",
        "content-length",
        "transfer-encoding",
        "connection",
        "proxy-connection",
        "te",
        "upgrade",
        "trailer"
    ]

    public static func validateEndpointURL(_ rawURL: String) throws -> URL {
        guard let url = URL(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              !host.isEmpty,
              url.user == nil,
              url.password == nil else {
            throw CustomProviderAdapterError.invalidEndpointURL(rawURL)
        }
        let isLocal = host == "127.0.0.1" || host == "localhost" || host == "::1"
        guard scheme == "https" || (scheme == "http" && isLocal) else {
            throw CustomProviderAdapterError.invalidEndpointURL(rawURL)
        }
        return url
    }

    public static func validateHeader(name: String, value: String) throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw CustomProviderAdapterError.invalidHeader("Header name cannot be empty.")
        }
        let hasInvalidNameByte = trimmedName.unicodeScalars.contains { scalar in
            if !scalar.isASCII {
                return true
            }
            let v = scalar.value
            if (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A) || (v >= 0x30 && v <= 0x39) {
                return false
            }
            let allowedPunctuation: Set<UInt32> = [
                0x21, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2A, 0x2B,
                0x2D, 0x2E, 0x5E, 0x5F, 0x60, 0x7C, 0x7E
            ]
            return !allowedPunctuation.contains(v)
        }
        if hasInvalidNameByte {
            throw CustomProviderAdapterError.invalidHeader("Unsupported characters in header name '\(trimmedName)'.")
        }
        if forbiddenHeaderNames.contains(trimmedName.lowercased()) {
            throw CustomProviderAdapterError.invalidHeader("Header '\(trimmedName)' cannot be overridden.")
        }
        if value.unicodeScalars.contains(where: { $0.value == 0x0D || $0.value == 0x0A || $0.value == 0x00 }) {
            throw CustomProviderAdapterError.invalidHeader("Control characters are not allowed in header '\(trimmedName)'.")
        }
    }

    public func testConnection(
        config: CustomProviderConfig,
        secret: String
    ) async throws -> ProviderQuotaSnapshot {
        let trimmedSecret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSecret.isEmpty else {
            throw CustomProviderAdapterError.missingCredential(config.displayName)
        }

        let url = try Self.validateEndpointURL(config.endpointURL)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let headerName = config.authHeaderName.isEmpty ? "Authorization" : config.authHeaderName
        let authValue = "\(config.authPrefix)\(trimmedSecret)"
        try Self.validateHeader(name: headerName, value: authValue)
        request.setValue(authValue, forHTTPHeaderField: headerName)

        for (key, value) in config.preset.defaultAdditionalHeaders where request.value(forHTTPHeaderField: key) == nil {
            try Self.validateHeader(name: key, value: value)
            request.setValue(value, forHTTPHeaderField: key)
        }
        for (key, value) in config.additionalHeaders {
            try Self.validateHeader(name: key, value: value)
            request.setValue(value, forHTTPHeaderField: key)
        }

        let (data, response) = try await session.data(for: request)
        guard data.count <= 4 * 1024 * 1024 else {
            throw CustomProviderAdapterError.invalidResponse("Response payload exceeded 4 MB safety limit.")
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw CustomProviderAdapterError.invalidResponse("Non-HTTP response.")
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw CustomProviderAdapterError.httpError(statusCode: httpResponse.statusCode, body: body)
        }

        return try CustomProviderResponseParser.parse(
            data: data,
            httpResponse: httpResponse,
            config: config
        )
    }

    public func fetchSnapshots() async throws -> [ProviderQuotaSnapshot] {
        let configs = configsProvider()
        guard !configs.isEmpty else { return [] }

        return await withTaskGroup(of: ProviderQuotaSnapshot.self) { group in
            for config in configs {
                group.addTask {
                    do {
                        guard let secret = try secretStore.load(forKey: config.secretKey),
                              !secret.isEmpty else {
                            throw CustomProviderAdapterError.missingCredential(config.displayName)
                        }
                        return try await testConnection(config: config, secret: secret)
                    } catch {
                        return ProviderQuotaSnapshot(
                            providerID: config.providerID,
                            displayName: config.displayName,
                            source: config.authMethod.badgeTitle.lowercased(),
                            status: .error(error.localizedDescription),
                            accountKey: "custom:\(config.id.uuidString)",
                            accountLabel: config.displayName,
                            accountSourceKind: .customKeychain
                        )
                    }
                }
            }

            var results: [ProviderQuotaSnapshot] = []
            for await item in group {
                results.append(item)
            }
            return results
        }
    }
}
