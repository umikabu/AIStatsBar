import XCTest
@testable import AIStatsBarCore

final class QuotaPoolGroupingTests: XCTestCase {
    func testFullAntigravitySplitsIntoGeminiAndThirdPartyPools() {
        let snapshot = ProviderQuotaSnapshot(
            providerID: .antigravity,
            planName: "Google AI Pro",
            source: "agy-cli",
            rateWindows: [
                RateWindow(id: "gemini-5h", title: "Gemini 5-hour", usedPercent: 20, windowMinutes: 300),
                RateWindow(id: "gemini-weekly", title: "Gemini Weekly", usedPercent: 5, windowMinutes: 10080),
                RateWindow(id: "3p-5h", title: "Claude/GPT 5-hour", usedPercent: 0, windowMinutes: 300),
                RateWindow(id: "3p-weekly", title: "Claude/GPT Weekly", usedPercent: 10, windowMinutes: 10080)
            ],
            details: [
                QuotaDetailRow(id: "g", label: "Gemini Models", value: "Gemini 4 Neon, Gemini 4 Carbon"),
                QuotaDetailRow(id: "3p", label: "Claude and GPT models", value: "Claude Opus 5.5, Claude Sonnet 5.5")
            ],
            status: .ok
        )

        let groups = snapshot.poolGroups
        XCTAssertEqual(groups.count, 2)

        XCTAssertEqual(groups[0].id, "gemini")
        XCTAssertEqual(groups[0].title, "Gemini")
        XCTAssertNil(groups[0].subtitle)
        XCTAssertEqual(groups[0].iconHint, .gemini)
        XCTAssertEqual(groups[0].shortTermWindow?.id, "gemini-5h")
        XCTAssertEqual(groups[0].longTermWindow?.id, "gemini-weekly")
        XCTAssertTrue(groups[0].extraWindows.isEmpty)

        XCTAssertEqual(groups[1].id, "3p")
        XCTAssertEqual(groups[1].title, "Claude & GPT")
        XCTAssertNil(groups[1].subtitle)
        XCTAssertEqual(groups[1].iconHint, .claude)
        XCTAssertEqual(groups[1].shortTermWindow?.id, "3p-5h")
        XCTAssertEqual(groups[1].longTermWindow?.id, "3p-weekly")
        XCTAssertTrue(groups[1].extraWindows.isEmpty)
        XCTAssertEqual(snapshot.details.count, 2)

        XCTAssertEqual(snapshot.primaryShortTermRemainingPercent ?? -1, 80, accuracy: 0.001)
        XCTAssertEqual(snapshot.primaryLongTermRemainingPercent ?? -1, 90, accuracy: 0.001)
    }

    func testPartialAntigravityOAuthGroupsUnderClaudeAndGPT() {
        let snapshot = ProviderQuotaSnapshot(
            providerID: .antigravity,
            source: "oauth",
            rateWindows: [
                RateWindow(id: "antigravity-quota-summary-3p-5h", title: "Claude/GPT 5-hour", usedPercent: 15, windowMinutes: 300),
                RateWindow(id: "antigravity-quota-summary-3p-weekly", title: "Claude/GPT weekly", usedPercent: 25, windowMinutes: 10080)
            ],
            status: .partial("Gemini pool unavailable via OAuth")
        )

        let groups = snapshot.poolGroups
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].id, "3p")
        XCTAssertEqual(groups[0].title, "Claude & GPT")
        XCTAssertEqual(groups[0].iconHint, .claude)
        XCTAssertEqual(groups[0].shortTermWindow?.remainingPercent ?? -1, 85, accuracy: 0.001)
        XCTAssertEqual(groups[0].longTermWindow?.remainingPercent ?? -1, 75, accuracy: 0.001)
    }

    func testClaudeAndCodexPairSessionAndWeekly() {
        let claude = ProviderQuotaSnapshot(
            providerID: .claude,
            source: "web",
            rateWindows: [
                RateWindow(id: "claude-primary", title: "Session", usedPercent: 100, windowMinutes: 300),
                RateWindow(id: "claude-secondary", title: "Weekly", usedPercent: 14, windowMinutes: 10080)
            ],
            status: .ok
        )

        XCTAssertEqual(claude.poolGroups.count, 1)
        XCTAssertNil(claude.poolGroups[0].title)
        XCTAssertEqual(claude.poolGroups[0].shortTermWindow?.title, "Session")
        XCTAssertEqual(claude.poolGroups[0].longTermWindow?.title, "Weekly")
        XCTAssertEqual(claude.primaryShortTermRemainingPercent ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(claude.primaryLongTermRemainingPercent ?? -1, 86, accuracy: 0.001)

        let codex = ProviderQuotaSnapshot(
            providerID: .codex,
            source: "oauth",
            rateWindows: [
                RateWindow(id: "codex-primary", title: "Session", usedPercent: 12, windowMinutes: 300),
                RateWindow(id: "codex-secondary", title: "Weekly", usedPercent: 4, windowMinutes: 10080)
            ],
            status: .ok
        )

        XCTAssertEqual(codex.poolGroups.count, 1)
        XCTAssertEqual(codex.poolGroups[0].shortTermWindow?.remainingPercent ?? -1, 88, accuracy: 0.001)
        XCTAssertEqual(codex.poolGroups[0].longTermWindow?.remainingPercent ?? -1, 96, accuracy: 0.001)
    }

    func testZaiPairsFiveHourAndMonthlyMCP() {
        let zai = ProviderQuotaSnapshot(
            providerID: .zai,
            source: "api",
            rateWindows: [
                RateWindow(id: "zai-primary", title: "5-hour", usedPercent: 5, windowMinutes: 300),
                RateWindow(id: "zai-mcp", title: "MCP", usedPercent: 20, windowMinutes: 43200)
            ],
            status: .ok
        )

        let groups = zai.poolGroups
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].shortTermWindow?.title, "5-hour")
        XCTAssertEqual(groups[0].longTermWindow?.title, "MCP")
        XCTAssertEqual(zai.primaryShortTermRemainingPercent ?? -1, 95, accuracy: 0.001)
        XCTAssertEqual(zai.primaryLongTermRemainingPercent ?? -1, 80, accuracy: 0.001)
    }
}
