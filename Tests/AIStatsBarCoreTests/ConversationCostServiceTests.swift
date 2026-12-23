import os
import XCTest
@testable import AIStatsBarCore

private final class MockConversationProcessRunner: ProcessRunning {
    private let resultProvider: @Sendable () throws -> ProcessOutput
    private let lock = OSAllocatedUnfairLock(initialState: [[String]]())

    init(resultProvider: @escaping @Sendable () throws -> ProcessOutput) {
        self.resultProvider = resultProvider
    }

    func run(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?,
        standardInput: Data?,
        timeout: TimeInterval
    ) async throws -> ProcessOutput {
        lock.withLock { $0.append(arguments) }
        return try resultProvider()
    }

    var recordedArguments: [[String]] {
        lock.withLock { $0 }
    }
}

final class ConversationCostServiceTests: XCTestCase {
    func testPoolCostSummaryForDefaultAndAntigravityPools() {
        let antigravityCost = ProviderCostSnapshot(
            providerID: .antigravity,
            todayCostUSD: 30.05,
            todayTokens: 69_849_976,
            last30DaysCostUSD: 32.92,
            last30DaysTokens: 75_400_000,
            daily: [
                DailyCostEntry(
                    date: "2026-12-02",
                    totalTokens: 2_500_000,
                    totalCostUSD: 1.50,
                    modelBreakdowns: [
                        ModelCostBreakdown(modelName: "gemini-4-neon", totalTokens: 2_000_000, costUSD: 1.20),
                        ModelCostBreakdown(modelName: "gemini-4-hydrogen", totalTokens: 500_000, costUSD: 0.30)
                    ]
                ),
                DailyCostEntry(
                    date: "2026-12-03",
                    totalTokens: 72_900_000,
                    totalCostUSD: 31.42,
                    modelBreakdowns: [
                        ModelCostBreakdown(modelName: "gemini-4-neon", totalTokens: 29_100_000, costUSD: 16.71),
                        ModelCostBreakdown(modelName: "gemini-4-hydrogen", totalTokens: 43_800_000, costUSD: 14.71)
                    ]
                )
            ]
        )

        let geminiSummary = antigravityCost.poolCostSummary(for: "gemini", todayDateString: "2026-12-03")
        XCTAssertNotNil(geminiSummary)
        XCTAssertEqual(geminiSummary?.todayCostUSD ?? -1, 31.42, accuracy: 0.001)
        XCTAssertEqual(geminiSummary?.totalCostUSD ?? -1, 32.92, accuracy: 0.001)
        XCTAssertEqual(geminiSummary?.totalTokens, 75_400_000)
        XCTAssertEqual(geminiSummary?.averageDailyCostUSD ?? -1, 16.46, accuracy: 0.001)

        // Unused 3p pool still returns a clean $0 summary.
        let thirdPartySummary = antigravityCost.poolCostSummary(for: "3p", todayDateString: "2026-12-03")
        XCTAssertNotNil(thirdPartySummary)
        XCTAssertNil(thirdPartySummary?.todayCostUSD)
        XCTAssertEqual(thirdPartySummary?.totalCostUSD ?? -1, 0.0, accuracy: 0.001)
        XCTAssertEqual(thirdPartySummary?.totalTokens, 0)

        let claudeCost = ProviderCostSnapshot(
            providerID: .claude,
            todayCostUSD: 15.40,
            todayTokens: 51_000_000,
            last30DaysCostUSD: 330.38,
            last30DaysTokens: 802_796_443,
            daily: [
                DailyCostEntry(date: "2026-12-02", totalTokens: 300_000_000, totalCostUSD: 75.68),
                DailyCostEntry(date: "2026-12-03", totalTokens: 51_000_000, totalCostUSD: 15.40)
            ]
        )
        let defaultSummary = claudeCost.poolCostSummary(for: "default", todayDateString: "2026-12-03")
        XCTAssertEqual(defaultSummary?.todayCostUSD ?? -1, 15.40, accuracy: 0.001)
        XCTAssertEqual(defaultSummary?.totalCostUSD ?? -1, 330.38, accuracy: 0.001)
        XCTAssertEqual(defaultSummary?.averageDailyCostUSD ?? -1, 165.19, accuracy: 0.001)
    }

    func testParsesClaudeAndCodexSessionTextOutputs() throws {
        let claudeText = """
        Warning: Session grouping shows native Claude conversations only; Pi/OMP usage is omitted from this view. Use the default cost view for merged totals.
        Claude Cost (API-rate estimate)
        Partial estimate: 2 recorded requests had no price.
        Conversations (Last 30 days):
        Session 6cb0...8d5022b4: $10.13 · 47M tokens · 214 requests
        claude-sonnet-5-5 · Dec 3, 10:28
        Session fba1...672060ce: $80.86 · 309M tokens · 573 requests
        claude-opus-5-5 +1 model · Dec 3, 08:46
        Session db03...2d922467: — · 28K tokens · 1 requests
        glm-5.3 · Nov 8, 23:33
        Estimated from local Claude logs at API rates; token totals include cache read/write tokens and may differ from Claude Code /status.
        """

        let refDate = ISO8601DateFormatter().date(from: "2026-12-03T12:00:00Z")!
        let claudeConversations = CodexBarSessionTextParser.parse(
            text: claudeText,
            providerID: .claude,
            referenceDate: refDate
        )
        XCTAssertEqual(claudeConversations.count, 3)

        XCTAssertEqual(claudeConversations[0].title, "Session 6cb0...8d5022b4")
        XCTAssertEqual(claudeConversations[0].totalCostUSD ?? -1, 10.13, accuracy: 0.001)
        XCTAssertEqual(claudeConversations[0].totalTokens, 47_000_000)
        XCTAssertEqual(claudeConversations[0].requestCount, 214)
        XCTAssertEqual(claudeConversations[0].primaryModel, "claude-sonnet-5-5")
        XCTAssertEqual(claudeConversations[0].additionalModelCount, 0)
        XCTAssertEqual(claudeConversations[0].modelBreakdowns.count, 1)
        XCTAssertEqual(claudeConversations[0].modelBreakdowns[0].modelName, "claude-sonnet-5-5")
        XCTAssertEqual(claudeConversations[0].modelBreakdowns[0].totalTokens, 47_000_000)
        XCTAssertEqual(claudeConversations[0].modelBreakdowns[0].costUSD ?? -1, 10.13, accuracy: 0.001)
        XCTAssertEqual(claudeConversations[0].timestampLabel, "Dec 3, 10:28")
        XCTAssertNotNil(claudeConversations[0].updatedAt)

        XCTAssertEqual(claudeConversations[1].primaryModel, "claude-opus-5-5")
        XCTAssertEqual(claudeConversations[1].additionalModelCount, 1)
        XCTAssertTrue(claudeConversations[1].modelBreakdowns.isEmpty)
        XCTAssertTrue(claudeConversations[1].matchesModel("claude-opus-5-5"))

        XCTAssertNil(claudeConversations[2].totalCostUSD)
        XCTAssertEqual(claudeConversations[2].totalTokens, 28_000)
        XCTAssertEqual(claudeConversations[2].primaryModel, "glm-5.3")

        let codexText = """
        Codex API-equivalent estimate (not billed)
        Conversations (Last 30 days):
        Session 01a2...9c249261: $0.39 · 1.3M tokens
        gpt-6.2-sol · Dec 3, 02:20
        Not a subscription bill or plan value · local usage × public API prices
        """
        let codexConversations = CodexBarSessionTextParser.parse(
            text: codexText,
            providerID: .codex,
            referenceDate: refDate
        )
        XCTAssertEqual(codexConversations.count, 1)
        XCTAssertEqual(codexConversations[0].totalCostUSD ?? -1, 0.39, accuracy: 0.001)
        XCTAssertEqual(codexConversations[0].totalTokens, 1_300_000)
        XCTAssertNil(codexConversations[0].requestCount)
        XCTAssertEqual(codexConversations[0].primaryModel, "gpt-6.2-sol")
    }

    func testNormalizesEffortModelNamesAndScansAntigravityTranscripts() async throws {
        XCTAssertEqual(ConversationCostService.normalizeModelName("gemini-4-neon-xhigh"), "gemini-4-neon")
        XCTAssertEqual(ConversationCostService.normalizeModelName("gemini-4-hydrogen-high"), "gemini-4-hydrogen")
        XCTAssertEqual(ConversationCostService.normalizeModelName("claude-opus-5-5"), "claude-opus-5-5")

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ConversationCostTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let sessionDir = tempRoot
            .appendingPathComponent("69867d7d-0b47-41ba-8361-c4d21a60214b", isDirectory: true)
            .appendingPathComponent(".system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)

        let transcript = """
        {"type":"USER_INPUT","content":"<USER_REQUEST>\\nBuild hover cost breakdown\\n</USER_REQUEST>","created_at":"2026-12-03T07:06:46Z"}
        {"type":"PLANNER_RESPONSE","model":"gemini-4-neon-xhigh","input_tokens":500000,"cache_read_tokens":500000,"output_tokens":0,"created_at":"2026-12-03T07:07:00Z"}
        {"type":"PLANNER_RESPONSE","model":"gemini-4-hydrogen-medium","input_tokens":1000000,"cache_read_tokens":1000000,"output_tokens":0,"created_at":"2026-12-03T07:08:00Z"}
        """
        let transcriptURL = sessionDir.appendingPathComponent("transcript.jsonl", isDirectory: false)
        try Data(transcript.utf8).write(to: transcriptURL)

        let costSnapshot = ProviderCostSnapshot(
            providerID: .antigravity,
            daily: [
                DailyCostEntry(
                    date: "2026-12-03",
                    totalTokens: 2_000_000,
                    totalCostUSD: 1.50,
                    modelBreakdowns: [
                        // $1.00 per 1M tokens
                        ModelCostBreakdown(modelName: "gemini-4-neon", totalTokens: 1_000_000, costUSD: 1.00),
                        // $0.50 per 1M tokens
                        ModelCostBreakdown(modelName: "gemini-4-hydrogen", totalTokens: 1_000_000, costUSD: 0.50)
                    ]
                )
            ]
        )

        let service = ConversationCostService(antigravityBrainDirectory: tempRoot)
        let conversations = await service.fetchConversations(for: .antigravity, costSnapshot: costSnapshot)

        XCTAssertEqual(conversations.count, 1)
        let item = conversations[0]
        XCTAssertEqual(item.title, "Build hover cost breakdown")
        XCTAssertEqual(item.primaryModel, "gemini-4-hydrogen")
        XCTAssertEqual(item.modelsUsed, ["gemini-4-hydrogen", "gemini-4-neon"])
        XCTAssertEqual(item.additionalModelCount, 1)
        XCTAssertEqual(item.totalTokens, 3_000_000)
        XCTAssertEqual(item.requestCount, 2)
        // 1M * $1.00 + 2M * $0.50 = $2.00
        XCTAssertEqual(item.totalCostUSD ?? -1, 2.00, accuracy: 0.001)
        XCTAssertEqual(item.modelBreakdowns.count, 2)
        XCTAssertEqual(item.modelBreakdowns[0].modelName, "gemini-4-hydrogen")
        XCTAssertEqual(item.modelBreakdowns[0].totalTokens, 2_000_000)
        XCTAssertEqual(item.modelBreakdowns[0].costUSD ?? -1, 1.00, accuracy: 0.001)
        XCTAssertEqual(item.modelBreakdowns[1].modelName, "gemini-4-neon")
        XCTAssertEqual(item.modelBreakdowns[1].totalTokens, 1_000_000)
        XCTAssertEqual(item.modelBreakdowns[1].costUSD ?? -1, 1.00, accuracy: 0.001)
    }

    func testCodexSessionIndexEnrichesThreadTitleViaMockRunner() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodexEnrichTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        let indexURL = tempRoot.appendingPathComponent("session_index.jsonl")
        let indexContent = """
        {"id":"01a23903-abe4-7730-8252-61419c249261","thread_name":"Find an available app name","updated_at":"2026-12-02T23:08:57Z"}
        """
        try Data(indexContent.utf8).write(to: indexURL)

        let codexOutput = """
        Session 01a2...9c249261: $0.39 · 1.3M tokens
        gpt-6.2-sol · Dec 3, 02:20
        """
        let runner = MockConversationProcessRunner {
            ProcessOutput(stdout: Data(codexOutput.utf8), stderr: Data(), exitCode: 0)
        }
        let service = ConversationCostService(
            executablePath: "/mock/codexbar",
            runner: runner,
            codexSessionIndexURL: indexURL
        )

        let conversations = await service.fetchConversations(for: .codex, costSnapshot: nil)
        XCTAssertEqual(
            runner.recordedArguments,
            [["cost", "--provider", "codex", "--group-by", "session", "--format", "text", "--no-color"]]
        )
        XCTAssertEqual(conversations.count, 1)
        XCTAssertEqual(conversations[0].title, "Find an available app name")
        XCTAssertEqual(conversations[0].subtitle, "Session 01a2...9c249261")
        XCTAssertEqual(conversations[0].primaryModel, "gpt-6.2-sol")
    }
}
