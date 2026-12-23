import Foundation
import os
import SQLite3

/// A single parsed MCP server invocation extracted from an AI transcript line.
public struct ParsedMCPInvocation: Equatable, Sendable {
    public let serverName: String
    public let toolName: String
    public let timestamp: Date?
    public let invocationID: String?

    public init(
        serverName: String,
        toolName: String,
        timestamp: Date? = nil,
        invocationID: String? = nil
    ) {
        self.serverName = serverName
        self.toolName = toolName
        self.timestamp = timestamp
        self.invocationID = invocationID
    }
}

/// A single parsed native built-in tool invocation extracted from an AI transcript line or SQLite row.
public struct ParsedBuiltInToolInvocation: Equatable, Sendable {
    public let category: BuiltInToolCategory
    public let toolName: String
    public let timestamp: Date?
    public let invocationID: String?

    public init(
        category: BuiltInToolCategory,
        toolName: String,
        timestamp: Date? = nil,
        invocationID: String? = nil
    ) {
        self.category = category
        self.toolName = toolName
        self.timestamp = timestamp
        self.invocationID = invocationID
    }
}

/// Pure parsers for extracting MCP invocations, built-in tool invocations, and configured MCP servers across Claude, Codex, and Antigravity.
public enum MCPUsageParser {
    private static let claudeNeedle = Data("mcp__".utf8)
    private static let toolUseNeedle = Data("tool_use".utf8)
    private static let toolCallsNeedle = Data("tool_calls".utf8)
    private static let functionCallNeedle = Data("function_call".utf8)
    private static let customToolCallNeedle = Data("custom_tool_call".utf8)
    private static let localShellCallNeedle = Data("local_shell_call".utf8)
    private static let itemCompletedEventNeedle = Data("item_completed".utf8)
    private static let itemCompletedTypeNeedle = Data("item.completed".utf8)
    private static let plannerResponseNeedle = Data("PLANNER_RESPONSE".utf8)
    private static let sessionMetaNeedle = Data("session_meta".utf8)
    private static let lowerMCPNeedle = Data("mcp".utf8)
    private static let upperMCPNeedle = Data("MCP".utf8)
    private static let pascalMCPNeedle = Data("Mcp".utf8)
    private static let resourceNeedle = Data("resource".utf8)

    private static let excludedBuiltInToolNames: Set<String> = [
        "update_focus",
        "update_steps",
        "toolsearch",
        "deferred_tool_search",
        "agentmessage",
        "usermessage",
        "reasoning",
        "contextcompaction",
        "mcptoolcall",
        "mcp_tool_call"
    ]

    private static let shellBuiltInToolNames: Set<String> = [
        "bash",
        "run_command",
        "commandexecution",
        "exec",
        "shell",
        "shell_command",
        "exec_command",
        "local_shell_call",
        "write_stdin",
        "send_command_input",
        "command_status",
        "manage_task"
    ]

    private static let filesBuiltInToolNames: Set<String> = [
        "read",
        "edit",
        "write",
        "multiedit",
        "notebookedit",
        "glob",
        "grep",
        "ls",
        "read_file",
        "edit_file",
        "write_file",
        "replace_file_content",
        "multi_replace_file_content",
        "view_file",
        "view_file_outline",
        "view_code_item",
        "find_by_name",
        "grep_search",
        "list_dir",
        "filechange",
        "apply_patch"
    ]

    private static let webBuiltInToolNames: Set<String> = [
        "websearch",
        "webfetch",
        "search_web",
        "read_url_content",
        "web_search",
        "web_fetch",
        "fetch_url"
    ]

    private static let agentsBuiltInToolNames: Set<String> = [
        "agent",
        "task",
        "skill",
        "invoke_subagent",
        "define_subagent",
        "send_message",
        "manage_subagents",
        "swarm",
        "run_workflow",
        "listagents",
        "plan",
        "enter_plan_mode",
        "exit_plan_mode",
        "enterplanmode",
        "exitplanmode"
    ]

    private static let codexBuiltInItemTypes: Set<String> = [
        "commandexecution",
        "filechange",
        "websearch",
        "plan",
        "imageview",
        "imagegeneration",
        "dynamictoolcall"
    ]

    private struct FlexibleJSONString: Decodable {
        let stringValue: String?

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let str = try? container.decode(String.self) {
                self.stringValue = str
            } else if let intVal = try? container.decode(Int.self) {
                self.stringValue = String(intVal)
            } else if let doubleVal = try? container.decode(Double.self) {
                self.stringValue = String(doubleVal)
            } else if let boolVal = try? container.decode(Bool.self) {
                self.stringValue = boolVal ? "true" : "false"
            } else {
                self.stringValue = nil
            }
        }
    }

    private struct ClaudeLineDTO: Decodable {
        struct MessageDTO: Decodable {
            struct ContentBlockDTO: Decodable {
                let type: String?
                let name: String?
            }

            let content: [ContentBlockDTO]?

            enum CodingKeys: String, CodingKey {
                case content
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.content = try? container.decode([ContentBlockDTO].self, forKey: .content)
            }
        }

        let timestamp: String?
        let isSidechain: Bool?
        let message: MessageDTO?
    }

    private struct CodexLineDTO: Decodable {
        struct PayloadDTO: Decodable {
            let id: String?
            let type: String?
            let name: String?
            let server: String?
            let tool: String?
            let callID: String?
            let item: ItemDTO?

            enum CodingKeys: String, CodingKey {
                case id
                case type
                case name
                case server
                case tool
                case callID = "call_id"
                case item
            }
        }

        struct ItemDTO: Decodable {
            let id: String?
            let type: String?
            let server: String?
            let tool: String?
            let name: String?
        }

        let timestamp: String?
        let type: String?
        let payload: PayloadDTO?
        let item: ItemDTO?
    }

    private struct AntigravityLineDTO: Decodable {
        struct ToolCallDTO: Decodable {
            let name: String?
            let args: [String: FlexibleJSONString]?
            let arguments: [String: FlexibleJSONString]?

            var mergedArgs: [String: FlexibleJSONString] {
                args ?? arguments ?? [:]
            }
        }

        let type: String?
        let createdAt: String?
        let toolCalls: [ToolCallDTO]?

        enum CodingKeys: String, CodingKey {
            case type
            case createdAt = "created_at"
            case toolCalls = "tool_calls"
        }
    }

    public static func displayName(for serverName: String) -> String {
        switch serverName {
        case "Claude_Code_iOS_Simulator":
            return "iOS Simulator"
        case "Claude_Browser":
            return "Browser"
        default:
            return serverName
        }
    }

    public static func isInternalHarnessServer(_ serverName: String, providerID: ProviderID) -> Bool {
        guard providerID == .claude else { return false }
        return serverName.lowercased().hasPrefix("ccd_")
    }

    public static func splitPrefixedMCPToolName(_ rawName: String) -> (server: String, tool: String)? {
        guard rawName.hasPrefix("mcp__") else { return nil }
        let parts = rawName.components(separatedBy: "__")
        guard parts.count >= 3, !parts[1].isEmpty else { return nil }
        let server = parts[1]
        let tool = parts.dropFirst(2).joined(separator: "__")
        return (server, tool.isEmpty ? rawName : tool)
    }

    static func parseClaudeLineCombined(
        _ lineData: Data,
        decoder: JSONDecoder
    ) -> (mcp: [ParsedMCPInvocation], builtIn: [ParsedBuiltInToolInvocation]) {
        guard !lineData.isEmpty,
              lineData.range(of: toolUseNeedle) != nil,
              let dto = try? decoder.decode(ClaudeLineDTO.self, from: lineData),
              let blocks = dto.message?.content,
              !blocks.isEmpty else {
            return ([], [])
        }

        var mcpResults: [ParsedMCPInvocation] = []
        var builtInResults: [ParsedBuiltInToolInvocation] = []
        var cachedTimestamp: Date??

        func resolveTimestamp() -> Date? {
            if let cached = cachedTimestamp {
                return cached
            }
            let parsed = QuotaFormatter.parseISO8601Date(dto.timestamp)
            cachedTimestamp = .some(parsed)
            return parsed
        }

        for block in blocks where block.type == "tool_use" {
            guard let name = normalizedNonEmpty(block.name) else { continue }
            if let split = splitPrefixedMCPToolName(name) {
                guard !isInternalHarnessServer(split.server, providerID: .claude) else {
                    continue
                }
                mcpResults.append(
                    ParsedMCPInvocation(
                        serverName: split.server,
                        toolName: split.tool,
                        timestamp: resolveTimestamp()
                    )
                )
            } else if let category = classifyBuiltInTool(name, providerID: .claude) {
                builtInResults.append(
                    ParsedBuiltInToolInvocation(
                        category: category,
                        toolName: name,
                        timestamp: resolveTimestamp()
                    )
                )
            }
        }

        return (mcpResults, builtInResults)
    }

    static func parseAntigravityLineCombined(
        _ lineData: Data,
        decoder: JSONDecoder
    ) -> (mcp: [ParsedMCPInvocation], builtIn: [ParsedBuiltInToolInvocation]) {
        guard !lineData.isEmpty,
              lineData.range(of: toolCallsNeedle) != nil,
              lineData.range(of: plannerResponseNeedle) != nil,
              let dto = try? decoder.decode(AntigravityLineDTO.self, from: lineData),
              dto.type == "PLANNER_RESPONSE",
              let calls = dto.toolCalls,
              !calls.isEmpty else {
            return ([], [])
        }

        var mcpResults: [ParsedMCPInvocation] = []
        var builtInResults: [ParsedBuiltInToolInvocation] = []
        let timestamp = QuotaFormatter.parseISO8601Date(dto.createdAt)

        for call in calls {
            guard let rawName = normalizedNonEmpty(call.name) else { continue }
            switch rawName {
            case "call_mcp_tool":
                let args = call.mergedArgs
                if let server = unquotedArg(args["ServerName"] ?? args["serverName"] ?? args["server_name"]) {
                    let tool = unquotedArg(args["ToolName"] ?? args["toolName"] ?? args["tool_name"]) ?? "call_mcp_tool"
                    mcpResults.append(ParsedMCPInvocation(serverName: server, toolName: tool, timestamp: timestamp))
                }
            case "list_resources":
                let args = call.mergedArgs
                if let server = unquotedArg(args["ServerName"] ?? args["serverName"] ?? args["server_name"]) {
                    mcpResults.append(ParsedMCPInvocation(serverName: server, toolName: "list_resources", timestamp: timestamp))
                }
            case "read_resource":
                let args = call.mergedArgs
                if let server = unquotedArg(args["ServerName"] ?? args["serverName"] ?? args["server_name"]) {
                    mcpResults.append(ParsedMCPInvocation(serverName: server, toolName: "read_resource", timestamp: timestamp))
                }
            default:
                if let split = splitPrefixedMCPToolName(rawName) {
                    mcpResults.append(ParsedMCPInvocation(serverName: split.server, toolName: split.tool, timestamp: timestamp))
                } else if let category = classifyBuiltInTool(rawName, providerID: .antigravity) {
                    builtInResults.append(
                        ParsedBuiltInToolInvocation(
                            category: category,
                            toolName: rawName,
                            timestamp: timestamp
                        )
                    )
                }
            }
        }

        return (mcpResults, builtInResults)
    }

    static func parseCodexLineCombined(
        _ lineData: Data,
        needSessionThreadID: Bool,
        decoder: JSONDecoder
    ) -> (sessionThreadID: String?, mcp: [ParsedMCPInvocation], builtIn: [ParsedBuiltInToolInvocation]) {
        guard !lineData.isEmpty else { return (nil, [], []) }

        let maybeMeta = needSessionThreadID && lineData.range(of: sessionMetaNeedle) != nil
        let maybeMCP = lineData.range(of: lowerMCPNeedle) != nil
            || lineData.range(of: upperMCPNeedle) != nil
            || lineData.range(of: pascalMCPNeedle) != nil
        let maybeBuiltIn = lineData.range(of: functionCallNeedle) != nil
            || lineData.range(of: customToolCallNeedle) != nil
            || lineData.range(of: localShellCallNeedle) != nil
            || lineData.range(of: itemCompletedEventNeedle) != nil
            || lineData.range(of: itemCompletedTypeNeedle) != nil

        guard maybeMeta || maybeMCP || maybeBuiltIn,
              let dto = try? decoder.decode(CodexLineDTO.self, from: lineData) else {
            return (nil, [], [])
        }

        var sessionThreadID: String?
        if maybeMeta,
           dto.type == "session_meta",
           let id = normalizedNonEmpty(dto.payload?.id) {
            sessionThreadID = id
        }

        guard maybeMCP || maybeBuiltIn else {
            return (sessionThreadID, [], [])
        }

        let timestamp = QuotaFormatter.parseISO8601Date(dto.timestamp)
        var mcpResults: [ParsedMCPInvocation] = []
        var builtInResults: [ParsedBuiltInToolInvocation] = []

        if dto.type == "response_item", let payload = dto.payload {
            let pType = payload.type ?? ""
            let callID = normalizedNonEmpty(payload.callID)
            if pType == "function_call" || pType == "custom_tool_call" || pType == "mcp_tool_call" {
                if let server = normalizedNonEmpty(payload.server) {
                    let tool = normalizedNonEmpty(payload.tool)
                        ?? payload.name.flatMap { splitPrefixedMCPToolName($0)?.tool }
                        ?? normalizedNonEmpty(payload.name)
                        ?? "mcp_tool"
                    mcpResults.append(
                        ParsedMCPInvocation(
                            serverName: server,
                            toolName: tool,
                            timestamp: timestamp,
                            invocationID: callID
                        )
                    )
                } else if let name = payload.name,
                          let split = splitPrefixedMCPToolName(name) {
                    mcpResults.append(
                        ParsedMCPInvocation(
                            serverName: split.server,
                            toolName: split.tool,
                            timestamp: timestamp,
                            invocationID: callID
                        )
                    )
                }
            }
            if pType == "function_call" || pType == "custom_tool_call" || pType == "local_shell_call" {
                if normalizedNonEmpty(payload.server) == nil,
                   let rawName = normalizedNonEmpty(payload.name) ?? (pType == "local_shell_call" ? "local_shell_call" : nil),
                   !rawName.hasPrefix("mcp__"),
                   let category = classifyBuiltInTool(rawName, providerID: .codex) {
                    builtInResults.append(
                        ParsedBuiltInToolInvocation(
                            category: category,
                            toolName: rawName,
                            timestamp: timestamp,
                            invocationID: callID
                        )
                    )
                }
            }
        }

        if dto.type == "event_msg",
           let payload = dto.payload,
           payload.type == "item_completed",
           let item = payload.item {
            if isCodexMCPItemType(item.type),
               let parsed = extractCodexItem(item, timestamp: timestamp) {
                mcpResults.append(parsed)
            }
            if let builtIn = extractCodexBuiltInItem(item, timestamp: timestamp) {
                builtInResults.append(builtIn)
            }
        }

        if (dto.type == "item.completed" || dto.type == "item.started"),
           let item = dto.item {
            if isCodexMCPItemType(item.type),
               let parsed = extractCodexItem(item, timestamp: timestamp) {
                mcpResults.append(parsed)
            }
            if dto.type == "item.completed",
               let builtIn = extractCodexBuiltInItem(item, timestamp: timestamp) {
                builtInResults.append(builtIn)
            }
        }

        return (sessionThreadID, mcpResults, builtInResults)
    }

    static func extractCodexMCPFields(
        server: String?,
        tool: String?,
        name: String?,
        jsonID: String?,
        timestamp: Date?,
        invocationID: String?
    ) -> ParsedMCPInvocation? {
        let resolvedID = normalizedNonEmpty(invocationID) ?? normalizedNonEmpty(jsonID)
        if let resolvedServer = normalizedNonEmpty(server) {
            let resolvedTool = normalizedNonEmpty(tool)
                ?? name.flatMap { splitPrefixedMCPToolName($0)?.tool }
                ?? normalizedNonEmpty(name)
                ?? "mcp_tool"
            return ParsedMCPInvocation(
                serverName: resolvedServer,
                toolName: resolvedTool,
                timestamp: timestamp,
                invocationID: resolvedID
            )
        }
        if let name, let split = splitPrefixedMCPToolName(name) {
            return ParsedMCPInvocation(
                serverName: split.server,
                toolName: split.tool,
                timestamp: timestamp,
                invocationID: resolvedID
            )
        }
        return nil
    }

    static func classifyCodexSQLiteBuiltIn(
        itemType: String,
        dynamicToolName: String?,
        timestamp: Date?,
        invocationID: String?
    ) -> ParsedBuiltInToolInvocation? {
        let lowerType = itemType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard codexBuiltInItemTypes.contains(lowerType) else { return nil }

        var resolvedToolName = itemType
        if lowerType == "dynamictoolcall",
           let customName = normalizedNonEmpty(dynamicToolName) {
            resolvedToolName = customName
        }

        guard let category = classifyBuiltInTool(resolvedToolName, providerID: .codex) else {
            return nil
        }

        return ParsedBuiltInToolInvocation(
            category: category,
            toolName: resolvedToolName,
            timestamp: timestamp,
            invocationID: normalizedNonEmpty(invocationID)
        )
    }

    public static func parseClaudeLine(_ lineData: Data) -> [ParsedMCPInvocation] {
        guard !lineData.isEmpty,
              lineData.range(of: claudeNeedle) != nil,
              let dto = try? JSONDecoder().decode(ClaudeLineDTO.self, from: lineData),
              let blocks = dto.message?.content,
              !blocks.isEmpty else {
            return []
        }

        let timestamp = QuotaFormatter.parseISO8601Date(dto.timestamp)
        var results: [ParsedMCPInvocation] = []

        for block in blocks where block.type == "tool_use" {
            guard let name = block.name,
                  let split = splitPrefixedMCPToolName(name),
                  !isInternalHarnessServer(split.server, providerID: .claude) else {
                continue
            }
            results.append(
                ParsedMCPInvocation(
                    serverName: split.server,
                    toolName: split.tool,
                    timestamp: timestamp
                )
            )
        }
        return results
    }

    public static func parseCodexLine(_ lineData: Data) -> [ParsedMCPInvocation] {
        guard !lineData.isEmpty,
              lineData.range(of: lowerMCPNeedle) != nil
                  || lineData.range(of: upperMCPNeedle) != nil
                  || lineData.range(of: pascalMCPNeedle) != nil,
              let dto = try? JSONDecoder().decode(CodexLineDTO.self, from: lineData) else {
            return []
        }

        let timestamp = QuotaFormatter.parseISO8601Date(dto.timestamp)
        var results: [ParsedMCPInvocation] = []

        if dto.type == "response_item", let payload = dto.payload {
            let pType = payload.type ?? ""
            let callID = normalizedNonEmpty(payload.callID)
            if pType == "function_call" || pType == "custom_tool_call" || pType == "mcp_tool_call" {
                if let server = normalizedNonEmpty(payload.server) {
                    let tool = normalizedNonEmpty(payload.tool)
                        ?? payload.name.flatMap { splitPrefixedMCPToolName($0)?.tool }
                        ?? normalizedNonEmpty(payload.name)
                        ?? "mcp_tool"
                    results.append(
                        ParsedMCPInvocation(
                            serverName: server,
                            toolName: tool,
                            timestamp: timestamp,
                            invocationID: callID
                        )
                    )
                } else if let name = payload.name,
                          let split = splitPrefixedMCPToolName(name) {
                    results.append(
                        ParsedMCPInvocation(
                            serverName: split.server,
                            toolName: split.tool,
                            timestamp: timestamp,
                            invocationID: callID
                        )
                    )
                }
            }
        }

        if dto.type == "event_msg",
           let payload = dto.payload,
           payload.type == "item_completed",
           let item = payload.item,
           isCodexMCPItemType(item.type),
           let parsed = extractCodexItem(item, timestamp: timestamp) {
            results.append(parsed)
        }

        if (dto.type == "item.completed" || dto.type == "item.started"),
           let item = dto.item,
           isCodexMCPItemType(item.type),
           let parsed = extractCodexItem(item, timestamp: timestamp) {
            results.append(parsed)
        }

        return results
    }

    public static func parseCodexSQLiteItemJSON(
        _ data: Data,
        timestamp: Date?,
        invocationID: String?
    ) -> ParsedMCPInvocation? {
        guard !data.isEmpty,
              let item = try? JSONDecoder().decode(CodexLineDTO.ItemDTO.self, from: data) else {
            return nil
        }
        return extractCodexItem(item, timestamp: timestamp, overrideInvocationID: invocationID)
    }

    private static func isCodexMCPItemType(_ rawType: String?) -> Bool {
        let lower = rawType?.lowercased() ?? ""
        return lower == "mcptoolcall" || lower == "mcp_tool_call"
    }

    private static func extractCodexItem(
        _ item: CodexLineDTO.ItemDTO,
        timestamp: Date?,
        overrideInvocationID: String? = nil
    ) -> ParsedMCPInvocation? {
        let resolvedID = normalizedNonEmpty(overrideInvocationID) ?? normalizedNonEmpty(item.id)
        if let server = normalizedNonEmpty(item.server) {
            let tool = normalizedNonEmpty(item.tool)
                ?? item.name.flatMap { splitPrefixedMCPToolName($0)?.tool }
                ?? normalizedNonEmpty(item.name)
                ?? "mcp_tool"
            return ParsedMCPInvocation(
                serverName: server,
                toolName: tool,
                timestamp: timestamp,
                invocationID: resolvedID
            )
        }
        if let name = item.name, let split = splitPrefixedMCPToolName(name) {
            return ParsedMCPInvocation(
                serverName: split.server,
                toolName: split.tool,
                timestamp: timestamp,
                invocationID: resolvedID
            )
        }
        return nil
    }

    public static func parseAntigravityLine(_ lineData: Data) -> [ParsedMCPInvocation] {
        guard !lineData.isEmpty,
              lineData.range(of: lowerMCPNeedle) != nil
                  || lineData.range(of: upperMCPNeedle) != nil
                  || lineData.range(of: resourceNeedle) != nil,
              let dto = try? JSONDecoder().decode(AntigravityLineDTO.self, from: lineData),
              dto.type == "PLANNER_RESPONSE",
              let calls = dto.toolCalls,
              !calls.isEmpty else {
            return []
        }

        let timestamp = QuotaFormatter.parseISO8601Date(dto.createdAt)
        var results: [ParsedMCPInvocation] = []

        for call in calls {
            guard let rawName = call.name else { continue }
            let args = call.mergedArgs

            switch rawName {
            case "call_mcp_tool":
                if let server = unquotedArg(args["ServerName"] ?? args["serverName"] ?? args["server_name"]) {
                    let tool = unquotedArg(args["ToolName"] ?? args["toolName"] ?? args["tool_name"]) ?? "call_mcp_tool"
                    results.append(ParsedMCPInvocation(serverName: server, toolName: tool, timestamp: timestamp))
                }
            case "list_resources":
                if let server = unquotedArg(args["ServerName"] ?? args["serverName"] ?? args["server_name"]) {
                    results.append(ParsedMCPInvocation(serverName: server, toolName: "list_resources", timestamp: timestamp))
                }
            case "read_resource":
                if let server = unquotedArg(args["ServerName"] ?? args["serverName"] ?? args["server_name"]) {
                    results.append(ParsedMCPInvocation(serverName: server, toolName: "read_resource", timestamp: timestamp))
                }
            default:
                if let split = splitPrefixedMCPToolName(rawName) {
                    results.append(ParsedMCPInvocation(serverName: split.server, toolName: split.tool, timestamp: timestamp))
                }
            }
        }

        return results
    }

    public static func classifyBuiltInTool(_ rawName: String, providerID: ProviderID) -> BuiltInToolCategory? {
        let lower = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty,
              !lower.hasPrefix("mcp__"),
              !excludedBuiltInToolNames.contains(lower) else {
            return nil
        }

        if shellBuiltInToolNames.contains(lower) {
            return .shell
        }
        if filesBuiltInToolNames.contains(lower) {
            return .files
        }
        if webBuiltInToolNames.contains(lower) {
            return .web
        }
        if agentsBuiltInToolNames.contains(lower) {
            return .agents
        }
        return .other
    }

    public static func parseClaudeBuiltInLine(_ lineData: Data) -> [ParsedBuiltInToolInvocation] {
        guard !lineData.isEmpty,
              lineData.range(of: toolUseNeedle) != nil,
              let dto = try? JSONDecoder().decode(ClaudeLineDTO.self, from: lineData),
              let blocks = dto.message?.content,
              !blocks.isEmpty else {
            return []
        }

        let timestamp = QuotaFormatter.parseISO8601Date(dto.timestamp)
        var results: [ParsedBuiltInToolInvocation] = []

        for block in blocks where block.type == "tool_use" {
            guard let name = normalizedNonEmpty(block.name),
                  !name.hasPrefix("mcp__"),
                  let category = classifyBuiltInTool(name, providerID: .claude) else {
                continue
            }
            results.append(
                ParsedBuiltInToolInvocation(
                    category: category,
                    toolName: name,
                    timestamp: timestamp
                )
            )
        }

        return results
    }

    public static func parseAntigravityBuiltInLine(_ lineData: Data) -> [ParsedBuiltInToolInvocation] {
        guard !lineData.isEmpty,
              lineData.range(of: toolCallsNeedle) != nil,
              let dto = try? JSONDecoder().decode(AntigravityLineDTO.self, from: lineData),
              dto.type == "PLANNER_RESPONSE",
              let calls = dto.toolCalls,
              !calls.isEmpty else {
            return []
        }

        let timestamp = QuotaFormatter.parseISO8601Date(dto.createdAt)
        var results: [ParsedBuiltInToolInvocation] = []

        for call in calls {
            guard let rawName = normalizedNonEmpty(call.name) else { continue }
            switch rawName {
            case "call_mcp_tool", "list_resources", "read_resource":
                continue
            default:
                guard !rawName.hasPrefix("mcp__"),
                      let category = classifyBuiltInTool(rawName, providerID: .antigravity) else {
                    continue
                }
                results.append(
                    ParsedBuiltInToolInvocation(
                        category: category,
                        toolName: rawName,
                        timestamp: timestamp
                    )
                )
            }
        }

        return results
    }

    public static func parseCodexBuiltInLine(_ lineData: Data) -> [ParsedBuiltInToolInvocation] {
        guard !lineData.isEmpty,
              lineData.range(of: functionCallNeedle) != nil
                  || lineData.range(of: customToolCallNeedle) != nil
                  || lineData.range(of: localShellCallNeedle) != nil
                  || lineData.range(of: itemCompletedEventNeedle) != nil
                  || lineData.range(of: itemCompletedTypeNeedle) != nil,
              let dto = try? JSONDecoder().decode(CodexLineDTO.self, from: lineData) else {
            return []
        }

        let timestamp = QuotaFormatter.parseISO8601Date(dto.timestamp)
        var results: [ParsedBuiltInToolInvocation] = []

        if dto.type == "response_item", let payload = dto.payload {
            let pType = payload.type ?? ""
            let callID = normalizedNonEmpty(payload.callID)
            if pType == "function_call" || pType == "custom_tool_call" || pType == "local_shell_call" {
                if normalizedNonEmpty(payload.server) == nil,
                   let rawName = normalizedNonEmpty(payload.name) ?? (pType == "local_shell_call" ? "local_shell_call" : nil),
                   !rawName.hasPrefix("mcp__"),
                   let category = classifyBuiltInTool(rawName, providerID: .codex) {
                    results.append(
                        ParsedBuiltInToolInvocation(
                            category: category,
                            toolName: rawName,
                            timestamp: timestamp,
                            invocationID: callID
                        )
                    )
                }
            }
        }

        if dto.type == "event_msg",
           let payload = dto.payload,
           payload.type == "item_completed",
           let item = payload.item,
           let parsed = extractCodexBuiltInItem(item, timestamp: timestamp) {
            results.append(parsed)
        }

        if dto.type == "item.completed",
           let item = dto.item,
           let parsed = extractCodexBuiltInItem(item, timestamp: timestamp) {
            results.append(parsed)
        }

        return results
    }

    public static func parseCodexSQLiteBuiltInItem(
        itemType: String,
        itemJSON: Data,
        timestamp: Date?,
        invocationID: String?
    ) -> ParsedBuiltInToolInvocation? {
        let lowerType = itemType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard codexBuiltInItemTypes.contains(lowerType) else { return nil }

        var resolvedToolName = itemType
        if lowerType == "dynamictoolcall",
           !itemJSON.isEmpty,
           let item = try? JSONDecoder().decode(CodexLineDTO.ItemDTO.self, from: itemJSON),
           let customName = normalizedNonEmpty(item.name) {
            resolvedToolName = customName
        }

        guard let category = classifyBuiltInTool(resolvedToolName, providerID: .codex) else {
            return nil
        }

        return ParsedBuiltInToolInvocation(
            category: category,
            toolName: resolvedToolName,
            timestamp: timestamp,
            invocationID: normalizedNonEmpty(invocationID)
        )
    }

    private static func extractCodexBuiltInItem(
        _ item: CodexLineDTO.ItemDTO,
        timestamp: Date?
    ) -> ParsedBuiltInToolInvocation? {
        guard let rawType = normalizedNonEmpty(item.type) else { return nil }
        let lowerType = rawType.lowercased()
        guard codexBuiltInItemTypes.contains(lowerType) else { return nil }

        let toolName: String
        if lowerType == "dynamictoolcall" {
            toolName = normalizedNonEmpty(item.name) ?? rawType
        } else {
            toolName = rawType
        }

        guard let category = classifyBuiltInTool(toolName, providerID: .codex) else {
            return nil
        }

        return ParsedBuiltInToolInvocation(
            category: category,
            toolName: toolName,
            timestamp: timestamp,
            invocationID: normalizedNonEmpty(item.id)
        )
    }

    public static func parseClaudeConfiguredServers(claudeJSONData: Data?, settingsJSONData: Data?) -> Set<String> {
        var configured: Set<String> = []

        if let claudeJSONData,
           !claudeJSONData.isEmpty,
           let root = try? JSONSerialization.jsonObject(with: claudeJSONData) as? [String: Any] {
            if let globalServers = root["mcpServers"] as? [String: Any] {
                for key in globalServers.keys where !key.isEmpty && !isInternalHarnessServer(key, providerID: .claude) {
                    configured.insert(key)
                }
            }
            if let projects = root["projects"] as? [String: Any] {
                for projectObj in projects.values {
                    if let projectDict = projectObj as? [String: Any],
                       let projectServers = projectDict["mcpServers"] as? [String: Any] {
                        for key in projectServers.keys where !key.isEmpty && !isInternalHarnessServer(key, providerID: .claude) {
                            configured.insert(key)
                        }
                    }
                }
            }
        }

        if let settingsJSONData,
           !settingsJSONData.isEmpty,
           let root = try? JSONSerialization.jsonObject(with: settingsJSONData) as? [String: Any],
           let servers = root["mcpServers"] as? [String: Any] {
            for key in servers.keys where !key.isEmpty && !isInternalHarnessServer(key, providerID: .claude) {
                configured.insert(key)
            }
        }

        return configured
    }

    public static func parseCodexConfiguredServers(fromTOML content: String) -> Set<String> {
        var servers: Set<String> = []
        let prefix = "[mcp_servers."

        for rawLine in content.split(whereSeparator: \.isNewline) {
            let trimmed = stripTOMLComment(from: String(rawLine))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix(prefix), trimmed.hasSuffix("]") else { continue }

            let innerStart = trimmed.index(trimmed.startIndex, offsetBy: prefix.count)
            let innerEnd = trimmed.index(before: trimmed.endIndex)
            guard innerStart < innerEnd else { continue }

            let inside = String(trimmed[innerStart..<innerEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rootName: String
            if let dotIndex = firstUnquotedDotIndex(in: inside) {
                rootName = String(inside[..<dotIndex])
            } else {
                rootName = inside
            }

            let cleaned = stripSurroundingQuotes(rootName)
            if !cleaned.isEmpty {
                servers.insert(cleaned)
            }
        }

        return servers
    }

    public static func parseAntigravityConfiguredServers(mcpConfigData: Data?) -> Set<String> {
        guard let mcpConfigData,
              !mcpConfigData.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: mcpConfigData) as? [String: Any],
              let servers = root["mcpServers"] as? [String: Any] else {
            return []
        }
        return Set(servers.keys.filter { !$0.isEmpty })
    }

    private static func normalizedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func unquotedArg(_ arg: FlexibleJSONString?) -> String? {
        guard let raw = arg?.stringValue else { return nil }
        let cleaned = stripSurroundingQuotes(raw)
        return cleaned.isEmpty ? nil : cleaned
    }

    static func stripSurroundingQuotes(_ raw: String) -> String {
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

    static func stripTOMLComment(from line: String) -> String {
        var inSingle = false
        var inDouble = false
        var escaped = false
        for idx in line.indices {
            let ch = line[idx]
            if escaped {
                escaped = false
                continue
            }
            if ch == "\\" && inDouble {
                escaped = true
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
            } else if ch == "'" && !inDouble {
                inSingle.toggle()
            } else if ch == "#" && !inSingle && !inDouble {
                return String(line[..<idx])
            }
        }
        return line
    }

    static func firstUnquotedDotIndex(in text: String) -> String.Index? {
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
}

/// Lightweight, read-only scanner extracting observed MCP calls and configured MCP servers across AI providers.
public final class LocalMCPUsageScanner: Sendable {
    private struct FileServerAggregate: Sendable {
        var originalServerName: String
        var callCount: Int
        var lastUsedAt: Date?
        var toolCounts: [String: Int]
    }

    private struct FileBuiltInAggregate: Sendable {
        var category: BuiltInToolCategory
        var callCount: Int
        var lastUsedAt: Date?
        var toolCounts: [String: Int]
    }

    private struct ItemIDDigest: Hashable, Sendable {
        let lo: UInt64
        let hi: UInt64

        init(_ string: String) {
            var h1: UInt64 = 0xcbf2_9ce4_8422_2325
            var h2: UInt64 = 0x8422_2325_cbf2_9ce4
            for byte in string.utf8 {
                h1 ^= UInt64(byte)
                h1 &*= 0x100_0000_01b3
                h2 &*= 0x100_0000_01b3
                h2 ^= UInt64(byte)
            }
            self.lo = h1
            self.hi = h2
        }
    }

    private struct CachedTranscriptScan: Sendable {
        let fileSize: UInt64
        let modifiedAt: Date
        let servers: [String: FileServerAggregate]
        let serversByDate: [String: [String: FileServerAggregate]]
        let builtInCategories: [BuiltInToolCategory: FileBuiltInAggregate]
        let builtInCategoriesByDate: [String: [BuiltInToolCategory: FileBuiltInAggregate]]
    }

    private struct FileScanResult: Sendable {
        let servers: [String: FileServerAggregate]
        let serversByDate: [String: [String: FileServerAggregate]]
        let builtInCategories: [BuiltInToolCategory: FileBuiltInAggregate]
        let builtInCategoriesByDate: [String: [BuiltInToolCategory: FileBuiltInAggregate]]
    }

    private struct SQLiteThreadSessionDetail: Sendable {
        var updatedAt: Date
        var servers: [String: FileServerAggregate]
        var builtInCategories: [BuiltInToolCategory: FileBuiltInAggregate]
    }

    private struct CachedCodexSQLiteAggregate: Sendable {
        let dbSize: UInt64
        let dbModifiedAt: Date
        let walSize: UInt64
        let walModifiedAt: Date?
        let cutoffDayKey: String
        let recent30dKey: String
        let threadIDs: [String]
        let threadIndexByID: [String: UInt32]
        let latestTimestampByThreadIndex: [UInt32: Date]
        let topRecentSessions: [UInt32: SQLiteThreadSessionDetail]
        let seenMCPItemIDs: Set<ItemIDDigest>
        let seenBuiltInItemIDs: Set<ItemIDDigest>
        let itemIDToThreadIndex: [ItemIDDigest: UInt32]
        let merged30dByKey: [String: MergedServerAggregate]
        let mergedAllTimeByKey: [String: MergedServerAggregate]
        let dailyCallsByDateAndKey: [String: [String: Int]]
        let sessionIndices30dByServer: [String: Set<UInt32>]
        let sessionIndicesAllTimeByServer: [String: Set<UInt32>]
        let merged30dBuiltInByCategory: [BuiltInToolCategory: MergedBuiltInCategoryAggregate]
        let mergedAllTimeBuiltInByCategory: [BuiltInToolCategory: MergedBuiltInCategoryAggregate]
        let dailyBuiltInByDateAndCategory: [String: [String: Int]]
        let sessionIndices30dByCategory: [BuiltInToolCategory: Set<UInt32>]
        let sessionIndicesAllTimeByCategory: [BuiltInToolCategory: Set<UInt32>]
    }

    private struct CachedCodexRolloutScan: Sendable {
        let fileSize: UInt64
        let modifiedAt: Date
        let sessionThreadID: String?
        let invocations: [ParsedMCPInvocation]
        let builtInInvocations: [ParsedBuiltInToolInvocation]
    }

    private struct FileFingerprint: Equatable, Sendable {
        let path: String
        let fileSize: UInt64
        let modifiedAt: Date?
    }

    private struct AllProvidersFingerprint: Equatable, Sendable {
        let historyCutoffDayKey: String
        let recent30dKey: String
        let catalogVersion: String
        let configFiles: [FileFingerprint]
        let metadataFiles: [FileFingerprint]
        let codexDB: [FileFingerprint]
        let claudeTranscripts: [FileFingerprint]
        let codexRollouts: [FileFingerprint]
        let antigravityTranscripts: [FileFingerprint]
    }

    private struct CachedAllProvidersScan: Sendable {
        let fingerprint: AllProvidersFingerprint
        let summaries: [ProviderMCPSummary]
    }

    private struct MergedServerAggregate: Sendable {
        var serverName: String
        var callCount: Int = 0
        var sessionCount: Int = 0
        var lastUsedAt: Date?
        var toolCounts: [String: Int] = [:]
        var isConfigured: Bool = false
        var isActiveSession: Bool = false
    }

    private struct MergedBuiltInCategoryAggregate: Sendable {
        var category: BuiltInToolCategory
        var callCount: Int = 0
        var sessionCount: Int = 0
        var lastUsedAt: Date?
        var toolCounts: [String: Int] = [:]
        var isActiveSession: Bool = false
    }

    private let antigravityBrainDirectory: URL
    private let antigravityMCPConfigURL: URL
    private let codexSessionsDirectory: URL
    private let codexConfigURL: URL
    private let codexThreadHistoryURL: URL
    private let claudeProjectsDirectory: URL
    private let claudeJSONURL: URL
    private let claudeSettingsURL: URL
    private let metadataResolver: LocalMCPMetadataResolver
    private let maxTranscriptsPerProvider: Int
    private let historyLookbackWindowSeconds: TimeInterval = 365 * 24 * 60 * 60
    private let recent30dWindowSeconds: TimeInterval = 30 * 24 * 60 * 60
    private let cacheLock = OSAllocatedUnfairLock<[String: CachedTranscriptScan]>(initialState: [:])
    private let codexSQLiteCacheLock = OSAllocatedUnfairLock<CachedCodexSQLiteAggregate?>(initialState: nil)
    private let codexRolloutCacheLock = OSAllocatedUnfairLock<[String: CachedCodexRolloutScan]>(initialState: [:])
    private let allProvidersCacheLock = OSAllocatedUnfairLock<CachedAllProvidersScan?>(initialState: nil)

    public init(
        antigravityBrainDirectory: URL? = nil,
        antigravityMCPConfigURL: URL? = nil,
        codexSessionsDirectory: URL? = nil,
        codexConfigURL: URL? = nil,
        codexThreadHistoryURL: URL? = nil,
        claudeProjectsDirectory: URL? = nil,
        claudeJSONURL: URL? = nil,
        claudeSettingsURL: URL? = nil,
        antigravityMCPDirectory: URL? = nil,
        antigravityPluginsDirectory: URL? = nil,
        codexPluginsCacheDirectory: URL? = nil,
        claudeInstalledPluginsURL: URL? = nil,
        catalogProvider: (@Sendable () -> ParametricCatalog)? = nil,
        maxTranscriptsPerProvider: Int = 180
    ) {
        let home = FileManager.default.homeDirectoryForCurrentUser

        self.antigravityBrainDirectory = antigravityBrainDirectory
            ?? home.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
        if let antigravityMCPConfigURL {
            self.antigravityMCPConfigURL = antigravityMCPConfigURL
        } else if let antigravityBrainDirectory {
            self.antigravityMCPConfigURL = antigravityBrainDirectory
                .deletingLastPathComponent()
                .appendingPathComponent("mcp_config.json", isDirectory: false)
        } else {
            self.antigravityMCPConfigURL = home.appendingPathComponent(".gemini/antigravity/mcp_config.json", isDirectory: false)
        }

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

        if let codexThreadHistoryURL {
            self.codexThreadHistoryURL = codexThreadHistoryURL
        } else if let codexSessionsDirectory {
            self.codexThreadHistoryURL = codexSessionsDirectory
                .deletingLastPathComponent()
                .appendingPathComponent("thread_history_1.sqlite", isDirectory: false)
        } else {
            self.codexThreadHistoryURL = home.appendingPathComponent(".codex/thread_history_1.sqlite", isDirectory: false)
        }

        self.claudeProjectsDirectory = claudeProjectsDirectory
            ?? home.appendingPathComponent(".claude/projects", isDirectory: true)
        if let claudeJSONURL {
            self.claudeJSONURL = claudeJSONURL
        } else if let claudeProjectsDirectory {
            self.claudeJSONURL = claudeProjectsDirectory
                .deletingLastPathComponent()
                .appendingPathComponent(".claude.json", isDirectory: false)
        } else {
            self.claudeJSONURL = home.appendingPathComponent(".claude.json", isDirectory: false)
        }

        if let claudeSettingsURL {
            self.claudeSettingsURL = claudeSettingsURL
        } else if let claudeProjectsDirectory {
            self.claudeSettingsURL = claudeProjectsDirectory
                .deletingLastPathComponent()
                .appendingPathComponent("settings.json", isDirectory: false)
        } else {
            self.claudeSettingsURL = home.appendingPathComponent(".claude/settings.json", isDirectory: false)
        }

        let resolvedAntigravityMCPDirectory: URL = antigravityMCPDirectory ?? {
            if let antigravityMCPConfigURL {
                return antigravityMCPConfigURL
                    .deletingLastPathComponent()
                    .appendingPathComponent("mcp", isDirectory: true)
            }
            if let antigravityBrainDirectory {
                return antigravityBrainDirectory
                    .deletingLastPathComponent()
                    .appendingPathComponent("mcp", isDirectory: true)
            }
            return home.appendingPathComponent(".gemini/antigravity/mcp", isDirectory: true)
        }()

        let resolvedAntigravityPluginsDirectory: URL = antigravityPluginsDirectory ?? {
            if antigravityBrainDirectory != nil || antigravityMCPConfigURL != nil {
                let base = (antigravityMCPConfigURL ?? antigravityBrainDirectory!).deletingLastPathComponent()
                return base.appendingPathComponent("plugins", isDirectory: true)
            }
            return home.appendingPathComponent(".gemini/config/plugins", isDirectory: true)
        }()

        let resolvedCodexPluginsCacheDirectory: URL = codexPluginsCacheDirectory ?? {
            if let codexConfigURL {
                return codexConfigURL
                    .deletingLastPathComponent()
                    .appendingPathComponent("plugins/cache", isDirectory: true)
            }
            if let codexSessionsDirectory {
                return codexSessionsDirectory
                    .deletingLastPathComponent()
                    .appendingPathComponent("plugins/cache", isDirectory: true)
            }
            if let codexThreadHistoryURL {
                return codexThreadHistoryURL
                    .deletingLastPathComponent()
                    .appendingPathComponent("plugins/cache", isDirectory: true)
            }
            return home.appendingPathComponent(".codex/plugins/cache", isDirectory: true)
        }()

        let resolvedClaudeInstalledPluginsURL: URL = claudeInstalledPluginsURL ?? {
            if let claudeSettingsURL {
                return claudeSettingsURL
                    .deletingLastPathComponent()
                    .appendingPathComponent("plugins/installed_plugins.json", isDirectory: false)
            }
            if let claudeProjectsDirectory {
                return claudeProjectsDirectory
                    .deletingLastPathComponent()
                    .appendingPathComponent("plugins/installed_plugins.json", isDirectory: false)
            }
            if let claudeJSONURL {
                return claudeJSONURL
                    .deletingLastPathComponent()
                    .appendingPathComponent("plugins/installed_plugins.json", isDirectory: false)
            }
            return home.appendingPathComponent(".claude/plugins/installed_plugins.json", isDirectory: false)
        }()

        self.metadataResolver = LocalMCPMetadataResolver(
            antigravityMCPDirectory: resolvedAntigravityMCPDirectory,
            antigravityPluginsDirectory: resolvedAntigravityPluginsDirectory,
            codexPluginsCacheDirectory: resolvedCodexPluginsCacheDirectory,
            claudeInstalledPluginsURL: resolvedClaudeInstalledPluginsURL,
            homeDirectory: home,
            catalogProvider: catalogProvider
        )
        self.maxTranscriptsPerProvider = max(1, maxTranscriptsPerProvider)
    }

    public func scanAllProviders(now: Date = Date()) -> [ProviderMCPSummary] {
        let historyCutoffDate = now.addingTimeInterval(-historyLookbackWindowSeconds)
        let recent30dCutoffDate = now.addingTimeInterval(-recent30dWindowSeconds)
        let historyCutoffDayKey = QuotaFormatter.isoDateString(from: historyCutoffDate)
        let recent30dKey = QuotaFormatter.isoDateString(from: recent30dCutoffDate)

        let claudeTranscripts = Array(collectClaudeTranscripts(since: historyCutoffDate).prefix(maxTranscriptsPerProvider))
        let codexRollouts = Array(collectCodexTranscripts(since: historyCutoffDate).prefix(maxTranscriptsPerProvider))
        let antigravityTranscripts = Array(collectAntigravityTranscripts(since: historyCutoffDate).prefix(maxTranscriptsPerProvider))

        let configFingerprints = [
            fileFingerprint(of: claudeJSONURL),
            fileFingerprint(of: claudeSettingsURL),
            fileFingerprint(of: codexConfigURL),
            fileFingerprint(of: antigravityMCPConfigURL)
        ]
        let walURL = URL(fileURLWithPath: codexThreadHistoryURL.path + "-wal")
        let codexDBFingerprints = [
            fileFingerprint(of: codexThreadHistoryURL),
            fileFingerprint(of: walURL)
        ]

        let fingerprint = AllProvidersFingerprint(
            historyCutoffDayKey: historyCutoffDayKey,
            recent30dKey: recent30dKey,
            catalogVersion: metadataResolver.catalogVersion(),
            configFiles: configFingerprints,
            metadataFiles: metadataResolver.fingerprintPaths().map { pathFingerprint(of: $0) },
            codexDB: codexDBFingerprints,
            claudeTranscripts: claudeTranscripts.map { FileFingerprint(path: $0.url.path, fileSize: $0.fileSize, modifiedAt: $0.modifiedAt) },
            codexRollouts: codexRollouts.map { FileFingerprint(path: $0.url.path, fileSize: $0.fileSize, modifiedAt: $0.modifiedAt) },
            antigravityTranscripts: antigravityTranscripts.map { FileFingerprint(path: $0.url.path, fileSize: $0.fileSize, modifiedAt: $0.modifiedAt) }
        )

        if let cached = allProvidersCacheLock.withLock({ $0 }), cached.fingerprint == fingerprint {
            return cached.summaries
        }

        let claudeJSONData = readBoundedData(from: claudeJSONURL)
        let claudeSettingsData = readBoundedData(from: claudeSettingsURL)
        let codexConfigContent = readBoundedData(from: codexConfigURL).flatMap { String(data: $0, encoding: .utf8) }
        let antigravityMCPConfigData = readBoundedData(from: antigravityMCPConfigURL)

        let claudeConfiguredServers = MCPUsageParser.parseClaudeConfiguredServers(
            claudeJSONData: claudeJSONData,
            settingsJSONData: claudeSettingsData
        )
        let codexConfiguredServers = codexConfigContent.map(MCPUsageParser.parseCodexConfiguredServers(fromTOML:)) ?? []
        let antigravityConfiguredServers = MCPUsageParser.parseAntigravityConfiguredServers(mcpConfigData: antigravityMCPConfigData)

        var mergedCommandPaths: [String: [String]] = [:]
        func mergeCommandPaths(_ source: [String: [String]]) {
            for (serverName, paths) in source {
                let lower = serverName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !lower.isEmpty else { continue }
                var existing = mergedCommandPaths[lower] ?? []
                for path in paths where !existing.contains(path) {
                    existing.append(path)
                }
                mergedCommandPaths[lower] = existing
            }
        }
        mergeCommandPaths(LocalMCPMetadataResolver.parseJSONServerCommandArgs(data: antigravityMCPConfigData, includeNestedProjects: false))
        mergeCommandPaths(LocalMCPMetadataResolver.parseJSONServerCommandArgs(data: claudeJSONData, includeNestedProjects: true))
        mergeCommandPaths(LocalMCPMetadataResolver.parseJSONServerCommandArgs(data: claudeSettingsData, includeNestedProjects: false))
        if let codexConfigContent {
            mergeCommandPaths(LocalMCPMetadataResolver.parseCodexTOMLServerCommandArgs(fromTOML: codexConfigContent))
        }

        let metadataSnapshot = metadataResolver.prepareSnapshot(configuredCommandPathsByServer: mergedCommandPaths)

        let claudeSummary = scanProvider(
            providerID: .claude,
            transcripts: claudeTranscripts,
            configuredServers: claudeConfiguredServers,
            recent30dKey: recent30dKey,
            metadata: metadataSnapshot,
            combinedParser: MCPUsageParser.parseClaudeLineCombined
        )
        let codexSummary = scanCodexProvider(
            rollouts: codexRollouts,
            configuredServers: codexConfiguredServers,
            since: historyCutoffDate,
            recent30dKey: recent30dKey,
            metadata: metadataSnapshot
        )
        let antigravitySummary = scanProvider(
            providerID: .antigravity,
            transcripts: antigravityTranscripts,
            configuredServers: antigravityConfiguredServers,
            recent30dKey: recent30dKey,
            metadata: metadataSnapshot,
            combinedParser: MCPUsageParser.parseAntigravityLineCombined
        )

        let activeTranscriptPaths = Set(
            claudeTranscripts.map(\.url.path) + antigravityTranscripts.map(\.url.path)
        )
        cacheLock.withLock { cache in
            for key in cache.keys where !activeTranscriptPaths.contains(key) {
                cache.removeValue(forKey: key)
            }
        }

        let activeRolloutPaths = Set(codexRollouts.map(\.url.path))
        codexRolloutCacheLock.withLock { cache in
            for key in cache.keys where !activeRolloutPaths.contains(key) {
                cache.removeValue(forKey: key)
            }
        }

        let sortedSummaries = [claudeSummary, codexSummary, antigravitySummary]
            .filter(\.hasAnyActivity)
            .sorted { lhs, rhs in
                let lhsHasUsage = !lhs.usedServers.isEmpty
                let rhsHasUsage = !rhs.usedServers.isEmpty
                if lhsHasUsage != rhsHasUsage {
                    return lhsHasUsage && !rhsHasUsage
                }
                if lhs.totalCalls != rhs.totalCalls {
                    return lhs.totalCalls > rhs.totalCalls
                }
                if lhs.totalBuiltInCalls != rhs.totalBuiltInCalls {
                    return lhs.totalBuiltInCalls > rhs.totalBuiltInCalls
                }
                let lhsDate = lhs.latestActivityAt ?? .distantPast
                let rhsDate = rhs.latestActivityAt ?? .distantPast
                if lhsDate != rhsDate {
                    return lhsDate > rhsDate
                }
                return lhs.providerID.displayName.localizedCaseInsensitiveCompare(rhs.providerID.displayName) == .orderedAscending
            }

        allProvidersCacheLock.withLock {
            $0 = CachedAllProvidersScan(fingerprint: fingerprint, summaries: sortedSummaries)
        }
        return sortedSummaries
    }

    private struct TranscriptCandidate {
        let url: URL
        let fileSize: UInt64
        let modifiedAt: Date
    }

    private func scanCodexProvider(
        rollouts: [TranscriptCandidate],
        configuredServers: Set<String>,
        since historyCutoffDate: Date,
        recent30dKey: String,
        metadata: LocalMCPMetadataResolver.Snapshot
    ) -> ProviderMCPSummary {
        let configuredLowerKeys = Set(configuredServers.map { $0.lowercased() })

        let sqliteAggregate = loadCodexSQLiteAggregate(since: historyCutoffDate, recent30dKey: recent30dKey)

        var merged30dByKey: [String: MergedServerAggregate] = sqliteAggregate?.merged30dByKey ?? [:]
        var mergedAllTimeByKey: [String: MergedServerAggregate] = sqliteAggregate?.mergedAllTimeByKey ?? [:]
        var dailyCallsByDateAndKey: [String: [String: Int]] = sqliteAggregate?.dailyCallsByDateAndKey ?? [:]
        var merged30dBuiltInByCategory: [BuiltInToolCategory: MergedBuiltInCategoryAggregate] = sqliteAggregate?.merged30dBuiltInByCategory ?? [:]
        var mergedAllTimeBuiltInByCategory: [BuiltInToolCategory: MergedBuiltInCategoryAggregate] = sqliteAggregate?.mergedAllTimeBuiltInByCategory ?? [:]
        var dailyBuiltInByDateAndCategory: [String: [String: Int]] = sqliteAggregate?.dailyBuiltInByDateAndCategory ?? [:]

        for configuredName in configuredServers {
            let key = configuredName.lowercased()
            if var existing30 = merged30dByKey[key] {
                existing30.isConfigured = true
                merged30dByKey[key] = existing30
            } else {
                merged30dByKey[key] = MergedServerAggregate(serverName: configuredName, isConfigured: true)
            }
            if var existingAll = mergedAllTimeByKey[key] {
                existingAll.isConfigured = true
                mergedAllTimeByKey[key] = existingAll
            } else {
                mergedAllTimeByKey[key] = MergedServerAggregate(serverName: configuredName, isConfigured: true)
            }
        }

        var seenItemIDs = sqliteAggregate?.seenMCPItemIDs ?? []
        var seenBuiltInIDs = sqliteAggregate?.seenBuiltInItemIDs ?? []
        let threadIDs = sqliteAggregate?.threadIDs ?? []
        let threadIndexByID = sqliteAggregate?.threadIndexByID ?? [:]
        let itemIDToThreadIndex = sqliteAggregate?.itemIDToThreadIndex ?? [:]
        var sessionIndices30dByServer = sqliteAggregate?.sessionIndices30dByServer ?? [:]
        var sessionIndicesAllTimeByServer = sqliteAggregate?.sessionIndicesAllTimeByServer ?? [:]
        var sessionIndices30dByCategory = sqliteAggregate?.sessionIndices30dByCategory ?? [:]
        var sessionIndicesAllTimeByCategory = sqliteAggregate?.sessionIndicesAllTimeByCategory ?? [:]

        var latestTimestampBySessionIndex: [UInt32: Date] = sqliteAggregate?.latestTimestampByThreadIndex ?? [:]
        var sessionDetailsByIndex: [UInt32: SQLiteThreadSessionDetail] = sqliteAggregate?.topRecentSessions ?? [:]
        var extraSessionIDByIndex: [UInt32: String] = [:]
        var extraIndexByFilePath: [String: UInt32] = [:]
        var nextExtraIndex = UInt32(threadIDs.count)

        func resolveSessionIndex(matchedThreadID: String?, filePath: String) -> UInt32 {
            if let matchedThreadID {
                if let existingIdx = threadIndexByID[matchedThreadID] {
                    return existingIdx
                }
                let syntheticKey = "thread:\(matchedThreadID)"
                if let existingExtra = extraIndexByFilePath[syntheticKey] {
                    return existingExtra
                }
                let idx = nextExtraIndex
                nextExtraIndex &+= 1
                extraIndexByFilePath[syntheticKey] = idx
                extraSessionIDByIndex[idx] = matchedThreadID
                return idx
            }
            if let existing = extraIndexByFilePath[filePath] {
                return existing
            }
            let idx = nextExtraIndex
            nextExtraIndex &+= 1
            extraIndexByFilePath[filePath] = idx
            extraSessionIDByIndex[idx] = URL(fileURLWithPath: filePath).deletingPathExtension().lastPathComponent
            return idx
        }

        func touchSessionTimestamp(_ sessionIndex: UInt32, effectiveDate: Date) {
            if let currentSessionMax = latestTimestampBySessionIndex[sessionIndex] {
                if effectiveDate > currentSessionMax {
                    latestTimestampBySessionIndex[sessionIndex] = effectiveDate
                }
            } else {
                latestTimestampBySessionIndex[sessionIndex] = effectiveDate
            }
        }

        func recordInvocation(
            _ inv: ParsedMCPInvocation,
            sessionIndex: UInt32,
            effectiveDate: Date
        ) {
            let key = inv.serverName.lowercased()
            let dateKey = QuotaFormatter.isoDateString(from: effectiveDate)

            var allTimeMerged = mergedAllTimeByKey[key] ?? MergedServerAggregate(serverName: inv.serverName)
            allTimeMerged.serverName = inv.serverName
            allTimeMerged.callCount += 1
            if let existingLast = allTimeMerged.lastUsedAt {
                if effectiveDate > existingLast {
                    allTimeMerged.lastUsedAt = effectiveDate
                }
            } else {
                allTimeMerged.lastUsedAt = effectiveDate
            }
            allTimeMerged.toolCounts[inv.toolName, default: 0] += 1
            mergedAllTimeByKey[key] = allTimeMerged
            sessionIndicesAllTimeByServer[key, default: []].insert(sessionIndex)

            if dateKey >= recent30dKey {
                var merged30d = merged30dByKey[key] ?? MergedServerAggregate(serverName: inv.serverName)
                merged30d.serverName = inv.serverName
                merged30d.callCount += 1
                if let existingLast = merged30d.lastUsedAt {
                    if effectiveDate > existingLast {
                        merged30d.lastUsedAt = effectiveDate
                    }
                } else {
                    merged30d.lastUsedAt = effectiveDate
                }
                merged30d.toolCounts[inv.toolName, default: 0] += 1
                merged30dByKey[key] = merged30d
                sessionIndices30dByServer[key, default: []].insert(sessionIndex)
            }

            var detail = sessionDetailsByIndex[sessionIndex] ?? SQLiteThreadSessionDetail(
                updatedAt: effectiveDate,
                servers: [:],
                builtInCategories: [:]
            )
            if effectiveDate > detail.updatedAt {
                detail.updatedAt = effectiveDate
            }
            var sessionAgg = detail.servers[key] ?? FileServerAggregate(
                originalServerName: inv.serverName,
                callCount: 0,
                lastUsedAt: effectiveDate,
                toolCounts: [:]
            )
            sessionAgg.originalServerName = inv.serverName
            sessionAgg.callCount += 1
            if let existingSessionLast = sessionAgg.lastUsedAt {
                if effectiveDate > existingSessionLast {
                    sessionAgg.lastUsedAt = effectiveDate
                }
            } else {
                sessionAgg.lastUsedAt = effectiveDate
            }
            sessionAgg.toolCounts[inv.toolName, default: 0] += 1
            detail.servers[key] = sessionAgg
            sessionDetailsByIndex[sessionIndex] = detail

            touchSessionTimestamp(sessionIndex, effectiveDate: effectiveDate)
            dailyCallsByDateAndKey[dateKey, default: [:]][key, default: 0] += 1
        }

        func recordBuiltInInvocation(
            _ inv: ParsedBuiltInToolInvocation,
            sessionIndex: UInt32,
            effectiveDate: Date
        ) {
            let dateKey = QuotaFormatter.isoDateString(from: effectiveDate)

            var allTimeMerged = mergedAllTimeBuiltInByCategory[inv.category] ?? MergedBuiltInCategoryAggregate(category: inv.category)
            allTimeMerged.callCount += 1
            if let existingLast = allTimeMerged.lastUsedAt {
                if effectiveDate > existingLast {
                    allTimeMerged.lastUsedAt = effectiveDate
                }
            } else {
                allTimeMerged.lastUsedAt = effectiveDate
            }
            allTimeMerged.toolCounts[inv.toolName, default: 0] += 1
            mergedAllTimeBuiltInByCategory[inv.category] = allTimeMerged
            sessionIndicesAllTimeByCategory[inv.category, default: []].insert(sessionIndex)

            if dateKey >= recent30dKey {
                var merged30d = merged30dBuiltInByCategory[inv.category] ?? MergedBuiltInCategoryAggregate(category: inv.category)
                merged30d.callCount += 1
                if let existingLast = merged30d.lastUsedAt {
                    if effectiveDate > existingLast {
                        merged30d.lastUsedAt = effectiveDate
                    }
                } else {
                    merged30d.lastUsedAt = effectiveDate
                }
                merged30d.toolCounts[inv.toolName, default: 0] += 1
                merged30dBuiltInByCategory[inv.category] = merged30d
                sessionIndices30dByCategory[inv.category, default: []].insert(sessionIndex)
            }

            var detail = sessionDetailsByIndex[sessionIndex] ?? SQLiteThreadSessionDetail(
                updatedAt: effectiveDate,
                servers: [:],
                builtInCategories: [:]
            )
            if effectiveDate > detail.updatedAt {
                detail.updatedAt = effectiveDate
            }
            var sessionAgg = detail.builtInCategories[inv.category] ?? FileBuiltInAggregate(
                category: inv.category,
                callCount: 0,
                lastUsedAt: effectiveDate,
                toolCounts: [:]
            )
            sessionAgg.callCount += 1
            if let existingSessionLast = sessionAgg.lastUsedAt {
                if effectiveDate > existingSessionLast {
                    sessionAgg.lastUsedAt = effectiveDate
                }
            } else {
                sessionAgg.lastUsedAt = effectiveDate
            }
            sessionAgg.toolCounts[inv.toolName, default: 0] += 1
            detail.builtInCategories[inv.category] = sessionAgg
            sessionDetailsByIndex[sessionIndex] = detail

            touchSessionTimestamp(sessionIndex, effectiveDate: effectiveDate)
            dailyBuiltInByDateAndCategory[dateKey, default: [:]][inv.category.rawValue, default: 0] += 1
        }

        for candidate in rollouts {
            let rolloutScan = scanCodexRolloutCached(candidate: candidate)
            let stem = candidate.url.deletingPathExtension().lastPathComponent
            let matchedThreadID: String? = {
                for inv in rolloutScan.invocations {
                    if let itemID = inv.invocationID, !itemID.isEmpty,
                       let idx = itemIDToThreadIndex[ItemIDDigest(itemID)] {
                        return threadIDs[Int(idx)]
                    }
                }
                for inv in rolloutScan.builtInInvocations {
                    if let itemID = inv.invocationID, !itemID.isEmpty,
                       let idx = itemIDToThreadIndex[ItemIDDigest(itemID)] {
                        return threadIDs[Int(idx)]
                    }
                }
                if let sessionThreadID = rolloutScan.sessionThreadID {
                    return sessionThreadID
                }
                return threadIDs.first { stem.contains($0) }
            }()

            let sessionIndex = resolveSessionIndex(matchedThreadID: matchedThreadID, filePath: candidate.url.path)
            touchSessionTimestamp(sessionIndex, effectiveDate: candidate.modifiedAt)

            for inv in rolloutScan.invocations {
                if let itemID = inv.invocationID, !itemID.isEmpty {
                    let digest = ItemIDDigest(itemID)
                    if seenItemIDs.contains(digest) {
                        continue
                    }
                    seenItemIDs.insert(digest)
                }
                recordInvocation(
                    inv,
                    sessionIndex: sessionIndex,
                    effectiveDate: inv.timestamp ?? candidate.modifiedAt
                )
            }

            for inv in rolloutScan.builtInInvocations {
                if let itemID = inv.invocationID, !itemID.isEmpty {
                    let digest = ItemIDDigest(itemID)
                    if seenBuiltInIDs.contains(digest) {
                        continue
                    }
                    seenBuiltInIDs.insert(digest)
                }
                recordBuiltInInvocation(
                    inv,
                    sessionIndex: sessionIndex,
                    effectiveDate: inv.timestamp ?? candidate.modifiedAt
                )
            }
        }

        let activeSessionIndex = latestTimestampBySessionIndex.max { $0.value < $1.value }?.key
        let activeDetail = activeSessionIndex.flatMap { sessionDetailsByIndex[$0] }

        for key in Array(merged30dByKey.keys) {
            guard var agg = merged30dByKey[key] else { continue }
            agg.sessionCount = sessionIndices30dByServer[key]?.count ?? 0
            if let activeDetail {
                agg.isActiveSession = activeDetail.servers[key] != nil
            }
            merged30dByKey[key] = agg
        }
        for key in Array(mergedAllTimeByKey.keys) {
            guard var agg = mergedAllTimeByKey[key] else { continue }
            agg.sessionCount = sessionIndicesAllTimeByServer[key]?.count ?? 0
            if let activeDetail {
                agg.isActiveSession = activeDetail.servers[key] != nil
            }
            mergedAllTimeByKey[key] = agg
        }
        for category in Array(merged30dBuiltInByCategory.keys) {
            guard var agg = merged30dBuiltInByCategory[category] else { continue }
            agg.sessionCount = sessionIndices30dByCategory[category]?.count ?? 0
            if let activeDetail {
                agg.isActiveSession = activeDetail.builtInCategories[category] != nil
            }
            merged30dBuiltInByCategory[category] = agg
        }
        for category in Array(mergedAllTimeBuiltInByCategory.keys) {
            guard var agg = mergedAllTimeBuiltInByCategory[category] else { continue }
            agg.sessionCount = sessionIndicesAllTimeByCategory[category]?.count ?? 0
            if let activeDetail {
                agg.isActiveSession = activeDetail.builtInCategories[category] != nil
            }
            mergedAllTimeBuiltInByCategory[category] = agg
        }

        let activeSession: ActiveSessionToolUsage? = activeSessionIndex.map { sessionIndex in
            let resolvedSessionID: String?
            if Int(sessionIndex) < threadIDs.count {
                resolvedSessionID = threadIDs[Int(sessionIndex)]
            } else {
                resolvedSessionID = extraSessionIDByIndex[sessionIndex]
            }

            return Self.buildActiveSessionToolUsage(
                providerID: .codex,
                sessionID: resolvedSessionID,
                updatedAt: latestTimestampBySessionIndex[sessionIndex],
                serversByKey: activeDetail?.servers ?? [:],
                builtInByCategory: activeDetail?.builtInCategories ?? [:],
                configuredLowerKeys: configuredLowerKeys,
                metadata: metadata
            )
        }

        return finalizeProviderSummary(
            providerID: .codex,
            merged30dByKey: merged30dByKey,
            mergedAllTimeByKey: mergedAllTimeByKey,
            dailyCallsByDateAndKey: dailyCallsByDateAndKey,
            merged30dBuiltInByCategory: merged30dBuiltInByCategory,
            mergedAllTimeBuiltInByCategory: mergedAllTimeBuiltInByCategory,
            dailyBuiltInByDateAndCategory: dailyBuiltInByDateAndCategory,
            activeSession: activeSession,
            metadata: metadata
        )
    }

    private func scanProvider(
        providerID: ProviderID,
        transcripts: [TranscriptCandidate],
        configuredServers: Set<String>,
        recent30dKey: String,
        metadata: LocalMCPMetadataResolver.Snapshot,
        combinedParser: (Data, JSONDecoder) -> (mcp: [ParsedMCPInvocation], builtIn: [ParsedBuiltInToolInvocation])
    ) -> ProviderMCPSummary {
        let configuredLowerKeys = Set(configuredServers.map { $0.lowercased() })
        var merged30dByKey: [String: MergedServerAggregate] = [:]
        var mergedAllTimeByKey: [String: MergedServerAggregate] = [:]
        var dailyCallsByDateAndKey: [String: [String: Int]] = [:]
        var merged30dBuiltInByCategory: [BuiltInToolCategory: MergedBuiltInCategoryAggregate] = [:]
        var mergedAllTimeBuiltInByCategory: [BuiltInToolCategory: MergedBuiltInCategoryAggregate] = [:]
        var dailyBuiltInByDateAndCategory: [String: [String: Int]] = [:]

        for configuredName in configuredServers {
            let key = configuredName.lowercased()
            merged30dByKey[key] = MergedServerAggregate(serverName: configuredName, isConfigured: true)
            mergedAllTimeByKey[key] = MergedServerAggregate(serverName: configuredName, isConfigured: true)
        }

        var activeSession: ActiveSessionToolUsage?

        for (index, candidate) in transcripts.prefix(maxTranscriptsPerProvider).enumerated() {
            let fileScan = scanTranscriptCached(
                candidate: candidate,
                fallbackDate: candidate.modifiedAt,
                combinedParser: combinedParser
            )
            let isNewestSession = (index == 0)

            if isNewestSession {
                let resolvedSessionID: String = {
                    if providerID == .antigravity {
                        return candidate.url
                            .deletingLastPathComponent()
                            .deletingLastPathComponent()
                            .deletingLastPathComponent()
                            .lastPathComponent
                    }
                    return candidate.url.deletingPathExtension().lastPathComponent
                }()

                let serverMaxDate = fileScan.servers.values.compactMap(\.lastUsedAt).max()
                let builtInMaxDate = fileScan.builtInCategories.values.compactMap(\.lastUsedAt).max()
                let updatedAt = [serverMaxDate, builtInMaxDate, candidate.modifiedAt].compactMap { $0 }.max()

                activeSession = Self.buildActiveSessionToolUsage(
                    providerID: providerID,
                    sessionID: resolvedSessionID,
                    updatedAt: updatedAt,
                    serversByKey: fileScan.servers,
                    builtInByCategory: fileScan.builtInCategories,
                    configuredLowerKeys: configuredLowerKeys,
                    metadata: metadata
                )
            }

            // All-time (within history window) totals
            for (key, fileAgg) in fileScan.servers {
                Self.mergeServerFileAggregate(
                    fileAgg,
                    key: key,
                    into: &mergedAllTimeByKey,
                    incrementSession: true,
                    markActiveSession: isNewestSession
                )
            }

            // Last 30 days totals & daily breakdown derived from serversByDate
            var seen30dServers: Set<String> = []
            for (dateKey, dayServers) in fileScan.serversByDate {
                let isRecent = dateKey >= recent30dKey
                for (key, dayAgg) in dayServers {
                    if dayAgg.callCount > 0 {
                        dailyCallsByDateAndKey[dateKey, default: [:]][key, default: 0] += dayAgg.callCount
                    }
                    if isRecent {
                        seen30dServers.insert(key)
                        Self.mergeServerFileAggregate(
                            dayAgg,
                            key: key,
                            into: &merged30dByKey,
                            incrementSession: false,
                            markActiveSession: isNewestSession
                        )
                    }
                }
            }
            for key in seen30dServers {
                merged30dByKey[key]?.sessionCount += 1
            }

            // All-time built-in totals
            for (category, fileAgg) in fileScan.builtInCategories {
                Self.mergeBuiltInFileAggregate(
                    fileAgg,
                    category: category,
                    into: &mergedAllTimeBuiltInByCategory,
                    incrementSession: true,
                    markActiveSession: isNewestSession
                )
            }

            // Last 30 days built-in totals & daily breakdown derived from builtInCategoriesByDate
            var seen30dCategories: Set<BuiltInToolCategory> = []
            for (dateKey, dayCategories) in fileScan.builtInCategoriesByDate {
                let isRecent = dateKey >= recent30dKey
                for (category, dayAgg) in dayCategories {
                    if dayAgg.callCount > 0 {
                        dailyBuiltInByDateAndCategory[dateKey, default: [:]][category.rawValue, default: 0] += dayAgg.callCount
                    }
                    if isRecent {
                        seen30dCategories.insert(category)
                        Self.mergeBuiltInFileAggregate(
                            dayAgg,
                            category: category,
                            into: &merged30dBuiltInByCategory,
                            incrementSession: false,
                            markActiveSession: isNewestSession
                        )
                    }
                }
            }
            for category in seen30dCategories {
                merged30dBuiltInByCategory[category]?.sessionCount += 1
            }
        }

        return finalizeProviderSummary(
            providerID: providerID,
            merged30dByKey: merged30dByKey,
            mergedAllTimeByKey: mergedAllTimeByKey,
            dailyCallsByDateAndKey: dailyCallsByDateAndKey,
            merged30dBuiltInByCategory: merged30dBuiltInByCategory,
            mergedAllTimeBuiltInByCategory: mergedAllTimeBuiltInByCategory,
            dailyBuiltInByDateAndCategory: dailyBuiltInByDateAndCategory,
            activeSession: activeSession,
            metadata: metadata
        )
    }

    private static func mergeServerFileAggregate(
        _ fileAgg: FileServerAggregate,
        key: String,
        into target: inout [String: MergedServerAggregate],
        incrementSession: Bool,
        markActiveSession: Bool
    ) {
        var merged = target[key] ?? MergedServerAggregate(serverName: fileAgg.originalServerName)
        // Prefer observed invocation casing over raw config key if present.
        merged.serverName = fileAgg.originalServerName
        merged.callCount += fileAgg.callCount
        if incrementSession {
            merged.sessionCount += 1
        }
        if let fileLast = fileAgg.lastUsedAt {
            if let currentLast = merged.lastUsedAt {
                if fileLast > currentLast {
                    merged.lastUsedAt = fileLast
                }
            } else {
                merged.lastUsedAt = fileLast
            }
        }
        for (tool, count) in fileAgg.toolCounts {
            merged.toolCounts[tool, default: 0] += count
        }
        if markActiveSession {
            merged.isActiveSession = true
        }
        target[key] = merged
    }

    private static func mergeBuiltInFileAggregate(
        _ fileAgg: FileBuiltInAggregate,
        category: BuiltInToolCategory,
        into target: inout [BuiltInToolCategory: MergedBuiltInCategoryAggregate],
        incrementSession: Bool,
        markActiveSession: Bool
    ) {
        var merged = target[category] ?? MergedBuiltInCategoryAggregate(category: category)
        merged.callCount += fileAgg.callCount
        if incrementSession {
            merged.sessionCount += 1
        }
        if let fileLast = fileAgg.lastUsedAt {
            if let currentLast = merged.lastUsedAt {
                if fileLast > currentLast {
                    merged.lastUsedAt = fileLast
                }
            } else {
                merged.lastUsedAt = fileLast
            }
        }
        for (tool, count) in fileAgg.toolCounts {
            merged.toolCounts[tool, default: 0] += count
        }
        if markActiveSession {
            merged.isActiveSession = true
        }
        target[category] = merged
    }

    private static func buildActiveSessionToolUsage(
        providerID: ProviderID,
        sessionID: String?,
        updatedAt: Date?,
        serversByKey: [String: FileServerAggregate],
        builtInByCategory: [BuiltInToolCategory: FileBuiltInAggregate],
        configuredLowerKeys: Set<String>,
        metadata: LocalMCPMetadataResolver.Snapshot
    ) -> ActiveSessionToolUsage {
        let serverUsages: [MCPServerUsage] = serversByKey.map { key, agg in
            let sortedTools = agg.toolCounts
                .sorted { lhs, rhs in
                    if lhs.value != rhs.value {
                        return lhs.value > rhs.value
                    }
                    return lhs.key.localizedCaseInsensitiveCompare(rhs.key) == .orderedAscending
                }
                .prefix(8)

            let topTools = sortedTools.map { entry in
                MCPToolCallCount(
                    toolName: entry.key,
                    callCount: entry.value,
                    summary: metadata.mcpToolSummary(serverName: agg.originalServerName, toolName: entry.key)
                )
            }

            return MCPServerUsage(
                providerID: providerID,
                serverName: agg.originalServerName,
                displayName: MCPUsageParser.displayName(for: agg.originalServerName),
                callCount: agg.callCount,
                sessionCount: 1,
                topTools: topTools,
                lastUsedAt: agg.lastUsedAt,
                isConfigured: configuredLowerKeys.contains(key),
                isActiveSession: true,
                summary: metadata.serverSummary(for: agg.originalServerName)
            )
        }
        .sorted { lhs, rhs in
            if lhs.callCount != rhs.callCount {
                return lhs.callCount > rhs.callCount
            }
            let lhsDate = lhs.lastUsedAt ?? .distantPast
            let rhsDate = rhs.lastUsedAt ?? .distantPast
            if lhsDate != rhsDate {
                return lhsDate > rhsDate
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }

        let categoryUsages: [BuiltInToolCategoryUsage] = builtInByCategory.values.map { agg in
            let sortedTools = agg.toolCounts
                .sorted { lhs, rhs in
                    if lhs.value != rhs.value {
                        return lhs.value > rhs.value
                    }
                    return lhs.key.localizedCaseInsensitiveCompare(rhs.key) == .orderedAscending
                }
                .prefix(10)

            let topTools = sortedTools.map { entry in
                MCPToolCallCount(
                    toolName: entry.key,
                    callCount: entry.value,
                    summary: metadata.builtInToolSummary(for: entry.key)
                )
            }

            return BuiltInToolCategoryUsage(
                providerID: providerID,
                category: agg.category,
                callCount: agg.callCount,
                sessionCount: 1,
                topTools: topTools,
                lastUsedAt: agg.lastUsedAt,
                isActiveSession: true
            )
        }
        .sorted { lhs, rhs in
            if lhs.callCount != rhs.callCount {
                return lhs.callCount > rhs.callCount
            }
            let lhsDate = lhs.lastUsedAt ?? .distantPast
            let rhsDate = rhs.lastUsedAt ?? .distantPast
            if lhsDate != rhsDate {
                return lhsDate > rhsDate
            }
            return lhs.category.displayName.localizedCaseInsensitiveCompare(rhs.category.displayName) == .orderedAscending
        }

        return ActiveSessionToolUsage(
            sessionID: sessionID,
            updatedAt: updatedAt,
            servers: serverUsages,
            builtInCategories: categoryUsages
        )
    }

    private func finalizeProviderSummary(
        providerID: ProviderID,
        merged30dByKey: [String: MergedServerAggregate],
        mergedAllTimeByKey: [String: MergedServerAggregate],
        dailyCallsByDateAndKey: [String: [String: Int]],
        merged30dBuiltInByCategory: [BuiltInToolCategory: MergedBuiltInCategoryAggregate],
        mergedAllTimeBuiltInByCategory: [BuiltInToolCategory: MergedBuiltInCategoryAggregate],
        dailyBuiltInByDateAndCategory: [String: [String: Int]],
        activeSession: ActiveSessionToolUsage?,
        metadata: LocalMCPMetadataResolver.Snapshot
    ) -> ProviderMCPSummary {
        let servers30d = Self.buildServerUsages(providerID: providerID, from: merged30dByKey, metadata: metadata)
        let allTimeServers = Self.buildServerUsages(providerID: providerID, from: mergedAllTimeByKey, metadata: metadata)

        let dailyEntries: [DailyMCPUsageEntry] = dailyCallsByDateAndKey.keys.sorted().compactMap { dateKey in
            guard let countsByLowerKey = dailyCallsByDateAndKey[dateKey] else { return nil }
            var callsByServer: [String: Int] = [:]
            var dayTotal = 0
            for (lowerKey, count) in countsByLowerKey where count > 0 {
                let canonicalName = mergedAllTimeByKey[lowerKey]?.serverName ?? merged30dByKey[lowerKey]?.serverName ?? lowerKey
                callsByServer[canonicalName, default: 0] += count
                dayTotal += count
            }
            guard dayTotal > 0 else { return nil }
            return DailyMCPUsageEntry(date: dateKey, totalCalls: dayTotal, callsByServer: callsByServer)
        }

        let builtIn30d = Self.buildBuiltInCategoryUsages(providerID: providerID, from: merged30dBuiltInByCategory, metadata: metadata)
        let allTimeBuiltIn = Self.buildBuiltInCategoryUsages(providerID: providerID, from: mergedAllTimeBuiltInByCategory, metadata: metadata)

        let builtInDailyEntries: [DailyBuiltInUsageEntry] = dailyBuiltInByDateAndCategory.keys.sorted().compactMap { dateKey in
            guard let countsByCategory = dailyBuiltInByDateAndCategory[dateKey] else { return nil }
            var filtered: [String: Int] = [:]
            var dayTotal = 0
            for (categoryKey, count) in countsByCategory where count > 0 {
                filtered[categoryKey] = count
                dayTotal += count
            }
            guard dayTotal > 0 else { return nil }
            return DailyBuiltInUsageEntry(date: dateKey, totalCalls: dayTotal, callsByCategory: filtered)
        }

        return ProviderMCPSummary(
            providerID: providerID,
            servers: servers30d,
            daily: dailyEntries,
            builtInCategories: builtIn30d,
            builtInDaily: builtInDailyEntries,
            allTimeServers: allTimeServers,
            allTimeBuiltInCategories: allTimeBuiltIn,
            activeSession: activeSession
        )
    }

    private static func buildServerUsages(
        providerID: ProviderID,
        from map: [String: MergedServerAggregate],
        metadata: LocalMCPMetadataResolver.Snapshot
    ) -> [MCPServerUsage] {
        map.values.map { item in
            let sortedTools = item.toolCounts
                .sorted { lhs, rhs in
                    if lhs.value != rhs.value {
                        return lhs.value > rhs.value
                    }
                    return lhs.key.localizedCaseInsensitiveCompare(rhs.key) == .orderedAscending
                }
                .prefix(8)

            let topTools = sortedTools.map { entry in
                MCPToolCallCount(
                    toolName: entry.key,
                    callCount: entry.value,
                    summary: metadata.mcpToolSummary(serverName: item.serverName, toolName: entry.key)
                )
            }

            return MCPServerUsage(
                providerID: providerID,
                serverName: item.serverName,
                displayName: MCPUsageParser.displayName(for: item.serverName),
                callCount: item.callCount,
                sessionCount: item.sessionCount,
                topTools: topTools,
                lastUsedAt: item.lastUsedAt,
                isConfigured: item.isConfigured,
                isActiveSession: item.isActiveSession,
                summary: metadata.serverSummary(for: item.serverName)
            )
        }
        .sorted { lhs, rhs in
            if lhs.hasObservedUsage != rhs.hasObservedUsage {
                return lhs.hasObservedUsage && !rhs.hasObservedUsage
            }
            if lhs.hasObservedUsage {
                if lhs.callCount != rhs.callCount {
                    return lhs.callCount > rhs.callCount
                }
                let lhsDate = lhs.lastUsedAt ?? .distantPast
                let rhsDate = rhs.lastUsedAt ?? .distantPast
                if lhsDate != rhsDate {
                    return lhsDate > rhsDate
                }
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    private static func buildBuiltInCategoryUsages(
        providerID: ProviderID,
        from map: [BuiltInToolCategory: MergedBuiltInCategoryAggregate],
        metadata: LocalMCPMetadataResolver.Snapshot
    ) -> [BuiltInToolCategoryUsage] {
        map.values.map { item in
            let sortedTools = item.toolCounts
                .sorted { lhs, rhs in
                    if lhs.value != rhs.value {
                        return lhs.value > rhs.value
                    }
                    return lhs.key.localizedCaseInsensitiveCompare(rhs.key) == .orderedAscending
                }
                .prefix(10)

            let topTools = sortedTools.map { entry in
                MCPToolCallCount(
                    toolName: entry.key,
                    callCount: entry.value,
                    summary: metadata.builtInToolSummary(for: entry.key)
                )
            }

            return BuiltInToolCategoryUsage(
                providerID: providerID,
                category: item.category,
                callCount: item.callCount,
                sessionCount: item.sessionCount,
                topTools: topTools,
                lastUsedAt: item.lastUsedAt,
                isActiveSession: item.isActiveSession
            )
        }
        .sorted { lhs, rhs in
            if lhs.callCount != rhs.callCount {
                return lhs.callCount > rhs.callCount
            }
            let lhsDate = lhs.lastUsedAt ?? .distantPast
            let rhsDate = rhs.lastUsedAt ?? .distantPast
            if lhsDate != rhsDate {
                return lhsDate > rhsDate
            }
            return lhs.category.displayName.localizedCaseInsensitiveCompare(rhs.category.displayName) == .orderedAscending
        }
    }

    private func loadCodexSQLiteAggregate(
        since cutoffDate: Date,
        recent30dKey: String
    ) -> CachedCodexSQLiteAggregate? {
        guard let dbMeta = fileMetadata(of: codexThreadHistoryURL) else {
            return nil
        }

        let walURL = URL(fileURLWithPath: codexThreadHistoryURL.path + "-wal")
        let walMeta = fileMetadata(of: walURL)
        let walSize = walMeta?.fileSize ?? 0
        let walModifiedAt = walMeta?.modifiedAt
        let cutoffDayKey = QuotaFormatter.isoDateString(from: cutoffDate)

        if let cached = codexSQLiteCacheLock.withLock({ $0 }),
           cached.dbSize == dbMeta.fileSize,
           cached.dbModifiedAt == dbMeta.modifiedAt,
           cached.walSize == walSize,
           cached.walModifiedAt == walModifiedAt,
           cached.cutoffDayKey == cutoffDayKey,
           cached.recent30dKey == recent30dKey {
            return cached
        }

        return autoreleasepool {
            var db: OpaquePointer?
            guard sqlite3_open_v2(
                codexThreadHistoryURL.path,
                &db,
                SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX,
                nil
            ) == SQLITE_OK, let db else {
                if let db {
                    sqlite3_close(db)
                }
                return nil
            }
            defer { sqlite3_close(db) }

            sqlite3_busy_timeout(db, 1000)

            let cutoffMs = Int64((cutoffDate.timeIntervalSince1970 * 1000.0).rounded())
            var threadIDs: [String] = []
            var threadIndexByID: [String: UInt32] = [:]
            var latestTimestampByThreadIndex: [UInt32: Date] = [:]
            var perThreadDetails: [UInt32: SQLiteThreadSessionDetail] = [:]

            var seenMCPItemIDs: Set<ItemIDDigest> = []
            var seenBuiltInItemIDs: Set<ItemIDDigest> = []
            var itemIDToThreadIndex: [ItemIDDigest: UInt32] = [:]

            var merged30dByKey: [String: MergedServerAggregate] = [:]
            var mergedAllTimeByKey: [String: MergedServerAggregate] = [:]
            var dailyCallsByDateAndKey: [String: [String: Int]] = [:]
            var sessionIndices30dByServer: [String: Set<UInt32>] = [:]
            var sessionIndicesAllTimeByServer: [String: Set<UInt32>] = [:]

            var merged30dBuiltInByCategory: [BuiltInToolCategory: MergedBuiltInCategoryAggregate] = [:]
            var mergedAllTimeBuiltInByCategory: [BuiltInToolCategory: MergedBuiltInCategoryAggregate] = [:]
            var dailyBuiltInByDateAndCategory: [String: [String: Int]] = [:]
            var sessionIndices30dByCategory: [BuiltInToolCategory: Set<UInt32>] = [:]
            var sessionIndicesAllTimeByCategory: [BuiltInToolCategory: Set<UInt32>] = [:]

            let calendar = Calendar.current
            var cachedDayStart: TimeInterval = .greatestFiniteMagnitude
            var cachedDayEnd: TimeInterval = -.greatestFiniteMagnitude
            var cachedDayKey = ""

            func fastDayKey(for date: Date) -> String {
                let ts = date.timeIntervalSince1970
                if ts >= cachedDayStart && ts < cachedDayEnd {
                    return cachedDayKey
                }
                let start = calendar.startOfDay(for: date)
                let next = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
                cachedDayStart = start.timeIntervalSince1970
                cachedDayEnd = next.timeIntervalSince1970
                cachedDayKey = QuotaFormatter.isoDateString(from: date, calendar: calendar)
                return cachedDayKey
            }

            func indexForThread(_ threadID: String) -> UInt32 {
                if let existing = threadIndexByID[threadID] {
                    return existing
                }
                let idx = UInt32(threadIDs.count)
                threadIDs.append(threadID)
                threadIndexByID[threadID] = idx
                return idx
            }

            func touchThreadTimestamp(_ threadIndex: UInt32, effectiveDate: Date) {
                if let current = latestTimestampByThreadIndex[threadIndex] {
                    if effectiveDate > current {
                        latestTimestampByThreadIndex[threadIndex] = effectiveDate
                    }
                } else {
                    latestTimestampByThreadIndex[threadIndex] = effectiveDate
                }
            }

            let mcpQuery = """
            SELECT thread_id, item_id, created_at_ms,
                   json_extract(item_json, '$.server'),
                   json_extract(item_json, '$.tool'),
                   json_extract(item_json, '$.name'),
                   json_extract(item_json, '$.id')
            FROM thread_items
            WHERE item_type IN ('mcpToolCall', 'McpToolCall')
              AND created_at_ms >= ?
              AND json_valid(item_json)
            ORDER BY created_at_ms ASC
            """
            var mcpStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, mcpQuery, -1, &mcpStmt, nil) == SQLITE_OK, let mcpStmt {
                defer { sqlite3_finalize(mcpStmt) }
                sqlite3_bind_int64(mcpStmt, 1, cutoffMs)

                while sqlite3_step(mcpStmt) == SQLITE_ROW {
                    guard let threadPtr = sqlite3_column_text(mcpStmt, 0) else { continue }
                    let threadID = String(cString: threadPtr)
                    guard !threadID.isEmpty else { continue }

                    let itemID = sqlite3_column_text(mcpStmt, 1).map { String(cString: $0) }
                    let createdAtMs = sqlite3_column_int64(mcpStmt, 2)
                    let timestamp: Date? = createdAtMs > 0
                        ? Date(timeIntervalSince1970: Double(createdAtMs) / 1000.0)
                        : nil
                    let server = sqlite3_column_text(mcpStmt, 3).map { String(cString: $0) }
                    let tool = sqlite3_column_text(mcpStmt, 4).map { String(cString: $0) }
                    let name = sqlite3_column_text(mcpStmt, 5).map { String(cString: $0) }
                    let jsonID = sqlite3_column_text(mcpStmt, 6).map { String(cString: $0) }

                    guard let parsed = MCPUsageParser.extractCodexMCPFields(
                        server: server,
                        tool: tool,
                        name: name,
                        jsonID: jsonID,
                        timestamp: timestamp,
                        invocationID: itemID
                    ) else {
                        continue
                    }

                    let threadIndex = indexForThread(threadID)
                    if let resolvedID = parsed.invocationID, !resolvedID.isEmpty {
                        let digest = ItemIDDigest(resolvedID)
                        seenMCPItemIDs.insert(digest)
                        itemIDToThreadIndex[digest] = threadIndex
                    }

                    let effectiveDate = parsed.timestamp ?? cutoffDate
                    let key = parsed.serverName.lowercased()
                    let dateKey = fastDayKey(for: effectiveDate)

                    var allTimeMerged = mergedAllTimeByKey[key] ?? MergedServerAggregate(serverName: parsed.serverName)
                    allTimeMerged.serverName = parsed.serverName
                    allTimeMerged.callCount += 1
                    if let existingLast = allTimeMerged.lastUsedAt {
                        if effectiveDate > existingLast {
                            allTimeMerged.lastUsedAt = effectiveDate
                        }
                    } else {
                        allTimeMerged.lastUsedAt = effectiveDate
                    }
                    allTimeMerged.toolCounts[parsed.toolName, default: 0] += 1
                    mergedAllTimeByKey[key] = allTimeMerged
                    sessionIndicesAllTimeByServer[key, default: []].insert(threadIndex)

                    if dateKey >= recent30dKey {
                        var merged30d = merged30dByKey[key] ?? MergedServerAggregate(serverName: parsed.serverName)
                        merged30d.serverName = parsed.serverName
                        merged30d.callCount += 1
                        if let existingLast = merged30d.lastUsedAt {
                            if effectiveDate > existingLast {
                                merged30d.lastUsedAt = effectiveDate
                            }
                        } else {
                            merged30d.lastUsedAt = effectiveDate
                        }
                        merged30d.toolCounts[parsed.toolName, default: 0] += 1
                        merged30dByKey[key] = merged30d
                        sessionIndices30dByServer[key, default: []].insert(threadIndex)
                    }

                    var detail = perThreadDetails[threadIndex] ?? SQLiteThreadSessionDetail(
                        updatedAt: effectiveDate,
                        servers: [:],
                        builtInCategories: [:]
                    )
                    if effectiveDate > detail.updatedAt {
                        detail.updatedAt = effectiveDate
                    }
                    var sessionAgg = detail.servers[key] ?? FileServerAggregate(
                        originalServerName: parsed.serverName,
                        callCount: 0,
                        lastUsedAt: effectiveDate,
                        toolCounts: [:]
                    )
                    sessionAgg.originalServerName = parsed.serverName
                    sessionAgg.callCount += 1
                    if let existingSessionLast = sessionAgg.lastUsedAt {
                        if effectiveDate > existingSessionLast {
                            sessionAgg.lastUsedAt = effectiveDate
                        }
                    } else {
                        sessionAgg.lastUsedAt = effectiveDate
                    }
                    sessionAgg.toolCounts[parsed.toolName, default: 0] += 1
                    detail.servers[key] = sessionAgg
                    perThreadDetails[threadIndex] = detail

                    touchThreadTimestamp(threadIndex, effectiveDate: effectiveDate)
                    dailyCallsByDateAndKey[dateKey, default: [:]][key, default: 0] += 1
                }
            }

            let builtInQuery = """
            SELECT thread_id, item_id, created_at_ms, item_type,
                   CASE WHEN item_type = 'dynamicToolCall' AND json_valid(item_json)
                        THEN json_extract(item_json, '$.name')
                        ELSE NULL END
            FROM thread_items
            WHERE item_type IN ('commandExecution', 'fileChange', 'webSearch', 'plan', 'imageView', 'imageGeneration', 'dynamicToolCall')
              AND created_at_ms >= ?
            ORDER BY created_at_ms ASC
            """
            var builtInStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, builtInQuery, -1, &builtInStmt, nil) == SQLITE_OK, let builtInStmt {
                defer { sqlite3_finalize(builtInStmt) }
                sqlite3_bind_int64(builtInStmt, 1, cutoffMs)

                while sqlite3_step(builtInStmt) == SQLITE_ROW {
                    guard let threadPtr = sqlite3_column_text(builtInStmt, 0) else { continue }
                    let threadID = String(cString: threadPtr)
                    guard !threadID.isEmpty else { continue }

                    let itemID = sqlite3_column_text(builtInStmt, 1).map { String(cString: $0) }
                    let createdAtMs = sqlite3_column_int64(builtInStmt, 2)
                    let timestamp: Date? = createdAtMs > 0
                        ? Date(timeIntervalSince1970: Double(createdAtMs) / 1000.0)
                        : nil
                    guard let itemTypePtr = sqlite3_column_text(builtInStmt, 3) else { continue }
                    let itemType = String(cString: itemTypePtr)
                    let dynamicToolName = sqlite3_column_text(builtInStmt, 4).map { String(cString: $0) }

                    guard let parsed = MCPUsageParser.classifyCodexSQLiteBuiltIn(
                        itemType: itemType,
                        dynamicToolName: dynamicToolName,
                        timestamp: timestamp,
                        invocationID: itemID
                    ) else {
                        continue
                    }

                    let threadIndex = indexForThread(threadID)
                    if let resolvedID = parsed.invocationID, !resolvedID.isEmpty {
                        let digest = ItemIDDigest(resolvedID)
                        seenBuiltInItemIDs.insert(digest)
                        itemIDToThreadIndex[digest] = threadIndex
                    }

                    let effectiveDate = parsed.timestamp ?? cutoffDate
                    let dateKey = fastDayKey(for: effectiveDate)

                    var allTimeMerged = mergedAllTimeBuiltInByCategory[parsed.category] ?? MergedBuiltInCategoryAggregate(category: parsed.category)
                    allTimeMerged.callCount += 1
                    if let existingLast = allTimeMerged.lastUsedAt {
                        if effectiveDate > existingLast {
                            allTimeMerged.lastUsedAt = effectiveDate
                        }
                    } else {
                        allTimeMerged.lastUsedAt = effectiveDate
                    }
                    allTimeMerged.toolCounts[parsed.toolName, default: 0] += 1
                    mergedAllTimeBuiltInByCategory[parsed.category] = allTimeMerged
                    sessionIndicesAllTimeByCategory[parsed.category, default: []].insert(threadIndex)

                    if dateKey >= recent30dKey {
                        var merged30d = merged30dBuiltInByCategory[parsed.category] ?? MergedBuiltInCategoryAggregate(category: parsed.category)
                        merged30d.callCount += 1
                        if let existingLast = merged30d.lastUsedAt {
                            if effectiveDate > existingLast {
                                merged30d.lastUsedAt = effectiveDate
                            }
                        } else {
                            merged30d.lastUsedAt = effectiveDate
                        }
                        merged30d.toolCounts[parsed.toolName, default: 0] += 1
                        merged30dBuiltInByCategory[parsed.category] = merged30d
                        sessionIndices30dByCategory[parsed.category, default: []].insert(threadIndex)
                    }

                    var detail = perThreadDetails[threadIndex] ?? SQLiteThreadSessionDetail(
                        updatedAt: effectiveDate,
                        servers: [:],
                        builtInCategories: [:]
                    )
                    if effectiveDate > detail.updatedAt {
                        detail.updatedAt = effectiveDate
                    }
                    var sessionAgg = detail.builtInCategories[parsed.category] ?? FileBuiltInAggregate(
                        category: parsed.category,
                        callCount: 0,
                        lastUsedAt: effectiveDate,
                        toolCounts: [:]
                    )
                    sessionAgg.callCount += 1
                    if let existingSessionLast = sessionAgg.lastUsedAt {
                        if effectiveDate > existingSessionLast {
                            sessionAgg.lastUsedAt = effectiveDate
                        }
                    } else {
                        sessionAgg.lastUsedAt = effectiveDate
                    }
                    sessionAgg.toolCounts[parsed.toolName, default: 0] += 1
                    detail.builtInCategories[parsed.category] = sessionAgg
                    perThreadDetails[threadIndex] = detail

                    touchThreadTimestamp(threadIndex, effectiveDate: effectiveDate)
                    dailyBuiltInByDateAndCategory[dateKey, default: [:]][parsed.category.rawValue, default: 0] += 1
                }
            }

            let topThreadIndices = latestTimestampByThreadIndex
                .sorted { $0.value > $1.value }
                .prefix(16)
                .map(\.key)
            var topRecentSessions: [UInt32: SQLiteThreadSessionDetail] = [:]
            topRecentSessions.reserveCapacity(topThreadIndices.count)
            for idx in topThreadIndices {
                if let detail = perThreadDetails[idx] {
                    topRecentSessions[idx] = detail
                }
            }

            let cacheEntry = CachedCodexSQLiteAggregate(
                dbSize: dbMeta.fileSize,
                dbModifiedAt: dbMeta.modifiedAt,
                walSize: walSize,
                walModifiedAt: walModifiedAt,
                cutoffDayKey: cutoffDayKey,
                recent30dKey: recent30dKey,
                threadIDs: threadIDs,
                threadIndexByID: threadIndexByID,
                latestTimestampByThreadIndex: latestTimestampByThreadIndex,
                topRecentSessions: topRecentSessions,
                seenMCPItemIDs: seenMCPItemIDs,
                seenBuiltInItemIDs: seenBuiltInItemIDs,
                itemIDToThreadIndex: itemIDToThreadIndex,
                merged30dByKey: merged30dByKey,
                mergedAllTimeByKey: mergedAllTimeByKey,
                dailyCallsByDateAndKey: dailyCallsByDateAndKey,
                sessionIndices30dByServer: sessionIndices30dByServer,
                sessionIndicesAllTimeByServer: sessionIndicesAllTimeByServer,
                merged30dBuiltInByCategory: merged30dBuiltInByCategory,
                mergedAllTimeBuiltInByCategory: mergedAllTimeBuiltInByCategory,
                dailyBuiltInByDateAndCategory: dailyBuiltInByDateAndCategory,
                sessionIndices30dByCategory: sessionIndices30dByCategory,
                sessionIndicesAllTimeByCategory: sessionIndicesAllTimeByCategory
            )
            codexSQLiteCacheLock.withLock { $0 = cacheEntry }
            return cacheEntry
        }
    }

    private func scanCodexRolloutCached(candidate: TranscriptCandidate) -> CachedCodexRolloutScan {
        let pathKey = candidate.url.path
        if let cached = codexRolloutCacheLock.withLock({ $0[pathKey] }),
           cached.fileSize == candidate.fileSize,
           cached.modifiedAt == candidate.modifiedAt {
            return cached
        }

        var sessionThreadID: String?
        var invocations: [ParsedMCPInvocation] = []
        var builtInInvocations: [ParsedBuiltInToolInvocation] = []
        let decoder = JSONDecoder()

        Self.readLinesStreaming(url: candidate.url) { lineData in
            let parsed = MCPUsageParser.parseCodexLineCombined(
                lineData,
                needSessionThreadID: sessionThreadID == nil,
                decoder: decoder
            )
            if sessionThreadID == nil, let id = parsed.sessionThreadID {
                sessionThreadID = id
            }
            if !parsed.mcp.isEmpty {
                invocations.append(contentsOf: parsed.mcp)
            }
            if !parsed.builtIn.isEmpty {
                builtInInvocations.append(contentsOf: parsed.builtIn)
            }
        }

        let entry = CachedCodexRolloutScan(
            fileSize: candidate.fileSize,
            modifiedAt: candidate.modifiedAt,
            sessionThreadID: sessionThreadID,
            invocations: invocations,
            builtInInvocations: builtInInvocations
        )
        codexRolloutCacheLock.withLock { $0[pathKey] = entry }
        return entry
    }

    private func fileFingerprint(of url: URL) -> FileFingerprint {
        if let meta = fileMetadata(of: url) {
            return FileFingerprint(path: url.path, fileSize: meta.fileSize, modifiedAt: meta.modifiedAt)
        }
        return FileFingerprint(path: url.path, fileSize: 0, modifiedAt: nil)
    }

    private func pathFingerprint(of url: URL) -> FileFingerprint {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]),
              let modifiedAt = values.contentModificationDate else {
            return FileFingerprint(path: url.path, fileSize: 0, modifiedAt: nil)
        }
        if values.isRegularFile == true {
            return FileFingerprint(path: url.path, fileSize: UInt64(max(0, values.fileSize ?? 0)), modifiedAt: modifiedAt)
        }
        if values.isDirectory == true {
            return FileFingerprint(path: url.path, fileSize: 0, modifiedAt: modifiedAt)
        }
        return FileFingerprint(path: url.path, fileSize: 0, modifiedAt: nil)
    }

    private func fileMetadata(of url: URL) -> (fileSize: UInt64, modifiedAt: Date)? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true,
              let modifiedAt = values.contentModificationDate else {
            return nil
        }
        return (UInt64(max(0, values.fileSize ?? 0)), modifiedAt)
    }

    private func scanTranscriptCached(
        candidate: TranscriptCandidate,
        fallbackDate: Date,
        combinedParser: (Data, JSONDecoder) -> (mcp: [ParsedMCPInvocation], builtIn: [ParsedBuiltInToolInvocation])
    ) -> FileScanResult {
        let pathKey = candidate.url.path
        if let cached = cacheLock.withLock({ $0[pathKey] }),
           cached.fileSize == candidate.fileSize,
           cached.modifiedAt == candidate.modifiedAt {
            return FileScanResult(
                servers: cached.servers,
                serversByDate: cached.serversByDate,
                builtInCategories: cached.builtInCategories,
                builtInCategoriesByDate: cached.builtInCategoriesByDate
            )
        }

        var perServer: [String: FileServerAggregate] = [:]
        var serversByDate: [String: [String: FileServerAggregate]] = [:]
        var perCategory: [BuiltInToolCategory: FileBuiltInAggregate] = [:]
        var builtInCategoriesByDate: [String: [BuiltInToolCategory: FileBuiltInAggregate]] = [:]
        let decoder = JSONDecoder()

        let calendar = Calendar.current
        var cachedDayStart: TimeInterval = .greatestFiniteMagnitude
        var cachedDayEnd: TimeInterval = -.greatestFiniteMagnitude
        var cachedDayKey = ""

        func fastDayKey(for date: Date) -> String {
            let ts = date.timeIntervalSince1970
            if ts >= cachedDayStart && ts < cachedDayEnd {
                return cachedDayKey
            }
            let start = calendar.startOfDay(for: date)
            let next = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
            cachedDayStart = start.timeIntervalSince1970
            cachedDayEnd = next.timeIntervalSince1970
            cachedDayKey = QuotaFormatter.isoDateString(from: date, calendar: calendar)
            return cachedDayKey
        }

        Self.readLinesStreaming(url: candidate.url) { lineData in
            let parsed = combinedParser(lineData, decoder)
            for inv in parsed.mcp {
                let key = inv.serverName.lowercased()
                let effectiveDate = inv.timestamp ?? fallbackDate
                let dateKey = fastDayKey(for: effectiveDate)

                var agg = perServer[key] ?? FileServerAggregate(
                    originalServerName: inv.serverName,
                    callCount: 0,
                    lastUsedAt: effectiveDate,
                    toolCounts: [:]
                )
                agg.originalServerName = inv.serverName
                agg.callCount += 1
                if let currentLast = agg.lastUsedAt {
                    if effectiveDate > currentLast {
                        agg.lastUsedAt = effectiveDate
                    }
                } else {
                    agg.lastUsedAt = effectiveDate
                }
                agg.toolCounts[inv.toolName, default: 0] += 1
                perServer[key] = agg

                var dayAgg = serversByDate[dateKey, default: [:]][key] ?? FileServerAggregate(
                    originalServerName: inv.serverName,
                    callCount: 0,
                    lastUsedAt: effectiveDate,
                    toolCounts: [:]
                )
                dayAgg.originalServerName = inv.serverName
                dayAgg.callCount += 1
                if let dayLast = dayAgg.lastUsedAt {
                    if effectiveDate > dayLast {
                        dayAgg.lastUsedAt = effectiveDate
                    }
                } else {
                    dayAgg.lastUsedAt = effectiveDate
                }
                dayAgg.toolCounts[inv.toolName, default: 0] += 1
                serversByDate[dateKey, default: [:]][key] = dayAgg
            }

            for inv in parsed.builtIn {
                let effectiveDate = inv.timestamp ?? fallbackDate
                let dateKey = fastDayKey(for: effectiveDate)

                var agg = perCategory[inv.category] ?? FileBuiltInAggregate(
                    category: inv.category,
                    callCount: 0,
                    lastUsedAt: effectiveDate,
                    toolCounts: [:]
                )
                agg.callCount += 1
                if let currentLast = agg.lastUsedAt {
                    if effectiveDate > currentLast {
                        agg.lastUsedAt = effectiveDate
                    }
                } else {
                    agg.lastUsedAt = effectiveDate
                }
                agg.toolCounts[inv.toolName, default: 0] += 1
                perCategory[inv.category] = agg

                var dayAgg = builtInCategoriesByDate[dateKey, default: [:]][inv.category] ?? FileBuiltInAggregate(
                    category: inv.category,
                    callCount: 0,
                    lastUsedAt: effectiveDate,
                    toolCounts: [:]
                )
                dayAgg.callCount += 1
                if let dayLast = dayAgg.lastUsedAt {
                    if effectiveDate > dayLast {
                        dayAgg.lastUsedAt = effectiveDate
                    }
                } else {
                    dayAgg.lastUsedAt = effectiveDate
                }
                dayAgg.toolCounts[inv.toolName, default: 0] += 1
                builtInCategoriesByDate[dateKey, default: [:]][inv.category] = dayAgg
            }
        }

        let entry = CachedTranscriptScan(
            fileSize: candidate.fileSize,
            modifiedAt: candidate.modifiedAt,
            servers: perServer,
            serversByDate: serversByDate,
            builtInCategories: perCategory,
            builtInCategoriesByDate: builtInCategoriesByDate
        )
        cacheLock.withLock { $0[pathKey] = entry }
        return FileScanResult(
            servers: perServer,
            serversByDate: serversByDate,
            builtInCategories: perCategory,
            builtInCategoriesByDate: builtInCategoriesByDate
        )
    }

    private func collectClaudeTranscripts(since cutoffDate: Date) -> [TranscriptCandidate] {
        let fileManager = FileManager.default
        guard let projectDirs = try? fileManager.contentsOfDirectory(
            at: claudeProjectsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var candidates: [TranscriptCandidate] = []
        for dirURL in projectDirs {
            guard let files = try? fileManager.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for fileURL in files where fileURL.pathExtension.lowercased() == "jsonl" {
                guard let candidate = makeCandidateIfRecent(url: fileURL, since: cutoffDate) else {
                    continue
                }
                candidates.append(candidate)
            }
        }
        return candidates.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    private func collectCodexTranscripts(since cutoffDate: Date) -> [TranscriptCandidate] {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: codexSessionsDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var candidates: [TranscriptCandidate] = []
        while let fileURL = enumerator.nextObject() as? URL {
            guard fileURL.pathExtension.lowercased() == "jsonl",
                  let candidate = makeCandidateIfRecent(url: fileURL, since: cutoffDate) else {
                continue
            }
            candidates.append(candidate)
        }
        return candidates.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    private func collectAntigravityTranscripts(since cutoffDate: Date) -> [TranscriptCandidate] {
        let fileManager = FileManager.default
        guard let folders = try? fileManager.contentsOfDirectory(
            at: antigravityBrainDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var candidates: [TranscriptCandidate] = []
        for folderURL in folders {
            let transcriptURL = folderURL
                .appendingPathComponent(".system_generated", isDirectory: true)
                .appendingPathComponent("logs", isDirectory: true)
                .appendingPathComponent("transcript.jsonl", isDirectory: false)
            if let candidate = makeCandidateIfRecent(url: transcriptURL, since: cutoffDate) {
                candidates.append(candidate)
            }
        }
        return candidates.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    private func makeCandidateIfRecent(url: URL, since cutoffDate: Date) -> TranscriptCandidate? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true,
              let modifiedAt = values.contentModificationDate,
              modifiedAt >= cutoffDate else {
            return nil
        }
        let fileSize = UInt64(max(0, values.fileSize ?? 0))
        return TranscriptCandidate(url: url, fileSize: fileSize, modifiedAt: modifiedAt)
    }

    private func readBoundedData(from url: URL, maxBytes: Int = 16 * 1024 * 1024) -> Data? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let fileSize = values.fileSize,
              fileSize > 0,
              fileSize <= maxBytes else {
            return nil
        }
        return try? Data(contentsOf: url)
    }

    /// Streams lines from a JSONL file in 128 KB chunks with zero-copy slices and per-chunk autorelease draining.
    static func readLinesStreaming(
        url: URL,
        chunkSize: Int = 128 * 1024,
        visitor: (Data) -> Void
    ) {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return
        }
        defer { try? handle.close() }

        let effectiveChunkSize = max(1024, chunkSize)
        let maxLineBytes = 16 * 1024 * 1024
        let newline = UInt8(ascii: "\n")
        var buffer = Data()
        var skippingOversizedLine = false
        var reachedEOF = false

        while !reachedEOF {
            autoreleasepool {
                guard let chunk = try? handle.read(upToCount: effectiveChunkSize), !chunk.isEmpty else {
                    reachedEOF = true
                    return
                }

                if skippingOversizedLine {
                    if let nlIndex = chunk.firstIndex(of: newline) {
                        skippingOversizedLine = false
                        let remainderStart = chunk.index(after: nlIndex)
                        if remainderStart < chunk.endIndex {
                            buffer.append(chunk[remainderStart...])
                        }
                    }
                    return
                }

                buffer.append(chunk)

                var lineStart = buffer.startIndex
                while let nlIndex = buffer[lineStart...].firstIndex(of: newline) {
                    if nlIndex > lineStart {
                        visitor(buffer[lineStart..<nlIndex])
                    }
                    lineStart = buffer.index(after: nlIndex)
                }

                if lineStart == buffer.endIndex {
                    if buffer.count > 256 * 1024 {
                        buffer = Data()
                    } else {
                        buffer.removeAll(keepingCapacity: true)
                    }
                } else {
                    if lineStart > buffer.startIndex {
                        buffer.removeSubrange(buffer.startIndex..<lineStart)
                    }
                    if buffer.count > maxLineBytes {
                        buffer = Data()
                        skippingOversizedLine = true
                    }
                }
            }
        }

        if !skippingOversizedLine && !buffer.isEmpty {
            autoreleasepool {
                visitor(buffer)
            }
        }
    }
}
