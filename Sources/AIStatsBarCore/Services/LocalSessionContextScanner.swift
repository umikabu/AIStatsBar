import Darwin
import Foundation
import os

/// Explicit auto-compact mode configured via settings files, environment variables, or session `/autocompact` commands.
public enum ClaudeAutoCompactDirective: Equatable, Sendable {
    case auto(targetWindowTokens: Int?)
    case window(Int)
    case off
}

/// Latest threshold-affecting event discovered in a Claude Code transcript tail.
public enum ClaudeTranscriptThresholdEvent: Equatable, Sendable {
    case directive(ClaudeAutoCompactDirective, timestamp: Date?)
    case compactBoundary(preTokens: Int, timestamp: Date?)
}

/// Parsed Claude Code auto-compact configuration resolved from settings files and environment variables.
public struct ClaudeAutoCompactSettings: Equatable, Sendable {
    public let autoCompactWindowTokens: Int?
    public let autoCompactPercentOverride: Double?
    public let directive: ClaudeAutoCompactDirective?
    public let modifiedAt: Date?

    public var hasExplicitConfiguration: Bool {
        directive != nil || autoCompactWindowTokens != nil || autoCompactPercentOverride != nil
    }

    public init(
        autoCompactWindowTokens: Int? = nil,
        autoCompactPercentOverride: Double? = nil,
        directive: ClaudeAutoCompactDirective? = nil,
        modifiedAt: Date? = nil
    ) {
        self.autoCompactWindowTokens = autoCompactWindowTokens
        self.autoCompactPercentOverride = autoCompactPercentOverride
        self.directive = directive
        self.modifiedAt = modifiedAt
    }
}

/// Metadata parsed from `~/.claude/sessions/<pid>.json` for a running Claude Code process.
public struct ClaudeLiveSessionMetadata: Equatable, Sendable {
    public let pid: Int32
    public let sessionID: String
    public let cwd: String?
    public let name: String?
    public let status: String?
    public let entrypoint: String?
    public let updatedAt: Date?

    public init(
        pid: Int32,
        sessionID: String,
        cwd: String? = nil,
        name: String? = nil,
        status: String? = nil,
        entrypoint: String? = nil,
        updatedAt: Date? = nil
    ) {
        self.pid = pid
        self.sessionID = sessionID
        self.cwd = cwd
        self.name = name
        self.status = status
        self.entrypoint = entrypoint
        self.updatedAt = updatedAt
    }
}

/// Metadata parsed from Claude Code `subagents/agent-<id>.meta.json`.
public struct ClaudeSubagentMetadata: Equatable, Sendable {
    public let agentType: String?
    public let description: String?
    public let model: String?
    public let pickedEffortModel: String?
    public let spawnDepth: Int?
    public let requestShape: String?
    public let finished: Bool?

    public init(
        agentType: String? = nil,
        description: String? = nil,
        model: String? = nil,
        pickedEffortModel: String? = nil,
        spawnDepth: Int? = nil,
        requestShape: String? = nil,
        finished: Bool? = nil
    ) {
        self.agentType = agentType
        self.description = description
        self.model = model
        self.pickedEffortModel = pickedEffortModel
        self.spawnDepth = spawnDepth
        self.requestShape = requestShape
        self.finished = finished
    }
}

/// Detailed parse result for a Codex rollout transcript including thread hierarchy and lifecycle status.
public struct CodexParsedSession: Equatable, Sendable {
    public let snapshot: SessionContextSnapshot
    public let threadID: String
    public let parentThreadID: String?
    public let isSubagent: Bool
    public let isRunning: Bool

    public init(
        snapshot: SessionContextSnapshot,
        threadID: String,
        parentThreadID: String?,
        isSubagent: Bool,
        isRunning: Bool
    ) {
        self.snapshot = snapshot
        self.threadID = threadID
        self.parentThreadID = parentThreadID
        self.isSubagent = isSubagent
        self.isRunning = isRunning
    }
}

/// Detailed parse result for an Antigravity transcript including lifecycle status and inline running subagents.
public struct AntigravityParsedSession: Equatable, Sendable {
    public let snapshot: SessionContextSnapshot
    public let parentConversationID: String?
    public let isSubagent: Bool
    public let isRunning: Bool
    public let inlineRunningSubagents: [SessionContextSnapshot]

    public init(
        snapshot: SessionContextSnapshot,
        parentConversationID: String?,
        isSubagent: Bool,
        isRunning: Bool,
        inlineRunningSubagents: [SessionContextSnapshot] = []
    ) {
        self.snapshot = snapshot
        self.parentConversationID = parentConversationID
        self.isSubagent = isSubagent
        self.isRunning = isRunning
        self.inlineRunningSubagents = inlineRunningSubagents
    }
}

/// Pure parsers and model-window heuristics for Antigravity, Codex, and Claude Code transcripts.
public enum SessionContextParser {
    private static var claudeAutoCompactBufferTokens: Int {
        ParametricCatalogStore.shared.activeCatalog.claudeCompaction.autoCompactBufferTokens
    }
    private static var claudeDefault1MAutoCompactWindow: Int {
        ParametricCatalogStore.shared.activeCatalog.claudeCompaction.default1MAutoCompactWindowTokens
    }

    private struct AntigravityLineDTO: Decodable {
        let type: String?
        let model: String?
        let inputTokens: Int?
        let cacheReadTokens: Int?
        let outputTokens: Int?
        let content: String?
        let createdAt: String?
        let status: String?
        let parentConversationID: String?
        let subagentRole: String?

        enum CodingKeys: String, CodingKey {
            case type
            case model
            case inputTokens = "input_tokens"
            case cacheReadTokens = "cache_read_tokens"
            case outputTokens = "output_tokens"
            case content
            case createdAt = "created_at"
            case status
            case parentConversationIDSnake = "parent_conversation_id"
            case parentConversationIDCamel = "parentConversationId"
            case subagentRoleSnake = "subagent_role"
            case role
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
            self.status = try container.decodeIfPresent(String.self, forKey: .status)
            self.parentConversationID = try? (
                container.decodeIfPresent(String.self, forKey: .parentConversationIDSnake)
                ?? container.decodeIfPresent(String.self, forKey: .parentConversationIDCamel)
            )
            self.subagentRole = try? (
                container.decodeIfPresent(String.self, forKey: .subagentRoleSnake)
                ?? container.decodeIfPresent(String.self, forKey: .role)
            )
        }
    }

    private struct CodexSubagentSpawnDTO: Decodable, Equatable, Sendable {
        let parentThreadID: String?
        let depth: Int?
        let agentPath: String?
        let agentNickname: String?
        let agentRole: String?

        enum CodingKeys: String, CodingKey {
            case parentThreadID = "parent_thread_id"
            case depth
            case agentPath = "agent_path"
            case agentNickname = "agent_nickname"
            case agentRole = "agent_role"
        }
    }

    private enum CodexSessionSourceDTO: Decodable, Equatable, Sendable {
        case standard(String)
        case subagent(CodexSubagentSpawnDTO)
        case unknown

        private enum CodingKeys: String, CodingKey {
            case subagent
        }

        private enum SubagentContainerKeys: String, CodingKey {
            case threadSpawn = "thread_spawn"
        }

        init(from decoder: Decoder) throws {
            let single = try decoder.singleValueContainer()
            if let str = try? single.decode(String.self) {
                if str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "subagent" {
                    self = .subagent(CodexSubagentSpawnDTO(
                        parentThreadID: nil,
                        depth: nil,
                        agentPath: nil,
                        agentNickname: nil,
                        agentRole: nil
                    ))
                } else {
                    self = .standard(str)
                }
                return
            }
            if let container = try? decoder.container(keyedBy: CodingKeys.self),
               container.contains(.subagent) {
                if let nested = try? container.nestedContainer(keyedBy: SubagentContainerKeys.self, forKey: .subagent),
                   let spawn = try? nested.decode(CodexSubagentSpawnDTO.self, forKey: .threadSpawn) {
                    self = .subagent(spawn)
                    return
                }
                if let spawn = try? container.decode(CodexSubagentSpawnDTO.self, forKey: .subagent) {
                    self = .subagent(spawn)
                    return
                }
                _ = try? container.decodeIfPresent(String.self, forKey: .subagent)
                self = .subagent(CodexSubagentSpawnDTO(
                    parentThreadID: nil,
                    depth: nil,
                    agentPath: nil,
                    agentNickname: nil,
                    agentRole: nil
                ))
                return
            }
            self = .unknown
        }
    }

    private struct CodexLineDTO: Decodable {
        struct PayloadDTO: Decodable {
            struct InfoDTO: Decodable {
                struct TokenUsageDTO: Decodable {
                    let inputTokens: Int?

                    enum CodingKeys: String, CodingKey {
                        case inputTokens = "input_tokens"
                    }
                }

                let modelContextWindow: Int?
                let lastTokenUsage: TokenUsageDTO?

                enum CodingKeys: String, CodingKey {
                    case modelContextWindow = "model_context_window"
                    case lastTokenUsage = "last_token_usage"
                }
            }

            let id: String?
            let sessionId: String?
            let type: String?
            let cwd: String?
            let originator: String?
            let model: String?
            let info: InfoDTO?
            let source: CodexSessionSourceDTO?

            enum CodingKeys: String, CodingKey {
                case id
                case sessionId = "session_id"
                case type
                case cwd
                case originator
                case model
                case info
                case source
            }
        }

        let timestamp: String?
        let type: String?
        let payload: PayloadDTO?
    }

    private struct ClaudeLineDTO: Decodable {
        struct CompactMetadataDTO: Decodable {
            let trigger: String?
            let preTokens: Int?
            let postTokens: Int?
        }

        struct CommandRunDTO: Decodable {
            let command: String?
            let args: String?
        }

        struct MessageDTO: Decodable {
            struct UsageDTO: Decodable {
                struct IterationDTO: Decodable {
                    let type: String?
                    let inputTokens: Int?
                    let cacheCreationInputTokens: Int?
                    let cacheReadInputTokens: Int?

                    enum CodingKeys: String, CodingKey {
                        case type
                        case inputTokens = "input_tokens"
                        case cacheCreationInputTokens = "cache_creation_input_tokens"
                        case cacheReadInputTokens = "cache_read_input_tokens"
                    }

                    var totalInputTokens: Int {
                        (inputTokens ?? 0)
                            + (cacheCreationInputTokens ?? 0)
                            + (cacheReadInputTokens ?? 0)
                    }
                }

                let inputTokens: Int?
                let cacheCreationInputTokens: Int?
                let cacheReadInputTokens: Int?
                let iterations: [IterationDTO]?

                enum CodingKeys: String, CodingKey {
                    case inputTokens = "input_tokens"
                    case cacheCreationInputTokens = "cache_creation_input_tokens"
                    case cacheReadInputTokens = "cache_read_input_tokens"
                    case iterations
                }

                /// Multi-iteration turns (e.g. advisor tool calls) aggregate all iterations into the outer `usage`;
                /// the active context occupancy corresponds to the final `"message"` iteration.
                var effectiveContextInputTokens: Int {
                    if let iterations, !iterations.isEmpty {
                        if let lastMessage = iterations.last(where: { $0.type == "message" && $0.totalInputTokens > 0 }) {
                            return lastMessage.totalInputTokens
                        }
                        if let lastPositive = iterations.last(where: { $0.totalInputTokens > 0 }) {
                            return lastPositive.totalInputTokens
                        }
                    }
                    return (inputTokens ?? 0)
                        + (cacheCreationInputTokens ?? 0)
                        + (cacheReadInputTokens ?? 0)
                }
            }

            let model: String?
            let usage: UsageDTO?
        }

        enum CodingKeys: String, CodingKey {
            case timestamp
            case type
            case subtype
            case isSidechain
            case cwd
            case slug
            case content
            case commandRun
            case compactMetadata
            case message
        }

        let timestamp: String?
        let type: String?
        let subtype: String?
        let isSidechain: Bool?
        let cwd: String?
        let slug: String?
        let content: String?
        let commandRun: CommandRunDTO?
        let compactMetadata: CompactMetadataDTO?
        let message: MessageDTO?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.timestamp = try container.decodeIfPresent(String.self, forKey: .timestamp)
            self.type = try container.decodeIfPresent(String.self, forKey: .type)
            self.subtype = try container.decodeIfPresent(String.self, forKey: .subtype)
            self.isSidechain = try container.decodeIfPresent(Bool.self, forKey: .isSidechain)
            self.cwd = try container.decodeIfPresent(String.self, forKey: .cwd)
            self.slug = try container.decodeIfPresent(String.self, forKey: .slug)
            self.content = try? container.decodeIfPresent(String.self, forKey: .content)
            self.commandRun = try container.decodeIfPresent(CommandRunDTO.self, forKey: .commandRun)
            self.compactMetadata = try container.decodeIfPresent(CompactMetadataDTO.self, forKey: .compactMetadata)
            self.message = try container.decodeIfPresent(MessageDTO.self, forKey: .message)
        }
    }

    public static func parseTokenCountString(_ raw: String) -> Int? {
        var normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "_", with: "")
        guard !normalized.isEmpty else { return nil }

        let multiplier: Double
        if normalized.hasSuffix("k") {
            multiplier = 1_000
            normalized.removeLast()
        } else if normalized.hasSuffix("m") {
            multiplier = 1_000_000
            normalized.removeLast()
        } else {
            multiplier = 1
        }

        normalized = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty,
              let numericValue = Double(normalized),
              numericValue.isFinite,
              numericValue > 0 else {
            return nil
        }
        let scaled = (numericValue * multiplier).rounded()
        guard scaled.isFinite, scaled > 0, scaled <= Double(Int.max) else {
            return nil
        }
        return Int(scaled)
    }

    public static func parseClaudeAutoCompactSettings(fromJSONData data: Data) -> ClaudeAutoCompactSettings {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ClaudeAutoCompactSettings()
        }

        var resolvedWindow: Int?
        var resolvedDirective: ClaudeAutoCompactDirective?

        if let enabled = parseJSONBool(root["autoCompactEnabled"]), !enabled {
            resolvedDirective = .off
        }

        if let rawWindow = root["autoCompactWindow"] {
            if let str = rawWindow as? String {
                if let parsedDirective = parseAutoCompactSettingValue(str, scaleBareSmallIntegers: true) {
                    resolvedDirective = parsedDirective
                    if case .window(let tokens) = parsedDirective {
                        resolvedWindow = tokens
                    } else {
                        resolvedWindow = nil
                    }
                }
            } else if let parsed = parseJSONTokenCount(rawWindow) {
                resolvedWindow = parsed
                resolvedDirective = .window(parsed)
            }
        }

        var resolvedPercent: Double?
        if let envDict = root["env"] as? [String: Any] {
            if let rawDisable = envDict["DISABLE_AUTO_COMPACT"], isTruthyEnvValue(rawDisable) {
                resolvedWindow = nil
                resolvedDirective = .off
            }
            if let rawEnvWindow = envDict["CLAUDE_CODE_AUTO_COMPACT_WINDOW"] {
                if let str = rawEnvWindow as? String {
                    if let parsedDirective = parseAutoCompactSettingValue(str, scaleBareSmallIntegers: false) {
                        resolvedDirective = parsedDirective
                        if case .window(let tokens) = parsedDirective {
                            resolvedWindow = tokens
                        } else {
                            resolvedWindow = nil
                        }
                    }
                } else if let parsedEnvWindow = parseJSONTokenCount(rawEnvWindow) {
                    resolvedWindow = parsedEnvWindow
                    resolvedDirective = .window(parsedEnvWindow)
                }
            }
            if let rawPct = envDict["CLAUDE_AUTOCOMPACT_PCT_OVERRIDE"],
               let parsedPct = parseJSONPercent(rawPct),
               parsedPct >= 1,
               parsedPct <= 100 {
                resolvedPercent = parsedPct
            }
        }

        return ClaudeAutoCompactSettings(
            autoCompactWindowTokens: resolvedWindow,
            autoCompactPercentOverride: resolvedPercent,
            directive: resolvedDirective
        )
    }

    public static func parseCodexAutoCompactLimit(
        fromTOML content: String,
        activeProfile: String? = nil
    ) -> Int? {
        var inTopLevel = true
        var currentProfile: String?
        var topLevelProfile: String?
        var topLevelLimit: Int?
        var profileLimits: [String: Int] = [:]

        for rawLine in content.split(whereSeparator: \.isNewline) {
            let trimmed = stripTOMLComment(from: String(rawLine))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                continue
            }
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                inTopLevel = false
                let inner = String(trimmed.dropFirst().dropLast())
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if inner.hasPrefix("profiles.") {
                    let remainder = String(inner.dropFirst("profiles.".count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !remainder.isEmpty && firstUnquotedDotIndex(in: remainder) == nil {
                        let cleaned = stripSurroundingQuotes(remainder)
                        currentProfile = cleaned.isEmpty ? nil : cleaned
                    } else {
                        currentProfile = nil
                    }
                } else {
                    currentProfile = nil
                }
                continue
            }

            guard let equalsIndex = trimmed.firstIndex(of: "=") else {
                continue
            }
            let key = trimmed[..<equalsIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = stripSurroundingQuotes(String(trimmed[trimmed.index(after: equalsIndex)...]))

            if inTopLevel {
                if key == "profile", !value.isEmpty {
                    topLevelProfile = value
                } else if key == "model_auto_compact_token_limit",
                          let parsed = parseTokenCountString(value),
                          parsed > 0 {
                    topLevelLimit = parsed
                }
            } else if let currentProfile,
                      key == "model_auto_compact_token_limit",
                      let parsed = parseTokenCountString(value),
                      parsed > 0 {
                profileLimits[currentProfile] = parsed
            }
        }

        let resolvedProfile = activeProfile ?? topLevelProfile
        if let resolvedProfile, !resolvedProfile.isEmpty, let profileLimit = profileLimits[resolvedProfile] {
            return profileLimit
        }
        return topLevelLimit
    }

    private static func stripSurroundingQuotes(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while ((trimmed.hasPrefix("\"") && trimmed.hasSuffix("\""))
                || (trimmed.hasPrefix("'") && trimmed.hasSuffix("'")))
                && trimmed.count >= 2 {
            trimmed.removeFirst()
            trimmed.removeLast()
            trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    private static func firstUnquotedDotIndex(in text: String) -> String.Index? {
        var inSingle = false
        var inDouble = false
        for idx in text.indices {
            let ch = text[idx]
            if ch == "\"" && !inSingle {
                inDouble.toggle()
            } else if ch == "'" && !inDouble {
                inSingle.toggle()
            } else if ch == "." && !inSingle && !inDouble {
                return idx
            }
        }
        return nil
    }

    static func parseAutoCompactSettingValue(
        _ raw: String,
        scaleBareSmallIntegers: Bool
    ) -> ClaudeAutoCompactDirective? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }

        if trimmed == "auto" || trimmed == "default" {
            return .auto(targetWindowTokens: nil)
        }
        if trimmed == "off" || trimmed == "false" || trimmed == "disabled" || trimmed == "disable" || trimmed == "0" {
            return .off
        }

        let hasMultiplier = trimmed.hasSuffix("k") || trimmed.hasSuffix("m")
        if let parsed = parseTokenCountString(trimmed) {
            if !hasMultiplier && scaleBareSmallIntegers && parsed >= 100 && parsed <= 1_000 {
                return .window(parsed * 1_000)
            }
            if parsed >= 50_000 {
                return .window(parsed)
            }
        }
        return nil
    }

    private static func parseJSONBool(_ value: Any?) -> Bool? {
        if let boolVal = value as? Bool {
            return boolVal
        }
        if let strVal = value as? String {
            switch strVal.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        }
        return nil
    }

    private static func isTruthyEnvValue(_ value: Any) -> Bool {
        if let boolVal = value as? Bool {
            return boolVal
        }
        if let num = value as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() {
            return num.intValue != 0
        }
        if let str = value as? String {
            let lower = str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return lower == "1" || lower == "true" || lower == "yes"
        }
        return false
    }

    private static func stripTOMLComment(from line: String) -> String {
        var inSingleQuote = false
        var inDoubleQuote = false
        var escaped = false
        for idx in line.indices {
            let ch = line[idx]
            if escaped {
                escaped = false
                continue
            }
            if ch == "\\" && inDoubleQuote {
                escaped = true
                continue
            }
            if ch == "\"" && !inSingleQuote {
                inDoubleQuote.toggle()
            } else if ch == "'" && !inDoubleQuote {
                inSingleQuote.toggle()
            } else if ch == "#" && !inSingleQuote && !inDoubleQuote {
                return String(line[..<idx]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return line
    }

    private static func parseJSONTokenCount(_ value: Any) -> Int? {
        if let stringValue = value as? String {
            return parseTokenCountString(stringValue)
        }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            let intVal = number.intValue
            return intVal > 0 ? intVal : nil
        }
        return nil
    }

    private static func parseJSONPercent(_ value: Any) -> Double? {
        if let stringValue = value as? String {
            let trimmed = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsed = Double(trimmed), parsed.isFinite else { return nil }
            return parsed
        }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            let doubleVal = number.doubleValue
            return doubleVal.isFinite ? doubleVal : nil
        }
        return nil
    }

    public static func inferModelLimits(
        modelName: String?,
        providerID: ProviderID,
        observedUsedTokens: Int
    ) -> (window: Int, compactThreshold: Int) {
        ParametricCatalogStore.shared.activeCatalog.inferModelLimits(
            modelName: modelName,
            providerID: providerID,
            observedUsedTokens: observedUsedTokens
        )
    }

    public static func parseAntigravityTranscript(
        headData: Data,
        tailData: Data,
        calibratedCheckpointTokens: Int?,
        sessionID: String,
        updatedAt: Date,
        allowPendingNewSession: Bool = false
    ) -> SessionContextSnapshot? {
        parseAntigravityTranscriptDetailed(
            headData: headData,
            tailData: tailData,
            calibratedCheckpointTokens: calibratedCheckpointTokens,
            sessionID: sessionID,
            updatedAt: updatedAt,
            allowPendingNewSession: allowPendingNewSession
        )?.snapshot
    }

    public static func parseAntigravityTranscriptDetailed(
        headData: Data,
        tailData: Data,
        calibratedCheckpointTokens: Int?,
        sessionID: String,
        updatedAt: Date,
        allowPendingNewSession: Bool = false,
        isLive: Bool = false
    ) -> AntigravityParsedSession? {
        let decoder = JSONDecoder()
        let headLines = splitLines(headData)
        let tailLines = splitLines(tailData)

        var parentConversationID: String?
        var subagentRole: String?
        for line in headLines {
            guard !line.isEmpty,
                  let dto = try? decoder.decode(AntigravityLineDTO.self, from: line) else {
                continue
            }
            if parentConversationID == nil,
               let parent = dto.parentConversationID?.trimmingCharacters(in: .whitespacesAndNewlines),
               !parent.isEmpty {
                parentConversationID = parent
            }
            if subagentRole == nil,
               let role = dto.subagentRole?.trimmingCharacters(in: .whitespacesAndNewlines),
               !role.isEmpty {
                subagentRole = role
            }
            if parentConversationID != nil && subagentRole != nil {
                break
            }
        }

        var newestTokenStep: AntigravityLineDTO?
        var newestTokenStepIndex: Int?
        var newestFallbackStep: AntigravityLineDTO?
        var newestModel: String?
        var latestStepStatus: String?
        var latestStepTimestamp: String?
        var inlineRunningSubagents: [SessionContextSnapshot] = []

        for idx in tailLines.indices.reversed() {
            let line = tailLines[idx]
            guard !line.isEmpty,
                  let dto = try? decoder.decode(AntigravityLineDTO.self, from: line) else {
                continue
            }

            if latestStepTimestamp == nil, let ts = dto.createdAt, !ts.isEmpty {
                latestStepTimestamp = ts
            }
            if latestStepStatus == nil, let status = dto.status, !status.isEmpty {
                latestStepStatus = status
            }
            if parentConversationID == nil,
               let parent = dto.parentConversationID?.trimmingCharacters(in: .whitespacesAndNewlines),
               !parent.isEmpty {
                parentConversationID = parent
            }
            if subagentRole == nil,
               let role = dto.subagentRole?.trimmingCharacters(in: .whitespacesAndNewlines),
               !role.isEmpty {
                subagentRole = role
            }

            if Self.isAntigravityRunningStatus(dto.status),
               dto.type != "USER_INPUT",
               let content = dto.content,
               content.contains("invoke_subagent") {
                let extracted = extractAntigravityInlineSubagentInfo(from: content)
                let roleLabel = extracted.role ?? extracted.typeName ?? "Subagent"
                let stepUpdatedAt = QuotaFormatter.parseISO8601Date(dto.createdAt) ?? updatedAt
                inlineRunningSubagents.append(
                    SessionContextSnapshot(
                        providerID: .antigravity,
                        sessionID: "\(sessionID):inline:\(idx)",
                        title: truncateTitle(roleLabel),
                        modelName: nil,
                        usedTokens: 0,
                        contextWindowTokens: 1_000_000,
                        compactThresholdTokens: 550_000,
                        isWindowEstimated: true,
                        isCompactCalibrated: false,
                        updatedAt: stepUpdatedAt,
                        isLive: true,
                        parentSessionID: sessionID,
                        agentRole: extracted.typeName ?? extracted.role,
                        agentDescription: extracted.role,
                        isRunning: true,
                        hasContextMetrics: false
                    )
                )
            }

            if newestModel == nil, let model = dto.model, !model.isEmpty {
                newestModel = model
            }

            if newestTokenStep == nil {
                if dto.type == "PLANNER_RESPONSE", dto.inputTokens != nil {
                    newestTokenStep = dto
                    newestTokenStepIndex = idx
                } else if dto.type == "CHECKPOINT", (dto.outputTokens != nil || dto.inputTokens != nil) {
                    newestTokenStep = dto
                    newestTokenStepIndex = idx
                } else if newestFallbackStep == nil, dto.inputTokens != nil {
                    newestFallbackStep = dto
                }
            }
        }

        let isSubagent = (parentConversationID != nil)
        let isRunning = Self.isAntigravityRunningStatus(latestStepStatus)
        let extractedTitle = extractAntigravityTitle(from: headData)

        guard let activeStep = newestTokenStep ?? newestFallbackStep else {
            let allowPending = allowPendingNewSession || (isSubagent && isRunning)
            guard allowPending, let pendingTitle = extractedTitle ?? subagentRole else {
                return nil
            }
            let inferred = inferModelLimits(
                modelName: newestModel,
                providerID: .antigravity,
                observedUsedTokens: 0
            )
            let hasCalibrated = (calibratedCheckpointTokens ?? 0) > 0
            let resolvedUpdatedAt = QuotaFormatter.parseISO8601Date(latestStepTimestamp) ?? updatedAt
            let snapshot = SessionContextSnapshot(
                providerID: .antigravity,
                sessionID: sessionID,
                title: pendingTitle,
                modelName: newestModel,
                usedTokens: 0,
                contextWindowTokens: inferred.window,
                compactThresholdTokens: hasCalibrated ? calibratedCheckpointTokens! : inferred.compactThreshold,
                isWindowEstimated: true,
                isCompactCalibrated: hasCalibrated,
                updatedAt: resolvedUpdatedAt,
                isLive: isLive,
                parentSessionID: parentConversationID,
                agentRole: subagentRole,
                agentDescription: extractedTitle,
                isRunning: isRunning,
                hasContextMetrics: isSubagent ? false : true
            )
            return AntigravityParsedSession(
                snapshot: snapshot,
                parentConversationID: parentConversationID,
                isSubagent: isSubagent,
                isRunning: isRunning,
                inlineRunningSubagents: inlineRunningSubagents.reversed()
            )
        }

        // Antigravity stores uncached prompt tokens in `input_tokens` and cached prompt tokens in `cache_read_tokens`.
        // When CHECKPOINT is the latest step (immediately post-/compact), `output_tokens` reflects the compressed summary size,
        // while the preceding PLANNER_RESPONSE carries the true full prompt peak (system + tools + history).
        let usedTokens: Int
        let inlineCheckpointTokens: Int?
        if activeStep.type == "CHECKPOINT" {
            let preCompactInput = (activeStep.inputTokens ?? 0) + (activeStep.cacheReadTokens ?? 0)
            var precedingPlannerTokens: Int?
            if let stepIdx = newestTokenStepIndex, stepIdx > 0 {
                let minIdx = max(0, stepIdx - 25)
                for prevIdx in stride(from: stepIdx - 1, through: minIdx, by: -1) {
                    let prevLine = tailLines[prevIdx]
                    guard !prevLine.isEmpty,
                          let prevDTO = try? decoder.decode(AntigravityLineDTO.self, from: prevLine) else {
                        continue
                    }
                    if prevDTO.type == "CHECKPOINT" {
                        break
                    }
                    if prevDTO.type == "PLANNER_RESPONSE" {
                        let total = (prevDTO.inputTokens ?? 0) + (prevDTO.cacheReadTokens ?? 0)
                        if total > 50_000 {
                            precedingPlannerTokens = total
                            break
                        }
                    }
                }
            }
            let peakCompactTokens = max(preCompactInput, precedingPlannerTokens ?? 0)
            inlineCheckpointTokens = peakCompactTokens > 50_000 ? peakCompactTokens : nil
            if let summaryTokens = activeStep.outputTokens, summaryTokens > 0 {
                usedTokens = summaryTokens
            } else {
                usedTokens = preCompactInput
            }
        } else {
            inlineCheckpointTokens = nil
            usedTokens = (activeStep.inputTokens ?? 0) + (activeStep.cacheReadTokens ?? 0)
        }
        guard usedTokens > 0 else { return nil }

        let modelName = activeStep.model ?? newestModel
        let inferred = inferModelLimits(
            modelName: modelName,
            providerID: .antigravity,
            observedUsedTokens: usedTokens
        )

        let compactThreshold: Int
        let isCalibrated: Bool
        if let calibrated = calibratedCheckpointTokens ?? inlineCheckpointTokens, calibrated > 0 {
            compactThreshold = calibrated
            isCalibrated = true
        } else {
            compactThreshold = inferred.compactThreshold
            isCalibrated = false
        }

        let title = extractedTitle ?? subagentRole ?? "Session \(sessionID.prefix(8))"
        let resolvedUpdatedAt = QuotaFormatter.parseISO8601Date(activeStep.createdAt)
            ?? QuotaFormatter.parseISO8601Date(latestStepTimestamp)
            ?? updatedAt

        let snapshot = SessionContextSnapshot(
            providerID: .antigravity,
            sessionID: sessionID,
            title: title,
            modelName: modelName,
            usedTokens: usedTokens,
            contextWindowTokens: inferred.window,
            compactThresholdTokens: compactThreshold,
            isWindowEstimated: true,
            isCompactCalibrated: isCalibrated,
            updatedAt: resolvedUpdatedAt,
            isLive: isLive,
            parentSessionID: parentConversationID,
            agentRole: subagentRole,
            agentDescription: extractedTitle,
            isRunning: isRunning
        )
        return AntigravityParsedSession(
            snapshot: snapshot,
            parentConversationID: parentConversationID,
            isSubagent: isSubagent,
            isRunning: isRunning,
            inlineRunningSubagents: inlineRunningSubagents.reversed()
        )
    }

    public static func parseCodexSession(
        headData: Data,
        tailData: Data,
        configuredAutoCompactLimit: Int? = nil,
        sessionID: String,
        updatedAt: Date
    ) -> SessionContextSnapshot? {
        parseCodexSessionDetailed(
            headData: headData,
            tailData: tailData,
            configuredAutoCompactLimit: configuredAutoCompactLimit,
            sessionID: sessionID,
            updatedAt: updatedAt
        )?.snapshot
    }

    public static func parseCodexSessionDetailed(
        headData: Data,
        tailData: Data,
        configuredAutoCompactLimit: Int? = nil,
        sessionID: String,
        updatedAt: Date,
        isLive: Bool = false,
        allowPendingSubagent: Bool = false
    ) -> CodexParsedSession? {
        let decoder = JSONDecoder()

        var cwd: String?
        var modelName: String?
        var parsedThreadID: String?
        var subagentSpawn: CodexSubagentSpawnDTO?
        for line in splitLines(headData) {
            guard !line.isEmpty,
                  let dto = try? decoder.decode(CodexLineDTO.self, from: line) else {
                continue
            }
            if dto.type == "session_meta" {
                if cwd == nil {
                    cwd = dto.payload?.cwd
                }
                if parsedThreadID == nil {
                    parsedThreadID = dto.payload?.id ?? dto.payload?.sessionId
                }
                if subagentSpawn == nil, case .subagent(let spawn) = dto.payload?.source {
                    subagentSpawn = spawn
                }
            }
            if dto.type == "turn_context", let model = dto.payload?.model, !model.isEmpty {
                modelName = model
            }
        }

        var tokenEvent: CodexLineDTO?
        var lifecycleResolved = false
        var isRunning = false
        var latestTimestamp: String?
        for line in splitLines(tailData).reversed() {
            guard !line.isEmpty,
                  let dto = try? decoder.decode(CodexLineDTO.self, from: line) else {
                continue
            }
            if latestTimestamp == nil, let ts = dto.timestamp, !ts.isEmpty {
                latestTimestamp = ts
            }
            if !lifecycleResolved {
                if dto.type == "event_msg", let eventType = dto.payload?.type {
                    if ["task_complete", "turn_aborted", "thread_closed", "shutdown_complete"].contains(eventType) {
                        isRunning = false
                        lifecycleResolved = true
                    } else if ["task_started", "user_message", "agent_message", "item_started", "token_count"].contains(eventType) {
                        isRunning = true
                        lifecycleResolved = true
                    }
                } else if dto.type == "response_item" || dto.type == "token_usage_record" {
                    isRunning = true
                    lifecycleResolved = true
                }
            }
            if dto.type == "session_meta" {
                if parsedThreadID == nil {
                    parsedThreadID = dto.payload?.id ?? dto.payload?.sessionId
                }
                if subagentSpawn == nil, case .subagent(let spawn) = dto.payload?.source {
                    subagentSpawn = spawn
                }
                if cwd == nil {
                    cwd = dto.payload?.cwd
                }
            }
            if dto.type == "turn_context" {
                if modelName == nil, let model = dto.payload?.model, !model.isEmpty {
                    modelName = model
                }
                if cwd == nil, let foundCwd = dto.payload?.cwd, !foundCwd.isEmpty {
                    cwd = foundCwd
                }
            }
            if tokenEvent == nil,
               dto.type == "event_msg",
               dto.payload?.type == "token_count",
               dto.payload?.info?.lastTokenUsage?.inputTokens != nil {
                tokenEvent = dto
            }
            if lifecycleResolved && tokenEvent != nil && modelName != nil && cwd != nil {
                break
            }
        }

        let resolvedThreadID = (parsedThreadID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? parsedThreadID!.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil)
            ?? extractTrailingUUID(from: sessionID)
            ?? sessionID
        let isSubagent = (subagentSpawn != nil)
        let parentThreadID = subagentSpawn?.parentThreadID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRole = subagentSpawn?.agentRole?.trimmingCharacters(in: .whitespacesAndNewlines)
        let agentRole = (trimmedRole?.isEmpty == false) ? trimmedRole : nil
        let trimmedNickname = subagentSpawn?.agentNickname?.trimmingCharacters(in: .whitespacesAndNewlines)
        let spawnPathName = lastNonEmptyPathComponent(subagentSpawn?.agentPath)
        let agentDescription = (trimmedNickname?.isEmpty == false ? trimmedNickname : nil) ?? spawnPathName

        let resolvedTitle: String
        if isSubagent {
            resolvedTitle = (trimmedNickname?.isEmpty == false ? trimmedNickname! : nil)
                ?? spawnPathName
                ?? agentRole
                ?? "Subagent \(resolvedThreadID.prefix(8))"
        } else {
            resolvedTitle = lastNonEmptyPathComponent(cwd) ?? "Codex \(sessionID.prefix(8))"
        }

        guard let tokenEvent,
              let info = tokenEvent.payload?.info,
              let usedTokens = info.lastTokenUsage?.inputTokens,
              usedTokens > 0 else {
            guard isSubagent, allowPendingSubagent, isRunning else {
                return nil
            }
            let inferred = inferModelLimits(
                modelName: modelName,
                providerID: .codex,
                observedUsedTokens: 0
            )
            let defaultThreshold = Int(Double(inferred.window) * 0.90)
            let compactThreshold: Int
            let isCompactCalibrated: Bool
            if let configured = configuredAutoCompactLimit, configured > 0 {
                compactThreshold = min(defaultThreshold, max(10_000, configured))
                isCompactCalibrated = true
            } else {
                compactThreshold = defaultThreshold
                isCompactCalibrated = false
            }
            let resolvedUpdatedAt = QuotaFormatter.parseISO8601Date(latestTimestamp) ?? updatedAt
            let pendingSnapshot = SessionContextSnapshot(
                providerID: .codex,
                sessionID: resolvedThreadID,
                title: resolvedTitle,
                modelName: modelName,
                usedTokens: 0,
                contextWindowTokens: inferred.window,
                compactThresholdTokens: compactThreshold,
                isWindowEstimated: true,
                isCompactCalibrated: isCompactCalibrated,
                updatedAt: resolvedUpdatedAt,
                isLive: true,
                parentSessionID: parentThreadID,
                agentRole: agentRole,
                agentDescription: agentDescription,
                isRunning: true,
                hasContextMetrics: false
            )
            return CodexParsedSession(
                snapshot: pendingSnapshot,
                threadID: resolvedThreadID,
                parentThreadID: parentThreadID,
                isSubagent: true,
                isRunning: true
            )
        }

        let inferred = inferModelLimits(
            modelName: modelName,
            providerID: .codex,
            observedUsedTokens: usedTokens
        )
        let windowTokens = info.modelContextWindow ?? inferred.window
        let isWindowEstimated = (info.modelContextWindow == nil)
        let defaultThreshold = Int(Double(windowTokens) * 0.90)
        let compactThreshold: Int
        let isCompactCalibrated: Bool
        if let configured = configuredAutoCompactLimit, configured > 0 {
            compactThreshold = min(defaultThreshold, max(10_000, configured))
            isCompactCalibrated = true
        } else {
            compactThreshold = defaultThreshold
            isCompactCalibrated = false
        }

        let resolvedUpdatedAt = QuotaFormatter.parseISO8601Date(tokenEvent.timestamp)
            ?? QuotaFormatter.parseISO8601Date(latestTimestamp)
            ?? updatedAt

        let snapshot = SessionContextSnapshot(
            providerID: .codex,
            sessionID: isSubagent ? resolvedThreadID : sessionID,
            title: resolvedTitle,
            modelName: modelName,
            usedTokens: usedTokens,
            contextWindowTokens: windowTokens,
            compactThresholdTokens: compactThreshold,
            isWindowEstimated: isWindowEstimated,
            isCompactCalibrated: isCompactCalibrated,
            updatedAt: resolvedUpdatedAt,
            isLive: isLive,
            parentSessionID: isSubagent ? parentThreadID : nil,
            agentRole: agentRole,
            agentDescription: agentDescription,
            isRunning: isRunning
        )
        return CodexParsedSession(
            snapshot: snapshot,
            threadID: resolvedThreadID,
            parentThreadID: parentThreadID,
            isSubagent: isSubagent,
            isRunning: isRunning
        )
    }

    public static func parseClaudeLiveSessionFile(fromJSONData data: Data) -> ClaudeLiveSessionMetadata? {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sessionID = (root["sessionId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !sessionID.isEmpty else {
            return nil
        }

        let pid: Int32
        if let pidNum = root["pid"] as? NSNumber {
            pid = pidNum.int32Value
        } else if let pidStr = root["pid"] as? String, let parsed = Int32(pidStr) {
            pid = parsed
        } else {
            return nil
        }
        guard pid > 0 else { return nil }

        let cwd = (root["cwd"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (root["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let status = (root["status"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let entrypoint = (root["entrypoint"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        var updatedAt: Date?
        if let rawUpdated = root["updatedAt"] as? NSNumber {
            let val = rawUpdated.doubleValue
            if val.isFinite && val > 0 {
                updatedAt = Date(timeIntervalSince1970: val > 10_000_000_000 ? val / 1000.0 : val)
            }
        } else if let rawUpdatedStr = root["updatedAt"] as? String {
            updatedAt = QuotaFormatter.parseISO8601Date(rawUpdatedStr)
        }

        return ClaudeLiveSessionMetadata(
            pid: pid,
            sessionID: sessionID,
            cwd: cwd?.isEmpty == false ? cwd : nil,
            name: name?.isEmpty == false ? name : nil,
            status: status?.isEmpty == false ? status : nil,
            entrypoint: entrypoint?.isEmpty == false ? entrypoint : nil,
            updatedAt: updatedAt
        )
    }

    public static func parseClaudeSubagentMetadata(fromJSONData data: Data) -> ClaudeSubagentMetadata? {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let agentType = (root["agentType"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = (root["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = (root["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let pickedEffortModel = (root["pickedEffortModel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let spawnDepth = (root["spawnDepth"] as? NSNumber)?.intValue
        let requestShape = (root["requestShape"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finished = parseJSONBool(root["finished"])

        return ClaudeSubagentMetadata(
            agentType: agentType?.isEmpty == false ? agentType : nil,
            description: description?.isEmpty == false ? description : nil,
            model: model?.isEmpty == false ? model : nil,
            pickedEffortModel: pickedEffortModel?.isEmpty == false ? pickedEffortModel : nil,
            spawnDepth: spawnDepth,
            requestShape: requestShape?.isEmpty == false ? requestShape : nil,
            finished: finished
        )
    }

    public static func parseClaudeSubagentSession(
        headData: Data,
        tailData: Data,
        metadata: ClaudeSubagentMetadata?,
        parentSessionID: String,
        agentID: String,
        autoCompactSettings: ClaudeAutoCompactSettings? = nil,
        updatedAt: Date,
        allowPending: Bool = true
    ) -> SessionContextSnapshot? {
        if metadata?.finished == true {
            return nil
        }

        let description = metadata?.description?.trimmingCharacters(in: .whitespacesAndNewlines)
        let agentType = metadata?.agentType?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = (description?.isEmpty == false ? truncateTitle(description!) : nil)
            ?? (agentType?.isEmpty == false ? agentType! : nil)
            ?? agentID
        let scopedSessionID = "\(parentSessionID)/\(agentID)"

        if let parsed = parseClaudeSession(
            headData: headData,
            tailData: tailData,
            autoCompactSettings: autoCompactSettings,
            sessionID: scopedSessionID,
            updatedAt: updatedAt,
            allowSidechain: true,
            isLive: true,
            parentSessionID: parentSessionID,
            agentRole: agentType?.isEmpty == false ? agentType : nil,
            agentDescription: description?.isEmpty == false ? description : nil,
            isRunning: true,
            titleOverride: resolvedTitle
        ) {
            return parsed
        }

        guard allowPending else { return nil }
        let modelName = metadata?.model ?? metadata?.pickedEffortModel
        let inferred = inferModelLimits(
            modelName: modelName,
            providerID: .claude,
            observedUsedTokens: 0
        )
        let compactThreshold: Int
        let isCalibrated: Bool
        if let settings = autoCompactSettings, settings.hasExplicitConfiguration {
            compactThreshold = computeClaudeConfiguredThreshold(
                settings: settings,
                inferredWindow: inferred.window
            )
            isCalibrated = true
        } else {
            compactThreshold = inferred.compactThreshold
            isCalibrated = false
        }

        return SessionContextSnapshot(
            providerID: .claude,
            sessionID: scopedSessionID,
            title: resolvedTitle,
            modelName: modelName,
            usedTokens: 0,
            contextWindowTokens: inferred.window,
            compactThresholdTokens: compactThreshold,
            isWindowEstimated: true,
            isCompactCalibrated: isCalibrated,
            updatedAt: updatedAt,
            isLive: true,
            parentSessionID: parentSessionID,
            agentRole: agentType?.isEmpty == false ? agentType : nil,
            agentDescription: description?.isEmpty == false ? description : nil,
            isRunning: true,
            hasContextMetrics: false
        )
    }

    public static func parseClaudeSession(
        headData: Data,
        tailData: Data,
        calibratedCompactPreTokens: Int? = nil,
        calibratedCompactTimestamp: Date? = nil,
        autoCompactSettings: ClaudeAutoCompactSettings? = nil,
        sessionDirective: ClaudeAutoCompactDirective? = nil,
        sessionID: String,
        updatedAt: Date,
        allowSidechain: Bool = false,
        isLive: Bool = false,
        parentSessionID: String? = nil,
        agentRole: String? = nil,
        agentDescription: String? = nil,
        isRunning: Bool = false,
        titleOverride: String? = nil
    ) -> SessionContextSnapshot? {
        guard let base = parseClaudeHeadAndTail(
            headData: headData,
            tailData: tailData,
            allowSidechain: allowSidechain
        ).metrics else {
            return nil
        }

        return finalizeClaudeSession(
            base: base,
            calibratedCompactPreTokens: calibratedCompactPreTokens,
            calibratedCompactTimestamp: calibratedCompactTimestamp,
            autoCompactSettings: autoCompactSettings,
            sessionDirective: sessionDirective,
            sessionID: sessionID,
            updatedAt: updatedAt,
            isLive: isLive,
            parentSessionID: parentSessionID,
            agentRole: agentRole,
            agentDescription: agentDescription,
            isRunning: isRunning,
            titleOverride: titleOverride
        )
    }

    struct ClaudeHeadAndTailMetrics: Sendable {
        let cwd: String?
        let slug: String?
        let finalUsedTokens: Int
        let matchedModel: String?
        let rawTimestamp: String?
        let tailThresholdEvent: ClaudeTranscriptThresholdEvent?
        let tailPreTokens: Int?
    }

    struct ClaudeHeadAndTailScanResult: Sendable {
        let cwd: String?
        let metrics: ClaudeHeadAndTailMetrics?
    }

    static func parseClaudeHeadAndTail(
        headData: Data,
        tailData: Data,
        allowSidechain: Bool = false
    ) -> ClaudeHeadAndTailScanResult {
        let decoder = JSONDecoder()

        var cwd: String?
        var slug: String?
        for line in splitLines(headData) {
            guard !line.isEmpty,
                  let dto = try? decoder.decode(ClaudeLineDTO.self, from: line) else {
                continue
            }
            if cwd == nil, (allowSidechain || dto.isSidechain != true), let foundCwd = dto.cwd, !foundCwd.isEmpty {
                cwd = foundCwd
            }
            if slug == nil, let foundSlug = dto.slug, !foundSlug.isEmpty {
                slug = foundSlug
            }
            if cwd != nil && slug != nil {
                break
            }
        }

        var matchedEntry: ClaudeLineDTO?
        var matchedUsedTokens = 0
        var matchedModel: String?
        var postCompactBoundary: ClaudeLineDTO?
        var tailThresholdEvent: ClaudeTranscriptThresholdEvent?
        var tailPreTokens: Int?

        for line in splitLines(tailData).reversed() {
            guard !line.isEmpty,
                  let dto = try? decoder.decode(ClaudeLineDTO.self, from: line) else {
                continue
            }
            if !allowSidechain, dto.isSidechain == true {
                continue
            }
            if cwd == nil, let foundCwd = dto.cwd, !foundCwd.isEmpty {
                cwd = foundCwd
            }
            if slug == nil, let foundSlug = dto.slug, !foundSlug.isEmpty {
                slug = foundSlug
            }

            if dto.type == "system",
               dto.subtype == "local_command",
               tailThresholdEvent == nil,
               let parsedDirective = decodeClaudeAutoCompactDirective(from: dto, allowSidechain: allowSidechain) {
                let directiveTS = QuotaFormatter.parseISO8601Date(dto.timestamp)
                tailThresholdEvent = .directive(parsedDirective, timestamp: directiveTS)
                continue
            }

            if dto.type == "system",
               dto.subtype == "compact_boundary",
               let meta = dto.compactMetadata {
                let isManual = meta.trigger?.lowercased() == "manual"
                if !isManual, let pre = meta.preTokens, pre > 50_000 {
                    if tailPreTokens == nil {
                        tailPreTokens = pre
                    }
                    if tailThresholdEvent == nil {
                        let boundaryTS = QuotaFormatter.parseISO8601Date(dto.timestamp)
                        tailThresholdEvent = .compactBoundary(preTokens: pre, timestamp: boundaryTS)
                    }
                }
                if matchedEntry == nil, postCompactBoundary == nil, let post = meta.postTokens, post > 0 {
                    postCompactBoundary = dto
                }
                continue
            }

            if let message = dto.message,
               let model = message.model,
               !model.isEmpty,
               model != "<synthetic>" {
                if matchedModel == nil {
                    matchedModel = model
                }
                if postCompactBoundary == nil,
                   matchedEntry == nil,
                   let usage = message.usage {
                    let totalInput = usage.effectiveContextInputTokens
                    if totalInput > 0 {
                        matchedEntry = dto
                        matchedUsedTokens = totalInput
                    }
                }
            }

            if postCompactBoundary != nil, matchedModel != nil, tailThresholdEvent != nil, cwd != nil {
                break
            }
            if matchedEntry != nil, matchedModel != nil, tailThresholdEvent != nil, cwd != nil {
                break
            }
        }

        let finalUsedTokens: Int
        let rawTimestamp: String?
        if let postCompactBoundary, let postTokens = postCompactBoundary.compactMetadata?.postTokens {
            finalUsedTokens = postTokens
            rawTimestamp = postCompactBoundary.timestamp
        } else if let matchedEntry {
            finalUsedTokens = matchedUsedTokens
            rawTimestamp = matchedEntry.timestamp
        } else {
            let trimmedCwd = cwd?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ClaudeHeadAndTailScanResult(
                cwd: trimmedCwd?.isEmpty == false ? trimmedCwd : nil,
                metrics: nil
            )
        }

        let trimmedCwd = cwd?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedCwd = trimmedCwd?.isEmpty == false ? trimmedCwd : nil
        return ClaudeHeadAndTailScanResult(
            cwd: resolvedCwd,
            metrics: ClaudeHeadAndTailMetrics(
                cwd: resolvedCwd,
                slug: slug,
                finalUsedTokens: finalUsedTokens,
                matchedModel: matchedModel,
                rawTimestamp: rawTimestamp,
                tailThresholdEvent: tailThresholdEvent,
                tailPreTokens: tailPreTokens
            )
        )
    }

    static func finalizeClaudeSession(
        base: ClaudeHeadAndTailMetrics,
        calibratedCompactPreTokens: Int? = nil,
        calibratedCompactTimestamp: Date? = nil,
        autoCompactSettings: ClaudeAutoCompactSettings? = nil,
        sessionDirective: ClaudeAutoCompactDirective? = nil,
        sessionID: String,
        updatedAt: Date,
        isLive: Bool = false,
        parentSessionID: String? = nil,
        agentRole: String? = nil,
        agentDescription: String? = nil,
        isRunning: Bool = false,
        titleOverride: String? = nil
    ) -> SessionContextSnapshot {
        let finalUsedTokens = base.finalUsedTokens
        let rawTimestamp = base.rawTimestamp
        let matchedModel = base.matchedModel
        let cwd = base.cwd
        let slug = base.slug
        let tailThresholdEvent = base.tailThresholdEvent
        let tailPreTokens = base.tailPreTokens

        let resolvedDirective: ClaudeAutoCompactDirective?
        let calibratedPre: Int?
        let resolvedCalibratedTimestamp: Date?
        switch tailThresholdEvent {
        case .directive(let dir, _):
            resolvedDirective = dir
            calibratedPre = nil
            resolvedCalibratedTimestamp = nil
        case .compactBoundary(let pre, let ts):
            resolvedDirective = nil
            calibratedPre = pre
            resolvedCalibratedTimestamp = ts
        case .none:
            resolvedDirective = sessionDirective
            calibratedPre = sessionDirective == nil ? (tailPreTokens ?? calibratedCompactPreTokens) : nil
            resolvedCalibratedTimestamp = sessionDirective == nil ? calibratedCompactTimestamp : nil
        }

        let effectiveObservedMax = max(finalUsedTokens, calibratedPre ?? 0)
        let inferred = inferModelLimits(
            modelName: matchedModel,
            providerID: .claude,
            observedUsedTokens: effectiveObservedMax
        )

        let compactThreshold: Int
        let isCalibrated: Bool
        if let resolvedDirective {
            switch resolvedDirective {
            case .off:
                compactThreshold = inferred.window
            case .auto(let nearTokens):
                let defaultAutoWindow = inferred.window >= 1_000_000
                    ? claudeDefault1MAutoCompactWindow
                    : inferred.window
                let targetWindow = nearTokens.map { min(inferred.window, max(50_000, $0)) } ?? defaultAutoWindow
                compactThreshold = max(50_000, targetWindow - claudeAutoCompactBufferTokens)
            case .window(let explicitWindow):
                let clampedWindow = min(inferred.window, max(50_000, explicitWindow))
                compactThreshold = max(50_000, clampedWindow - claudeAutoCompactBufferTokens)
            }
            isCalibrated = true
        } else if let settings = autoCompactSettings, settings.hasExplicitConfiguration {
            let configuredThreshold = computeClaudeConfiguredThreshold(
                settings: settings,
                inferredWindow: inferred.window
            )
            if let calibratedPre,
               calibratedPre > 0,
               finalUsedTokens <= calibratedPre + 50_000,
               let calibratedTS = resolvedCalibratedTimestamp,
               let settingsTS = settings.modifiedAt,
               calibratedTS > settingsTS,
               abs(calibratedPre - configuredThreshold) <= 75_000 {
                compactThreshold = calibratedPre
            } else {
                compactThreshold = configuredThreshold
            }
            isCalibrated = true
        } else if let calibratedPre, calibratedPre > 0, finalUsedTokens <= calibratedPre + 50_000 {
            compactThreshold = calibratedPre
            isCalibrated = true
        } else {
            compactThreshold = inferred.compactThreshold
            isCalibrated = false
        }

        let trimmedOverride = titleOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (trimmedOverride?.isEmpty == false ? trimmedOverride! : nil)
            ?? lastNonEmptyPathComponent(cwd)
            ?? (slug?.isEmpty == false ? slug! : nil)
            ?? "Claude \(sessionID.prefix(8))"
        let resolvedUpdatedAt = QuotaFormatter.parseISO8601Date(rawTimestamp) ?? updatedAt

        return SessionContextSnapshot(
            providerID: .claude,
            sessionID: sessionID,
            title: title,
            modelName: matchedModel,
            usedTokens: finalUsedTokens,
            contextWindowTokens: inferred.window,
            compactThresholdTokens: compactThreshold,
            isWindowEstimated: true,
            isCompactCalibrated: isCalibrated,
            updatedAt: resolvedUpdatedAt,
            isLive: isLive,
            parentSessionID: parentSessionID,
            agentRole: agentRole,
            agentDescription: agentDescription,
            isRunning: isRunning
        )
    }

    private static func computeClaudeConfiguredThreshold(
        settings: ClaudeAutoCompactSettings,
        inferredWindow: Int
    ) -> Int {
        if case .off = settings.directive {
            return inferredWindow
        }

        let targetWindow: Int
        switch settings.directive {
        case .auto(let nearTokens):
            let defaultAuto = inferredWindow >= 1_000_000 ? claudeDefault1MAutoCompactWindow : inferredWindow
            targetWindow = nearTokens.map { min(inferredWindow, max(50_000, $0)) } ?? defaultAuto
        case .window(let explicitWindow):
            targetWindow = min(inferredWindow, max(50_000, explicitWindow))
        case .off:
            return inferredWindow
        case .none:
            let defaultAuto = inferredWindow >= 1_000_000 ? claudeDefault1MAutoCompactWindow : inferredWindow
            targetWindow = settings.autoCompactWindowTokens.map { min(inferredWindow, max(50_000, $0)) } ?? defaultAuto
        }

        let bufferedLimit = max(50_000, targetWindow - claudeAutoCompactBufferTokens)
        if let pct = settings.autoCompactPercentOverride, pct >= 1, pct <= 100 {
            return min(bufferedLimit, max(50_000, Int(Double(targetWindow) * (pct / 100.0))))
        }
        return bufferedLimit
    }

    public static func extractClaudeWorkingDirectory(headData: Data, tailData: Data) -> String? {
        let decoder = JSONDecoder()
        for line in splitLines(headData) {
            guard !line.isEmpty,
                  let dto = try? decoder.decode(ClaudeLineDTO.self, from: line),
                  dto.isSidechain != true,
                  let cwd = dto.cwd?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !cwd.isEmpty else {
                continue
            }
            return cwd
        }
        for line in splitLines(tailData).reversed() {
            guard !line.isEmpty,
                  let dto = try? decoder.decode(ClaudeLineDTO.self, from: line),
                  dto.isSidechain != true,
                  let cwd = dto.cwd?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !cwd.isEmpty else {
                continue
            }
            return cwd
        }
        return nil
    }

    public static func decodeClaudeAutoCompactDirectiveIfPresent(from line: Data) -> ClaudeAutoCompactDirective? {
        guard !line.isEmpty,
              let dto = try? JSONDecoder().decode(ClaudeLineDTO.self, from: line) else {
            return nil
        }
        return decodeClaudeAutoCompactDirective(from: dto, allowSidechain: false)
    }

    public static func decodeClaudeTranscriptThresholdEventIfPresent(
        from line: Data
    ) -> ClaudeTranscriptThresholdEvent? {
        decodeClaudeTranscriptThresholdEvent(from: line, decoder: JSONDecoder())
    }

    static func decodeClaudeTranscriptThresholdEvent(
        from line: Data,
        decoder: JSONDecoder
    ) -> ClaudeTranscriptThresholdEvent? {
        guard !line.isEmpty,
              let dto = try? decoder.decode(ClaudeLineDTO.self, from: line),
              dto.isSidechain != true,
              dto.type == "system" else {
            return nil
        }

        let timestamp = QuotaFormatter.parseISO8601Date(dto.timestamp)
        if dto.subtype == "local_command",
           let directive = decodeClaudeAutoCompactDirective(from: dto, allowSidechain: false) {
            return .directive(directive, timestamp: timestamp)
        }
        if dto.subtype == "compact_boundary",
           dto.compactMetadata?.trigger?.lowercased() != "manual",
           let preTokens = dto.compactMetadata?.preTokens,
           preTokens > 50_000 {
            return .compactBoundary(preTokens: preTokens, timestamp: timestamp)
        }
        return nil
    }

    private static func decodeClaudeAutoCompactDirective(
        from dto: ClaudeLineDTO,
        allowSidechain: Bool = false
    ) -> ClaudeAutoCompactDirective? {
        guard (allowSidechain || dto.isSidechain != true),
              dto.type == "system",
              dto.subtype == "local_command",
              let rawCommand = dto.commandRun?.command?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              rawCommand == "autocompact" || rawCommand == "/autocompact" else {
            return nil
        }

        let strippedContent = dto.content.map(stripXMLTags) ?? ""
        let lowerContent = strippedContent.lowercased()
        let nearTokens = extractTokenCount(afterAnyPrefix: ["near ", "window of ", "window: ", "window ", "set to "], in: lowerContent)

        if let rawArgs = dto.commandRun?.args {
            let scopeKeywords: Set<String> = ["all", "global", "project", "local", "session"]
            let argTokens = rawArgs
                .split(whereSeparator: \.isWhitespace)
                .map { String($0).lowercased() }
                .filter { !scopeKeywords.contains($0) }

            if let valueToken = argTokens.first {
                if valueToken == "auto" || valueToken == "default" {
                    return .auto(targetWindowTokens: nearTokens)
                }
                if let parsed = parseAutoCompactSettingValue(valueToken, scaleBareSmallIntegers: true) {
                    return parsed
                }
            }
        }

        if lowerContent.contains("is off") || lowerContent.contains("disabled") {
            return .off
        }
        if lowerContent.contains("on auto") {
            return .auto(targetWindowTokens: nearTokens)
        }
        if let explicit = nearTokens {
            return .window(explicit)
        }
        return nil
    }

    private static func extractTokenCount(afterAnyPrefix prefixes: [String], in lowerText: String) -> Int? {
        for prefix in prefixes {
            guard let range = lowerText.range(of: prefix) else { continue }
            let remainder = lowerText[range.upperBound...].trimmingCharacters(in: .whitespaces)
            let tokenSlice = remainder.prefix { ch in
                ch.isNumber || ch == "." || ch == "," || ch == "_" || ch == "k" || ch == "m"
            }
            if !tokenSlice.isEmpty,
               let parsed = parseTokenCountString(String(tokenSlice)),
               parsed >= 50_000 {
                return parsed
            }
        }
        return nil
    }

    static func decodeCheckpointTokensIfPresent(from line: Data) -> Int? {
        decodeCheckpointTokens(from: line, decoder: JSONDecoder())
    }

    static func decodeCheckpointTokens(from line: Data, decoder: JSONDecoder) -> Int? {
        guard let dto = try? decoder.decode(AntigravityLineDTO.self, from: line),
              dto.type == "CHECKPOINT" else {
            return nil
        }
        let tokens = (dto.inputTokens ?? 0) + (dto.cacheReadTokens ?? 0)
        return tokens > 50_000 ? tokens : nil
    }

    static func decodeAntigravityPlannerTokensIfPresent(from line: Data) -> Int? {
        decodeAntigravityPlannerTokens(from: line, decoder: JSONDecoder())
    }

    static func decodeAntigravityPlannerTokens(from line: Data, decoder: JSONDecoder) -> Int? {
        guard let dto = try? decoder.decode(AntigravityLineDTO.self, from: line),
              dto.type == "PLANNER_RESPONSE" else {
            return nil
        }
        let tokens = (dto.inputTokens ?? 0) + (dto.cacheReadTokens ?? 0)
        return tokens > 50_000 ? tokens : nil
    }

    static func decodeClaudeCompactPreTokensIfPresent(from line: Data) -> Int? {
        decodeClaudeCompactPreTokens(from: line, decoder: JSONDecoder())
    }

    static func decodeClaudeCompactPreTokens(from line: Data, decoder: JSONDecoder) -> Int? {
        guard let dto = try? decoder.decode(ClaudeLineDTO.self, from: line),
              dto.isSidechain != true,
              dto.type == "system",
              dto.subtype == "compact_boundary",
              dto.compactMetadata?.trigger?.lowercased() != "manual",
              let preTokens = dto.compactMetadata?.preTokens,
              preTokens > 50_000 else {
            return nil
        }
        return preTokens
    }

    private static func extractAntigravityTitle(from headData: Data) -> String? {
        let decoder = JSONDecoder()
        for line in splitLines(headData) {
            guard !line.isEmpty,
                  let dto = try? decoder.decode(AntigravityLineDTO.self, from: line),
                  dto.type == "USER_INPUT",
                  let rawContent = dto.content else {
                continue
            }

            if rawContent.contains("<CONTEXT_SUMMARY>") {
                continue
            }

            let stripped = stripXMLTags(rawContent)
            let collapsed = stripped
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard !collapsed.isEmpty else { continue }
            return truncateTitle(collapsed)
        }
        return nil
    }

    private static func isAntigravityRunningStatus(_ status: String?) -> Bool {
        guard let upper = status?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() else {
            return false
        }
        return upper == "RUNNING" || upper == "IN_PROGRESS" || upper == "PENDING"
    }

    private static func extractAntigravityInlineSubagentInfo(from content: String) -> (role: String?, typeName: String?) {
        let role = extractQuotedField(named: "Role", in: content)
            ?? extractQuotedField(named: "role", in: content)
        let typeName = extractQuotedField(named: "TypeName", in: content)
            ?? extractQuotedField(named: "type_name", in: content)
        return (role, typeName)
    }

    private static func extractQuotedField(named fieldName: String, in text: String) -> String? {
        let patterns = [
            "\"\(fieldName)\":\"",
            "\"\(fieldName)\": \"",
            "\\\"\(fieldName)\\\":\\\"",
            "\\\"\(fieldName)\\\": \\\""
        ]
        for pattern in patterns {
            guard let startRange = text.range(of: pattern) else { continue }
            let after = text[startRange.upperBound...]
            var value = ""
            var escaped = false
            for ch in after {
                if escaped {
                    value.append(ch)
                    escaped = false
                    continue
                }
                if ch == "\\" {
                    escaped = true
                    continue
                }
                if ch == "\"" {
                    break
                }
                value.append(ch)
                if value.count >= 120 {
                    break
                }
            }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }

    static func extractTrailingUUID(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 36 else { return nil }
        let suffix = String(trimmed.suffix(36))
        guard UUID(uuidString: suffix) != nil else { return nil }
        return suffix.lowercased()
    }

    static func truncateTitle(_ text: String, maxLength: Int = 44) -> String {
        let collapsed = text
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard collapsed.count > maxLength else {
            return collapsed
        }
        let prefixCount = max(1, maxLength - 1)
        return String(collapsed.prefix(prefixCount)) + "…"
    }

    private static func stripXMLTags(_ input: String) -> String {
        var result = ""
        result.reserveCapacity(input.count)
        var insideTag = false
        for char in input {
            if char == "<" {
                insideTag = true
                continue
            }
            if char == ">", insideTag {
                insideTag = false
                result.append(" ")
                continue
            }
            if !insideTag {
                result.append(char)
            }
        }
        return result
    }

    static func lastNonEmptyPathComponent(_ path: String?) -> String? {
        guard let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        let component = URL(fileURLWithPath: trimmed).lastPathComponent
        return component.isEmpty || component == "/" ? nil : component
    }

    static func splitLines(_ data: Data) -> [Data] {
        guard !data.isEmpty else { return [] }
        return data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
    }
}

/// Lightweight, read-only scanner reading active session context metrics from local transcript tails.
public struct LocalSessionContextScanner: Sendable {
    private struct AntigravitySessionCacheEntry: Sendable {
        let fileSize: UInt64
        let modifiedAt: Date
        let allowPending: Bool
        let checkpointTokens: Int?
        let parsed: AntigravityParsedSession?
    }

    private struct CheckpointCacheEntry: Sendable {
        let fileSize: UInt64
        let modifiedAt: Date
        let tokens: Int?
    }

    private struct CodexConfigCacheEntry: Sendable {
        let fileSize: UInt64
        let modifiedAt: Date
        let limit: Int?
    }

    private struct CodexSessionCacheEntry: Sendable {
        let fileSize: UInt64
        let modifiedAt: Date
        let configuredAutoCompactLimit: Int?
        let parsed: CodexParsedSession?
    }

    private struct ClaudeLiveFileCacheEntry: Sendable {
        let fileSize: UInt64
        let modifiedAt: Date
        let metadata: ClaudeLiveSessionMetadata?
    }

    private struct ClaudeSettingsFileCacheEntry: Sendable {
        let fileSize: UInt64
        let modifiedAt: Date
        let parsed: ClaudeAutoCompactSettings
    }

    private struct ClaudeThresholdCacheEntry: Sendable {
        let fileSize: UInt64
        let modifiedAt: Date
        let event: ClaudeTranscriptThresholdEvent?
    }

    private struct ClaudeSessionCacheEntry: Sendable {
        let fileSize: UInt64
        let modifiedAt: Date
        let result: SessionContextParser.ClaudeHeadAndTailScanResult
    }

    private final class ScanCache: @unchecked Sendable {
        static let maxEntriesPerProvider = 64

        struct State: Sendable {
            var antigravitySessions: [String: AntigravitySessionCacheEntry] = [:]
            var antigravityCheckpoints: [String: CheckpointCacheEntry] = [:]
            var codexConfig: CodexConfigCacheEntry?
            var codexSessions: [String: CodexSessionCacheEntry] = [:]
            var claudeLiveFiles: [String: ClaudeLiveFileCacheEntry] = [:]
            var claudeSettingsFiles: [String: ClaudeSettingsFileCacheEntry] = [:]
            var claudeThresholds: [String: ClaudeThresholdCacheEntry] = [:]
            var claudeSessions: [String: ClaudeSessionCacheEntry] = [:]
        }

        private let lock = OSAllocatedUnfairLock(initialState: State())

        func withState<T>(_ body: (inout State) -> T) -> T {
            lock.withLockUnchecked(body)
        }

        static func pruneDictionary<T>(
            _ dict: inout [String: T],
            keeping seenPaths: Set<String>,
            maxCount: Int = maxEntriesPerProvider,
            dateOf: (T) -> Date
        ) {
            dict = dict.filter { seenPaths.contains($0.key) }
            if dict.count > maxCount {
                let ordered = dict.sorted { dateOf($0.value) > dateOf($1.value) }
                dict = Dictionary(uniqueKeysWithValues: ordered.prefix(maxCount).map { ($0.key, $0.value) })
            }
        }
    }

    private let antigravityBrainDirectory: URL
    private let codexSessionsDirectory: URL
    private let codexConfigURL: URL
    private let claudeProjectsDirectory: URL
    private let claudeSettingsDirectory: URL
    private let claudeSessionsDirectory: URL
    let copilotSessionStateDirectory: URL?
    let openCodeDatabaseURL: URL?
    let geminiTmpDirectory: URL?
    private let environment: [String: String]
    let activeSessionWindow: TimeInterval
    let subagentRunningWindow: TimeInterval
    let maxSessionsPerProvider: Int
    let maxSubagentsPerSession: Int
    private let isProcessAlive: @Sendable (Int32) -> Bool
    private let scanCache = ScanCache()

    public init(
        antigravityBrainDirectory: URL? = nil,
        codexSessionsDirectory: URL? = nil,
        codexConfigURL: URL? = nil,
        claudeProjectsDirectory: URL? = nil,
        claudeSettingsDirectory: URL? = nil,
        claudeSessionsDirectory: URL? = nil,
        copilotSessionStateDirectory: URL? = nil,
        openCodeDatabaseURL: URL? = nil,
        geminiTmpDirectory: URL? = nil,
        environment: [String: String]? = nil,
        activeSessionWindow: TimeInterval = 30 * 60,
        subagentRunningWindow: TimeInterval = 10 * 60,
        maxSessionsPerProvider: Int = 8,
        maxSubagentsPerSession: Int = 12,
        isProcessAlive: @escaping @Sendable (Int32) -> Bool = LocalSessionContextScanner.defaultProcessIsAlive
    ) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let isDefaultHostInit = (
            antigravityBrainDirectory == nil &&
            codexSessionsDirectory == nil &&
            claudeProjectsDirectory == nil
        )

        self.antigravityBrainDirectory = antigravityBrainDirectory
            ?? home.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
        self.codexSessionsDirectory = codexSessionsDirectory
            ?? home.appendingPathComponent(".codex/sessions", isDirectory: true)
        if let codexConfigURL {
            self.codexConfigURL = codexConfigURL
        } else if let codexSessionsDirectory {
            self.codexConfigURL = codexSessionsDirectory
                .deletingLastPathComponent()
                .appendingPathComponent("config.toml", isDirectory: false)
        } else {
            self.codexConfigURL = home.appendingPathComponent(".codex/config.toml", isDirectory: false)
        }
        self.claudeProjectsDirectory = claudeProjectsDirectory
            ?? home.appendingPathComponent(".claude/projects", isDirectory: true)
        if let claudeSettingsDirectory {
            self.claudeSettingsDirectory = claudeSettingsDirectory
        } else if let claudeProjectsDirectory {
            self.claudeSettingsDirectory = claudeProjectsDirectory.deletingLastPathComponent()
        } else {
            self.claudeSettingsDirectory = home.appendingPathComponent(".claude", isDirectory: true)
        }
        if let claudeSessionsDirectory {
            self.claudeSessionsDirectory = claudeSessionsDirectory
        } else {
            self.claudeSessionsDirectory = self.claudeSettingsDirectory.appendingPathComponent("sessions", isDirectory: true)
        }

        self.copilotSessionStateDirectory = copilotSessionStateDirectory
            ?? (isDefaultHostInit ? home.appendingPathComponent(".copilot/session-state", isDirectory: true) : nil)
        self.openCodeDatabaseURL = openCodeDatabaseURL
            ?? (isDefaultHostInit ? home.appendingPathComponent(".local/share/opencode/opencode.db", isDirectory: false) : nil)
        self.geminiTmpDirectory = geminiTmpDirectory
            ?? (isDefaultHostInit ? home.appendingPathComponent(".gemini/tmp", isDirectory: true) : nil)

        if let environment {
            self.environment = environment
        } else if claudeProjectsDirectory == nil {
            self.environment = ProcessInfo.processInfo.environment
        } else {
            self.environment = [:]
        }
        self.activeSessionWindow = max(60, activeSessionWindow)
        self.subagentRunningWindow = max(30, subagentRunningWindow)
        self.maxSessionsPerProvider = max(1, maxSessionsPerProvider)
        self.maxSubagentsPerSession = max(1, maxSubagentsPerSession)
        self.isProcessAlive = isProcessAlive
    }

    public static func defaultProcessIsAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        if Darwin.kill(pid, 0) == 0 {
            return true
        }
        return errno == EPERM
    }

    public func scanActiveSessions(now: Date = Date()) -> [SessionContextSnapshot] {
        var collected: [SessionContextSnapshot] = []
        collected.append(contentsOf: scanActiveAntigravitySessions(now: now))
        collected.append(contentsOf: scanActiveCodexSessions(now: now))
        collected.append(contentsOf: scanActiveClaudeSessions(now: now))
        collected.append(contentsOf: scanActiveCopilotSessions(now: now))
        collected.append(contentsOf: scanActiveOpenCodeSessions(now: now))
        collected.append(contentsOf: scanActiveGeminiCLISessions(now: now))
        return collected.sorted { lhs, rhs in
            if lhs.isLive != rhs.isLive {
                return lhs.isLive
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    private func scanActiveAntigravitySessions(now: Date) -> [SessionContextSnapshot] {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: antigravityBrainDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            scanCache.withState {
                $0.antigravitySessions.removeAll(keepingCapacity: false)
                $0.antigravityCheckpoints.removeAll(keepingCapacity: false)
            }
            return []
        }

        struct AntigravityCandidate {
            let url: URL
            let standardizedPath: String
            let fileSize: UInt64
            let updatedAt: Date
        }

        let candidates: [AntigravityCandidate] = entries.compactMap { folderURL in
            let transcriptURL = folderURL
                .appendingPathComponent(".system_generated", isDirectory: true)
                .appendingPathComponent("logs", isDirectory: true)
                .appendingPathComponent("transcript.jsonl", isDirectory: false)
            guard let metadata = fileMetadata(of: transcriptURL) else { return nil }
            return AntigravityCandidate(
                url: transcriptURL,
                standardizedPath: transcriptURL.standardizedFileURL.path,
                fileSize: metadata.fileSize,
                updatedAt: metadata.modifiedAt
            )
        }
        .sorted { $0.updatedAt > $1.updatedAt }

        let scanLimit = max(24, maxSessionsPerProvider * 3)
        let selectedCandidates = Array(candidates.prefix(scanLimit))
        let seenPaths = Set(selectedCandidates.map(\.standardizedPath))

        struct ParsedAntigravityCandidate {
            let candidate: AntigravityCandidate
            let allowPending: Bool
            var parsed: AntigravityParsedSession
            var appliedCheckpointTokens: Int?
        }

        var parents: [ParsedAntigravityCandidate] = []
        var childrenByParent: [String: [ParsedAntigravityCandidate]] = [:]

        for (index, candidate) in selectedCandidates.enumerated() {
            autoreleasepool {
                let allowPending = (index == 0) && (now.timeIntervalSince(candidate.updatedAt) < 300)
                let cachedEntry = scanCache.withState { $0.antigravitySessions[candidate.standardizedPath] }
                let parsedOpt: AntigravityParsedSession?
                let appliedCheckpoint: Int?

                if let cachedEntry,
                   cachedEntry.fileSize == candidate.fileSize,
                   cachedEntry.modifiedAt == candidate.updatedAt,
                   cachedEntry.allowPending == allowPending {
                    parsedOpt = cachedEntry.parsed
                    appliedCheckpoint = cachedEntry.checkpointTokens
                } else {
                    let headData = Self.readHeadData(url: candidate.url)
                    let tailData = Self.readTailData(url: candidate.url)
                    let sessionID = candidate.url
                        .deletingLastPathComponent()
                        .deletingLastPathComponent()
                        .deletingLastPathComponent()
                        .lastPathComponent

                    parsedOpt = SessionContextParser.parseAntigravityTranscriptDetailed(
                        headData: headData,
                        tailData: tailData,
                        calibratedCheckpointTokens: nil,
                        sessionID: sessionID,
                        updatedAt: candidate.updatedAt,
                        allowPendingNewSession: allowPending
                    )
                    appliedCheckpoint = nil
                    scanCache.withState {
                        $0.antigravitySessions[candidate.standardizedPath] = AntigravitySessionCacheEntry(
                            fileSize: candidate.fileSize,
                            modifiedAt: candidate.updatedAt,
                            allowPending: allowPending,
                            checkpointTokens: nil,
                            parsed: parsedOpt
                        )
                    }
                }

                guard let parsed = parsedOpt else { return }
                let wrapped = ParsedAntigravityCandidate(
                    candidate: candidate,
                    allowPending: allowPending,
                    parsed: parsed,
                    appliedCheckpointTokens: appliedCheckpoint
                )
                if parsed.isSubagent {
                    if parsed.isRunning,
                       now.timeIntervalSince(parsed.snapshot.updatedAt) <= subagentRunningWindow,
                       let parentID = parsed.parentConversationID?.lowercased(),
                       !parentID.isEmpty {
                        childrenByParent[parentID, default: []].append(wrapped)
                    }
                } else {
                    parents.append(wrapped)
                }
            }
        }

        scanCache.withState { state in
            ScanCache.pruneDictionary(&state.antigravitySessions, keeping: seenPaths, dateOf: \.modifiedAt)
            ScanCache.pruneDictionary(&state.antigravityCheckpoints, keeping: seenPaths, dateOf: \.modifiedAt)
        }

        guard !parents.isEmpty else { return [] }

        func resolveCheckpointCalibration(for item: ParsedAntigravityCandidate) -> AntigravityParsedSession {
            let path = item.candidate.standardizedPath
            let fileSize = item.candidate.fileSize
            let modifiedAt = item.candidate.updatedAt

            let checkpointTokens: Int?
            if let cachedCP = scanCache.withState({ $0.antigravityCheckpoints[path] }),
               cachedCP.fileSize == fileSize,
               cachedCP.modifiedAt == modifiedAt {
                checkpointTokens = cachedCP.tokens
            } else {
                let scanned = Self.findLatestAntigravityCheckpointTokens(url: item.candidate.url)
                scanCache.withState {
                    $0.antigravityCheckpoints[path] = CheckpointCacheEntry(
                        fileSize: fileSize,
                        modifiedAt: modifiedAt,
                        tokens: scanned
                    )
                }
                checkpointTokens = scanned
            }

            guard let checkpointTokens,
                  checkpointTokens > 0,
                  item.appliedCheckpointTokens != checkpointTokens else {
                return item.parsed
            }

            let headData = Self.readHeadData(url: item.candidate.url)
            let tailData = Self.readTailData(url: item.candidate.url)
            let updatedParsed = SessionContextParser.parseAntigravityTranscriptDetailed(
                headData: headData,
                tailData: tailData,
                calibratedCheckpointTokens: checkpointTokens,
                sessionID: item.parsed.snapshot.sessionID,
                updatedAt: modifiedAt,
                allowPendingNewSession: item.allowPending
            ) ?? item.parsed

            scanCache.withState {
                $0.antigravitySessions[path] = AntigravitySessionCacheEntry(
                    fileSize: fileSize,
                    modifiedAt: modifiedAt,
                    allowPending: item.allowPending,
                    checkpointTokens: checkpointTokens,
                    parsed: updatedParsed
                )
            }
            return updatedParsed
        }

        func attachAntigravityChildren(
            parentID: String,
            inlineSubagents: [SessionContextSnapshot],
            visited: Set<String>
        ) -> [SessionContextSnapshot] {
            let key = parentID.lowercased()
            let directChildren = (childrenByParent[key] ?? [])
                .sorted { $0.parsed.snapshot.updatedAt > $1.parsed.snapshot.updatedAt }
                .prefix(maxSubagentsPerSession)

            var result: [SessionContextSnapshot] = []
            for childItem in directChildren {
                let childKey = childItem.parsed.snapshot.sessionID.lowercased()
                guard !visited.contains(childKey) else { continue }
                var nextVisited = visited
                nextVisited.insert(childKey)
                let calibratedChild = resolveCheckpointCalibration(for: childItem)
                let nested = attachAntigravityChildren(
                    parentID: calibratedChild.snapshot.sessionID,
                    inlineSubagents: [],
                    visited: nextVisited
                )
                result.append(calibratedChild.snapshot.updating(isLive: true, isRunning: true, subagents: nested))
            }

            for inlineChild in inlineSubagents where result.count < maxSubagentsPerSession {
                let alreadyTracked = result.contains { existing in
                    if let role = inlineChild.agentRole,
                       existing.agentRole?.caseInsensitiveCompare(role) == .orderedSame {
                        return true
                    }
                    return existing.title.caseInsensitiveCompare(inlineChild.title) == .orderedSame
                }
                if !alreadyTracked {
                    result.append(inlineChild)
                }
            }
            return result
        }

        var activeParents: [SessionContextSnapshot] = []
        for parentItem in parents {
            let parentID = parentItem.parsed.snapshot.sessionID
            let isRecentlyUpdated = now.timeIntervalSince(parentItem.parsed.snapshot.updatedAt) <= activeSessionWindow
            let hasDirectChildren = !(childrenByParent[parentID.lowercased()] ?? []).isEmpty
            let hasInlineChildren = !parentItem.parsed.inlineRunningSubagents.isEmpty
            guard isRecentlyUpdated || hasDirectChildren || hasInlineChildren else {
                continue
            }

            let calibratedParent = resolveCheckpointCalibration(for: parentItem)
            let attached = attachAntigravityChildren(
                parentID: parentID,
                inlineSubagents: calibratedParent.inlineRunningSubagents,
                visited: [parentID.lowercased()]
            )
            if isRecentlyUpdated || !attached.isEmpty {
                activeParents.append(
                    calibratedParent.snapshot.updating(isLive: true, subagents: attached)
                )
            }
        }

        if !activeParents.isEmpty {
            return Array(
                activeParents
                    .sorted { $0.updatedAt > $1.updatedAt }
                    .prefix(maxSessionsPerProvider)
            )
        }

        if let latestItem = parents.max(by: { $0.parsed.snapshot.updatedAt < $1.parsed.snapshot.updatedAt }) {
            let calibratedLatest = resolveCheckpointCalibration(for: latestItem)
            return [calibratedLatest.snapshot.updating(isLive: false, subagents: [])]
        }
        return []
    }

    private func scanActiveCodexSessions(now: Date) -> [SessionContextSnapshot] {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: codexSessionsDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            scanCache.withState { $0.codexSessions.removeAll(keepingCapacity: false) }
            return []
        }

        struct CodexCandidate {
            let url: URL
            let standardizedPath: String
            let fileSize: UInt64
            let updatedAt: Date
        }

        var candidates: [CodexCandidate] = []
        while let url = enumerator.nextObject() as? URL {
            guard url.pathExtension.lowercased() == "jsonl",
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  values.isRegularFile == true,
                  let updatedAt = values.contentModificationDate else {
                continue
            }
            let fileSize = UInt64(max(0, values.fileSize ?? 0))
            candidates.append(
                CodexCandidate(
                    url: url,
                    standardizedPath: url.standardizedFileURL.path,
                    fileSize: fileSize,
                    updatedAt: updatedAt
                )
            )
        }
        candidates.sort { $0.updatedAt > $1.updatedAt }

        let configuredAutoCompactLimit = loadCodexAutoCompactLimit()
        let scanLimit = max(32, maxSessionsPerProvider * 4)
        let selectedCandidates = Array(candidates.prefix(scanLimit))
        let seenPaths = Set(selectedCandidates.map(\.standardizedPath))

        var parents: [CodexParsedSession] = []
        var childrenByParentThread: [String: [CodexParsedSession]] = [:]

        for candidate in selectedCandidates {
            autoreleasepool {
                let cached = scanCache.withState { $0.codexSessions[candidate.standardizedPath] }
                let parsedOpt: CodexParsedSession?

                if let cached,
                   cached.fileSize == candidate.fileSize,
                   cached.modifiedAt == candidate.updatedAt,
                   cached.configuredAutoCompactLimit == configuredAutoCompactLimit {
                    parsedOpt = cached.parsed
                } else {
                    let headData = Self.readHeadData(url: candidate.url, maxBytes: 64 * 1024)
                    let tailData = Self.readTailData(url: candidate.url)
                    let sessionID = candidate.url.deletingPathExtension().lastPathComponent
                    parsedOpt = SessionContextParser.parseCodexSessionDetailed(
                        headData: headData,
                        tailData: tailData,
                        configuredAutoCompactLimit: configuredAutoCompactLimit,
                        sessionID: sessionID,
                        updatedAt: candidate.updatedAt,
                        allowPendingSubagent: true
                    )
                    scanCache.withState {
                        $0.codexSessions[candidate.standardizedPath] = CodexSessionCacheEntry(
                            fileSize: candidate.fileSize,
                            modifiedAt: candidate.updatedAt,
                            configuredAutoCompactLimit: configuredAutoCompactLimit,
                            parsed: parsedOpt
                        )
                    }
                }

                guard let parsed = parsedOpt else { return }
                if parsed.isSubagent {
                    if parsed.isRunning,
                       now.timeIntervalSince(parsed.snapshot.updatedAt) <= subagentRunningWindow,
                       let parentThreadID = parsed.parentThreadID?.lowercased(),
                       !parentThreadID.isEmpty {
                        childrenByParentThread[parentThreadID, default: []].append(parsed)
                    }
                } else {
                    parents.append(parsed)
                }
            }
        }

        scanCache.withState { state in
            ScanCache.pruneDictionary(&state.codexSessions, keeping: seenPaths, dateOf: \.modifiedAt)
        }

        guard !parents.isEmpty else { return [] }

        func attachCodexChildren(parentThreadID: String, visited: Set<String>) -> [SessionContextSnapshot] {
            let key = parentThreadID.lowercased()
            let directChildren = (childrenByParentThread[key] ?? [])
                .sorted { $0.snapshot.updatedAt > $1.snapshot.updatedAt }
                .prefix(maxSubagentsPerSession)

            var attached: [SessionContextSnapshot] = []
            for child in directChildren {
                let childKey = child.threadID.lowercased()
                guard !visited.contains(childKey) else { continue }
                var nextVisited = visited
                nextVisited.insert(childKey)
                let nested = attachCodexChildren(parentThreadID: child.threadID, visited: nextVisited)
                attached.append(
                    child.snapshot.updating(isLive: true, isRunning: true, subagents: nested)
                )
            }
            return attached
        }

        var activeParents: [SessionContextSnapshot] = []
        for parent in parents {
            let attached = attachCodexChildren(
                parentThreadID: parent.threadID,
                visited: [parent.threadID.lowercased()]
            )
            let isRecentlyUpdated = now.timeIntervalSince(parent.snapshot.updatedAt) <= activeSessionWindow
            if isRecentlyUpdated || !attached.isEmpty {
                activeParents.append(
                    parent.snapshot.updating(isLive: true, subagents: attached)
                )
            }
        }

        if !activeParents.isEmpty {
            return Array(
                activeParents
                    .sorted { $0.updatedAt > $1.updatedAt }
                    .prefix(maxSessionsPerProvider)
            )
        }

        if let latest = parents.max(by: { $0.snapshot.updatedAt < $1.snapshot.updatedAt }) {
            return [latest.snapshot.updating(isLive: false, subagents: [])]
        }
        return []
    }

    private func loadLiveClaudeSessions() -> [String: ClaudeLiveSessionMetadata] {
        let fileManager = FileManager.default
        guard let files = try? fileManager.contentsOfDirectory(
            at: claudeSessionsDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            scanCache.withState { $0.claudeLiveFiles.removeAll(keepingCapacity: false) }
            return [:]
        }

        var liveBySessionID: [String: ClaudeLiveSessionMetadata] = [:]
        var seenPaths: Set<String> = []

        for fileURL in files where fileURL.pathExtension.lowercased() == "json" {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  values.isRegularFile == true,
                  let modifiedAt = values.contentModificationDate else {
                continue
            }
            let fileSize = UInt64(max(0, values.fileSize ?? 0))
            let path = fileURL.standardizedFileURL.path
            seenPaths.insert(path)

            let meta: ClaudeLiveSessionMetadata?
            if let cached = scanCache.withState({ $0.claudeLiveFiles[path] }),
               cached.fileSize == fileSize,
               cached.modifiedAt == modifiedAt {
                meta = cached.metadata
            } else {
                let parsedMeta: ClaudeLiveSessionMetadata?
                if let data = try? Data(contentsOf: fileURL) {
                    parsedMeta = SessionContextParser.parseClaudeLiveSessionFile(fromJSONData: data)
                } else {
                    parsedMeta = nil
                }
                scanCache.withState {
                    $0.claudeLiveFiles[path] = ClaudeLiveFileCacheEntry(
                        fileSize: fileSize,
                        modifiedAt: modifiedAt,
                        metadata: parsedMeta
                    )
                }
                meta = parsedMeta
            }

            guard let meta, isProcessAlive(meta.pid) else {
                continue
            }
            let effectiveDate = meta.updatedAt ?? modifiedAt
            let normalizedMeta = ClaudeLiveSessionMetadata(
                pid: meta.pid,
                sessionID: meta.sessionID,
                cwd: meta.cwd,
                name: meta.name,
                status: meta.status,
                entrypoint: meta.entrypoint,
                updatedAt: effectiveDate
            )
            if let existing = liveBySessionID[meta.sessionID],
               let existingDate = existing.updatedAt,
               existingDate >= effectiveDate {
                continue
            }
            liveBySessionID[meta.sessionID] = normalizedMeta
        }

        scanCache.withState { state in
            ScanCache.pruneDictionary(&state.claudeLiveFiles, keeping: seenPaths, dateOf: \.modifiedAt)
        }
        return liveBySessionID
    }

    private func scanActiveClaudeSessions(now: Date) -> [SessionContextSnapshot] {
        let fileManager = FileManager.default
        guard let projectDirs = try? fileManager.contentsOfDirectory(
            at: claudeProjectsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            scanCache.withState {
                $0.claudeSessions.removeAll(keepingCapacity: false)
                $0.claudeThresholds.removeAll(keepingCapacity: false)
            }
            return []
        }

        struct ClaudeCandidate {
            let url: URL
            let standardizedPath: String
            let sessionID: String
            let fileSize: UInt64
            let updatedAt: Date
        }

        let liveBySessionID = loadLiveClaudeSessions()
        var allCandidates: [ClaudeCandidate] = []
        for dirURL in projectDirs {
            guard let files = try? fileManager.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for fileURL in files where fileURL.pathExtension.lowercased() == "jsonl" {
                guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                      values.isRegularFile == true,
                      let updatedAt = values.contentModificationDate else {
                    continue
                }
                let fileSize = UInt64(max(0, values.fileSize ?? 0))
                let sessionID = fileURL.deletingPathExtension().lastPathComponent
                allCandidates.append(
                    ClaudeCandidate(
                        url: fileURL,
                        standardizedPath: fileURL.standardizedFileURL.path,
                        sessionID: sessionID,
                        fileSize: fileSize,
                        updatedAt: updatedAt
                    )
                )
            }
        }
        allCandidates.sort { $0.updatedAt > $1.updatedAt }

        let recentCap = max(24, maxSessionsPerProvider * 3)
        var selectedCandidates: [ClaudeCandidate] = []
        var seenPaths: Set<String> = []

        for candidate in allCandidates where liveBySessionID[candidate.sessionID] != nil {
            if seenPaths.insert(candidate.standardizedPath).inserted {
                selectedCandidates.append(candidate)
            }
        }
        for candidate in allCandidates.prefix(recentCap) {
            if seenPaths.insert(candidate.standardizedPath).inserted {
                selectedCandidates.append(candidate)
            }
        }

        var settingsMemo: [String: ClaudeAutoCompactSettings] = [:]
        func cachedAutoCompactSettings(forProjectPath rawPath: String?) -> ClaudeAutoCompactSettings {
            let key = rawPath ?? ""
            if let existing = settingsMemo[key] {
                return existing
            }
            let dirURL = rawPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
            let loaded = loadClaudeAutoCompactSettings(projectDirectory: dirURL)
            settingsMemo[key] = loaded
            return loaded
        }

        func cachedThresholdEvent(for candidate: ClaudeCandidate) -> ClaudeTranscriptThresholdEvent? {
            if let cached = scanCache.withState({ $0.claudeThresholds[candidate.standardizedPath] }),
               cached.fileSize == candidate.fileSize,
               cached.modifiedAt == candidate.updatedAt {
                return cached.event
            }
            let scanned = Self.findLatestClaudeTranscriptThresholdEvent(url: candidate.url)
            scanCache.withState {
                $0.claudeThresholds[candidate.standardizedPath] = ClaudeThresholdCacheEntry(
                    fileSize: candidate.fileSize,
                    modifiedAt: candidate.updatedAt,
                    event: scanned
                )
            }
            return scanned
        }

        func thresholdValues(
            from thresholdEvent: ClaudeTranscriptThresholdEvent?
        ) -> (preTokens: Int?, timestamp: Date?, directive: ClaudeAutoCompactDirective?) {
            switch thresholdEvent {
            case .compactBoundary(let preTokens, let timestamp):
                return (preTokens, timestamp, nil)
            case .directive(let directive, _):
                return (nil, nil, directive)
            case .none:
                return (nil, nil, nil)
            }
        }

        struct PreliminaryFallback {
            let candidate: ClaudeCandidate
            let metrics: SessionContextParser.ClaudeHeadAndTailMetrics?
            let resolvedUpdatedAt: Date
            let settings: ClaudeAutoCompactSettings
            let pendingSnapshot: SessionContextSnapshot?
        }

        var activeParents: [SessionContextSnapshot] = []
        var seenActiveSessionIDs: Set<String> = []
        var bestFallback: PreliminaryFallback?

        for candidate in selectedCandidates {
            autoreleasepool {
                let scanResult: SessionContextParser.ClaudeHeadAndTailScanResult
                if let cached = scanCache.withState({ $0.claudeSessions[candidate.standardizedPath] }),
                   cached.fileSize == candidate.fileSize,
                   cached.modifiedAt == candidate.updatedAt {
                    scanResult = cached.result
                } else {
                    let headData = Self.readHeadData(url: candidate.url)
                    let tailData = Self.readTailData(url: candidate.url)
                    let parsedResult = SessionContextParser.parseClaudeHeadAndTail(
                        headData: headData,
                        tailData: tailData,
                        allowSidechain: false
                    )
                    scanCache.withState {
                        $0.claudeSessions[candidate.standardizedPath] = ClaudeSessionCacheEntry(
                            fileSize: candidate.fileSize,
                            modifiedAt: candidate.updatedAt,
                            result: parsedResult
                        )
                    }
                    scanResult = parsedResult
                }

                let liveMeta = liveBySessionID[candidate.sessionID]
                let autoCompactSettings = cachedAutoCompactSettings(forProjectPath: scanResult.cwd ?? liveMeta?.cwd)

                let preliminaryUpdatedAt: Date
                let pendingSnapshot: SessionContextSnapshot?
                if let metrics = scanResult.metrics {
                    preliminaryUpdatedAt = QuotaFormatter.parseISO8601Date(metrics.rawTimestamp) ?? candidate.updatedAt
                    pendingSnapshot = nil
                } else if let liveMeta {
                    let pendingTitle = SessionContextParser.lastNonEmptyPathComponent(liveMeta.cwd)
                        ?? liveMeta.name
                        ?? "Claude \(candidate.sessionID.prefix(8))"
                    let inferred = SessionContextParser.inferModelLimits(
                        modelName: nil,
                        providerID: .claude,
                        observedUsedTokens: 0
                    )
                    preliminaryUpdatedAt = max(candidate.updatedAt, liveMeta.updatedAt ?? .distantPast)
                    pendingSnapshot = SessionContextSnapshot(
                        providerID: .claude,
                        sessionID: candidate.sessionID,
                        title: pendingTitle,
                        modelName: nil,
                        usedTokens: 0,
                        contextWindowTokens: inferred.window,
                        compactThresholdTokens: inferred.compactThreshold,
                        isWindowEstimated: true,
                        isCompactCalibrated: false,
                        updatedAt: preliminaryUpdatedAt,
                        isLive: true,
                        hasContextMetrics: false
                    )
                } else {
                    return
                }

                if bestFallback == nil || preliminaryUpdatedAt > bestFallback!.resolvedUpdatedAt {
                    bestFallback = PreliminaryFallback(
                        candidate: candidate,
                        metrics: scanResult.metrics,
                        resolvedUpdatedAt: preliminaryUpdatedAt,
                        settings: autoCompactSettings,
                        pendingSnapshot: pendingSnapshot
                    )
                }

                let isLive = (liveMeta != nil) || (now.timeIntervalSince(preliminaryUpdatedAt) <= activeSessionWindow)
                guard isLive else { return }

                var parentSnapshot: SessionContextSnapshot
                if let metrics = scanResult.metrics {
                    let event = metrics.tailThresholdEvent == nil ? cachedThresholdEvent(for: candidate) : nil
                    let tv = thresholdValues(from: event)
                    parentSnapshot = SessionContextParser.finalizeClaudeSession(
                        base: metrics,
                        calibratedCompactPreTokens: tv.preTokens,
                        calibratedCompactTimestamp: tv.timestamp,
                        autoCompactSettings: autoCompactSettings,
                        sessionDirective: tv.directive,
                        sessionID: candidate.sessionID,
                        updatedAt: candidate.updatedAt
                    )
                } else if let pendingSnapshot {
                    parentSnapshot = pendingSnapshot
                } else {
                    return
                }

                var resolvedTitle = parentSnapshot.title
                if let liveName = liveMeta?.name,
                   !liveName.isEmpty,
                   resolvedTitle.caseInsensitiveCompare(liveName) != .orderedSame {
                    resolvedTitle = "\(resolvedTitle) · \(liveName)"
                }

                let subagentsDirectory = candidate.url
                    .deletingPathExtension()
                    .appendingPathComponent("subagents", isDirectory: true)
                let runningSubagents = scanClaudeRunningSubagents(
                    in: subagentsDirectory,
                    parentSessionID: candidate.sessionID,
                    autoCompactSettings: autoCompactSettings,
                    now: now
                )

                parentSnapshot = parentSnapshot.updating(
                    title: resolvedTitle,
                    isLive: true,
                    subagents: runningSubagents
                )

                if seenActiveSessionIDs.insert(parentSnapshot.sessionID).inserted {
                    activeParents.append(parentSnapshot)
                }
            }
        }

        scanCache.withState { state in
            ScanCache.pruneDictionary(&state.claudeSessions, keeping: seenPaths, dateOf: \.modifiedAt)
            ScanCache.pruneDictionary(&state.claudeThresholds, keeping: seenPaths, dateOf: \.modifiedAt)
        }

        if !activeParents.isEmpty {
            return Array(
                activeParents
                    .sorted { $0.updatedAt > $1.updatedAt }
                    .prefix(maxSessionsPerProvider)
            )
        }

        if let bestFallback {
            if let metrics = bestFallback.metrics {
                let event = metrics.tailThresholdEvent == nil ? cachedThresholdEvent(for: bestFallback.candidate) : nil
                let tv = thresholdValues(from: event)
                let snapshot = SessionContextParser.finalizeClaudeSession(
                    base: metrics,
                    calibratedCompactPreTokens: tv.preTokens,
                    calibratedCompactTimestamp: tv.timestamp,
                    autoCompactSettings: bestFallback.settings,
                    sessionDirective: tv.directive,
                    sessionID: bestFallback.candidate.sessionID,
                    updatedAt: bestFallback.candidate.updatedAt
                )
                return [snapshot.updating(isLive: false, subagents: [])]
            } else if let pendingSnapshot = bestFallback.pendingSnapshot {
                return [pendingSnapshot.updating(isLive: false, subagents: [])]
            }
        }
        return []
    }

    private func scanClaudeRunningSubagents(
        in subagentsDirectory: URL,
        parentSessionID: String,
        autoCompactSettings: ClaudeAutoCompactSettings,
        now: Date
    ) -> [SessionContextSnapshot] {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: subagentsDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        struct GroupedSubagentFiles {
            var transcriptURL: URL?
            var transcriptMTime: Date?
            var metaURL: URL?
            var metaMTime: Date?
        }

        var grouped: [String: GroupedSubagentFiles] = [:]
        for fileURL in entries {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true else {
                continue
            }
            let fileName = fileURL.lastPathComponent
            if fileName.hasSuffix(".meta.json") {
                let stem = String(fileName.dropLast(".meta.json".count))
                guard !stem.isEmpty else { continue }
                grouped[stem, default: GroupedSubagentFiles()].metaURL = fileURL
                grouped[stem, default: GroupedSubagentFiles()].metaMTime = values.contentModificationDate
            } else if fileURL.pathExtension.lowercased() == "jsonl" {
                let stem = fileURL.deletingPathExtension().lastPathComponent
                guard !stem.isEmpty else { continue }
                grouped[stem, default: GroupedSubagentFiles()].transcriptURL = fileURL
                grouped[stem, default: GroupedSubagentFiles()].transcriptMTime = values.contentModificationDate
            }
        }

        var running: [SessionContextSnapshot] = []
        for (stem, files) in grouped {
            var metadata: ClaudeSubagentMetadata?
            if let metaURL = files.metaURL, let metaData = try? Data(contentsOf: metaURL) {
                metadata = SessionContextParser.parseClaudeSubagentMetadata(fromJSONData: metaData)
                if metadata?.finished == true {
                    continue
                }
            }

            guard let fileMTime = files.transcriptMTime ?? files.metaMTime else {
                continue
            }
            if now.timeIntervalSince(fileMTime) > subagentRunningWindow {
                continue
            }

            let headData = files.transcriptURL.map { Self.readHeadData(url: $0) } ?? Data()
            let tailData = files.transcriptURL.map { Self.readTailData(url: $0) } ?? Data()
            let allowPending = (metadata != nil && metadata?.finished != true)

            guard let snapshot = SessionContextParser.parseClaudeSubagentSession(
                headData: headData,
                tailData: tailData,
                metadata: metadata,
                parentSessionID: parentSessionID,
                agentID: stem,
                autoCompactSettings: autoCompactSettings,
                updatedAt: fileMTime,
                allowPending: allowPending
            ) else {
                continue
            }

            guard now.timeIntervalSince(snapshot.updatedAt) <= subagentRunningWindow else {
                continue
            }
            running.append(snapshot)
        }

        return Array(
            running
                .sorted { $0.updatedAt > $1.updatedAt }
                .prefix(maxSubagentsPerSession)
        )
    }

    func loadClaudeAutoCompactSettings(projectDirectory: URL? = nil) -> ClaudeAutoCompactSettings {
        var layerURLs: [URL] = [
            claudeSettingsDirectory.appendingPathComponent("settings.json", isDirectory: false),
            claudeSettingsDirectory.appendingPathComponent("settings.local.json", isDirectory: false)
        ]

        if let projectDirectory {
            let projectClaudeDir = projectDirectory.appendingPathComponent(".claude", isDirectory: true)
            let globalStdPath = claudeSettingsDirectory.resolvingSymlinksInPath().standardizedFileURL.path
            let projectStdPath = projectClaudeDir.resolvingSymlinksInPath().standardizedFileURL.path
            if projectStdPath != globalStdPath {
                layerURLs.append(projectClaudeDir.appendingPathComponent("settings.json", isDirectory: false))
                layerURLs.append(projectClaudeDir.appendingPathComponent("settings.local.json", isDirectory: false))
            }
        }

        var window: Int?
        var directive: ClaudeAutoCompactDirective?
        var percent: Double?
        var newestModifiedAt: Date?

        for layerURL in layerURLs {
            guard let metadata = fileMetadata(of: layerURL) else {
                let path = layerURL.standardizedFileURL.path
                scanCache.withState { _ = $0.claudeSettingsFiles.removeValue(forKey: path) }
                continue
            }
            let path = layerURL.standardizedFileURL.path
            let parsed: ClaudeAutoCompactSettings
            if let cached = scanCache.withState({ $0.claudeSettingsFiles[path] }),
               cached.fileSize == metadata.fileSize,
               cached.modifiedAt == metadata.modifiedAt {
                parsed = cached.parsed
            } else {
                guard let data = try? Data(contentsOf: layerURL) else {
                    continue
                }
                parsed = SessionContextParser.parseClaudeAutoCompactSettings(fromJSONData: data)
                scanCache.withState { state in
                    state.claudeSettingsFiles[path] = ClaudeSettingsFileCacheEntry(
                        fileSize: metadata.fileSize,
                        modifiedAt: metadata.modifiedAt,
                        parsed: parsed
                    )
                    if state.claudeSettingsFiles.count > ScanCache.maxEntriesPerProvider {
                        let ordered = state.claudeSettingsFiles.sorted { $0.value.modifiedAt > $1.value.modifiedAt }
                        state.claudeSettingsFiles = Dictionary(
                            uniqueKeysWithValues: ordered.prefix(ScanCache.maxEntriesPerProvider).map { ($0.key, $0.value) }
                        )
                    }
                }
            }
            if !parsed.hasExplicitConfiguration {
                continue
            }
            if let layerDirective = parsed.directive {
                directive = layerDirective
                if case .window(let tokens) = layerDirective {
                    window = tokens
                } else {
                    window = nil
                }
            } else if let layerWindow = parsed.autoCompactWindowTokens {
                window = layerWindow
                directive = .window(layerWindow)
            }
            if let layerPercent = parsed.autoCompactPercentOverride {
                percent = layerPercent
            }
            let modDate = metadata.modifiedAt
            if let existingNewest = newestModifiedAt {
                if modDate > existingNewest {
                    newestModifiedAt = modDate
                }
            } else {
                newestModifiedAt = modDate
            }
        }

        if let rawDisable = environment["DISABLE_AUTO_COMPACT"] {
            let lower = rawDisable.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower == "1" || lower == "true" || lower == "yes" {
                window = nil
                directive = .off
            }
        }
        if let rawEnvWindow = environment["CLAUDE_CODE_AUTO_COMPACT_WINDOW"],
           let envDirective = SessionContextParser.parseAutoCompactSettingValue(rawEnvWindow, scaleBareSmallIntegers: false) {
            directive = envDirective
            if case .window(let tokens) = envDirective {
                window = tokens
            } else {
                window = nil
            }
        }
        if let rawEnvPct = environment["CLAUDE_AUTOCOMPACT_PCT_OVERRIDE"],
           let parsedEnvPct = Double(rawEnvPct.trimmingCharacters(in: .whitespacesAndNewlines)),
           parsedEnvPct.isFinite,
           parsedEnvPct >= 1,
           parsedEnvPct <= 100 {
            percent = parsedEnvPct
        }

        return ClaudeAutoCompactSettings(
            autoCompactWindowTokens: window,
            autoCompactPercentOverride: percent,
            directive: directive,
            modifiedAt: newestModifiedAt
        )
    }

    func loadCodexAutoCompactLimit() -> Int? {
        guard let metadata = fileMetadata(of: codexConfigURL) else {
            scanCache.withState { $0.codexConfig = nil }
            return nil
        }
        if let cached = scanCache.withState({ $0.codexConfig }),
           cached.fileSize == metadata.fileSize,
           cached.modifiedAt == metadata.modifiedAt {
            return cached.limit
        }
        guard let content = try? String(contentsOf: codexConfigURL, encoding: .utf8) else {
            return nil
        }
        let parsed = SessionContextParser.parseCodexAutoCompactLimit(fromTOML: content)
        scanCache.withState {
            $0.codexConfig = CodexConfigCacheEntry(
                fileSize: metadata.fileSize,
                modifiedAt: metadata.modifiedAt,
                limit: parsed
            )
        }
        return parsed
    }

    func fileMetadata(of url: URL) -> (fileSize: UInt64, modifiedAt: Date)? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true,
              let modifiedAt = values.contentModificationDate else {
            return nil
        }
        return (UInt64(max(0, values.fileSize ?? 0)), modifiedAt)
    }

    func modificationDate(of url: URL) -> Date? {
        fileMetadata(of: url)?.modifiedAt
    }

    static func readHeadData(url: URL, maxBytes: Int = 24 * 1024) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return Data()
        }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: maxBytes)) ?? Data()
    }

    static func readTailData(url: URL, maxBytes: Int = 256 * 1024) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return Data()
        }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0
        guard fileSize > 0 else { return Data() }

        let targetBytes = UInt64(max(1, maxBytes))
        let offset = fileSize > targetBytes ? (fileSize - targetBytes) : 0
        try? handle.seek(toOffset: offset)

        guard var raw = try? handle.readToEnd(), !raw.isEmpty else {
            return Data()
        }

        // Drop partial first line when seeking mid-file.
        if offset > 0, let newlineIndex = raw.firstIndex(of: UInt8(ascii: "\n")) {
            raw = raw.suffix(from: raw.index(after: newlineIndex))
        }
        return raw
    }

    static func findLatestAntigravityCheckpointTokens(
        url: URL,
        chunkSize: Int = 128 * 1024,
        maxScanBytes: UInt64 = 32 * 1024 * 1024
    ) -> Int? {
        let checkpointNeedle = Data("CHECKPOINT".utf8)
        let plannerNeedle = Data("PLANNER_RESPONSE".utf8)
        let decoder = JSONDecoder()

        var checkpointTokens: Int?
        var precedingPlannerTokens: Int?
        var linesAfterCheckpoint = 0

        scanLinesReversed(url: url, chunkSize: chunkSize, maxScanBytes: maxScanBytes) { lineData in
            if checkpointTokens != nil {
                linesAfterCheckpoint += 1
                if lineData.range(of: plannerNeedle) != nil,
                   let plannerTokens = SessionContextParser.decodeAntigravityPlannerTokens(from: lineData, decoder: decoder) {
                    precedingPlannerTokens = plannerTokens
                    return true
                }
                if linesAfterCheckpoint >= 25 {
                    return true
                }
                return false
            }

            if lineData.range(of: checkpointNeedle) != nil,
               let tokens = SessionContextParser.decodeCheckpointTokens(from: lineData, decoder: decoder) {
                checkpointTokens = tokens
            }
            return false
        }

        guard let checkpointTokens else { return nil }
        return max(checkpointTokens, precedingPlannerTokens ?? 0)
    }

    static func findLatestClaudeCompactPreTokens(url: URL) -> Int? {
        let decoder = JSONDecoder()
        return findLatestMatchingLineTokens(
            url: url,
            needle: "compact_boundary",
            parser: { SessionContextParser.decodeClaudeCompactPreTokens(from: $0, decoder: decoder) }
        )
    }

    static func findLatestClaudeTranscriptThresholdEvent(
        url: URL,
        chunkSize: Int = 128 * 1024,
        maxScanBytes: UInt64 = 32 * 1024 * 1024
    ) -> ClaudeTranscriptThresholdEvent? {
        let boundaryNeedle = Data("compact_boundary".utf8)
        let autocompactNeedle = Data("autocompact".utf8)
        let decoder = JSONDecoder()
        var matched: ClaudeTranscriptThresholdEvent?

        scanLinesReversed(url: url, chunkSize: chunkSize, maxScanBytes: maxScanBytes) { lineData in
            guard lineData.range(of: boundaryNeedle) != nil || lineData.range(of: autocompactNeedle) != nil else {
                return false
            }
            if let event = SessionContextParser.decodeClaudeTranscriptThresholdEvent(from: lineData, decoder: decoder) {
                matched = event
                return true
            }
            return false
        }
        return matched
    }

    static func findLatestMatchingLineTokens(
        url: URL,
        needle: String,
        chunkSize: Int = 128 * 1024,
        maxScanBytes: UInt64 = 32 * 1024 * 1024,
        parser: (Data) -> Int?
    ) -> Int? {
        let needleData = Data(needle.utf8)
        var matched: Int?
        scanLinesReversed(url: url, chunkSize: chunkSize, maxScanBytes: maxScanBytes) { lineData in
            if lineData.range(of: needleData) != nil,
               let tokens = parser(lineData) {
                matched = tokens
                return true
            }
            return false
        }
        return matched
    }

    static func scanLinesReversed(
        url: URL,
        chunkSize: Int = 128 * 1024,
        maxScanBytes: UInt64 = 32 * 1024 * 1024,
        visitor: (Data) -> Bool
    ) {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let rawFileSize = values.fileSize,
              rawFileSize > 0,
              let handle = try? FileHandle(forReadingFrom: url) else {
            return
        }
        defer { try? handle.close() }

        let fileSize = UInt64(rawFileSize)
        let lowerBound: UInt64 = fileSize > maxScanBytes ? (fileSize - maxScanBytes) : 0
        let effectiveChunkSize = max(64, chunkSize)
        let maxTrailingBytes = 8 * 1024 * 1024
        let newline = UInt8(ascii: "\n")

        var cursor = fileSize
        var trailingFragment = Data()
        var shouldStop = false
        var shouldBreak = false

        while cursor > lowerBound, !shouldStop, !shouldBreak {
            autoreleasepool {
                let step = min(UInt64(effectiveChunkSize), cursor - lowerBound)
                let readStart = cursor - step
                do {
                    try handle.seek(toOffset: readStart)
                    guard let chunk = try handle.read(upToCount: Int(step)), !chunk.isEmpty else {
                        shouldBreak = true
                        return
                    }
                    cursor = readStart

                    var combined = Data()
                    combined.reserveCapacity(chunk.count + trailingFragment.count)
                    combined.append(chunk)
                    combined.append(trailingFragment)

                    let firstLineEnd: Data.Index
                    if readStart > lowerBound {
                        if let firstNewline = combined.firstIndex(of: newline) {
                            let headPartial = combined[combined.startIndex..<firstNewline]
                            if headPartial.count <= maxTrailingBytes {
                                trailingFragment = Data(headPartial)
                            } else {
                                trailingFragment.removeAll(keepingCapacity: false)
                            }
                            firstLineEnd = combined.index(after: firstNewline)
                        } else {
                            if combined.count <= maxTrailingBytes {
                                trailingFragment = combined
                            } else {
                                trailingFragment.removeAll(keepingCapacity: false)
                            }
                            return
                        }
                    } else {
                        trailingFragment.removeAll(keepingCapacity: false)
                        firstLineEnd = combined.startIndex
                    }

                    var scanEnd = combined.endIndex
                    while scanEnd > firstLineEnd {
                        let searchRange = firstLineEnd..<scanEnd
                        if let nlIndex = combined[searchRange].lastIndex(of: newline) {
                            let lineStart = combined.index(after: nlIndex)
                            if lineStart < scanEnd {
                                if visitor(combined[lineStart..<scanEnd]) {
                                    shouldStop = true
                                    return
                                }
                            }
                            scanEnd = nlIndex
                        } else {
                            if visitor(combined[firstLineEnd..<scanEnd]) {
                                shouldStop = true
                                return
                            }
                            break
                        }
                    }
                } catch {
                    shouldBreak = true
                }
            }
        }

        if shouldStop {
            return
        }
        if !trailingFragment.isEmpty {
            autoreleasepool {
                _ = visitor(trailingFragment)
            }
        }
    }
}
