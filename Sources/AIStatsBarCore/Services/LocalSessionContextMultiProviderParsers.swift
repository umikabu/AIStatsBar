import Foundation
import SQLite3

extension SessionContextParser {
    private struct CopilotEventDTO: Decodable {
        struct DataDTO: Decodable {
            struct ContextDTO: Decodable {
                let cwd: String?
            }

            let context: ContextDTO?
            let newModel: String?
            let currentModel: String?
            let model: String?
            let selectedModel: String?
            let systemTokens: Int?
            let conversationTokens: Int?
            let toolDefinitionsTokens: Int?
            let preCompactionTokens: Int?
            let currentTokens: Int?
            let toolCallId: String?
            let agentName: String?
            let agentDisplayName: String?
            let agentDescription: String?
        }

        let type: String?
        let timestamp: String?
        let data: DataDTO?
    }

    private struct OpenCodeMessageDTO: Decodable {
        struct TokensDTO: Decodable {
            struct CacheDTO: Decodable {
                let read: Int?
                let write: Int?
            }

            let total: Int?
            let input: Int?
            let cache: CacheDTO?
        }

        struct ModelRefDTO: Decodable {
            let modelID: String?
        }

        let role: String?
        let modelID: String?
        let model: ModelRefDTO?
        let finish: String?
        let tokens: TokensDTO?
    }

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
                case type
                case model
                case content
                case timestamp
                case tokens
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

    /// Parses a live GitHub Copilot CLI session (`events.jsonl` + optional `workspace.yaml`) including running subagents.
    public static func parseCopilotSession(
        headData: Data,
        tailData: Data,
        workspaceYAML: String? = nil,
        sessionID: String,
        updatedAt: Date,
        now: Date = Date(),
        subagentRunningWindow: TimeInterval = 10 * 60
    ) -> SessionContextSnapshot? {
        let decoder = JSONDecoder()
        let workspaceInfo = parseCopilotWorkspaceYAML(workspaceYAML)

        var cwd: String? = workspaceInfo.cwd
        var modelName: String?
        var hasValidEvent = false
        var latestTimestamp: String?

        for line in splitLines(headData) {
            guard !line.isEmpty,
                  let event = try? decoder.decode(CopilotEventDTO.self, from: line) else {
                continue
            }
            hasValidEvent = true
            if let ts = event.timestamp, !ts.isEmpty {
                latestTimestamp = ts
            }
            if cwd == nil, let foundCwd = event.data?.context?.cwd?.trimmingCharacters(in: .whitespacesAndNewlines),
               !foundCwd.isEmpty {
                cwd = foundCwd
            }
            if let model = event.data?.newModel ?? event.data?.selectedModel ?? event.data?.model,
               !model.isEmpty {
                modelName = model
            }
        }

        var sessionEnded = false
        var latestTokenCount: Int?
        var calibratedCompactThreshold: Int?
        var runningSubagents: [String: SessionContextSnapshot] = [:]
        var runningOrder: [String] = []

        for (index, line) in splitLines(tailData).enumerated() {
            guard !line.isEmpty,
                  let event = try? decoder.decode(CopilotEventDTO.self, from: line),
                  let eventType = event.type,
                  !eventType.isEmpty else {
                continue
            }
            hasValidEvent = true
            if let ts = event.timestamp, !ts.isEmpty {
                latestTimestamp = ts
            }

            if cwd == nil, let foundCwd = event.data?.context?.cwd?.trimmingCharacters(in: .whitespacesAndNewlines),
               !foundCwd.isEmpty {
                cwd = foundCwd
            }

            if let candidateModel = event.data?.newModel
                ?? event.data?.currentModel
                ?? event.data?.selectedModel
                ?? event.data?.model,
               !candidateModel.isEmpty {
                modelName = candidateModel
            }

            switch eventType {
            case "session.shutdown":
                sessionEnded = true
                runningSubagents.removeAll()
                runningOrder.removeAll()
                if let current = event.data?.currentTokens, current > 0 {
                    latestTokenCount = current
                }

            case "session.resume", "session.start", "assistant.turn_start", "assistant.message", "user.message":
                sessionEnded = false

            case "abort":
                runningSubagents.removeAll()
                runningOrder.removeAll()

            case "session.compaction_start":
                if let data = event.data {
                    let sum = (data.systemTokens ?? 0)
                        + (data.conversationTokens ?? 0)
                        + (data.toolDefinitionsTokens ?? 0)
                    if sum > 0 {
                        latestTokenCount = sum
                    }
                }

            case "session.compaction_complete":
                if let pre = event.data?.preCompactionTokens, pre > 10_000 {
                    calibratedCompactThreshold = pre
                }

            case "subagent.started":
                sessionEnded = false
                let data = event.data
                let callKey = data?.toolCallId?.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = (callKey?.isEmpty == false ? callKey! : nil)
                    ?? "\(data?.agentName ?? "subagent")-\(index)"
                let displayName = data?.agentDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines)
                let agentName = data?.agentName?.trimmingCharacters(in: .whitespacesAndNewlines)
                let description = data?.agentDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
                let title = (displayName?.isEmpty == false ? displayName! : nil)
                    ?? (agentName?.isEmpty == false ? agentName! : nil)
                    ?? "Subagent"
                let startedAt = QuotaFormatter.parseISO8601Date(event.timestamp) ?? updatedAt

                if runningSubagents[key] == nil {
                    runningOrder.append(key)
                }
                runningSubagents[key] = SessionContextSnapshot(
                    providerID: .copilot,
                    sessionID: "\(sessionID)/\(key)",
                    title: truncateTitle(title),
                    modelName: modelName,
                    usedTokens: 0,
                    contextWindowTokens: 200_000,
                    compactThresholdTokens: 160_000,
                    isWindowEstimated: true,
                    isCompactCalibrated: false,
                    updatedAt: startedAt,
                    isLive: true,
                    parentSessionID: sessionID,
                    agentRole: agentName?.isEmpty == false ? agentName : displayName,
                    agentDescription: description?.isEmpty == false ? description : nil,
                    isRunning: true,
                    hasContextMetrics: false
                )

            case "subagent.completed", "subagent.failed", "subagent.cancelled":
                if let callKey = event.data?.toolCallId?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !callKey.isEmpty {
                    runningSubagents.removeValue(forKey: callKey)
                    runningOrder.removeAll { $0 == callKey }
                } else if let agentName = event.data?.agentName?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !agentName.isEmpty,
                          let matchedKey = runningOrder.last(where: {
                              runningSubagents[$0]?.agentRole?.caseInsensitiveCompare(agentName) == .orderedSame
                          }) {
                    runningSubagents.removeValue(forKey: matchedKey)
                    runningOrder.removeAll { $0 == matchedKey }
                }

            default:
                break
            }
        }

        guard hasValidEvent, !sessionEnded else {
            return nil
        }

        let activeSubagents: [SessionContextSnapshot] = runningOrder
            .compactMap { runningSubagents[$0] }
            .filter { now.timeIntervalSince($0.updatedAt) <= subagentRunningWindow }
            .sorted { $0.updatedAt > $1.updatedAt }

        let usedTokens = latestTokenCount ?? 0
        let inferred = inferModelLimits(
            modelName: modelName,
            providerID: .copilot,
            observedUsedTokens: usedTokens
        )
        let compactThreshold: Int
        let isCalibrated: Bool
        if let calibratedCompactThreshold, calibratedCompactThreshold > 0 {
            compactThreshold = min(inferred.window, calibratedCompactThreshold)
            isCalibrated = true
        } else {
            compactThreshold = inferred.compactThreshold
            isCalibrated = false
        }

        let title = (workspaceInfo.summary?.isEmpty == false ? truncateTitle(workspaceInfo.summary!) : nil)
            ?? lastNonEmptyPathComponent(cwd)
            ?? "Copilot \(sessionID.prefix(8))"
        let resolvedUpdatedAt = QuotaFormatter.parseISO8601Date(latestTimestamp) ?? updatedAt

        return SessionContextSnapshot(
            providerID: .copilot,
            sessionID: sessionID,
            title: title,
            modelName: modelName,
            usedTokens: usedTokens,
            contextWindowTokens: inferred.window,
            compactThresholdTokens: compactThreshold,
            isWindowEstimated: true,
            isCompactCalibrated: isCalibrated,
            updatedAt: resolvedUpdatedAt,
            isLive: true,
            hasContextMetrics: latestTokenCount != nil,
            subagents: activeSubagents
        )
    }

    private static func parseCopilotWorkspaceYAML(_ yaml: String?) -> (cwd: String?, summary: String?) {
        guard let yaml, !yaml.isEmpty else { return (nil, nil) }
        var cwd: String?
        var summary: String?
        for rawLine in yaml.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("cwd:") {
                let value = cleanYAMLValue(String(line.dropFirst("cwd:".count)))
                if !value.isEmpty { cwd = value }
            } else if line.hasPrefix("summary:") {
                let value = cleanYAMLValue(String(line.dropFirst("summary:".count)))
                if !value.isEmpty { summary = value }
            }
        }
        return (cwd, summary)
    }

    private static func cleanYAMLValue(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if ((trimmed.hasPrefix("\"") && trimmed.hasSuffix("\""))
            || (trimmed.hasPrefix("'") && trimmed.hasSuffix("'")))
            && trimmed.count >= 2 {
            trimmed.removeFirst()
            trimmed.removeLast()
            trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    /// Parses a live Gemini CLI chat session JSON file (`~/.gemini/tmp/*/chats/session-*.json`).
    public static func parseGeminiCLISession(
        data: Data,
        sessionID: String,
        updatedAt: Date
    ) -> SessionContextSnapshot? {
        guard !data.isEmpty,
              let dto = try? JSONDecoder().decode(GeminiCLISessionDTO.self, from: data) else {
            return nil
        }

        let messages = dto.messages ?? []
        var latestModel: String?
        var latestUsedTokens = 0
        var latestMessageTimestamp: String?
        var firstUserPrompt: String?

        for message in messages {
            if firstUserPrompt == nil,
               message.type?.lowercased() == "user",
               let text = message.content?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                firstUserPrompt = truncateTitle(text)
            }
        }

        for message in messages.reversed() {
            if latestMessageTimestamp == nil, let ts = message.timestamp, !ts.isEmpty {
                latestMessageTimestamp = ts
            }
            if latestModel == nil, let model = message.model?.trimmingCharacters(in: .whitespacesAndNewlines),
               !model.isEmpty {
                latestModel = model
            }
            if latestUsedTokens == 0, let inputTokens = message.tokens?.input, inputTokens > 0 {
                latestUsedTokens = inputTokens
            }
            if latestUsedTokens > 0 && latestModel != nil {
                break
            }
        }

        guard latestUsedTokens > 0 else {
            return nil
        }

        let resolvedSessionID = (dto.sessionId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? dto.sessionId!.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil) ?? sessionID
        let title = firstUserPrompt ?? "Gemini CLI \(resolvedSessionID.prefix(8))"
        let resolvedUpdatedAt = QuotaFormatter.parseISO8601Date(dto.lastUpdated)
            ?? QuotaFormatter.parseISO8601Date(latestMessageTimestamp)
            ?? updatedAt
        let inferred = inferModelLimits(
            modelName: latestModel,
            providerID: .gemini,
            observedUsedTokens: latestUsedTokens
        )

        return SessionContextSnapshot(
            providerID: .gemini,
            sessionID: resolvedSessionID,
            title: title,
            modelName: latestModel,
            usedTokens: latestUsedTokens,
            contextWindowTokens: inferred.window,
            compactThresholdTokens: inferred.compactThreshold,
            isWindowEstimated: true,
            isCompactCalibrated: false,
            updatedAt: resolvedUpdatedAt,
            isLive: true
        )
    }

    static func decodeOpenCodeMessageMetadata(
        from jsonText: String,
        decoder: JSONDecoder = JSONDecoder()
    ) -> (role: String?, finish: String?, modelID: String?, usedTokens: Int?)? {
        guard !jsonText.isEmpty,
              let dto = try? decoder.decode(OpenCodeMessageDTO.self, from: Data(jsonText.utf8)) else {
            return nil
        }
        let rawModel = dto.modelID ?? dto.model?.modelID
        let modelID = rawModel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let role = dto.role?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finish = dto.finish?.trimmingCharacters(in: .whitespacesAndNewlines)

        let computedTokens: Int?
        if let tokens = dto.tokens {
            let promptSide = (tokens.input ?? 0) + (tokens.cache?.read ?? 0) + (tokens.cache?.write ?? 0)
            if promptSide > 0 {
                computedTokens = promptSide
            } else if let total = tokens.total, total > 0 {
                computedTokens = total
            } else {
                computedTokens = nil
            }
        } else {
            computedTokens = nil
        }

        return (
            role: role?.isEmpty == false ? role : nil,
            finish: finish?.isEmpty == false ? finish : nil,
            modelID: modelID?.isEmpty == false ? modelID : nil,
            usedTokens: computedTokens
        )
    }
}

extension LocalSessionContextScanner {
    func scanActiveCopilotSessions(now: Date) -> [SessionContextSnapshot] {
        guard let sessionStateDirectory = copilotSessionStateDirectory else {
            return []
        }
        let fileManager = FileManager.default
        guard let sessionDirs = try? fileManager.contentsOfDirectory(
            at: sessionStateDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var candidates: [(dirURL: URL, eventsURL: URL, updatedAt: Date)] = []
        for dirURL in sessionDirs {
            let eventsURL = dirURL.appendingPathComponent("events.jsonl", isDirectory: false)
            guard let mtime = modificationDate(of: eventsURL),
                  now.timeIntervalSince(mtime) <= activeSessionWindow else {
                continue
            }
            candidates.append((dirURL, eventsURL, mtime))
        }
        candidates.sort { $0.updatedAt > $1.updatedAt }

        var active: [SessionContextSnapshot] = []
        for candidate in candidates.prefix(max(16, maxSessionsPerProvider * 2)) {
            autoreleasepool {
                let headData = Self.readHeadData(url: candidate.eventsURL)
                let tailData = Self.readTailData(url: candidate.eventsURL)
                let workspaceURL = candidate.dirURL.appendingPathComponent("workspace.yaml", isDirectory: false)
                let workspaceYAML = try? String(contentsOf: workspaceURL, encoding: .utf8)
                let sessionID = candidate.dirURL.lastPathComponent

                guard let snapshot = SessionContextParser.parseCopilotSession(
                    headData: headData,
                    tailData: tailData,
                    workspaceYAML: workspaceYAML,
                    sessionID: sessionID,
                    updatedAt: candidate.updatedAt,
                    now: now,
                    subagentRunningWindow: subagentRunningWindow
                ) else {
                    return
                }

                if now.timeIntervalSince(snapshot.updatedAt) <= activeSessionWindow || snapshot.hasRunningSubagents {
                    active.append(snapshot)
                }
            }
        }

        return Array(
            active
                .sorted { $0.updatedAt > $1.updatedAt }
                .prefix(maxSessionsPerProvider)
        )
    }

    func scanActiveOpenCodeSessions(now: Date) -> [SessionContextSnapshot] {
        guard let dbURL = openCodeDatabaseURL,
              FileManager.default.fileExists(atPath: dbURL.path) else {
            return []
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db else {
            if let db { sqlite3_close(db) }
            return []
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 150)

        struct RawOpenCodeSession {
            let id: String
            let parentID: String?
            let title: String?
            let directory: String?
            let updatedAt: Date
        }

        let cutoffMs = Int64(max(0, (now.timeIntervalSince1970 - activeSessionWindow) * 1000.0))
        let sessionSQL = """
            SELECT id, parent_id, title, directory, time_updated
            FROM session
            WHERE time_archived IS NULL AND time_updated >= ?
            ORDER BY time_updated DESC
            LIMIT ?
            """
        var sessionStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sessionSQL, -1, &sessionStmt, nil) == SQLITE_OK,
              let sessionStmt else {
            if let sessionStmt { sqlite3_finalize(sessionStmt) }
            return []
        }
        defer { sqlite3_finalize(sessionStmt) }

        sqlite3_bind_int64(sessionStmt, 1, cutoffMs)
        sqlite3_bind_int64(sessionStmt, 2, Int64(max(32, maxSessionsPerProvider * 6)))

        var rows: [RawOpenCodeSession] = []
        while sqlite3_step(sessionStmt) == SQLITE_ROW {
            guard let idPtr = sqlite3_column_text(sessionStmt, 0) else { continue }
            let id = String(cString: idPtr)
            let parentID = sqlite3_column_text(sessionStmt, 1).map { String(cString: $0) }
            let title = sqlite3_column_text(sessionStmt, 2).map { String(cString: $0) }
            let directory = sqlite3_column_text(sessionStmt, 3).map { String(cString: $0) }
            let rawTime = Double(sqlite3_column_int64(sessionStmt, 4))
            let updatedAt = Date(timeIntervalSince1970: rawTime > 10_000_000_000 ? rawTime / 1000.0 : rawTime)
            rows.append(RawOpenCodeSession(
                id: id,
                parentID: parentID?.isEmpty == false ? parentID : nil,
                title: title?.isEmpty == false ? title : nil,
                directory: directory?.isEmpty == false ? directory : nil,
                updatedAt: updatedAt
            ))
        }

        guard !rows.isEmpty else { return [] }

        let messageSQL = """
            SELECT time_updated, data
            FROM message
            WHERE session_id = ?
            ORDER BY time_updated DESC, rowid DESC
            LIMIT 10
            """
        var messageStmt: OpaquePointer?
        let hasMessageStmt = (sqlite3_prepare_v2(db, messageSQL, -1, &messageStmt, nil) == SQLITE_OK)
        defer {
            if let messageStmt { sqlite3_finalize(messageStmt) }
        }

        struct OpenCodeNode {
            let row: RawOpenCodeSession
            let snapshot: SessionContextSnapshot
            let isRunning: Bool
        }

        let openCodeProvider = ProviderID("opencode")
        let messageDecoder = JSONDecoder()
        var parents: [OpenCodeNode] = []
        var runningChildrenByParent: [String: [OpenCodeNode]] = [:]

        for row in rows {
            autoreleasepool {
                var latestRole: String?
                var latestFinish: String?
                var latestModelID: String?
                var latestUsedTokens: Int?
                var latestMessageDate: Date?

                if hasMessageStmt, let messageStmt {
                    sqlite3_reset(messageStmt)
                    sqlite3_clear_bindings(messageStmt)
                    let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                    sqlite3_bind_text(messageStmt, 1, row.id, -1, sqliteTransient)

                    var isFirst = true
                    while sqlite3_step(messageStmt) == SQLITE_ROW {
                        let msgTimeRaw = Double(sqlite3_column_int64(messageStmt, 0))
                        let msgDate = Date(timeIntervalSince1970: msgTimeRaw > 10_000_000_000 ? msgTimeRaw / 1000.0 : msgTimeRaw)
                        if isFirst {
                            latestMessageDate = msgDate
                        }
                        if let dataPtr = sqlite3_column_text(messageStmt, 1),
                           let parsed = SessionContextParser.decodeOpenCodeMessageMetadata(
                               from: String(cString: dataPtr),
                               decoder: messageDecoder
                           ) {
                            if isFirst {
                                latestRole = parsed.role
                                latestFinish = parsed.finish
                            }
                            if latestModelID == nil, let modelID = parsed.modelID {
                                latestModelID = modelID
                            }
                            if latestUsedTokens == nil, let used = parsed.usedTokens, used > 0 {
                                latestUsedTokens = used
                            }
                        }
                        isFirst = false
                        if latestModelID != nil && latestUsedTokens != nil {
                            break
                        }
                    }
                }

                let effectiveUpdatedAt = max(row.updatedAt, latestMessageDate ?? .distantPast)
                let isChild = (row.parentID != nil)
                let isFinishedAssistant = (latestRole == "assistant" && latestFinish == "stop")
                let isRunning = !isFinishedAssistant && (now.timeIntervalSince(effectiveUpdatedAt) <= subagentRunningWindow)

                if isChild && !isRunning {
                    return
                }

                let usedTokens = latestUsedTokens ?? 0
                let inferred = SessionContextParser.inferModelLimits(
                    modelName: latestModelID,
                    providerID: openCodeProvider,
                    observedUsedTokens: usedTokens
                )
                let displayTitle = row.title.map { SessionContextParser.truncateTitle($0) }
                    ?? SessionContextParser.lastNonEmptyPathComponent(row.directory)
                    ?? "OpenCode \(row.id.prefix(8))"

                let snapshot = SessionContextSnapshot(
                    providerID: openCodeProvider,
                    sessionID: row.id,
                    title: displayTitle,
                    modelName: latestModelID,
                    usedTokens: usedTokens,
                    contextWindowTokens: inferred.window,
                    compactThresholdTokens: inferred.compactThreshold,
                    isWindowEstimated: true,
                    isCompactCalibrated: false,
                    updatedAt: effectiveUpdatedAt,
                    isLive: true,
                    parentSessionID: row.parentID,
                    agentRole: isChild ? "subagent" : nil,
                    agentDescription: isChild ? row.title : nil,
                    isRunning: isRunning,
                    hasContextMetrics: latestUsedTokens != nil
                )

                let node = OpenCodeNode(row: row, snapshot: snapshot, isRunning: isRunning)
                if let parentID = row.parentID {
                    runningChildrenByParent[parentID, default: []].append(node)
                } else {
                    parents.append(node)
                }
            }
        }

        func attachChildren(parentID: String, visited: Set<String>) -> [SessionContextSnapshot] {
            let children = (runningChildrenByParent[parentID] ?? [])
                .sorted { $0.snapshot.updatedAt > $1.snapshot.updatedAt }
                .prefix(maxSubagentsPerSession)

            var result: [SessionContextSnapshot] = []
            for child in children {
                guard !visited.contains(child.row.id) else { continue }
                var nextVisited = visited
                nextVisited.insert(child.row.id)
                let nested = attachChildren(parentID: child.row.id, visited: nextVisited)
                result.append(child.snapshot.updating(isLive: true, isRunning: true, subagents: nested))
            }
            return result
        }

        var activeParents: [SessionContextSnapshot] = []
        for parent in parents {
            let attached = attachChildren(parentID: parent.row.id, visited: [parent.row.id])
            if now.timeIntervalSince(parent.snapshot.updatedAt) <= activeSessionWindow || !attached.isEmpty {
                activeParents.append(parent.snapshot.updating(isLive: true, subagents: attached))
            }
        }

        return Array(
            activeParents
                .sorted { $0.updatedAt > $1.updatedAt }
                .prefix(maxSessionsPerProvider)
        )
    }

    func scanActiveGeminiCLISessions(now: Date) -> [SessionContextSnapshot] {
        guard let geminiTmpDirectory else {
            return []
        }
        let fileManager = FileManager.default
        guard let projectHashes = try? fileManager.contentsOfDirectory(
            at: geminiTmpDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var candidates: [(url: URL, updatedAt: Date)] = []
        for projectDir in projectHashes {
            let chatsDir = projectDir.appendingPathComponent("chats", isDirectory: true)
            guard let files = try? fileManager.contentsOfDirectory(
                at: chatsDir,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for fileURL in files {
                let name = fileURL.lastPathComponent
                guard name.hasPrefix("session-"),
                      fileURL.pathExtension.lowercased() == "json",
                      let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                      values.isRegularFile == true,
                      let mtime = values.contentModificationDate,
                      now.timeIntervalSince(mtime) <= activeSessionWindow else {
                    continue
                }
                candidates.append((fileURL, mtime))
            }
        }
        candidates.sort { $0.updatedAt > $1.updatedAt }

        var active: [SessionContextSnapshot] = []
        for candidate in candidates.prefix(max(16, maxSessionsPerProvider * 2)) {
            autoreleasepool {
                guard let data = try? Data(contentsOf: candidate.url),
                      let snapshot = SessionContextParser.parseGeminiCLISession(
                          data: data,
                          sessionID: candidate.url.deletingPathExtension().lastPathComponent,
                          updatedAt: candidate.updatedAt
                      ),
                      now.timeIntervalSince(snapshot.updatedAt) <= activeSessionWindow else {
                    return
                }
                active.append(snapshot)
            }
        }

        return Array(
            active
                .sorted { $0.updatedAt > $1.updatedAt }
                .prefix(maxSessionsPerProvider)
        )
    }
}
