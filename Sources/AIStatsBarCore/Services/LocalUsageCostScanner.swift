import Foundation

/// Computes token and API-rate cost history from local transcripts across Claude Code,
/// Claude-routed third-party models (Z.AI, DeepSeek, Moonshot, MiniMax), Codex,
/// Antigravity, and Gemini CLI.
///
/// Transcripts can total several gigabytes, so append-only logs are parsed incrementally:
/// per-file results and byte offsets persist in a cache, and later scans read only what was appended.
public actor LocalUsageCostScanner {
    public static let shared = LocalUsageCostScanner()

    // MARK: - Cached state

    /// Token usage of one model request.
    struct UsageEvent: Codable, Equatable, Sendable {
        /// Identifies the request across repeated lines and across transcripts copied by resume or fork.
        var key: UInt64
        var timestamp: Double
        var model: String
        var input: Int
        var cacheRead: Int
        var cacheWrite5m: Int
        var cacheWrite1h: Int
        var output: Int
        var reasoning: Int

        var totalTokens: Int { input + cacheRead + cacheWrite5m + cacheWrite1h + output }

        // Short keys keep the persisted cache small.
        enum CodingKeys: String, CodingKey {
            case key = "k", timestamp = "t", model = "m", input = "i", cacheRead = "r"
            case cacheWrite5m = "w", cacheWrite1h = "h", output = "o", reasoning = "g"
        }
    }

    struct FileState: Codable, Sendable {
        var fileID: UInt64
        var offset: UInt64 = 0
        var modifiedAt: Double = 0
        var events: [UsageEvent] = []
        var sessionID: String?
        var sessionTitle: String?
        var projectPath: String?
        // Codex carries the model and cumulative totals across lines.
        var currentModel: String?
        var lastCumulativeTotal: Int?
    }

    private struct CacheEnvelope: Codable {
        static let currentVersion = 2
        var version: Int
        var claude: [String: FileState]
        var codex: [String: FileState]
        var antigravity: [String: FileState]
        var gemini: [String: FileState]
    }

    private static let claudeTranscriptProviders: Set<ProviderID> = [
        .claude, .zai, .deepseek, .moonshot, .minimax
    ]

    private let claudeProjectsDirectory: URL
    private let codexDirectories: [URL]
    private let codexSessionIndexURL: URL
    private let antigravityBrainDirectory: URL
    private let geminiTmpDirectory: URL
    private let cacheURL: URL?
    private let catalogProvider: @Sendable () -> ParametricCatalog
    private let zstdExecutablePathProvider: @Sendable () -> String?
    private var claudeFiles: [String: FileState] = [:]
    private var codexFiles: [String: FileState] = [:]
    private var antigravityFiles: [String: FileState] = [:]
    private var geminiFiles: [String: FileState] = [:]
    private var hasLoadedCache = false

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        cacheURL: URL? = LocalUsageCostScanner.defaultCacheURL,
        catalogProvider: @escaping @Sendable () -> ParametricCatalog = { ParametricCatalogStore.shared.activeCatalog },
        zstdExecutablePathProvider: @escaping @Sendable () -> String? = { ProcessRunner.resolveExecutable(named: "zstd") },
        antigravityBrainDirectory: URL? = nil,
        geminiTmpDirectory: URL? = nil
    ) {
        self.claudeProjectsDirectory = homeDirectory.appendingPathComponent(".claude/projects", isDirectory: true)
        self.codexDirectories = ["sessions", "archived_sessions"].map {
            homeDirectory.appendingPathComponent(".codex/\($0)", isDirectory: true)
        }
        self.codexSessionIndexURL = homeDirectory.appendingPathComponent(".codex/session_index.jsonl")
        self.antigravityBrainDirectory = antigravityBrainDirectory
            ?? homeDirectory.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
        self.geminiTmpDirectory = geminiTmpDirectory
            ?? homeDirectory.appendingPathComponent(".gemini/tmp", isDirectory: true)
        self.cacheURL = cacheURL
        self.catalogProvider = catalogProvider
        self.zstdExecutablePathProvider = zstdExecutablePathProvider
    }

    public static var defaultCacheURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("AIStatsBar", isDirectory: true)
            .appendingPathComponent("usage-cost.plist")
    }

    // MARK: - Public API

    public func costSnapshots(
        now: Date = Date(),
        calendar: Calendar = .current,
        additionalClaudeProjectsDirectories: [URL] = [],
        additionalCodexDirectories: [URL] = []
    ) -> [ProviderCostSnapshot] {
        let catalog = catalogProvider()
        refreshFiles(
            catalog: catalog,
            additionalClaudeProjectsDirectories: additionalClaudeProjectsDirectories,
            additionalCodexDirectories: additionalCodexDirectories
        )

        var snapshots: [ProviderCostSnapshot] = []
        let partitionedClaude = Self.partitionSessionsByProvider(
            Self.uniqueSessions(claudeFiles),
            catalog: catalog
        )
        for providerID in partitionedClaude.keys.sorted() {
            if let sessions = partitionedClaude[providerID],
               let snapshot = Self.makeSnapshot(providerID, sessions: sessions, catalog: catalog, now: now, calendar: calendar) {
                snapshots.append(snapshot)
            }
        }

        let directSources: [(ProviderID, [String: FileState])] = [
            (.codex, codexFiles),
            (.antigravity, antigravityFiles),
            (.gemini, geminiFiles)
        ]
        for (providerID, files) in directSources {
            if let snapshot = Self.makeSnapshot(
                providerID,
                sessions: Self.uniqueSessions(files),
                catalog: catalog,
                now: now,
                calendar: calendar
            ) {
                snapshots.append(snapshot)
            }
        }

        return snapshots
    }

    /// Conversations active in the last 30 days, most recent first.
    public func conversations(
        for providerID: ProviderID,
        now: Date = Date(),
        additionalClaudeProjectsDirectories: [URL] = [],
        additionalCodexDirectories: [URL] = []
    ) -> [ConversationCostSummary] {
        let isClaudeTranscript = Self.claudeTranscriptProviders.contains(providerID)
        guard isClaudeTranscript || providerID == .codex || providerID == .antigravity || providerID == .gemini else {
            return []
        }

        let catalog = catalogProvider()
        refreshFiles(
            catalog: catalog,
            additionalClaudeProjectsDirectories: additionalClaudeProjectsDirectories,
            additionalCodexDirectories: additionalCodexDirectories
        )

        let sessions: [Session]
        if isClaudeTranscript {
            let partitioned = Self.partitionSessionsByProvider(Self.uniqueSessions(claudeFiles), catalog: catalog)
            sessions = partitioned[providerID] ?? []
        } else if providerID == .codex {
            sessions = Self.uniqueSessions(codexFiles)
        } else if providerID == .antigravity {
            sessions = Self.uniqueSessions(antigravityFiles)
        } else {
            sessions = Self.uniqueSessions(geminiFiles)
        }

        let threadNames = providerID == .codex ? readCodexThreadNames() : [:]
        let cutoff = now.addingTimeInterval(-30 * 24 * 3600).timeIntervalSince1970

        return sessions.compactMap { session -> ConversationCostSummary? in
            guard let latest = session.events.map(\.timestamp).max(), latest >= cutoff else { return nil }
            let usage = Self.summarize(session.events, catalog: catalog)
            guard usage.totalTokens > 0 else { return nil }
            let updatedAt = Date(timeIntervalSince1970: latest)
            let projectName = session.projectPath.map { URL(fileURLWithPath: $0).lastPathComponent }
            let sessionTitle = "Session \(session.id.prefix(8))"
            let resolvedTitle = threadNames[session.id] ?? session.title
            let models = usage.models.map(\.modelName)
            return ConversationCostSummary(
                id: "\(providerID.rawValue):\(session.id)",
                providerID: providerID,
                title: resolvedTitle ?? sessionTitle,
                subtitle: resolvedTitle == nil ? projectName : sessionTitle,
                projectName: projectName,
                primaryModel: models.first,
                modelsUsed: models,
                additionalModelCount: max(0, models.count - 1),
                modelBreakdowns: usage.models,
                totalCostUSD: usage.costUSD,
                totalTokens: usage.totalTokens,
                inputTokens: usage.input + usage.cacheWrite,
                cacheReadTokens: usage.cacheRead,
                outputTokens: usage.output,
                requestCount: session.events.count,
                updatedAt: updatedAt,
                timestampLabel: QuotaFormatter.shortTimestampLabel(from: updatedAt)
            )
        }
        .sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
    }

    // MARK: - Provider Attribution & Aggregation

    /// Routes non-Claude models logged inside Claude Code transcripts (e.g. Z.AI GLM) to their owning provider
    /// so each provider card displays its own cost without double counting.
    static func attributedProvider(
        forClaudeTranscriptModel model: String,
        catalog: ParametricCatalog
    ) -> ProviderID {
        let normalized = catalog.normalizeModelName(model)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !normalized.isEmpty else { return .claude }
        if normalized.hasPrefix("claude") {
            return .claude
        }

        if let pricedProvider = catalog.pricing(forModel: model)?.providerID.lowercased() {
            switch pricedProvider {
            case "zai": return .zai
            case "deepseek": return .deepseek
            case "moonshot", "kimi": return .moonshot
            case "minimax": return .minimax
            case "claude", "anthropic": return .claude
            default: break
            }
        }

        if normalized.hasPrefix("glm") { return .zai }
        if normalized.hasPrefix("deepseek") { return .deepseek }
        if normalized.hasPrefix("kimi") || normalized.hasPrefix("moonshot") { return .moonshot }
        if normalized.hasPrefix("minimax") { return .minimax }
        return .claude
    }

    private struct Session {
        let id: String
        var projectPath: String?
        var title: String?
        var events: [UsageEvent]
    }

    private struct UsageSummary {
        var input = 0, cacheRead = 0, cacheWrite = 0, output = 0, reasoning = 0
        var totalTokens = 0
        var costUSD: Double?
        var models: [ModelCostBreakdown] = []
    }

    /// Merges files by session (a Claude session also owns its subagent transcripts) and counts each request once.
    private static func uniqueSessions(_ files: [String: FileState]) -> [Session] {
        var sessions: [String: Session] = [:]
        var order: [String] = []
        var seen: Set<UInt64> = []
        // The oldest file owns a request that a later resume or fork copied.
        let sorted = files.sorted {
            let left = $0.value.events.first?.timestamp ?? .infinity
            let right = $1.value.events.first?.timestamp ?? .infinity
            return left != right ? left < right : $0.key < $1.key
        }
        for (path, file) in sorted {
            let id = file.sessionID ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            if sessions[id] == nil {
                sessions[id] = Session(id: id, projectPath: file.projectPath, title: file.sessionTitle, events: [])
                order.append(id)
            } else if sessions[id]?.title == nil, let title = file.sessionTitle {
                sessions[id]?.title = title
            }
            for event in file.events where seen.insert(event.key).inserted {
                sessions[id]?.events.append(event)
            }
        }
        return order.compactMap { sessions[$0] }.filter { !$0.events.isEmpty }
    }

    private static func partitionSessionsByProvider(
        _ sessions: [Session],
        catalog: ParametricCatalog
    ) -> [ProviderID: [Session]] {
        var grouped: [ProviderID: [Session]] = [:]
        for session in sessions {
            var eventsByProvider: [ProviderID: [UsageEvent]] = [:]
            var providerOrder: [ProviderID] = []
            for event in session.events {
                let provider = attributedProvider(forClaudeTranscriptModel: event.model, catalog: catalog)
                if eventsByProvider[provider] == nil {
                    providerOrder.append(provider)
                }
                eventsByProvider[provider, default: []].append(event)
            }
            for provider in providerOrder {
                guard let events = eventsByProvider[provider], !events.isEmpty else { continue }
                grouped[provider, default: []].append(
                    Session(id: session.id, projectPath: session.projectPath, title: session.title, events: events)
                )
            }
        }
        return grouped
    }

    private static func summarize(_ events: [UsageEvent], catalog: ParametricCatalog) -> UsageSummary {
        var summary = UsageSummary()
        var byModel: [String: UsageEvent] = [:]
        for event in events {
            summary.input += event.input
            summary.cacheRead += event.cacheRead
            summary.cacheWrite += event.cacheWrite5m + event.cacheWrite1h
            summary.output += event.output
            summary.reasoning += event.reasoning
            summary.totalTokens += event.totalTokens
            if var model = byModel[event.model] {
                model.input += event.input
                model.cacheRead += event.cacheRead
                model.cacheWrite5m += event.cacheWrite5m
                model.cacheWrite1h += event.cacheWrite1h
                model.output += event.output
                byModel[event.model] = model
            } else {
                byModel[event.model] = event
            }
        }
        summary.models = byModel.values.map { usage in
            ModelCostBreakdown(
                modelName: usage.model,
                totalTokens: usage.totalTokens,
                costUSD: catalog.estimateCostUSD(
                    modelName: usage.model,
                    inputTokens: usage.input,
                    cacheReadTokens: usage.cacheRead,
                    cacheWriteTokens: usage.cacheWrite5m,
                    cacheWrite1hTokens: usage.cacheWrite1h,
                    outputTokens: usage.output
                )
            )
        }
        .sorted {
            let left = $0.costUSD ?? -1, right = $1.costUSD ?? -1
            if left != right { return left > right }
            if $0.totalTokens != $1.totalTokens { return $0.totalTokens > $1.totalTokens }
            return $0.modelName < $1.modelName
        }
        let costs = summary.models.compactMap(\.costUSD)
        summary.costUSD = costs.isEmpty ? nil : costs.reduce(0, +)
        return summary
    }

    private static func makeSnapshot(
        _ providerID: ProviderID,
        sessions: [Session],
        catalog: ParametricCatalog,
        now: Date,
        calendar: Calendar
    ) -> ProviderCostSnapshot? {
        guard !sessions.isEmpty else { return nil }

        // Every time zone offset is a multiple of 15 minutes, so a quarter-hour never spans two days.
        var dayByQuarterHour: [Int: String] = [:]
        var eventsByDay: [String: [UsageEvent]] = [:]
        for event in sessions.lazy.flatMap(\.events) {
            let quarter = Int(event.timestamp / 900)
            let day = dayByQuarterHour[quarter] ?? QuotaFormatter.isoDateString(
                from: Date(timeIntervalSince1970: Double(quarter) * 900),
                calendar: calendar
            )
            dayByQuarterHour[quarter] = day
            eventsByDay[day, default: []].append(event)
        }

        var pricedDays = 0
        var unpricedModels: Set<String> = []
        let daily = eventsByDay.keys.sorted().map { day -> DailyCostEntry in
            let usage = summarize(eventsByDay[day] ?? [], catalog: catalog)
            if usage.costUSD != nil { pricedDays += 1 }
            unpricedModels.formUnion(usage.models.filter { $0.costUSD == nil }.map(\.modelName))
            return DailyCostEntry(
                date: day,
                inputTokens: usage.input,
                outputTokens: usage.output,
                cacheReadTokens: usage.cacheRead,
                cacheCreationTokens: usage.cacheWrite,
                reasoningTokens: usage.reasoning,
                totalTokens: usage.totalTokens,
                totalCostUSD: usage.costUSD,
                modelBreakdowns: usage.models
            )
        }

        let hasKnownProject = sessions.contains { ($0.projectPath?.isEmpty == false) }
        let projects: [ProjectCostSummary] = hasKnownProject
            ? Dictionary(grouping: sessions, by: { $0.projectPath ?? "" }).map { path, group in
                let usage = summarize(group.flatMap(\.events), catalog: catalog)
                return ProjectCostSummary(
                    name: path.isEmpty ? "Unknown Project" : URL(fileURLWithPath: path).lastPathComponent,
                    path: path,
                    totalCostUSD: usage.costUSD,
                    totalTokens: usage.totalTokens,
                    modelBreakdowns: usage.models
                )
            }
            .sorted {
                let left = $0.totalCostUSD ?? -1, right = $1.totalCostUSD ?? -1
                return left != right ? left > right : $0.totalTokens > $1.totalTokens
            }
            : []

        let startOfToday = calendar.startOfDay(for: now)
        let todayKey = QuotaFormatter.isoDateString(from: startOfToday, calendar: calendar)
        let monthStart = calendar.date(byAdding: .day, value: -29, to: startOfToday) ?? startOfToday
        let monthKey = QuotaFormatter.isoDateString(from: monthStart, calendar: calendar)
        let recent = daily.filter { $0.date >= monthKey }
        let today = daily.first { $0.date == todayKey }
        func totalCost(_ entries: [DailyCostEntry]) -> Double? {
            let costs = entries.compactMap(\.totalCostUSD)
            return costs.isEmpty ? nil : costs.reduce(0, +)
        }
        let firstDay = daily.first.flatMap { QuotaFormatter.parseISODate($0.date, calendar: calendar) } ?? startOfToday
        let span = (calendar.dateComponents([.day], from: firstDay, to: startOfToday).day ?? 0) + 1

        return ProviderCostSnapshot(
            providerID: providerID,
            source: "local",
            currencyCode: "USD",
            provenance: "listPriceEstimate",
            historyDays: max(1, span),
            historyLabel: "All",
            todayCostUSD: today?.totalCostUSD ?? 0,
            todayTokens: today?.totalTokens ?? 0,
            last30DaysCostUSD: totalCost(recent),
            last30DaysTokens: recent.reduce(0) { $0 + $1.totalTokens },
            allTimeCostUSD: totalCost(daily),
            allTimeTokens: daily.reduce(0) { $0 + $1.totalTokens },
            daily: daily,
            projects: projects,
            coverage: CostCoverage(priced: pricedDays, unpriced: unpricedModels.count),
            updatedAt: now
        )
    }

    // MARK: - Scanning

    private func refreshFiles(
        catalog: ParametricCatalog,
        additionalClaudeProjectsDirectories: [URL],
        additionalCodexDirectories: [URL]
    ) {
        loadCacheIfNeeded()
        let claudeDirs = Self.deduplicatedDirectories(
            [claudeProjectsDirectory],
            additional: additionalClaudeProjectsDirectories
        )
        let codexDirs = Self.deduplicatedDirectories(
            codexDirectories,
            additional: additionalCodexDirectories
        )
        let claudeChanged = refresh(&claudeFiles, in: claudeDirs, parser: Self.parseClaudeLine) { path, state in
            state.sessionID = Self.claudeSessionID(forPath: path)
        }
        let codexChanged = refresh(&codexFiles, in: codexDirs, parser: Self.parseCodexLine) { _, _ in }
        let antigravityChanged = refreshAntigravityFiles(catalog: catalog)
        let geminiChanged = refreshGeminiFiles(catalog: catalog)
        if claudeChanged || codexChanged || antigravityChanged || geminiChanged {
            saveCache()
        }
    }

    private static func deduplicatedDirectories(_ primary: [URL], additional: [URL]) -> [URL] {
        var seen: Set<String> = []
        var result: [URL] = []
        for url in primary + additional {
            let key = url.standardizedFileURL.path
            if seen.insert(key).inserted {
                result.append(url)
            }
        }
        return result
    }

    private typealias LineParser = (UnsafeRawBufferPointer, inout FileState) -> Void

    private func refresh(
        _ files: inout [String: FileState],
        in directories: [URL],
        parser: LineParser,
        configure: (String, inout FileState) -> Void
    ) -> Bool {
        var found: Set<String> = []
        var changed = false
        lazy var zstdPath = zstdExecutablePathProvider()
        for directory in directories {
            guard let enumerator = FileManager.default.enumerator(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let url as URL in enumerator {
                // Codex compresses sessions it hasn't touched for a while to `.jsonl.zst`.
                let path = url.path
                let isCompressed = path.hasSuffix(".jsonl.zst")
                guard isCompressed || path.hasSuffix(".jsonl") else { continue }
                var info = stat()
                guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
                found.insert(path)
                let modifiedAt = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
                let size = UInt64(max(0, info.st_size))
                var state = files[path] ?? FileState(fileID: info.st_ino)
                if files[path] != nil, state.modifiedAt == modifiedAt, state.fileID == info.st_ino { continue }
                // A replaced or shortened file was rewritten rather than appended to.
                if isCompressed || state.fileID != info.st_ino || size < state.offset {
                    state = FileState(fileID: info.st_ino)
                }
                configure(path, &state)
                if isCompressed {
                    guard let zstdPath, Self.readCompressedLines(path: path, zstdPath: zstdPath, state: &state, parser: parser) else { continue }
                } else {
                    guard Self.readAppendedLines(path: path, state: &state, parser: parser) else { continue }
                }
                state.modifiedAt = modifiedAt
                files[path] = state
                changed = true
            }
        }
        // Usage stays part of the history only while its transcript exists, as before.
        for path in files.keys where !found.contains(path) {
            files.removeValue(forKey: path)
            changed = true
        }
        return changed
    }

    private func refreshAntigravityFiles(catalog: ParametricCatalog) -> Bool {
        // `.system_generated` is a dot-directory, so avoid recursive enumerators with `.skipsHiddenFiles`.
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: antigravityBrainDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []

        var found: Set<String> = []
        var changed = false

        for folderURL in folders {
            let transcriptURL = folderURL
                .appendingPathComponent(".system_generated", isDirectory: true)
                .appendingPathComponent("logs", isDirectory: true)
                .appendingPathComponent("transcript.jsonl", isDirectory: false)
            let path = transcriptURL.path
            var info = stat()
            guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
            found.insert(path)

            let modifiedAt = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
            let size = UInt64(max(0, info.st_size))
            var state = antigravityFiles[path] ?? FileState(fileID: info.st_ino)
            if antigravityFiles[path] != nil, state.modifiedAt == modifiedAt, state.fileID == info.st_ino { continue }
            if state.fileID != info.st_ino || size < state.offset {
                state = FileState(fileID: info.st_ino)
            }
            state.sessionID = folderURL.lastPathComponent
            let ok = Self.readAppendedLines(path: path, state: &state) { line, fileState in
                Self.parseAntigravityLine(line, into: &fileState, catalog: catalog)
            }
            guard ok else { continue }
            state.modifiedAt = modifiedAt
            antigravityFiles[path] = state
            changed = true
        }

        for path in antigravityFiles.keys where !found.contains(path) {
            antigravityFiles.removeValue(forKey: path)
            changed = true
        }
        return changed
    }

    private func refreshGeminiFiles(catalog: ParametricCatalog) -> Bool {
        let projectDirs = (try? FileManager.default.contentsOfDirectory(
            at: geminiTmpDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []

        var found: Set<String> = []
        var changed = false

        for projectDir in projectDirs {
            let chatsDir = projectDir.appendingPathComponent("chats", isDirectory: true)
            let chatFiles = (try? FileManager.default.contentsOfDirectory(
                at: chatsDir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []

            for fileURL in chatFiles {
                let name = fileURL.lastPathComponent
                guard name.hasPrefix("session-"), name.hasSuffix(".json") else { continue }
                let path = fileURL.path
                var info = stat()
                guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
                found.insert(path)

                let modifiedAt = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
                if let cached = geminiFiles[path], cached.modifiedAt == modifiedAt, cached.fileID == info.st_ino {
                    continue
                }
                guard let data = try? Data(contentsOf: fileURL),
                      let parsedState = Self.parseGeminiSessionFile(
                        data: data,
                        fallbackSessionID: fileURL.deletingPathExtension().lastPathComponent,
                        fileID: info.st_ino,
                        modifiedAt: modifiedAt,
                        catalog: catalog
                      ) else {
                    continue
                }
                geminiFiles[path] = parsedState
                changed = true
            }
        }

        for path in geminiFiles.keys where !found.contains(path) {
            geminiFiles.removeValue(forKey: path)
            changed = true
        }
        return changed
    }

    private static func readAppendedLines(path: String, state: inout FileState, parser: LineParser) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: state.offset)) != nil else { return false }
        readLines(from: handle, state: &state, parser: parser)
        return true
    }

    /// macOS has no zstd decoder an app can link, so this relies on an installed `zstd` tool.
    private static func readCompressedLines(path: String, zstdPath: String, state: inout FileState, parser: LineParser) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: zstdPath)
        process.arguments = ["-dcq", "--", path]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        guard (try? process.run()) != nil else { return false }
        readLines(from: output.fileHandleForReading, state: &state, parser: parser)
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    private static func readLines(from handle: FileHandle, state: inout FileState, parser: LineParser) {
        let newline = Int32(UInt8(ascii: "\n"))
        var pending = Data()
        while true {
            let reachedEnd: Bool = autoreleasepool {
                guard let chunk = try? handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty else { return true }
                let searchFrom = pending.count
                pending.append(chunk)
                let consumed = pending.withUnsafeBytes { buffer -> Int in
                    guard let base = buffer.baseAddress else { return 0 }
                    var lineStart = 0
                    var cursor = searchFrom
                    while cursor < buffer.count,
                          let hit = memchr(base + cursor, newline, buffer.count - cursor) {
                        let end = UnsafeRawPointer(hit) - base
                        if end > lineStart {
                            autoreleasepool {
                                parser(UnsafeRawBufferPointer(rebasing: buffer[lineStart..<end]), &state)
                            }
                        }
                        lineStart = end + 1
                        cursor = lineStart
                    }
                    return lineStart
                }
                // Bytes after the last newline are a line still being written; the next scan re-reads them.
                state.offset += UInt64(consumed)
                pending = Data(pending.dropFirst(consumed))
                return false
            }
            if reachedEnd { return }
        }
    }

    private static func contains(_ line: UnsafeRawBufferPointer, _ needle: StaticString) -> Bool {
        guard let base = line.baseAddress else { return false }
        return memmem(base, line.count, needle.utf8Start, needle.utf8CodeUnitCount) != nil
    }

    private static func decode<T: Decodable>(_ type: T.Type, from line: UnsafeRawBufferPointer) -> T? {
        guard let base = line.baseAddress else { return nil }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        return try? JSONDecoder().decode(type, from: data)
    }

    /// FNV-1a. Swift's `Hasher` is seeded per launch, so its values can't be persisted.
    private static func stableHash(_ text: String) -> UInt64 {
        text.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01b3 }
    }

    // MARK: - Claude transcripts

    private struct ClaudeLineDTO: Decodable {
        struct MessageDTO: Decodable {
            let id: String?
            let model: String?
            let usage: UsageDTO?
        }
        struct UsageDTO: Decodable {
            struct CacheCreationDTO: Decodable {
                let ephemeral_1h_input_tokens: Int?
            }
            let input_tokens: Int?
            let cache_creation_input_tokens: Int?
            let cache_read_input_tokens: Int?
            let output_tokens: Int?
            let cache_creation: CacheCreationDTO?
        }
        let type: String?
        let timestamp: String?
        let cwd: String?
        let requestId: String?
        let message: MessageDTO?
    }

    /// `<project>/<session>.jsonl` or `<project>/<session>/subagents/agent-*.jsonl`.
    private static func claudeSessionID(forPath path: String) -> String {
        let parts = path.split(separator: "/")
        if let index = parts.lastIndex(of: "subagents"), index > 0 {
            return String(parts[index - 1])
        }
        return URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    private static func parseClaudeLine(_ line: UnsafeRawBufferPointer, into state: inout FileState) {
        guard contains(line, "\"usage\""), contains(line, "\"assistant\""),
              let dto = decode(ClaudeLineDTO.self, from: line),
              dto.type == "assistant",
              let message = dto.message, let usage = message.usage,
              let model = message.model, model != "<synthetic>",
              let date = QuotaFormatter.parseISO8601Date(dto.timestamp) else {
            return
        }
        if state.projectPath == nil { state.projectPath = dto.cwd }

        let cacheWrite = max(0, usage.cache_creation_input_tokens ?? 0)
        let cacheWrite1h = min(cacheWrite, max(0, usage.cache_creation?.ephemeral_1h_input_tokens ?? 0))
        let identity = message.id.map { "\($0):\(dto.requestId ?? "")" } ?? "\(date.timeIntervalSince1970):\(model)"
        let event = UsageEvent(
            key: stableHash(identity),
            timestamp: date.timeIntervalSince1970,
            model: canonicalModelName(model),
            input: max(0, usage.input_tokens ?? 0),
            cacheRead: max(0, usage.cache_read_input_tokens ?? 0),
            cacheWrite5m: cacheWrite - cacheWrite1h,
            cacheWrite1h: cacheWrite1h,
            output: max(0, usage.output_tokens ?? 0),
            reasoning: 0
        )
        // Claude Code writes one line per content block, repeating the usage; the last line is final.
        if let index = state.events.suffix(64).lastIndex(where: { $0.key == event.key }) {
            let firstTimestamp = state.events[index].timestamp
            state.events[index] = event
            state.events[index].timestamp = firstTimestamp
        } else if event.totalTokens > 0 {
            state.events.append(event)
        }
    }

    /// Drops release dates and context suffixes: `claude-haiku-4-5-20251001` and `claude-opus-5-6[1m]`.
    static func canonicalModelName(_ raw: String) -> String {
        var name = raw
        if let bracket = name.firstIndex(of: "[") { name = String(name[..<bracket]) }
        let suffix = name.suffix(9)
        if suffix.count == 9, suffix.first == "-", suffix.dropFirst().allSatisfy(\.isNumber) {
            name = String(name.dropLast(9))
        }
        return name
    }

    // MARK: - Codex transcripts

    private struct CodexLineDTO: Decodable {
        struct PayloadDTO: Decodable {
            let type: String?
            let id: String?
            let cwd: String?
            let model: String?
            let info: InfoDTO?
        }
        struct InfoDTO: Decodable {
            let total_token_usage: TokensDTO?
            let last_token_usage: TokensDTO?
        }
        struct TokensDTO: Decodable {
            let input_tokens: Int?
            let cached_input_tokens: Int?
            let output_tokens: Int?
            let reasoning_output_tokens: Int?
            let total_tokens: Int?
        }
        let type: String?
        let timestamp: String?
        let payload: PayloadDTO?
    }

    private static func parseCodexLine(_ line: UnsafeRawBufferPointer, into state: inout FileState) {
        guard contains(line, "\"token_count\"") || contains(line, "\"turn_context\"") || contains(line, "\"session_meta\""),
              let dto = decode(CodexLineDTO.self, from: line), let payload = dto.payload else {
            return
        }
        switch dto.type {
        case "session_meta":
            // A fork repeats its parent's metadata after its own.
            if state.sessionID == nil { state.sessionID = payload.id }
            if state.projectPath == nil { state.projectPath = payload.cwd }
        case "turn_context":
            if let model = payload.model { state.currentModel = canonicalModelName(model) }
        case "event_msg" where payload.type == "token_count":
            guard let last = payload.info?.last_token_usage,
                  let date = QuotaFormatter.parseISO8601Date(dto.timestamp) else { return }
            // Codex re-emits the same totals when only the rate limits changed.
            let cumulative = payload.info?.total_token_usage?.total_tokens
            if let cumulative, cumulative == state.lastCumulativeTotal { return }
            state.lastCumulativeTotal = cumulative

            let input = max(0, last.input_tokens ?? 0)
            let cached = min(input, max(0, last.cached_input_tokens ?? 0))
            let model = state.currentModel ?? "unknown"
            let event = UsageEvent(
                // A fork replays its parent's usage under new timestamps, so only the counts identify a request.
                key: stableHash(
                    "\(cumulative.map(String.init) ?? dto.timestamp ?? ""):\(input):\(cached):"
                        + "\(last.output_tokens ?? 0):\(last.reasoning_output_tokens ?? 0)"
                ),
                timestamp: date.timeIntervalSince1970,
                model: model,
                input: input - cached,
                cacheRead: cached,
                cacheWrite5m: 0,
                cacheWrite1h: 0,
                output: max(0, last.output_tokens ?? 0),
                reasoning: max(0, last.reasoning_output_tokens ?? 0)
            )
            if event.totalTokens > 0 { state.events.append(event) }
        default:
            break
        }
    }

    private struct CodexIndexDTO: Decodable {
        let id: String
        let thread_name: String?
    }

    private func readCodexThreadNames() -> [String: String] {
        guard let data = try? Data(contentsOf: codexSessionIndexURL) else { return [:] }
        var names: [String: String] = [:]
        for line in data.split(separator: UInt8(ascii: "\n")) {
            if let entry = try? JSONDecoder().decode(CodexIndexDTO.self, from: Data(line)),
               let name = entry.thread_name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                names[entry.id] = name
            }
        }
        return names
    }

    // MARK: - Antigravity transcripts

    private struct AntigravityLineDTO: Decodable {
        let type: String?
        let model: String?
        let inputTokens: Int?
        let cacheReadTokens: Int?
        let outputTokens: Int?
        let content: String?
        let createdAt: String?
        let stepIndex: Int?

        enum CodingKeys: String, CodingKey {
            case type
            case model
            case inputTokens = "input_tokens"
            case cacheReadTokens = "cache_read_tokens"
            case outputTokens = "output_tokens"
            case content
            case createdAt = "created_at"
            case stepIndex = "step_index"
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
            self.stepIndex = try container.decodeIfPresent(Int.self, forKey: .stepIndex)
        }
    }

    private static func parseAntigravityLine(
        _ line: UnsafeRawBufferPointer,
        into state: inout FileState,
        catalog: ParametricCatalog
    ) {
        let hasPlanner = contains(line, "\"PLANNER_RESPONSE\"")
        let needsTitle = state.sessionTitle == nil && contains(line, "\"USER_INPUT\"")
        guard hasPlanner || needsTitle,
              let dto = decode(AntigravityLineDTO.self, from: line) else {
            return
        }

        if state.sessionTitle == nil, dto.type == "USER_INPUT", let content = dto.content {
            state.sessionTitle = ConversationCostService.cleanPromptTitle(content)
        }

        guard dto.type == "PLANNER_RESPONSE",
              let rawModel = dto.model?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawModel.isEmpty,
              let date = QuotaFormatter.parseISO8601Date(dto.createdAt) else {
            return
        }

        let input = max(0, dto.inputTokens ?? 0)
        let cacheRead = max(0, dto.cacheReadTokens ?? 0)
        let output = max(0, dto.outputTokens ?? 0)
        guard input + cacheRead + output > 0 else { return }

        let normalizedModel = catalog.normalizeModelName(rawModel)
        let sessionKey = state.sessionID ?? "antigravity"
        let stepToken = dto.stepIndex.map(String.init) ?? "idx-\(state.events.count)"
        let event = UsageEvent(
            key: stableHash("\(sessionKey):\(stepToken):\(date.timeIntervalSince1970):\(normalizedModel):\(input):\(cacheRead):\(output)"),
            timestamp: date.timeIntervalSince1970,
            model: normalizedModel,
            input: input,
            cacheRead: cacheRead,
            cacheWrite5m: 0,
            cacheWrite1h: 0,
            output: output,
            reasoning: 0
        )
        state.events.append(event)
    }

    // MARK: - Gemini CLI transcripts

    private struct GeminiCLISessionDTO: Decodable {
        struct MessageDTO: Decodable {
            struct TokensDTO: Decodable {
                let input: Int?
                let cached: Int?
                let output: Int?
                let total: Int?
            }

            let type: String?
            let model: String?
            let content: String?
            let timestamp: String?
            let tokens: TokensDTO?

            enum CodingKeys: String, CodingKey {
                case type, model, content, timestamp, tokens
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.type = try container.decodeIfPresent(String.self, forKey: .type)
                self.model = try container.decodeIfPresent(String.self, forKey: .model)
                self.content = try? container.decodeIfPresent(String.self, forKey: .content)
                self.timestamp = try container.decodeIfPresent(String.self, forKey: .timestamp)
                self.tokens = try container.decodeIfPresent(TokensDTO.self, forKey: .tokens)
            }
        }

        let sessionId: String?
        let lastUpdated: String?
        let startTime: String?
        let messages: [MessageDTO]?
    }

    private static func parseGeminiSessionFile(
        data: Data,
        fallbackSessionID: String,
        fileID: UInt64,
        modifiedAt: Double,
        catalog: ParametricCatalog
    ) -> FileState? {
        guard !data.isEmpty,
              let dto = try? JSONDecoder().decode(GeminiCLISessionDTO.self, from: data) else {
            return nil
        }

        let rawSessionID = dto.sessionId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let sessionID = (rawSessionID?.isEmpty == false ? rawSessionID! : fallbackSessionID)
        let fallbackTimestamp = QuotaFormatter.parseISO8601Date(dto.lastUpdated)
            ?? QuotaFormatter.parseISO8601Date(dto.startTime)

        var state = FileState(fileID: fileID, modifiedAt: modifiedAt, sessionID: sessionID)

        for (index, message) in (dto.messages ?? []).enumerated() {
            if state.sessionTitle == nil,
               message.type?.lowercased() == "user",
               let text = message.content?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                state.sessionTitle = ConversationCostService.cleanPromptTitle(text)
            }

            guard let tokens = message.tokens else { continue }
            let rawInput = max(0, tokens.input ?? 0)
            let cached = min(rawInput, max(0, tokens.cached ?? 0))
            let uncachedInput = rawInput - cached
            let output = max(0, tokens.output ?? 0)
            let fallbackTotal = max(0, tokens.total ?? 0)
            let effectiveInput = (uncachedInput + cached + output > 0) ? uncachedInput : fallbackTotal
            guard effectiveInput + cached + output > 0 else { continue }

            let rawModel = message.model?.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedModel = (rawModel?.isEmpty == false)
                ? catalog.normalizeModelName(rawModel!)
                : "gemini-2-5-flash"
            let eventTimestamp = (QuotaFormatter.parseISO8601Date(message.timestamp) ?? fallbackTimestamp)?
                .timeIntervalSince1970 ?? modifiedAt

            let event = UsageEvent(
                key: stableHash("gemini:\(sessionID):\(index):\(eventTimestamp):\(normalizedModel):\(effectiveInput):\(cached):\(output)"),
                timestamp: eventTimestamp,
                model: normalizedModel,
                input: effectiveInput,
                cacheRead: cached,
                cacheWrite5m: 0,
                cacheWrite1h: 0,
                output: output,
                reasoning: 0
            )
            state.events.append(event)
        }

        return state.events.isEmpty ? nil : state
    }

    // MARK: - Cache persistence

    private func loadCacheIfNeeded() {
        guard !hasLoadedCache else { return }
        hasLoadedCache = true
        guard let cacheURL, let data = try? Data(contentsOf: cacheURL),
              let envelope = try? PropertyListDecoder().decode(CacheEnvelope.self, from: data),
              envelope.version == CacheEnvelope.currentVersion else { return }
        claudeFiles = envelope.claude
        codexFiles = envelope.codex
        antigravityFiles = envelope.antigravity
        geminiFiles = envelope.gemini
    }

    private func saveCache() {
        guard let cacheURL else { return }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let envelope = CacheEnvelope(
            version: CacheEnvelope.currentVersion,
            claude: claudeFiles,
            codex: codexFiles,
            antigravity: antigravityFiles,
            gemini: geminiFiles
        )
        guard let data = try? encoder.encode(envelope) else { return }
        try? FileManager.default.createDirectory(
            at: cacheURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: cacheURL, options: .atomic)
    }
}
