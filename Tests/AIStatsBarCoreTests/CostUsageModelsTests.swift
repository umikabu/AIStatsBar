import XCTest
@testable import AIStatsBarCore

final class CostUsageModelsTests: XCTestCase {
    func testCalendarTimelineBuildsContiguous30DaySlotsWithEmptyGaps() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let endDate = ISO8601DateFormatter().date(from: "2026-12-03T12:00:00Z")!

        let snapshot = ProviderCostSnapshot(
            providerID: .claude,
            historyDays: 30,
            daily: [
                DailyCostEntry(date: "2026-11-15", totalTokens: 500_000, totalCostUSD: 1.50),
                DailyCostEntry(date: "2026-12-03", totalTokens: 1_000_000, totalCostUSD: 3.00)
            ]
        )

        let timeline = snapshot.calendarTimeline(endingOn: endDate, days: 30, calendar: calendar)
        XCTAssertEqual(timeline.count, 30)
        XCTAssertEqual(timeline.first?.dateString, "2026-11-04")
        XCTAssertEqual(timeline.last?.dateString, "2026-12-03")
        XCTAssertEqual(timeline.filter(\.hasUsage).count, 2)
        XCTAssertNil(timeline.first?.entry)
        XCTAssertEqual(timeline.last?.totalCostUSD, 3.00)
    }

    func testCurrencyAndShortDateFormatting() {
        XCTAssertEqual(QuotaFormatter.currencyText(nil), "—")
        XCTAssertEqual(QuotaFormatter.currencyText(0), "$0.00")
        XCTAssertEqual(QuotaFormatter.currencyText(0.001), "<$0.01")
        XCTAssertEqual(QuotaFormatter.currencyText(7.84), "$7.84")
        XCTAssertEqual(QuotaFormatter.currencyText(1234.56), "$1,234.56")
        XCTAssertEqual(QuotaFormatter.currencyText(12.5, currencyCode: "EUR"), "€12.50")

        XCTAssertEqual(QuotaFormatter.compactCurrencyAxisText(0), "$0")
        XCTAssertEqual(QuotaFormatter.compactCurrencyAxisText(38.4), "$38")
        XCTAssertEqual(QuotaFormatter.compactCurrencyAxisText(1.5), "$1.5")
        XCTAssertEqual(QuotaFormatter.compactCurrencyAxisText(0.25), "$0.25")

        XCTAssertEqual(QuotaFormatter.shortDayLabel(from: "2026-12-03"), "Dec 3")
        XCTAssertEqual(QuotaFormatter.shortDayLabel(from: "invalid-date"), "invalid-date")
    }

    func testAggregatedCostSummaryTotalsDailyFallbackAndEmptyExclusion() throws {
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let referenceDate = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-03T11:56:00Z"))

        let claude = ProviderCostSnapshot(
            providerID: .claude,
            todayCostUSD: 20.82,
            todayTokens: 10_000_000,
            last30DaysCostUSD: 335.81,
            last30DaysTokens: 830_100_000
        )

        let antigravity = ProviderCostSnapshot(
            providerID: .antigravity,
            todayCostUSD: nil,
            last30DaysCostUSD: nil,
            last30DaysTokens: 93_100_000,
            daily: [
                DailyCostEntry(date: "2026-12-02", totalTokens: 3_100_000, totalCostUSD: 1.42),
                DailyCostEntry(date: "2026-12-03", totalTokens: 90_000_000, totalCostUSD: 37.20)
            ]
        )

        let codex = ProviderCostSnapshot(
            providerID: .codex,
            todayCostUSD: 3.06,
            last30DaysCostUSD: 4.56,
            last30DaysTokens: 20_500_000
        )

        let zeroZai = ProviderCostSnapshot(
            providerID: .zai,
            todayCostUSD: 0,
            last30DaysCostUSD: 0,
            last30DaysTokens: 0
        )

        let summary = try XCTUnwrap(
            AggregatedCostSummary.aggregate(
                [codex, zeroZai, antigravity, claude],
                referenceDate: referenceDate,
                calendar: utcCalendar
            )
        )

        XCTAssertEqual(summary.currencyCode, "USD")
        XCTAssertEqual(summary.providerCount, 3)
        XCTAssertEqual(summary.contributions.map(\.providerID), [.claude, .antigravity, .codex])
        XCTAssertEqual(try XCTUnwrap(summary.todayCostUSD), 61.08, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(summary.totalCostUSD), 378.99, accuracy: 0.001)
        XCTAssertEqual(summary.totalTokens, 943_700_000)

        XCTAssertNil(AggregatedCostSummary.aggregate([], referenceDate: referenceDate, calendar: utcCalendar))
        XCTAssertNil(AggregatedCostSummary.aggregate([zeroZai], referenceDate: referenceDate, calendar: utcCalendar))
    }

    func testChartBucketsDayWeekAndMonthAggregation() throws {
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let referenceDate = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-03T12:00:00Z"))

        let snapshot = ProviderCostSnapshot(
            providerID: .claude,
            historyDays: 30,
            daily: [
                DailyCostEntry(
                    date: "2026-11-16",
                    totalTokens: 150_000,
                    totalCostUSD: 3.00,
                    modelBreakdowns: [
                        ModelCostBreakdown(modelName: "modelA", totalTokens: 100_000, costUSD: 2.00),
                        ModelCostBreakdown(modelName: "modelB", totalTokens: 50_000, costUSD: 1.00)
                    ]
                ),
                DailyCostEntry(
                    date: "2026-11-18",
                    totalTokens: 150_000,
                    totalCostUSD: 3.00,
                    modelBreakdowns: [
                        ModelCostBreakdown(modelName: "modelA", totalTokens: 150_000, costUSD: 3.00)
                    ]
                ),
                DailyCostEntry(
                    date: "2026-11-30",
                    totalTokens: 200_000,
                    totalCostUSD: 4.00,
                    modelBreakdowns: [
                        ModelCostBreakdown(modelName: "modelA", totalTokens: 200_000, costUSD: 4.00)
                    ]
                ),
                DailyCostEntry(
                    date: "2026-12-03",
                    totalTokens: 300_000,
                    totalCostUSD: 6.00,
                    modelBreakdowns: [
                        ModelCostBreakdown(modelName: "modelB", totalTokens: 300_000, costUSD: 6.00)
                    ]
                )
            ]
        )

        let dayBuckets = snapshot.chartBuckets(granularity: .day, endingOn: referenceDate, calendar: utcCalendar)
        XCTAssertEqual(dayBuckets.count, 30)
        XCTAssertEqual(dayBuckets.last?.id, "2026-12-03")
        XCTAssertEqual(dayBuckets.last?.label, "Dec 3")
        XCTAssertEqual(try XCTUnwrap(dayBuckets.last?.totalCostUSD), 6.00, accuracy: 0.001)
        XCTAssertEqual(dayBuckets.last?.activeDaysCount, 1)

        let weekBuckets = snapshot.chartBuckets(granularity: .week, endingOn: referenceDate, calendar: utcCalendar)
        XCTAssertEqual(weekBuckets.map(\.id), [
            "week:2026-11-02",
            "week:2026-11-09",
            "week:2026-11-16",
            "week:2026-11-23",
            "week:2026-11-30"
        ])
        let midWeek = try XCTUnwrap(weekBuckets.first { $0.id == "week:2026-11-16" })
        XCTAssertEqual(try XCTUnwrap(midWeek.totalCostUSD), 6.00, accuracy: 0.001)
        XCTAssertEqual(midWeek.totalTokens, 300_000)
        XCTAssertEqual(midWeek.activeDaysCount, 2)
        XCTAssertEqual(midWeek.modelBreakdowns.map(\.modelName), ["modelA", "modelB"])
        XCTAssertEqual(try XCTUnwrap(midWeek.modelBreakdowns.first?.costUSD), 5.00, accuracy: 0.001)

        let latestWeek = try XCTUnwrap(weekBuckets.last)
        XCTAssertEqual(latestWeek.label, "Nov 30")
        XCTAssertEqual(latestWeek.detailTitle, "Nov 30 – Dec 3")
        XCTAssertEqual(try XCTUnwrap(latestWeek.totalCostUSD), 10.00, accuracy: 0.001)
        XCTAssertEqual(latestWeek.totalTokens, 500_000)
        XCTAssertEqual(latestWeek.modelBreakdowns.map(\.modelName), ["modelB", "modelA"])

        let monthBuckets = snapshot.chartBuckets(granularity: .month, endingOn: referenceDate, calendar: utcCalendar)
        XCTAssertEqual(monthBuckets.map(\.id), ["month:2026-11", "month:2026-12"])
        XCTAssertEqual(monthBuckets[0].label, "Nov")
        XCTAssertEqual(monthBuckets[0].detailTitle, "Nov 2026")
        XCTAssertEqual(try XCTUnwrap(monthBuckets[0].totalCostUSD), 10.00, accuracy: 0.001)
        XCTAssertEqual(monthBuckets[0].totalTokens, 500_000)
        XCTAssertEqual(monthBuckets[0].activeDaysCount, 3)
        XCTAssertEqual(monthBuckets[1].label, "Dec")
        XCTAssertEqual(monthBuckets[1].detailTitle, "Dec 2026")
        XCTAssertEqual(try XCTUnwrap(monthBuckets[1].totalCostUSD), 6.00, accuracy: 0.001)
        XCTAssertEqual(monthBuckets[1].totalTokens, 300_000)
        XCTAssertEqual(monthBuckets[1].activeDaysCount, 1)
    }

    func testFullHistoryBucketsClampDayTo30AndExpandWeeksAndMonths() throws {
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let referenceDate = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-03T12:00:00Z"))

        let snapshot = ProviderCostSnapshot(
            providerID: .codex,
            historyDays: 739_955,
            historyLabel: "All",
            todayCostUSD: 3.00,
            todayTokens: 100_000,
            last30DaysCostUSD: 3.00,
            last30DaysTokens: 100_000,
            allTimeCostUSD: 53.00,
            allTimeTokens: 1_100_000,
            daily: [
                DailyCostEntry(
                    date: "2026-01-20",
                    totalTokens: 500_000,
                    totalCostUSD: 20.00,
                    modelBreakdowns: [
                        ModelCostBreakdown(modelName: "gpt-6.1-sol", totalTokens: 500_000, costUSD: 20.00)
                    ]
                ),
                DailyCostEntry(
                    date: "2026-06-10",
                    totalTokens: 500_000,
                    totalCostUSD: 30.00,
                    modelBreakdowns: [
                        ModelCostBreakdown(modelName: "gpt-6.1-sol", totalTokens: 500_000, costUSD: 30.00)
                    ]
                ),
                DailyCostEntry(
                    date: "2026-12-03",
                    totalTokens: 100_000,
                    totalCostUSD: 3.00,
                    modelBreakdowns: [
                        ModelCostBreakdown(modelName: "gpt-6.2-sol", totalTokens: 100_000, costUSD: 3.00)
                    ]
                )
            ]
        )

        // Day mode must remain strictly clamped to 30 days even with `--period all` sentinel `historyDays`.
        let dayBuckets = snapshot.chartBuckets(granularity: .day, endingOn: referenceDate, calendar: utcCalendar)
        XCTAssertEqual(dayBuckets.count, 30)
        XCTAssertEqual(dayBuckets.first?.id, "2026-11-04")
        XCTAssertEqual(dayBuckets.last?.id, "2026-12-03")
        XCTAssertEqual(try XCTUnwrap(snapshot.resolvedTotalCostUSD), 3.00, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(snapshot.resolvedAllTimeCostUSD), 53.00, accuracy: 0.001)

        // Week mode spans back to Jan 2026 (<= 52 weeks).
        let weekBuckets = snapshot.chartBuckets(granularity: .week, endingOn: referenceDate, calendar: utcCalendar)
        XCTAssertEqual(weekBuckets.first?.id, "week:2026-01-19")
        XCTAssertEqual(weekBuckets.last?.id, "week:2026-11-30")
        XCTAssertEqual(weekBuckets.count, 46)
        XCTAssertEqual(try XCTUnwrap(weekBuckets.first?.totalCostUSD), 20.00, accuracy: 0.001)
        XCTAssertEqual(weekBuckets.first?.totalTokens, 500_000)

        // Month mode spans all 12 calendar months Jan..Dec 2026.
        let monthBuckets = snapshot.chartBuckets(granularity: .month, endingOn: referenceDate, calendar: utcCalendar)
        XCTAssertEqual(monthBuckets.count, 12)
        XCTAssertEqual(monthBuckets.first?.id, "month:2026-01")
        XCTAssertEqual(monthBuckets.last?.id, "month:2026-12")
        XCTAssertEqual(try XCTUnwrap(monthBuckets[0].totalCostUSD), 20.00, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(monthBuckets[5].totalCostUSD), 30.00, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(monthBuckets[11].totalCostUSD), 3.00, accuracy: 0.001)

        // Date-scoped model summaries match the active view's range cleanly.
        let dayModels = snapshot.aggregatedModelSummaries(
            from: try XCTUnwrap(dayBuckets.first?.startDate),
            to: try XCTUnwrap(dayBuckets.last?.endDate),
            calendar: utcCalendar
        )
        XCTAssertEqual(dayModels.map(\.modelName), ["gpt-6.2-sol"])

        let allMonthModels = snapshot.aggregatedModelSummaries(
            from: try XCTUnwrap(monthBuckets.first?.startDate),
            to: try XCTUnwrap(monthBuckets.last?.endDate),
            calendar: utcCalendar
        )
        XCTAssertEqual(allMonthModels.map(\.modelName), ["gpt-6.1-sol", "gpt-6.2-sol"])
    }
}
