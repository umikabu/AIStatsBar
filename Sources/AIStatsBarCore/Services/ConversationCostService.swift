import Foundation

/// Loads per-conversation cost and model summaries from local transcripts.
public struct ConversationCostService: Sendable {
    private let usageScanner: LocalUsageCostScanner
    private let antigravityBrainDirectory: URL

    public init(
        usageScanner: LocalUsageCostScanner = .shared,
        antigravityBrainDirectory: URL? = nil
    ) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.usageScanner = usageScanner
        self.antigravityBrainDirectory = antigravityBrainDirectory
            ?? home.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
    }

    /// Normalizes local effort-suffixed model identifiers (e.g. `gemini-4-neon-xhigh` -> `gemini-4-neon`).
    public static func normalizeModelName(_ raw: String) -> String {
        ParametricCatalogStore.shared.activeCatalog.normalizeModelName(raw)
    }

    public func fetchConversations(
        for providerID: ProviderID,
        costSnapshot: ProviderCostSnapshot?,
        additionalClaudeProjectsDirectories: [URL] = [],
        additionalCodexDirectories: [URL] = []
    ) async -> [ConversationCostSummary] {
        if providerID == .antigravity {
            return scanAntigravityConversations(costSnapshot: costSnapshot)
        }

        return await usageScanner.conversations(
            for: providerID,
            additionalClaudeProjectsDirectories: additionalClaudeProjectsDirectories,
            additionalCodexDirectories: additionalCodexDirectories
        )
    }

    // MARK: - Antigravity Scanner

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

    static func cleanPromptTitle(_ rawContent: String) -> String? {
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
