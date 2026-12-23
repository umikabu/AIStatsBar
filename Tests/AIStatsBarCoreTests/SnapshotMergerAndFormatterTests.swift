import XCTest
@testable import AIStatsBarCore

final class SnapshotMergerAndFormatterTests: XCTestCase {
    func testMergerPrefersFullerHealthySnapshotOverPartialOAuthSnapshot() {
        let partialOAuth = ProviderQuotaSnapshot(
            providerID: .antigravity,
            accountEmail: "user@example.com",
            planName: "Google AI Pro",
            source: "oauth",
            rateWindows: [
                RateWindow(id: "3p-5h", title: "Claude/GPT 5-hour", usedPercent: 0, windowMinutes: 300),
                RateWindow(id: "3p-w", title: "Claude/GPT weekly", usedPercent: 0, windowMinutes: 10080)
            ],
            status: .partial("Gemini pool unavailable via OAuth")
        )

        let fullCLI = ProviderQuotaSnapshot(
            providerID: .antigravity,
            source: "agy-cli",
            rateWindows: [
                RateWindow(id: "1p-5h", title: "Gemini 5-hour", usedPercent: 10, windowMinutes: 300),
                RateWindow(id: "1p-w", title: "Gemini weekly", usedPercent: 5, windowMinutes: 10080),
                RateWindow(id: "3p-5h", title: "Claude/GPT 5-hour", usedPercent: 0, windowMinutes: 300),
                RateWindow(id: "3p-w", title: "Claude/GPT weekly", usedPercent: 0, windowMinutes: 10080)
            ],
            status: .ok
        )

        let zai = ProviderQuotaSnapshot(
            providerID: .zai,
            source: "api",
            rateWindows: [RateWindow(id: "5h", title: "5-hour", usedPercent: 0)],
            status: .ok
        )

        let merged = SnapshotMerger.merge([[zai, partialOAuth], [fullCLI]])
        XCTAssertEqual(merged.map(\.providerID), [.antigravity, .zai])
        XCTAssertEqual(merged[0].source, "agy-cli")
        XCTAssertEqual(merged[0].rateWindows.count, 4)
        XCTAssertEqual(merged[0].status, .ok)
        XCTAssertEqual(merged[0].accountEmail, "user@example.com")
        XCTAssertEqual(merged[0].planName, "Google AI Pro")
    }

    func testMergerSurfacesAgyCLIFailureReasonWhenOAuthPartialBeatsFailedCLI() {
        let partialOAuth = ProviderQuotaSnapshot(
            providerID: .antigravity,
            accountEmail: "user@example.com",
            planName: "Google AI Pro",
            source: "oauth",
            rateWindows: [
                RateWindow(id: "3p-5h", title: "Claude/GPT 5-hour", usedPercent: 0, windowMinutes: 300),
                RateWindow(id: "3p-w", title: "Claude/GPT weekly", usedPercent: 0, windowMinutes: 10080)
            ],
            status: .partial("Gemini pool unavailable via OAuth (Claude/GPT only). Connect official agy CLI for full quota.")
        )

        let failedCLI = ProviderQuotaSnapshot(
            providerID: .antigravity,
            source: "agy-cli",
            status: .error(
                "Antigravity CLI (agy) failed: Error: Please sign in to view account usage.\nLaunch the CLI without arguments to sign in."
            )
        )

        let merged = SnapshotMerger.merge([[partialOAuth], [failedCLI]])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].source, "oauth")
        XCTAssertEqual(merged[0].accountEmail, "user@example.com")
        XCTAssertEqual(merged[0].planName, "Google AI Pro")
        XCTAssertEqual(merged[0].rateWindows.count, 2)
        XCTAssertEqual(
            merged[0].status,
            .partial(
                "Gemini pool unavailable (agy CLI: Please sign in to view account usage. Launch the CLI without arguments to sign in.). Showing Claude/GPT via OAuth."
            )
        )
    }

    func testSeverityThresholds() {
        XCTAssertEqual(QuotaFormatter.severity(remainingPercent: 100), .healthy)
        XCTAssertEqual(QuotaFormatter.severity(remainingPercent: 30.1), .healthy)
        XCTAssertEqual(QuotaFormatter.severity(remainingPercent: 30), .warning)
        XCTAssertEqual(QuotaFormatter.severity(remainingPercent: 10), .warning)
        XCTAssertEqual(QuotaFormatter.severity(remainingPercent: 9.9), .critical)
        XCTAssertEqual(QuotaFormatter.severity(remainingPercent: 0), .critical)
    }

    func testCountdownFormattingAndISO8601Parsing() throws {
        let base = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-03T00:00:00Z"))
        let fractional = QuotaFormatter.parseISO8601Date("2026-12-03T00:00:00.250Z")
        XCTAssertNotNil(fractional)

        XCTAssertEqual(QuotaFormatter.countdownText(until: base, now: base), "0m")
        XCTAssertEqual(QuotaFormatter.countdownText(until: base.addingTimeInterval(30), now: base), "< 1m")
        XCTAssertEqual(QuotaFormatter.countdownText(until: base.addingTimeInterval(18 * 60), now: base), "18m")
        XCTAssertEqual(
            QuotaFormatter.countdownText(until: base.addingTimeInterval((3 * 60 + 42) * 60), now: base),
            "3h 42m"
        )
        XCTAssertEqual(
            QuotaFormatter.countdownText(until: base.addingTimeInterval((6 * 24 + 23) * 3600), now: base),
            "6d 23h"
        )
    }

    func testMenuBarDualAndSinglePercentageFormatting() {
        XCTAssertEqual(
            QuotaFormatter.menuBarPercentText(
                shortTermRemaining: 0,
                longTermRemaining: 86,
                fallbackLowestRemaining: 0,
                showDual: true
            ),
            "0%/86%"
        )
        XCTAssertEqual(
            QuotaFormatter.menuBarPercentText(
                shortTermRemaining: 68.1,
                longTermRemaining: 91.0,
                fallbackLowestRemaining: 68.1,
                showDual: true
            ),
            "68.1%/91%"
        )
        XCTAssertEqual(
            QuotaFormatter.menuBarPercentText(
                shortTermRemaining: 0,
                longTermRemaining: 86,
                fallbackLowestRemaining: 0,
                showDual: false
            ),
            "0%"
        )
        XCTAssertEqual(
            QuotaFormatter.menuBarPercentText(
                shortTermRemaining: 68,
                longTermRemaining: nil,
                fallbackLowestRemaining: 68,
                showDual: true
            ),
            "68%"
        )
    }

    func testRateWindowPaceProjectionFiveHourDeficitAndRunOutETA() throws {
        let now = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-03T05:00:00Z"))
        let window = RateWindow(
            id: "5h",
            title: "5-hour",
            usedPercent: 60,
            windowMinutes: 300,
            resetsAt: now.addingTimeInterval(180 * 60)
        )

        let pace = try XCTUnwrap(window.paceProjection(now: now))
        XCTAssertEqual(pace.status, .deficit)
        XCTAssertTrue(pace.showsMarker)
        XCTAssertEqual(pace.expectedRemainingPercent, 60, accuracy: 0.01)
        XCTAssertEqual(pace.deltaPercent, -20, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(pace.projectedDepletionSeconds), 4800, accuracy: 1)
        XCTAssertEqual(pace.summaryText, "20% deficit · Runs out in ~1h 20m")
        XCTAssertTrue(pace.tooltipText.contains("60% left"))
    }

    func testRateWindowPaceProjectionWeeklyReserveAndOnPace() throws {
        let now = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-03T00:00:00Z"))
        let weekly = RateWindow(
            id: "weekly",
            title: "Weekly",
            usedPercent: 30,
            windowMinutes: 10_080,
            resetsAt: now.addingTimeInterval(84 * 3600)
        )

        let reservePace = try XCTUnwrap(weekly.paceProjection(now: now))
        XCTAssertEqual(reservePace.status, .reserve)
        XCTAssertTrue(reservePace.showsMarker)
        XCTAssertNil(reservePace.projectedDepletionSeconds)
        XCTAssertEqual(reservePace.summaryText, "20% reserve · Lasts until reset")

        let onPaceWindow = RateWindow(
            id: "5h-even",
            title: "5-hour",
            usedPercent: 50,
            windowMinutes: 300,
            resetsAt: now.addingTimeInterval(150 * 60)
        )
        let onPace = try XCTUnwrap(onPaceWindow.paceProjection(now: now))
        XCTAssertEqual(onPace.status, .onPace)
        XCTAssertEqual(onPace.summaryText, "On pace · Lasts until reset")
    }

    func testRateWindowPaceProjectionDepletedUnusedAndEdgeCases() throws {
        let now = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-03T00:00:00Z"))

        let unused = RateWindow(
            id: "unused",
            title: "5-hour",
            usedPercent: 0,
            windowMinutes: 300,
            resetsAt: now.addingTimeInterval(150 * 60)
        )
        XCTAssertNil(unused.paceProjection(now: now))

        let depleted = RateWindow(
            id: "depleted",
            title: "5-hour",
            usedPercent: 100,
            windowMinutes: 300,
            resetsAt: now.addingTimeInterval(90 * 60)
        )
        let depletedPace = try XCTUnwrap(depleted.paceProjection(now: now))
        XCTAssertEqual(depletedPace.status, .depleted)
        XCTAssertTrue(depletedPace.showsMarker)
        XCTAssertNil(depletedPace.projectedDepletionSeconds)
        XCTAssertEqual(depletedPace.summaryText, "Depleted · Resets 1h 30m")

        let earlyWindow = RateWindow(
            id: "early",
            title: "5-hour",
            usedPercent: 10,
            windowMinutes: 300,
            resetsAt: now.addingTimeInterval(299 * 60)
        )
        let earlyPace = try XCTUnwrap(earlyWindow.paceProjection(now: now))
        XCTAssertEqual(earlyPace.status, .deficit)
        XCTAssertNil(earlyPace.projectedDepletionSeconds)
        XCTAssertEqual(earlyPace.summaryText, "10% behind pace")

        let sessionTitleFallback = RateWindow(
            id: "session",
            title: "Session",
            usedPercent: 75,
            windowMinutes: nil,
            resetsAt: now.addingTimeInterval(150 * 60)
        )
        let sessionPace = try XCTUnwrap(sessionTitleFallback.paceProjection(now: now))
        XCTAssertEqual(sessionPace.summaryText, "25% deficit · Runs out in ~50m")

        let missingReset = RateWindow(id: "no-reset", title: "5-hour", usedPercent: 50, windowMinutes: 300)
        XCTAssertNil(missingReset.paceProjection(now: now))

        let pastReset = RateWindow(
            id: "past",
            title: "5-hour",
            usedPercent: 50,
            windowMinutes: 300,
            resetsAt: now.addingTimeInterval(-60)
        )
        XCTAssertNil(pastReset.paceProjection(now: now))

        let beyondWindow = RateWindow(
            id: "future",
            title: "5-hour",
            usedPercent: 50,
            windowMinutes: 300,
            resetsAt: now.addingTimeInterval(360 * 60)
        )
        XCTAssertNil(beyondWindow.paceProjection(now: now))
    }

    func testQuotaFormatterISO8601DateVariantsDateStringsAndCurrency() throws {
        let baseZ = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-03T09:42:15Z"))
        let fractional = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-03T09:42:15.123456Z"))
        XCTAssertEqual(baseZ.timeIntervalSince1970, fractional.timeIntervalSince1970, accuracy: 0.2)

        let plusThree = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-03T12:42:15+03:00"))
        XCTAssertEqual(plusThree.timeIntervalSince1970, baseZ.timeIntervalSince1970, accuracy: 0.001)

        let minusHalf = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-03T04:12:15-05:30"))
        XCTAssertEqual(minusHalf.timeIntervalSince1970, baseZ.timeIntervalSince1970, accuracy: 0.001)

        XCTAssertNotNil(QuotaFormatter.parseISO8601Date("2024-02-29T23:59:59Z"))
        XCTAssertNil(QuotaFormatter.parseISO8601Date("2026-02-29T00:00:00Z"))
        XCTAssertNil(QuotaFormatter.parseISO8601Date("2026-13-01T00:00:00Z"))
        XCTAssertNil(QuotaFormatter.parseISO8601Date("not-a-date"))
        XCTAssertNil(QuotaFormatter.parseISO8601Date(""))
        XCTAssertNil(QuotaFormatter.parseISO8601Date(nil))

        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!

        XCTAssertEqual(QuotaFormatter.isoDateString(from: baseZ, calendar: utcCalendar), "2026-12-03")
        XCTAssertEqual(QuotaFormatter.monthKeyString(from: baseZ, calendar: utcCalendar), "2026-12")
        let parsedDay = try XCTUnwrap(QuotaFormatter.parseISODate("2026-12-03", calendar: utcCalendar))
        XCTAssertEqual(QuotaFormatter.isoDateString(from: parsedDay, calendar: utcCalendar), "2026-12-03")
        XCTAssertNil(QuotaFormatter.parseISODate("2026-13-40", calendar: utcCalendar))

        XCTAssertEqual(QuotaFormatter.shortDayLabel(from: "2026-12-03"), "Dec 3")
        XCTAssertEqual(QuotaFormatter.shortDayLabel(from: "invalid"), "invalid")
        XCTAssertEqual(QuotaFormatter.shortDayLabel(from: baseZ, calendar: utcCalendar), "Dec 3")
        XCTAssertEqual(QuotaFormatter.shortMonthLabel(from: baseZ, includeYear: false, calendar: utcCalendar), "Dec")
        XCTAssertEqual(QuotaFormatter.shortMonthLabel(from: baseZ, includeYear: true, calendar: utcCalendar), "Dec '26")
        XCTAssertEqual(QuotaFormatter.monthYearLabel(from: baseZ, calendar: utcCalendar), "Dec 2026")
        XCTAssertEqual(QuotaFormatter.shortTimestampLabel(from: baseZ, calendar: utcCalendar), "Dec 3, 09:42")

        XCTAssertEqual(QuotaFormatter.currencyText(nil), "—")
        XCTAssertEqual(QuotaFormatter.currencyText(0), "$0.00")
        XCTAssertEqual(QuotaFormatter.currencyText(0.002), "<$0.01")
        XCTAssertEqual(QuotaFormatter.currencyText(-0.002), "<-$0.01")
        XCTAssertEqual(QuotaFormatter.currencyText(7.84), "$7.84")
        XCTAssertEqual(QuotaFormatter.currencyText(999.99), "$999.99")
        XCTAssertEqual(QuotaFormatter.currencyText(1234.56), "$1,234.56")
        XCTAssertEqual(QuotaFormatter.currencyText(-10456.7), "-$10,456.70")
        XCTAssertEqual(QuotaFormatter.currencyText(1234.56, currencyCode: "EUR"), "€1,234.56")
    }
}
