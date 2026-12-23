import SwiftUI
import AIStatsBarCore

enum ToolDetailScope: String, CaseIterable, Identifiable {
    case all = "All"
    case mcp = "MCP"
    case builtIn = "Built-in"

    var id: String { rawValue }
}

@MainActor
@Observable
final class MCPDetailPanelModel {
    var initialProviderFilter: ProviderID?
    var selectedProviderFilter: ProviderID?
    var toolScope: ToolDetailScope = .all
    var granularity: ToolChartGranularity = .day
    var hoveredDayID: String?
    var pinnedDayID: String?
    var expandedServerIDs: Set<String> = []
    var expandedCategoryIDs: Set<String> = []

    var inspectedDayID: String? {
        hoveredDayID ?? pinnedDayID
    }

    func configure(providerFilter: ProviderID?) {
        let contextChanged = initialProviderFilter != providerFilter
        initialProviderFilter = providerFilter
        if contextChanged {
            selectedProviderFilter = providerFilter
            hoveredDayID = nil
            pinnedDayID = nil
            expandedServerIDs.removeAll()
            expandedCategoryIDs.removeAll()
        } else if selectedProviderFilter == nil && providerFilter != nil {
            selectedProviderFilter = providerFilter
        }
    }

    func resetTransientState() {
        initialProviderFilter = nil
        selectedProviderFilter = nil
        hoveredDayID = nil
        pinnedDayID = nil
        expandedServerIDs.removeAll()
        expandedCategoryIDs.removeAll()
    }

    func selectProviderFilter(_ providerFilter: ProviderID?) {
        guard selectedProviderFilter != providerFilter else { return }
        selectedProviderFilter = providerFilter
        hoveredDayID = nil
        pinnedDayID = nil
    }

    func selectToolScope(_ scope: ToolDetailScope) {
        guard toolScope != scope else { return }
        toolScope = scope
        hoveredDayID = nil
        pinnedDayID = nil
    }

    func setGranularity(_ nextGranularity: ToolChartGranularity) {
        guard granularity != nextGranularity else { return }
        granularity = nextGranularity
        hoveredDayID = nil
        pinnedDayID = nil
    }

    func togglePin(dayID: String) {
        if pinnedDayID == dayID {
            pinnedDayID = nil
        } else {
            pinnedDayID = dayID
        }
    }

    func clearInspection() {
        hoveredDayID = nil
        pinnedDayID = nil
    }

    func toggleServerExpansion(_ serverID: String) {
        if expandedServerIDs.contains(serverID) {
            expandedServerIDs.remove(serverID)
        } else {
            expandedServerIDs.insert(serverID)
        }
    }

    func toggleCategoryExpansion(_ categoryID: String) {
        if expandedCategoryIDs.contains(categoryID) {
            expandedCategoryIDs.remove(categoryID)
        } else {
            expandedCategoryIDs.insert(categoryID)
        }
    }
}

/// Floating left-side detail panel displaying 30-day MCP and built-in tool charts,
/// KPI summaries, expandable server/category breakdowns, and configured MCP inventory.
struct MCPDetailPanelView: View {
    static let panelWidth: CGFloat = 344
    static let maxPanelHeight: CGFloat = 580

    let store: UsageStore
    @Bindable var model: MCPDetailPanelModel
    let onHoverChanged: (Bool) -> Void
    let onHeightChanged: (CGFloat) -> Void

    @State private var measuredContentHeight: CGFloat = 260
    @Namespace private var providerFilterNamespace
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var effectiveScope: ToolDetailScope {
        store.showBuiltInTools ? model.toolScope : .mcp
    }

    private var availableSummaries: [ProviderMCPSummary] {
        store.visibleMCPSummaries
    }

    private var filteredSummaries: [ProviderMCPSummary] {
        let activeFilter = model.initialProviderFilter ?? model.selectedProviderFilter
        guard let activeFilter else {
            return availableSummaries
        }
        let matched = availableSummaries.filter { $0.providerID == activeFilter }
        if matched.isEmpty && model.initialProviderFilter == nil {
            return availableSummaries
        }
        return matched
    }

    private var clampedHeight: CGFloat {
        min(Self.maxPanelHeight, max(120, ceil(measuredContentHeight)))
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: measuredContentHeight > Self.maxPanelHeight) {
            panelContent
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: DetailPanelHeightPreferenceKey.self,
                            value: proxy.size.height
                        )
                    }
                )
        }
        .appleSoftScrollEdges()
        .frame(width: Self.panelWidth, height: clampedHeight)
        .sidePanelSurface()
        .onPreferenceChange(DetailPanelHeightPreferenceKey.self) { height in
            guard height > 1 else { return }
            let ceiled = ceil(height)
            let nextHeight = min(Self.maxPanelHeight, max(120, ceiled))
            if abs(measuredContentHeight - ceiled) > 0.5 {
                measuredContentHeight = ceiled
            }
            onHeightChanged(nextHeight)
        }
        .onHover(perform: onHoverChanged)
    }

    private var panelContent: some View {
        let summaries = filteredSummaries
        let scope = effectiveScope
        let configuredOnlyGroups = summaries.filter { !$0.configuredOnlyServers.isEmpty }
        let colorSeedServers = (summaries.flatMap { $0.resolvedAllTimeServers.filter(\.hasObservedUsage) }
            + summaries.compactMap(\.activeSession).flatMap(\.servers))
            .sorted { $0.callCount > $1.callCount }
        let colorSeedNames = Self.uniqueServerNames(from: colorSeedServers)
        let colorMap = ModelColorPalette.colorMap(forNames: colorSeedNames)

        let periodServers: [MCPServerUsage]
        let periodBuiltIn: [BuiltInToolCategoryUsage]
        let buckets: [ToolChartBucket]
        let totalMCPCalls: Int
        let totalBuiltInCalls: Int
        let periodLabel: String

        switch model.granularity {
        case .thisSession:
            let sessionPayloads = summaries.compactMap(\.activeSession)
            periodServers = sessionPayloads
                .flatMap(\.servers)
                .filter(\.hasObservedUsage)
                .sorted(by: Self.compareServers)
            periodBuiltIn = Self.mergeBuiltInCategories(from: sessionPayloads.flatMap(\.builtInCategories))
            buckets = []
            totalMCPCalls = periodServers.reduce(0) { $0 + $1.callCount }
            totalBuiltInCalls = scope == .mcp ? 0 : periodBuiltIn.reduce(0) { $0 + $1.callCount }
            periodLabel = "This Session"

        case .day:
            periodServers = summaries
                .flatMap(\.usedServers)
                .sorted(by: Self.compareServers)
            periodBuiltIn = Self.mergeBuiltInCategories(from: summaries.flatMap(\.builtInCategories))
            buckets = ProviderMCPSummary.chartBuckets(from: summaries, granularity: .day, endingOn: store.now)
            totalMCPCalls = summaries.reduce(0) { $0 + $1.totalCalls }
            totalBuiltInCalls = scope == .mcp ? 0 : summaries.reduce(0) { $0 + $1.totalBuiltInCalls }
            periodLabel = "Last 30 days"

        case .week, .month:
            periodServers = summaries
                .flatMap { $0.resolvedAllTimeServers.filter(\.hasObservedUsage) }
                .sorted(by: Self.compareServers)
            periodBuiltIn = Self.mergeBuiltInCategories(from: summaries.flatMap(\.resolvedAllTimeBuiltInCategories))
            buckets = ProviderMCPSummary.chartBuckets(from: summaries, granularity: model.granularity, endingOn: store.now)
            totalMCPCalls = buckets.reduce(0) { $0 + $1.mcpCalls }
            totalBuiltInCalls = scope == .mcp ? 0 : buckets.reduce(0) { $0 + $1.builtInCalls }
            periodLabel = Self.historyPeriodLabel(granularity: model.granularity, bucketCount: buckets.count)
        }

        return VStack(alignment: .leading, spacing: 11) {
            headerSection(
                usedMCPCount: periodServers.count,
                builtInCategoryCount: periodBuiltIn.count,
                totalMCPCalls: totalMCPCalls,
                totalBuiltInCalls: totalBuiltInCalls,
                scope: scope
            )

            if store.showBuiltInTools {
                scopeSwitcherBar
            }

            if model.initialProviderFilter == nil && availableSummaries.count > 1 {
                providerFilterBar
            }

            if model.granularity == .thisSession {
                VStack(alignment: .leading, spacing: 6) {
                    periodHeaderRow(caption: "This Session")
                    thisSessionKPISection(
                        summaries: summaries,
                        sessionServers: periodServers,
                        sessionBuiltIn: periodBuiltIn,
                        totalMCPCalls: totalMCPCalls,
                        totalBuiltInCalls: totalBuiltInCalls,
                        scope: scope,
                        configuredOnlyCount: configuredOnlyGroups.reduce(0) { $0 + $1.configuredOnlyServers.count }
                    )
                }

                if scope != .builtIn {
                    AppleDivider()
                    if periodServers.isEmpty {
                        Text("No MCP server calls recorded in the current session.")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        aggregatedServersSection(
                            usedServers: periodServers,
                            totalCalls: totalMCPCalls,
                            periodLabel: periodLabel,
                            colorMap: colorMap,
                            showProviderBadge: (model.initialProviderFilter ?? model.selectedProviderFilter) == nil
                        )
                    }
                }

                if scope != .mcp {
                    AppleDivider()
                    if periodBuiltIn.isEmpty {
                        Text("No built-in tool calls recorded in the current session.")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        aggregatedBuiltInSection(
                            categories: periodBuiltIn,
                            totalCalls: totalBuiltInCalls,
                            periodLabel: periodLabel
                        )
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    periodHeaderRow(caption: granularityCaption(model.granularity, bucketCount: buckets.count))

                    chartSection(
                        buckets: buckets,
                        granularity: model.granularity,
                        scope: scope,
                        orderedServerNames: colorSeedNames,
                        colorMap: colorMap,
                        totalMCPCalls: totalMCPCalls,
                        totalBuiltInCalls: totalBuiltInCalls
                    )
                }

                kpiSummaryStrip(
                    summaries: summaries,
                    buckets: buckets,
                    granularity: model.granularity,
                    scope: scope,
                    totalMCPCalls: totalMCPCalls,
                    totalBuiltInCalls: totalBuiltInCalls,
                    activeServerCount: periodServers.count,
                    activeCategoryCount: periodBuiltIn.count,
                    configuredOnlyCount: configuredOnlyGroups.reduce(0) { $0 + $1.configuredOnlyServers.count }
                )

                if let bucketID = model.inspectedDayID {
                    AppleDivider()
                    inspectedBucketSection(
                        bucketID: bucketID,
                        bucket: buckets.first(where: { $0.id == bucketID }),
                        granularity: model.granularity,
                        scope: scope,
                        colorMap: colorMap,
                        serverLookup: Dictionary(
                            periodServers.map { ($0.serverName.lowercased(), $0) },
                            uniquingKeysWith: { first, _ in first }
                        )
                    )
                } else {
                    if scope != .builtIn && !periodServers.isEmpty {
                        AppleDivider()
                        aggregatedServersSection(
                            usedServers: periodServers,
                            totalCalls: totalMCPCalls,
                            periodLabel: periodLabel,
                            colorMap: colorMap,
                            showProviderBadge: (model.initialProviderFilter ?? model.selectedProviderFilter) == nil
                        )
                    }

                    if scope != .mcp && !periodBuiltIn.isEmpty {
                        AppleDivider()
                        aggregatedBuiltInSection(
                            categories: periodBuiltIn,
                            totalCalls: totalBuiltInCalls,
                            periodLabel: periodLabel
                        )
                    }
                }
            }

            if scope != .builtIn && !configuredOnlyGroups.isEmpty {
                AppleDivider()
                configuredOnlySection(groups: configuredOnlyGroups)
            }

            provenanceFooter
        }
        .padding(DS.Spacing.lg)
    }

    private func headerSection(
        usedMCPCount: Int,
        builtInCategoryCount: Int,
        totalMCPCalls: Int,
        totalBuiltInCalls: Int,
        scope: ToolDetailScope
    ) -> some View {
        let activeFilter = model.initialProviderFilter ?? model.selectedProviderFilter
        let baseTitle = store.showBuiltInTools ? "Tools & MCP" : "MCP"
        let titleText = activeFilter.map { "\($0.displayName) \(baseTitle)" } ?? baseTitle
        let subtitleText: String = {
            switch model.granularity {
            case .thisSession:
                return "Current session · local logs"
            case .day:
                return "Last 30 days · local logs & configs"
            case .week:
                return "Weekly history · local logs & configs"
            case .month:
                return "Monthly history · local logs & configs"
            }
        }()

        let badgeText: String? = {
            switch scope {
            case .all:
                if totalMCPCalls > 0 && totalBuiltInCalls > 0 {
                    return "\(usedMCPCount) MCP · \(builtInCategoryCount) built-in"
                }
                if totalMCPCalls > 0 {
                    return "\(usedMCPCount) MCP"
                }
                if totalBuiltInCalls > 0 {
                    return "\(builtInCategoryCount) built-in"
                }
                return nil
            case .mcp:
                return totalMCPCalls > 0 ? "\(usedMCPCount) active" : nil
            case .builtIn:
                return totalBuiltInCalls > 0 ? "\(builtInCategoryCount) categories" : nil
            }
        }()

        return HStack(spacing: 9) {
            let iconShape = RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
            Image(systemName: scope == .builtIn ? "wrench.and.screwdriver" : "puzzlepiece.extension")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(iconShape.fill(DS.Colors.controlFill(for: colorScheme)))
                .overlay(iconShape.strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.6))

            VStack(alignment: .leading, spacing: 1.5) {
                Text(titleText)
                    .font(DS.Typography.cardTitle)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(subtitleText)
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let badgeText {
                Text(badgeText)
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
    }

    private func periodHeaderRow(caption: String) -> some View {
        HStack(spacing: 8) {
            Text(caption)
                .font(DS.Typography.micro)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            GlassSegmentedControl(
                options: ToolChartGranularity.allCases,
                selection: model.granularity,
                size: .compact,
                label: { $0 == .thisSession ? "Session" : $0.rawValue }
            ) { model.setGranularity($0) }
            .fixedSize()
        }
    }

    private func granularityCaption(_ granularity: ToolChartGranularity, bucketCount: Int) -> String {
        switch granularity {
        case .thisSession: return "This Session"
        case .day: return "Daily (30d)"
        case .week: return "Weekly (\(bucketCount)w)"
        case .month: return "Monthly (\(bucketCount)m)"
        }
    }

    private static func historyPeriodLabel(granularity: ToolChartGranularity, bucketCount: Int) -> String {
        switch granularity {
        case .thisSession: return "This Session"
        case .day: return "Last 30 days"
        case .week: return bucketCount >= 52 ? "Last \(bucketCount)w" : "All history"
        case .month: return bucketCount >= 24 ? "Last \(bucketCount)m" : "All history"
        }
    }

    private var scopeSwitcherBar: some View {
        GlassSegmentedControl(
            options: ToolDetailScope.allCases,
            selection: model.toolScope,
            size: .regular,
            label: { $0.rawValue }
        ) { model.selectToolScope($0) }
    }

    private var providerFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                GlassFilterPill(
                    title: "All",
                    isSelected: model.selectedProviderFilter == nil,
                    namespace: providerFilterNamespace,
                    lensID: "mcpProviderLens"
                ) {
                    model.selectProviderFilter(nil)
                }

                ForEach(availableSummaries) { summary in
                    GlassFilterPill(
                        title: summary.providerID.displayName,
                        isSelected: model.selectedProviderFilter == summary.providerID,
                        namespace: providerFilterNamespace,
                        lensID: "mcpProviderLens"
                    ) {
                        model.selectProviderFilter(summary.providerID)
                    } leading: {
                        ProviderIconView(providerID: summary.providerID, size: 11)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.never)
        .appleSoftScrollEdges(.horizontal)
    }

    @ViewBuilder
    private func chartSection(
        buckets: [ToolChartBucket],
        granularity: ToolChartGranularity,
        scope: ToolDetailScope,
        orderedServerNames: [String],
        colorMap: [String: Color],
        totalMCPCalls: Int,
        totalBuiltInCalls: Int
    ) -> some View {
        switch scope {
        case .mcp:
            if totalMCPCalls > 0 {
                let rankIndex = Dictionary(uniqueKeysWithValues: orderedServerNames.enumerated().map { ($1.lowercased(), $0) })
                let renderSlots = buckets.map { bucket -> ToolChartRenderSlot in
                    guard !bucket.mcpCallsByServer.isEmpty else {
                        return ToolChartRenderSlot(
                            id: bucket.id,
                            label: bucket.label,
                            detailTitle: bucket.detailTitle,
                            totalCalls: 0,
                            segments: []
                        )
                    }
                    let sorted = bucket.mcpCallsByServer.sorted { lhs, rhs in
                        let leftRank = rankIndex[lhs.key.lowercased()] ?? Int.max
                        let rightRank = rankIndex[rhs.key.lowercased()] ?? Int.max
                        if leftRank != rightRank {
                            return leftRank < rightRank
                        }
                        return lhs.key.localizedCaseInsensitiveCompare(rhs.key) == .orderedAscending
                    }
                    let bucketSum = max(1, sorted.reduce(0) { $0 + $1.value })
                    let segments = sorted.compactMap { serverName, count -> ToolChartSegment? in
                        guard count > 0 else { return nil }
                        return ToolChartSegment(
                            id: "\(bucket.id)-\(serverName)",
                            color: ModelColorPalette.color(for: serverName, in: colorMap),
                            share: Double(count) / Double(bucketSum),
                            minHeight: 1.5
                        )
                    }
                    return ToolChartRenderSlot(
                        id: bucket.id,
                        label: bucket.label,
                        detailTitle: bucket.detailTitle,
                        totalCalls: bucket.mcpCalls,
                        segments: segments
                    )
                }

                StackedToolBarChartView(
                    slots: renderSlots,
                    granularity: granularity,
                    inspectedDayID: model.inspectedDayID,
                    pinnedDayID: model.pinnedDayID,
                    legendItems: [],
                    onHoverDay: { model.hoveredDayID = $0 },
                    onTapDay: { model.togglePin(dayID: $0) }
                )
            } else {
                emptyChartNotice("No MCP tool calls recorded in this period.")
            }

        case .builtIn:
            if totalBuiltInCalls > 0 {
                let renderSlots = buckets.map { bucket -> ToolChartRenderSlot in
                    guard !bucket.builtInCallsByCategory.isEmpty else {
                        return ToolChartRenderSlot(
                            id: bucket.id,
                            label: bucket.label,
                            detailTitle: bucket.detailTitle,
                            totalCalls: 0,
                            segments: []
                        )
                    }
                    let orderedCategories = BuiltInToolCategory.allCases.filter {
                        (bucket.builtInCallsByCategory[$0.rawValue] ?? 0) > 0
                    }
                    let bucketSum = max(1, orderedCategories.reduce(0) {
                        $0 + (bucket.builtInCallsByCategory[$1.rawValue] ?? 0)
                    })
                    let segments = orderedCategories.compactMap { category -> ToolChartSegment? in
                        let count = bucket.builtInCallsByCategory[category.rawValue] ?? 0
                        guard count > 0 else { return nil }
                        return ToolChartSegment(
                            id: "\(bucket.id)-\(category.rawValue)",
                            color: Self.color(for: category),
                            share: Double(count) / Double(bucketSum),
                            minHeight: 1.5
                        )
                    }
                    return ToolChartRenderSlot(
                        id: bucket.id,
                        label: bucket.label,
                        detailTitle: bucket.detailTitle,
                        totalCalls: bucket.builtInCalls,
                        segments: segments
                    )
                }

                StackedToolBarChartView(
                    slots: renderSlots,
                    granularity: granularity,
                    inspectedDayID: model.inspectedDayID,
                    pinnedDayID: model.pinnedDayID,
                    legendItems: [],
                    onHoverDay: { model.hoveredDayID = $0 },
                    onTapDay: { model.togglePin(dayID: $0) }
                )
            } else {
                emptyChartNotice("No built-in tool calls recorded in this period.")
            }

        case .all:
            if totalMCPCalls + totalBuiltInCalls > 0 {
                let renderSlots = buckets.map { bucket -> ToolChartRenderSlot in
                    let total = bucket.totalCalls
                    guard total > 0 else {
                        return ToolChartRenderSlot(
                            id: bucket.id,
                            label: bucket.label,
                            detailTitle: bucket.detailTitle,
                            totalCalls: 0,
                            segments: []
                        )
                    }
                    var segments: [ToolChartSegment] = []
                    if bucket.builtInCalls > 0 {
                        segments.append(
                            ToolChartSegment(
                                id: "\(bucket.id)-builtin",
                                color: .teal,
                                share: Double(bucket.builtInCalls) / Double(total),
                                minHeight: 1.5
                            )
                        )
                    }
                    if bucket.mcpCalls > 0 {
                        segments.append(
                            ToolChartSegment(
                                id: "\(bucket.id)-mcp",
                                color: .purple,
                                share: Double(bucket.mcpCalls) / Double(total),
                                minHeight: 2.5
                            )
                        )
                    }
                    return ToolChartRenderSlot(
                        id: bucket.id,
                        label: bucket.label,
                        detailTitle: bucket.detailTitle,
                        totalCalls: total,
                        segments: segments
                    )
                }

                StackedToolBarChartView(
                    slots: renderSlots,
                    granularity: granularity,
                    inspectedDayID: model.inspectedDayID,
                    pinnedDayID: model.pinnedDayID,
                    legendItems: [
                        ("MCP", .purple),
                        ("Built-in", .teal)
                    ],
                    onHoverDay: { model.hoveredDayID = $0 },
                    onTapDay: { model.togglePin(dayID: $0) }
                )
            } else {
                emptyChartNotice("No tool calls recorded in this period.")
            }
        }
    }

    private func emptyChartNotice(_ message: String) -> some View {
        Text(message)
            .font(DS.Typography.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .appleInsetSurface(cornerRadius: DS.Radius.inset, padding: 10)
    }

    @ViewBuilder
    private func thisSessionKPISection(
        summaries: [ProviderMCPSummary],
        sessionServers: [MCPServerUsage],
        sessionBuiltIn: [BuiltInToolCategoryUsage],
        totalMCPCalls: Int,
        totalBuiltInCalls: Int,
        scope: ToolDetailScope,
        configuredOnlyCount: Int
    ) -> some View {
        let latestSessionUpdate = summaries.compactMap { $0.activeSession?.updatedAt }.max()
        let updatedPrimary = latestSessionUpdate.map { QuotaFormatter.relativeUpdatedText(from: $0, now: store.now) } ?? "—"
        let updatedSecondary: String = {
            if summaries.count == 1, let sid = summaries.first?.activeSession?.sessionID, !sid.isEmpty {
                return "Session \(String(sid.prefix(8)))"
            }
            return "\(summaries.count) \(summaries.count == 1 ? "provider" : "providers")"
        }()

        switch scope {
        case .mcp:
            let topServer = sessionServers.first
            HStack(spacing: 6) {
                kpiTile(
                    title: "Session MCP",
                    primary: QuotaFormatter.compactTokenText(totalMCPCalls),
                    secondary: sessionServers.isEmpty
                        ? "\(configuredOnlyCount) ready"
                        : "\(sessionServers.count) \(sessionServers.count == 1 ? "server" : "servers")"
                )
                kpiTile(
                    title: "Top Server",
                    primary: topServer?.displayName ?? "—",
                    secondary: topServer.map { "\(QuotaFormatter.compactTokenText($0.callCount)) calls" } ?? "No calls"
                )
                kpiTile(
                    title: "Updated",
                    primary: updatedPrimary,
                    secondary: updatedSecondary
                )
            }
            .fixedSize(horizontal: false, vertical: true)

        case .builtIn:
            let topCat = sessionBuiltIn.first
            HStack(spacing: 6) {
                kpiTile(
                    title: "Session Built-in",
                    primary: QuotaFormatter.compactTokenText(totalBuiltInCalls),
                    secondary: "\(sessionBuiltIn.count) \(sessionBuiltIn.count == 1 ? "category" : "categories")"
                )
                kpiTile(
                    title: "Top Category",
                    primary: topCat?.category.displayName ?? "—",
                    secondary: topCat.map { "\(QuotaFormatter.compactTokenText($0.callCount)) calls" } ?? "No calls"
                )
                kpiTile(
                    title: "Updated",
                    primary: updatedPrimary,
                    secondary: updatedSecondary
                )
            }
            .fixedSize(horizontal: false, vertical: true)

        case .all:
            let mcpSec = sessionServers.isEmpty
                ? "\(configuredOnlyCount) ready"
                : "\(sessionServers.count) \(sessionServers.count == 1 ? "server" : "servers")"
            let builtInSec = sessionBuiltIn.first.map { "\($0.category.displayName) top" } ?? "0 calls"

            HStack(spacing: 6) {
                kpiTile(
                    title: "Session Total",
                    primary: QuotaFormatter.compactTokenText(totalMCPCalls + totalBuiltInCalls),
                    secondary: updatedPrimary
                )
                kpiTile(
                    title: "MCP",
                    primary: QuotaFormatter.compactTokenText(totalMCPCalls),
                    secondary: mcpSec
                )
                kpiTile(
                    title: "Built-in",
                    primary: QuotaFormatter.compactTokenText(totalBuiltInCalls),
                    secondary: builtInSec
                )
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func kpiSummaryStrip(
        summaries: [ProviderMCPSummary],
        buckets: [ToolChartBucket],
        granularity: ToolChartGranularity,
        scope: ToolDetailScope,
        totalMCPCalls: Int,
        totalBuiltInCalls: Int,
        activeServerCount: Int,
        activeCategoryCount: Int,
        configuredOnlyCount: Int
    ) -> some View {
        let dayBuckets: [ToolChartBucket] = granularity == .day
            ? buckets
            : ProviderMCPSummary.chartBuckets(from: summaries, granularity: .day, endingOn: store.now)
        let todaySlot = dayBuckets.last
        let periodLabelShort: String = {
            if granularity == .day { return "30d" }
            let isCapped = (granularity == .week && buckets.count >= 52)
                || (granularity == .month && buckets.count >= 24)
            if isCapped {
                return granularity == .week ? "\(buckets.count)w" : "\(buckets.count)m"
            }
            return "All-time"
        }()

        switch scope {
        case .mcp:
            let todayCalls = todaySlot?.mcpCalls ?? 0
            let latestActive = dayBuckets.last(where: \.hasMCPUsage)
            let todayPrimary = todayCalls > 0
                ? QuotaFormatter.compactTokenText(todayCalls)
                : (latestActive.map { QuotaFormatter.compactTokenText($0.mcpCalls) } ?? "0")
            let todaySecondary = todayCalls > 0
                ? "Today"
                : (latestActive.map { QuotaFormatter.shortDayLabel(from: $0.id) } ?? "No calls")

            let activeDaysCount = buckets.reduce(0) { $0 + $1.mcpActiveDaysCount }
            let avgPrimary = activeDaysCount > 0
                ? "\(QuotaFormatter.compactTokenText(max(1, Int((Double(totalMCPCalls) / Double(activeDaysCount)).rounded()))))/d"
                : "—"
            let avgSecondary = activeDaysCount > 0
                ? "\(activeDaysCount) active \(activeDaysCount == 1 ? "day" : "days")"
                : "\(configuredOnlyCount) ready"
            let totalSecondary = activeServerCount > 0
                ? "\(activeServerCount) \(activeServerCount == 1 ? "server" : "servers")"
                : "\(configuredOnlyCount) configured"

            HStack(spacing: 6) {
                kpiTile(title: "Today", primary: todayPrimary, secondary: todaySecondary)
                kpiTile(title: "\(periodLabelShort) Calls", primary: QuotaFormatter.compactTokenText(totalMCPCalls), secondary: totalSecondary)
                kpiTile(title: "Daily Avg", primary: avgPrimary, secondary: avgSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)

        case .builtIn:
            let todayCalls = todaySlot?.builtInCalls ?? 0
            let latestActive = dayBuckets.last(where: \.hasBuiltInUsage)
            let todayPrimary = todayCalls > 0
                ? QuotaFormatter.compactTokenText(todayCalls)
                : (latestActive.map { QuotaFormatter.compactTokenText($0.builtInCalls) } ?? "0")
            let todaySecondary = todayCalls > 0
                ? "Today"
                : (latestActive.map { QuotaFormatter.shortDayLabel(from: $0.id) } ?? "No calls")

            let activeDaysCount = buckets.reduce(0) { $0 + $1.builtInActiveDaysCount }
            let avgPrimary = activeDaysCount > 0
                ? "\(QuotaFormatter.compactTokenText(max(1, Int((Double(totalBuiltInCalls) / Double(activeDaysCount)).rounded()))))/d"
                : "—"
            let avgSecondary = activeDaysCount > 0
                ? "\(activeDaysCount) active \(activeDaysCount == 1 ? "day" : "days")"
                : "No calls"

            HStack(spacing: 6) {
                kpiTile(title: "Today", primary: todayPrimary, secondary: todaySecondary)
                kpiTile(
                    title: "\(periodLabelShort) Calls",
                    primary: QuotaFormatter.compactTokenText(totalBuiltInCalls),
                    secondary: "\(activeCategoryCount) \(activeCategoryCount == 1 ? "category" : "categories")"
                )
                kpiTile(title: "Daily Avg", primary: avgPrimary, secondary: avgSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)

        case .all:
            let todayTotal = todaySlot?.totalCalls ?? 0
            let latestActive = dayBuckets.last(where: \.hasUsage)
            let targetSlot = todayTotal > 0 ? todaySlot : latestActive

            let todayPrimary = targetSlot.map { QuotaFormatter.compactTokenText($0.totalCalls) } ?? "0"
            let todaySecondary: String = {
                if let slot = targetSlot, slot.totalCalls > 0 {
                    if todayTotal > 0 {
                        return "\(QuotaFormatter.compactTokenText(slot.mcpCalls))M · \(QuotaFormatter.compactTokenText(slot.builtInCalls))B"
                    }
                    return QuotaFormatter.shortDayLabel(from: slot.id)
                }
                return "No calls"
            }()

            let activeDaysCount = buckets.reduce(0) { $0 + $1.combinedActiveDaysCount }
            let mcpSecondary = activeServerCount > 0
                ? "\(activeServerCount) \(activeServerCount == 1 ? "server" : "servers")"
                : "\(configuredOnlyCount) configured"
            let builtInSecondary = activeDaysCount > 0
                ? "\(activeDaysCount) active \(activeDaysCount == 1 ? "day" : "days")"
                : "\(activeCategoryCount) categories"

            HStack(spacing: 6) {
                kpiTile(title: "Today", primary: todayPrimary, secondary: todaySecondary)
                    .help(targetSlot.map { "MCP: \($0.mcpCalls.formatted()) · Built-in: \($0.builtInCalls.formatted())" } ?? "")
                kpiTile(title: "\(periodLabelShort) MCP", primary: QuotaFormatter.compactTokenText(totalMCPCalls), secondary: mcpSecondary)
                kpiTile(title: "\(periodLabelShort) Built-in", primary: QuotaFormatter.compactTokenText(totalBuiltInCalls), secondary: builtInSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func kpiTile(title: String, primary: String, secondary: String) -> some View {
        AppleMetricTile(title: title, primary: primary, secondary: secondary)
    }

    @ViewBuilder
    private func inspectedBucketSection(
        bucketID: String,
        bucket: ToolChartBucket?,
        granularity: ToolChartGranularity,
        scope: ToolDetailScope,
        colorMap: [String: Color],
        serverLookup: [String: MCPServerUsage]
    ) -> some View {
        let bucketTitle = bucket?.detailTitle ?? QuotaFormatter.shortDayLabel(from: bucketID)
        let mcpCount = scope == .builtIn ? 0 : (bucket?.mcpCalls ?? 0)
        let builtInCount = scope == .mcp ? 0 : (bucket?.builtInCalls ?? 0)
        let combinedCount = mcpCount + builtInCount
        let activeDays: Int = {
            guard let bucket, granularity != .day else { return 0 }
            switch scope {
            case .mcp: return bucket.mcpActiveDaysCount
            case .builtIn: return bucket.builtInActiveDaysCount
            case .all: return bucket.combinedActiveDaysCount
            }
        }()
        let activeDaysSuffix = activeDays > 0 ? " · \(activeDays)d" : ""

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                let callsLabel = combinedCount > 0
                    ? "\(combinedCount.formatted()) \(combinedCount == 1 ? "call" : "calls")"
                    : "No calls"
                Text("\(bucketTitle) · \(callsLabel)\(activeDaysSuffix)")
                    .font(DS.Typography.sectionLabel)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)

                Spacer(minLength: 4)

                if model.pinnedDayID != nil {
                    Button(granularity == .day ? "30d" : "All") {
                        model.clearInspection()
                    }
                    .appleGlassButtonStyle(prominent: false)
                }
            }

            if scope != .builtIn,
               let bucket,
               !bucket.mcpCallsByServer.isEmpty {
                let serverTotal = max(1, bucket.mcpCalls)
                let sortedServers = bucket.mcpCallsByServer.sorted { lhs, rhs in
                    if lhs.value != rhs.value {
                        return lhs.value > rhs.value
                    }
                    return lhs.key.localizedCaseInsensitiveCompare(rhs.key) == .orderedAscending
                }

                if scope == .all {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.purple)
                            .frame(width: 6, height: 6)
                        Text("MCP Servers")
                            .font(DS.Typography.micro)
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(sortedServers, id: \.key) { serverName, count in
                        let meta = serverLookup[serverName.lowercased()]
                        let displayName = meta?.displayName ?? MCPUsageParser.displayName(for: serverName)
                        let color = ModelColorPalette.color(for: serverName, in: colorMap)
                        let share = Double(count) / Double(serverTotal)

                        inspectedShareRow(
                            title: displayName,
                            providerID: meta?.providerID,
                            symbolName: nil,
                            count: count,
                            share: share,
                            color: color,
                            helpText: meta?.summary
                        )
                    }
                }
            }

            if scope != .mcp,
               let bucket,
               !bucket.builtInCallsByCategory.isEmpty {
                let builtInTotal = max(1, bucket.builtInCalls)
                let sortedCategories = bucket.builtInCallsByCategory.compactMap { key, count -> (BuiltInToolCategory, Int)? in
                    guard count > 0, let cat = BuiltInToolCategory(rawValue: key) else { return nil }
                    return (cat, count)
                }
                .sorted { lhs, rhs in
                    if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                    return lhs.0.displayName < rhs.0.displayName
                }

                if scope == .all {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(DS.Colors.tealText(for: colorScheme))
                            .frame(width: 6, height: 6)
                        Text("Built-in Tools")
                            .font(DS.Typography.micro)
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, mcpCount > 0 ? 2 : 0)
                }

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(sortedCategories, id: \.0.id) { category, count in
                        inspectedShareRow(
                            title: category.displayName,
                            providerID: nil,
                            symbolName: category.symbolName,
                            count: count,
                            share: Double(count) / Double(builtInTotal),
                            color: Self.color(for: category, colorScheme: colorScheme),
                            helpText: category.summary
                        )
                    }
                }
            }

            if combinedCount == 0 {
                Text("\(bucketTitle) · No tool calls recorded")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 3)
            }
        }
    }

    private func inspectedShareRow(
        title: String,
        providerID: ProviderID?,
        symbolName: String?,
        count: Int,
        share: Double,
        color: Color,
        helpText: String? = nil
    ) -> some View {
        HStack(alignment: .center, spacing: 7) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(color)
                .frame(width: 3, height: 22)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if let symbolName {
                        Image(systemName: symbolName)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(color)
                    }
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                    if let providerID {
                        ProviderIconView(providerID: providerID, size: 10)
                    }
                    Spacer(minLength: 4)
                    Text("\(QuotaFormatter.compactTokenText(count)) · \(QuotaFormatter.usedPercentText(share * 100))")
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(DS.Colors.track(for: colorScheme))
                        Capsule()
                            .fill(color)
                            .frame(width: max(share > 0 ? 4 : 0, geometry.size.width * share))
                    }
                }
                .frame(height: 3.5)
            }
        }
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .help(helpText.map { "\(title) — \($0)" } ?? title)
    }

    private func aggregatedServersSection(
        usedServers: [MCPServerUsage],
        totalCalls: Int,
        periodLabel: String,
        colorMap: [String: Color],
        showProviderBadge: Bool
    ) -> some View {
        let denominator = max(1, totalCalls)

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("MCP Servers (\(periodLabel))")
                    .font(DS.Typography.sectionLabel)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(usedServers.count) \(usedServers.count == 1 ? "server" : "servers")")
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 7) {
                ForEach(usedServers) { server in
                    serverBreakdownRow(
                        server: server,
                        shareFraction: Double(server.callCount) / Double(denominator),
                        color: ModelColorPalette.color(for: server.serverName, in: colorMap),
                        showProviderBadge: showProviderBadge
                    )
                }
            }
        }
    }

    private func aggregatedBuiltInSection(
        categories: [BuiltInToolCategoryUsage],
        totalCalls: Int,
        periodLabel: String
    ) -> some View {
        let denominator = max(1, totalCalls)

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Built-in Tools (\(periodLabel))")
                    .font(DS.Typography.sectionLabel)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(QuotaFormatter.compactTokenText(totalCalls)) calls")
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            VStack(alignment: .leading, spacing: 7) {
                ForEach(categories) { usage in
                    builtInCategoryRow(
                        usage: usage,
                        shareFraction: Double(usage.callCount) / Double(denominator),
                        color: Self.color(for: usage.category, colorScheme: colorScheme)
                    )
                }
            }
        }
    }

    private func serverBreakdownRow(
        server: MCPServerUsage,
        shareFraction: Double,
        color: Color,
        showProviderBadge: Bool
    ) -> some View {
        let isExpanded = model.expandedServerIDs.contains(server.id)
        let visibleTools = Array(server.topTools.prefix(isExpanded ? 8 : 3))
        let expandHint = server.topTools.count > 3 ? "Click to show all \(server.topTools.count) tools" : nil
        let helpText = [server.serverName, server.summary, expandHint]
            .compactMap { $0 }
            .joined(separator: " · ")

        return breakdownRowContainer(
            title: server.displayName,
            summary: server.summary,
            symbolName: nil,
            providerID: showProviderBadge ? server.providerID : nil,
            callCount: server.callCount,
            sessionCount: server.sessionCount,
            lastUsedAt: server.lastUsedAt,
            isActiveSession: server.isActiveSession,
            shareFraction: shareFraction,
            color: color,
            allTools: server.topTools,
            visibleTools: visibleTools,
            isExpanded: isExpanded,
            collapsedLimit: 3,
            helpText: helpText
        ) {
            model.toggleServerExpansion(server.id)
        }
    }

    private func builtInCategoryRow(
        usage: BuiltInToolCategoryUsage,
        shareFraction: Double,
        color: Color
    ) -> some View {
        let isExpanded = model.expandedCategoryIDs.contains(usage.id)
        let visibleTools = Array(usage.topTools.prefix(isExpanded ? 10 : 3))
        let expandHint = usage.topTools.count > 3 ? "Click to show all \(usage.topTools.count) native tools" : nil
        let helpText = [usage.category.displayName, usage.category.summary, expandHint]
            .compactMap { $0 }
            .joined(separator: " · ")

        return breakdownRowContainer(
            title: usage.category.displayName,
            summary: usage.category.summary,
            symbolName: usage.category.symbolName,
            providerID: nil,
            callCount: usage.callCount,
            sessionCount: usage.sessionCount,
            lastUsedAt: usage.lastUsedAt,
            isActiveSession: usage.isActiveSession,
            shareFraction: shareFraction,
            color: color,
            allTools: usage.topTools,
            visibleTools: visibleTools,
            isExpanded: isExpanded,
            collapsedLimit: 3,
            helpText: helpText
        ) {
            model.toggleCategoryExpansion(usage.id)
        }
    }

    private func breakdownRowContainer(
        title: String,
        summary: String?,
        symbolName: String?,
        providerID: ProviderID?,
        callCount: Int,
        sessionCount: Int,
        lastUsedAt: Date?,
        isActiveSession: Bool,
        shareFraction: Double,
        color: Color,
        allTools: [MCPToolCallCount],
        visibleTools: [MCPToolCallCount],
        isExpanded: Bool,
        collapsedLimit: Int,
        helpText: String,
        onToggle: @escaping () -> Void
    ) -> some View {
        ExpandableToolBreakdownRow(
            title: title,
            summary: summary,
            symbolName: symbolName,
            providerID: providerID,
            callCount: callCount,
            sessionCount: sessionCount,
            lastUsedAt: lastUsedAt,
            now: store.now,
            isActiveSession: isActiveSession,
            shareFraction: shareFraction,
            color: color,
            allTools: allTools,
            visibleTools: visibleTools,
            isExpanded: isExpanded,
            collapsedLimit: collapsedLimit,
            helpText: helpText,
            onToggle: onToggle
        )
    }

    private func configuredOnlySection(groups: [ProviderMCPSummary]) -> some View {
        let totalReady = groups.reduce(0) { $0 + $1.configuredOnlyServers.count }

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Configured & Ready")
                    .font(DS.Typography.sectionLabel)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(totalReady) idle")
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 7) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            ProviderIconView(providerID: group.providerID, size: 11)
                            Text(group.providerID.displayName)
                                .font(.system(size: 10.5, weight: .semibold))
                            Spacer()
                            Text(configSourceLabel(for: group.providerID))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        WrappingFlowLayout(horizontalSpacing: 4, verticalSpacing: 4) {
                            ForEach(group.configuredOnlyServers) { server in
                                let idleHelp = server.summary.map {
                                    "\(server.displayName) — \($0) · Configured locally (no tool calls in last 30d)"
                                } ?? "\(server.displayName) · Configured locally (no tool calls in last 30d)"

                                Text(server.displayName)
                                    .font(DS.Typography.micro)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(
                                        Capsule()
                                            .fill(DS.Colors.controlFill(for: colorScheme))
                                    )
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5)
                                    )
                                    .help(idleHelp)
                            }
                        }
                    }
                }
            }
        }
    }

    private func configSourceLabel(for providerID: ProviderID) -> String {
        switch providerID {
        case .claude:
            return "~/.claude.json"
        case .codex:
            return "~/.codex/config.toml"
        case .antigravity:
            return "mcp_config.json"
        default:
            return "local config"
        }
    }

    private var provenanceFooter: some View {
        HStack(spacing: 4) {
            Image(systemName: "info.circle")
                .font(.system(size: 9.5))
            Text("Scanned from local session transcripts, MCP configs & metadata")
        }
        .font(.system(size: 9.5))
        .foregroundStyle(.secondary)
    }

    private static func color(for category: BuiltInToolCategory, colorScheme: ColorScheme = .dark) -> Color {
        switch category {
        case .shell:
            return DS.Colors.tealText(for: colorScheme)
        case .files:
            return DS.Colors.serviceStateText(.maintenance, for: colorScheme)
        case .web:
            return DS.Colors.cyanText(for: colorScheme)
        case .agents:
            return colorScheme == .dark
                ? Color(red: 0.925, green: 0.678, blue: 0.220)
                : Color(red: 0.740, green: 0.460, blue: 0.020)
        case .other:
            return colorScheme == .dark
                ? Color(red: 0.520, green: 0.560, blue: 0.640)
                : Color(red: 0.360, green: 0.400, blue: 0.480)
        }
    }

    private static func compareServers(_ lhs: MCPServerUsage, _ rhs: MCPServerUsage) -> Bool {
        if lhs.callCount != rhs.callCount {
            return lhs.callCount > rhs.callCount
        }
        let lhsDate = lhs.lastUsedAt ?? .distantPast
        let rhsDate = rhs.lastUsedAt ?? .distantPast
        if lhsDate != rhsDate {
            return lhsDate > rhsDate
        }
        return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
    }

    private static func uniqueServerNames(from servers: [MCPServerUsage]) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        for server in servers {
            let lower = server.serverName.lowercased()
            if seen.insert(lower).inserted {
                result.append(server.serverName)
            }
        }
        return result
    }

    private static func mergeBuiltInCategories(from items: [BuiltInToolCategoryUsage]) -> [BuiltInToolCategoryUsage] {
        struct MutableCategoryAggregate {
            let category: BuiltInToolCategory
            var callCount: Int = 0
            var sessionCount: Int = 0
            var lastUsedAt: Date?
            var isActiveSession: Bool = false
            var toolCounts: [String: Int] = [:]
            var toolSummaries: [String: String] = [:]
        }

        var mergedByCategory: [BuiltInToolCategory: MutableCategoryAggregate] = [:]
        for item in items {
            var agg = mergedByCategory[item.category] ?? MutableCategoryAggregate(category: item.category)
            agg.callCount += item.callCount
            agg.sessionCount += item.sessionCount
            if item.isActiveSession {
                agg.isActiveSession = true
            }
            if let itemLast = item.lastUsedAt {
                if let currentMax = agg.lastUsedAt {
                    if itemLast > currentMax {
                        agg.lastUsedAt = itemLast
                    }
                } else {
                    agg.lastUsedAt = itemLast
                }
            }
            for tool in item.topTools {
                agg.toolCounts[tool.toolName, default: 0] += tool.callCount
                if agg.toolSummaries[tool.toolName] == nil, let summary = tool.summary {
                    agg.toolSummaries[tool.toolName] = summary
                }
            }
            mergedByCategory[item.category] = agg
        }

        return mergedByCategory.values.map { agg in
            let topTools = agg.toolCounts
                .map { MCPToolCallCount(toolName: $0.key, callCount: $0.value, summary: agg.toolSummaries[$0.key]) }
                .sorted { lhs, rhs in
                    if lhs.callCount != rhs.callCount {
                        return lhs.callCount > rhs.callCount
                    }
                    return lhs.toolName.localizedCaseInsensitiveCompare(rhs.toolName) == .orderedAscending
                }
                .prefix(10)

            return BuiltInToolCategoryUsage(
                providerID: .claude,
                category: agg.category,
                callCount: agg.callCount,
                sessionCount: agg.sessionCount,
                topTools: Array(topTools),
                lastUsedAt: agg.lastUsedAt,
                isActiveSession: agg.isActiveSession
            )
        }
        .sorted { lhs, rhs in
            if lhs.callCount != rhs.callCount {
                return lhs.callCount > rhs.callCount
            }
            let lhsDate = lhs.lastUsedAt ?? .distantPast
            let rhsDate = rhs.lastUsedAt ?? .distantPast
            if lhsDate != rhsDate {
                return lhsDate > rhsDate
            }
            return lhs.category.displayName.localizedCaseInsensitiveCompare(rhs.category.displayName) == .orderedAscending
        }
    }
}

private struct ExpandableToolBreakdownRow: View {
    let title: String
    let summary: String?
    let symbolName: String?
    let providerID: ProviderID?
    let callCount: Int
    let sessionCount: Int
    let lastUsedAt: Date?
    let now: Date
    let isActiveSession: Bool
    let shareFraction: Double
    let color: Color
    let allTools: [MCPToolCallCount]
    let visibleTools: [MCPToolCallCount]
    let isExpanded: Bool
    let collapsedLimit: Int
    let helpText: String
    let onToggle: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var isExpandable: Bool {
        allTools.count > collapsedLimit
    }

    var body: some View {
        let clampedShare = max(0, min(1, shareFraction))
        let hasSummary = !(summary?.isEmpty ?? true)
        let rowContent = HStack(alignment: .top, spacing: 7) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(color)
                .frame(width: 3, height: hasSummary ? 36 : 28)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if isActiveSession {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 5, height: 5)
                        }

                        if let symbolName {
                            Image(systemName: symbolName)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(color)
                        }

                        Text(title)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if let providerID {
                            ProviderIconView(providerID: providerID, size: 11)
                        }

                        Spacer(minLength: 4)

                        Text("\(QuotaFormatter.compactTokenText(callCount)) calls")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .layoutPriority(1)

                        Text(QuotaFormatter.usedPercentText(clampedShare * 100.0))
                            .font(.system(size: 10, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .layoutPriority(1)
                    }

                    if let summary, !summary.isEmpty {
                        Text(summary)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(isExpanded ? 2 : 1)
                            .truncationMode(.tail)
                    }
                }

                HStack(spacing: 4) {
                    Text("\(sessionCount) \(sessionCount == 1 ? "session" : "sessions")")
                    if let lastUsedAt {
                        Text("·")
                        Text(QuotaFormatter.relativeUpdatedText(from: lastUsedAt, now: now))
                    }
                    Spacer(minLength: 4)
                    if isExpandable {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(isHovered || isExpanded ? .primary : .secondary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    }
                }
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .monospacedDigit()

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(DS.Colors.track(for: colorScheme))
                        Capsule()
                            .fill(color)
                            .frame(width: max(clampedShare > 0 ? 4 : 0, geometry.size.width * clampedShare))
                    }
                }
                .frame(height: 3.5)

                if !visibleTools.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(visibleTools) { tool in
                            let toolShare = callCount > 0
                                ? max(0, min(1, Double(tool.callCount) / Double(callCount)))
                                : 0
                            ToolBreakdownItemRow(
                                tool: tool,
                                share: toolShare,
                                accentColor: color
                            )
                        }

                        if !isExpanded && allTools.count > collapsedLimit {
                            Text("+\(allTools.count - collapsedLimit) more tools (click to expand)")
                                .font(DS.Typography.micro)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 2)
                    .appleInsetSurface(cornerRadius: DS.Radius.compact, padding: 6, recessed: true)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                .fill(isExpanded || (isExpandable && isHovered) ? DS.Colors.insetHoverFill(for: colorScheme) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                .strokeBorder(
                    isExpanded ? DS.Colors.hairlineBorder(for: colorScheme) : Color.clear,
                    lineWidth: 0.6
                )
        )
        .contentShape(Rectangle())
        .animation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion), value: isHovered)

        Group {
            if isExpandable {
                Button {
                    withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                        onToggle()
                    }
                } label: {
                    rowContent
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isHovered = hovering
                }
            } else {
                rowContent
            }
        }
        .help(helpText)
    }
}

private struct ToolBreakdownItemRow: View {
    let tool: MCPToolCallCount
    let share: Double
    let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme

    private var hasSummary: Bool {
        !(tool.summary?.isEmpty ?? true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1.5) {
            HStack(spacing: 6) {
                Text(tool.toolName)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(hasSummary ? Color.primary.opacity(0.85) : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(DS.Colors.track(for: colorScheme))
                        Capsule()
                            .fill(accentColor.opacity(0.78))
                            .frame(width: max(share > 0 ? 3 : 0, proxy.size.width * share))
                    }
                }
                .frame(width: 44, height: 3)

                Text("\(tool.callCount)")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 22, alignment: .trailing)
            }

            if let toolSummary = tool.summary, !toolSummary.isEmpty {
                Text(toolSummary)
                    .font(.system(size: 9))
                    .foregroundStyle(Color.secondary.opacity(0.88))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .contentShape(Rectangle())
        .help(tool.summary.map { "\(tool.toolName) — \($0)" } ?? tool.toolName)
    }
}

private struct ToolChartSegment: Identifiable {
    let id: String
    let color: Color
    let share: Double
    let minHeight: CGFloat
}

private struct ToolChartRenderSlot: Identifiable {
    let id: String
    let label: String
    let detailTitle: String
    let totalCalls: Int
    let segments: [ToolChartSegment]

    var hasUsage: Bool { totalCalls > 0 }
}

/// Shared stacked bar chart rendering daily, weekly, or monthly MCP/built-in tool calls.
private struct StackedToolBarChartView: View {
    let slots: [ToolChartRenderSlot]
    let granularity: ToolChartGranularity
    let inspectedDayID: String?
    let pinnedDayID: String?
    let legendItems: [(String, Color)]
    let onHoverDay: (String?) -> Void
    let onTapDay: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private let plotHeight: CGFloat = 76
    private let dotHeadroom: CGFloat = 8
    private let yAxisWidth: CGFloat = 30

    private var maxChartCalls: Int {
        max(1, slots.map(\.totalCalls).max() ?? 1)
    }

    var body: some View {
        let topTick = QuotaFormatter.compactTokenText(maxChartCalls)
        let midValue = Int((Double(maxChartCalls) * 0.5).rounded())
        let midTick: String? = (maxChartCalls > 1 && midValue > 0 && midValue < maxChartCalls)
            ? QuotaFormatter.compactTokenText(midValue)
            : nil
        let barSpacing: CGFloat = slots.count <= 6 ? 6 : (slots.count <= 14 ? 3 : (slots.count > 36 ? 1.5 : 2))

        VStack(alignment: .leading, spacing: 4) {
            if !legendItems.isEmpty {
                HStack(spacing: 10) {
                    Spacer()
                    ForEach(legendItems, id: \.0) { label, color in
                        HStack(spacing: 4) {
                            Circle()
                                .fill(color)
                                .frame(width: 6, height: 6)
                            Text(label)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            HStack(alignment: .bottom, spacing: 6) {
                VStack(alignment: .trailing) {
                    Text(topTick)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer()
                    if let midTick {
                        Text(midTick)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Spacer()
                    }
                    Text("0")
                        .lineLimit(1)
                }
                .font(.system(size: 9))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: yAxisWidth, height: plotHeight, alignment: .trailing)

                ZStack(alignment: .bottom) {
                    VStack {
                        gridLine
                        Spacer()
                        gridLine
                        Spacer()
                        gridLine
                    }
                    .frame(height: plotHeight)

                    HStack(alignment: .bottom, spacing: barSpacing) {
                        ForEach(slots) { slot in
                            barColumn(for: slot)
                        }
                    }
                    .frame(height: plotHeight + dotHeadroom, alignment: .bottom)
                }
            }

            HStack(spacing: 6) {
                Color.clear
                    .frame(width: yAxisWidth, height: 1)

                if granularity != .day && slots.count <= 6 {
                    HStack(spacing: barSpacing) {
                        ForEach(slots) { slot in
                            let isInspected = inspectedDayID == slot.id
                            Text(slot.label)
                                .fontWeight(isInspected ? .semibold : .regular)
                                .foregroundStyle(isInspected ? .primary : .secondary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .font(.system(size: 9))
                } else {
                    HStack {
                        if let first = slots.first {
                            Text(first.label)
                                .lineLimit(1)
                        }
                        Spacer()
                        if let inspectedDayID,
                           let inspected = slots.first(where: { $0.id == inspectedDayID }) {
                            Text(granularity == .day ? inspected.label : inspected.detailTitle)
                                .fontWeight(.semibold)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                        }
                        if let last = slots.last {
                            Text(last.label)
                                .lineLimit(1)
                        }
                    }
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                }
            }
        }
        .appleInsetSurface(cornerRadius: DS.Radius.inset, padding: 9)
    }

    private var gridLine: some View {
        Rectangle()
            .fill(DS.Colors.chartGridline(for: colorScheme))
            .frame(height: 0.75)
    }

    private func barColumn(for slot: ToolChartRenderSlot) -> some View {
        let totalCalls = slot.totalCalls
        let isInspected = inspectedDayID == slot.id
        let isPinned = pinnedDayID == slot.id
        let hasOtherInspection = inspectedDayID != nil && !isInspected
        let fraction = maxChartCalls > 0 ? min(1.0, Double(totalCalls) / Double(maxChartCalls)) : 0
        let totalBarHeight = totalCalls > 0 ? max(3.0, CGFloat(fraction) * plotHeight) : 0
        let maxBarWidth: CGFloat? = slots.count <= 6 ? 28 : (slots.count <= 14 ? 20 : nil)
        let segmentGap: CGFloat = (totalBarHeight >= 10 && slot.segments.count > 1) ? 0.5 : 0
        let usableSegmentHeight = max(1, totalBarHeight - segmentGap * CGFloat(max(0, slot.segments.count - 1)))

        return ZStack(alignment: .bottom) {
            if isInspected {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(DS.Colors.chartHoverColumn(for: colorScheme))
                    .frame(height: plotHeight)
            }

            if totalBarHeight > 0 {
                VStack(spacing: 0) {
                    if isPinned {
                        Circle()
                            .fill(Color.accentColor)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.65), lineWidth: 0.75))
                            .frame(width: 5, height: 5)
                            .padding(.bottom, 2)
                    } else if isInspected {
                        Circle()
                            .fill(Color.primary.opacity(0.78))
                            .frame(width: 4, height: 4)
                            .padding(.bottom, 2)
                    }

                    VStack(spacing: segmentGap) {
                        ForEach(slot.segments.reversed()) { segment in
                            let segHeight = usableSegmentHeight * CGFloat(segment.share)
                            Rectangle()
                                .fill(segment.color)
                                .frame(height: max(0.75, segHeight))
                        }
                    }
                    .frame(maxWidth: maxBarWidth ?? .infinity)
                    .frame(height: totalBarHeight, alignment: .bottom)
                    .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                }
                .opacity(hasOtherInspection ? 0.50 : 1.0)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: plotHeight + dotHeadroom, alignment: .bottom)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                onHoverDay(slot.id)
            } else if inspectedDayID == slot.id {
                onHoverDay(nil)
            }
        }
        .onTapGesture {
            if slot.hasUsage {
                onTapDay(slot.id)
            }
        }
    }
}
