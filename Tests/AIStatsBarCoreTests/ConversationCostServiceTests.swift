import XCTest
@testable import AIStatsBarCore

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
}
