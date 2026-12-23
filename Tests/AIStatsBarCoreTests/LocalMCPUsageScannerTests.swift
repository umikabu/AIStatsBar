import Foundation
import SQLite3
import XCTest
@testable import AIStatsBarCore

final class LocalMCPUsageScannerTests: XCTestCase {
    func testParsesClaudeMCPToolUseFilteringInternalCCDAndMappingDisplayNames() throws {
        let line = """
        {"timestamp":"2026-12-03T08:29:03Z","type":"assistant","message":{"content":[{"type":"tool_use","name":"mcp__ccd_turn__update_plan"},{"type":"tool_use","name":"mcp__Claude_Code_iOS_Simulator__control"},{"type":"tool_use","name":"mcp__Claude_Browser__javascript_tool"},{"type":"tool_use","name":"mcp__XcodeBuildMCP__screenshot"},{"type":"text","text":"done"}]}}
        """

        let parsed = MCPUsageParser.parseClaudeLine(Data(line.utf8))
        XCTAssertEqual(parsed.count, 3)
        XCTAssertEqual(parsed.map(\.serverName), ["Claude_Code_iOS_Simulator", "Claude_Browser", "XcodeBuildMCP"])
        XCTAssertEqual(parsed.map(\.toolName), ["control", "javascript_tool", "screenshot"])
        XCTAssertEqual(MCPUsageParser.displayName(for: "Claude_Code_iOS_Simulator"), "iOS Simulator")
        XCTAssertEqual(MCPUsageParser.displayName(for: "Claude_Browser"), "Browser")
        XCTAssertEqual(MCPUsageParser.displayName(for: "XcodeBuildMCP"), "XcodeBuildMCP")

        let claudeJSON = """
        {
          "mcpServers": {
            "context-mode": {"command": "npx"},
            "ccd_turn": {"command": "internal"}
          },
          "projects": {
            "/Users/developer/sample-web": {
              "mcpServers": {
                "XcodeBuildMCP": {"command": "npx"}
              }
            }
          }
        }
        """
        let settingsJSON = """
        {
          "mcpServers": {
            "codebase-memory-mcp": {"command": "cm"}
          }
        }
        """
        let configured = MCPUsageParser.parseClaudeConfiguredServers(
            claudeJSONData: Data(claudeJSON.utf8),
            settingsJSONData: Data(settingsJSON.utf8)
        )
        XCTAssertEqual(configured, Set(["context-mode", "XcodeBuildMCP", "codebase-memory-mcp"]))
    }

    func testParsesCodexMCPCallsAndConfigTomlStrippingSubtables() throws {
        let functionCallLine = """
        {"timestamp":"2026-12-03T08:10:00Z","type":"response_item","payload":{"type":"function_call","name":"mcp__figma__get_design_context","arguments":"{}"}}
        """
        let itemCompletedLine = """
        {"timestamp":"2026-12-03T08:11:00Z","type":"item.completed","item":{"id":"call_1","type":"mcp_tool_call","server":"playwright","tool":"browser_snapshot","name":"mcp__playwright__browser_snapshot"}}
        """

        let fnInvocations = MCPUsageParser.parseCodexLine(Data(functionCallLine.utf8))
        XCTAssertEqual(fnInvocations.count, 1)
        XCTAssertEqual(fnInvocations[0].serverName, "figma")
        XCTAssertEqual(fnInvocations[0].toolName, "get_design_context")

        let itemInvocations = MCPUsageParser.parseCodexLine(Data(itemCompletedLine.utf8))
        XCTAssertEqual(itemInvocations.count, 1)
        XCTAssertEqual(itemInvocations[0].serverName, "playwright")
        XCTAssertEqual(itemInvocations[0].toolName, "browser_snapshot")

        let toml = """
        model = "gpt-6.2-sol"

        [mcp_servers.figma] # design server
        url = "https://mcp.figma.com/mcp"

        [mcp_servers.node_repl]
        command = "node"

        [mcp_servers.node_repl.env]
        NODE_ENV = "test"

        [mcp_servers."codebase-memory-mcp"]
        command = "cm"
        """
        let configured = MCPUsageParser.parseCodexConfiguredServers(fromTOML: toml)
        XCTAssertEqual(configured, Set(["figma", "node_repl", "codebase-memory-mcp"]))
    }

    func testParsesAntigravityPlannerMCPCallsWithDoubleQuotedAndNonStringArgs() throws {
        let line = """
        {"step_index":12,"type":"PLANNER_RESPONSE","created_at":"2026-12-03T08:15:00Z","tool_calls":[{"name":"call_mcp_tool","args":{"ServerName":"\\"rea\\"","ToolName":"\\"inspect_macho\\"","Verbose":true,"Limit":20}},{"name":"read_resource","args":{"ServerName":"codebase-memory-mcp","Uri":"repo://graph"}},{"name":"list_resources","arguments":{"ServerName":"context-mode"}},{"name":"run_command","args":{"CommandLine":"ls"}}]}
        """

        let parsed = MCPUsageParser.parseAntigravityLine(Data(line.utf8))
        XCTAssertEqual(parsed.count, 3)
        XCTAssertEqual(parsed[0].serverName, "rea")
        XCTAssertEqual(parsed[0].toolName, "inspect_macho")
        XCTAssertEqual(parsed[1].serverName, "codebase-memory-mcp")
        XCTAssertEqual(parsed[1].toolName, "read_resource")
        XCTAssertEqual(parsed[2].serverName, "context-mode")
        XCTAssertEqual(parsed[2].toolName, "list_resources")

        let mcpConfigJSON = """
        {
          "mcpServers": {
            "rea": {"command": "rea"},
            "context-mode": {"command": "context-mode"}
          }
        }
        """
        let configured = MCPUsageParser.parseAntigravityConfiguredServers(mcpConfigData: Data(mcpConfigJSON.utf8))
        XCTAssertEqual(configured, Set(["rea", "context-mode"]))
    }

    func testEndToEndScannerSortsTagsActiveSessionAndInvalidatesCacheOnFileGrowth() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("MCPScannerTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let now = Date()
        let olderDate = now.addingTimeInterval(-3_600)
        let newestDate = now.addingTimeInterval(-60)

        // Setup Claude project + .claude.json
        let claudeRoot = root.appendingPathComponent(".claude", isDirectory: true)
        let claudeProj = claudeRoot.appendingPathComponent("projects/-Users-app", isDirectory: true)
        try fm.createDirectory(at: claudeProj, withIntermediateDirectories: true)

        let olderClaudeFile = claudeProj.appendingPathComponent("sess-old.jsonl")
        let newerClaudeFile = claudeProj.appendingPathComponent("sess-new.jsonl")
        try Data("""
        {"timestamp":"2026-12-03T06:00:00Z","type":"assistant","message":{"content":[{"type":"tool_use","name":"mcp__XcodeBuildMCP__screenshot"},{"type":"tool_use","name":"mcp__XcodeBuildMCP__screenshot"}]}}
        """.utf8).write(to: olderClaudeFile)
        try fm.setAttributes([.modificationDate: olderDate], ofItemAtPath: olderClaudeFile.path)

        try Data("""
        {"timestamp":"2026-12-03T08:25:00Z","type":"assistant","message":{"content":[{"type":"tool_use","name":"mcp__Claude_Browser__navigate"}]}}
        """.utf8).write(to: newerClaudeFile)
        try fm.setAttributes([.modificationDate: newestDate], ofItemAtPath: newerClaudeFile.path)

        try Data(#"{"mcpServers":{"context-mode":{"command":"npx"}}}"#.utf8)
            .write(to: claudeRoot.appendingPathComponent(".claude.json"))

        // Setup Codex sessions + config.toml (only configured, no calls)
        let codexRoot = root.appendingPathComponent(".codex", isDirectory: true)
        let codexSessions = codexRoot.appendingPathComponent("sessions/2026/12/03", isDirectory: true)
        try fm.createDirectory(at: codexSessions, withIntermediateDirectories: true)
        try Data("[mcp_servers.figma]\nurl=\"https://mcp.figma.com/mcp\"\n".utf8)
            .write(to: codexRoot.appendingPathComponent("config.toml"))

        // Setup Antigravity brain + mcp_config.json
        let agyRoot = root.appendingPathComponent(".gemini/antigravity", isDirectory: true)
        let agyLogs = agyRoot.appendingPathComponent("brain/conv-1/.system_generated/logs", isDirectory: true)
        try fm.createDirectory(at: agyLogs, withIntermediateDirectories: true)
        try Data("""
        {"step_index":1,"type":"PLANNER_RESPONSE","created_at":"2026-12-03T08:20:00Z","tool_calls":[{"name":"call_mcp_tool","args":{"ServerName":"rea","ToolName":"inspect_macho"}}]}
        """.utf8).write(to: agyLogs.appendingPathComponent("transcript.jsonl"))
        try Data(#"{"mcpServers":{"rea":{"command":"rea"},"context-mode":{"command":"cm"}}}"#.utf8)
            .write(to: agyRoot.appendingPathComponent("mcp_config.json"))

        let scanner = LocalMCPUsageScanner(
            antigravityBrainDirectory: agyRoot.appendingPathComponent("brain", isDirectory: true),
            antigravityMCPConfigURL: agyRoot.appendingPathComponent("mcp_config.json"),
            codexSessionsDirectory: codexRoot.appendingPathComponent("sessions", isDirectory: true),
            codexConfigURL: codexRoot.appendingPathComponent("config.toml"),
            claudeProjectsDirectory: claudeRoot.appendingPathComponent("projects", isDirectory: true),
            claudeJSONURL: claudeRoot.appendingPathComponent(".claude.json"),
            claudeSettingsURL: claudeRoot.appendingPathComponent("settings.json")
        )

        let firstScan = scanner.scanAllProviders(now: now)
        XCTAssertEqual(firstScan.map(\.providerID), [.claude, .antigravity, .codex])

        let claudeSummary = try XCTUnwrap(firstScan.first { $0.providerID == .claude })
        XCTAssertEqual(claudeSummary.totalCalls, 3)
        XCTAssertEqual(claudeSummary.usedServers.map(\.serverName), ["XcodeBuildMCP", "Claude_Browser"])
        XCTAssertEqual(claudeSummary.usedServers.first?.callCount, 2)
        XCTAssertEqual(claudeSummary.usedServers.first?.isActiveSession, false)
        XCTAssertEqual(claudeSummary.usedServers.last?.displayName, "Browser")
        XCTAssertEqual(claudeSummary.usedServers.last?.isActiveSession, true)
        XCTAssertEqual(claudeSummary.configuredOnlyServers.map(\.serverName), ["context-mode"])

        let agySummary = try XCTUnwrap(firstScan.first { $0.providerID == .antigravity })
        XCTAssertEqual(agySummary.usedServers.map(\.serverName), ["rea"])
        XCTAssertTrue(agySummary.usedServers.first?.isConfigured == true)
        XCTAssertEqual(agySummary.configuredOnlyServers.map(\.serverName), ["context-mode"])

        let codexSummary = try XCTUnwrap(firstScan.first { $0.providerID == .codex })
        XCTAssertTrue(codexSummary.usedServers.isEmpty)
        XCTAssertEqual(codexSummary.configuredOnlyServers.map(\.serverName), ["figma"])

        // Repeat scan hits cache cleanly
        let cachedScan = scanner.scanAllProviders(now: now)
        XCTAssertEqual(cachedScan, firstScan)

        // Appending a new invocation to newest Claude file invalidates its cache entry
        let appendedLine = "\n" + """
        {"timestamp":"2026-12-03T08:26:00Z","type":"assistant","message":{"content":[{"type":"tool_use","name":"mcp__Claude_Browser__click"}]}}
        """
        let handle = try FileHandle(forUpdating: newerClaudeFile)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(appendedLine.utf8))
        try handle.close()
        try fm.setAttributes([.modificationDate: now], ofItemAtPath: newerClaudeFile.path)

        let refreshedScan = scanner.scanAllProviders(now: now)
        let updatedClaude = try XCTUnwrap(refreshedScan.first { $0.providerID == .claude })
        XCTAssertEqual(updatedClaude.totalCalls, 4)
        let browser = try XCTUnwrap(updatedClaude.usedServers.first { $0.serverName == "Claude_Browser" })
        XCTAssertEqual(browser.callCount, 2)
    }

    func testDailyTimelineAggregationAndCacheInvalidation() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("MCPDailyTimelineTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let calendar = Calendar.current
        let dayTwo = calendar.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        let dayOne = calendar.date(byAdding: .day, value: -2, to: dayTwo)!

        let dayKeyFormatter = DateFormatter()
        dayKeyFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayKeyFormatter.timeZone = calendar.timeZone
        dayKeyFormatter.dateFormat = "yyyy-MM-dd"
        let dayOneKey = dayKeyFormatter.string(from: dayOne)
        let dayTwoKey = dayKeyFormatter.string(from: dayTwo)

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]
        let dayOneISO = isoFormatter.string(from: dayOne)
        let dayTwoISO = isoFormatter.string(from: dayTwo)

        let claudeRoot = root.appendingPathComponent(".claude", isDirectory: true)
        let claudeProj = claudeRoot.appendingPathComponent("projects/-Users-app", isDirectory: true)
        try fm.createDirectory(at: claudeProj, withIntermediateDirectories: true)
        let claudeFile = claudeProj.appendingPathComponent("sess-daily.jsonl")
        try Data("""
        {"timestamp":"\(dayOneISO)","type":"assistant","message":{"content":[{"type":"tool_use","name":"mcp__XcodeBuildMCP__screenshot"}]}}
        {"timestamp":"\(dayTwoISO)","type":"assistant","message":{"content":[{"type":"tool_use","name":"mcp__XcodeBuildMCP__build_sim"},{"type":"tool_use","name":"mcp__Claude_Browser__navigate"}]}}
        """.utf8).write(to: claudeFile)
        try fm.setAttributes([.modificationDate: dayTwo], ofItemAtPath: claudeFile.path)

        let agyRoot = root.appendingPathComponent(".gemini/antigravity", isDirectory: true)
        let agyLogs = agyRoot.appendingPathComponent("brain/conv-daily/.system_generated/logs", isDirectory: true)
        try fm.createDirectory(at: agyLogs, withIntermediateDirectories: true)
        let agyFile = agyLogs.appendingPathComponent("transcript.jsonl")
        try Data("""
        {"step_index":1,"type":"PLANNER_RESPONSE","created_at":"\(dayTwoISO)","tool_calls":[{"name":"call_mcp_tool","args":{"ServerName":"rea","ToolName":"inspect_macho"}}]}
        """.utf8).write(to: agyFile)
        try fm.setAttributes([.modificationDate: dayTwo], ofItemAtPath: agyFile.path)

        let scanner = LocalMCPUsageScanner(
            antigravityBrainDirectory: agyRoot.appendingPathComponent("brain", isDirectory: true),
            antigravityMCPConfigURL: agyRoot.appendingPathComponent("mcp_config.json"),
            codexSessionsDirectory: root.appendingPathComponent(".codex/sessions", isDirectory: true),
            codexConfigURL: root.appendingPathComponent(".codex/config.toml"),
            claudeProjectsDirectory: claudeProj.deletingLastPathComponent(),
            claudeJSONURL: claudeRoot.appendingPathComponent(".claude.json"),
            claudeSettingsURL: claudeRoot.appendingPathComponent("settings.json")
        )

        let summaries = scanner.scanAllProviders(now: dayTwo)
        let claude = try XCTUnwrap(summaries.first { $0.providerID == .claude })
        XCTAssertEqual(claude.daily.count, 2)
        XCTAssertEqual(claude.daily.first?.date, dayOneKey)
        XCTAssertEqual(claude.daily.first?.callsByServer["XcodeBuildMCP"], 1)
        XCTAssertEqual(claude.daily.last?.date, dayTwoKey)
        XCTAssertEqual(claude.daily.last?.totalCalls, 2)

        let timeline = ProviderMCPSummary.calendarTimeline(from: summaries, days: 30, endingOn: dayTwo, calendar: calendar)
        XCTAssertEqual(timeline.count, 30)
        let dayTwoSlot = try XCTUnwrap(timeline.last)
        XCTAssertEqual(dayTwoSlot.dateString, dayTwoKey)
        XCTAssertEqual(dayTwoSlot.totalCalls, 3)
        XCTAssertEqual(dayTwoSlot.entry?.callsByServer["XcodeBuildMCP"], 1)
        XCTAssertEqual(dayTwoSlot.entry?.callsByServer["Claude_Browser"], 1)
        XCTAssertEqual(dayTwoSlot.entry?.callsByServer["rea"], 1)

        // Append another call on dayTwo and confirm cache invalidation updates daily totals.
        let handle = try FileHandle(forUpdating: claudeFile)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n{\"timestamp\":\"\(dayTwoISO)\",\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"mcp__Claude_Browser__click\"}]}}".utf8))
        try handle.close()
        let updatedMtime = dayTwo.addingTimeInterval(30)
        try fm.setAttributes([.modificationDate: updatedMtime], ofItemAtPath: claudeFile.path)

        let refreshed = scanner.scanAllProviders(now: updatedMtime)
        let updatedTimeline = ProviderMCPSummary.calendarTimeline(from: refreshed, days: 30, endingOn: updatedMtime, calendar: calendar)
        XCTAssertEqual(updatedTimeline.last?.totalCalls, 4)
        XCTAssertEqual(updatedTimeline.last?.entry?.callsByServer["Claude_Browser"], 2)
    }

    func testParsesCodexEventMsgItemCompletedMcpToolCallPascalCase() throws {
        let line = """
        {"timestamp":"2026-12-03T01:15:00Z","type":"event_msg","payload":{"type":"item_completed","item":{"type":"McpToolCall","id":"exec-5430db6f-b13f","server":"context-mode","tool":"ctx_execute","status":"completed"}}}
        """

        let parsed = MCPUsageParser.parseCodexLine(Data(line.utf8))
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0].serverName, "context-mode")
        XCTAssertEqual(parsed[0].toolName, "ctx_execute")
        XCTAssertEqual(parsed[0].invocationID, "exec-5430db6f-b13f")
    }

    func testCodexReadsThreadHistorySQLiteAndDeduplicatesOverlappingJSONL() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("CodexSQLiteMCPTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let codexDir = root.appendingPathComponent(".codex", isDirectory: true)
        let sessionsDir = codexDir.appendingPathComponent("sessions/2026/12/03", isDirectory: true)
        try fm.createDirectory(at: sessionsDir, withIntermediateDirectories: true)

        let dbURL = codexDir.appendingPathComponent("thread_history_1.sqlite")
        let calendar = Calendar.current
        let activeTime = calendar.startOfDay(for: Date()).addingTimeInterval(14 * 3600)
        let archivedTime = calendar.date(byAdding: .day, value: -3, to: activeTime)!

        let dayKeyFormatter = DateFormatter()
        dayKeyFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayKeyFormatter.timeZone = calendar.timeZone
        dayKeyFormatter.dateFormat = "yyyy-MM-dd"
        let archivedDayKey = dayKeyFormatter.string(from: archivedTime)
        let activeDayKey = dayKeyFormatter.string(from: activeTime)

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]
        let activeTimeISO = isoFormatter.string(from: activeTime.addingTimeInterval(120))

        // Create SQLite database matching ~/.codex/thread_history_1.sqlite schema
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }

        let createSQL = """
        CREATE TABLE thread_items (
            thread_id TEXT NOT NULL,
            item_id TEXT NOT NULL,
            created_at_ms INTEGER NOT NULL,
            item_type TEXT NOT NULL,
            item_json TEXT NOT NULL
        );
        """
        XCTAssertEqual(sqlite3_exec(db, createSQL, nil, nil, nil), SQLITE_OK)

        let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        func insertRow(threadID: String, itemID: String, timestamp: Date, json: String) {
            var stmt: OpaquePointer?
            let insertSQL = "INSERT INTO thread_items (thread_id, item_id, created_at_ms, item_type, item_json) VALUES (?, ?, ?, 'mcpToolCall', ?);"
            XCTAssertEqual(sqlite3_prepare_v2(db, insertSQL, -1, &stmt, nil), SQLITE_OK)
            defer { sqlite3_finalize(stmt) }
            XCTAssertEqual(sqlite3_bind_text(stmt, 1, threadID, -1, sqliteTransient), SQLITE_OK)
            XCTAssertEqual(sqlite3_bind_text(stmt, 2, itemID, -1, sqliteTransient), SQLITE_OK)
            XCTAssertEqual(sqlite3_bind_int64(stmt, 3, Int64((timestamp.timeIntervalSince1970 * 1000.0).rounded())), SQLITE_OK)
            XCTAssertEqual(sqlite3_bind_text(stmt, 4, json, -1, sqliteTransient), SQLITE_OK)
            XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
        }

        // Archived thread only in SQLite (simulating .jsonl.zst)
        insertRow(
            threadID: "thread-archived-1",
            itemID: "exec-arch-1",
            timestamp: archivedTime,
            json: #"{"type":"mcpToolCall","id":"exec-arch-1","server":"context-mode","tool":"ctx_fetch_and_index"}"#
        )
        insertRow(
            threadID: "thread-archived-1",
            itemID: "exec-arch-2",
            timestamp: archivedTime.addingTimeInterval(30),
            json: #"{"type":"mcpToolCall","id":"exec-arch-2","server":"context-mode","tool":"ctx_search"}"#
        )

        // Active thread row already flushed into SQLite
        insertRow(
            threadID: "thread-active-2",
            itemID: "exec-live-overlap",
            timestamp: activeTime,
            json: #"{"type":"mcpToolCall","id":"exec-live-overlap","server":"context-mode","tool":"ctx_execute"}"#
        )

        // Active uncompressed rollout contains overlapping exec-live-overlap + one brand-new unflushed call
        let rolloutURL = sessionsDir.appendingPathComponent("rollout-2026-12-03-thread-active-2.jsonl")
        try Data("""
        {"timestamp":"\(activeTimeISO)","type":"session_meta","payload":{"id":"thread-active-2","cwd":"/Users/developer/workspace/sample-web"}}
        {"timestamp":"\(isoFormatter.string(from: activeTime))","type":"event_msg","payload":{"type":"item_completed","item":{"type":"McpToolCall","id":"exec-live-overlap","server":"context-mode","tool":"ctx_execute"}}}
        {"timestamp":"\(activeTimeISO)","type":"event_msg","payload":{"type":"item_completed","item":{"type":"McpToolCall","id":"exec-live-new","server":"context-mode","tool":"ctx_execute"}}}
        """.utf8).write(to: rolloutURL)
        try fm.setAttributes([.modificationDate: activeTime.addingTimeInterval(120)], ofItemAtPath: rolloutURL.path)

        try Data("[mcp_servers.figma]\nurl=\"https://mcp.figma.com/mcp\"\n".utf8)
            .write(to: codexDir.appendingPathComponent("config.toml"))

        let scanner = LocalMCPUsageScanner(
            antigravityBrainDirectory: root.appendingPathComponent("empty-agy/brain", isDirectory: true),
            codexSessionsDirectory: codexDir.appendingPathComponent("sessions", isDirectory: true),
            codexConfigURL: codexDir.appendingPathComponent("config.toml"),
            codexThreadHistoryURL: dbURL,
            claudeProjectsDirectory: root.appendingPathComponent("empty-claude/projects", isDirectory: true)
        )

        let summaries = scanner.scanAllProviders(now: activeTime.addingTimeInterval(120))
        let codex = try XCTUnwrap(summaries.first { $0.providerID == .codex })
        XCTAssertEqual(codex.totalCalls, 4)
        XCTAssertEqual(codex.usedServers.count, 1)

        let ctxMode = try XCTUnwrap(codex.usedServers.first)
        XCTAssertEqual(ctxMode.serverName, "context-mode")
        XCTAssertEqual(ctxMode.callCount, 4)
        XCTAssertEqual(ctxMode.sessionCount, 2)
        XCTAssertTrue(ctxMode.isActiveSession)
        XCTAssertEqual(ctxMode.topTools.first?.toolName, "ctx_execute")
        XCTAssertEqual(ctxMode.topTools.first?.callCount, 2)

        XCTAssertEqual(codex.daily.count, 2)
        XCTAssertEqual(codex.daily.first?.date, archivedDayKey)
        XCTAssertEqual(codex.daily.first?.totalCalls, 2)
        XCTAssertEqual(codex.daily.last?.date, activeDayKey)
        XCTAssertEqual(codex.daily.last?.totalCalls, 2)

        XCTAssertEqual(codex.configuredOnlyServers.map(\.serverName), ["figma"])
    }

    func testBuiltInToolParsingAndCategoryClassificationAcrossProviders() throws {
        let claudeLine = """
        {"timestamp":"2026-12-03T09:00:00Z","type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash"},{"type":"tool_use","name":"Edit"},{"type":"tool_use","name":"Read"},{"type":"tool_use","name":"WebSearch"},{"type":"tool_use","name":"Agent"},{"type":"tool_use","name":"mcp__XcodeBuildMCP__screenshot"}]}}
        """
        let claudeBuiltIn = MCPUsageParser.parseClaudeBuiltInLine(Data(claudeLine.utf8))
        XCTAssertEqual(claudeBuiltIn.map(\.toolName), ["Bash", "Edit", "Read", "WebSearch", "Agent"])
        XCTAssertEqual(claudeBuiltIn.map(\.category), [.shell, .files, .files, .web, .agents])

        let agyLine = """
        {"step_index":3,"type":"PLANNER_RESPONSE","created_at":"2026-12-03T09:05:00Z","tool_calls":[{"name":"run_command","args":{"CommandLine":"ls"}},{"name":"read_file","args":{"Path":"a.swift"}},{"name":"edit_file","args":{"Path":"a.swift"}},{"name":"search_web","args":{"query":"swift"}},{"name":"invoke_subagent","args":{}},{"name":"update_focus","args":{"focus":"ignore"}},{"name":"update_steps","args":{}},{"name":"call_mcp_tool","args":{"ServerName":"rea","ToolName":"x"}}]}
        """
        let agyBuiltIn = MCPUsageParser.parseAntigravityBuiltInLine(Data(agyLine.utf8))
        XCTAssertEqual(agyBuiltIn.map(\.toolName), ["run_command", "read_file", "edit_file", "search_web", "invoke_subagent"])
        XCTAssertEqual(agyBuiltIn.map(\.category), [.shell, .files, .files, .web, .agents])

        let codexFnLine = """
        {"timestamp":"2026-12-03T09:10:00Z","type":"response_item","payload":{"type":"function_call","name":"exec","call_id":"call_exec_1","arguments":"{}"}}
        """
        let codexItemLine = """
        {"timestamp":"2026-12-03T09:11:00Z","type":"event_msg","payload":{"type":"item_completed","item":{"type":"fileChange","id":"call_fc_1"}}}
        """
        let codexDynamicLine = """
        {"timestamp":"2026-12-03T09:12:00Z","type":"item.completed","item":{"type":"dynamicToolCall","id":"call_dyn_1","name":"custom_analyzer"}}
        """
        let codexFn = MCPUsageParser.parseCodexBuiltInLine(Data(codexFnLine.utf8))
        XCTAssertEqual(codexFn.count, 1)
        XCTAssertEqual(codexFn[0].category, .shell)
        XCTAssertEqual(codexFn[0].invocationID, "call_exec_1")

        let codexItem = MCPUsageParser.parseCodexBuiltInLine(Data(codexItemLine.utf8))
        XCTAssertEqual(codexItem.count, 1)
        XCTAssertEqual(codexItem[0].category, .files)
        XCTAssertEqual(codexItem[0].invocationID, "call_fc_1")

        let codexDynamic = MCPUsageParser.parseCodexBuiltInLine(Data(codexDynamicLine.utf8))
        XCTAssertEqual(codexDynamic.count, 1)
        XCTAssertEqual(codexDynamic[0].category, .other)
        XCTAssertEqual(codexDynamic[0].toolName, "custom_analyzer")
    }

    func testBuiltInAndCombinedTimelinesAndBuiltInOnlyProviderVisibility() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("BuiltInTimelineTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date()).addingTimeInterval(13 * 3600)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!

        let dayKeyFormatter = DateFormatter()
        dayKeyFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayKeyFormatter.timeZone = calendar.timeZone
        dayKeyFormatter.dateFormat = "yyyy-MM-dd"
        let todayKey = dayKeyFormatter.string(from: today)
        let yesterdayKey = dayKeyFormatter.string(from: yesterday)

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]
        let todayISO = isoFormatter.string(from: today)
        let yesterdayISO = isoFormatter.string(from: yesterday)

        // Claude has ONLY built-in tools (0 MCP servers/calls)
        let claudeRoot = root.appendingPathComponent(".claude", isDirectory: true)
        let claudeProj = claudeRoot.appendingPathComponent("projects/-Users-app", isDirectory: true)
        try fm.createDirectory(at: claudeProj, withIntermediateDirectories: true)
        let claudeFile = claudeProj.appendingPathComponent("sess-builtin.jsonl")
        try Data("""
        {"timestamp":"\(yesterdayISO)","type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash"},{"type":"tool_use","name":"Read"}]}}
        {"timestamp":"\(todayISO)","type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash"}]}}
        """.utf8).write(to: claudeFile)
        try fm.setAttributes([.modificationDate: today], ofItemAtPath: claudeFile.path)

        // Codex has SQLite built-in + overlapping rollout + 1 MCP call
        let codexDir = root.appendingPathComponent(".codex", isDirectory: true)
        let codexSessions = codexDir.appendingPathComponent("sessions/2026/12/03", isDirectory: true)
        try fm.createDirectory(at: codexSessions, withIntermediateDirectories: true)
        let dbURL = codexDir.appendingPathComponent("thread_history_1.sqlite")

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }

        let createSQL = """
        CREATE TABLE thread_items (
            thread_id TEXT NOT NULL,
            item_id TEXT NOT NULL,
            created_at_ms INTEGER NOT NULL,
            item_type TEXT NOT NULL,
            item_json TEXT NOT NULL
        );
        """
        XCTAssertEqual(sqlite3_exec(db, createSQL, nil, nil, nil), SQLITE_OK)

        let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        func insertRow(threadID: String, itemID: String, timestamp: Date, itemType: String, json: String) {
            var stmt: OpaquePointer?
            let sql = "INSERT INTO thread_items (thread_id, item_id, created_at_ms, item_type, item_json) VALUES (?, ?, ?, ?, ?);"
            XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
            defer { sqlite3_finalize(stmt) }
            XCTAssertEqual(sqlite3_bind_text(stmt, 1, threadID, -1, sqliteTransient), SQLITE_OK)
            XCTAssertEqual(sqlite3_bind_text(stmt, 2, itemID, -1, sqliteTransient), SQLITE_OK)
            XCTAssertEqual(sqlite3_bind_int64(stmt, 3, Int64((timestamp.timeIntervalSince1970 * 1000.0).rounded())), SQLITE_OK)
            XCTAssertEqual(sqlite3_bind_text(stmt, 4, itemType, -1, sqliteTransient), SQLITE_OK)
            XCTAssertEqual(sqlite3_bind_text(stmt, 5, json, -1, sqliteTransient), SQLITE_OK)
            XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
        }

        insertRow(
            threadID: "t1",
            itemID: "call_overlap_cmd",
            timestamp: today,
            itemType: "commandExecution",
            json: #"{"type":"commandExecution","id":"call_overlap_cmd"}"#
        )
        insertRow(
            threadID: "t1",
            itemID: "call_mcp_1",
            timestamp: today,
            itemType: "mcpToolCall",
            json: #"{"type":"mcpToolCall","id":"call_mcp_1","server":"context-mode","tool":"ctx_search"}"#
        )

        let rolloutURL = codexSessions.appendingPathComponent("rollout-t1.jsonl")
        try Data("""
        {"timestamp":"\(todayISO)","type":"session_meta","payload":{"id":"t1"}}
        {"timestamp":"\(todayISO)","type":"event_msg","payload":{"type":"item_completed","item":{"type":"commandExecution","id":"call_overlap_cmd"}}}
        {"timestamp":"\(todayISO)","type":"event_msg","payload":{"type":"item_completed","item":{"type":"webSearch","id":"call_web_new"}}}
        """.utf8).write(to: rolloutURL)
        try fm.setAttributes([.modificationDate: today], ofItemAtPath: rolloutURL.path)

        let scanner = LocalMCPUsageScanner(
            antigravityBrainDirectory: root.appendingPathComponent("empty-agy/brain", isDirectory: true),
            codexSessionsDirectory: codexSessions.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent(),
            codexConfigURL: codexDir.appendingPathComponent("config.toml"),
            codexThreadHistoryURL: dbURL,
            claudeProjectsDirectory: claudeProj.deletingLastPathComponent(),
            claudeJSONURL: claudeRoot.appendingPathComponent(".claude.json"),
            claudeSettingsURL: claudeRoot.appendingPathComponent("settings.json")
        )

        let summaries = scanner.scanAllProviders(now: today)
        // Codex comes first (has MCP calls = 1), Claude second (has built-in calls = 3, 0 MCP)
        XCTAssertEqual(summaries.map(\.providerID), [.codex, .claude])

        let claude = try XCTUnwrap(summaries.first { $0.providerID == .claude })
        XCTAssertEqual(claude.totalCalls, 0)
        XCTAssertEqual(claude.totalBuiltInCalls, 3)
        XCTAssertTrue(claude.hasAnyActivity)
        XCTAssertEqual(claude.builtInCategories.first?.category, .shell)
        XCTAssertEqual(claude.builtInCategories.first?.callCount, 2)

        let codex = try XCTUnwrap(summaries.first { $0.providerID == .codex })
        XCTAssertEqual(codex.totalCalls, 1)
        XCTAssertEqual(codex.totalBuiltInCalls, 2)

        let builtInTimeline = ProviderMCPSummary.builtInCalendarTimeline(from: summaries, days: 30, endingOn: today, calendar: calendar)
        XCTAssertEqual(builtInTimeline.count, 30)
        XCTAssertEqual(builtInTimeline.last?.dateString, todayKey)
        XCTAssertEqual(builtInTimeline.last?.totalCalls, 3)
        XCTAssertEqual(builtInTimeline[28].dateString, yesterdayKey)
        XCTAssertEqual(builtInTimeline[28].totalCalls, 2)

        let combinedTimeline = ProviderMCPSummary.combinedCalendarTimeline(from: summaries, days: 30, endingOn: today, calendar: calendar)
        XCTAssertEqual(combinedTimeline.count, 30)
        XCTAssertEqual(combinedTimeline.last?.mcpCalls, 1)
        XCTAssertEqual(combinedTimeline.last?.builtInCalls, 3)
        XCTAssertEqual(combinedTimeline.last?.totalCalls, 4)
    }

    func testActiveSessionIsolationAndMultiMonthHistoryBuckets() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("MCPMultiMonthTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]

        let today = isoFormatter.date(from: "2026-12-03T12:00:00Z")!
        let oldDate = calendar.date(byAdding: .day, value: -45, to: today)!

        let todayISO = isoFormatter.string(from: today)
        let oldISO = isoFormatter.string(from: oldDate)

        let claudeRoot = root.appendingPathComponent(".claude", isDirectory: true)
        let claudeProj = claudeRoot.appendingPathComponent("projects/-Users-app", isDirectory: true)
        try fm.createDirectory(at: claudeProj, withIntermediateDirectories: true)

        let oldFile = claudeProj.appendingPathComponent("sess-old-45d.jsonl")
        try Data("""
        {"timestamp":"\(oldISO)","type":"assistant","message":{"content":[{"type":"tool_use","name":"mcp__XcodeBuildMCP__build_sim"},{"type":"tool_use","name":"Bash"},{"type":"tool_use","name":"Bash"}]}}
        """.utf8).write(to: oldFile)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: oldFile.path)

        let activeFile = claudeProj.appendingPathComponent("sess-current.jsonl")
        try Data("""
        {"timestamp":"\(todayISO)","type":"assistant","message":{"content":[{"type":"tool_use","name":"mcp__Claude_Browser__navigate"},{"type":"tool_use","name":"Read"}]}}
        """.utf8).write(to: activeFile)
        try fm.setAttributes([.modificationDate: today], ofItemAtPath: activeFile.path)

        let scanner = LocalMCPUsageScanner(
            antigravityBrainDirectory: root.appendingPathComponent("empty-agy/brain", isDirectory: true),
            codexSessionsDirectory: root.appendingPathComponent("empty-codex/sessions", isDirectory: true),
            codexConfigURL: root.appendingPathComponent("empty-codex/config.toml"),
            claudeProjectsDirectory: claudeProj.deletingLastPathComponent(),
            claudeJSONURL: claudeRoot.appendingPathComponent(".claude.json"),
            claudeSettingsURL: claudeRoot.appendingPathComponent("settings.json")
        )

        let summaries = scanner.scanAllProviders(now: today)
        let claude = try XCTUnwrap(summaries.first { $0.providerID == .claude })

        // 30d scope excludes 45d calls
        XCTAssertEqual(claude.totalCalls, 1)
        XCTAssertEqual(claude.totalBuiltInCalls, 1)
        XCTAssertEqual(claude.usedServers.map(\.serverName), ["Claude_Browser"])

        // 365d all-time history includes both 45d and today calls
        XCTAssertEqual(claude.resolvedAllTimeServers.reduce(0) { $0 + $1.callCount }, 2)
        XCTAssertEqual(claude.resolvedAllTimeBuiltInCategories.reduce(0) { $0 + $1.callCount }, 3)

        // Active session captures ONLY the newest transcript (sess-current)
        let activeSession = try XCTUnwrap(claude.activeSession)
        XCTAssertEqual(activeSession.sessionID, "sess-current")
        XCTAssertEqual(activeSession.totalMCPCalls, 1)
        XCTAssertEqual(activeSession.totalBuiltInCalls, 1)
        XCTAssertEqual(activeSession.servers.map(\.serverName), ["Claude_Browser"])
        XCTAssertEqual(activeSession.builtInCategories.map(\.category), [.files])

        // Chart bucketing across This Session / Day / Week / Month
        XCTAssertTrue(
            ProviderMCPSummary.chartBuckets(from: [claude], granularity: .thisSession, endingOn: today, calendar: calendar).isEmpty
        )

        let dayBuckets = ProviderMCPSummary.chartBuckets(from: [claude], granularity: .day, endingOn: today, calendar: calendar)
        XCTAssertEqual(dayBuckets.count, 30)
        XCTAssertEqual(dayBuckets.reduce(0) { $0 + $1.mcpCalls }, 1)
        XCTAssertEqual(dayBuckets.reduce(0) { $0 + $1.builtInCalls }, 1)

        let weekBuckets = ProviderMCPSummary.chartBuckets(from: [claude], granularity: .week, endingOn: today, calendar: calendar)
        XCTAssertGreaterThanOrEqual(weekBuckets.count, 7)
        XCTAssertEqual(weekBuckets.reduce(0) { $0 + $1.mcpCalls }, 2)
        XCTAssertEqual(weekBuckets.reduce(0) { $0 + $1.builtInCalls }, 3)
        XCTAssertEqual(weekBuckets.reduce(0) { $0 + $1.combinedActiveDaysCount }, 2)

        let monthBuckets = ProviderMCPSummary.chartBuckets(from: [claude], granularity: .month, endingOn: today, calendar: calendar)
        XCTAssertGreaterThanOrEqual(monthBuckets.count, 3)
        XCTAssertEqual(monthBuckets.reduce(0) { $0 + $1.mcpCalls }, 2)
        XCTAssertEqual(monthBuckets.reduce(0) { $0 + $1.builtInCalls }, 3)

        // Backwards-compatible decoding without new fields & insideProviderCards placement
        let legacyJSON = """
        {"providerID":"claude","servers":[],"daily":[],"builtInCategories":[],"builtInDaily":[]}
        """
        let decodedLegacy = try JSONDecoder().decode(ProviderMCPSummary.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(decodedLegacy.activeSession)
        XCTAssertTrue(decodedLegacy.resolvedAllTimeServers.isEmpty)
        XCTAssertEqual(MCPCardPlacement.visibleCases, [.belowActiveSessions, .insideProviderCards, .bottomSummary])
    }
}


extension LocalMCPUsageScannerTests {
    func testCodexSQLiteJsonExtractAndBuiltInParity() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("CodexSQLiteExtract-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let codexSessionsDir = root.appendingPathComponent("codex/sessions/2026/12/04", isDirectory: true)
        try fm.createDirectory(at: codexSessionsDir, withIntermediateDirectories: true)

        let now = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-04T20:00:00Z"))
        let createdMs = Int64((now.addingTimeInterval(-300).timeIntervalSince1970 * 1000.0).rounded())
        let dbURL = root.appendingPathComponent("codex/thread_history_1.sqlite")

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }

        let sql = """
        CREATE TABLE thread_items (
            thread_id TEXT,
            item_id TEXT,
            created_at_ms INTEGER,
            item_type TEXT,
            item_json TEXT
        );
        INSERT INTO thread_items VALUES ('thread-1', 'mcp_bad', \(createdMs), 'mcpToolCall', '{invalid-json');
        INSERT INTO thread_items VALUES ('thread-1', 'mcp_call_1', \(createdMs), 'mcpToolCall', '{"server":"github","tool":"get_issue","id":"mcp_call_1"}');
        INSERT INTO thread_items VALUES ('thread-1', 'dyn_1', \(createdMs), 'dynamicToolCall', '{"name":"read_file","id":"dyn_1"}');
        INSERT INTO thread_items VALUES ('thread-1', 'cmd_1', \(createdMs), 'commandExecution', '{"command":"ls -la"}');
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)

        let rolloutURL = codexSessionsDir.appendingPathComponent("rollout-thread-1.jsonl")
        let rolloutContent = """
        {"timestamp":"2026-12-04T19:56:00Z","type":"event_msg","payload":{"type":"item_completed","item":{"id":"mcp_call_1","type":"McpToolCall","server":"github","tool":"get_issue"}}}
        {"timestamp":"2026-12-04T19:57:00Z","type":"response_item","payload":{"type":"function_call","name":"mcp__github__list_prs","call_id":"mcp_call_2"}}
        {"timestamp":"2026-12-04T19:58:00Z","type":"response_item","payload":{"type":"function_call","name":"exec_command","call_id":"cmd_1"}}
        {"timestamp":"2026-12-04T19:59:00Z","type":"response_item","payload":{"type":"function_call","name":"apply_patch","call_id":"cmd_2"}}
        """
        try Data(rolloutContent.utf8).write(to: rolloutURL)

        let scanner = LocalMCPUsageScanner(
            antigravityBrainDirectory: root.appendingPathComponent("empty-agy", isDirectory: true),
            antigravityMCPConfigURL: root.appendingPathComponent("empty-agy/mcp_config.json"),
            codexSessionsDirectory: root.appendingPathComponent("codex/sessions", isDirectory: true),
            codexConfigURL: root.appendingPathComponent("codex/config.toml"),
            codexThreadHistoryURL: dbURL,
            claudeProjectsDirectory: root.appendingPathComponent("empty-claude/projects", isDirectory: true),
            claudeJSONURL: root.appendingPathComponent("empty-claude/.claude.json"),
            claudeSettingsURL: root.appendingPathComponent("empty-claude/settings.json")
        )

        let summaries = scanner.scanAllProviders(now: now)
        let codex = try XCTUnwrap(summaries.first(where: { $0.providerID == .codex }))

        let github = try XCTUnwrap(codex.servers.first(where: { $0.serverName.lowercased() == "github" }))
        XCTAssertEqual(github.callCount, 2)
        XCTAssertEqual(codex.totalCalls, 2)
        XCTAssertEqual(codex.totalBuiltInCalls, 3)

        let active = try XCTUnwrap(codex.activeSession)
        XCTAssertEqual(active.totalMCPCalls, 2)
        XCTAssertEqual(active.totalBuiltInCalls, 3)
    }

    func testMCPDescriptionFormatterSummarizesVerbosePromptsMarkdownAndAbbreviations() {
        let verbosePrompt = """
        Run code in a sandboxed subprocess. (Bun detected — JS/TS runs 3-5x faster) Languages: javascript.

        WHEN:
          - You intend to derive an answer FROM data
        """
        XCTAssertEqual(
            MCPDescriptionFormatter.summarize(verbosePrompt),
            "Run code in a sandboxed subprocess."
        )

        let markdownInput = """
        # Context Mode

        **Sandboxed** `Node.js` execution environment. Works with `Claude Code`.
        """
        XCTAssertEqual(
            MCPDescriptionFormatter.summarize(markdownInput),
            "Sandboxed Node.js execution environment."
        )

        let abbreviationInput = "Inspect binaries (e.g. Mach-O and ELF) for symbols. Use xrefs next."
        XCTAssertEqual(
            MCPDescriptionFormatter.summarize(abbreviationInput),
            "Inspect binaries (e.g. Mach-O and ELF) for symbols."
        )

        let versionInput = "Supports v1.0 protocol schemas and local caches. Extra details follow."
        XCTAssertEqual(
            MCPDescriptionFormatter.summarize(versionInput),
            "Supports v1.0 protocol schemas and local caches."
        )

        let longText = "Provides comprehensive tooling for building, testing, and inspecting multi-platform simulator applications."
        let truncated = MCPDescriptionFormatter.summarize(longText, maxLength: 42)
        XCTAssertNotNil(truncated)
        XCTAssertLessThanOrEqual(truncated?.count ?? 999, 42)
        XCTAssertTrue(truncated?.hasSuffix("…") == true)

        XCTAssertNil(MCPDescriptionFormatter.summarize("   \n\t  "))
        XCTAssertNil(MCPDescriptionFormatter.summarize(nil))
    }

    func testMetadataResolverFourLayerPrecedenceCrossProviderAndPathSafety() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("MCPMetadataTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let now = Date()
        let isoString = ISO8601DateFormatter().string(from: now)

        // Secret file outside MCP tool directory to test path traversal rejection
        try Data(#"{"description":"TOP_SECRET_LEAK"}"#.utf8)
            .write(to: root.appendingPathComponent("secret.json"))

        // Antigravity directories
        let agyRoot = root.appendingPathComponent("agy", isDirectory: true)
        let agyLogs = agyRoot.appendingPathComponent("brain/conv-1/.system_generated/logs", isDirectory: true)
        let agyMCPDir = agyRoot.appendingPathComponent("mcp", isDirectory: true)
        let agyPluginsDir = agyRoot.appendingPathComponent("plugins", isDirectory: true)
        try fm.createDirectory(at: agyLogs, withIntermediateDirectories: true)

        // Layer 3 package.json for context-mode
        let pkgDir = root.appendingPathComponent("packages/node_modules/context-mode", isDirectory: true)
        try fm.createDirectory(at: pkgDir, withIntermediateDirectories: true)
        let bundleURL = pkgDir.appendingPathComponent("cli.bundle.mjs")
        try Data("// cli".utf8).write(to: bundleURL)
        try Data(#"{"name":"context-mode","description":"MCP plugin that saves 98% of your context window. Works across CLIs."}"#.utf8)
            .write(to: pkgDir.appendingPathComponent("package.json"))

        // Antigravity mcp_config.json
        let agyConfigJSON = """
        {
          "mcpServers": {
            "context-mode": {
              "command": "/usr/local/bin/node",
              "args": ["\(bundleURL.path)"]
            },
            "rea": {
              "command": "/usr/local/bin/rea"
            }
          }
        }
        """
        try Data(agyConfigJSON.utf8).write(to: agyRoot.appendingPathComponent("mcp_config.json"))

        // Antigravity MCP metadata dirs (Layer 1 instructions + tool JSONs)
        let reaMCPDir = agyMCPDir.appendingPathComponent("rea", isDirectory: true)
        try fm.createDirectory(at: reaMCPDir, withIntermediateDirectories: true)
        let reaInstructionsURL = reaMCPDir.appendingPathComponent("instructions.md")
        try Data("REA provides reverse-engineering tools for binaries.\n\nRecovery: Retry later.".utf8)
            .write(to: reaInstructionsURL)
        try Data(#"{"description":"Inspect Mach-O headers, segments, and load commands. Returns JSON evidence."}"#.utf8)
            .write(to: reaMCPDir.appendingPathComponent("inspect_macho.json"))

        let ctxMCPDir = agyMCPDir.appendingPathComponent("context-mode", isDirectory: true)
        try fm.createDirectory(at: ctxMCPDir, withIntermediateDirectories: true)
        try Data(#"{"description":"Run code in a sandboxed subprocess.\n\nWHEN:\n  - Processing large outputs."}"#.utf8)
            .write(to: ctxMCPDir.appendingPathComponent("ctx_execute.json"))

        let xcodeMCPDir = agyMCPDir.appendingPathComponent("ios-simulator_XcodeBuildMCP", isDirectory: true)
        try fm.createDirectory(at: xcodeMCPDir, withIntermediateDirectories: true)
        try Data("XcodeBuildMCP provides Apple simulator automation.".utf8)
            .write(to: xcodeMCPDir.appendingPathComponent("instructions.md"))
        try Data(#"{"description":"Capture an iOS simulator screenshot."}"#.utf8)
            .write(to: xcodeMCPDir.appendingPathComponent("screenshot.json"))

        let maestroMCPDir = agyMCPDir.appendingPathComponent("ios-simulator_maestro", isDirectory: true)
        try fm.createDirectory(at: maestroMCPDir, withIntermediateDirectories: true)

        let unknownMCPDir = agyMCPDir.appendingPathComponent("custom-unknown-mcp", isDirectory: true)
        try fm.createDirectory(at: unknownMCPDir, withIntermediateDirectories: true)

        // Antigravity plugin manifest (Layer 2)
        let iosSimPluginDir = agyPluginsDir.appendingPathComponent("ios-simulator", isDirectory: true)
        try fm.createDirectory(at: iosSimPluginDir, withIntermediateDirectories: true)
        try Data(#"{"name":"ios-simulator","description":"Live iOS Simulator and Maestro E2E runner."}"#.utf8)
            .write(to: iosSimPluginDir.appendingPathComponent("plugin.json"))
        try Data(#"{"mcpServers":{"XcodeBuildMCP":{"command":"npx"},"maestro":{"command":"maestro"}}}"#.utf8)
            .write(to: iosSimPluginDir.appendingPathComponent("mcp_config.json"))

        // Antigravity transcript
        let agyTranscript = """
        {"step_index":1,"type":"PLANNER_RESPONSE","created_at":"\(isoString)","tool_calls":[{"name":"call_mcp_tool","args":{"ServerName":"rea","ToolName":"inspect_macho"}},{"name":"call_mcp_tool","args":{"ServerName":"context-mode","ToolName":"ctx_execute"}},{"name":"list_resources","args":{"ServerName":"custom-unknown-mcp"}},{"name":"read_resource","args":{"ServerName":"custom-unknown-mcp"}},{"name":"call_mcp_tool","args":{"ServerName":"custom-unknown-mcp","ToolName":"../../../secret"}},{"name":"read_file","args":{"Path":"/tmp/a"}}]}
        """
        try Data(agyTranscript.utf8).write(to: agyLogs.appendingPathComponent("transcript.jsonl"))

        // Claude transcript & config
        let claudeRoot = root.appendingPathComponent("claude", isDirectory: true)
        let claudeProjectsRoot = claudeRoot.appendingPathComponent("projects", isDirectory: true)
        let claudeProjectDir = claudeProjectsRoot.appendingPathComponent("-Users-app", isDirectory: true)
        try fm.createDirectory(at: claudeProjectDir, withIntermediateDirectories: true)
        try Data("""
        {"timestamp":"\(isoString)","type":"assistant","message":{"content":[{"type":"tool_use","name":"mcp__XcodeBuildMCP__screenshot"},{"type":"tool_use","name":"mcp__context-mode__ctx_execute"},{"type":"tool_use","name":"mcp__maestro__run_flow"},{"type":"tool_use","name":"Read"}]}}
        """.utf8).write(to: claudeProjectDir.appendingPathComponent("sess.jsonl"))
        try Data(#"{"mcpServers":{"figma":{"command":"npx"},"context-mode":{"command":"npx","args":["-y","context-mode"]}}}"#.utf8)
            .write(to: claudeRoot.appendingPathComponent(".claude.json"))

        // Codex rollout
        let codexRoot = root.appendingPathComponent("codex", isDirectory: true)
        let codexSessions = codexRoot.appendingPathComponent("sessions/2026/12/20", isDirectory: true)
        try fm.createDirectory(at: codexSessions, withIntermediateDirectories: true)
        try Data("""
        {"timestamp":"\(isoString)","type":"response_item","payload":{"type":"function_call","name":"mcp__figma__get_design_context","call_id":"c1"}}
        {"timestamp":"\(isoString)","type":"response_item","payload":{"type":"function_call","name":"mcp__context-mode__ctx_execute","call_id":"c2"}}
        {"timestamp":"\(isoString)","type":"response_item","payload":{"type":"function_call","name":"mcp__mystery_server__do_thing","call_id":"c3"}}
        {"timestamp":"\(isoString)","type":"response_item","payload":{"type":"function_call","name":"Bash","call_id":"c4"}}
        """.utf8).write(to: codexSessions.appendingPathComponent("rollout.jsonl"))

        XCTAssertFalse(LocalMCPMetadataResolver.isSafeToolFilename("../../../secret"))
        XCTAssertFalse(LocalMCPMetadataResolver.isSafeToolFilename("../evil"))
        XCTAssertFalse(LocalMCPMetadataResolver.isSafeToolFilename("dir/tool"))
        XCTAssertTrue(LocalMCPMetadataResolver.isSafeToolFilename("ctx_execute"))

        let sampleTOML = """
        [mcp_servers.custom_node]
        command = "/opt/homebrew/bin/node"
        args = [
          "/Users/demo/pkg/cli.js",
          "--stdio"
        ]

        [mcp_servers.custom_node.env]
        NODE_ENV = "production"
        """
        let tomlParsed = LocalMCPMetadataResolver.parseCodexTOMLServerCommandArgs(fromTOML: sampleTOML)
        XCTAssertEqual(
            tomlParsed["custom_node"],
            ["/Users/demo/pkg/cli.js", "--stdio", "/opt/homebrew/bin/node"]
        )

        let scanner = LocalMCPUsageScanner(
            antigravityBrainDirectory: agyRoot.appendingPathComponent("brain", isDirectory: true),
            antigravityMCPConfigURL: agyRoot.appendingPathComponent("mcp_config.json"),
            codexSessionsDirectory: codexRoot.appendingPathComponent("sessions", isDirectory: true),
            codexConfigURL: codexRoot.appendingPathComponent("config.toml"),
            codexThreadHistoryURL: codexRoot.appendingPathComponent("thread_history_1.sqlite"),
            claudeProjectsDirectory: claudeProjectsRoot,
            claudeJSONURL: claudeRoot.appendingPathComponent(".claude.json"),
            claudeSettingsURL: claudeRoot.appendingPathComponent("settings.json"),
            antigravityMCPDirectory: agyMCPDir,
            antigravityPluginsDirectory: agyPluginsDir,
            codexPluginsCacheDirectory: codexRoot.appendingPathComponent("plugins/cache", isDirectory: true),
            claudeInstalledPluginsURL: claudeRoot.appendingPathComponent("plugins/installed_plugins.json")
        )

        let summaries = scanner.scanAllProviders(now: now)
        let agy = try XCTUnwrap(summaries.first { $0.providerID == .antigravity })
        let claude = try XCTUnwrap(summaries.first { $0.providerID == .claude })
        let codex = try XCTUnwrap(summaries.first { $0.providerID == .codex })

        // Layer 1 overrides catalog for rea + tool JSON
        let agyRea = try XCTUnwrap(agy.servers.first { $0.serverName == "rea" })
        XCTAssertEqual(agyRea.summary, "REA provides reverse-engineering tools for binaries.")
        XCTAssertEqual(agyRea.topTools.first { $0.toolName == "inspect_macho" }?.summary, "Inspect Mach-O headers, segments, and load commands.")

        // Layer 3 package.json shared across Antigravity, Claude, and Codex + tool JSON shared
        let agyCtx = try XCTUnwrap(agy.servers.first { $0.serverName == "context-mode" })
        let claudeCtx = try XCTUnwrap(claude.servers.first { $0.serverName == "context-mode" })
        let codexCtx = try XCTUnwrap(codex.servers.first { $0.serverName == "context-mode" })
        XCTAssertEqual(agyCtx.summary, "MCP plugin that saves 98% of your context window.")
        XCTAssertEqual(claudeCtx.summary, "MCP plugin that saves 98% of your context window.")
        XCTAssertEqual(codexCtx.summary, "MCP plugin that saves 98% of your context window.")
        XCTAssertEqual(claudeCtx.topTools.first { $0.toolName == "ctx_execute" }?.summary, "Run code in a sandboxed subprocess.")

        // Layer 1 wins over Layer 2 for XcodeBuildMCP via plugin alias; Layer 2 resolves maestro
        let claudeXcode = try XCTUnwrap(claude.servers.first { $0.serverName == "XcodeBuildMCP" })
        XCTAssertEqual(claudeXcode.summary, "XcodeBuildMCP provides Apple simulator automation.")
        XCTAssertEqual(claudeXcode.topTools.first { $0.toolName == "screenshot" }?.summary, "Capture an iOS simulator screenshot.")

        let claudeMaestro = try XCTUnwrap(claude.servers.first { $0.serverName == "maestro" })
        XCTAssertEqual(claudeMaestro.summary, "Live iOS Simulator and Maestro E2E runner.")

        // Layer 4 catalog fallback for figma (both configured-only in Claude and observed in Codex) & built-in tools
        let claudeFigma = try XCTUnwrap(claude.servers.first { $0.serverName == "figma" })
        let codexFigma = try XCTUnwrap(codex.servers.first { $0.serverName == "figma" })
        XCTAssertNotNil(claudeFigma.summary)
        XCTAssertEqual(claudeFigma.summary, codexFigma.summary)
        XCTAssertNotNil(agy.builtInCategories.flatMap(\.topTools).first { $0.toolName == "read_file" }?.summary)
        XCTAssertNotNil(claude.builtInCategories.flatMap(\.topTools).first { $0.toolName == "Read" }?.summary)
        XCTAssertNotNil(codex.builtInCategories.flatMap(\.topTools).first { $0.toolName == "Bash" }?.summary)

        // Protocol fallback & path-traversal safety
        let agyUnknown = try XCTUnwrap(agy.servers.first { $0.serverName == "custom-unknown-mcp" })
        XCTAssertNil(agyUnknown.summary)
        XCTAssertNotNil(agyUnknown.topTools.first { $0.toolName == "list_resources" }?.summary)
        XCTAssertNotNil(agyUnknown.topTools.first { $0.toolName == "read_resource" }?.summary)
        let traversalTool = agyUnknown.topTools.first { $0.toolName == "../../../secret" }
        XCTAssertNil(traversalTool?.summary)

        // Completely unknown server & tool remain nil
        let codexMystery = try XCTUnwrap(codex.servers.first { $0.serverName == "mystery_server" })
        XCTAssertNil(codexMystery.summary)
        XCTAssertNil(codexMystery.topTools.first { $0.toolName == "do_thing" }?.summary)

        // Modifying instructions.md invalidates AllProvidersFingerprint cache
        try Data("Updated reverse-engineering guide for native artifacts.".utf8).write(to: reaInstructionsURL)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(5)], ofItemAtPath: reaInstructionsURL.path)
        let refreshed = scanner.scanAllProviders(now: now)
        let refreshedRea = try XCTUnwrap(refreshed.first { $0.providerID == .antigravity }?.servers.first { $0.serverName == "rea" })
        XCTAssertEqual(refreshedRea.summary, "Updated reverse-engineering guide for native artifacts.")
    }
}
