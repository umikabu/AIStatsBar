import Foundation

/// Errors specific to reading subscription limits from the official Claude Code CLI.
public enum ClaudeCLIUsageError: Error, LocalizedError, Equatable, Sendable {
    case notSignedIn
    case invalidPayload(String)

    public var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "Claude Code isn't signed in to a subscription. Run `claude` and sign in."
        case .invalidPayload(let reason):
            return "Couldn't read Claude Code usage: \(reason)"
        }
    }
}

/// Pure parser for `claude -p "/usage" --output-format json`.
public enum ClaudeCLIUsageParser {
    private struct ResultDTO: Decodable {
        let result: String?
    }

    public static func parseWindows(data: Data, now: Date = Date()) throws -> [RateWindow] {
        guard let dto = try? JSONDecoder().decode(ResultDTO.self, from: data), let text = dto.result else {
            throw ClaudeCLIUsageError.invalidPayload("Unexpected output format.")
        }
        let windows = parseWindows(text: text, now: now)
        guard !windows.isEmpty else {
            let lowered = text.lowercased()
            if lowered.contains("/login") || lowered.contains("not logged in") || lowered.contains("subscription") {
                throw ClaudeCLIUsageError.notSignedIn
            }
            throw ClaudeCLIUsageError.invalidPayload("No usage limits were reported.")
        }
        return windows
    }

    /// Reads lines such as `Current week (all models): 64% used · resets Dec 31 at 10am (Europe/Istanbul)`.
    public static func parseWindows(text: String, now: Date = Date()) -> [RateWindow] {
        text.split(whereSeparator: \.isNewline).compactMap { rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("Current "), let colon = line.range(of: ": ") else { return nil }
            let label = String(line[line.index(line.startIndex, offsetBy: "Current ".count)..<colon.lowerBound])
            let segments = line[colon.upperBound...].components(separatedBy: " · ")
            guard let usedText = segments.first, usedText.hasSuffix("% used"),
                  let used = Double(usedText.dropLast("% used".count)) else {
                return nil
            }
            let resetText = segments.first { $0.hasPrefix("resets ") }.map { String($0.dropFirst("resets ".count)) }
            let resetsAt = resetText.flatMap { parseReset($0, now: now) }

            if label == "session" {
                return RateWindow(
                    id: "claude-primary", title: "Session", usedPercent: used,
                    windowMinutes: 300, resetsAt: resetsAt, resetDescription: resetText
                )
            }
            guard label.hasPrefix("week") else { return nil }
            let scope = label.dropFirst("week".count).trimmingCharacters(in: CharacterSet(charactersIn: " ()"))
            if scope.isEmpty || scope == "all models" {
                return RateWindow(
                    id: "claude-secondary", title: "Weekly", usedPercent: used,
                    windowMinutes: 10_080, resetsAt: resetsAt, resetDescription: resetText
                )
            }
            let model = scope.hasSuffix(" only") ? String(scope.dropLast(" only".count)) : scope
            let slug = model.lowercased().replacingOccurrences(of: " ", with: "-")
            return RateWindow(
                id: "claude-weekly-scoped-\(slug)", title: "\(model) only", usedPercent: used,
                windowMinutes: 10_080, resetsAt: resetsAt, resetDescription: resetText
            )
        }
    }

    /// Parses `Dec 27 at 8:40pm (Europe/Istanbul)`, `Dec 31 at 10am`, or a bare `8:40pm`.
    /// The CLI omits the year, so the first matching moment that is not already well past wins.
    static func parseReset(_ raw: String, now: Date) -> Date? {
        var text = raw.trimmingCharacters(in: .whitespaces)
        var timeZone = TimeZone.current
        if let open = text.lastIndex(of: "("), text.hasSuffix(")") {
            let name = String(text[text.index(after: open)...].dropLast())
            timeZone = TimeZone(identifier: name) ?? timeZone
            text = text[..<open].trimmingCharacters(in: .whitespaces)
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone

        let grace: TimeInterval = 24 * 3600
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        guard let year = today.year, let month = today.month, let day = today.day else { return nil }

        for timeFormat in ["h:mma", "ha"] {
            formatter.dateFormat = "yyyy MMM d 'at' \(timeFormat)"
            if let date = formatter.date(from: "\(year) \(text)") {
                guard date < now.addingTimeInterval(-grace) else { return date }
                return formatter.date(from: "\(year + 1) \(text)")
            }
            formatter.dateFormat = "yyyy M d \(timeFormat)"
            if let date = formatter.date(from: "\(year) \(month) \(day) \(text)") {
                return date > now ? date : calendar.date(byAdding: .day, value: 1, to: date)
            }
        }
        return nil
    }
}

/// Reads Claude subscription limits from the official `claude` CLI. The CLI authenticates itself, so
/// AIStatsBar never reads or refreshes Claude's OAuth credentials. Returns `[]` when `claude` is missing.
public struct ClaudeCLIUsageAdapter: UsageProviderAdapter {
    public let adapterName = "Claude Code CLI"

    /// `/usage` costs a few CPU seconds per call, so readings are reused between automatic refreshes.
    static let minimumFetchInterval: TimeInterval = 5 * 60

    private let executablePathProvider: @Sendable () -> String?
    private let runner: ProcessRunning
    private let timeoutSeconds: TimeInterval
    private let metadataProvider: @Sendable () -> ClaudeLocalAccountMetadata?
    private let cache = CLIUsageCache()

    public init(
        executablePathProvider: @escaping @Sendable () -> String? = { ClaudeCLIUsageAdapter.resolveExecutablePath() },
        runner: ProcessRunning = ProcessRunner(),
        timeoutSeconds: TimeInterval = 30,
        metadataProvider: @escaping @Sendable () -> ClaudeLocalAccountMetadata? = {
            ClaudeAccountMetadataReader.readDefaultUserMetadata()
        }
    ) {
        self.executablePathProvider = executablePathProvider
        self.runner = runner
        self.timeoutSeconds = timeoutSeconds
        self.metadataProvider = metadataProvider
    }

    public static func resolveExecutablePath() -> String? {
        ProcessRunner.resolveExecutable(named: "claude")
    }

    /// Makes the next fetch query the CLI even if a recent reading is cached.
    public func invalidateCache() {
        cache.markForRefetch()
    }

    public func fetchSnapshots() async throws -> [ProviderQuotaSnapshot] {
        guard let executablePath = executablePathProvider() else { return [] }
        let metadata = metadataProvider()
        let accountKey = metadata?.emailAddress?.lowercased()
        let cacheKey = accountKey ?? "default"
        let now = Date()
        if let fresh = cache.freshSnapshot(forKey: cacheKey, maxAge: Self.minimumFetchInterval, now: now) {
            return [fresh]
        }

        func snapshot(windows: [RateWindow], status: SnapshotStatus) -> ProviderQuotaSnapshot {
            ProviderQuotaSnapshot(
                providerID: .claude,
                accountEmail: metadata?.emailAddress,
                planName: metadata?.planName,
                source: "claude-cli",
                rateWindows: windows,
                updatedAt: now,
                status: status,
                accountKey: accountKey,
                accountSourceKind: .primary,
                isActiveAccount: true
            )
        }

        do {
            let windows = try await Self.fetchWindows(
                executablePath: executablePath,
                configDirectory: nil,
                runner: runner,
                timeout: timeoutSeconds
            )
            let result = snapshot(windows: windows, status: .ok)
            cache.store(result, forKey: cacheKey, at: now)
            return [result]
        } catch {
            if !(error is ClaudeCLIUsageError),
               let last = cache.snapshot(forKey: cacheKey, maxAge: CLIUsageCache.staleLimit, now: now) {
                return [last]
            }
            return [snapshot(windows: [], status: .error(error.localizedDescription))]
        }
    }

    /// Runs `/usage` without loading the user's hooks, MCP servers, or saving a session transcript.
    static func fetchWindows(
        executablePath: String,
        configDirectory: String?,
        runner: ProcessRunning,
        timeout: TimeInterval
    ) async throws -> [RateWindow] {
        var environment = ProcessRunner.defaultEnvironment()
        // Session markers leak in when AIStatsBar itself was started from a Claude Code shell.
        for key in environment.keys where key == "CLAUDECODE"
            || (key.hasPrefix("CLAUDE_CODE_") && key != "CLAUDE_CODE_OAUTH_TOKEN") {
            environment.removeValue(forKey: key)
        }
        environment["CLAUDE_CONFIG_DIR"] = configDirectory

        let output = try await runner.run(
            executablePath: executablePath,
            arguments: [
                "-p", "/usage",
                "--output-format", "json",
                "--no-session-persistence",
                "--strict-mcp-config",
                "--setting-sources", ""
            ],
            environment: environment,
            timeout: timeout
        )
        guard !output.stdout.isEmpty else {
            throw ProcessRunnerError.nonZeroExit(
                command: "claude",
                exitCode: output.exitCode,
                stderr: output.utf8Stderr
            )
        }
        return try ClaudeCLIUsageParser.parseWindows(data: output.stdout)
    }
}
