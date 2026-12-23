import Foundation

/// Coverage summary describing how cost entries were calculated across local logs.
public struct CostCoverage: Equatable, Codable, Sendable {
    public let priced: Int
    public let estimated: Int
    public let unpriced: Int
    public let unmetered: Int

    public init(
        priced: Int = 0,
        estimated: Int = 0,
        unpriced: Int = 0,
        unmetered: Int = 0
    ) {
        self.priced = max(0, priced)
        self.estimated = max(0, estimated)
        self.unpriced = max(0, unpriced)
        self.unmetered = max(0, unmetered)
    }
}

/// Token and cost attribution for a single model within a day, project, or summary.
public struct ModelCostBreakdown: Identifiable, Equatable, Codable, Sendable {
    public var id: String { modelName }

    public let modelName: String
    public let totalTokens: Int
    public let costUSD: Double?

    public init(
        modelName: String,
        totalTokens: Int,
        costUSD: Double? = nil
    ) {
        self.modelName = modelName
        self.totalTokens = max(0, totalTokens)
        self.costUSD = costUSD
    }

    /// Average estimated cost per 1M tokens for this model breakdown, if priced and non-zero tokens exist.
    public var costPerMillionTokensUSD: Double? {
        guard let costUSD, totalTokens > 0 else { return nil }
        return costUSD / (Double(totalTokens) / 1_000_000.0)
    }
}

/// Aggregated daily token and cost usage entry (YYYY-MM-DD).
public struct DailyCostEntry: Identifiable, Equatable, Codable, Sendable {
    public var id: String { date }

    public let date: String
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let cacheCreationTokens: Int
    public let reasoningTokens: Int
    public let totalTokens: Int
    public let totalCostUSD: Double?
    public let modelBreakdowns: [ModelCostBreakdown]

    public init(
        date: String,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        cacheCreationTokens: Int = 0,
        reasoningTokens: Int = 0,
        totalTokens: Int = 0,
        totalCostUSD: Double? = nil,
        modelBreakdowns: [ModelCostBreakdown] = []
    ) {
        self.date = date
        self.inputTokens = max(0, inputTokens)
        self.outputTokens = max(0, outputTokens)
        self.cacheReadTokens = max(0, cacheReadTokens)
        self.cacheCreationTokens = max(0, cacheCreationTokens)
        self.reasoningTokens = max(0, reasoningTokens)
        self.totalTokens = max(0, totalTokens)
        self.totalCostUSD = totalCostUSD
        self.modelBreakdowns = modelBreakdowns
    }

    public var hasUsage: Bool {
        totalTokens > 0 || (totalCostUSD ?? 0) > 0
    }
}

/// Project-level aggregated usage attributed from local session directories.
public struct ProjectCostSummary: Identifiable, Equatable, Codable, Sendable {
    public var id: String { path.isEmpty ? name : path }

    public let name: String
    public let path: String
    public let totalCostUSD: Double?
    public let totalTokens: Int
    public let modelBreakdowns: [ModelCostBreakdown]

    public init(
        name: String,
        path: String,
        totalCostUSD: Double? = nil,
        totalTokens: Int = 0,
        modelBreakdowns: [ModelCostBreakdown] = []
    ) {
        self.name = name
        self.path = path
        self.totalCostUSD = totalCostUSD
        self.totalTokens = max(0, totalTokens)
        self.modelBreakdowns = modelBreakdowns
    }
}

/// Multi-day aggregated cost, token, and average-cost summary for one model within a provider.
public struct AggregatedModelCost: Identifiable, Equatable, Codable, Sendable {
    public var id: String { modelName }

    public let modelName: String
    public let totalCostUSD: Double?
    public let totalTokens: Int
    public let activeDaysCount: Int
    public let hasUnpricedUsage: Bool
    public let costShareFraction: Double
    public let tokenShareFraction: Double

    public init(
        modelName: String,
        totalCostUSD: Double?,
        totalTokens: Int,
        activeDaysCount: Int,
        hasUnpricedUsage: Bool,
        costShareFraction: Double,
        tokenShareFraction: Double
    ) {
        self.modelName = modelName
        self.totalCostUSD = totalCostUSD
        self.totalTokens = max(0, totalTokens)
        self.activeDaysCount = max(0, activeDaysCount)
        self.hasUnpricedUsage = hasUnpricedUsage
        self.costShareFraction = max(0, min(1, costShareFraction))
        self.tokenShareFraction = max(0, min(1, tokenShareFraction))
    }

    /// Average estimated cost per active day this model was used.
    public var averageDailyCostUSD: Double? {
        guard let totalCostUSD, activeDaysCount > 0 else { return nil }
        return totalCostUSD / Double(activeDaysCount)
    }

    /// Average effective cost per 1M tokens across all usage of this model.
    public var costPerMillionTokensUSD: Double? {
        guard let totalCostUSD, totalTokens > 0 else { return nil }
        return totalCostUSD / (Double(totalTokens) / 1_000_000.0)
    }
}

/// A single calendar day slot in the 30-day stacked bar chart timeline.
public struct DailyChartSlot: Identifiable, Equatable, Sendable {
    public var id: String { dateString }

    public let dateString: String
    public let date: Date
    public let entry: DailyCostEntry?

    public init(dateString: String, date: Date, entry: DailyCostEntry?) {
        self.dateString = dateString
        self.date = date
        self.entry = entry
    }

    public var totalCostUSD: Double {
        entry?.totalCostUSD ?? 0
    }

    public var totalTokens: Int {
        entry?.totalTokens ?? 0
    }

    public var hasUsage: Bool {
        entry?.hasUsage ?? false
    }
}

/// Time-bucketing granularity selector for the provider cost/token history bar chart.
public enum CostChartGranularity: String, CaseIterable, Identifiable, Codable, Sendable {
    case day = "Day"
    case week = "Week"
    case month = "Month"

    public var id: String { rawValue }
}

/// Normalized bar-chart bucket representing one day, week, or calendar month.
public struct CostChartBucket: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let detailTitle: String
    public let startDate: Date
    public let endDate: Date
    public let totalCostUSD: Double?
    public let totalTokens: Int
    public let activeDaysCount: Int
    public let modelBreakdowns: [ModelCostBreakdown]

    public init(
        id: String,
        label: String,
        detailTitle: String,
        startDate: Date,
        endDate: Date,
        totalCostUSD: Double? = nil,
        totalTokens: Int = 0,
        activeDaysCount: Int = 0,
        modelBreakdowns: [ModelCostBreakdown] = []
    ) {
        self.id = id
        self.label = label
        self.detailTitle = detailTitle
        self.startDate = startDate
        self.endDate = endDate
        self.totalCostUSD = totalCostUSD
        self.totalTokens = max(0, totalTokens)
        self.activeDaysCount = max(0, activeDaysCount)
        self.modelBreakdowns = modelBreakdowns
    }

    public var hasUsage: Bool {
        totalTokens > 0 || (totalCostUSD ?? 0) > 0
    }
}

/// Complete local token and estimated API-rate cost snapshot for a provider.
public struct ProviderCostSnapshot: Identifiable, Equatable, Codable, Sendable {
    public var id: String { providerID.rawValue }

    public let providerID: ProviderID
    public let source: String
    public let currencyCode: String
    public let provenance: String?
    public let historyDays: Int
    public let historyLabel: String
    public let todayCostUSD: Double?
    public let todayTokens: Int?
    public let last30DaysCostUSD: Double?
    public let last30DaysTokens: Int?
    public let allTimeCostUSD: Double?
    public let allTimeTokens: Int?
    public let daily: [DailyCostEntry]
    public let projects: [ProjectCostSummary]
    public let coverage: CostCoverage?
    public let updatedAt: Date?

    public init(
        providerID: ProviderID,
        source: String = "local",
        currencyCode: String = "USD",
        provenance: String? = nil,
        historyDays: Int = 30,
        historyLabel: String = "Last 30 days",
        todayCostUSD: Double? = nil,
        todayTokens: Int? = nil,
        last30DaysCostUSD: Double? = nil,
        last30DaysTokens: Int? = nil,
        allTimeCostUSD: Double? = nil,
        allTimeTokens: Int? = nil,
        daily: [DailyCostEntry] = [],
        projects: [ProjectCostSummary] = [],
        coverage: CostCoverage? = nil,
        updatedAt: Date? = nil
    ) {
        self.providerID = providerID
        self.source = source
        self.currencyCode = currencyCode
        self.provenance = provenance
        self.historyDays = max(1, historyDays)
        self.historyLabel = historyLabel
        self.todayCostUSD = todayCostUSD
        self.todayTokens = todayTokens
        self.last30DaysCostUSD = last30DaysCostUSD
        self.last30DaysTokens = last30DaysTokens
        self.allTimeCostUSD = allTimeCostUSD
        self.allTimeTokens = allTimeTokens
        self.daily = daily
        self.projects = projects
        self.coverage = coverage
        self.updatedAt = updatedAt
    }

    /// Total estimated cost across the 30-day window, falling back to summing priced daily entries.
    public var resolvedTotalCostUSD: Double? {
        if let last30DaysCostUSD {
            return last30DaysCostUSD
        }
        let pricedCosts = daily.compactMap(\.totalCostUSD)
        guard !pricedCosts.isEmpty else { return nil }
        return pricedCosts.reduce(0, +)
    }

    /// Total tokens across the 30-day window, falling back to summing daily entries.
    public var resolvedTotalTokens: Int {
        if let last30DaysTokens {
            return max(0, last30DaysTokens)
        }
        return daily.reduce(0) { $0 + $1.totalTokens }
    }

    /// Total estimated cost across all retrieved history, falling back to priced daily entries or 30d total.
    public var resolvedAllTimeCostUSD: Double? {
        if let allTimeCostUSD {
            return allTimeCostUSD
        }
        let pricedCosts = daily.compactMap(\.totalCostUSD)
        if !pricedCosts.isEmpty {
            return pricedCosts.reduce(0, +)
        }
        return last30DaysCostUSD
    }

    /// Total tokens across all retrieved history, falling back to summing daily entries or 30d total.
    public var resolvedAllTimeTokens: Int {
        if let allTimeTokens {
            return max(0, allTimeTokens)
        }
        if !daily.isEmpty {
            return daily.reduce(0) { $0 + $1.totalTokens }
        }
        return max(0, last30DaysTokens ?? 0)
    }

    /// Number of distinct days with recorded usage.
    public var activeDaysCount: Int {
        daily.filter(\.hasUsage).count
    }

    /// Average estimated daily cost across days that had recorded usage.
    public var averageDailyCostUSD: Double? {
        guard let total = resolvedTotalCostUSD, activeDaysCount > 0 else { return nil }
        return total / Double(activeDaysCount)
    }

    /// Effective blended cost per 1M tokens across the reporting window.
    public var costPerMillionTokensUSD: Double? {
        guard let total = resolvedTotalCostUSD, resolvedTotalTokens > 0 else { return nil }
        return total / (Double(resolvedTotalTokens) / 1_000_000.0)
    }

    /// Most recent day with recorded usage, if any.
    public var latestActiveDay: DailyCostEntry? {
        daily.last(where: \.hasUsage) ?? daily.last
    }

    /// Aggregates per-model cost, token, active day count, and share across all daily breakdowns.
    public var aggregatedModelSummaries: [AggregatedModelCost] {
        Self.aggregateModels(from: daily)
    }

    /// Aggregates per-model cost, token, active day count, and share within `[startDate, endDate]`.
    public func aggregatedModelSummaries(
        from startDate: Date,
        to endDate: Date,
        calendar: Calendar = .current
    ) -> [AggregatedModelCost] {
        let startKey = QuotaFormatter.isoDateString(from: calendar.startOfDay(for: startDate), calendar: calendar)
        let endKey = QuotaFormatter.isoDateString(from: calendar.startOfDay(for: endDate), calendar: calendar)
        let scoped = daily.filter { $0.date >= startKey && $0.date <= endKey }
        return Self.aggregateModels(from: scoped)
    }

    private static func aggregateModels(from entries: [DailyCostEntry]) -> [AggregatedModelCost] {
        struct ModelAccumulator {
            var totalCost: Double = 0
            var hasPricedEntry = false
            var hasUnpricedUsage = false
            var totalTokens = 0
            var activeDates: Set<String> = []
        }

        var accumulators: [String: ModelAccumulator] = [:]

        for entry in entries {
            for breakdown in entry.modelBreakdowns {
                let name = breakdown.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { continue }

                var acc = accumulators[name, default: ModelAccumulator()]
                acc.totalTokens += breakdown.totalTokens

                if let cost = breakdown.costUSD {
                    acc.totalCost += cost
                    acc.hasPricedEntry = true
                } else if breakdown.totalTokens > 0 {
                    acc.hasUnpricedUsage = true
                }

                if breakdown.totalTokens > 0 || (breakdown.costUSD ?? 0) > 0 {
                    acc.activeDates.insert(entry.date)
                }
                accumulators[name] = acc
            }
        }

        guard !accumulators.isEmpty else { return [] }

        let grandTotalCost = accumulators.values
            .filter(\.hasPricedEntry)
            .reduce(0.0) { $0 + $1.totalCost }
        let grandTotalTokens = accumulators.values.reduce(0) { $0 + $1.totalTokens }

        let models = accumulators.map { modelName, acc -> AggregatedModelCost in
            let resolvedCost: Double? = acc.hasPricedEntry ? acc.totalCost : nil
            let tokenShare = grandTotalTokens > 0
                ? Double(acc.totalTokens) / Double(grandTotalTokens)
                : 0
            let costShare: Double
            if grandTotalCost > 0, let resolvedCost {
                costShare = resolvedCost / grandTotalCost
            } else if grandTotalCost == 0 {
                costShare = tokenShare
            } else {
                costShare = 0
            }

            return AggregatedModelCost(
                modelName: modelName,
                totalCostUSD: resolvedCost,
                totalTokens: acc.totalTokens,
                activeDaysCount: acc.activeDates.count,
                hasUnpricedUsage: acc.hasUnpricedUsage,
                costShareFraction: costShare,
                tokenShareFraction: tokenShare
            )
        }

        return models.sorted { lhs, rhs in
            let leftCost = lhs.totalCostUSD ?? -1
            let rightCost = rhs.totalCostUSD ?? -1
            if abs(leftCost - rightCost) > 1e-9 {
                return leftCost > rightCost
            }
            if lhs.totalTokens != rhs.totalTokens {
                return lhs.totalTokens > rhs.totalTokens
            }
            return lhs.modelName.localizedCaseInsensitiveCompare(rhs.modelName) == .orderedAscending
        }
    }

    /// Builds a contiguous calendar timeline ending on `max(referenceDate, latestDailyDate)`
    /// so every day in the window renders at its true proportional position.
    public func calendarTimeline(
        endingOn referenceDate: Date = Date(),
        days: Int? = nil,
        calendar: Calendar = .current
    ) -> [DailyChartSlot] {
        // `--period all` payloads report large sentinel `historyDays` values; keep Day clamped to 30d unless overridden.
        let defaultSpan = min(30, max(1, historyDays))
        let span = max(1, days ?? defaultSpan)

        var entriesByDate: [String: DailyCostEntry] = [:]
        var latestDailyDate: Date?

        for entry in daily {
            entriesByDate[entry.date] = entry
            if let parsed = QuotaFormatter.parseISODate(entry.date, calendar: calendar) {
                let dayStart = calendar.startOfDay(for: parsed)
                if let currentMax = latestDailyDate {
                    if dayStart > currentMax {
                        latestDailyDate = dayStart
                    }
                } else {
                    latestDailyDate = dayStart
                }
            }
        }

        let referenceDay = calendar.startOfDay(for: referenceDate)
        let endDate: Date
        if let latestDailyDate, latestDailyDate > referenceDay {
            endDate = latestDailyDate
        } else {
            endDate = referenceDay
        }

        var slots: [DailyChartSlot] = []
        slots.reserveCapacity(span)

        for offset in stride(from: -(span - 1), through: 0, by: 1) {
            guard let date = calendar.date(byAdding: .day, value: offset, to: endDate) else {
                continue
            }
            let dayString = QuotaFormatter.isoDateString(from: date, calendar: calendar)
            slots.append(
                DailyChartSlot(
                    dateString: dayString,
                    date: date,
                    entry: entriesByDate[dayString]
                )
            )
        }

        return slots
    }

    /// Groups recorded usage into 30-day daily bars, or full-history Monday-start weekly / monthly buckets.
    public func chartBuckets(
        granularity: CostChartGranularity,
        endingOn referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [CostChartBucket] {
        switch granularity {
        case .day:
            let timeline = calendarTimeline(endingOn: referenceDate, calendar: calendar)
            return timeline.map { slot in
                let label = QuotaFormatter.shortDayLabel(from: slot.date, calendar: calendar)
                return CostChartBucket(
                    id: slot.dateString,
                    label: label,
                    detailTitle: label,
                    startDate: slot.date,
                    endDate: slot.date,
                    totalCostUSD: slot.entry?.totalCostUSD,
                    totalTokens: slot.totalTokens,
                    activeDaysCount: slot.hasUsage ? 1 : 0,
                    modelBreakdowns: slot.entry?.modelBreakdowns ?? []
                )
            }

        case .week:
            var parsedEntriesByDay: [Date: DailyCostEntry] = [:]
            var parsedDates: [Date] = []

            for entry in daily {
                if let parsed = QuotaFormatter.parseISODate(entry.date, calendar: calendar) {
                    let dayStart = calendar.startOfDay(for: parsed)
                    parsedDates.append(dayStart)
                    parsedEntriesByDay[dayStart] = entry
                }
            }

            let referenceDay = calendar.startOfDay(for: referenceDate)
            let endDate = max(parsedDates.max() ?? referenceDay, referenceDay)
            let timeline30Start = calendar.date(byAdding: .day, value: -29, to: endDate) ?? endDate
            let earliestCandidate = min(parsedDates.min() ?? timeline30Start, timeline30Start)

            let endWeekMonday = Self.mondayStart(of: endDate, calendar: calendar)
            let min52WeekMonday = calendar.date(byAdding: .day, value: -(51 * 7), to: endWeekMonday) ?? endWeekMonday
            let rawFirstWeekMonday = Self.mondayStart(of: earliestCandidate, calendar: calendar)
            let firstWeekMonday = max(rawFirstWeekMonday, min52WeekMonday)
            let cappedSpanStart = max(earliestCandidate, firstWeekMonday)

            var buckets: [CostChartBucket] = []
            var cursorMonday = firstWeekMonday
            while cursorMonday <= endWeekMonday {
                let weekEndSunday = calendar.date(byAdding: .day, value: 6, to: cursorMonday) ?? cursorMonday
                let bucketStart = max(cursorMonday, cappedSpanStart)
                let bucketEnd = min(weekEndSunday, endDate)

                var weekEntries: [DailyCostEntry] = []
                var dayCursor = bucketStart
                while dayCursor <= bucketEnd {
                    if let entry = parsedEntriesByDay[dayCursor] {
                        weekEntries.append(entry)
                    }
                    guard let nextDay = calendar.date(byAdding: .day, value: 1, to: dayCursor) else { break }
                    dayCursor = nextDay
                }

                let pricedCosts = weekEntries.compactMap(\.totalCostUSD)
                let totalCost = pricedCosts.isEmpty ? nil : pricedCosts.reduce(0, +)
                let totalTokens = weekEntries.reduce(0) { $0 + $1.totalTokens }
                let activeDaysCount = weekEntries.filter(\.hasUsage).count
                let startLabel = QuotaFormatter.shortDayLabel(from: bucketStart, calendar: calendar)
                let endLabel = QuotaFormatter.shortDayLabel(from: bucketEnd, calendar: calendar)
                let detailTitle = startLabel == endLabel ? startLabel : "\(startLabel) – \(endLabel)"

                buckets.append(
                    CostChartBucket(
                        id: "week:\(QuotaFormatter.isoDateString(from: cursorMonday, calendar: calendar))",
                        label: startLabel,
                        detailTitle: detailTitle,
                        startDate: bucketStart,
                        endDate: bucketEnd,
                        totalCostUSD: totalCost,
                        totalTokens: totalTokens,
                        activeDaysCount: activeDaysCount,
                        modelBreakdowns: Self.mergeModelBreakdowns(from: weekEntries)
                    )
                )

                guard let nextMonday = calendar.date(byAdding: .day, value: 7, to: cursorMonday) else {
                    break
                }
                cursorMonday = nextMonday
            }
            return buckets

        case .month:
            var entriesByMonthKey: [String: [DailyCostEntry]] = [:]
            var parsedDates: [Date] = []

            for entry in daily {
                if let parsed = QuotaFormatter.parseISODate(entry.date, calendar: calendar) {
                    let dayStart = calendar.startOfDay(for: parsed)
                    parsedDates.append(dayStart)
                    entriesByMonthKey[QuotaFormatter.monthKeyString(from: dayStart, calendar: calendar), default: []].append(entry)
                } else if entry.date.count >= 7 {
                    let prefixKey = String(entry.date.prefix(7))
                    entriesByMonthKey[prefixKey, default: []].append(entry)
                }
            }

            let referenceDay = calendar.startOfDay(for: referenceDate)
            let endDate = max(parsedDates.max() ?? referenceDay, referenceDay)
            let timeline30Start = calendar.date(byAdding: .day, value: -29, to: endDate) ?? endDate
            let earliestDate = min(parsedDates.min() ?? timeline30Start, timeline30Start)

            guard let rawStartMonth = Self.startOfMonth(for: earliestDate, calendar: calendar),
                  let endMonth = Self.startOfMonth(for: endDate, calendar: calendar) else {
                return []
            }

            let min24MonthStart = calendar.date(byAdding: .month, value: -23, to: endMonth) ?? rawStartMonth
            let startMonth = max(rawStartMonth, min24MonthStart)

            var monthStarts: [Date] = []
            var cursor = startMonth
            while cursor <= endMonth {
                monthStarts.append(cursor)
                guard let nextMonth = calendar.date(byAdding: .month, value: 1, to: cursor) else {
                    break
                }
                cursor = nextMonth
            }

            let spansMultipleYears: Bool = {
                guard let first = monthStarts.first, let last = monthStarts.last else { return false }
                return calendar.component(.year, from: first) != calendar.component(.year, from: last)
            }()

            return monthStarts.map { monthStart in
                let key = QuotaFormatter.monthKeyString(from: monthStart, calendar: calendar)
                let entries = entriesByMonthKey[key] ?? []
                let pricedCosts = entries.compactMap(\.totalCostUSD)
                let totalCost = pricedCosts.isEmpty ? nil : pricedCosts.reduce(0, +)
                let totalTokens = entries.reduce(0) { $0 + $1.totalTokens }
                let activeDaysCount = entries.filter(\.hasUsage).count
                let rawMonthEnd = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: monthStart) ?? monthStart
                let monthEnd = min(rawMonthEnd, endDate)

                return CostChartBucket(
                    id: "month:\(key)",
                    label: QuotaFormatter.shortMonthLabel(from: monthStart, includeYear: spansMultipleYears, calendar: calendar),
                    detailTitle: QuotaFormatter.monthYearLabel(from: monthStart, calendar: calendar),
                    startDate: monthStart,
                    endDate: monthEnd,
                    totalCostUSD: totalCost,
                    totalTokens: totalTokens,
                    activeDaysCount: activeDaysCount,
                    modelBreakdowns: Self.mergeModelBreakdowns(from: entries)
                )
            }
        }
    }

    private static func mondayStart(of date: Date, calendar: Calendar) -> Date {
        let dayStart = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: dayStart)
        let daysFromMonday = (weekday - 2 + 7) % 7
        return calendar.date(byAdding: .day, value: -daysFromMonday, to: dayStart) ?? dayStart
    }

    private static func startOfMonth(for date: Date, calendar: Calendar) -> Date? {
        let comps = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: comps)
    }

    private static func mergeModelBreakdowns(from entries: [DailyCostEntry]) -> [ModelCostBreakdown] {
        struct ModelAccumulator {
            var totalTokens = 0
            var totalCost = 0.0
            var hasPriced = false
        }

        var accumulators: [String: ModelAccumulator] = [:]
        for entry in entries {
            for breakdown in entry.modelBreakdowns {
                let name = breakdown.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { continue }
                var acc = accumulators[name, default: ModelAccumulator()]
                acc.totalTokens += breakdown.totalTokens
                if let cost = breakdown.costUSD {
                    acc.totalCost += cost
                    acc.hasPriced = true
                }
                accumulators[name] = acc
            }
        }

        return accumulators.map { name, acc in
            ModelCostBreakdown(
                modelName: name,
                totalTokens: acc.totalTokens,
                costUSD: acc.hasPriced ? acc.totalCost : nil
            )
        }.sorted { lhs, rhs in
            let leftCost = lhs.costUSD ?? -1
            let rightCost = rhs.costUSD ?? -1
            if abs(leftCost - rightCost) > 1e-9 {
                return leftCost > rightCost
            }
            if lhs.totalTokens != rhs.totalTokens {
                return lhs.totalTokens > rhs.totalTokens
            }
            return lhs.modelName.localizedCaseInsensitiveCompare(rhs.modelName) == .orderedAscending
        }
    }

    /// Computes a 30-day pool-scoped cost summary (`"default"` for single-pool providers, `"gemini"` / `"3p"` for Antigravity).
    public func poolCostSummary(
        for poolID: String,
        todayDateString: String? = nil
    ) -> PoolCostSummary? {
        let resolvedTodayString: String
        if let todayDateString, !todayDateString.isEmpty {
            resolvedTodayString = todayDateString
        } else {
            resolvedTodayString = QuotaFormatter.isoDateString(from: Date())
        }

        let cutoffDateString: String? = QuotaFormatter.parseISODate(resolvedTodayString).flatMap { todayDate in
            Calendar(identifier: .gregorian).date(byAdding: .day, value: -29, to: todayDate).map {
                QuotaFormatter.isoDateString(from: $0)
            }
        }
        let recentDaily = daily.filter { entry in
            guard let cutoffDateString else { return true }
            return entry.date >= cutoffDateString && entry.date <= resolvedTodayString
        }

        if poolID == "default" {
            let totalCost = resolvedTotalCostUSD
            let totalTokens = resolvedTotalTokens
            guard totalCost != nil || totalTokens > 0 else { return nil }
            let todayCost = todayCostUSD ?? daily.first(where: { $0.date == resolvedTodayString })?.totalCostUSD
            let recentActiveDays = recentDaily.filter(\.hasUsage).count
            let avgDays = recentActiveDays > 0 ? recentActiveDays : activeDaysCount
            let avgCost = (totalCost != nil && avgDays > 0) ? totalCost! / Double(avgDays) : nil
            return PoolCostSummary(
                todayCostUSD: todayCost,
                totalCostUSD: totalCost,
                totalTokens: totalTokens,
                averageDailyCostUSD: avgCost,
                currencyCode: currencyCode
            )
        }

        guard providerID == .antigravity, poolID == "gemini" || poolID == "3p" else {
            return nil
        }

        let targetThirdParty = (poolID == "3p")
        var totalCost = 0.0
        var hasPricedEntry = false
        var totalTokens = 0
        var todayCost = 0.0
        var hasTodayPriced = false
        var activeDates: Set<String> = []

        for entry in recentDaily {
            for breakdown in entry.modelBreakdowns where Self.isThirdPartyModel(breakdown.modelName) == targetThirdParty {
                totalTokens += breakdown.totalTokens
                if let cost = breakdown.costUSD {
                    totalCost += cost
                    hasPricedEntry = true
                    if entry.date == resolvedTodayString {
                        todayCost += cost
                        hasTodayPriced = true
                    }
                }
                if breakdown.totalTokens > 0 || (breakdown.costUSD ?? 0) > 0 {
                    activeDates.insert(entry.date)
                }
            }
        }

        let avgDaily = (hasPricedEntry && !activeDates.isEmpty)
            ? totalCost / Double(activeDates.count)
            : nil
        let resolvedPoolTotalCost: Double? = hasPricedEntry ? totalCost : (totalTokens == 0 ? 0.0 : nil)

        return PoolCostSummary(
            todayCostUSD: hasTodayPriced ? todayCost : nil,
            totalCostUSD: resolvedPoolTotalCost,
            totalTokens: totalTokens,
            averageDailyCostUSD: avgDaily,
            currencyCode: currencyCode
        )
    }

    private static func isThirdPartyModel(_ modelName: String) -> Bool {
        let lower = modelName.lowercased()
        if lower.contains("gemini") {
            return false
        }
        let thirdPartyMarkers = ["claude", "gpt", "codex", "sonnet", "opus", "haiku", "fable", "o1", "o3", "o4"]
        return thirdPartyMarkers.contains(where: { lower.contains($0) })
    }

    /// Estimates costs for any unpriced model breakdowns using the parametric pricing catalog,
    /// leaving already-priced breakdowns unchanged.
    public func fillingMissingCosts(
        using catalog: ParametricCatalog = ParametricCatalogStore.shared.activeCatalog,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> ProviderCostSnapshot {
        guard !daily.isEmpty else { return self }

        let todayKey = QuotaFormatter.isoDateString(from: referenceDate, calendar: calendar)
        let cutoff30dKey = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: referenceDate))
            .map { QuotaFormatter.isoDateString(from: $0, calendar: calendar) }

        var anyDayUpdated = false
        var addedTodayCost = 0.0
        var added30dCost = 0.0
        var addedAllTimeCost = 0.0

        let updatedDaily: [DailyCostEntry] = daily.map { entry in
            guard !entry.modelBreakdowns.isEmpty else { return entry }

            let bucketSum = entry.inputTokens
                + entry.cacheReadTokens
                + entry.cacheCreationTokens
                + entry.outputTokens
            let effectiveOutputTokens = entry.outputTokens > 0 ? entry.outputTokens : entry.reasoningTokens
            let dayDenominator = max(entry.totalTokens, bucketSum)

            var entryChanged = false
            var addedEntryCost = 0.0

            let updatedBreakdowns: [ModelCostBreakdown] = entry.modelBreakdowns.map { breakdown in
                guard breakdown.costUSD == nil, breakdown.totalTokens > 0 else {
                    return breakdown
                }

                let estimatedCost: Double?
                if entry.modelBreakdowns.count == 1 && (bucketSum > 0 || entry.reasoningTokens > 0) {
                    estimatedCost = catalog.estimateCostUSD(
                        modelName: breakdown.modelName,
                        inputTokens: entry.inputTokens,
                        cacheReadTokens: entry.cacheReadTokens,
                        cacheWriteTokens: entry.cacheCreationTokens,
                        outputTokens: effectiveOutputTokens
                    )
                } else if bucketSum > 0 && dayDenominator > 0 {
                    let share = min(1.0, max(0.0, Double(breakdown.totalTokens) / Double(dayDenominator)))
                    estimatedCost = catalog.estimateCostUSD(
                        modelName: breakdown.modelName,
                        inputTokens: Int((Double(entry.inputTokens) * share).rounded()),
                        cacheReadTokens: Int((Double(entry.cacheReadTokens) * share).rounded()),
                        cacheWriteTokens: Int((Double(entry.cacheCreationTokens) * share).rounded()),
                        outputTokens: Int((Double(effectiveOutputTokens) * share).rounded())
                    )
                } else {
                    let assumedInput = Int((Double(breakdown.totalTokens) * 0.85).rounded())
                    let assumedOutput = max(0, breakdown.totalTokens - assumedInput)
                    estimatedCost = catalog.estimateCostUSD(
                        modelName: breakdown.modelName,
                        inputTokens: assumedInput,
                        cacheReadTokens: 0,
                        cacheWriteTokens: 0,
                        outputTokens: assumedOutput
                    )
                }

                guard let estimatedCost else { return breakdown }
                entryChanged = true
                addedEntryCost += estimatedCost
                return ModelCostBreakdown(
                    modelName: breakdown.modelName,
                    totalTokens: breakdown.totalTokens,
                    costUSD: estimatedCost
                )
            }

            guard entryChanged else { return entry }
            anyDayUpdated = true

            let oldDayCost = entry.totalCostUSD
            let newDayCost: Double? = {
                let priced = updatedBreakdowns.compactMap(\.costUSD)
                guard !priced.isEmpty else { return oldDayCost }
                if let oldDayCost {
                    return max(oldDayCost, priced.reduce(0, +))
                }
                return priced.reduce(0, +)
            }()

            let deltaCost = max(0.0, (newDayCost ?? 0.0) - (oldDayCost ?? 0.0))
            let effectiveDelta = deltaCost > 0 ? deltaCost : addedEntryCost
            addedAllTimeCost += effectiveDelta
            if let cutoff30dKey, entry.date >= cutoff30dKey && entry.date <= todayKey {
                added30dCost += effectiveDelta
            } else if cutoff30dKey == nil {
                added30dCost += effectiveDelta
            }
            if entry.date == todayKey {
                addedTodayCost += effectiveDelta
            }

            return DailyCostEntry(
                date: entry.date,
                inputTokens: entry.inputTokens,
                outputTokens: entry.outputTokens,
                cacheReadTokens: entry.cacheReadTokens,
                cacheCreationTokens: entry.cacheCreationTokens,
                reasoningTokens: entry.reasoningTokens,
                totalTokens: entry.totalTokens,
                totalCostUSD: newDayCost,
                modelBreakdowns: updatedBreakdowns
            )
        }

        guard anyDayUpdated else { return self }

        let nextTodayCost: Double? = addedTodayCost > 0
            ? (todayCostUSD ?? 0) + addedTodayCost
            : todayCostUSD
        let next30dCost: Double? = added30dCost > 0
            ? (last30DaysCostUSD ?? 0) + added30dCost
            : last30DaysCostUSD
        let nextAllTimeCost: Double? = addedAllTimeCost > 0
            ? (allTimeCostUSD ?? 0) + addedAllTimeCost
            : allTimeCostUSD

        return ProviderCostSnapshot(
            providerID: providerID,
            source: source,
            currencyCode: currencyCode,
            provenance: provenance,
            historyDays: historyDays,
            historyLabel: historyLabel,
            todayCostUSD: nextTodayCost,
            todayTokens: todayTokens,
            last30DaysCostUSD: next30dCost,
            last30DaysTokens: last30DaysTokens,
            allTimeCostUSD: nextAllTimeCost,
            allTimeTokens: allTimeTokens,
            daily: updatedDaily,
            projects: projects,
            coverage: coverage,
            updatedAt: updatedAt
        )
    }
}

/// Compact pool-scoped cost summary rendered inside quota pool headers.
public struct PoolCostSummary: Equatable, Sendable {
    public let todayCostUSD: Double?
    public let totalCostUSD: Double?
    public let totalTokens: Int
    public let averageDailyCostUSD: Double?
    public let currencyCode: String

    public init(
        todayCostUSD: Double? = nil,
        totalCostUSD: Double? = nil,
        totalTokens: Int = 0,
        averageDailyCostUSD: Double? = nil,
        currencyCode: String = "USD"
    ) {
        self.todayCostUSD = todayCostUSD
        self.totalCostUSD = totalCostUSD
        self.totalTokens = max(0, totalTokens)
        self.averageDailyCostUSD = averageDailyCostUSD
        self.currencyCode = currencyCode
    }
}

/// A single provider's contribution to the aggregated multi-provider cost summary.
public struct ProviderCostContribution: Identifiable, Equatable, Sendable {
    public var id: ProviderID { providerID }

    public let providerID: ProviderID
    public let todayCostUSD: Double?
    public let totalCostUSD: Double?
    public let totalTokens: Int

    public init(
        providerID: ProviderID,
        todayCostUSD: Double? = nil,
        totalCostUSD: Double? = nil,
        totalTokens: Int = 0
    ) {
        self.providerID = providerID
        self.todayCostUSD = todayCostUSD
        self.totalCostUSD = totalCostUSD
        self.totalTokens = max(0, totalTokens)
    }
}

/// Combined today/30d cost and token totals aggregated across active providers.
public struct AggregatedCostSummary: Equatable, Sendable {
    public let currencyCode: String
    public let todayCostUSD: Double?
    public let totalCostUSD: Double?
    public let totalTokens: Int
    public let providerCount: Int
    public let contributions: [ProviderCostContribution]

    public init(
        currencyCode: String = "USD",
        todayCostUSD: Double? = nil,
        totalCostUSD: Double? = nil,
        totalTokens: Int = 0,
        providerCount: Int = 0,
        contributions: [ProviderCostContribution] = []
    ) {
        self.currencyCode = currencyCode
        self.todayCostUSD = todayCostUSD
        self.totalCostUSD = totalCostUSD
        self.totalTokens = max(0, totalTokens)
        self.providerCount = max(0, providerCount)
        self.contributions = contributions
    }

    /// Aggregates cost and token usage across `snapshots`, excluding empty entries and falling back to today's daily record.
    public static func aggregate(
        _ snapshots: [ProviderCostSnapshot],
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> AggregatedCostSummary? {
        guard !snapshots.isEmpty else { return nil }

        let todayKey = QuotaFormatter.isoDateString(from: referenceDate, calendar: calendar)

        var currencyCode: String?
        var todaySum = 0.0
        var hasTodayCost = false
        var totalSum = 0.0
        var hasTotalCost = false
        var tokenSum = 0
        var contributions: [ProviderCostContribution] = []

        for snapshot in snapshots {
            let todayCost = snapshot.todayCostUSD ?? snapshot.daily.first(where: { $0.date == todayKey })?.totalCostUSD
            let totalCost = snapshot.resolvedTotalCostUSD
            let tokens = snapshot.resolvedTotalTokens

            guard (todayCost ?? 0) > 0 || (totalCost ?? 0) > 0 || tokens > 0 else {
                continue
            }

            if currencyCode == nil {
                currencyCode = snapshot.currencyCode
            }
            if let todayCost {
                todaySum += max(0, todayCost)
                hasTodayCost = true
            }
            if let totalCost {
                totalSum += max(0, totalCost)
                hasTotalCost = true
            }
            tokenSum += tokens
            contributions.append(
                ProviderCostContribution(
                    providerID: snapshot.providerID,
                    todayCostUSD: todayCost,
                    totalCostUSD: totalCost,
                    totalTokens: tokens
                )
            )
        }

        guard !contributions.isEmpty else { return nil }

        contributions.sort { lhs, rhs in
            let leftCost = lhs.totalCostUSD ?? -1
            let rightCost = rhs.totalCostUSD ?? -1
            if abs(leftCost - rightCost) > 1e-9 {
                return leftCost > rightCost
            }
            if lhs.totalTokens != rhs.totalTokens {
                return lhs.totalTokens > rhs.totalTokens
            }
            return lhs.providerID.displayName.localizedCaseInsensitiveCompare(rhs.providerID.displayName) == .orderedAscending
        }

        return AggregatedCostSummary(
            currencyCode: currencyCode ?? "USD",
            todayCostUSD: hasTodayCost ? todaySum : nil,
            totalCostUSD: hasTotalCost ? totalSum : nil,
            totalTokens: tokenSum,
            providerCount: contributions.count,
            contributions: contributions
        )
    }
}

/// Per-conversation / per-session cost and token breakdown shown in the secondary conversations popover.
public struct ConversationCostSummary: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let providerID: ProviderID
    public let title: String
    public let subtitle: String?
    public let projectName: String?
    public let primaryModel: String?
    public let modelsUsed: [String]
    public let additionalModelCount: Int
    public let modelBreakdowns: [ModelCostBreakdown]
    public let totalCostUSD: Double?
    public let totalTokens: Int
    public let inputTokens: Int?
    public let cacheReadTokens: Int?
    public let outputTokens: Int?
    public let requestCount: Int?
    public let updatedAt: Date?
    public let timestampLabel: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case providerID
        case title
        case subtitle
        case projectName
        case primaryModel
        case modelsUsed
        case additionalModelCount
        case modelBreakdowns
        case totalCostUSD
        case totalTokens
        case inputTokens
        case cacheReadTokens
        case outputTokens
        case requestCount
        case updatedAt
        case timestampLabel
    }

    public init(
        id: String,
        providerID: ProviderID,
        title: String,
        subtitle: String? = nil,
        projectName: String? = nil,
        primaryModel: String? = nil,
        modelsUsed: [String] = [],
        additionalModelCount: Int = 0,
        modelBreakdowns: [ModelCostBreakdown] = [],
        totalCostUSD: Double? = nil,
        totalTokens: Int = 0,
        inputTokens: Int? = nil,
        cacheReadTokens: Int? = nil,
        outputTokens: Int? = nil,
        requestCount: Int? = nil,
        updatedAt: Date? = nil,
        timestampLabel: String? = nil
    ) {
        self.id = id
        self.providerID = providerID
        self.title = title
        self.subtitle = subtitle
        self.projectName = projectName
        self.primaryModel = primaryModel
        self.modelsUsed = modelsUsed
        self.additionalModelCount = max(0, additionalModelCount)
        self.modelBreakdowns = modelBreakdowns
        self.totalCostUSD = totalCostUSD
        self.totalTokens = max(0, totalTokens)
        self.inputTokens = inputTokens
        self.cacheReadTokens = cacheReadTokens
        self.outputTokens = outputTokens
        self.requestCount = requestCount
        self.updatedAt = updatedAt
        self.timestampLabel = timestampLabel
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.providerID = try container.decode(ProviderID.self, forKey: .providerID)
        self.title = try container.decode(String.self, forKey: .title)
        self.subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle)
        self.projectName = try container.decodeIfPresent(String.self, forKey: .projectName)
        self.primaryModel = try container.decodeIfPresent(String.self, forKey: .primaryModel)
        self.modelsUsed = try container.decodeIfPresent([String].self, forKey: .modelsUsed) ?? []
        self.additionalModelCount = max(0, try container.decodeIfPresent(Int.self, forKey: .additionalModelCount) ?? 0)
        self.modelBreakdowns = try container.decodeIfPresent([ModelCostBreakdown].self, forKey: .modelBreakdowns) ?? []
        self.totalCostUSD = try container.decodeIfPresent(Double.self, forKey: .totalCostUSD)
        self.totalTokens = max(0, try container.decodeIfPresent(Int.self, forKey: .totalTokens) ?? 0)
        self.inputTokens = try container.decodeIfPresent(Int.self, forKey: .inputTokens)
        self.cacheReadTokens = try container.decodeIfPresent(Int.self, forKey: .cacheReadTokens)
        self.outputTokens = try container.decodeIfPresent(Int.self, forKey: .outputTokens)
        self.requestCount = try container.decodeIfPresent(Int.self, forKey: .requestCount)
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        self.timestampLabel = try container.decodeIfPresent(String.self, forKey: .timestampLabel)
    }

    /// Returns true if the conversation used the specified model name (case-insensitive).
    public func matchesModel(_ modelName: String) -> Bool {
        let target = modelName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return true }
        if let primaryModel, primaryModel.lowercased() == target {
            return true
        }
        return modelsUsed.contains { $0.lowercased() == target }
    }
}
