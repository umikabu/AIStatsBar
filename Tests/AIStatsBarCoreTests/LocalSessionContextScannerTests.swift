import SQLite3
import XCTest
@testable import AIStatsBarCore

final class LocalSessionContextScannerTests: XCTestCase {
    func testParsesAntigravityTranscriptWithCheckpointCalibration() throws {
        let head = """
        {"step_index":0,"type":"USER_INPUT","content":"<CONTEXT_SUMMARY>prior turns</CONTEXT_SUMMARY>"}
        {"step_index":1,"type":"USER_INPUT","content":"<USER_REQUEST>\\n  Fix the login bug in AIStatsBar  \\n</USER_REQUEST>"}
        """
        let tail = """
        {"step_index":524,"type":"PLANNER_RESPONSE","model":"gemini-4-neon-xhigh","input_tokens":2925,"cache_read_tokens":257354,"output_tokens":909,"created_at":"2026-12-02T22:21:14Z"}
        """

        let snapshot = try XCTUnwrap(
            SessionContextParser.parseAntigravityTranscript(
                headData: Data(head.utf8),
                tailData: Data(tail.utf8),
                calibratedCheckpointTokens: 470_575,
                sessionID: "8bc3d8e0-166d-4446-ae9a-2303484593da",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )

        XCTAssertEqual(snapshot.providerID, .antigravity)
        XCTAssertEqual(snapshot.title, "Fix the login bug in AIStatsBar")
        XCTAssertEqual(snapshot.modelName, "gemini-4-neon-xhigh")
        XCTAssertEqual(snapshot.usedTokens, 260_279)
        XCTAssertEqual(snapshot.contextWindowTokens, 1_000_000)
        XCTAssertEqual(snapshot.compactThresholdTokens, 470_575)
        XCTAssertTrue(snapshot.isWindowEstimated)
        XCTAssertTrue(snapshot.isCompactCalibrated)
        XCTAssertEqual(snapshot.tokensUntilCompact, 210_296)
    }

    func testParsesCodexSessionWithoutDoubleCountingCachedTokens() throws {
        let head = """
        {"timestamp":"2026-12-02T22:11:57Z","type":"session_meta","payload":{"id":"codex-1","cwd":"/Users/developer/workspace/sample-web","originator":"Codex Desktop"}}
        """
        let tail = """
        {"timestamp":"2026-12-02T22:12:00Z","type":"turn_context","payload":{"model":"gpt-5.4-codex"}}
        {"timestamp":"2026-12-02T22:15:00Z","type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":475000,"last_token_usage":{"input_tokens":88963,"cached_input_tokens":79744,"output_tokens":28,"total_tokens":89092}}}}
        """

        let snapshot = try XCTUnwrap(
            SessionContextParser.parseCodexSession(
                headData: Data(head.utf8),
                tailData: Data(tail.utf8),
                sessionID: "codex-1",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )

        XCTAssertEqual(snapshot.providerID, .codex)
        XCTAssertEqual(snapshot.title, "sample-web")
        XCTAssertEqual(snapshot.modelName, "gpt-5.4-codex")
        XCTAssertEqual(snapshot.usedTokens, 88_963)
        XCTAssertEqual(snapshot.contextWindowTokens, 475_000)
        XCTAssertEqual(snapshot.compactThresholdTokens, 427_500)
        XCTAssertFalse(snapshot.isWindowEstimated)
        XCTAssertFalse(snapshot.isCompactCalibrated)
    }

    func testCodexResolvesProjectTitleFromTurnContextWhenHeadSessionMetaIsTruncated() throws {
        let truncatedHead = Data("{\"timestamp\":\"2026-12-03T02:00:00Z\",\"type\":\"session_meta\",\"payload\":{\"base_instructions\":\"\(String(repeating: "x", count: 512))".utf8)
        let tail = """
        {"timestamp":"2026-12-03T02:20:00Z","type":"turn_context","payload":{"cwd":"/Users/developer/workspace/sample-web","model":"gpt-6.2-sol"}}
        {"timestamp":"2026-12-03T02:20:45Z","type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":475000,"last_token_usage":{"input_tokens":69650,"cached_input_tokens":68224}}}}
        """

        let snapshot = try XCTUnwrap(
            SessionContextParser.parseCodexSession(
                headData: truncatedHead,
                tailData: Data(tail.utf8),
                sessionID: "rollout-2026-12-03T02-07-51-01a23903",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )

        XCTAssertEqual(snapshot.title, "sample-web")
        XCTAssertEqual(snapshot.modelName, "gpt-6.2-sol")
        XCTAssertEqual(snapshot.usedTokens, 69_650)
    }

    func testParsesClaudeSessionSkippingSyntheticEntries() throws {
        let head = """
        {"type":"user","cwd":"/Users/developer/sample-mobile","slug":"smooth-lake"}
        """
        let tail = """
        {"timestamp":"2026-12-02T21:43:10Z","type":"assistant","cwd":"/Users/developer/sample-mobile","message":{"model":"claude-opus-5-5","usage":{"input_tokens":2,"cache_creation_input_tokens":21674,"cache_read_input_tokens":127384,"output_tokens":1745}}}
        {"timestamp":"2026-12-02T21:43:15Z","type":"assistant","message":{"model":"<synthetic>","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":0}}}
        """

        let snapshot = try XCTUnwrap(
            SessionContextParser.parseClaudeSession(
                headData: Data(head.utf8),
                tailData: Data(tail.utf8),
                sessionID: "claude-1",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )

        XCTAssertEqual(snapshot.providerID, .claude)
        XCTAssertEqual(snapshot.title, "sample-mobile")
        XCTAssertEqual(snapshot.modelName, "claude-opus-5-5")
        XCTAssertEqual(snapshot.usedTokens, 149_060)
        XCTAssertEqual(snapshot.contextWindowTokens, 1_000_000)
        XCTAssertEqual(snapshot.compactThresholdTokens, 367_000)
        XCTAssertEqual(snapshot.tokensUntilCompact, 217_940)
        XCTAssertTrue(snapshot.isWindowEstimated)
        XCTAssertFalse(snapshot.isCompactCalibrated)
    }

    func testScannerReadsTempDirectoriesEndToEndWithRealCheckpoint() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("AIStatsBarSessionScannerTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let brainRoot = root.appendingPathComponent("brain", isDirectory: true)
        let agyLogs = brainRoot.appendingPathComponent("conv-123/.system_generated/logs", isDirectory: true)
        try fm.createDirectory(at: agyLogs, withIntermediateDirectories: true)
        let agyTranscript = """
        {"step_index":0,"type":"USER_INPUT","content":"<USER_REQUEST>Build AIStatsBar</USER_REQUEST>"}
        {"step_index":523,"type":"CHECKPOINT","input_tokens":470575,"cache_read_tokens":0,"created_at":"2026-12-02T22:01:58Z"}
        {"step_index":703,"type":"PLANNER_RESPONSE","model":"gemini-4-neon-xhigh","input_tokens":2000,"cache_read_tokens":258000,"created_at":"2026-12-02T22:21:14Z"}
        """
        try Data(agyTranscript.utf8).write(to: agyLogs.appendingPathComponent("transcript.jsonl"))

        let codexRoot = root.appendingPathComponent("codex/2026/12/03", isDirectory: true)
        try fm.createDirectory(at: codexRoot, withIntermediateDirectories: true)
        let codexTranscript = """
        {"timestamp":"2026-12-02T22:10:00Z","type":"session_meta","payload":{"cwd":"/Users/developer/AIStatsBar"}}
        {"timestamp":"2026-12-02T22:20:00Z","type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":475000,"last_token_usage":{"input_tokens":95000}}}}
        """
        try Data(codexTranscript.utf8).write(to: codexRoot.appendingPathComponent("rollout-1.jsonl"))

        let claudeRoot = root.appendingPathComponent("claude", isDirectory: true)
        let claudeProj = claudeRoot.appendingPathComponent("-Users-developer-sample-mobile", isDirectory: true)
        try fm.createDirectory(at: claudeProj, withIntermediateDirectories: true)
        let claudeTranscript = """
        {"timestamp":"2026-12-02T22:15:00Z","cwd":"/Users/developer/sample-mobile","message":{"model":"claude-opus-5-5","usage":{"input_tokens":100,"cache_creation_input_tokens":10000,"cache_read_input_tokens":90000}}}
        """
        try Data(claudeTranscript.utf8).write(to: claudeProj.appendingPathComponent("sess-1.jsonl"))

        let scanner = LocalSessionContextScanner(
            antigravityBrainDirectory: brainRoot,
            codexSessionsDirectory: root.appendingPathComponent("codex", isDirectory: true),
            claudeProjectsDirectory: claudeRoot
        )

        let sessions = scanner.scanActiveSessions()
        XCTAssertEqual(sessions.count, 3)
        XCTAssertEqual(sessions.map(\.providerID), [.antigravity, .codex, .claude])

        let agy = try XCTUnwrap(sessions.first { $0.providerID == .antigravity })
        XCTAssertTrue(agy.isCompactCalibrated)
        XCTAssertEqual(agy.compactThresholdTokens, 470_575)
        XCTAssertEqual(agy.usedTokens, 260_000)
        XCTAssertEqual(agy.usedPercent, 26.0, accuracy: 0.01)
    }

    func testAntigravityImmediatelyResetsContextAfterTrailingCheckpoint() throws {
        let head = """
        {"step_index":0,"type":"USER_INPUT","content":"<USER_REQUEST>Refactor session tracker</USER_REQUEST>"}
        """
        let tail = """
        {"step_index":520,"type":"PLANNER_RESPONSE","model":"gemini-4-neon-xhigh","input_tokens":465000,"cache_read_tokens":0,"output_tokens":500,"created_at":"2026-12-02T22:01:30Z"}
        {"step_index":523,"type":"CHECKPOINT","input_tokens":470575,"cache_read_tokens":0,"output_tokens":7350,"created_at":"2026-12-02T22:01:58Z"}
        """

        let snapshot = try XCTUnwrap(
            SessionContextParser.parseAntigravityTranscript(
                headData: Data(head.utf8),
                tailData: Data(tail.utf8),
                calibratedCheckpointTokens: nil,
                sessionID: "conv-compact",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )

        XCTAssertEqual(snapshot.usedTokens, 7_350)
        XCTAssertEqual(snapshot.compactThresholdTokens, 470_575)
        XCTAssertTrue(snapshot.isCompactCalibrated)
        XCTAssertEqual(snapshot.modelName, "gemini-4-neon-xhigh")
        XCTAssertEqual(snapshot.tokensUntilCompact, 463_225)
    }

    func testAntigravityNewChatResetsToZeroBeforeFirstResponse() throws {
        let head = """
        {"step_index":0,"type":"USER_INPUT","content":"<USER_REQUEST>Start new feature</USER_REQUEST>"}
        """

        let nilWhenDisallowed = SessionContextParser.parseAntigravityTranscript(
            headData: Data(head.utf8),
            tailData: Data(head.utf8),
            calibratedCheckpointTokens: nil,
            sessionID: "conv-new",
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            allowPendingNewSession: false
        )
        XCTAssertNil(nilWhenDisallowed)

        let pendingSnapshot = try XCTUnwrap(
            SessionContextParser.parseAntigravityTranscript(
                headData: Data(head.utf8),
                tailData: Data(head.utf8),
                calibratedCheckpointTokens: nil,
                sessionID: "conv-new",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
                allowPendingNewSession: true
            )
        )
        XCTAssertEqual(pendingSnapshot.usedTokens, 0)
        XCTAssertEqual(pendingSnapshot.usedPercent, 0, accuracy: 0.001)
        XCTAssertEqual(pendingSnapshot.title, "Start new feature")
    }

    func testClaudeCompactBoundaryResetsImmediatelyAndCalibrates1MWindow() throws {
        let head = """
        {"type":"user","cwd":"/Users/developer/sample-mobile","slug":"smooth-lake"}
        """
        let tail = """
        {"timestamp":"2026-12-02T21:40:00Z","type":"assistant","cwd":"/Users/developer/sample-mobile","message":{"model":"claude-opus-5-5","usage":{"input_tokens":500,"cache_creation_input_tokens":10000,"cache_read_input_tokens":950000,"output_tokens":800}}}
        {"timestamp":"2026-12-02T21:41:00Z","type":"system","subtype":"compact_boundary","compactMetadata":{"trigger":"auto","preTokens":972264,"postTokens":26733}}
        """

        let snapshot = try XCTUnwrap(
            SessionContextParser.parseClaudeSession(
                headData: Data(head.utf8),
                tailData: Data(tail.utf8),
                sessionID: "claude-compact",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )

        XCTAssertEqual(snapshot.usedTokens, 26_733)
        XCTAssertEqual(snapshot.contextWindowTokens, 1_000_000)
        XCTAssertEqual(snapshot.compactThresholdTokens, 972_264)
        XCTAssertTrue(snapshot.isCompactCalibrated)
        XCTAssertEqual(snapshot.modelName, "claude-opus-5-5")
        XCTAssertEqual(snapshot.tokensUntilCompact, 945_531)
    }

    func testClaudeSkipsSidechainSubagentMessages() throws {
        let head = """
        {"type":"user","cwd":"/Users/developer/sample-mobile","slug":"smooth-lake"}
        """
        let tail = """
        {"timestamp":"2026-12-03T07:40:00Z","type":"assistant","isSidechain":false,"cwd":"/Users/developer/sample-mobile","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":500,"cache_creation_input_tokens":10000,"cache_read_input_tokens":125000,"output_tokens":400}}}
        {"timestamp":"2026-12-03T07:41:00Z","type":"assistant","isSidechain":true,"message":{"model":"claude-haiku-5-5","usage":{"input_tokens":10,"cache_creation_input_tokens":100,"cache_read_input_tokens":1000,"output_tokens":50}}}
        """

        let snapshot = try XCTUnwrap(
            SessionContextParser.parseClaudeSession(
                headData: Data(head.utf8),
                tailData: Data(tail.utf8),
                sessionID: "claude-sidechain",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )

        XCTAssertEqual(snapshot.modelName, "claude-sonnet-5-5")
        XCTAssertEqual(snapshot.usedTokens, 135_500)
    }

    func testReverseChunkScannerFindsLatestCompactBoundaryAcrossChunkBoundaries() throws {
        let fm = FileManager.default
        let tempFile = fm.temporaryDirectory.appendingPathComponent("reverse-chunk-\(UUID().uuidString).jsonl")
        defer { try? fm.removeItem(at: tempFile) }

        let filler = String(repeating: "a", count: 96)
        let lines = [
            "{\"type\":\"system\",\"subtype\":\"compact_boundary\",\"compactMetadata\":{\"preTokens\":120000,\"postTokens\":15000}}",
            "{\"type\":\"assistant\",\"text\":\"\(filler)\"}",
            "{\"type\":\"system\",\"subtype\":\"compact_boundary\",\"compactMetadata\":{\"preTokens\":368941,\"postTokens\":23432}}",
            "{\"type\":\"assistant\",\"text\":\"\(filler)\"}",
            "{\"type\":\"assistant\",\"text\":\"\(filler)\"}"
        ].joined(separator: "\n") + "\n"
        try Data(lines.utf8).write(to: tempFile)

        let latestPreTokens = LocalSessionContextScanner.findLatestMatchingLineTokens(
            url: tempFile,
            needle: "compact_boundary",
            chunkSize: 128,
            maxScanBytes: 10_000,
            parser: SessionContextParser.decodeClaudeCompactPreTokensIfPresent
        )

        XCTAssertEqual(latestPreTokens, 368_941)
    }

    func testClaudeUsesLastMessageIterationInsteadOfSummingAdvisorTurns() throws {
        let head = """
        {"type":"user","cwd":"/Users/developer/sample-mobile"}
        """
        let tail = """
        {"timestamp":"2026-12-03T07:05:00Z","type":"assistant","cwd":"/Users/developer/sample-mobile","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":4,"cache_creation_input_tokens":12000,"cache_read_input_tokens":552848,"iterations":[{"type":"message","input_tokens":2,"cache_creation_input_tokens":6000,"cache_read_input_tokens":275807},{"type":"advisor_message","input_tokens":1,"cache_creation_input_tokens":0,"cache_read_input_tokens":216634},{"type":"message","input_tokens":2,"cache_creation_input_tokens":6000,"cache_read_input_tokens":277041}]}}}
        """

        let snapshot = try XCTUnwrap(
            SessionContextParser.parseClaudeSession(
                headData: Data(head.utf8),
                tailData: Data(tail.utf8),
                sessionID: "claude-iterations",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )

        XCTAssertEqual(snapshot.usedTokens, 283_043)
        XCTAssertEqual(snapshot.contextWindowTokens, 1_000_000)
        XCTAssertEqual(snapshot.compactThresholdTokens, 367_000)
    }

    func testClaudeClassic200kModelUses200kWindowAnd167kCompactThreshold() throws {
        let head = """
        {"type":"user","cwd":"/Users/developer/sample-web"}
        """
        let tail = """
        {"timestamp":"2026-12-03T07:05:00Z","type":"assistant","cwd":"/Users/developer/sample-web","message":{"model":"claude-opus-4-5-20251101","usage":{"input_tokens":100,"cache_creation_input_tokens":9900,"cache_read_input_tokens":100000}}}
        """

        let snapshot = try XCTUnwrap(
            SessionContextParser.parseClaudeSession(
                headData: Data(head.utf8),
                tailData: Data(tail.utf8),
                sessionID: "claude-200k",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )

        XCTAssertEqual(snapshot.usedTokens, 110_000)
        XCTAssertEqual(snapshot.contextWindowTokens, 200_000)
        XCTAssertEqual(snapshot.compactThresholdTokens, 167_000)
        XCTAssertEqual(snapshot.tokensUntilCompact, 57_000)
        XCTAssertFalse(snapshot.isCompactCalibrated)
    }

    func testClaudeIgnoresManualCompactTriggerForThresholdCalibration() throws {
        let head = """
        {"type":"user","cwd":"/Users/developer/sample-mobile"}
        """
        let tail = """
        {"timestamp":"2026-12-03T07:40:00Z","type":"assistant","cwd":"/Users/developer/sample-mobile","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":10,"cache_creation_input_tokens":5000,"cache_read_input_tokens":115000}}}
        {"timestamp":"2026-12-03T07:41:00Z","type":"system","subtype":"compact_boundary","compactMetadata":{"trigger":"manual","preTokens":120000,"postTokens":22000}}
        """

        XCTAssertNil(
            SessionContextParser.decodeClaudeCompactPreTokensIfPresent(
                from: Data("{\"type\":\"system\",\"subtype\":\"compact_boundary\",\"compactMetadata\":{\"trigger\":\"manual\",\"preTokens\":120000,\"postTokens\":22000}}".utf8)
            )
        )

        let snapshot = try XCTUnwrap(
            SessionContextParser.parseClaudeSession(
                headData: Data(head.utf8),
                tailData: Data(tail.utf8),
                sessionID: "claude-manual-compact",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )

        XCTAssertEqual(snapshot.usedTokens, 22_000)
        XCTAssertEqual(snapshot.contextWindowTokens, 1_000_000)
        XCTAssertEqual(snapshot.compactThresholdTokens, 367_000)
        XCTAssertFalse(snapshot.isCompactCalibrated)
    }

    func testClaudeRespectsAutoCompactSettingsFromConfigAndEnv() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ClaudeConfigTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let settingsDir = root.appendingPathComponent(".claude", isDirectory: true)
        let projDir = settingsDir.appendingPathComponent("projects/-Users-developer-app", isDirectory: true)
        try fm.createDirectory(at: projDir, withIntermediateDirectories: true)

        try Data(#"{"autoCompactWindow": "600k"}"#.utf8)
            .write(to: settingsDir.appendingPathComponent("settings.json"))
        try Data(#"{"env": {"CLAUDE_CODE_AUTO_COMPACT_WINDOW": "800k", "CLAUDE_AUTOCOMPACT_PCT_OVERRIDE": "75"}}"#.utf8)
            .write(to: settingsDir.appendingPathComponent("settings.local.json"))
        try Data("""
        {"timestamp":"2026-12-03T08:00:00Z","cwd":"/Users/developer/app","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":50,"cache_creation_input_tokens":9950,"cache_read_input_tokens":140000}}}
        """.utf8).write(to: projDir.appendingPathComponent("sess.jsonl"))

        let scannerFromFiles = LocalSessionContextScanner(
            antigravityBrainDirectory: root.appendingPathComponent("empty-agy", isDirectory: true),
            codexSessionsDirectory: root.appendingPathComponent("empty-codex/sessions", isDirectory: true),
            claudeProjectsDirectory: settingsDir.appendingPathComponent("projects", isDirectory: true),
            claudeSettingsDirectory: settingsDir,
            environment: [:]
        )

        let fromFiles = try XCTUnwrap(scannerFromFiles.scanActiveSessions().first { $0.providerID == .claude })
        XCTAssertEqual(fromFiles.contextWindowTokens, 1_000_000)
        XCTAssertEqual(fromFiles.compactThresholdTokens, 600_000)
        XCTAssertTrue(fromFiles.isCompactCalibrated)

        // Overriding window via env and clearing pct in a clean directory tests 1M - 33k = 967k
        let cleanDir = root.appendingPathComponent(".claude-clean", isDirectory: true)
        let cleanProj = cleanDir.appendingPathComponent("projects/-Users-developer-app", isDirectory: true)
        try fm.createDirectory(at: cleanProj, withIntermediateDirectories: true)
        try Data("""
        {"timestamp":"2026-12-03T08:01:00Z","cwd":"/Users/developer/app","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":50,"cache_creation_input_tokens":9950,"cache_read_input_tokens":140000}}}
        """.utf8).write(to: cleanProj.appendingPathComponent("sess2.jsonl"))

        let scannerFromEnv = LocalSessionContextScanner(
            antigravityBrainDirectory: root.appendingPathComponent("empty-agy", isDirectory: true),
            codexSessionsDirectory: root.appendingPathComponent("empty-codex/sessions", isDirectory: true),
            claudeProjectsDirectory: cleanDir.appendingPathComponent("projects", isDirectory: true),
            claudeSettingsDirectory: cleanDir,
            environment: ["CLAUDE_CODE_AUTO_COMPACT_WINDOW": "1m"]
        )
        let fromEnv = try XCTUnwrap(scannerFromEnv.scanActiveSessions().first { $0.providerID == .claude })
        XCTAssertEqual(fromEnv.compactThresholdTokens, 967_000)
        XCTAssertTrue(fromEnv.isCompactCalibrated)

        // Observed usage above 400k infers the full 1M auto-compact window (967k) even without config
        let highUsage = try XCTUnwrap(
            SessionContextParser.parseClaudeSession(
                headData: Data(#"{"type":"user","cwd":"/Users/developer/sample-finance"}"#.utf8),
                tailData: Data("""
                {"timestamp":"2026-12-03T08:02:00Z","cwd":"/Users/developer/sample-finance","message":{"model":"claude-fable-5-2","usage":{"input_tokens":783,"cache_creation_input_tokens":8000,"cache_read_input_tokens":450000}}}
                """.utf8),
                sessionID: "claude-above-400k",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )
        XCTAssertEqual(highUsage.usedTokens, 458_783)
        XCTAssertEqual(highUsage.contextWindowTokens, 1_000_000)
        XCTAssertEqual(highUsage.compactThresholdTokens, 967_000)
    }

    func testAntigravityCalibratesFromPreCheckpointPlannerResponsePeak() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("AgyPeakTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let logsDir = root.appendingPathComponent("brain/conv-peak/.system_generated/logs", isDirectory: true)
        try fm.createDirectory(at: logsDir, withIntermediateDirectories: true)

        let postCompactTranscript = """
        {"step_index":0,"type":"USER_INPUT","content":"<USER_REQUEST>Audit context</USER_REQUEST>"}
        {"step_index":418,"type":"PLANNER_RESPONSE","model":"gemini-4-neon-xhigh","input_tokens":87891,"cache_read_tokens":462507,"output_tokens":1040,"created_at":"2026-12-03T08:01:56Z"}
        {"step_index":421,"type":"CHECKPOINT","input_tokens":491582,"cache_read_tokens":0,"output_tokens":4889,"created_at":"2026-12-03T08:02:21Z"}
        {"step_index":425,"type":"PLANNER_RESPONSE","model":"gemini-4-neon-xhigh","input_tokens":10000,"cache_read_tokens":90000,"output_tokens":500,"created_at":"2026-12-03T08:05:00Z"}
        """
        try Data(postCompactTranscript.utf8).write(to: logsDir.appendingPathComponent("transcript.jsonl"))

        let scanner = LocalSessionContextScanner(
            antigravityBrainDirectory: root.appendingPathComponent("brain", isDirectory: true),
            codexSessionsDirectory: root.appendingPathComponent("empty-codex/sessions", isDirectory: true),
            claudeProjectsDirectory: root.appendingPathComponent("empty-claude/projects", isDirectory: true)
        )

        let agy = try XCTUnwrap(scanner.scanActiveSessions().first { $0.providerID == .antigravity })
        XCTAssertEqual(agy.usedTokens, 100_000)
        XCTAssertEqual(agy.compactThresholdTokens, 550_398)
        XCTAssertTrue(agy.isCompactCalibrated)

        // Verify trailing CHECKPOINT inline peak calibration as well
        let trailingCheckpointTail = """
        {"step_index":418,"type":"PLANNER_RESPONSE","model":"gemini-4-neon-xhigh","input_tokens":87891,"cache_read_tokens":462507,"output_tokens":1040,"created_at":"2026-12-03T08:01:56Z"}
        {"step_index":421,"type":"CHECKPOINT","input_tokens":491582,"cache_read_tokens":0,"output_tokens":4889,"created_at":"2026-12-03T08:02:21Z"}
        """
        let trailingSnap = try XCTUnwrap(
            SessionContextParser.parseAntigravityTranscript(
                headData: Data(#"{"step_index":0,"type":"USER_INPUT","content":"<USER_REQUEST>Audit context</USER_REQUEST>"}"#.utf8),
                tailData: Data(trailingCheckpointTail.utf8),
                calibratedCheckpointTokens: nil,
                sessionID: "conv-trailing",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )
        XCTAssertEqual(trailingSnap.usedTokens, 4_889)
        XCTAssertEqual(trailingSnap.compactThresholdTokens, 550_398)
        XCTAssertTrue(trailingSnap.isCompactCalibrated)
    }

    func testCodexRespectsConfigTomlAutoCompactLimitClampedTo90Percent() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("CodexConfigTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let codexDir = root.appendingPathComponent(".codex", isDirectory: true)
        let sessionDir = codexDir.appendingPathComponent("sessions/2026/12/03", isDirectory: true)
        try fm.createDirectory(at: sessionDir, withIntermediateDirectories: true)

        try Data("""
        model = "gpt-6.2-sol"
        model_auto_compact_token_limit = 350_000 # lower threshold

        [projects."/Users/developer"]
        trust_level = "trusted"
        """.utf8).write(to: codexDir.appendingPathComponent("config.toml"))

        try Data("""
        {"timestamp":"2026-12-03T02:20:00Z","type":"turn_context","payload":{"cwd":"/Users/developer/sample-web","model":"gpt-6.2-sol"}}
        {"timestamp":"2026-12-03T02:20:45Z","type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":475000,"last_token_usage":{"input_tokens":70000,"cached_input_tokens":68000}}}}
        """.utf8).write(to: sessionDir.appendingPathComponent("rollout-1.jsonl"))

        let scanner = LocalSessionContextScanner(
            antigravityBrainDirectory: root.appendingPathComponent("empty-agy", isDirectory: true),
            codexSessionsDirectory: codexDir.appendingPathComponent("sessions", isDirectory: true),
            codexConfigURL: codexDir.appendingPathComponent("config.toml"),
            claudeProjectsDirectory: root.appendingPathComponent("empty-claude/projects", isDirectory: true)
        )

        let codex = try XCTUnwrap(scanner.scanActiveSessions().first { $0.providerID == .codex })
        XCTAssertEqual(codex.contextWindowTokens, 475_000)
        XCTAssertEqual(codex.compactThresholdTokens, 350_000)
        XCTAssertTrue(codex.isCompactCalibrated)

        // Values above 90% (427,500) clamp to 427,500
        let clamped = try XCTUnwrap(
            SessionContextParser.parseCodexSession(
                headData: Data(),
                tailData: Data("""
                {"timestamp":"2026-12-03T02:20:45Z","type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":475000,"last_token_usage":{"input_tokens":70000}}}}
                """.utf8),
                configuredAutoCompactLimit: 460_000,
                sessionID: "codex-clamp",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )
        XCTAssertEqual(clamped.compactThresholdTokens, 427_500)
        XCTAssertTrue(clamped.isCompactCalibrated)
    }

    func testCompactTokenFormatting() {
        XCTAssertEqual(QuotaFormatter.compactTokenText(0), "0")
        XCTAssertEqual(QuotaFormatter.compactTokenText(850), "850")
        XCTAssertEqual(QuotaFormatter.compactTokenText(1_500), "1.5k")
        XCTAssertEqual(QuotaFormatter.compactTokenText(89_000), "89k")
        XCTAssertEqual(QuotaFormatter.compactTokenText(264_000), "264k")
        XCTAssertEqual(QuotaFormatter.compactTokenText(1_000_000), "1M")
        XCTAssertEqual(QuotaFormatter.compactTokenText(1_250_000), "1.2M")
    }

    func testClaudeAutoCompactDirectivesAndPrecedence() throws {
        let head = """
        {"type":"user","cwd":"/Users/developer/sample-mobile"}
        """

        // 1. Real "/autocompact auto all" line after an older 972k compact must reset to 367k (not misread "1M models")
        let autoAfterLargeCompact = """
        {"timestamp":"2026-12-03T05:30:00Z","type":"system","subtype":"compact_boundary","compactMetadata":{"trigger":"auto","preTokens":972000,"postTokens":25000}}
        {"timestamp":"2026-12-03T05:45:00Z","type":"assistant","cwd":"/Users/developer/sample-mobile","message":{"model":"claude-opus-5-5","usage":{"input_tokens":500,"cache_creation_input_tokens":10000,"cache_read_input_tokens":120000}}}
        {"timestamp":"2026-12-03T05:45:01.736Z","type":"system","subtype":"local_command","content":"<local-command-stdout>Autocompact is on auto, near 400k, for your 1M models</local-command-stdout>","commandRun":{"command":"autocompact","args":"auto all"}}
        """
        let autoSnap = try XCTUnwrap(
            SessionContextParser.parseClaudeSession(
                headData: Data(head.utf8),
                tailData: Data(autoAfterLargeCompact.utf8),
                sessionID: "claude-dir-auto",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )
        XCTAssertEqual(autoSnap.compactThresholdTokens, 367_000)
        XCTAssertTrue(autoSnap.isCompactCalibrated)

        // 2. Older 368k compact followed by "/autocompact 1m" updates immediately to 967k
        let upgrade1MAfterCompact = """
        {"timestamp":"2026-12-03T06:00:00Z","type":"system","subtype":"compact_boundary","compactMetadata":{"trigger":"auto","preTokens":368500,"postTokens":22000}}
        {"timestamp":"2026-12-03T06:05:00Z","type":"assistant","cwd":"/Users/developer/sample-mobile","message":{"model":"claude-opus-5-5","usage":{"input_tokens":1000,"cache_creation_input_tokens":5000,"cache_read_input_tokens":150000}}}
        {"timestamp":"2026-12-03T06:06:00Z","type":"system","subtype":"local_command","content":"<local-command-stdout>Autocompact set to 1M</local-command-stdout>","commandRun":{"command":"autocompact","args":"1m"}}
        """
        let upgradeSnap = try XCTUnwrap(
            SessionContextParser.parseClaudeSession(
                headData: Data(head.utf8),
                tailData: Data(upgrade1MAfterCompact.utf8),
                sessionID: "claude-dir-1m",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )
        XCTAssertEqual(upgradeSnap.compactThresholdTokens, 967_000)
        XCTAssertTrue(upgradeSnap.isCompactCalibrated)

        // 3. Older "/autocompact 1m" followed by a newer real compact calibrates from the newer compact_boundary
        let compactAfterDirective = """
        {"timestamp":"2026-12-03T06:06:00Z","type":"system","subtype":"local_command","content":"<local-command-stdout>Autocompact set to 1M</local-command-stdout>","commandRun":{"command":"autocompact","args":"1m"}}
        {"timestamp":"2026-12-03T06:30:00Z","type":"assistant","cwd":"/Users/developer/sample-mobile","message":{"model":"claude-opus-5-5","usage":{"input_tokens":500,"cache_creation_input_tokens":5000,"cache_read_input_tokens":966000}}}
        {"timestamp":"2026-12-03T06:31:00Z","type":"system","subtype":"compact_boundary","compactMetadata":{"trigger":"auto","preTokens":971500,"postTokens":31000}}
        """
        let calibratedAfterDirective = try XCTUnwrap(
            SessionContextParser.parseClaudeSession(
                headData: Data(head.utf8),
                tailData: Data(compactAfterDirective.utf8),
                sessionID: "claude-compact-newer",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )
        XCTAssertEqual(calibratedAfterDirective.usedTokens, 31_000)
        XCTAssertEqual(calibratedAfterDirective.compactThresholdTokens, 971_500)
        XCTAssertTrue(calibratedAfterDirective.isCompactCalibrated)

        // 4. Shorthand "/autocompact 600" and "/autocompact off"
        let offLine = Data(#"{"type":"system","subtype":"local_command","content":"<local-command-stdout>Autocompact is off</local-command-stdout>","commandRun":{"command":"autocompact","args":"off"}}"#.utf8)
        XCTAssertEqual(SessionContextParser.decodeClaudeAutoCompactDirectiveIfPresent(from: offLine), .off)

        let shortLine = Data(#"{"type":"system","subtype":"local_command","content":"","commandRun":{"command":"/autocompact","args":"600"}}"#.utf8)
        XCTAssertEqual(SessionContextParser.decodeClaudeAutoCompactDirectiveIfPresent(from: shortLine), .window(600_000))
    }

    func testClaudeProjectLevelSettingsOverrideGlobalAndOlderCompactBoundary() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ClaudeProjectSettingsTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let globalClaudeDir = root.appendingPathComponent(".claude", isDirectory: true)
        let projLogsDir = globalClaudeDir.appendingPathComponent("projects/-Users-app", isDirectory: true)
        try fm.createDirectory(at: projLogsDir, withIntermediateDirectories: true)

        let workspaceDir = root.appendingPathComponent("MyProject", isDirectory: true)
        let workspaceClaudeDir = workspaceDir.appendingPathComponent(".claude", isDirectory: true)
        try fm.createDirectory(at: workspaceClaudeDir, withIntermediateDirectories: true)

        // Global sets auto (400k), project local overrides to 1m
        try Data(#"{"autoCompactWindow": "auto"}"#.utf8)
            .write(to: globalClaudeDir.appendingPathComponent("settings.json"))
        try Data(#"{"autoCompactWindow": "1m"}"#.utf8)
            .write(to: workspaceClaudeDir.appendingPathComponent("settings.local.json"))

        // Transcript has an older 368k compact_boundary
        try Data("""
        {"timestamp":"2026-12-03T07:00:00Z","type":"system","cwd":"\(workspaceDir.path)","subtype":"compact_boundary","compactMetadata":{"trigger":"auto","preTokens":368000,"postTokens":24000}}
        {"timestamp":"2026-12-03T07:05:00Z","cwd":"\(workspaceDir.path)","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":500,"cache_creation_input_tokens":4500,"cache_read_input_tokens":120000}}}
        """.utf8).write(to: projLogsDir.appendingPathComponent("sess-proj.jsonl"))

        let scanner = LocalSessionContextScanner(
            antigravityBrainDirectory: root.appendingPathComponent("empty-agy", isDirectory: true),
            codexSessionsDirectory: root.appendingPathComponent("empty-codex/sessions", isDirectory: true),
            claudeProjectsDirectory: globalClaudeDir.appendingPathComponent("projects", isDirectory: true),
            claudeSettingsDirectory: globalClaudeDir,
            environment: [:]
        )

        let upgraded = try XCTUnwrap(scanner.scanActiveSessions().first { $0.providerID == .claude })
        XCTAssertEqual(upgraded.title, "MyProject")
        XCTAssertEqual(upgraded.compactThresholdTokens, 967_000)

        // Switching project local override back to "auto" resets threshold to 367k
        try Data(#"{"autoCompactWindow": "auto"}"#.utf8)
            .write(to: workspaceClaudeDir.appendingPathComponent("settings.local.json"))
        try Data(#"{"autoCompactWindow": "1m"}"#.utf8)
            .write(to: globalClaudeDir.appendingPathComponent("settings.json"))

        let reverted = try XCTUnwrap(scanner.scanActiveSessions().first { $0.providerID == .claude })
        XCTAssertEqual(reverted.compactThresholdTokens, 367_000)
    }

    func testCodexConfigReadsActiveProfileAutoCompactLimit() {
        let toml = """
        model = "gpt-6.2-sol"
        profile = "deep"
        model_auto_compact_token_limit = 380_000

        [projects."/Users/developer"]
        trust_level = "trusted"

        [profiles.fast]
        model_auto_compact_token_limit = 220_000

        [profiles.deep]
        model_auto_compact_token_limit = 320_000
        """

        XCTAssertEqual(SessionContextParser.parseCodexAutoCompactLimit(fromTOML: toml), 320_000)
        XCTAssertEqual(SessionContextParser.parseCodexAutoCompactLimit(fromTOML: toml, activeProfile: "fast"), 220_000)
        XCTAssertEqual(SessionContextParser.parseCodexAutoCompactLimit(fromTOML: toml, activeProfile: "unknown"), 380_000)
    }

    func testClaudeMultiSessionLivePIDAndDeadPIDFiltering() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ClaudeMultiPID-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let claudeDir = root.appendingPathComponent(".claude", isDirectory: true)
        let projDir = claudeDir.appendingPathComponent("projects/-Users-app", isDirectory: true)
        let sessionsDir = claudeDir.appendingPathComponent("sessions", isDirectory: true)
        try fm.createDirectory(at: projDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: sessionsDir, withIntermediateDirectories: true)

        let now = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-04T20:00:00Z"))
        let formatter = ISO8601DateFormatter()

        // 1. Older than 30m, but has an active OS PID in sessions/4242.json
        let oldLiveTS = formatter.string(from: now.addingTimeInterval(-2 * 3600))
        try Data("""
        {"timestamp":"\(oldLiveTS)","cwd":"/Users/developer/AppOne","message":{"model":"claude-opus-5-5","usage":{"input_tokens":500,"cache_creation_input_tokens":4500,"cache_read_input_tokens":100000}}}
        """.utf8).write(to: projDir.appendingPathComponent("sess-live-old.jsonl"))
        try Data("""
        {"pid":4242,"sessionId":"sess-live-old","cwd":"/Users/developer/AppOne","name":"Advisor Opus","status":"idle","updatedAt":1796400000000}
        """.utf8).write(to: sessionsDir.appendingPathComponent("4242.json"))

        // 2. Recently active within 30m without PID registry entry
        let recentTS = formatter.string(from: now.addingTimeInterval(-5 * 60))
        try Data("""
        {"timestamp":"\(recentTS)","cwd":"/Users/developer/AppTwo","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":1000,"cache_creation_input_tokens":9000,"cache_read_input_tokens":80000}}}
        """.utf8).write(to: projDir.appendingPathComponent("sess-recent.jsonl"))

        // 3. Older than 30m with a dead PID -> must be excluded when live sessions exist
        try Data("""
        {"timestamp":"\(oldLiveTS)","cwd":"/Users/developer/DeadApp","message":{"model":"claude-opus-5-5","usage":{"input_tokens":100,"cache_creation_input_tokens":1000,"cache_read_input_tokens":50000}}}
        """.utf8).write(to: projDir.appendingPathComponent("sess-dead-old.jsonl"))
        try Data("""
        {"pid":9999,"sessionId":"sess-dead-old","cwd":"/Users/developer/DeadApp","name":"Stale Window","status":"idle"}
        """.utf8).write(to: sessionsDir.appendingPathComponent("9999.json"))

        let scanner = LocalSessionContextScanner(
            antigravityBrainDirectory: root.appendingPathComponent("empty-agy", isDirectory: true),
            codexSessionsDirectory: root.appendingPathComponent("empty-codex/sessions", isDirectory: true),
            claudeProjectsDirectory: claudeDir.appendingPathComponent("projects", isDirectory: true),
            claudeSettingsDirectory: claudeDir,
            claudeSessionsDirectory: sessionsDir,
            environment: [:],
            isProcessAlive: { pid in pid == 4242 }
        )

        let results = scanner.scanActiveSessions(now: now).filter { $0.providerID == .claude }
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results.map(\.sessionID), ["sess-recent", "sess-live-old"])
        XCTAssertTrue(results.allSatisfy(\.isLive))
        XCTAssertEqual(results[1].title, "AppOne · Advisor Opus")
    }

    func testClaudeRunningSubagentsIncludesFreshPendingAndSkipsFinishedOrStale() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ClaudeSubagents-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let claudeDir = root.appendingPathComponent(".claude", isDirectory: true)
        let projDir = claudeDir.appendingPathComponent("projects/-Users-app", isDirectory: true)
        let subDir = projDir.appendingPathComponent("sess-parent/subagents", isDirectory: true)
        try fm.createDirectory(at: subDir, withIntermediateDirectories: true)

        let now = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-04T20:00:00Z"))
        let formatter = ISO8601DateFormatter()

        let parentTS = formatter.string(from: now.addingTimeInterval(-120))
        try Data("""
        {"timestamp":"\(parentTS)","cwd":"/Users/developer/sample-finance","message":{"model":"claude-opus-5-5","usage":{"input_tokens":500,"cache_creation_input_tokens":5000,"cache_read_input_tokens":145000}}}
        """.utf8).write(to: projDir.appendingPathComponent("sess-parent.jsonl"))

        // 1. Running subagent with token metrics (isSidechain: true)
        let sub1TS = formatter.string(from: now.addingTimeInterval(-90))
        try Data("""
        {"agentType":"Explore","description":"Inspect repository routing","finished":false}
        """.utf8).write(to: subDir.appendingPathComponent("agent-a111.meta.json"))
        try Data("""
        {"type":"user","isSidechain":true,"agentId":"a111","cwd":"/Users/developer/sample-finance"}
        {"timestamp":"\(sub1TS)","type":"assistant","isSidechain":true,"agentId":"a111","message":{"model":"claude-haiku-5-5","usage":{"input_tokens":200,"cache_creation_input_tokens":4800,"cache_read_input_tokens":40000}}}
        """.utf8).write(to: subDir.appendingPathComponent("agent-a111.jsonl"))

        // 2. Running pending subagent (meta.json exists, no assistant tokens yet)
        try Data("""
        {"agentType":"web-fetch","description":"Check API specification","pickedEffortModel":"claude-opus-5-5","finished":false}
        """.utf8).write(to: subDir.appendingPathComponent("agent-a222.meta.json"))
        try Data("""
        {"timestamp":"\(formatter.string(from: now.addingTimeInterval(-30)))","type":"user","isSidechain":true,"agentId":"a222"}
        """.utf8).write(to: subDir.appendingPathComponent("agent-a222.jsonl"))

        // 3. Finished subagent -> must be excluded
        try Data("""
        {"agentType":"web-fetch","description":"Done task","finished":true}
        """.utf8).write(to: subDir.appendingPathComponent("agent-a333.meta.json"))
        try Data("""
        {"timestamp":"\(sub1TS)","type":"assistant","isSidechain":true,"agentId":"a333","message":{"model":"claude-haiku-5-5","usage":{"input_tokens":100,"cache_creation_input_tokens":900,"cache_read_input_tokens":10000}}}
        """.utf8).write(to: subDir.appendingPathComponent("agent-a333.jsonl"))

        // 4. Stale orphan subagent (>10m) -> must be excluded
        let staleTS = formatter.string(from: now.addingTimeInterval(-20 * 60))
        try Data("""
        {"agentType":"Explore","description":"Orphan task","finished":false}
        """.utf8).write(to: subDir.appendingPathComponent("agent-a444.meta.json"))
        try Data("""
        {"timestamp":"\(staleTS)","type":"assistant","isSidechain":true,"agentId":"a444","message":{"model":"claude-haiku-5-5","usage":{"input_tokens":100,"cache_creation_input_tokens":900,"cache_read_input_tokens":10000}}}
        """.utf8).write(to: subDir.appendingPathComponent("agent-a444.jsonl"))

        let scanner = LocalSessionContextScanner(
            antigravityBrainDirectory: root.appendingPathComponent("empty-agy", isDirectory: true),
            codexSessionsDirectory: root.appendingPathComponent("empty-codex/sessions", isDirectory: true),
            claudeProjectsDirectory: claudeDir.appendingPathComponent("projects", isDirectory: true),
            claudeSettingsDirectory: claudeDir,
            environment: [:]
        )

        let claudeSessions = scanner.scanActiveSessions(now: now).filter { $0.providerID == .claude }
        XCTAssertEqual(claudeSessions.count, 1)
        let parent = try XCTUnwrap(claudeSessions.first)
        XCTAssertTrue(parent.isLive)
        XCTAssertEqual(parent.subagents.count, 2)

        let metricsSub = try XCTUnwrap(parent.subagents.first { $0.sessionID.hasSuffix("agent-a111") })
        XCTAssertTrue(metricsSub.isSubagent)
        XCTAssertTrue(metricsSub.isRunning)
        XCTAssertTrue(metricsSub.hasContextMetrics)
        XCTAssertEqual(metricsSub.agentRole, "Explore")
        XCTAssertEqual(metricsSub.title, "Inspect repository routing")
        XCTAssertEqual(metricsSub.modelName, "claude-haiku-5-5")
        XCTAssertEqual(metricsSub.usedTokens, 45_000)
        XCTAssertEqual(metricsSub.contextWindowTokens, 200_000)

        let pendingSub = try XCTUnwrap(parent.subagents.first { $0.sessionID.hasSuffix("agent-a222") })
        XCTAssertTrue(pendingSub.isSubagent)
        XCTAssertTrue(pendingSub.isRunning)
        XCTAssertFalse(pendingSub.hasContextMetrics)
        XCTAssertEqual(pendingSub.agentRole, "web-fetch")
        XCTAssertEqual(pendingSub.modelName, "claude-opus-5-5")
    }

    func testCodexMultiSessionRunningSubagentsAndLargeHeader() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("CodexMulti-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let codexDir = root.appendingPathComponent(".codex/sessions/2026/12/04", isDirectory: true)
        try fm.createDirectory(at: codexDir, withIntermediateDirectories: true)

        let now = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-04T20:00:00Z"))
        let formatter = ISO8601DateFormatter()

        let parent1UUID = "019d9cd3-fa9b-78a2-9172-e465430fa685"
        let parent2UUID = "019d9cd3-fa9b-78a2-9172-e465430fa999"
        let runningSubUUID = "019d9cd9-0b11-7810-b77d-7af78cf6b08c"
        let finishedSubUUID = "019d9cd9-0b63-7071-9b96-3baf375037ca"

        let largePadding = String(repeating: "p", count: 30_000)
        let p1TS = formatter.string(from: now.addingTimeInterval(-180))
        try Data("""
        {"timestamp":"\(p1TS)","type":"session_meta","payload":{"id":"\(parent1UUID)","base_instructions":"\(largePadding)","cwd":"/Users/developer/AIStatsBar","source":"vscode"}}
        {"timestamp":"\(p1TS)","type":"turn_context","payload":{"model":"gpt-5.4-codex"}}
        {"timestamp":"\(p1TS)","type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":475000,"last_token_usage":{"input_tokens":110000}}}}
        {"timestamp":"\(p1TS)","type":"event_msg","payload":{"type":"task_complete"}}
        """.utf8).write(to: codexDir.appendingPathComponent("rollout-2026-12-04T19-50-00-\(parent1UUID).jsonl"))

        let p2TS = formatter.string(from: now.addingTimeInterval(-240))
        try Data("""
        {"timestamp":"\(p2TS)","type":"session_meta","payload":{"id":"\(parent2UUID)","cwd":"/Users/developer/sample-web","source":"cli"}}
        {"timestamp":"\(p2TS)","type":"turn_context","payload":{"model":"gpt-6.2-sol"}}
        {"timestamp":"\(p2TS)","type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":475000,"last_token_usage":{"input_tokens":52000}}}}
        """.utf8).write(to: codexDir.appendingPathComponent("rollout-2026-12-04T19-45-00-\(parent2UUID).jsonl"))

        let subRunningTS = formatter.string(from: now.addingTimeInterval(-60))
        try Data("""
        {"timestamp":"\(subRunningTS)","type":"session_meta","payload":{"id":"\(runningSubUUID)","base_instructions":"\(largePadding)","cwd":"/Users/developer/AIStatsBar","source":{"subagent":{"thread_spawn":{"parent_thread_id":"\(parent1UUID)","depth":1,"agent_path":null,"agent_nickname":"Anscombe","agent_role":"explorer"}}}}}
        {"timestamp":"\(subRunningTS)","type":"event_msg","payload":{"type":"task_started"}}
        {"timestamp":"\(subRunningTS)","type":"turn_context","payload":{"model":"gpt-5.4-codex"}}
        {"timestamp":"\(subRunningTS)","type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":475000,"last_token_usage":{"input_tokens":31000}}}}
        """.utf8).write(to: codexDir.appendingPathComponent("rollout-2026-12-04T19-58-00-\(runningSubUUID).jsonl"))

        let subFinishedTS = formatter.string(from: now.addingTimeInterval(-45))
        try Data("""
        {"timestamp":"\(subFinishedTS)","type":"session_meta","payload":{"id":"\(finishedSubUUID)","cwd":"/Users/developer/AIStatsBar","source":{"subagent":{"thread_spawn":{"parent_thread_id":"\(parent1UUID)","depth":1,"agent_path":null,"agent_nickname":"Zeno","agent_role":"explorer"}}}}}
        {"timestamp":"\(subFinishedTS)","type":"turn_context","payload":{"model":"gpt-5.4-codex"}}
        {"timestamp":"\(subFinishedTS)","type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":475000,"last_token_usage":{"input_tokens":28000}}}}
        {"timestamp":"\(subFinishedTS)","type":"event_msg","payload":{"type":"task_complete"}}
        """.utf8).write(to: codexDir.appendingPathComponent("rollout-2026-12-04T19-59-00-\(finishedSubUUID).jsonl"))

        let scanner = LocalSessionContextScanner(
            antigravityBrainDirectory: root.appendingPathComponent("empty-agy", isDirectory: true),
            codexSessionsDirectory: root.appendingPathComponent(".codex/sessions", isDirectory: true),
            claudeProjectsDirectory: root.appendingPathComponent("empty-claude/projects", isDirectory: true)
        )

        let codexSessions = scanner.scanActiveSessions(now: now).filter { $0.providerID == .codex }
        XCTAssertEqual(codexSessions.count, 2)
        XCTAssertTrue(codexSessions.allSatisfy { !$0.isSubagent })

        let parent1 = try XCTUnwrap(codexSessions.first { $0.title == "AIStatsBar" })
        XCTAssertEqual(parent1.subagents.count, 1)
        let runningChild = try XCTUnwrap(parent1.subagents.first)
        XCTAssertEqual(runningChild.title, "Anscombe")
        XCTAssertEqual(runningChild.agentRole, "explorer")
        XCTAssertEqual(runningChild.usedTokens, 31_000)
        XCTAssertTrue(runningChild.isRunning)
    }

    func testAntigravityMultiSessionAndRunningSubagent() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("AgyMulti-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let brain = root.appendingPathComponent("brain", isDirectory: true)
        let now = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-04T20:00:00Z"))
        let formatter = ISO8601DateFormatter()

        let p1Logs = brain.appendingPathComponent("conv-parent-1/.system_generated/logs", isDirectory: true)
        let p2Logs = brain.appendingPathComponent("conv-parent-2/.system_generated/logs", isDirectory: true)
        let childRunLogs = brain.appendingPathComponent("conv-child-run/.system_generated/logs", isDirectory: true)
        let childDoneLogs = brain.appendingPathComponent("conv-child-done/.system_generated/logs", isDirectory: true)
        for dir in [p1Logs, p2Logs, childRunLogs, childDoneLogs] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let ts1 = formatter.string(from: now.addingTimeInterval(-120))
        let ts2 = formatter.string(from: now.addingTimeInterval(-300))
        let tsSub = formatter.string(from: now.addingTimeInterval(-45))

        try Data("""
        {"step_index":0,"type":"USER_INPUT","content":"<USER_REQUEST>Feature A</USER_REQUEST>"}
        {"step_index":1,"type":"PLANNER_RESPONSE","model":"gemini-4-neon-xhigh","input_tokens":5000,"cache_read_tokens":195000,"status":"DONE","created_at":"\(ts1)"}
        """.utf8).write(to: p1Logs.appendingPathComponent("transcript.jsonl"))

        try Data("""
        {"step_index":0,"type":"USER_INPUT","content":"<USER_REQUEST>Feature B</USER_REQUEST>"}
        {"step_index":1,"type":"PLANNER_RESPONSE","model":"gemini-4-neon-xhigh","input_tokens":4000,"cache_read_tokens":86000,"status":"DONE","created_at":"\(ts2)"}
        """.utf8).write(to: p2Logs.appendingPathComponent("transcript.jsonl"))

        try Data("""
        {"step_index":0,"type":"USER_INPUT","parent_conversation_id":"conv-parent-1","subagent_role":"Codebase Researcher","content":"Audit parser"}
        {"step_index":1,"type":"PLANNER_RESPONSE","model":"gemini-4-neon-xhigh","input_tokens":1000,"cache_read_tokens":24000,"status":"RUNNING","created_at":"\(tsSub)"}
        """.utf8).write(to: childRunLogs.appendingPathComponent("transcript.jsonl"))

        try Data("""
        {"step_index":0,"type":"USER_INPUT","parent_conversation_id":"conv-parent-1","subagent_role":"Done Agent","content":"Finished check"}
        {"step_index":1,"type":"PLANNER_RESPONSE","model":"gemini-4-neon-xhigh","input_tokens":1000,"cache_read_tokens":15000,"status":"DONE","created_at":"\(tsSub)"}
        """.utf8).write(to: childDoneLogs.appendingPathComponent("transcript.jsonl"))

        let scanner = LocalSessionContextScanner(
            antigravityBrainDirectory: brain,
            codexSessionsDirectory: root.appendingPathComponent("empty-codex/sessions", isDirectory: true),
            claudeProjectsDirectory: root.appendingPathComponent("empty-claude/projects", isDirectory: true)
        )

        let agySessions = scanner.scanActiveSessions(now: now).filter { $0.providerID == .antigravity }
        XCTAssertEqual(agySessions.count, 2)
        XCTAssertEqual(agySessions.map(\.title), ["Feature A", "Feature B"])

        let p1 = try XCTUnwrap(agySessions.first { $0.sessionID == "conv-parent-1" })
        XCTAssertEqual(p1.subagents.count, 1)
        XCTAssertEqual(p1.subagents[0].agentRole, "Codebase Researcher")
        XCTAssertEqual(p1.subagents[0].usedTokens, 25_000)
        XCTAssertTrue(p1.subagents[0].isRunning)
    }

    func testCopilotLiveSessionsAndSubagentLifecycle() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("CopilotLive-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let stateDir = root.appendingPathComponent("session-state", isDirectory: true)
        let activeDir = stateDir.appendingPathComponent("sess-active", isDirectory: true)
        let endedDir = stateDir.appendingPathComponent("sess-ended", isDirectory: true)
        let staleDir = stateDir.appendingPathComponent("sess-stale", isDirectory: true)
        for dir in [activeDir, endedDir, staleDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let now = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-04T20:00:00Z"))
        let formatter = ISO8601DateFormatter()
        let recentTS = formatter.string(from: now.addingTimeInterval(-120))
        let subDoneTS = formatter.string(from: now.addingTimeInterval(-90))
        let subRunTS = formatter.string(from: now.addingTimeInterval(-30))
        let staleTS = formatter.string(from: now.addingTimeInterval(-45 * 60))

        try Data("cwd: /Users/developer/sample-mobile\nsummary: Onboarding Refactor\n".utf8)
            .write(to: activeDir.appendingPathComponent("workspace.yaml"))
        try Data("""
        {"type":"session.start","timestamp":"\(recentTS)","data":{"context":{"cwd":"/Users/developer/sample-mobile"}}}
        {"type":"session.model_change","timestamp":"\(recentTS)","data":{"newModel":"claude-opus-4.6"}}
        {"type":"session.compaction_start","timestamp":"\(recentTS)","data":{"systemTokens":50000,"conversationTokens":30000,"toolDefinitionsTokens":15000}}
        {"type":"subagent.started","timestamp":"\(subDoneTS)","data":{"toolCallId":"call_done","agentName":"explore","agentDisplayName":"Explore Agent"}}
        {"type":"subagent.completed","timestamp":"\(subDoneTS)","data":{"toolCallId":"call_done","agentName":"explore"}}
        {"type":"subagent.started","timestamp":"\(subRunTS)","data":{"toolCallId":"call_run","agentName":"task","agentDisplayName":"Task Agent","agentDescription":"Run swift test suite"}}
        """.utf8).write(to: activeDir.appendingPathComponent("events.jsonl"))

        try Data("""
        {"type":"session.start","timestamp":"\(recentTS)","data":{"context":{"cwd":"/Users/developer/sample-mobile"}}}
        {"type":"session.shutdown","timestamp":"\(recentTS)","data":{"currentModel":"claude-opus-4.6","currentTokens":90000}}
        """.utf8).write(to: endedDir.appendingPathComponent("events.jsonl"))

        try Data("""
        {"type":"session.start","timestamp":"\(staleTS)","data":{"context":{"cwd":"/Users/developer/OldRepo"}}}
        {"type":"session.model_change","timestamp":"\(staleTS)","data":{"newModel":"gpt-5.4"}}
        """.utf8).write(to: staleDir.appendingPathComponent("events.jsonl"))

        let scanner = LocalSessionContextScanner(
            antigravityBrainDirectory: root.appendingPathComponent("empty-agy", isDirectory: true),
            codexSessionsDirectory: root.appendingPathComponent("empty-codex/sessions", isDirectory: true),
            claudeProjectsDirectory: root.appendingPathComponent("empty-claude/projects", isDirectory: true),
            copilotSessionStateDirectory: stateDir
        )

        let copilotSessions = scanner.scanActiveSessions(now: now).filter { $0.providerID == .copilot }
        XCTAssertEqual(copilotSessions.count, 1)
        let active = try XCTUnwrap(copilotSessions.first)
        XCTAssertEqual(active.title, "Onboarding Refactor")
        XCTAssertEqual(active.modelName, "claude-opus-4.6")
        XCTAssertEqual(active.usedTokens, 95_000)
        XCTAssertEqual(active.contextWindowTokens, 1_000_000)
        XCTAssertTrue(active.hasContextMetrics)
        XCTAssertTrue(active.isLive)
        XCTAssertEqual(active.subagents.count, 1)
        XCTAssertEqual(active.subagents[0].title, "Task Agent")
        XCTAssertEqual(active.subagents[0].agentRole, "task")
        XCTAssertFalse(active.subagents[0].hasContextMetrics)
        XCTAssertTrue(active.subagents[0].isRunning)
    }

    func testOpenCodeSQLiteLiveSessionAndRunningChildSubagent() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("OpenCodeSQLite-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let dbURL = root.appendingPathComponent("opencode.db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }

        let now = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-04T20:00:00Z"))
        let parentUpdatedMs = Int64(now.addingTimeInterval(-120).timeIntervalSince1970 * 1000)
        let childUpdatedMs = Int64(now.addingTimeInterval(-45).timeIntervalSince1970 * 1000)
        let staleUpdatedMs = Int64(now.addingTimeInterval(-60 * 60).timeIntervalSince1970 * 1000)

        let schemaAndSeeds = """
        CREATE TABLE session (
            id TEXT PRIMARY KEY,
            parent_id TEXT,
            title TEXT,
            directory TEXT,
            time_updated INTEGER,
            time_archived INTEGER
        );
        CREATE TABLE message (
            id TEXT PRIMARY KEY,
            session_id TEXT,
            time_updated INTEGER,
            data TEXT
        );
        INSERT INTO session VALUES ('ses_parent', NULL, 'Fix iOS Layout', '/Users/developer/sample-mobile', \(parentUpdatedMs), NULL);
        INSERT INTO session VALUES ('ses_child_run', 'ses_parent', 'Inspect UI tree', '/Users/developer/sample-mobile', \(childUpdatedMs), NULL);
        INSERT INTO session VALUES ('ses_child_done', 'ses_parent', 'Old helper', '/Users/developer/sample-mobile', \(childUpdatedMs), NULL);
        INSERT INTO session VALUES ('ses_archived', NULL, 'Archived work', '/Users/developer/sample-mobile', \(parentUpdatedMs), \(parentUpdatedMs));
        INSERT INTO session VALUES ('ses_stale', NULL, 'Stale work', '/Users/developer/sample-mobile', \(staleUpdatedMs), NULL);

        INSERT INTO message VALUES ('m1', 'ses_parent', \(parentUpdatedMs), '{"role":"assistant","modelID":"glm-5.1","finish":"stop","tokens":{"total":28581,"input":780,"cache":{"read":27776,"write":0}}}');
        INSERT INTO message VALUES ('m2', 'ses_child_run', \(childUpdatedMs), '{"role":"assistant","modelID":"glm-5.1","finish":"tool-calls","tokens":{"total":12500,"input":500,"cache":{"read":12000,"write":0}}}');
        INSERT INTO message VALUES ('m3', 'ses_child_done', \(childUpdatedMs), '{"role":"assistant","modelID":"glm-5.1","finish":"stop","tokens":{"total":9000,"input":300,"cache":{"read":8700,"write":0}}}');
        """
        XCTAssertEqual(sqlite3_exec(db, schemaAndSeeds, nil, nil, nil), SQLITE_OK)

        let scanner = LocalSessionContextScanner(
            antigravityBrainDirectory: root.appendingPathComponent("empty-agy", isDirectory: true),
            codexSessionsDirectory: root.appendingPathComponent("empty-codex/sessions", isDirectory: true),
            claudeProjectsDirectory: root.appendingPathComponent("empty-claude/projects", isDirectory: true),
            openCodeDatabaseURL: dbURL
        )

        let sessions = scanner.scanActiveSessions(now: now).filter { $0.providerID == ProviderID("opencode") }
        XCTAssertEqual(sessions.count, 1)
        let parent = try XCTUnwrap(sessions.first)
        XCTAssertEqual(parent.title, "Fix iOS Layout")
        XCTAssertEqual(parent.modelName, "glm-5.1")
        XCTAssertEqual(parent.usedTokens, 28_556)
        XCTAssertTrue(parent.isLive)
        XCTAssertEqual(parent.subagents.count, 1)
        XCTAssertEqual(parent.subagents[0].sessionID, "ses_child_run")
        XCTAssertEqual(parent.subagents[0].title, "Inspect UI tree")
        XCTAssertEqual(parent.subagents[0].usedTokens, 12_500)
        XCTAssertTrue(parent.subagents[0].isRunning)
    }

    func testGeminiCLILiveSessionWithoutDoubleCountingCachedTokens() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("GeminiCLILive-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let chatsDir = root.appendingPathComponent("proj-hash/chats", isDirectory: true)
        try fm.createDirectory(at: chatsDir, withIntermediateDirectories: true)

        let now = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-04T20:00:00Z"))
        let formatter = ISO8601DateFormatter()
        let liveTS = formatter.string(from: now.addingTimeInterval(-180))
        let staleTS = formatter.string(from: now.addingTimeInterval(-50 * 60))

        try Data("""
        {
          "sessionId": "gem-live-1",
          "lastUpdated": "\(liveTS)",
          "messages": [
            {"id": "1", "type": "user", "content": "Refactor database layer", "timestamp": "\(liveTS)"},
            {"id": "2", "type": "gemini", "model": "gemini-2.5-pro", "content": "Done", "timestamp": "\(liveTS)", "tokens": {"input": 120000, "cached": 80000, "output": 500, "total": 120500}}
          ]
        }
        """.utf8).write(to: chatsDir.appendingPathComponent("session-live.json"))

        try Data("""
        {
          "sessionId": "gem-stale-1",
          "lastUpdated": "\(staleTS)",
          "messages": [
            {"id": "1", "type": "user", "content": "Old question", "timestamp": "\(staleTS)"},
            {"id": "2", "type": "gemini", "model": "gemini-2.5-pro", "content": "Old answer", "timestamp": "\(staleTS)", "tokens": {"input": 45000, "cached": 10000, "output": 200}}
          ]
        }
        """.utf8).write(to: chatsDir.appendingPathComponent("session-stale.json"))

        let scanner = LocalSessionContextScanner(
            antigravityBrainDirectory: root.appendingPathComponent("empty-agy", isDirectory: true),
            codexSessionsDirectory: root.appendingPathComponent("empty-codex/sessions", isDirectory: true),
            claudeProjectsDirectory: root.appendingPathComponent("empty-claude/projects", isDirectory: true),
            geminiTmpDirectory: root
        )

        let geminiSessions = scanner.scanActiveSessions(now: now).filter { $0.providerID == .gemini }
        XCTAssertEqual(geminiSessions.count, 1)
        let session = try XCTUnwrap(geminiSessions.first)
        XCTAssertEqual(session.sessionID, "gem-live-1")
        XCTAssertEqual(session.title, "Refactor database layer")
        XCTAssertEqual(session.modelName, "gemini-2.5-pro")
        XCTAssertEqual(session.usedTokens, 120_000)
        XCTAssertEqual(session.contextWindowTokens, 1_000_000)
        XCTAssertEqual(session.compactThresholdTokens, 800_000)
        XCTAssertTrue(session.isLive)
    }

    func testScanCacheHitAndInvalidationOnTranscriptUpdate() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("SessionCache-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let agyLogs = root.appendingPathComponent("agy/agy-sess/.system_generated/logs", isDirectory: true)
        let claudeProj = root.appendingPathComponent("claude/projects/repo-proj", isDirectory: true)
        try fm.createDirectory(at: agyLogs, withIntermediateDirectories: true)
        try fm.createDirectory(at: claudeProj, withIntermediateDirectories: true)

        let now = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-04T20:00:00Z"))
        let agyURL = agyLogs.appendingPathComponent("transcript.jsonl")
        let claudeURL = claudeProj.appendingPathComponent("sess-cache-1.jsonl")

        let agyLine1 = """
        {"type":"USER_INPUT","content":"Initial prompt","created_at":"2026-12-04T19:55:00Z"}
        {"type":"PLANNER_RESPONSE","model":"claude-sonnet-4-5","status":"DONE","input_tokens":18000,"cache_read_tokens":4000,"created_at":"2026-12-04T19:56:00Z"}
        """
        let claudeLine1 = """
        {"type":"assistant","cwd":"/tmp/demo-proj","timestamp":"2026-12-04T19:56:00Z","message":{"model":"claude-sonnet-4-5","usage":{"input_tokens":10000,"cache_read_input_tokens":2500}}}
        """
        try Data(agyLine1.utf8).write(to: agyURL)
        try Data(claudeLine1.utf8).write(to: claudeURL)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-120)], ofItemAtPath: agyURL.path)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-120)], ofItemAtPath: claudeURL.path)

        let scanner = LocalSessionContextScanner(
            antigravityBrainDirectory: root.appendingPathComponent("agy", isDirectory: true),
            codexSessionsDirectory: root.appendingPathComponent("empty-codex/sessions", isDirectory: true),
            claudeProjectsDirectory: root.appendingPathComponent("claude/projects", isDirectory: true)
        )

        let firstScan = scanner.scanActiveSessions(now: now)
        XCTAssertEqual(firstScan.first(where: { $0.providerID == .antigravity })?.usedTokens, 22_000)
        XCTAssertEqual(firstScan.first(where: { $0.providerID == .claude })?.usedTokens, 12_500)

        // Second scan with identical files must return cached metrics seamlessly.
        let cachedScan = scanner.scanActiveSessions(now: now)
        XCTAssertEqual(cachedScan.first(where: { $0.providerID == .antigravity })?.usedTokens, 22_000)
        XCTAssertEqual(cachedScan.first(where: { $0.providerID == .claude })?.usedTokens, 12_500)

        // Appending new turns must invalidate both caches and reflect updated token totals.
        let agyUpdated = agyLine1 + "\n" + """
        {"type":"PLANNER_RESPONSE","model":"claude-sonnet-4-5","status":"DONE","input_tokens":50000,"cache_read_tokens":17000,"created_at":"2026-12-04T19:59:00Z"}
        """
        let claudeUpdated = claudeLine1 + "\n" + """
        {"type":"assistant","cwd":"/tmp/demo-proj","timestamp":"2026-12-04T19:59:00Z","message":{"model":"claude-sonnet-4-5","usage":{"input_tokens":35000,"cache_read_input_tokens":10000}}}
        """
        try Data(agyUpdated.utf8).write(to: agyURL)
        try Data(claudeUpdated.utf8).write(to: claudeURL)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-30)], ofItemAtPath: agyURL.path)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-30)], ofItemAtPath: claudeURL.path)

        let invalidatedScan = scanner.scanActiveSessions(now: now)
        XCTAssertEqual(invalidatedScan.first(where: { $0.providerID == .antigravity })?.usedTokens, 67_000)
        XCTAssertEqual(invalidatedScan.first(where: { $0.providerID == .claude })?.usedTokens, 45_000)
    }
}
