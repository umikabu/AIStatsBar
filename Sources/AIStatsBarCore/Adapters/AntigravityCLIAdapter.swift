import Foundation

/// Errors emitted when decoding or executing the official `agy` CLI.
public enum AntigravityCLIAdapterError: Error, LocalizedError, Equatable, Sendable {
    case invalidPayload(String)
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPayload(let reason):
            return "Failed to decode Antigravity CLI output: \(reason)"
        case .commandFailed(let reason):
            return "Antigravity CLI command failed: \(reason)"
        }
    }
}

/// Fetches Antigravity quota pools (Gemini 1p + Claude/GPT 3p) via the official `agy` CLI.
/// When `agy` is not installed, `fetchSnapshots()` returns `[]` cleanly so `CodexBarCLIAdapter`
/// remains active without noise.
public struct AntigravityCLIAdapter: UsageProviderAdapter {
    public let adapterName = "Antigravity CLI (agy)"

    private let executablePathOverride: String?
    private let arguments: [String]
    private let runner: ProcessRunning
    private let timeoutSeconds: TimeInterval
    private let environmentProvider: @Sendable () -> [String: String]

    public init(
        executablePath: String? = nil,
        arguments: [String] = ["usage", "--json"],
        runner: ProcessRunning = ProcessRunner(),
        timeoutSeconds: TimeInterval = 25,
        environmentProvider: @escaping @Sendable () -> [String: String] = { ProcessRunner.defaultEnvironment() }
    ) {
        self.executablePathOverride = executablePath
        self.arguments = arguments
        self.runner = runner
        self.timeoutSeconds = timeoutSeconds
        self.environmentProvider = environmentProvider
    }

    public static func resolveExecutablePath(
        environment: [String: String] = ProcessRunner.defaultEnvironment()
    ) -> String? {
        let home = NSHomeDirectory()
        return ProcessRunner.resolveExecutable(
            named: "agy",
            preferredPaths: [
                "\(home)/.local/bin/agy",
                "\(home)/.antigravity/bin/agy",
                "/opt/homebrew/bin/agy",
                "/usr/local/bin/agy"
            ],
            environment: environment
        )
    }

    public var isInstalled: Bool {
        (executablePathOverride.flatMap { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil })
            ?? Self.resolveExecutablePath() != nil
    }

    public func fetchSnapshots() async throws -> [ProviderQuotaSnapshot] {
        guard let executablePath = executablePathOverride ?? Self.resolveExecutablePath() else {
            return []
        }

        var baseEnvironment = environmentProvider()
        // Prevent background polling from triggering CLI auto-updates or session lock contention.
        baseEnvironment["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        let hasInheritedProxy = ProcessRunner.hasProxyEnvironment(baseEnvironment)

        var lastOutput: ProcessOutput?
        var lastParsedSnapshots: [ProviderQuotaSnapshot]?
        var lastError: Error?

        for attempt in 0..<2 {
            if attempt > 0 {
                try? await Task.sleep(nanoseconds: 400_000_000)
            }

            // Retry directly without proxy/CA overrides if an inherited proxy failed or blocked OAuth refresh.
            let attemptEnvironment = (attempt == 1 && hasInheritedProxy)
                ? ProcessRunner.removingProxyEnvironment(from: baseEnvironment)
                : baseEnvironment

            do {
                var output = try await runner.run(
                    executablePath: executablePath,
                    arguments: arguments,
                    environment: attemptEnvironment,
                    timeout: timeoutSeconds
                )

                if output.exitCode != 0 && arguments == ["usage", "--json"] {
                    let combined = (output.utf8Stderr + "\n" + output.utf8Stdout).lowercased()
                    if combined.contains("unknown") || combined.contains("flag") || combined.contains("subcommand") {
                        output = try await runner.run(
                            executablePath: executablePath,
                            arguments: ["-p", "/usage", "--output-format", "json"],
                            environment: attemptEnvironment,
                            timeout: timeoutSeconds
                        )
                    }
                }

                lastOutput = output
                if !output.stdout.isEmpty, let parsed = try? AntigravityUsageParser.parse(data: output.stdout) {
                    if attempt == 0 && hasInheritedProxy && !parsed.isEmpty && parsed.allSatisfy(\.status.isError) {
                        lastParsedSnapshots = parsed
                        continue
                    }
                    return parsed
                }
                if output.exitCode == 0 {
                    return try AntigravityUsageParser.parse(data: output.stdout)
                }
            } catch {
                lastError = error
            }
        }

        if let lastParsedSnapshots {
            return lastParsedSnapshots
        }

        if let output = lastOutput {
            if !output.stdout.isEmpty, let parsed = try? AntigravityUsageParser.parse(data: output.stdout) {
                return parsed
            }
            let stderrSummary = output.utf8Stderr
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = stderrSummary.isEmpty
                ? "Antigravity CLI (agy) failed (exit \(output.exitCode)) or requires sign-in."
                : "Antigravity CLI (agy) failed: \(stderrSummary)"
            return [
                ProviderQuotaSnapshot(
                    providerID: .antigravity,
                    source: "agy-cli",
                    status: .error(detail)
                )
            ]
        }

        if let lastError {
            throw lastError
        }
        return []
    }
}

/// Pure parser for official `agy usage --json` and `agy -p "/usage" --output-format json` payloads.
public enum AntigravityUsageParser {
    private struct EnvelopeDTO: Decodable {
        let status: String?
        let response: String?
        let error: String?
        let command: CommandDTO?
    }

    private struct CommandDTO: Decodable {
        let name: String?
        let data: UsageDataDTO?
    }

    private struct UsageDataDTO: Decodable {
        let description: String?
        let groups: [GroupDTO]?
    }

    private struct GroupDTO: Decodable {
        let id: String?
        let name: String
        let description: String?
        let buckets: [BucketDTO]?
    }

    private struct BucketDTO: Decodable {
        let id: String?
        let name: String
        let description: String?
        let window: String?
        let remainingFraction: Double?
        let resetTime: String?

        enum CodingKeys: String, CodingKey {
            case id
            case name
            case description
            case window
            case remainingFraction = "remaining_fraction"
            case resetTime = "reset_time"
        }
    }

    private enum PoolFamily: Int {
        case gemini = 0
        case thirdParty = 1
        case other = 2
    }

    private struct ParsedWindow {
        let family: PoolFamily
        let sortBucketRank: Int
        let window: RateWindow
    }

    public static func parse(data: Data) throws -> [ProviderQuotaSnapshot] {
        guard !data.isEmpty else {
            throw AntigravityCLIAdapterError.invalidPayload("Output was empty.")
        }

        let jsonData = extractJSONPayload(from: data)
        let decoder = JSONDecoder()

        if let envelope = try? decoder.decode(EnvelopeDTO.self, from: jsonData) {
            if let groups = envelope.command?.data?.groups, !groups.isEmpty {
                return [buildSnapshot(from: groups)]
            }
            if let direct = try? decoder.decode(UsageDataDTO.self, from: jsonData),
               let groups = direct.groups, !groups.isEmpty {
                return [buildSnapshot(from: groups)]
            }
            if let responseText = envelope.response,
               let fallbackSnapshot = parseTSVResponse(responseText) {
                return [fallbackSnapshot]
            }
            if let status = envelope.status?.uppercased(), status != "SUCCESS" {
                let message = envelope.error?.trimmingCharacters(in: .whitespacesAndNewlines)
                return [
                    ProviderQuotaSnapshot(
                        providerID: .antigravity,
                        source: "agy-cli",
                        status: .error(message?.isEmpty == false ? message! : "agy reported status: \(status)")
                    )
                ]
            }
            throw AntigravityCLIAdapterError.invalidPayload("No quota groups found in agy JSON output.")
        }

        if let direct = try? decoder.decode(UsageDataDTO.self, from: jsonData),
           let groups = direct.groups, !groups.isEmpty {
            return [buildSnapshot(from: groups)]
        }

        throw AntigravityCLIAdapterError.invalidPayload("Unrecognized agy JSON payload.")
    }

    private static func extractJSONPayload(from data: Data) -> Data {
        guard let firstBrace = data.firstIndex(of: 0x7B),
              let lastBrace = data.lastIndex(of: 0x7D),
              firstBrace <= lastBrace else {
            return data
        }
        return data[firstBrace...lastBrace]
    }

    private static func buildSnapshot(from groups: [GroupDTO]) -> ProviderQuotaSnapshot {
        var parsedWindows: [ParsedWindow] = []
        var details: [QuotaDetailRow] = []

        for (groupIndex, group) in groups.enumerated() {
            let buckets = group.buckets ?? []
            let family = classifyFamily(groupID: group.id, groupName: group.name, bucketIDs: buckets.compactMap(\.id))
            let prefix = displayPrefix(for: family, rawName: group.name)

            if let desc = cleanedGroupDescription(group.description) {
                details.append(
                    QuotaDetailRow(
                        id: "agy-group-\(groupIndex)",
                        label: group.name,
                        value: desc
                    )
                )
            }

            for (bucketIndex, bucket) in buckets.enumerated() {
                guard let remainingFraction = bucket.remainingFraction else { continue }
                let clampedFraction = max(0.0, min(1.0, remainingFraction))
                let usedPercent = max(0.0, min(100.0, (1.0 - clampedFraction) * 100.0))

                let windowSpec = classifyWindow(
                    id: bucket.id,
                    window: bucket.window,
                    name: bucket.name
                )
                let windowID = bucket.id ?? "agy-\(groupIndex)-\(bucketIndex)"
                let resetsAt = parseResetTime(bucket.resetTime)

                parsedWindows.append(
                    ParsedWindow(
                        family: family,
                        sortBucketRank: windowSpec.sortRank,
                        window: RateWindow(
                            id: windowID,
                            title: "\(prefix) \(windowSpec.label)",
                            usedPercent: usedPercent,
                            windowMinutes: windowSpec.minutes,
                            resetsAt: resetsAt,
                            resetDescription: bucket.description
                        )
                    )
                )
            }
        }

        let sortedWindows = sortParsedWindows(parsedWindows)
        let hasGemini = parsedWindows.contains { $0.family == .gemini }
        let status: SnapshotStatus
        if sortedWindows.isEmpty {
            status = .partial("No quota windows reported by agy CLI.")
        } else if !hasGemini {
            status = .partial("Gemini pool unavailable in agy output (3p pools only).")
        } else {
            status = .ok
        }

        return ProviderQuotaSnapshot(
            providerID: .antigravity,
            source: "agy-cli",
            rateWindows: sortedWindows,
            details: details,
            updatedAt: Date(),
            status: status
        )
    }

    private static func parseTSVResponse(_ response: String) -> ProviderQuotaSnapshot? {
        let lines = response
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var parsedWindows: [ParsedWindow] = []
        for (index, line) in lines.enumerated() {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard columns.count >= 3 else { continue }

            let groupName = columns[0].trimmingCharacters(in: .whitespaces)
            let bucketName = columns[1].trimmingCharacters(in: .whitespaces)
            let percentText = columns[2]
                .trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "%", with: "")
            guard let remainingPercent = Double(percentText) else { continue }

            let resetTimeString = columns.count >= 4 ? columns[3].trimmingCharacters(in: .whitespaces) : nil
            let family = classifyFamily(groupID: nil, groupName: groupName, bucketIDs: [])
            let prefix = displayPrefix(for: family, rawName: groupName)
            let windowSpec = classifyWindow(id: nil, window: nil, name: bucketName)
            let usedPercent = max(0.0, min(100.0, 100.0 - remainingPercent))

            parsedWindows.append(
                ParsedWindow(
                    family: family,
                    sortBucketRank: windowSpec.sortRank,
                    window: RateWindow(
                        id: "agy-tsv-\(index)",
                        title: "\(prefix) \(windowSpec.label)",
                        usedPercent: usedPercent,
                        windowMinutes: windowSpec.minutes,
                        resetsAt: parseResetTime(resetTimeString)
                    )
                )
            )
        }

        guard !parsedWindows.isEmpty else { return nil }
        let sortedWindows = sortParsedWindows(parsedWindows)
        let hasGemini = parsedWindows.contains { $0.family == .gemini }

        return ProviderQuotaSnapshot(
            providerID: .antigravity,
            source: "agy-cli",
            rateWindows: sortedWindows,
            updatedAt: Date(),
            status: hasGemini ? .ok : .partial("Gemini pool unavailable in agy output (3p pools only).")
        )
    }

    private static func sortParsedWindows(_ items: [ParsedWindow]) -> [RateWindow] {
        items.sorted { lhs, rhs in
            if lhs.family.rawValue != rhs.family.rawValue {
                return lhs.family.rawValue < rhs.family.rawValue
            }
            if lhs.sortBucketRank != rhs.sortBucketRank {
                return lhs.sortBucketRank < rhs.sortBucketRank
            }
            return lhs.window.title < rhs.window.title
        }.map(\.window)
    }

    private static func classifyFamily(
        groupID: String?,
        groupName: String,
        bucketIDs: [String]
    ) -> PoolFamily {
        let lowerID = (groupID ?? "").lowercased()
        let lowerName = groupName.lowercased()
        let lowerBuckets = bucketIDs.map { $0.lowercased() }

        if lowerID == "gemini" ||
            lowerName.contains("gemini") ||
            lowerBuckets.contains(where: { $0.hasPrefix("gemini") }) {
            return .gemini
        }
        if lowerID == "3p" ||
            lowerName.contains("claude") ||
            lowerName.contains("gpt") ||
            lowerBuckets.contains(where: { $0.hasPrefix("3p") }) {
            return .thirdParty
        }
        return .other
    }

    private static func displayPrefix(for family: PoolFamily, rawName: String) -> String {
        switch family {
        case .gemini:
            return "Gemini"
        case .thirdParty:
            return "Claude/GPT"
        case .other:
            return rawName
        }
    }

    private static func classifyWindow(
        id: String?,
        window: String?,
        name: String
    ) -> (label: String, minutes: Int?, sortRank: Int) {
        let lowerWindow = (window ?? "").lowercased()
        let lowerID = (id ?? "").lowercased()
        let lowerName = name.lowercased()

        if lowerWindow == "5h" ||
            lowerID.contains("5h") ||
            lowerName.contains("five hour") ||
            lowerName.contains("5-hour") {
            return ("5-hour", 300, 0)
        }
        if lowerWindow == "weekly" ||
            lowerID.contains("weekly") ||
            lowerName.contains("weekly") {
            return ("Weekly", 10080, 1)
        }
        return (name, nil, 2)
    }

    private static func parseResetTime(_ raw: String?) -> Date? {
        guard let date = QuotaFormatter.parseISO8601Date(raw),
              date.timeIntervalSince1970 > 1 else {
            return nil
        }
        return date
    }

    private static func cleanedGroupDescription(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let prefix = "Models within this group:"
        if trimmed.hasPrefix(prefix) {
            return trimmed.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }
}
