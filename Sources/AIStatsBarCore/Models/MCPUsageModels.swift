import Foundation

/// Aggregated invocation count for a single tool exposed by an MCP server.
public struct MCPToolCallCount: Identifiable, Equatable, Codable, Sendable {
    public let toolName: String
    public let callCount: Int
    public let summary: String?

    public var id: String { toolName }

    public init(toolName: String, callCount: Int, summary: String? = nil) {
        self.toolName = toolName
        self.callCount = max(0, callCount)
        self.summary = summary
    }
}

/// Observed and/or configured MCP server activity for a single AI provider.
public struct MCPServerUsage: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let providerID: ProviderID
    public let serverName: String
    public let displayName: String
    public let callCount: Int
    public let sessionCount: Int
    public let topTools: [MCPToolCallCount]
    public let lastUsedAt: Date?
    public let isConfigured: Bool
    public let isActiveSession: Bool
    public let summary: String?

    public var hasObservedUsage: Bool { callCount > 0 }

    public init(
        providerID: ProviderID,
        serverName: String,
        displayName: String,
        callCount: Int,
        sessionCount: Int,
        topTools: [MCPToolCallCount] = [],
        lastUsedAt: Date? = nil,
        isConfigured: Bool = false,
        isActiveSession: Bool = false,
        summary: String? = nil
    ) {
        self.id = "\(providerID.rawValue):\(serverName.lowercased())"
        self.providerID = providerID
        self.serverName = serverName
        self.displayName = displayName
        self.callCount = max(0, callCount)
        self.sessionCount = max(0, sessionCount)
        self.topTools = topTools
        self.lastUsedAt = lastUsedAt
        self.isConfigured = isConfigured
        self.isActiveSession = isActiveSession
        self.summary = summary
    }
}

/// Aggregated MCP calls recorded on a single calendar day ("YYYY-MM-DD").
public struct DailyMCPUsageEntry: Identifiable, Equatable, Codable, Sendable {
    public let date: String
    public let totalCalls: Int
    public let callsByServer: [String: Int]

    public var id: String { date }
    public var hasUsage: Bool { totalCalls > 0 }

    public init(date: String, totalCalls: Int, callsByServer: [String: Int]) {
        self.date = date
        self.totalCalls = max(0, totalCalls)
        self.callsByServer = callsByServer
    }
}

/// A single local calendar day slot in the 30-day stacked MCP bar chart timeline.
public struct DailyMCPChartSlot: Identifiable, Equatable, Sendable {
    public let dateString: String
    public let entry: DailyMCPUsageEntry?

    public var id: String { dateString }
    public var totalCalls: Int { entry?.totalCalls ?? 0 }
    public var hasUsage: Bool { totalCalls > 0 }

    public init(dateString: String, entry: DailyMCPUsageEntry?) {
        self.dateString = dateString
        self.entry = entry
    }
}

/// Semantic category grouping native built-in tools across different AI providers.
public enum BuiltInToolCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case shell
    case files
    case web
    case agents
    case other

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .shell:
            return "Shell"
        case .files:
            return "Files"
        case .web:
            return "Web"
        case .agents:
            return "Agents"
        case .other:
            return "Other"
        }
    }

    public var symbolName: String {
        switch self {
        case .shell:
            return "terminal"
        case .files:
            return "doc.text"
        case .web:
            return "globe"
        case .agents:
            return "sparkles"
        case .other:
            return "wrench.and.screwdriver"
        }
    }

    public var summary: String {
        switch self {
        case .shell:
            return "Shell commands, terminal execution, and background tasks"
        case .files:
            return "Reading, editing, searching, and patching local files"
        case .web:
            return "Web search and fetching external URLs or docs"
        case .agents:
            return "Subagents, workflows, skills, and planning mode"
        case .other:
            return "Auxiliary built-in provider tools and utilities"
        }
    }
}

/// Aggregated built-in tool activity for a single semantic category and AI provider.
public struct BuiltInToolCategoryUsage: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let providerID: ProviderID
    public let category: BuiltInToolCategory
    public let callCount: Int
    public let sessionCount: Int
    public let topTools: [MCPToolCallCount]
    public let lastUsedAt: Date?
    public let isActiveSession: Bool

    public var hasObservedUsage: Bool { callCount > 0 }

    public init(
        providerID: ProviderID,
        category: BuiltInToolCategory,
        callCount: Int,
        sessionCount: Int,
        topTools: [MCPToolCallCount] = [],
        lastUsedAt: Date? = nil,
        isActiveSession: Bool = false
    ) {
        self.id = "\(providerID.rawValue):builtin:\(category.rawValue)"
        self.providerID = providerID
        self.category = category
        self.callCount = max(0, callCount)
        self.sessionCount = max(0, sessionCount)
        self.topTools = topTools
        self.lastUsedAt = lastUsedAt
        self.isActiveSession = isActiveSession
    }
}

/// Aggregated built-in tool calls recorded on a single calendar day ("YYYY-MM-DD").
public struct DailyBuiltInUsageEntry: Identifiable, Equatable, Codable, Sendable {
    public let date: String
    public let totalCalls: Int
    public let callsByCategory: [String: Int]

    public var id: String { date }
    public var hasUsage: Bool { totalCalls > 0 }

    public init(date: String, totalCalls: Int, callsByCategory: [String: Int]) {
        self.date = date
        self.totalCalls = max(0, totalCalls)
        self.callsByCategory = callsByCategory
    }
}

/// A single local calendar day slot in the 30-day stacked built-in tool bar chart timeline.
public struct DailyBuiltInChartSlot: Identifiable, Equatable, Sendable {
    public let dateString: String
    public let entry: DailyBuiltInUsageEntry?

    public var id: String { dateString }
    public var totalCalls: Int { entry?.totalCalls ?? 0 }
    public var hasUsage: Bool { totalCalls > 0 }

    public init(dateString: String, entry: DailyBuiltInUsageEntry?) {
        self.dateString = dateString
        self.entry = entry
    }
}

/// A single local calendar day slot combining MCP calls and built-in tool calls.
public struct DailyCombinedToolChartSlot: Identifiable, Equatable, Sendable {
    public let dateString: String
    public let mcpCalls: Int
    public let builtInCalls: Int

    public var id: String { dateString }
    public var totalCalls: Int { mcpCalls + builtInCalls }
    public var hasUsage: Bool { totalCalls > 0 }

    public init(dateString: String, mcpCalls: Int, builtInCalls: Int) {
        self.dateString = dateString
        self.mcpCalls = max(0, mcpCalls)
        self.builtInCalls = max(0, builtInCalls)
    }
}

/// Time-bucketing granularity selector for the MCP & Built-in Tools detail panel.
public enum ToolChartGranularity: String, CaseIterable, Identifiable, Codable, Sendable {
    case thisSession = "This Session"
    case day = "Day"
    case week = "Week"
    case month = "Month"

    public var id: String { rawValue }
}

/// Normalized bar-chart bucket representing one day, week, or calendar month of tool activity.
public struct ToolChartBucket: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let detailTitle: String
    public let startDate: Date
    public let endDate: Date
    public let mcpCalls: Int
    public let builtInCalls: Int
    public let mcpActiveDaysCount: Int
    public let builtInActiveDaysCount: Int
    public let combinedActiveDaysCount: Int
    public let mcpCallsByServer: [String: Int]
    public let builtInCallsByCategory: [String: Int]

    public var totalCalls: Int { mcpCalls + builtInCalls }
    public var hasUsage: Bool { totalCalls > 0 }
    public var hasMCPUsage: Bool { mcpCalls > 0 }
    public var hasBuiltInUsage: Bool { builtInCalls > 0 }

    public init(
        id: String,
        label: String,
        detailTitle: String,
        startDate: Date,
        endDate: Date,
        mcpCalls: Int = 0,
        builtInCalls: Int = 0,
        mcpActiveDaysCount: Int = 0,
        builtInActiveDaysCount: Int = 0,
        combinedActiveDaysCount: Int = 0,
        mcpCallsByServer: [String: Int] = [:],
        builtInCallsByCategory: [String: Int] = [:]
    ) {
        self.id = id
        self.label = label
        self.detailTitle = detailTitle
        self.startDate = startDate
        self.endDate = endDate
        self.mcpCalls = max(0, mcpCalls)
        self.builtInCalls = max(0, builtInCalls)
        self.mcpActiveDaysCount = max(0, mcpActiveDaysCount)
        self.builtInActiveDaysCount = max(0, builtInActiveDaysCount)
        self.combinedActiveDaysCount = max(0, combinedActiveDaysCount)
        self.mcpCallsByServer = mcpCallsByServer
        self.builtInCallsByCategory = builtInCallsByCategory
    }
}

/// Tool call breakdown scoped strictly to a provider's newest/active session.
public struct ActiveSessionToolUsage: Equatable, Codable, Sendable {
    public let sessionID: String?
    public let updatedAt: Date?
    public let servers: [MCPServerUsage]
    public let builtInCategories: [BuiltInToolCategoryUsage]

    public var totalMCPCalls: Int {
        servers.reduce(0) { $0 + $1.callCount }
    }

    public var totalBuiltInCalls: Int {
        builtInCategories.reduce(0) { $0 + $1.callCount }
    }

    public var totalCombinedCalls: Int {
        totalMCPCalls + totalBuiltInCalls
    }

    public var hasAnyActivity: Bool {
        !servers.isEmpty || !builtInCategories.isEmpty
    }

    public init(
        sessionID: String? = nil,
        updatedAt: Date? = nil,
        servers: [MCPServerUsage] = [],
        builtInCategories: [BuiltInToolCategoryUsage] = []
    ) {
        self.sessionID = sessionID
        self.updatedAt = updatedAt
        self.servers = servers
        self.builtInCategories = builtInCategories
    }
}

/// Per-provider summary grouping observed MCP calls, configured-only MCP servers, and built-in tool calls.
public struct ProviderMCPSummary: Identifiable, Equatable, Codable, Sendable {
    public let providerID: ProviderID
    public let servers: [MCPServerUsage]
    public let daily: [DailyMCPUsageEntry]
    public let builtInCategories: [BuiltInToolCategoryUsage]
    public let builtInDaily: [DailyBuiltInUsageEntry]
    public let allTimeServers: [MCPServerUsage]
    public let allTimeBuiltInCategories: [BuiltInToolCategoryUsage]
    public let activeSession: ActiveSessionToolUsage?

    private enum CodingKeys: String, CodingKey {
        case providerID
        case servers
        case daily
        case builtInCategories
        case builtInDaily
        case allTimeServers
        case allTimeBuiltInCategories
        case activeSession
    }

    public var id: String { providerID.rawValue }

    public var usedServers: [MCPServerUsage] {
        servers.filter(\.hasObservedUsage)
    }

    public var configuredOnlyServers: [MCPServerUsage] {
        servers.filter { !$0.hasObservedUsage && $0.isConfigured }
    }

    public var resolvedAllTimeServers: [MCPServerUsage] {
        allTimeServers.isEmpty ? servers : allTimeServers
    }

    public var resolvedAllTimeBuiltInCategories: [BuiltInToolCategoryUsage] {
        allTimeBuiltInCategories.isEmpty ? builtInCategories : allTimeBuiltInCategories
    }

    public var totalCalls: Int {
        servers.reduce(0) { $0 + $1.callCount }
    }

    public var totalBuiltInCalls: Int {
        builtInCategories.reduce(0) { $0 + $1.callCount }
    }

    public var totalCombinedCalls: Int {
        totalCalls + totalBuiltInCalls
    }

    public var hasAnyActivity: Bool {
        !servers.isEmpty || !builtInCategories.isEmpty || !resolvedAllTimeServers.isEmpty || !resolvedAllTimeBuiltInCategories.isEmpty
    }

    public var lastUsedAt: Date? {
        servers.compactMap(\.lastUsedAt).max()
            ?? allTimeServers.compactMap(\.lastUsedAt).max()
    }

    public var latestActivityAt: Date? {
        [
            lastUsedAt,
            builtInCategories.compactMap(\.lastUsedAt).max(),
            allTimeBuiltInCategories.compactMap(\.lastUsedAt).max()
        ]
            .compactMap { $0 }
            .max()
    }

    public init(
        providerID: ProviderID,
        servers: [MCPServerUsage],
        daily: [DailyMCPUsageEntry] = [],
        builtInCategories: [BuiltInToolCategoryUsage] = [],
        builtInDaily: [DailyBuiltInUsageEntry] = [],
        allTimeServers: [MCPServerUsage] = [],
        allTimeBuiltInCategories: [BuiltInToolCategoryUsage] = [],
        activeSession: ActiveSessionToolUsage? = nil
    ) {
        self.providerID = providerID
        self.servers = servers
        self.daily = daily
        self.builtInCategories = builtInCategories
        self.builtInDaily = builtInDaily
        self.allTimeServers = allTimeServers
        self.allTimeBuiltInCategories = allTimeBuiltInCategories
        self.activeSession = activeSession
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.providerID = try container.decode(ProviderID.self, forKey: .providerID)
        self.servers = try container.decode([MCPServerUsage].self, forKey: .servers)
        self.daily = try container.decodeIfPresent([DailyMCPUsageEntry].self, forKey: .daily) ?? []
        self.builtInCategories = try container.decodeIfPresent([BuiltInToolCategoryUsage].self, forKey: .builtInCategories) ?? []
        self.builtInDaily = try container.decodeIfPresent([DailyBuiltInUsageEntry].self, forKey: .builtInDaily) ?? []
        self.allTimeServers = try container.decodeIfPresent([MCPServerUsage].self, forKey: .allTimeServers) ?? []
        self.allTimeBuiltInCategories = try container.decodeIfPresent([BuiltInToolCategoryUsage].self, forKey: .allTimeBuiltInCategories) ?? []
        self.activeSession = try container.decodeIfPresent(ActiveSessionToolUsage.self, forKey: .activeSession)
    }

    /// Groups tool activity across `summaries` into contiguous 30-day daily bars, or full-history Monday-start weekly / monthly buckets.
    public static func chartBuckets(
        from summaries: [ProviderMCPSummary],
        granularity: ToolChartGranularity,
        endingOn referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [ToolChartBucket] {
        guard granularity != .thisSession else {
            return []
        }

        struct DayAggregate {
            var mcpCalls: Int = 0
            var builtInCalls: Int = 0
            var mcpByServer: [String: Int] = [:]
            var builtInByCategory: [String: Int] = [:]
        }

        var aggregateByDateKey: [String: DayAggregate] = [:]
        var canonicalByLowerServer: [String: String] = [:]
        var parsedAggregateByDay: [Date: DayAggregate] = [:]
        var parsedDates: [Date] = []

        for summary in summaries {
            for entry in summary.daily where entry.totalCalls > 0 || !entry.callsByServer.isEmpty {
                var day = aggregateByDateKey[entry.date] ?? DayAggregate()
                var entryServerSum = 0
                for (serverName, count) in entry.callsByServer where count > 0 {
                    let lower = serverName.lowercased()
                    let canonical = canonicalByLowerServer[lower] ?? serverName
                    canonicalByLowerServer[lower] = canonical
                    day.mcpByServer[canonical, default: 0] += count
                    entryServerSum += count
                }
                day.mcpCalls += max(entry.totalCalls, entryServerSum)
                aggregateByDateKey[entry.date] = day
            }

            for entry in summary.builtInDaily where entry.totalCalls > 0 || !entry.callsByCategory.isEmpty {
                var day = aggregateByDateKey[entry.date] ?? DayAggregate()
                var entryCatSum = 0
                for (categoryKey, count) in entry.callsByCategory where count > 0 {
                    day.builtInByCategory[categoryKey, default: 0] += count
                    entryCatSum += count
                }
                day.builtInCalls += max(entry.totalCalls, entryCatSum)
                aggregateByDateKey[entry.date] = day
            }
        }

        for (dateKey, day) in aggregateByDateKey {
            if let parsed = QuotaFormatter.parseISODate(dateKey, calendar: calendar) {
                let dayStart = calendar.startOfDay(for: parsed)
                parsedDates.append(dayStart)
                parsedAggregateByDay[dayStart] = day
            }
        }

        switch granularity {
        case .thisSession:
            return []

        case .day:
            let dayKeys = contiguousDayKeys(
                observedDateStrings: Array(aggregateByDateKey.keys),
                days: 30,
                endingOn: referenceDate,
                calendar: calendar
            )

            return dayKeys.compactMap { dayString in
                guard let parsedDate = QuotaFormatter.parseISODate(dayString, calendar: calendar) else { return nil }
                let dayStart = calendar.startOfDay(for: parsedDate)
                let label = QuotaFormatter.shortDayLabel(from: dayStart, calendar: calendar)
                let agg = aggregateByDateKey[dayString]
                let mcpCalls = agg?.mcpCalls ?? 0
                let builtInCalls = agg?.builtInCalls ?? 0
                return ToolChartBucket(
                    id: dayString,
                    label: label,
                    detailTitle: label,
                    startDate: dayStart,
                    endDate: dayStart,
                    mcpCalls: mcpCalls,
                    builtInCalls: builtInCalls,
                    mcpActiveDaysCount: mcpCalls > 0 ? 1 : 0,
                    builtInActiveDaysCount: builtInCalls > 0 ? 1 : 0,
                    combinedActiveDaysCount: (mcpCalls + builtInCalls) > 0 ? 1 : 0,
                    mcpCallsByServer: agg?.mcpByServer ?? [:],
                    builtInCallsByCategory: agg?.builtInByCategory ?? [:]
                )
            }

        case .week:
            let referenceDay = calendar.startOfDay(for: referenceDate)
            let endDate = max(parsedDates.max() ?? referenceDay, referenceDay)
            let timeline30Start = calendar.date(byAdding: .day, value: -29, to: endDate) ?? endDate
            let earliestCandidate = min(parsedDates.min() ?? timeline30Start, timeline30Start)

            let endWeekMonday = mondayStart(of: endDate, calendar: calendar)
            let min52WeekMonday = calendar.date(byAdding: .day, value: -(51 * 7), to: endWeekMonday) ?? endWeekMonday
            let rawFirstWeekMonday = mondayStart(of: earliestCandidate, calendar: calendar)
            let firstWeekMonday = max(rawFirstWeekMonday, min52WeekMonday)
            let cappedSpanStart = max(earliestCandidate, firstWeekMonday)

            var buckets: [ToolChartBucket] = []
            var cursorMonday = firstWeekMonday
            while cursorMonday <= endWeekMonday {
                let weekEndSunday = calendar.date(byAdding: .day, value: 6, to: cursorMonday) ?? cursorMonday
                let bucketStart = max(cursorMonday, cappedSpanStart)
                let bucketEnd = min(weekEndSunday, endDate)

                var mcpCalls = 0
                var builtInCalls = 0
                var mcpActiveDays = 0
                var builtInActiveDays = 0
                var combinedActiveDays = 0
                var mcpByServer: [String: Int] = [:]
                var builtInByCategory: [String: Int] = [:]

                var dayCursor = bucketStart
                while dayCursor <= bucketEnd {
                    if let day = parsedAggregateByDay[dayCursor] {
                        mcpCalls += day.mcpCalls
                        builtInCalls += day.builtInCalls
                        if day.mcpCalls > 0 { mcpActiveDays += 1 }
                        if day.builtInCalls > 0 { builtInActiveDays += 1 }
                        if day.mcpCalls + day.builtInCalls > 0 { combinedActiveDays += 1 }
                        for (server, count) in day.mcpByServer {
                            mcpByServer[server, default: 0] += count
                        }
                        for (cat, count) in day.builtInByCategory {
                            builtInByCategory[cat, default: 0] += count
                        }
                    }
                    guard let nextDay = calendar.date(byAdding: .day, value: 1, to: dayCursor) else { break }
                    dayCursor = nextDay
                }

                let startLabel = QuotaFormatter.shortDayLabel(from: bucketStart, calendar: calendar)
                let endLabel = QuotaFormatter.shortDayLabel(from: bucketEnd, calendar: calendar)
                let detailTitle = startLabel == endLabel ? startLabel : "\(startLabel) – \(endLabel)"

                buckets.append(
                    ToolChartBucket(
                        id: "week:\(QuotaFormatter.isoDateString(from: cursorMonday, calendar: calendar))",
                        label: startLabel,
                        detailTitle: detailTitle,
                        startDate: bucketStart,
                        endDate: bucketEnd,
                        mcpCalls: mcpCalls,
                        builtInCalls: builtInCalls,
                        mcpActiveDaysCount: mcpActiveDays,
                        builtInActiveDaysCount: builtInActiveDays,
                        combinedActiveDaysCount: combinedActiveDays,
                        mcpCallsByServer: mcpByServer,
                        builtInCallsByCategory: builtInByCategory
                    )
                )

                guard let nextMonday = calendar.date(byAdding: .day, value: 7, to: cursorMonday) else {
                    break
                }
                cursorMonday = nextMonday
            }
            return buckets

        case .month:
            var aggregatesByMonthKey: [String: [DayAggregate]] = [:]
            for (dateKey, day) in aggregateByDateKey {
                if let parsed = QuotaFormatter.parseISODate(dateKey, calendar: calendar) {
                    let dayStart = calendar.startOfDay(for: parsed)
                    aggregatesByMonthKey[QuotaFormatter.monthKeyString(from: dayStart, calendar: calendar), default: []].append(day)
                } else if dateKey.count >= 7 {
                    let prefixKey = String(dateKey.prefix(7))
                    aggregatesByMonthKey[prefixKey, default: []].append(day)
                }
            }

            let referenceDay = calendar.startOfDay(for: referenceDate)
            let endDate = max(parsedDates.max() ?? referenceDay, referenceDay)
            let timeline30Start = calendar.date(byAdding: .day, value: -29, to: endDate) ?? endDate
            let earliestDate = min(parsedDates.min() ?? timeline30Start, timeline30Start)

            guard let rawStartMonth = startOfMonth(for: earliestDate, calendar: calendar),
                  let endMonth = startOfMonth(for: endDate, calendar: calendar) else {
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
                let entries = aggregatesByMonthKey[key] ?? []

                var mcpCalls = 0
                var builtInCalls = 0
                var mcpActiveDays = 0
                var builtInActiveDays = 0
                var combinedActiveDays = 0
                var mcpByServer: [String: Int] = [:]
                var builtInByCategory: [String: Int] = [:]

                for day in entries {
                    mcpCalls += day.mcpCalls
                    builtInCalls += day.builtInCalls
                    if day.mcpCalls > 0 { mcpActiveDays += 1 }
                    if day.builtInCalls > 0 { builtInActiveDays += 1 }
                    if day.mcpCalls + day.builtInCalls > 0 { combinedActiveDays += 1 }
                    for (server, count) in day.mcpByServer {
                        mcpByServer[server, default: 0] += count
                    }
                    for (cat, count) in day.builtInByCategory {
                        builtInByCategory[cat, default: 0] += count
                    }
                }

                let rawMonthEnd = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: monthStart) ?? monthStart
                let monthEnd = min(rawMonthEnd, endDate)

                return ToolChartBucket(
                    id: "month:\(key)",
                    label: QuotaFormatter.shortMonthLabel(from: monthStart, includeYear: spansMultipleYears, calendar: calendar),
                    detailTitle: QuotaFormatter.monthYearLabel(from: monthStart, calendar: calendar),
                    startDate: monthStart,
                    endDate: monthEnd,
                    mcpCalls: mcpCalls,
                    builtInCalls: builtInCalls,
                    mcpActiveDaysCount: mcpActiveDays,
                    builtInActiveDaysCount: builtInActiveDays,
                    combinedActiveDaysCount: combinedActiveDays,
                    mcpCallsByServer: mcpByServer,
                    builtInCallsByCategory: builtInByCategory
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

    /// Merges daily MCP call counts across one or more providers into a contiguous calendar timeline.
    public static func calendarTimeline(
        from summaries: [ProviderMCPSummary],
        days: Int = 30,
        endingOn referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [DailyMCPChartSlot] {
        struct MutableDay {
            var totalCalls: Int = 0
            var callsByServer: [String: Int] = [:]
        }

        var mergedByDate: [String: MutableDay] = [:]
        for summary in summaries {
            for entry in summary.daily {
                var day = mergedByDate[entry.date] ?? MutableDay()
                day.totalCalls += entry.totalCalls
                for (serverName, count) in entry.callsByServer where count > 0 {
                    day.callsByServer[serverName, default: 0] += count
                }
                mergedByDate[entry.date] = day
            }
        }

        let dayKeys = contiguousDayKeys(
            observedDateStrings: Array(mergedByDate.keys),
            days: days,
            endingOn: referenceDate,
            calendar: calendar
        )

        return dayKeys.map { dayString in
            let mergedEntry = mergedByDate[dayString].map {
                DailyMCPUsageEntry(
                    date: dayString,
                    totalCalls: $0.totalCalls,
                    callsByServer: $0.callsByServer
                )
            }
            return DailyMCPChartSlot(dateString: dayString, entry: mergedEntry)
        }
    }

    /// Merges daily built-in tool call counts across one or more providers into a contiguous calendar timeline.
    public static func builtInCalendarTimeline(
        from summaries: [ProviderMCPSummary],
        days: Int = 30,
        endingOn referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [DailyBuiltInChartSlot] {
        struct MutableDay {
            var totalCalls: Int = 0
            var callsByCategory: [String: Int] = [:]
        }

        var mergedByDate: [String: MutableDay] = [:]
        for summary in summaries {
            for entry in summary.builtInDaily {
                var day = mergedByDate[entry.date] ?? MutableDay()
                day.totalCalls += entry.totalCalls
                for (categoryKey, count) in entry.callsByCategory where count > 0 {
                    day.callsByCategory[categoryKey, default: 0] += count
                }
                mergedByDate[entry.date] = day
            }
        }

        let dayKeys = contiguousDayKeys(
            observedDateStrings: Array(mergedByDate.keys),
            days: days,
            endingOn: referenceDate,
            calendar: calendar
        )

        return dayKeys.map { dayString in
            let mergedEntry = mergedByDate[dayString].map {
                DailyBuiltInUsageEntry(
                    date: dayString,
                    totalCalls: $0.totalCalls,
                    callsByCategory: $0.callsByCategory
                )
            }
            return DailyBuiltInChartSlot(dateString: dayString, entry: mergedEntry)
        }
    }

    /// Merges daily MCP and built-in call counts across one or more providers into a contiguous timeline.
    public static func combinedCalendarTimeline(
        from summaries: [ProviderMCPSummary],
        days: Int = 30,
        endingOn referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [DailyCombinedToolChartSlot] {
        var mcpByDate: [String: Int] = [:]
        var builtInByDate: [String: Int] = [:]

        for summary in summaries {
            for entry in summary.daily where entry.totalCalls > 0 {
                mcpByDate[entry.date, default: 0] += entry.totalCalls
            }
            for entry in summary.builtInDaily where entry.totalCalls > 0 {
                builtInByDate[entry.date, default: 0] += entry.totalCalls
            }
        }

        let observedDates = Array(Set(mcpByDate.keys).union(builtInByDate.keys))
        let dayKeys = contiguousDayKeys(
            observedDateStrings: observedDates,
            days: days,
            endingOn: referenceDate,
            calendar: calendar
        )

        return dayKeys.map { dayString in
            DailyCombinedToolChartSlot(
                dateString: dayString,
                mcpCalls: mcpByDate[dayString] ?? 0,
                builtInCalls: builtInByDate[dayString] ?? 0
            )
        }
    }

    private static func contiguousDayKeys(
        observedDateStrings: [String],
        days: Int,
        endingOn referenceDate: Date,
        calendar: Calendar
    ) -> [String] {
        let span = max(1, days)
        var latestDailyDate: Date?
        for dateString in observedDateStrings {
            if let parsed = QuotaFormatter.parseISODate(dateString, calendar: calendar) {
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

        var keys: [String] = []
        keys.reserveCapacity(span)
        for offset in stride(from: -(span - 1), through: 0, by: 1) {
            guard let date = calendar.date(byAdding: .day, value: offset, to: endDate) else {
                continue
            }
            keys.append(QuotaFormatter.isoDateString(from: date, calendar: calendar))
        }
        return keys
    }
}

/// Controls where the MCP & Built-in Tools card renders in the popover.
public enum MCPCardPlacement: String, CaseIterable, Codable, Sendable, Identifiable {
    case belowActiveSessions = "belowActiveSessions"
    case insideProviderCards = "insideProviderCards"
    case bottomSummary = "bottomSummary"
    case hidden = "hidden"

    /// Placements offered when `showMCPActivity` is enabled.
    public static var visibleCases: [MCPCardPlacement] {
        [.belowActiveSessions, .insideProviderCards, .bottomSummary]
    }

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .belowActiveSessions:
            return "Top (below Active Sessions)"
        case .insideProviderCards:
            return "Inside each provider card"
        case .bottomSummary:
            return "Bottom of All tab"
        case .hidden:
            return "Hidden"
        }
    }
}
