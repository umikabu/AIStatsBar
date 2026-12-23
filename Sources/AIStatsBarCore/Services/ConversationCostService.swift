import Foundation

/// Pure parser for `codexbar cost --provider <slug> --group-by session --format text --no-color`.
public enum CodexBarSessionTextParser {
    public static func parse(
        text: String,
        providerID: ProviderID,
        referenceDate: Date = Date()
    ) -> [ConversationCostSummary] {
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var results: [ConversationCostSummary] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]
            guard line.hasPrefix("Session "),
                  let colonRange = line.range(of: ":") else {
                index += 1
                continue
            }

            let shortID = String(line[line.index(line.startIndex, offsetBy: "Session ".count)..<colonRange.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !shortID.isEmpty else {
                index += 1
                continue
            }

            let metricsPart = String(line[colonRange.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let metricSegments = metricsPart
                .components(separatedBy: " · ")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

            let totalCostUSD = metricSegments.first.flatMap(parseCurrency)
            let totalTokens = metricSegments.count > 1 ? parseCompactTokens(metricSegments[1]) : 0
            let requestCount = metricSegments.count > 2 ? parseRequestCount(metricSegments[2]) : nil

            var primaryModel: String?
            var modelsUsed: [String] = []
            var additionalModelCount = 0
            var timestampLabel: String?
            var updatedAt: Date?

            if index + 1 < lines.count {
                let nextLine = lines[index + 1]
                if !nextLine.hasPrefix("Session "),
                   let separatorRange = nextLine.range(of: " · ", options: .backwards) {
                    let modelSegment = String(nextLine[..<separatorRange.lowerBound])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let timeSegment = String(nextLine[separatorRange.upperBound...])
                        .trimmingCharacters(in: .whitespacesAndNewlines)

                    let parsedModel = parseModelSegment(modelSegment)
                    primaryModel = parsedModel.primary
                    if let primary = parsedModel.primary {
                        modelsUsed = [primary]
                    }
                    additionalModelCount = parsedModel.additionalCount
                    timestampLabel = timeSegment.isEmpty ? nil : timeSegment
                    updatedAt = parseShortTimestamp(timeSegment, referenceDate: referenceDate)
                    index += 1
                }
            }

            let singleModelBreakdowns: [ModelCostBreakdown] = {
                guard let primaryModel, additionalModelCount == 0,
                      totalTokens > 0 || totalCostUSD != nil else {
                    return []
                }
                return [
                    ModelCostBreakdown(
                        modelName: primaryModel,
                        totalTokens: totalTokens,
                        costUSD: totalCostUSD
                    )
                ]
            }()

            results.append(
                ConversationCostSummary(
                    id: "\(providerID.rawValue):\(shortID)",
                    providerID: providerID,
                    title: "Session \(shortID)",
                    subtitle: nil,
                    projectName: nil,
                    primaryModel: primaryModel,
                    modelsUsed: modelsUsed,
                    additionalModelCount: additionalModelCount,
                    modelBreakdowns: singleModelBreakdowns,
                    totalCostUSD: totalCostUSD,
                    totalTokens: totalTokens,
                    requestCount: requestCount,
                    updatedAt: updatedAt,
                    timestampLabel: timestampLabel
                )
            )
            index += 1
        }

        return results
    }

    static func parseCurrency(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "—", trimmed != "-" else {
            return nil
        }

        var normalized = trimmed
            .replacingOccurrences(of: "<", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "€", with: "")
            .replacingOccurrences(of: "£", with: "")
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let spaceIdx = normalized.firstIndex(of: " ") {
            normalized = String(normalized[..<spaceIdx])
        }
        return Double(normalized)
    }

    static func parseCompactTokens(_ raw: String) -> Int {
        let trimmed = raw
            .lowercased()
            .replacingOccurrences(of: "tokens", with: "")
            .replacingOccurrences(of: "token", with: "")
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }

        let multiplier: Double
        let numberString: String
        if trimmed.hasSuffix("b") {
            multiplier = 1_000_000_000
            numberString = String(trimmed.dropLast())
        } else if trimmed.hasSuffix("m") {
            multiplier = 1_000_000
            numberString = String(trimmed.dropLast())
        } else if trimmed.hasSuffix("k") {
            multiplier = 1_000
            numberString = String(trimmed.dropLast())
        } else {
            multiplier = 1
            numberString = trimmed
        }

        guard let value = Double(numberString.trimmingCharacters(in: .whitespaces)), value.isFinite else {
            return 0
        }
        return max(0, Int((value * multiplier).rounded()))
    }

    private static func parseRequestCount(_ raw: String) -> Int? {
        let digits = raw
            .lowercased()
            .replacingOccurrences(of: "requests", with: "")
            .replacingOccurrences(of: "request", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Int(digits)
    }

    private static func parseModelSegment(_ raw: String) -> (primary: String?, additionalCount: Int) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, 0) }

        if let plusRange = trimmed.range(of: " +", options: .backwards) {
            let candidateSuffix = String(trimmed[plusRange.upperBound...]).lowercased()
            if candidateSuffix.contains("model") {
                let digits = candidateSuffix.prefix { $0.isNumber }
                let additional = Int(digits) ?? 0
                let primary = String(trimmed[..<plusRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                return (primary.isEmpty ? nil : primary, additional)
            }
        }
        return (trimmed, 0)
    }

    private final class LockedShortTimestampFormatter: @unchecked Sendable {
        static let shared = LockedShortTimestampFormatter()
        private let lock = NSLock()
        private let gregorian = Calendar(identifier: .gregorian)
        private let formatter: DateFormatter = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.dateFormat = "yyyy MMM d, HH:mm"
            return formatter
        }()

        func parse(_ raw: String, referenceDate: Date) -> Date? {
            lock.lock()
            let currentYear = gregorian.component(.year, from: referenceDate)
            let candidate = formatter.date(from: "\(currentYear) \(raw)")
            lock.unlock()
            guard let candidate else { return nil }
            if candidate.timeIntervalSince(referenceDate) > 2 * 24 * 3600 {
                return gregorian.date(byAdding: .year, value: -1, to: candidate) ?? candidate
            }
            return candidate
        }
    }

    private static func parseShortTimestamp(_ raw: String, referenceDate: Date) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return LockedShortTimestampFormatter.shared.parse(trimmed, referenceDate: referenceDate)
    }
}

/// Loads per-conversation cost and model summaries from CodexBar session grouping and local transcripts.
public struct ConversationCostService: Sendable {
    private let executablePathOverride: String?
    private let runner: ProcessRunning
    private let timeoutSeconds: TimeInterval
    private let claudeProjectsDirectory: URL
    private let codexSessionIndexURL: URL
    private let antigravityBrainDirectory: URL

    public init(
        executablePath: String? = nil,
        runner: ProcessRunning = ProcessRunner(),
        timeoutSeconds: TimeInterval = 25,
        claudeProjectsDirectory: URL? = nil,
        codexSessionIndexURL: URL? = nil,
        antigravityBrainDirectory: URL? = nil
    ) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.executablePathOverride = executablePath
        self.runner = runner
        self.timeoutSeconds = timeoutSeconds
        self.claudeProjectsDirectory = claudeProjectsDirectory
            ?? home.appendingPathComponent(".claude/projects", isDirectory: true)
        self.codexSessionIndexURL = codexSessionIndexURL
            ?? home.appendingPathComponent(".codex/session_index.jsonl", isDirectory: false)
        self.antigravityBrainDirectory = antigravityBrainDirectory
            ?? home.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
    }

    /// Normalizes local effort-suffixed model identifiers (e.g. `gemini-4-neon-xhigh` -> `gemini-4-neon`).
    public static func normalizeModelName(_ raw: String) -> String {
        ParametricCatalogStore.shared.activeCatalog.normalizeModelName(raw)
    }

    public static func matchesShortID(_ fullID: String, shortID: String) -> Bool {
        let trimmedShort = shortID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedShort.isEmpty else { return false }
        if fullID.caseInsensitiveCompare(trimmedShort) == .orderedSame {
            return true
        }

        let ellipsis = trimmedShort.contains("...") ? "..." : (trimmedShort.contains("…") ? "…" : nil)
        if let ellipsis, let range = trimmedShort.range(of: ellipsis) {
            let prefix = String(trimmedShort[..<range.lowerBound]).lowercased()
            let suffix = String(trimmedShort[range.upperBound...]).lowercased()
            let lowerFull = fullID.lowercased()
            return lowerFull.hasPrefix(prefix) && lowerFull.hasSuffix(suffix)
        }
        return fullID.lowercased().hasPrefix(trimmedShort.lowercased())
    }

    public func fetchConversations(
        for providerID: ProviderID,
        costSnapshot: ProviderCostSnapshot?
    ) async -> [ConversationCostSummary] {
        if providerID == .antigravity {
            return scanAntigravityConversations(costSnapshot: costSnapshot)
        }

        let slug = providerID.rawValue
        guard !slug.isEmpty,
              !slug.hasPrefix("-"),
              slug.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }) else {
            return []
        }

        let resolvedPath = executablePathOverride ?? CodexBarCLIAdapter.resolveExecutablePath()
        guard let executablePath = resolvedPath else {
            return []
        }

        var environment = ProcessRunner.defaultEnvironment()
        if AntigravityCLIAdapter.resolveExecutablePath() != nil {
            environment["ANTIGRAVITY_CLI_PATH"] = ""
        }

        do {
            let output = try await runner.run(
                executablePath: executablePath,
                arguments: [
                    "cost",
                    "--provider", slug,
                    "--group-by", "session",
                    "--format", "text",
                    "--no-color"
                ],
                environment: environment,
                timeout: timeoutSeconds
            )

            guard !output.utf8Stdout.isEmpty else {
                return []
            }

            let parsed = CodexBarSessionTextParser.parse(
                text: output.utf8Stdout,
                providerID: providerID
            )

            switch providerID {
            case .claude:
                return enrichClaudeConversations(parsed)
            case .codex:
                return enrichCodexConversations(parsed)
            default:
                return parsed
            }
        } catch {
            return []
        }
    }

    // MARK: - Local Enrichers & Scanners

    private struct ClaudeHeadDTO: Decodable {
        let cwd: String?
    }

    private struct CodexIndexDTO: Decodable {
        let id: String
        let threadName: String?

        enum CodingKeys: String, CodingKey {
            case id
            case threadName = "thread_name"
        }
    }

    private struct AntigravityLineDTO: Decodable {
        let type: String?
        let model: String?
        let inputTokens: Int?
        let cacheReadTokens: Int?
        let outputTokens: Int?
        let content: String?
        let createdAt: String?

        enum CodingKeys: String, CodingKey {
            case type
            case model
            case inputTokens = "input_tokens"
            case cacheReadTokens = "cache_read_tokens"
            case outputTokens = "output_tokens"
            case content
            case createdAt = "created_at"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.type = try container.decodeIfPresent(String.self, forKey: .type)
            self.model = try container.decodeIfPresent(String.self, forKey: .model)
            self.inputTokens = try container.decodeIfPresent(Int.self, forKey: .inputTokens)
            self.cacheReadTokens = try container.decodeIfPresent(Int.self, forKey: .cacheReadTokens)
            self.outputTokens = try container.decodeIfPresent(Int.self, forKey: .outputTokens)
            self.content = try? container.decodeIfPresent(String.self, forKey: .content)
            self.createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt)
        }
    }

    func enrichClaudeConversations(_ conversations: [ConversationCostSummary]) -> [ConversationCostSummary] {
        guard !conversations.isEmpty else { return [] }
        let fileManager = FileManager.default
        guard let projectDirs = try? fileManager.contentsOfDirectory(
            at: claudeProjectsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return conversations
        }

        var sessionFiles: [(uuid: String, url: URL, dirName: String)] = []
        for dirURL in projectDirs {
            guard let files = try? fileManager.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            let dirName = dirURL.lastPathComponent
            for fileURL in files where fileURL.pathExtension.lowercased() == "jsonl" {
                let uuid = fileURL.deletingPathExtension().lastPathComponent
                sessionFiles.append((uuid, fileURL, dirName))
            }
        }

        guard !sessionFiles.isEmpty else { return conversations }

        var projectCache: [URL: String] = [:]
        return conversations.map { summary in
            let shortID = summary.title.hasPrefix("Session ")
                ? String(summary.title.dropFirst("Session ".count))
                : summary.title

            guard let match = sessionFiles.first(where: { Self.matchesShortID($0.uuid, shortID: shortID) }) else {
                return summary
            }

            let projectName: String
            if let cached = projectCache[match.url] {
                projectName = cached
            } else {
                let resolved = Self.extractClaudeProjectName(from: match.url) ?? match.dirName
                projectCache[match.url] = resolved
                projectName = resolved
            }

            return ConversationCostSummary(
                id: summary.id,
                providerID: summary.providerID,
                title: summary.title,
                subtitle: projectName,
                projectName: projectName,
                primaryModel: summary.primaryModel,
                modelsUsed: summary.modelsUsed,
                additionalModelCount: summary.additionalModelCount,
                modelBreakdowns: summary.modelBreakdowns,
                totalCostUSD: summary.totalCostUSD,
                totalTokens: summary.totalTokens,
                inputTokens: summary.inputTokens,
                cacheReadTokens: summary.cacheReadTokens,
                outputTokens: summary.outputTokens,
                requestCount: summary.requestCount,
                updatedAt: summary.updatedAt,
                timestampLabel: summary.timestampLabel
            )
        }
    }

    func enrichCodexConversations(_ conversations: [ConversationCostSummary]) -> [ConversationCostSummary] {
        guard !conversations.isEmpty,
              let values = try? codexSessionIndexURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let fileSize = values.fileSize,
              fileSize > 0,
              fileSize <= 16 * 1024 * 1024,
              let data = try? Data(contentsOf: codexSessionIndexURL),
              !data.isEmpty else {
            return conversations
        }

        let decoder = JSONDecoder()
        var threads: [(id: String, name: String)] = []
        var latestIndexByID: [String: Int] = [:]

        for line in data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true) {
            guard let entry = try? decoder.decode(CodexIndexDTO.self, from: Data(line)),
                  let name = entry.threadName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty else {
                continue
            }
            if let existingIndex = latestIndexByID[entry.id] {
                threads[existingIndex] = (entry.id, name)
            } else {
                latestIndexByID[entry.id] = threads.count
                threads.append((entry.id, name))
            }
        }

        guard !threads.isEmpty else { return conversations }

        return conversations.map { summary in
            let shortID = summary.title.hasPrefix("Session ")
                ? String(summary.title.dropFirst("Session ".count))
                : summary.title

            guard let matched = threads.first(where: { Self.matchesShortID($0.id, shortID: shortID) }) else {
                return summary
            }

            return ConversationCostSummary(
                id: summary.id,
                providerID: summary.providerID,
                title: matched.name,
                subtitle: summary.title,
                projectName: summary.projectName,
                primaryModel: summary.primaryModel,
                modelsUsed: summary.modelsUsed,
                additionalModelCount: summary.additionalModelCount,
                modelBreakdowns: summary.modelBreakdowns,
                totalCostUSD: summary.totalCostUSD,
                totalTokens: summary.totalTokens,
                inputTokens: summary.inputTokens,
                cacheReadTokens: summary.cacheReadTokens,
                outputTokens: summary.outputTokens,
                requestCount: summary.requestCount,
                updatedAt: summary.updatedAt,
                timestampLabel: summary.timestampLabel
            )
        }
    }

    func scanAntigravityConversations(
        costSnapshot: ProviderCostSnapshot?,
        referenceDate: Date = Date()
    ) -> [ConversationCostSummary] {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: antigravityBrainDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var ratePerMillionByModel: [String: Double] = [:]
        if let models = costSnapshot?.aggregatedModelSummaries {
            for model in models {
                if let rate = model.costPerMillionTokensUSD {
                    ratePerMillionByModel[model.modelName.lowercased()] = rate
                }
            }
        }

        let cutoffDate = referenceDate.addingTimeInterval(-30 * 24 * 3600)
        let maxFileBytes = 32 * 1024 * 1024

        var summaries: [ConversationCostSummary] = []

        for folderURL in entries {
            let transcriptURL = folderURL
                .appendingPathComponent(".system_generated", isDirectory: true)
                .appendingPathComponent("logs", isDirectory: true)
                .appendingPathComponent("transcript.jsonl", isDirectory: false)

            guard let values = try? transcriptURL.resourceValues(
                forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
            ),
            values.isRegularFile == true,
            let modDate = values.contentModificationDate,
            modDate >= cutoffDate,
            let fileSize = values.fileSize,
            fileSize > 0,
            fileSize <= maxFileBytes else {
                continue
            }

            let sessionID = folderURL.lastPathComponent
            guard let parsed = Self.parseAntigravityTranscriptStats(url: transcriptURL) else {
                continue
            }

            let sortedModels = parsed.tokensByModel.sorted { lhs, rhs in
                if lhs.value != rhs.value {
                    return lhs.value > rhs.value
                }
                return lhs.key < rhs.key
            }
            let modelsUsed = sortedModels.map(\.key)
            let primaryModel = modelsUsed.first

            var estimatedCost = 0.0
            var hasAnyPricedModel = false
            var modelBreakdowns: [ModelCostBreakdown] = []
            let activeCatalog = ParametricCatalogStore.shared.activeCatalog
            for (modelName, tokens) in sortedModels {
                let modelCost: Double?
                if let rate = ratePerMillionByModel[modelName.lowercased()] {
                    let cost = (Double(tokens) / 1_000_000.0) * rate
                    estimatedCost += cost
                    hasAnyPricedModel = true
                    modelCost = cost
                } else if let bucket = parsed.tokenBucketsByModel[modelName],
                          let catalogCost = activeCatalog.estimateCostUSD(
                              modelName: modelName,
                              inputTokens: bucket.input,
                              cacheReadTokens: bucket.cacheRead,
                              outputTokens: bucket.output
                          ) {
                    estimatedCost += catalogCost
                    hasAnyPricedModel = true
                    modelCost = catalogCost
                } else {
                    modelCost = nil
                }
                modelBreakdowns.append(
                    ModelCostBreakdown(
                        modelName: modelName,
                        totalTokens: tokens,
                        costUSD: modelCost
                    )
                )
            }

            let updatedAt = parsed.latestDate ?? modDate
            let title = parsed.title ?? "Session \(sessionID.prefix(8))"

            summaries.append(
                ConversationCostSummary(
                    id: "antigravity:\(sessionID)",
                    providerID: .antigravity,
                    title: title,
                    subtitle: "Session \(sessionID.prefix(8))",
                    projectName: nil,
                    primaryModel: primaryModel,
                    modelsUsed: modelsUsed,
                    additionalModelCount: max(0, modelsUsed.count - 1),
                    modelBreakdowns: modelBreakdowns,
                    totalCostUSD: hasAnyPricedModel ? estimatedCost : nil,
                    totalTokens: parsed.totalTokens,
                    inputTokens: parsed.inputTokens,
                    cacheReadTokens: parsed.cacheReadTokens,
                    outputTokens: parsed.outputTokens,
                    requestCount: parsed.requestCount,
                    updatedAt: updatedAt,
                    timestampLabel: QuotaFormatter.shortTimestampLabel(from: updatedAt)
                )
            )
        }

        return summaries.sorted { lhs, rhs in
            let leftDate = lhs.updatedAt ?? .distantPast
            let rightDate = rhs.updatedAt ?? .distantPast
            if leftDate != rightDate {
                return leftDate > rightDate
            }
            return lhs.totalTokens > rhs.totalTokens
        }
    }

    private struct ModelTokenBucket {
        var input: Int = 0
        var cacheRead: Int = 0
        var output: Int = 0
    }

    private struct AntigravityTranscriptStats {
        let title: String?
        let tokensByModel: [String: Int]
        let tokenBucketsByModel: [String: ModelTokenBucket]
        let inputTokens: Int
        let cacheReadTokens: Int
        let outputTokens: Int
        let totalTokens: Int
        let requestCount: Int
        let latestDate: Date?
    }

    private static func parseAntigravityTranscriptStats(url: URL) -> AntigravityTranscriptStats? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }

        let decoder = JSONDecoder()
        let newline = UInt8(ascii: "\n")
        let plannerNeedle = Data("PLANNER_RESPONSE".utf8)
        let userInputNeedle = Data("USER_INPUT".utf8)
        let chunkSize = 128 * 1024
        let maxLineBytes = 16 * 1024 * 1024
        var buffer = Data()

        var title: String?
        var tokensByModel: [String: Int] = [:]
        var tokenBucketsByModel: [String: ModelTokenBucket] = [:]
        var inputTotal = 0
        var cacheReadTotal = 0
        var outputTotal = 0
        var totalTokens = 0
        var requestCount = 0
        var latestDate: Date?

        let processLine: (Data) -> Void = { lineData in
            guard !lineData.isEmpty else { return }
            let hasPlanner = lineData.range(of: plannerNeedle) != nil
            let needsTitle = (title == nil && lineData.range(of: userInputNeedle) != nil)
            guard hasPlanner || needsTitle,
                  let dto = try? decoder.decode(AntigravityLineDTO.self, from: lineData) else {
                return
            }

            if title == nil, dto.type == "USER_INPUT", let content = dto.content {
                title = cleanPromptTitle(content)
            }

            if dto.type == "PLANNER_RESPONSE" {
                let input = max(0, dto.inputTokens ?? 0)
                let cacheRead = max(0, dto.cacheReadTokens ?? 0)
                let output = max(0, dto.outputTokens ?? 0)
                let stepTokens = input + cacheRead + output
                guard stepTokens > 0 else { return }

                inputTotal += input
                cacheReadTotal += cacheRead
                outputTotal += output
                totalTokens += stepTokens
                requestCount += 1

                if let rawModel = dto.model, !rawModel.isEmpty {
                    let normalized = normalizeModelName(rawModel)
                    tokensByModel[normalized, default: 0] += stepTokens
                    var bucket = tokenBucketsByModel[normalized, default: ModelTokenBucket()]
                    bucket.input += input
                    bucket.cacheRead += cacheRead
                    bucket.output += output
                    tokenBucketsByModel[normalized] = bucket
                }

                if let createdAt = QuotaFormatter.parseISO8601Date(dto.createdAt) {
                    if let currentLatest = latestDate {
                        if createdAt > currentLatest {
                            latestDate = createdAt
                        }
                    } else {
                        latestDate = createdAt
                    }
                }
            }
        }

        var reachedEOF = false
        while !reachedEOF {
            autoreleasepool {
                guard let chunk = try? handle.read(upToCount: chunkSize), !chunk.isEmpty else {
                    reachedEOF = true
                    return
                }
                buffer.append(chunk)

                var searchStart = buffer.startIndex
                while let newlineIdx = buffer[searchStart...].firstIndex(of: newline) {
                    let slice = buffer[searchStart..<newlineIdx]
                    if slice.count <= maxLineBytes {
                        processLine(slice)
                    }
                    searchStart = buffer.index(after: newlineIdx)
                }
                if searchStart > buffer.startIndex {
                    buffer.removeSubrange(buffer.startIndex..<searchStart)
                }
                if buffer.isEmpty {
                    buffer = Data()
                } else if buffer.count > maxLineBytes {
                    buffer = Data()
                } else if buffer.count > 256 * 1024 {
                    buffer = Data(buffer)
                }
            }
        }

        if !buffer.isEmpty, buffer.count <= maxLineBytes {
            autoreleasepool {
                processLine(buffer)
            }
        }

        guard totalTokens > 0 else { return nil }
        return AntigravityTranscriptStats(
            title: title,
            tokensByModel: tokensByModel,
            tokenBucketsByModel: tokenBucketsByModel,
            inputTokens: inputTotal,
            cacheReadTokens: cacheReadTotal,
            outputTokens: outputTotal,
            totalTokens: totalTokens,
            requestCount: requestCount,
            latestDate: latestDate
        )
    }

    private static func extractClaudeProjectName(from url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        guard let headData = try? handle.read(upToCount: 24 * 1024), !headData.isEmpty else {
            return nil
        }

        let decoder = JSONDecoder()
        for line in headData.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true) {
            guard let dto = try? decoder.decode(ClaudeHeadDTO.self, from: Data(line)),
                  let cwd = dto.cwd?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !cwd.isEmpty else {
                continue
            }
            let component = URL(fileURLWithPath: cwd).lastPathComponent
            if !component.isEmpty && component != "/" {
                return component
            }
        }
        return nil
    }

    private static func cleanPromptTitle(_ rawContent: String) -> String? {
        guard !rawContent.contains("<CONTEXT_SUMMARY>") else {
            return nil
        }
        var stripped = ""
        stripped.reserveCapacity(rawContent.count)
        var insideTag = false
        for char in rawContent {
            if char == "<" {
                insideTag = true
                continue
            }
            if char == ">", insideTag {
                insideTag = false
                stripped.append(" ")
                continue
            }
            if !insideTag {
                stripped.append(char)
            }
        }

        let collapsed = stripped
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !collapsed.isEmpty else { return nil }
        if collapsed.count <= 56 {
            return collapsed
        }
        return String(collapsed.prefix(55)) + "…"
    }
}
