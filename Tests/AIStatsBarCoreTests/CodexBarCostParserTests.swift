import os
import XCTest
@testable import AIStatsBarCore

private final class MockCostProcessRunner: ProcessRunning {
    private struct RecordedCall: Sendable {
        let executablePath: String
        let arguments: [String]
    }

    private let resultProvider: @Sendable () throws -> ProcessOutput
    private let lock = OSAllocatedUnfairLock(initialState: [RecordedCall]())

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
        lock.withLock { calls in
            calls.append(RecordedCall(executablePath: executablePath, arguments: arguments))
        }
        return try resultProvider()
    }

    var recordedArguments: [[String]] {
        lock.withLock { $0.map(\.arguments) }
    }
}

final class CodexBarCostParserTests: XCTestCase {
    func testParsesMultiProviderCostPayloadAndAggregatesModels() throws {
        let json = """
        [
          {
            "provider": "codex",
            "source": "local",
            "currencyCode": "USD",
            "provenance": "listPriceEstimate",
            "historyDays": 30,
            "historyLabel": "Last 30 days",
            "sessionCostUSD": 3.06,
            "sessionTokens": 14464373,
            "last30DaysCostUSD": 4.56,
            "last30DaysTokens": 20467483,
            "daily": [
              {
                "date": "2026-11-08",
                "inputTokens": 5205855,
                "cacheReadTokens": 4954112,
                "outputTokens": 21456,
                "reasoningTokens": 1030,
                "totalTokens": 5227311,
                "totalCost": 1.50,
                "modelsUsed": ["gpt-6.1-sol"]
              },
              {
                "date": "2026-12-03",
                "inputTokens": 14385965,
                "cacheReadTokens": 13942912,
                "outputTokens": 78408,
                "reasoningTokens": 21892,
                "totalTokens": 14464373,
                "totalCost": 3.06,
                "modelBreakdowns": [
                  {
                    "modelName": "gpt-6.2-sol",
                    "totalTokens": 14464373,
                    "cost": 3.06
                  }
                ]
              }
            ],
            "projects": [
              {
                "name": "sample-web",
                "path": "/Users/developer/workspace/sample-web",
                "totalCost": 4.56,
                "totalTokens": 20467483
              }
            ],
            "coverage": {
              "priced": 2,
              "estimated": 0,
              "unpriced": 0,
              "unmetered": 0
            },
            "updatedAt": "2026-12-03T07:07:52Z"
          },
          {
            "provider": "claude",
            "source": "local",
            "currencyCode": "USD",
            "provenance": "listPriceEstimate",
            "historyDays": 30,
            "historyLabel": "Last 30 days",
            "sessionCostUSD": 9.39,
            "sessionTokens": 19864395,
            "last30DaysCostUSD": 324.37,
            "last30DaysTokens": 771180290,
            "daily": [
              {
                "date": "2026-11-08",
                "totalTokens": 45664192,
                "totalCost": 24.04,
                "modelBreakdowns": [
                  {
                    "modelName": "claude-opus-5-5",
                    "totalTokens": 45612248,
                    "cost": 24.04
                  },
                  {
                    "modelName": "glm-5.3",
                    "totalTokens": 51944
                  }
                ]
              },
              {
                "date": "2026-11-12",
                "totalTokens": 14653653,
                "totalCost": 16.42,
                "modelBreakdowns": [
                  {
                    "modelName": "claude-opus-5-5",
                    "totalTokens": 10630815,
                    "cost": 8.53
                  },
                  {
                    "modelName": "claude-fable-5-2",
                    "totalTokens": 4022838,
                    "cost": 7.89
                  }
                ]
              },
              {
                "date": "2026-12-03",
                "totalTokens": 19864395,
                "totalCost": 9.39,
                "modelBreakdowns": [
                  {
                    "modelName": "claude-opus-5-5",
                    "totalTokens": 4179818,
                    "cost": 5.17
                  },
                  {
                    "modelName": "claude-sonnet-5-5",
                    "totalTokens": 15684577,
                    "cost": 4.22
                  }
                ]
              },
              {
                "date": "2026-11-15",
                "totalTokens": 143616,
                "totalCost": 0.25,
                "modelBreakdowns": [
                  {
                    "modelName": "claude-haiku-5-5",
                    "totalTokens": 143616,
                    "cost": 0.25
                  }
                ]
              }
            ],
            "projects": [
              {
                "name": "sample-finance",
                "path": "/Users/developer/sample-finance",
                "totalCost": 60.82,
                "totalTokens": 51960347
              },
              {
                "name": "sample-web",
                "path": "/Users/developer/sample-web",
                "totalCost": 138.68,
                "totalTokens": 360530442
              }
            ],
            "coverage": {
              "priced": 3,
              "estimated": 1,
              "unpriced": 1,
              "unmetered": 0
            }
          },
          {
            "provider": "antigravity",
            "source": "local",
            "currencyCode": "USD",
            "provenance": "listPriceEstimate",
            "historyDays": 30,
            "historyLabel": "Last 30 days",
            "sessionCostUSD": 29.87,
            "sessionTokens": 69313266,
            "last30DaysCostUSD": 31.30,
            "last30DaysTokens": 71810793,
            "daily": [
              {
                "date": "2026-12-02",
                "totalTokens": 2497527,
                "totalCost": 1.43,
                "modelBreakdowns": [
                  {
                    "modelName": "gemini-4-neon",
                    "totalTokens": 2179098,
                    "cost": 1.22
                  },
                  {
                    "modelName": "gemini-4-hydrogen",
                    "totalTokens": 318429,
                    "cost": 0.21
                  }
                ]
              },
              {
                "date": "2026-12-03",
                "totalTokens": 69313266,
                "totalCost": 29.87,
                "modelBreakdowns": [
                  {
                    "modelName": "gemini-4-neon",
                    "totalTokens": 27563718,
                    "cost": 15.86
                  },
                  {
                    "modelName": "gemini-4-hydrogen",
                    "totalTokens": 41749548,
                    "cost": 14.01
                  }
                ]
              }
            ]
          }
        ]
        """

        let snapshots = try CodexBarCostParser.parse(data: Data(json.utf8))
        XCTAssertEqual(snapshots.count, 3)

        let codex = try XCTUnwrap(snapshots.first { $0.providerID == .codex })
        XCTAssertEqual(codex.activeDaysCount, 2)
        XCTAssertEqual(codex.averageDailyCostUSD ?? -1, 2.28, accuracy: 0.001)
        // Verify single-model `modelsUsed` fallback synthesized a breakdown for gpt-6.1-sol.
        XCTAssertEqual(codex.daily.first?.modelBreakdowns.first?.modelName, "gpt-6.1-sol")
        XCTAssertEqual(codex.aggregatedModelSummaries.map(\.modelName), ["gpt-6.2-sol", "gpt-6.1-sol"])

        let claude = try XCTUnwrap(snapshots.first { $0.providerID == .claude })
        // Daily entries must be sorted chronologically ascending.
        XCTAssertEqual(claude.daily.map(\.date), ["2026-11-08", "2026-11-12", "2026-11-15", "2026-12-03"])
        // Projects must be sorted by cost descending.
        XCTAssertEqual(claude.projects.map(\.name), ["sample-web", "sample-finance"])
        XCTAssertEqual(claude.coverage?.unpriced, 1)

        let models = claude.aggregatedModelSummaries
        XCTAssertEqual(
            models.map(\.modelName),
            ["claude-opus-5-5", "claude-fable-5-2", "claude-sonnet-5-5", "claude-haiku-5-5", "glm-5.3"]
        )

        let opus = try XCTUnwrap(models.first { $0.modelName == "claude-opus-5-5" })
        XCTAssertEqual(opus.activeDaysCount, 3)
        XCTAssertEqual(opus.totalCostUSD ?? -1, 37.74, accuracy: 0.001)
        XCTAssertEqual(opus.averageDailyCostUSD ?? -1, 12.58, accuracy: 0.001)
        XCTAssertFalse(opus.hasUnpricedUsage)
        XCTAssertNotNil(opus.costPerMillionTokensUSD)

        let glm = try XCTUnwrap(models.first { $0.modelName == "glm-5.3" })
        XCTAssertNil(glm.totalCostUSD)
        XCTAssertTrue(glm.hasUnpricedUsage)
        XCTAssertEqual(glm.costShareFraction, 0, accuracy: 0.0001)
        XCTAssertGreaterThan(glm.tokenShareFraction, 0)

        let antigravity = try XCTUnwrap(snapshots.first { $0.providerID == .antigravity })
        XCTAssertEqual(antigravity.aggregatedModelSummaries.map(\.modelName), ["gemini-4-neon", "gemini-4-hydrogen"])
        XCTAssertEqual(antigravity.aggregatedModelSummaries[0].totalCostUSD ?? -1, 17.08, accuracy: 0.001)
        XCTAssertEqual(antigravity.aggregatedModelSummaries[0].averageDailyCostUSD ?? -1, 8.54, accuracy: 0.001)
    }

    func testExtractsJSONArraySliceFromNoisyOutputAndRejectsInvalidPayloads() throws {
        let noisy = """
        Skipping providers without local cost usage: z.ai / GLM
        [{"provider":"codex","daily":[],"projects":[],"last30DaysCostUSD":0,"last30DaysTokens":0}]
        Done.
        """
        let parsed = try CodexBarCostParser.parse(data: Data(noisy.utf8))
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0].providerID, .codex)

        XCTAssertThrowsError(try CodexBarCostParser.parse(data: Data()))
        XCTAssertThrowsError(try CodexBarCostParser.parse(data: Data("{\"invalid\":true}".utf8)))
    }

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

    func testAdapterReturnsEmptyWhenCLIUnavailableAndInvokesCostCommandWhenPresent() async throws {
        let missingAdapter = CodexBarCostAdapter(
            executablePath: nil,
            executableResolver: { nil },
            runner: MockCostProcessRunner {
                XCTFail("Runner must not be invoked when codexbar is absent")
                return ProcessOutput(stdout: Data(), stderr: Data(), exitCode: 0)
            }
        )
        let empty = try await missingAdapter.fetchCostSnapshots()
        XCTAssertTrue(empty.isEmpty)

        let payload = """
        [{"provider":"antigravity","last30DaysCostUSD":10.5,"last30DaysTokens":5000000,"totals":{"totalCost":15.5,"totalTokens":7000000},"daily":[{"date":"2026-12-03","totalTokens":5000000,"totalCost":10.5,"modelBreakdowns":[{"modelName":"gemini-4-neon","totalTokens":5000000,"cost":10.5}]}]}]
        """
        let runner = MockCostProcessRunner {
            ProcessOutput(stdout: Data(payload.utf8), stderr: Data(), exitCode: 0)
        }
        let adapter = CodexBarCostAdapter(executablePath: "/mock/codexbar", runner: runner)
        let snapshots = try await adapter.fetchCostSnapshots()

        XCTAssertEqual(runner.recordedArguments, [["cost", "--period", "all", "--json-only"]])
        XCTAssertEqual(snapshots.count, 1)
        XCTAssertEqual(snapshots[0].providerID, .antigravity)
        XCTAssertEqual(snapshots[0].resolvedTotalCostUSD ?? -1, 10.5, accuracy: 0.001)
        XCTAssertEqual(snapshots[0].resolvedAllTimeCostUSD ?? -1, 15.5, accuracy: 0.001)

        // Verify automatic fallback to 30-day invocation when `--period all` returns non-zero with empty output.
        let fallbackRecorder = OSAllocatedUnfairLock(initialState: 0)
        let fallbackRunner = MockCostProcessRunner {
            let attempt = fallbackRecorder.withLock { count -> Int in
                count += 1
                return count
            }
            if attempt == 1 {
                return ProcessOutput(stdout: Data(), stderr: Data("unknown option --period".utf8), exitCode: 2)
            }
            return ProcessOutput(stdout: Data(payload.utf8), stderr: Data(), exitCode: 0)
        }
        let fallbackAdapter = CodexBarCostAdapter(executablePath: "/mock/codexbar", runner: fallbackRunner)
        let fallbackSnapshots = try await fallbackAdapter.fetchCostSnapshots()
        XCTAssertEqual(fallbackRunner.recordedArguments, [
            ["cost", "--period", "all", "--json-only"],
            ["cost", "--json-only"]
        ])
        XCTAssertEqual(fallbackSnapshots.count, 1)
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
