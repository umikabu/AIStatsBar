import Foundation

/// Errors specific to reading limits from the official Codex CLI.
public enum CodexCLIUsageError: Error, LocalizedError, Equatable, Sendable {
    case notSignedIn
    case server(String)
    case invalidPayload(String)

    public var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "Codex isn't signed in with a ChatGPT account. Run `codex login`."
        case .server(let message):
            return "Codex CLI: \(message)"
        case .invalidPayload(let reason):
            return "Couldn't read Codex usage: \(reason)"
        }
    }
}

/// Limits and account identity reported by `codex app-server`.
public struct CodexUsageReading: Equatable, Sendable {
    public let email: String?
    public let planName: String?
    public let windows: [RateWindow]
    public let resetCreditsCount: Int?
}

/// JSON-RPC lines exchanged with `codex app-server` and their pure parser.
public enum CodexAppServerProtocol {
    private static let accountRequestID = 1
    private static let limitsRequestID = 2

    static let requestLines = Data("""
    {"id":0,"method":"initialize","params":{"clientInfo":{"name":"aistatsbar","title":"AIStatsBar","version":"1"}}}
    {"method":"initialized"}
    {"id":\(accountRequestID),"method":"account/read","params":{"refreshToken":false}}
    {"id":\(limitsRequestID),"method":"account/rateLimits/read"}

    """.utf8)

    private struct ErrorDTO: Decodable { let message: String? }
    private struct HeaderDTO: Decodable { let id: Int? }

    private struct AccountMessageDTO: Decodable {
        struct ResultDTO: Decodable {
            struct AccountDTO: Decodable {
                let email: String?
                let planType: String?
            }
            let account: AccountDTO?
        }
        let result: ResultDTO?
    }

    private struct LimitsMessageDTO: Decodable {
        struct ResultDTO: Decodable {
            struct CreditsDTO: Decodable { let availableCount: Int? }
            let rateLimits: LimitDTO?
            let rateLimitsByLimitId: [String: LimitDTO]?
            let rateLimitResetCredits: CreditsDTO?
        }
        let result: ResultDTO?
        let error: ErrorDTO?
    }

    private struct LimitDTO: Decodable {
        struct WindowDTO: Decodable {
            let usedPercent: Double?
            let windowDurationMins: Int?
            let resetsAt: Double?
        }
        let limitId: String?
        let limitName: String?
        let primary: WindowDTO?
        let secondary: WindowDTO?
        let planType: String?
    }

    static func hasAllReplies(_ stdout: Data) -> Bool {
        let replies = repliesByID(stdout)
        return replies[accountRequestID] != nil && replies[limitsRequestID] != nil
    }

    private static func repliesByID(_ stdout: Data) -> [Int: Data] {
        // The final piece has no trailing newline yet and may be a partial reply.
        guard let lastNewline = stdout.lastIndex(of: UInt8(ascii: "\n")) else { return [:] }
        var replies: [Int: Data] = [:]
        for line in stdout[..<lastNewline].split(separator: UInt8(ascii: "\n")) {
            if let id = (try? JSONDecoder().decode(HeaderDTO.self, from: Data(line)))?.id {
                replies[id] = Data(line)
            }
        }
        return replies
    }

    public static func parse(_ stdout: Data) throws -> CodexUsageReading {
        let replies = repliesByID(stdout)
        guard let limitsLine = replies[limitsRequestID],
              let limits = try? JSONDecoder().decode(LimitsMessageDTO.self, from: limitsLine) else {
            throw CodexCLIUsageError.invalidPayload("The CLI returned no rate limits.")
        }
        let account = replies[accountRequestID]
            .flatMap { try? JSONDecoder().decode(AccountMessageDTO.self, from: $0) }?.result?.account
        guard let result = limits.result else {
            if account == nil { throw CodexCLIUsageError.notSignedIn }
            throw CodexCLIUsageError.server(limits.error?.message ?? "Rate limits are unavailable.")
        }

        var windows = mapWindows(result.rateLimits, idPrefix: "codex", titlePrefix: nil)
        let mainID = result.rateLimits?.limitId ?? "codex"
        for (limitID, limit) in (result.rateLimitsByLimitId ?? [:]).sorted(by: { $0.key < $1.key })
        where limitID != mainID {
            windows += mapWindows(limit, idPrefix: "codex-\(limitID)", titlePrefix: limit.limitName ?? limitID)
        }
        return CodexUsageReading(
            email: account?.email,
            planName: QuotaFormatter.formatPlanName(account?.planType ?? result.rateLimits?.planType),
            windows: windows,
            resetCreditsCount: result.rateLimitResetCredits?.availableCount
        )
    }

    /// Names windows by duration: some plans report only a weekly window, in the `primary` slot.
    private static func mapWindows(_ limit: LimitDTO?, idPrefix: String, titlePrefix: String?) -> [RateWindow] {
        [(limit?.primary, false), (limit?.secondary, true)].compactMap { window, isSecondarySlot in
            guard let window, let used = window.usedPercent else { return nil }
            let isWeekly = window.windowDurationMins.map { $0 >= 1440 } ?? isSecondarySlot
            let title = isWeekly ? "Weekly" : "Session"
            return RateWindow(
                id: "\(idPrefix)-\(isWeekly ? "secondary" : "primary")",
                title: titlePrefix.map { "\($0) \(title)" } ?? title,
                usedPercent: used,
                windowMinutes: window.windowDurationMins,
                resetsAt: window.resetsAt.map { Date(timeIntervalSince1970: $0) }
            )
        }
    }
}

/// Reads Codex limits from the official `codex app-server`. The CLI owns sign-in and token refresh.
/// Returns `[]` when `codex` is missing.
public struct CodexCLIUsageAdapter: UsageProviderAdapter {
    public let adapterName = "Codex CLI"

    private let executablePathProvider: @Sendable () -> String?
    private let runner: InteractiveProcessRunning
    private let timeoutSeconds: TimeInterval
    private let cache = CLIUsageCache()

    public init(
        executablePathProvider: @escaping @Sendable () -> String? = { CodexCLIUsageAdapter.resolveExecutablePath() },
        runner: InteractiveProcessRunning = ProcessRunner(),
        timeoutSeconds: TimeInterval = 20
    ) {
        self.executablePathProvider = executablePathProvider
        self.runner = runner
        self.timeoutSeconds = timeoutSeconds
    }

    public static func resolveExecutablePath() -> String? {
        ProcessRunner.resolveExecutable(named: "codex")
    }

    public func fetchSnapshots() async throws -> [ProviderQuotaSnapshot] {
        guard let executablePath = executablePathProvider() else { return [] }
        let now = Date()
        do {
            let reading = try await Self.fetchReading(
                executablePath: executablePath,
                codexHome: nil,
                runner: runner,
                timeout: timeoutSeconds
            )
            let snapshot = ProviderQuotaSnapshot(
                providerID: .codex,
                accountEmail: reading.email,
                planName: reading.planName,
                source: "codex-cli",
                rateWindows: reading.windows,
                resetCreditsCount: reading.resetCreditsCount,
                updatedAt: now,
                status: reading.windows.isEmpty ? .partial("No rate windows reported by Codex.") : .ok,
                accountKey: reading.email?.lowercased(),
                accountSourceKind: .primary,
                isActiveAccount: true
            )
            cache.store(snapshot, forKey: "default", at: now)
            return [snapshot]
        } catch {
            if error as? CodexCLIUsageError != .notSignedIn,
               let last = cache.snapshot(forKey: "default", maxAge: CLIUsageCache.staleLimit, now: now) {
                return [last]
            }
            return [
                ProviderQuotaSnapshot(
                    providerID: .codex,
                    source: "codex-cli",
                    updatedAt: now,
                    status: .error(error.localizedDescription),
                    accountSourceKind: .primary,
                    isActiveAccount: true
                )
            ]
        }
    }

    static func fetchReading(
        executablePath: String,
        codexHome: String?,
        runner: InteractiveProcessRunning,
        timeout: TimeInterval
    ) async throws -> CodexUsageReading {
        var environment = ProcessRunner.defaultEnvironment()
        environment["CODEX_HOME"] = codexHome
        let output = try await runner.runUntilComplete(
            executablePath: executablePath,
            arguments: ["app-server"],
            environment: environment,
            standardInput: CodexAppServerProtocol.requestLines,
            timeout: timeout,
            isComplete: CodexAppServerProtocol.hasAllReplies
        )
        return try CodexAppServerProtocol.parse(output.stdout)
    }
}
