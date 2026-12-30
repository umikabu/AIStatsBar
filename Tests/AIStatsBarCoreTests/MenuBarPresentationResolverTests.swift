import XCTest
@testable import AIStatsBarCore

final class MenuBarPresentationResolverTests: XCTestCase {
    func testLastClickedWithHiddenPercentagesPreservesProviderAndRingWithoutLabel() {
        let antigravity = makeDualWindowSnapshot(
            providerID: .antigravity,
            shortTermRemaining: 75,
            longTermRemaining: 90
        )
        let codex = makeDualWindowSnapshot(
            providerID: .codex,
            shortTermRemaining: 5,
            longTermRemaining: 20
        )

        let result = MenuBarPresentationResolver.resolve(
            snapshots: [codex, antigravity],
            sourceMode: .lastClicked,
            lastSelectedProviderID: .antigravity,
            pinnedProviderID: .codex,
            percentStyle: .hidden
        )

        XCTAssertEqual(result.providerID, .antigravity)
        XCTAssertEqual(result.outerWeeklyRemainingPercent, 90)
        XCTAssertEqual(result.innerShortTermRemainingPercent, 75)
        XCTAssertEqual(result.lowestRemainingPercent, 75)
        XCTAssertNil(result.labelText)
    }

    func testLastClickedWithDual5hWeeklyFormatsTargetProviderWindows() {
        let antigravity = makeDualWindowSnapshot(
            providerID: .antigravity,
            shortTermRemaining: 0,
            longTermRemaining: 79
        )
        let claude = makeDualWindowSnapshot(
            providerID: .claude,
            shortTermRemaining: 60,
            longTermRemaining: 50
        )

        let result = MenuBarPresentationResolver.resolve(
            snapshots: [claude, antigravity],
            sourceMode: .lastClicked,
            lastSelectedProviderID: .antigravity,
            pinnedProviderID: .claude,
            percentStyle: .dual5hWeekly
        )

        XCTAssertEqual(result.providerID, .antigravity)
        XCTAssertEqual(result.outerWeeklyRemainingPercent, 79)
        XCTAssertEqual(result.innerShortTermRemainingPercent, 0)
        XCTAssertEqual(result.lowestRemainingPercent, 0)
        XCTAssertEqual(result.labelText, "0%/79%")
    }

    func testPinnedProviderWithSingleLowestOverridesLastClickedSelection() {
        let antigravity = makeDualWindowSnapshot(
            providerID: .antigravity,
            shortTermRemaining: 90,
            longTermRemaining: 95
        )
        let claude = makeDualWindowSnapshot(
            providerID: .claude,
            shortTermRemaining: 58,
            longTermRemaining: 70
        )

        let result = MenuBarPresentationResolver.resolve(
            snapshots: [antigravity, claude],
            sourceMode: .pinnedProvider,
            lastSelectedProviderID: .antigravity,
            pinnedProviderID: .claude,
            percentStyle: .singleLowest
        )

        XCTAssertEqual(result.providerID, .claude)
        XCTAssertEqual(result.outerWeeklyRemainingPercent, 70)
        XCTAssertEqual(result.innerShortTermRemainingPercent, 58)
        XCTAssertEqual(result.lowestRemainingPercent, 58)
        XCTAssertEqual(result.labelText, "58%")
    }

    func testLowestAcrossAllWithDual5hWeeklyAggregatesHealthyMinimums() {
        let claude = makeDualWindowSnapshot(
            providerID: .claude,
            shortTermRemaining: 20,
            longTermRemaining: 80
        )
        let codex = makeDualWindowSnapshot(
            providerID: .codex,
            shortTermRemaining: 90,
            longTermRemaining: 40
        )

        let result = MenuBarPresentationResolver.resolve(
            snapshots: [claude, codex],
            sourceMode: .lowestAcrossAll,
            lastSelectedProviderID: .claude,
            pinnedProviderID: .codex,
            percentStyle: .dual5hWeekly
        )

        XCTAssertNil(result.providerID)
        XCTAssertEqual(result.innerShortTermRemainingPercent, 20)
        XCTAssertEqual(result.outerWeeklyRemainingPercent, 40)
        XCTAssertEqual(result.lowestRemainingPercent, 20)
        XCTAssertEqual(result.labelText, "20%/40%")
    }

    func testMissingOrErroredProviderFallback() {
        let healthyClaude = makeDualWindowSnapshot(
            providerID: .claude,
            shortTermRemaining: 64,
            longTermRemaining: 82
        )
        let erroredAntigravity = ProviderQuotaSnapshot(
            providerID: .antigravity,
            source: "agy-cli",
            rateWindows: [
                RateWindow(id: "5h", title: "5-hour", usedPercent: 95, windowMinutes: 300),
                RateWindow(id: "w", title: "Weekly", usedPercent: 90, windowMinutes: 10080)
            ],
            status: .error("Quota fetch timed out")
        )

        // Missing target preserves chosen provider identity and clears metrics.
        let missingTarget = MenuBarPresentationResolver.resolve(
            snapshots: [healthyClaude],
            sourceMode: .lastClicked,
            lastSelectedProviderID: .gemini,
            pinnedProviderID: .claude,
            percentStyle: .dual5hWeekly
        )
        XCTAssertEqual(missingTarget.providerID, .gemini)
        XCTAssertNil(missingTarget.outerWeeklyRemainingPercent)
        XCTAssertNil(missingTarget.innerShortTermRemainingPercent)
        XCTAssertNil(missingTarget.lowestRemainingPercent)
        XCTAssertNil(missingTarget.labelText)

        // Errored target preserves chosen provider identity and clears stale/errored metrics.
        let erroredTarget = MenuBarPresentationResolver.resolve(
            snapshots: [healthyClaude, erroredAntigravity],
            sourceMode: .lastClicked,
            lastSelectedProviderID: .antigravity,
            pinnedProviderID: .claude,
            percentStyle: .dual5hWeekly
        )
        XCTAssertEqual(erroredTarget.providerID, .antigravity)
        XCTAssertNil(erroredTarget.outerWeeklyRemainingPercent)
        XCTAssertNil(erroredTarget.innerShortTermRemainingPercent)
        XCTAssertNil(erroredTarget.lowestRemainingPercent)
        XCTAssertNil(erroredTarget.labelText)

        // Aggregate ignores errored snapshots and uses remaining healthy snapshots.
        let aggregateSkippingError = MenuBarPresentationResolver.resolve(
            snapshots: [erroredAntigravity, healthyClaude],
            sourceMode: .lowestAcrossAll,
            lastSelectedProviderID: .antigravity,
            pinnedProviderID: .claude,
            percentStyle: .dual5hWeekly
        )
        XCTAssertNil(aggregateSkippingError.providerID)
        XCTAssertEqual(aggregateSkippingError.innerShortTermRemainingPercent, 64)
        XCTAssertEqual(aggregateSkippingError.outerWeeklyRemainingPercent, 82)
        XCTAssertEqual(aggregateSkippingError.labelText, "64%/82%")

        // Aggregate with no healthy snapshots clears all metrics.
        let allErrored = MenuBarPresentationResolver.resolve(
            snapshots: [erroredAntigravity],
            sourceMode: .lowestAcrossAll,
            lastSelectedProviderID: .antigravity,
            pinnedProviderID: .antigravity,
            percentStyle: .dual5hWeekly
        )
        XCTAssertNil(allErrored.providerID)
        XCTAssertNil(allErrored.outerWeeklyRemainingPercent)
        XCTAssertNil(allErrored.innerShortTermRemainingPercent)
        XCTAssertNil(allErrored.lowestRemainingPercent)
        XCTAssertNil(allErrored.labelText)
    }

    func testContextPercentageAppendingHiddenAndAggregateModes() {
        let antigravity = makeDualWindowSnapshot(
            providerID: .antigravity,
            shortTermRemaining: 0,
            longTermRemaining: 79
        )
        let claude = makeDualWindowSnapshot(
            providerID: .claude,
            shortTermRemaining: 60,
            longTermRemaining: 50
        )

        let olderAgySession = SessionContextSnapshot(
            providerID: .antigravity,
            sessionID: "agy-1",
            title: "AIStatsBar",
            usedTokens: 264_000,
            contextWindowTokens: 1_000_000,
            compactThresholdTokens: 470_000,
            isWindowEstimated: true,
            isCompactCalibrated: true,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let exact26Session = SessionContextSnapshot(
            providerID: .antigravity,
            sessionID: "agy-2",
            title: "AIStatsBar",
            usedTokens: 260_000,
            contextWindowTokens: 1_000_000,
            compactThresholdTokens: 470_000,
            isWindowEstimated: true,
            isCompactCalibrated: true,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )
        let newerClaudeSession = SessionContextSnapshot(
            providerID: .claude,
            sessionID: "claude-1",
            title: "sample-mobile",
            usedTokens: 100_000,
            contextWindowTokens: 200_000,
            compactThresholdTokens: 167_000,
            isWindowEstimated: true,
            isCompactCalibrated: false,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_500)
        )

        let dualWithCtx = MenuBarPresentationResolver.resolve(
            snapshots: [claude, antigravity],
            sourceMode: .lastClicked,
            lastSelectedProviderID: .antigravity,
            pinnedProviderID: .claude,
            percentStyle: .dual5hWeekly,
            activeSessions: [newerClaudeSession, olderAgySession],
            showContextPercent: true
        )
        XCTAssertEqual(dualWithCtx.labelText, "0%/79% · ctx 26.4%")
        XCTAssertEqual(dualWithCtx.contextPercent ?? -1, 26.4, accuracy: 0.01)

        let hiddenWithCtx = MenuBarPresentationResolver.resolve(
            snapshots: [claude, antigravity],
            sourceMode: .lastClicked,
            lastSelectedProviderID: .antigravity,
            pinnedProviderID: .claude,
            percentStyle: .hidden,
            activeSessions: [exact26Session],
            showContextPercent: true
        )
        XCTAssertEqual(hiddenWithCtx.providerID, .antigravity)
        XCTAssertEqual(hiddenWithCtx.labelText, "ctx 26%")

        let disabledCtx = MenuBarPresentationResolver.resolve(
            snapshots: [claude, antigravity],
            sourceMode: .lastClicked,
            lastSelectedProviderID: .antigravity,
            pinnedProviderID: .claude,
            percentStyle: .dual5hWeekly,
            activeSessions: [exact26Session],
            showContextPercent: false
        )
        XCTAssertEqual(disabledCtx.labelText, "0%/79%")

        let aggregateWithCtx = MenuBarPresentationResolver.resolve(
            snapshots: [claude, antigravity],
            sourceMode: .lowestAcrossAll,
            lastSelectedProviderID: .antigravity,
            pinnedProviderID: .claude,
            percentStyle: .dual5hWeekly,
            activeSessions: [olderAgySession, newerClaudeSession],
            showContextPercent: true
        )
        XCTAssertNil(aggregateWithCtx.providerID)
        XCTAssertEqual(aggregateWithCtx.labelText, "0%/50% · ctx 50%")
        XCTAssertEqual(aggregateWithCtx.contextPercent ?? -1, 50.0, accuracy: 0.01)
    }

    func testResetCountdownsFormattingAndMenuBarIntegration() throws {
        let now = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-03T12:00:00Z"))
        let reset3h42m = now.addingTimeInterval((3 * 60 + 42) * 60)
        let reset6d8h = now.addingTimeInterval((6 * 24 + 8) * 3600)
        let resetExact5d = now.addingTimeInterval(5 * 24 * 3600)
        let reset18m = now.addingTimeInterval(18 * 60)
        let reset30s = now.addingTimeInterval(30)

        XCTAssertEqual(QuotaFormatter.compactMenuBarCountdownText(until: reset3h42m, now: now), "3h42m")
        XCTAssertEqual(QuotaFormatter.compactMenuBarCountdownText(until: reset6d8h, now: now), "6d8h")
        XCTAssertEqual(QuotaFormatter.compactMenuBarCountdownText(until: resetExact5d, now: now), "5d")
        XCTAssertEqual(QuotaFormatter.compactMenuBarCountdownText(until: reset18m, now: now), "18m")
        XCTAssertEqual(QuotaFormatter.compactMenuBarCountdownText(until: reset30s, now: now), "<1m")
        XCTAssertEqual(QuotaFormatter.compactMenuBarCountdownText(until: now, now: now), "0m")

        XCTAssertEqual(
            QuotaFormatter.menuBarResetText(shortTermResetsAt: reset3h42m, longTermResetsAt: reset6d8h, now: now),
            "(3h42m - 6d8h)"
        )
        XCTAssertEqual(
            QuotaFormatter.menuBarResetText(shortTermResetsAt: reset3h42m, longTermResetsAt: nil, now: now),
            "(3h42m)"
        )
        XCTAssertEqual(
            QuotaFormatter.menuBarResetText(shortTermResetsAt: nil, longTermResetsAt: reset6d8h, now: now),
            "(6d8h)"
        )
        XCTAssertNil(QuotaFormatter.menuBarResetText(shortTermResetsAt: nil, longTermResetsAt: nil, now: now))

        let antigravity = makeDualWindowSnapshot(
            providerID: .antigravity,
            shortTermRemaining: 0,
            longTermRemaining: 79,
            shortTermResetsAt: reset3h42m,
            longTermResetsAt: reset6d8h
        )
        let session = SessionContextSnapshot(
            providerID: .antigravity,
            sessionID: "agy-reset",
            title: "AIStatsBar",
            usedTokens: 264_000,
            contextWindowTokens: 1_000_000,
            compactThresholdTokens: 470_000,
            isWindowEstimated: true,
            isCompactCalibrated: true,
            updatedAt: now
        )

        let dualWithResets = MenuBarPresentationResolver.resolve(
            snapshots: [antigravity],
            sourceMode: .lastClicked,
            lastSelectedProviderID: .antigravity,
            pinnedProviderID: .antigravity,
            percentStyle: .dual5hWeekly,
            activeSessions: [session],
            showContextPercent: false,
            showResetCountdowns: true,
            now: now
        )
        XCTAssertEqual(dualWithResets.labelText, "0%/79% (3h42m - 6d8h)")

        let dualWithResetsAndCtx = MenuBarPresentationResolver.resolve(
            snapshots: [antigravity],
            sourceMode: .lastClicked,
            lastSelectedProviderID: .antigravity,
            pinnedProviderID: .antigravity,
            percentStyle: .dual5hWeekly,
            activeSessions: [session],
            showContextPercent: true,
            showResetCountdowns: true,
            now: now
        )
        XCTAssertEqual(dualWithResetsAndCtx.labelText, "0%/79% (3h42m - 6d8h) · ctx 26.4%")

        let hiddenWithResets = MenuBarPresentationResolver.resolve(
            snapshots: [antigravity],
            sourceMode: .lastClicked,
            lastSelectedProviderID: .antigravity,
            pinnedProviderID: .antigravity,
            percentStyle: .hidden,
            activeSessions: [],
            showContextPercent: false,
            showResetCountdowns: true,
            now: now
        )
        XCTAssertEqual(hiddenWithResets.labelText, "(3h42m - 6d8h)")

        let claude = makeDualWindowSnapshot(
            providerID: .claude,
            shortTermRemaining: 20,
            longTermRemaining: 80,
            shortTermResetsAt: now.addingTimeInterval(2 * 3600),
            longTermResetsAt: resetExact5d
        )
        let codex = makeDualWindowSnapshot(
            providerID: .codex,
            shortTermRemaining: 90,
            longTermRemaining: 40,
            shortTermResetsAt: now.addingTimeInterval(4 * 3600),
            longTermResetsAt: reset6d8h
        )
        let aggregateWithResets = MenuBarPresentationResolver.resolve(
            snapshots: [claude, codex],
            sourceMode: .lowestAcrossAll,
            lastSelectedProviderID: .claude,
            pinnedProviderID: .codex,
            percentStyle: .dual5hWeekly,
            showResetCountdowns: true,
            now: now
        )
        XCTAssertEqual(aggregateWithResets.labelText, "20%/40% (2h - 6d8h)")
    }

    func testResolverPrefersLiveParentSessionAndIgnoresSubagents() {
        let claude = makeDualWindowSnapshot(
            providerID: .claude,
            shortTermRemaining: 70,
            longTermRemaining: 80
        )
        let now = Date(timeIntervalSince1970: 1_700_001_000)

        let idleParent = SessionContextSnapshot(
            providerID: .claude,
            sessionID: "claude-idle",
            title: "OlderIdle",
            usedTokens: 180_000,
            contextWindowTokens: 200_000,
            compactThresholdTokens: 167_000,
            isWindowEstimated: true,
            isCompactCalibrated: false,
            updatedAt: now.addingTimeInterval(-300),
            isLive: false
        )
        let liveParent = SessionContextSnapshot(
            providerID: .claude,
            sessionID: "claude-live",
            title: "LiveWorkspace",
            usedTokens: 50_000,
            contextWindowTokens: 200_000,
            compactThresholdTokens: 167_000,
            isWindowEstimated: true,
            isCompactCalibrated: false,
            updatedAt: now.addingTimeInterval(-600),
            isLive: true
        )
        let pendingLiveParent = SessionContextSnapshot(
            providerID: .claude,
            sessionID: "claude-pending",
            title: "PendingWorkspace",
            usedTokens: 0,
            contextWindowTokens: 200_000,
            compactThresholdTokens: 167_000,
            isWindowEstimated: true,
            isCompactCalibrated: false,
            updatedAt: now,
            isLive: true,
            hasContextMetrics: false
        )
        let subagentSnapshot = SessionContextSnapshot(
            providerID: .claude,
            sessionID: "claude-live/agent-1",
            title: "Explorer",
            usedTokens: 190_000,
            contextWindowTokens: 200_000,
            compactThresholdTokens: 167_000,
            isWindowEstimated: true,
            isCompactCalibrated: false,
            updatedAt: now.addingTimeInterval(100),
            isLive: true,
            parentSessionID: "claude-live",
            isRunning: true
        )

        let result = MenuBarPresentationResolver.resolve(
            snapshots: [claude],
            sourceMode: .pinnedProvider,
            lastSelectedProviderID: .claude,
            pinnedProviderID: .claude,
            percentStyle: .dual5hWeekly,
            activeSessions: [subagentSnapshot, pendingLiveParent, idleParent, liveParent],
            showContextPercent: true,
            now: now
        )

        XCTAssertEqual(result.contextPercent ?? -1, 25.0, accuracy: 0.01)
        XCTAssertEqual(result.labelText, "70%/80% · ctx 25%")
    }

    func testMultipleProvidersShowsOnly5hLimitsInRequestedOrder() {
        let antigravity = ProviderQuotaSnapshot(
            providerID: .antigravity,
            source: "agy-cli",
            rateWindows: [
                RateWindow(id: "gem-5h", title: "Gemini 5-hour", usedPercent: 20, windowMinutes: 300),
                RateWindow(id: "gem-w", title: "Gemini Weekly", usedPercent: 8, windowMinutes: 10080),
                RateWindow(id: "cg-5h", title: "Claude/GPT 5-hour", usedPercent: 55, windowMinutes: 300),
                RateWindow(id: "cg-w", title: "Claude/GPT Weekly", usedPercent: 10, windowMinutes: 10080)
            ],
            status: .ok
        )
        let claude = makeDualWindowSnapshot(
            providerID: .claude,
            shortTermRemaining: 100,
            longTermRemaining: 60
        )
        let codex = makeDualWindowSnapshot(
            providerID: .codex,
            shortTermRemaining: 51.4,
            longTermRemaining: 12
        )

        let result = MenuBarPresentationResolver.resolve(
            snapshots: [codex, antigravity, claude],
            sourceMode: .multipleProviders,
            lastSelectedProviderID: .codex,
            pinnedProviderID: .claude,
            percentStyle: .dual5hWeekly,
            multiProviderIDs: [.antigravity, .claude, .codex]
        )

        XCTAssertTrue(result.isMultiProvider)
        XCTAssertEqual(result.multiProviderItems.map(\.providerID), [.antigravity, .claude, .codex])
        XCTAssertEqual(result.multiProviderItems.map(\.shortCode), ["AGY", "CLD", "CDX"])
        XCTAssertEqual(result.multiProviderItems.map(\.percentText), ["45%", "100%", "51%"])
        XCTAssertNil(result.outerWeeklyRemainingPercent)
        XCTAssertEqual(result.innerShortTermRemainingPercent ?? -1, 45, accuracy: 0.01)
        XCTAssertEqual(result.lowestRemainingPercent ?? -1, 45, accuracy: 0.01)
        XCTAssertEqual(result.labelText, "AGY 45% · CLD 100% · CDX 51%")
    }

    func testMultipleProvidersDefaultsDeduplicatesAndKeepsUnavailableSlot() {
        let claude = makeDualWindowSnapshot(providerID: .claude, shortTermRemaining: 80, longTermRemaining: 70)
        let codex = makeDualWindowSnapshot(providerID: .codex, shortTermRemaining: 40, longTermRemaining: 50)
        let zai = makeDualWindowSnapshot(providerID: .zai, shortTermRemaining: 90, longTermRemaining: 95)
        let erroredGemini = ProviderQuotaSnapshot(
            providerID: .gemini,
            source: "gemini-cli",
            rateWindows: [RateWindow(id: "5h", title: "5-hour", usedPercent: 99, windowMinutes: 300)],
            status: .error("Auth expired")
        )

        let defaulted = MenuBarPresentationResolver.resolve(
            snapshots: [zai, codex, erroredGemini, claude],
            sourceMode: .multipleProviders,
            lastSelectedProviderID: .zai,
            pinnedProviderID: .zai,
            percentStyle: .singleLowest
        )
        XCTAssertEqual(defaulted.multiProviderItems.map(\.providerID), [.claude, .codex, .zai])

        let dedupWithUnavailable = MenuBarPresentationResolver.resolve(
            snapshots: [claude, erroredGemini],
            sourceMode: .multipleProviders,
            lastSelectedProviderID: .claude,
            pinnedProviderID: .claude,
            percentStyle: .singleLowest,
            multiProviderIDs: [.claude, .gemini, .claude, .codex]
        )
        XCTAssertEqual(dedupWithUnavailable.multiProviderItems.map(\.providerID), [.claude, .gemini, .codex])
        XCTAssertTrue(dedupWithUnavailable.multiProviderItems[0].isAvailable)
        XCTAssertFalse(dedupWithUnavailable.multiProviderItems[1].isAvailable)
        XCTAssertEqual(dedupWithUnavailable.multiProviderItems[1].percentText, "—")
        XCTAssertFalse(dedupWithUnavailable.multiProviderItems[2].isAvailable)
        XCTAssertEqual(dedupWithUnavailable.multiProviderItems[2].percentText, "—")
    }

    func testMultipleProvidersSupportsHiddenPercentResetCountdownsAndContext() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let claude = makeDualWindowSnapshot(
            providerID: .claude,
            shortTermRemaining: 72,
            longTermRemaining: 40,
            shortTermResetsAt: now.addingTimeInterval(3 * 3600 + 42 * 60),
            longTermResetsAt: now.addingTimeInterval(6 * 86400)
        )
        let codex = makeDualWindowSnapshot(
            providerID: .codex,
            shortTermRemaining: 30,
            longTermRemaining: 20,
            shortTermResetsAt: now.addingTimeInterval(45 * 60),
            longTermResetsAt: now.addingTimeInterval(5 * 86400)
        )
        let selectedSession = SessionContextSnapshot(
            providerID: .codex,
            sessionID: "codex-live",
            title: "AIStatsBar",
            usedTokens: 60_000,
            contextWindowTokens: 200_000,
            compactThresholdTokens: 160_000,
            isWindowEstimated: true,
            isCompactCalibrated: false,
            updatedAt: now.addingTimeInterval(-30),
            isLive: true
        )
        let unselectedSession = SessionContextSnapshot(
            providerID: .gemini,
            sessionID: "gemini-live",
            title: "Other",
            usedTokens: 180_000,
            contextWindowTokens: 200_000,
            compactThresholdTokens: 160_000,
            isWindowEstimated: true,
            isCompactCalibrated: false,
            updatedAt: now,
            isLive: true
        )

        let result = MenuBarPresentationResolver.resolve(
            snapshots: [claude, codex],
            sourceMode: .multipleProviders,
            lastSelectedProviderID: .claude,
            pinnedProviderID: .claude,
            percentStyle: .hidden,
            activeSessions: [selectedSession, unselectedSession],
            showContextPercent: true,
            showResetCountdowns: true,
            multiProviderIDs: [.claude, .codex],
            now: now
        )

        XCTAssertEqual(result.multiProviderItems.map(\.percentText), [nil, nil])
        XCTAssertEqual(result.multiProviderItems.map(\.resetCountdownText), ["3h42m", "45m"])
        XCTAssertEqual(result.contextPercent ?? -1, 30, accuracy: 0.01)
        XCTAssertEqual(result.contextLabelText, "ctx 30%")
        XCTAssertEqual(result.labelText, "CLD (3h42m) · CDX (45m) · ctx 30%")
    }

    func testMultipleProvidersRespectsPerProviderSelectedAccount() {
        let personal = ProviderQuotaSnapshot(
            providerID: .codex,
            source: "claude-cli",
            rateWindows: [
                RateWindow(id: "5h", title: "5-hour", usedPercent: 10, windowMinutes: 300),
                RateWindow(id: "weekly", title: "Weekly", usedPercent: 50, windowMinutes: 10080)
            ],
            status: .ok,
            accountKey: "codex#personal@example.com",
            accountLabel: "Personal",
            isActiveAccount: true
        )
        let work = ProviderQuotaSnapshot(
            providerID: .codex,
            source: "claude-cli",
            rateWindows: [
                RateWindow(id: "5h", title: "5-hour", usedPercent: 78, windowMinutes: 300),
                RateWindow(id: "weekly", title: "Weekly", usedPercent: 20, windowMinutes: 10080)
            ],
            status: .ok,
            accountKey: "codex#work@example.com",
            accountLabel: "Work",
            isActiveAccount: false
        )

        let result = MenuBarPresentationResolver.resolve(
            snapshots: [personal, work],
            sourceMode: .multipleProviders,
            lastSelectedProviderID: .codex,
            pinnedProviderID: .codex,
            percentStyle: .singleLowest,
            selectedAccountKeysByProvider: [.codex: "codex#work@example.com"],
            multiProviderIDs: [.codex]
        )

        XCTAssertEqual(result.multiProviderItems.count, 1)
        XCTAssertEqual(result.multiProviderItems[0].accountLabel, "Work")
        XCTAssertEqual(result.multiProviderItems[0].shortTermRemainingPercent ?? -1, 22, accuracy: 0.01)
        XCTAssertEqual(result.multiProviderItems[0].percentText, "22%")
    }

    func testMultipleProvidersZaiPairFollowsSelectedAccountEvenWhenItsFetchFails() {
        // The user's Z.AI setup: two tagged API-key accounts, Pro selected.
        func zaiSnapshot(
            accountKey: String,
            label: String,
            usedPercent: Double?,
            status: SnapshotStatus
        ) -> ProviderQuotaSnapshot {
            ProviderQuotaSnapshot(
                providerID: .zai,
                displayName: label,
                planName: label == "Z.AI Pro" ? "Pro" : "Lite",
                source: "api key",
                rateWindows: usedPercent.map {
                    [RateWindow(id: "z-5h", title: "5-hour Tokens", usedPercent: $0, windowMinutes: 300)]
                } ?? [],
                status: status,
                accountKey: accountKey,
                accountLabel: label,
                accountSourceKind: .customKeychain
            )
        }

        let lite = zaiSnapshot(
            accountKey: "custom:11111111-1111-4111-8111-111111111111",
            label: "Z.AI Lite",
            usedPercent: 0,
            status: .ok
        )
        let proKey = "zai#custom:22222222-2222-4222-8222-222222222222"

        // Both healthy: the strip slot shows the selected Pro account.
        let pro = zaiSnapshot(
            accountKey: "custom:22222222-2222-4222-8222-222222222222",
            label: "Z.AI Pro",
            usedPercent: 4,
            status: .ok
        )
        let healthyResult = MenuBarPresentationResolver.resolve(
            snapshots: [lite, pro],
            sourceMode: .multipleProviders,
            lastSelectedProviderID: .zai,
            pinnedProviderID: .zai,
            percentStyle: .dual5hWeekly,
            selectedAccountKeysByProvider: [.zai: proKey],
            multiProviderIDs: [.zai]
        )
        XCTAssertEqual(healthyResult.multiProviderItems.count, 1)
        XCTAssertEqual(healthyResult.multiProviderItems[0].accountLabel, "Z.AI Pro")
        XCTAssertEqual(healthyResult.multiProviderItems[0].shortTermRemainingPercent ?? -1, 96, accuracy: 0.01)
        XCTAssertEqual(healthyResult.multiProviderItems[0].percentText, "96%")

        // Pro fetch failing: the slot turns unavailable, it never silently swaps
        // to Lite's percentage.
        let proErrored = zaiSnapshot(
            accountKey: "custom:22222222-2222-4222-8222-222222222222",
            label: "Z.AI Pro",
            usedPercent: nil,
            status: .error("HTTP 429")
        )
        let erroredResult = MenuBarPresentationResolver.resolve(
            snapshots: [lite, proErrored],
            sourceMode: .multipleProviders,
            lastSelectedProviderID: .zai,
            pinnedProviderID: .zai,
            percentStyle: .dual5hWeekly,
            selectedAccountKeysByProvider: [.zai: proKey],
            multiProviderIDs: [.zai]
        )
        XCTAssertEqual(erroredResult.multiProviderItems.count, 1)
        XCTAssertFalse(erroredResult.multiProviderItems[0].isAvailable)
        XCTAssertNil(erroredResult.multiProviderItems[0].shortTermRemainingPercent)
        XCTAssertEqual(erroredResult.multiProviderItems[0].percentText, "—")
    }

    private func makeDualWindowSnapshot(
        providerID: ProviderID,
        shortTermRemaining: Double,
        longTermRemaining: Double,
        shortTermResetsAt: Date? = nil,
        longTermResetsAt: Date? = nil
    ) -> ProviderQuotaSnapshot {
        ProviderQuotaSnapshot(
            providerID: providerID,
            source: "test",
            rateWindows: [
                RateWindow(
                    id: "5h",
                    title: "5-hour",
                    usedPercent: 100 - shortTermRemaining,
                    windowMinutes: 300,
                    resetsAt: shortTermResetsAt
                ),
                RateWindow(
                    id: "weekly",
                    title: "Weekly",
                    usedPercent: 100 - longTermRemaining,
                    windowMinutes: 10080,
                    resetsAt: longTermResetsAt
                )
            ],
            status: .ok
        )
    }
}
