import SwiftUI
import AIStatsBarCore

enum DetailMetricMode: String, CaseIterable {
    case tokens = "Tokens"
    case cost = "Cost"
}

enum ProviderDetailPeriod: String, CaseIterable, Identifiable {
    case thisSession = "This Session"
    case day = "Day"
    case week = "Week"
    case month = "Month"

    var id: String { rawValue }

    var segmentTitle: String {
        self == .thisSession ? "Session" : rawValue
    }

    var chartGranularity: CostChartGranularity? {
        switch self {
        case .thisSession: return nil
        case .day: return .day
        case .week: return .week
        case .month: return .month
        }
    }
}

@MainActor
@Observable
final class ProviderDetailPanelModel {
    var providerID: ProviderID?
    var metricMode: DetailMetricMode = .cost
    var period: ProviderDetailPeriod = .day
    var hoveredDayID: String?
    var pinnedDayID: String?

    var inspectedDayID: String? {
        hoveredDayID ?? pinnedDayID
    }

    func setProvider(_ newProviderID: ProviderID?) {
        if providerID != newProviderID {
            providerID = newProviderID
            hoveredDayID = nil
            pinnedDayID = nil
        }
    }

    func setPeriod(_ nextPeriod: ProviderDetailPeriod) {
        if period != nextPeriod {
            period = nextPeriod
            hoveredDayID = nil
            pinnedDayID = nil
        }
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
}

struct DetailPanelHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

/// Floating left-side detail panel displaying per-model colors, daily stacked chart,
/// average daily / per-1M costs, and project breakdowns for the hovered provider.
struct ProviderDetailPanelView: View {
    static let panelWidth: CGFloat = 344
    static let maxPanelHeight: CGFloat = 580

    let store: UsageStore
    @Bindable var model: ProviderDetailPanelModel
    var selectedConversationModel: String? = nil
    var isConversationsPanelOpen: Bool = false
    let onHoverChanged: (Bool) -> Void
    let onHeightChanged: (CGFloat) -> Void
    var onSelectModelForConversations: (String) -> Void = { _ in }
    var onOpenAllConversations: () -> Void = {}

    @State private var measuredContentHeight: CGFloat = 240
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeProviderID: ProviderID? {
        model.providerID
    }

    private var quotaSnapshot: ProviderQuotaSnapshot? {
        guard let activeProviderID else { return nil }
        return store.selectedSnapshot(for: activeProviderID)
    }

    private var costSnapshot: ProviderCostSnapshot? {
        guard let activeProviderID else { return nil }
        return store.costSnapshot(for: activeProviderID)
    }

    private var sessionContext: SessionContextSnapshot? {
        guard let activeProviderID else { return nil }
        return store.activeSession(for: activeProviderID)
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

    @ViewBuilder
    private var panelContent: some View {
        if let providerID = activeProviderID {
            let cost = costSnapshot
            let hasCostHistory = cost.map { !$0.daily.isEmpty || $0.resolvedTotalTokens > 0 } ?? false

            VStack(alignment: .leading, spacing: 11) {
                headerSection(providerID: providerID, hasCostHistory: hasCostHistory)

                if let cost, hasCostHistory {
                    costDashboardSection(cost)
                } else {
                    fallbackMetadataSection(providerID: providerID)
                }
            }
            .padding(DS.Spacing.lg)
        } else {
            EmptyView()
        }
    }

    private func headerSection(providerID: ProviderID, hasCostHistory: Bool) -> some View {
        let displayName = quotaSnapshot?.displayName ?? providerID.displayName

        return HStack(spacing: 9) {
            ProviderIconWell(
                providerID: providerID,
                iconSize: 16,
                containerSize: 28,
                cornerRadius: DS.Radius.control
            )

            VStack(alignment: .leading, spacing: 1.5) {
                Text(displayName)
                    .font(DS.Typography.cardTitle)
                    .lineLimit(1)

                let subtitleText: String? = {
                    let label = quotaSnapshot?.accountLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let email = quotaSnapshot?.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let plan = quotaSnapshot?.planName?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let parts = [label, email, plan]
                        .compactMap { $0 }
                        .filter { !$0.isEmpty }
                    var unique: [String] = []
                    for part in parts where !unique.contains(where: { $0.caseInsensitiveCompare(part) == .orderedSame }) {
                        unique.append(part)
                    }
                    return unique.isEmpty ? nil : unique.joined(separator: " · ")
                }()
                if let subtitle = subtitleText {
                    Text(subtitle)
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 4)

            if hasCostHistory {
                GlassSegmentedControl(
                    options: DetailMetricMode.allCases,
                    selection: $model.metricMode,
                    size: .compact
                ) { $0.rawValue }
                .fixedSize()
            }
        }
    }

    @ViewBuilder
    private func costDashboardSection(_ cost: ProviderCostSnapshot) -> some View {
        let allModels = cost.aggregatedModelSummaries
        let colorMap = ModelColorPalette.colorMap(for: allModels)
        let modelOrder = allModels.map(\.modelName)

        if let chartGranularity = model.period.chartGranularity {
            let buckets = cost.chartBuckets(granularity: chartGranularity, endingOn: store.now)
            let displayedModels: [AggregatedModelCost] = {
                guard !cost.daily.isEmpty, let first = buckets.first, let last = buckets.last else {
                    return allModels
                }
                return cost.aggregatedModelSummaries(from: first.startDate, to: last.endDate)
            }()
            let inspectedBucket = model.inspectedDayID.flatMap { bucketID in
                buckets.first(where: { $0.id == bucketID })
            }

            VStack(alignment: .leading, spacing: 6) {
                periodHeaderRow(caption: periodCaption(model.period, bucketCount: buckets.count))

                StackedUsageBarChartView(
                    buckets: buckets,
                    granularity: chartGranularity,
                    metricMode: model.metricMode,
                    currencyCode: cost.currencyCode,
                    modelOrder: modelOrder,
                    colorMap: colorMap,
                    inspectedBucketID: model.inspectedDayID,
                    pinnedBucketID: model.pinnedDayID,
                    onHoverBucket: { bucketID in
                        model.hoveredDayID = bucketID
                    },
                    onTapBucket: { bucketID in
                        model.togglePin(dayID: bucketID)
                    }
                )
            }

            kpiSummaryStrip(cost, buckets: buckets, granularity: chartGranularity)

            AppleDivider()

            if let inspectedBucket {
                inspectedBucketModelsSection(
                    bucket: inspectedBucket,
                    granularity: chartGranularity,
                    currencyCode: cost.currencyCode,
                    colorMap: colorMap
                )
            } else {
                aggregatedModelsSection(
                    cost: cost,
                    periodLabel: modelsPeriodLabel(granularity: chartGranularity, bucketCount: buckets.count),
                    models: displayedModels,
                    colorMap: colorMap
                )
            }

            if !cost.projects.isEmpty {
                AppleDivider()
                projectsSection(cost.projects, currencyCode: cost.currencyCode)
            }

            if let providerID = activeProviderID {
                AppleDivider()
                conversationsLinkRow(providerID: providerID, historyLabel: cost.historyLabel)
            }

            provenanceFooter(cost)
        } else {
            periodHeaderRow(caption: periodCaption(.thisSession, bucketCount: 0))

            if let providerID = activeProviderID {
                thisSessionSection(providerID: providerID, cost: cost, colorMap: colorMap)

                AppleDivider()
                conversationsLinkRow(providerID: providerID, historyLabel: cost.historyLabel)
            }

            provenanceFooter(cost)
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
                options: ProviderDetailPeriod.allCases,
                selection: model.period,
                size: .compact,
                label: { $0.segmentTitle }
            ) { period in
                model.setPeriod(period)
                if period == .thisSession, let providerID = activeProviderID {
                    Task {
                        await store.loadConversationsIfNeeded(for: providerID)
                    }
                }
            }
            .fixedSize()
        }
    }

    private func periodCaption(_ period: ProviderDetailPeriod, bucketCount: Int) -> String {
        switch period {
        case .thisSession: return "This Session"
        case .day: return "Daily (30d)"
        case .week: return "Weekly (\(bucketCount)w)"
        case .month: return "Monthly (\(bucketCount)m)"
        }
    }

    private func modelsPeriodLabel(granularity: CostChartGranularity, bucketCount: Int) -> String {
        switch granularity {
        case .day:
            return "Last 30 days"
        case .week:
            return bucketCount >= 52 ? "Last \(bucketCount)w" : "All history"
        case .month:
            return bucketCount >= 24 ? "Last \(bucketCount)m" : "All history"
        }
    }

    @ViewBuilder
    private func thisSessionSection(
        providerID: ProviderID,
        cost: ProviderCostSnapshot,
        colorMap: [String: Color]
    ) -> some View {
        let conversations = store.conversations(for: providerID)
        let isLoading = store.isLoadingConversations(for: providerID)
        let active = store.activeSession(for: providerID)

        let matchedConversation: ConversationCostSummary? = {
            guard !conversations.isEmpty else { return nil }
            if let active {
                if let exact = conversations.first(where: { conv in
                    let prefix = "\(providerID.rawValue):"
                    let rawID = conv.id.hasPrefix(prefix) ? String(conv.id.dropFirst(prefix.count)) : conv.id
                    let titleShort = conv.title.hasPrefix("Session ") ? String(conv.title.dropFirst("Session ".count)) : rawID
                    return ConversationCostService.matchesShortID(active.sessionID, shortID: rawID)
                        || ConversationCostService.matchesShortID(active.sessionID, shortID: titleShort)
                }) {
                    return exact
                }
            }
            return conversations.max {
                ($0.updatedAt ?? .distantPast) < ($1.updatedAt ?? .distantPast)
            } ?? conversations.first
        }()

        if matchedConversation == nil && active == nil {
            if isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading current session…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            } else {
                Text("No active or recent session found in local logs.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            }
        } else {
            let sessionTitle = matchedConversation?.title ?? active?.title ?? "Latest Session"
            let projectName = matchedConversation?.projectName
            let effectiveUpdated = [matchedConversation?.updatedAt, active?.updatedAt].compactMap { $0 }.max()
            let isLive = active.map { $0.isLive || store.now.timeIntervalSince($0.updatedAt) <= 1800 } ?? false

            let sessionTokens = matchedConversation?.totalTokens ?? active?.usedTokens ?? 0
            let sessionCost = matchedConversation?.totalCostUSD
            let inTok = matchedConversation?.inputTokens ?? 0
            let cacheTok = matchedConversation?.cacheReadTokens ?? 0
            let outTok = matchedConversation?.outputTokens ?? 0

            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    if isLive {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                    }
                    Text(sessionTitle)
                        .font(DS.Typography.sectionLabel)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let projectName, !projectName.isEmpty {
                        Text(projectName)
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(DS.Colors.controlFill(for: colorScheme))
                            .overlay(Capsule().strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5))
                            .clipShape(Capsule())
                            .lineLimit(1)
                            .layoutPriority(0.5)
                    }

                    Spacer(minLength: 4)

                    if let effectiveUpdated {
                        Text(QuotaFormatter.relativeUpdatedText(from: effectiveUpdated, now: store.now))
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
                .appleInsetSurface(cornerRadius: DS.Radius.inset, padding: 9)

                let thirdTitle: String = active != nil ? "Context" : "Activity"
                let thirdPrimary: String = {
                    if let active {
                        return QuotaFormatter.usedPercentText(active.usedPercent)
                    }
                    if let reqs = matchedConversation?.requestCount {
                        return "\(reqs)"
                    }
                    return "—"
                }()
                let thirdSecondary: String = {
                    if let active {
                        return "\(QuotaFormatter.compactTokenText(active.usedTokens))/\(QuotaFormatter.compactTokenText(active.contextWindowTokens))"
                    }
                    if let ts = matchedConversation?.timestampLabel {
                        return ts
                    }
                    return "Local log"
                }()

                let costSecondary: String = {
                    if let reqs = matchedConversation?.requestCount, reqs > 0 {
                        return "\(reqs) \(reqs == 1 ? "request" : "requests")"
                    }
                    if active != nil {
                        return sessionCost == nil ? "Unpriced" : "Active session"
                    }
                    return "Latest log"
                }()

                let tokenSecondary: String = {
                    if let sessionCost, sessionTokens > 0 {
                        let perMillion = sessionCost / (Double(sessionTokens) / 1_000_000.0)
                        return "\(QuotaFormatter.currencyText(perMillion, currencyCode: cost.currencyCode))/1M"
                    }
                    if inTok + outTok > 0 {
                        return "In \(QuotaFormatter.compactTokenText(inTok)) · Out \(QuotaFormatter.compactTokenText(outTok))"
                    }
                    return "Session tokens"
                }()

                HStack(spacing: 6) {
                    AppleMetricTile(
                        title: "Session Cost",
                        primary: QuotaFormatter.currencyText(sessionCost, currencyCode: cost.currencyCode),
                        secondary: costSecondary
                    )
                    AppleMetricTile(
                        title: "Tokens",
                        primary: QuotaFormatter.compactTokenText(sessionTokens),
                        secondary: tokenSecondary
                    )
                    AppleMetricTile(
                        title: thirdTitle,
                        primary: thirdPrimary,
                        secondary: thirdSecondary
                    )
                }
                .fixedSize(horizontal: false, vertical: true)

                if let active {
                    SessionContextRowView(session: active, now: store.now, showProviderHeader: false)
                        .appleInsetSurface(cornerRadius: DS.Radius.inset, padding: 9)
                }

                let extraSessions = store.activeSessions(for: providerID).filter { $0.id != active?.id }
                if !extraSessions.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Other Active Sessions (\(extraSessions.count))")
                            .font(DS.Typography.sectionLabel)
                            .foregroundStyle(.secondary)

                        ForEach(extraSessions) { extra in
                            SessionContextRowView(session: extra, now: store.now, showProviderHeader: false)
                                .appleInsetSurface(cornerRadius: DS.Radius.inset, padding: 9)
                        }
                    }
                }

                if inTok + cacheTok + outTok > 0 {
                    tokenCompositionStrip(input: inTok, cacheRead: cacheTok, output: outTok)
                }

                AppleDivider()

                thisSessionModelsSection(
                    conversation: matchedConversation,
                    activeSession: active,
                    currencyCode: cost.currencyCode,
                    colorMap: colorMap
                )
            }
        }
    }

    private func tokenCompositionStrip(input: Int, cacheRead: Int, output: Int) -> some View {
        let total = Double(max(1, input + cacheRead + output))
        let slices: [(key: String, value: Int, color: Color)] = [
            ("in", input, .blue),
            ("cache", cacheRead, DS.Colors.tealText(for: colorScheme)),
            ("out", output, .purple)
        ].filter { $0.value > 0 }

        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { proxy in
                let gapWidth = CGFloat(max(0, slices.count - 1)) * 1.5
                let usableWidth = max(1, proxy.size.width - gapWidth)
                HStack(spacing: 1.5) {
                    ForEach(slices, id: \.key) { slice in
                        Rectangle()
                            .fill(slice.color.opacity(0.85))
                            .frame(width: max(2, usableWidth * (Double(slice.value) / total)))
                    }
                }
                .frame(width: proxy.size.width, height: 4, alignment: .leading)
                .background(DS.Colors.track(for: colorScheme))
                .clipShape(Capsule())
            }
            .frame(height: 4)

            HStack(spacing: 8) {
                if input > 0 {
                    tokenLegendItem(label: "In", tokens: input, color: DS.Colors.serviceStateText(.maintenance, for: colorScheme))
                }
                if cacheRead > 0 {
                    tokenLegendItem(label: "Cache", tokens: cacheRead, color: DS.Colors.tealText(for: colorScheme))
                }
                if output > 0 {
                    tokenLegendItem(label: "Out", tokens: output, color: colorScheme == .dark ? Color(red: 0.78, green: 0.56, blue: 0.98) : Color(red: 0.45, green: 0.22, blue: 0.76))
                }
                Spacer()
            }
        }
    }

    private func tokenLegendItem(label: String, tokens: Int, color: Color) -> some View {
        HStack(spacing: 3.5) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            Text("\(label) \(QuotaFormatter.compactTokenText(tokens))")
                .font(DS.Typography.micro)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func thisSessionModelsSection(
        conversation: ConversationCostSummary?,
        activeSession: SessionContextSnapshot?,
        currencyCode: String,
        colorMap: [String: Color]
    ) -> some View {
        let breakdowns = conversation?.modelBreakdowns ?? []

        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Models Used (This Session)")
                    .font(DS.Typography.sectionLabel)
                    .foregroundStyle(.secondary)
                Spacer()
                if !breakdowns.isEmpty {
                    Text("\(breakdowns.count) \(breakdowns.count == 1 ? "model" : "models")")
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                } else if let extra = conversation?.additionalModelCount, extra > 0 {
                    Text("+\(extra) more")
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                }
            }

            if !breakdowns.isEmpty {
                let totalPricedCost = breakdowns.compactMap(\.costUSD).reduce(0, +)
                let totalTokens = breakdowns.reduce(0) { $0 + $1.totalTokens }

                VStack(alignment: .leading, spacing: 7) {
                    ForEach(breakdowns) { item in
                        let share: Double = {
                            if model.metricMode == .cost, totalPricedCost > 0, let cost = item.costUSD {
                                return cost / totalPricedCost
                            }
                            if totalTokens > 0 {
                                return Double(item.totalTokens) / Double(totalTokens)
                            }
                            return 0
                        }()

                        let avgLabel = item.costPerMillionTokensUSD.map {
                            "\(QuotaFormatter.currencyText($0, currencyCode: currencyCode))/1M"
                        } ?? "Session share"

                        modelBreakdownRow(
                            modelName: item.modelName,
                            color: ModelColorPalette.color(for: item.modelName, in: colorMap),
                            costText: item.costUSD.map {
                                QuotaFormatter.currencyText($0, currencyCode: currencyCode)
                            } ?? "Unpriced",
                            tokenText: QuotaFormatter.compactTokenText(item.totalTokens),
                            averageDetailText: avgLabel,
                            shareFraction: share,
                            hasUnpricedTag: item.costUSD == nil
                        )
                    }
                }
            } else if let primary = conversation?.primaryModel ?? activeSession?.modelName {
                let fallbackTokens = conversation?.totalTokens ?? activeSession?.usedTokens ?? 0
                let fallbackCost = conversation?.totalCostUSD
                let avgLabel = (fallbackCost != nil && fallbackTokens > 0)
                    ? "\(QuotaFormatter.currencyText(fallbackCost! / (Double(fallbackTokens) / 1_000_000.0), currencyCode: currencyCode))/1M"
                    : "Current model"

                modelBreakdownRow(
                    modelName: primary,
                    color: ModelColorPalette.color(for: primary, in: colorMap),
                    costText: fallbackCost.map {
                        QuotaFormatter.currencyText($0, currencyCode: currencyCode)
                    } ?? "Unpriced",
                    tokenText: QuotaFormatter.compactTokenText(fallbackTokens),
                    averageDetailText: avgLabel,
                    shareFraction: 1.0,
                    hasUnpricedTag: fallbackCost == nil
                )
            } else {
                Text("No per-model breakdown available for this session.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func kpiSummaryStrip(
        _ cost: ProviderCostSnapshot,
        buckets: [CostChartBucket],
        granularity: CostChartGranularity
    ) -> some View {
        let todayCost = cost.todayCostUSD ?? cost.latestActiveDay?.totalCostUSD
        let todayTokens = cost.todayTokens ?? cost.latestActiveDay?.totalTokens

        let periodTitle: String
        let periodCost: Double?
        let periodTokens: Int
        let activeDays: Int

        if granularity == .day {
            periodTitle = "30d Est."
            periodCost = cost.resolvedTotalCostUSD
            periodTokens = cost.resolvedTotalTokens
            let bucketActive = buckets.reduce(0) { $0 + $1.activeDaysCount }
            activeDays = bucketActive > 0 ? bucketActive : cost.activeDaysCount
        } else {
            let isCapped = (granularity == .week && buckets.count >= 52)
                || (granularity == .month && buckets.count >= 24)
            if isCapped {
                periodTitle = granularity == .week ? "\(buckets.count)w Est." : "\(buckets.count)m Est."
            } else {
                periodTitle = "All-time Est."
            }
            let bucketPriced = buckets.compactMap(\.totalCostUSD)
            let bucketCost: Double? = bucketPriced.isEmpty ? nil : bucketPriced.reduce(0, +)
            let bucketTokens = buckets.reduce(0) { $0 + $1.totalTokens }
            let bucketActive = buckets.reduce(0) { $0 + $1.activeDaysCount }
            periodCost = bucketCost ?? cost.resolvedAllTimeCostUSD
            periodTokens = bucketTokens > 0 ? bucketTokens : cost.resolvedAllTimeTokens
            activeDays = bucketActive
        }

        let dailyAvgCost: Double? = (periodCost != nil && activeDays > 0)
            ? periodCost! / Double(activeDays)
            : nil

        return HStack(spacing: 6) {
            AppleMetricTile(
                title: "Today",
                primary: QuotaFormatter.currencyText(todayCost, currencyCode: cost.currencyCode),
                secondary: todayTokens.map { "\(QuotaFormatter.compactTokenText($0)) tok" } ?? "—"
            )

            AppleMetricTile(
                title: periodTitle,
                primary: QuotaFormatter.currencyText(periodCost, currencyCode: cost.currencyCode),
                secondary: "\(QuotaFormatter.compactTokenText(periodTokens)) tok"
            )

            AppleMetricTile(
                title: "Daily Avg",
                primary: dailyAvgCost.map {
                    "\(QuotaFormatter.currencyText($0, currencyCode: cost.currencyCode))/d"
                } ?? "—",
                secondary: activeDays > 0 ? "\(activeDays) active \(activeDays == 1 ? "day" : "days")" : "No usage"
            )
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func inspectedBucketModelsSection(
        bucket: CostChartBucket,
        granularity: CostChartGranularity,
        currencyCode: String,
        colorMap: [String: Color]
    ) -> some View {
        let titleLabel = bucket.detailTitle
        let costText = QuotaFormatter.currencyText(bucket.totalCostUSD, currencyCode: currencyCode)
        let tokenText = bucket.hasUsage ? "\(QuotaFormatter.compactTokenText(bucket.totalTokens)) tok" : "No usage"
        let activeDaysSuffix = (granularity != .day && bucket.activeDaysCount > 0)
            ? " · \(bucket.activeDaysCount)d"
            : ""

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("\(titleLabel) · \(costText) · \(tokenText)\(activeDaysSuffix)")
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

            if !bucket.modelBreakdowns.isEmpty {
                let bucketTotalCost = bucket.modelBreakdowns.compactMap(\.costUSD).reduce(0, +)
                let bucketTotalTokens = bucket.modelBreakdowns.reduce(0) { $0 + $1.totalTokens }

                VStack(alignment: .leading, spacing: 7) {
                    ForEach(bucket.modelBreakdowns) { item in
                        let share: Double = {
                            if model.metricMode == .cost, bucketTotalCost > 0, let cost = item.costUSD {
                                return cost / bucketTotalCost
                            }
                            if bucketTotalTokens > 0 {
                                return Double(item.totalTokens) / Double(bucketTotalTokens)
                            }
                            return 0
                        }()

                        let avgLabel: String = {
                            if let perMillion = item.costPerMillionTokensUSD {
                                return "\(QuotaFormatter.currencyText(perMillion, currencyCode: currencyCode))/1M"
                            }
                            return "Unpriced"
                        }()

                        modelBreakdownRow(
                            modelName: item.modelName,
                            color: ModelColorPalette.color(for: item.modelName, in: colorMap),
                            costText: item.costUSD.map {
                                QuotaFormatter.currencyText($0, currencyCode: currencyCode)
                            } ?? "Unpriced",
                            tokenText: QuotaFormatter.compactTokenText(item.totalTokens),
                            averageDetailText: avgLabel,
                            shareFraction: share,
                            hasUnpricedTag: item.costUSD == nil
                        )
                    }
                }
            } else {
                Text("\(titleLabel) · No usage recorded")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            }
        }
    }

    private func aggregatedModelsSection(
        cost: ProviderCostSnapshot,
        periodLabel: String,
        models: [AggregatedModelCost],
        colorMap: [String: Color]
    ) -> some View {
        let totalPricedCost = models.compactMap(\.totalCostUSD).reduce(0, +)

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Models Used (\(periodLabel))")
                    .font(DS.Typography.sectionLabel)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(models.count) \(models.count == 1 ? "model" : "models")")
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
            }

            if models.isEmpty {
                Text("No per-model breakdown available in local logs.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(models) { item in
                        let share = model.metricMode == .cost && totalPricedCost > 0
                            ? item.costShareFraction
                            : item.tokenShareFraction

                        let primaryCost: String = {
                            if let totalCost = item.totalCostUSD {
                                return QuotaFormatter.currencyText(totalCost, currencyCode: cost.currencyCode)
                            }
                            return "Unpriced"
                        }()

                        let avgDetail: String = {
                            var parts: [String] = []
                            if let avgDay = item.averageDailyCostUSD {
                                parts.append("Avg \(QuotaFormatter.currencyText(avgDay, currencyCode: cost.currencyCode))/d (\(item.activeDaysCount)d)")
                            } else if item.activeDaysCount > 0 {
                                parts.append("\(item.activeDaysCount)d active")
                            }
                            if let perMillion = item.costPerMillionTokensUSD {
                                parts.append("\(QuotaFormatter.currencyText(perMillion, currencyCode: cost.currencyCode))/1M")
                            }
                            return parts.isEmpty ? "No pricing data" : parts.joined(separator: " · ")
                        }()

                        modelBreakdownRow(
                            modelName: item.modelName,
                            color: ModelColorPalette.color(for: item.modelName, in: colorMap),
                            costText: primaryCost,
                            tokenText: QuotaFormatter.compactTokenText(item.totalTokens),
                            averageDetailText: avgDetail,
                            shareFraction: share,
                            hasUnpricedTag: item.hasUnpricedUsage && item.totalCostUSD != nil
                        )
                    }
                }
            }
        }
    }

    private func modelBreakdownRow(
        modelName: String,
        color: Color,
        costText: String,
        tokenText: String,
        averageDetailText: String,
        shareFraction: Double,
        hasUnpricedTag: Bool
    ) -> some View {
        let isSelected = isConversationsPanelOpen
            && selectedConversationModel?.lowercased() == modelName.lowercased()

        return InteractiveModelBreakdownRow(
            modelName: modelName,
            color: color,
            costText: costText,
            tokenText: tokenText,
            averageDetailText: averageDetailText,
            shareFraction: shareFraction,
            hasUnpricedTag: hasUnpricedTag,
            isSelected: isSelected,
            onSelect: {
                onSelectModelForConversations(modelName)
            }
        )
    }

    private func conversationsLinkRow(providerID: ProviderID, historyLabel: String) -> some View {
        let conversations = store.conversations(for: providerID)
        let isLoading = store.isLoadingConversations(for: providerID)
        let isAllOpen = isConversationsPanelOpen && selectedConversationModel == nil

        return ConversationsLinkRowView(
            historyLabel: historyLabel,
            conversationsCount: conversations.count,
            isLoading: isLoading && conversations.isEmpty,
            isAllOpen: isAllOpen,
            onOpenAllConversations: onOpenAllConversations
        )
    }

    private func projectsSection(_ projects: [ProjectCostSummary], currencyCode: String) -> some View {
        let visibleProjects = Array(projects.prefix(5))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Projects")
                    .font(DS.Typography.sectionLabel)
                    .foregroundStyle(.secondary)
                Spacer()
                if projects.count > visibleProjects.count {
                    Text("Top \(visibleProjects.count) of \(projects.count)")
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                ForEach(visibleProjects) { project in
                    HStack(alignment: .top, spacing: 6) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(project.name)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                            if !project.path.isEmpty {
                                Text(project.path)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }

                        Spacer(minLength: 6)

                        VStack(alignment: .trailing, spacing: 1) {
                            Text(QuotaFormatter.currencyText(project.totalCostUSD, currencyCode: currencyCode))
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .lineLimit(1)
                            Text("\(QuotaFormatter.compactTokenText(project.totalTokens)) tok")
                                .font(.system(size: 9.5))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .layoutPriority(1)
                    }
                }
            }
        }
    }

    private func provenanceFooter(_ cost: ProviderCostSnapshot) -> some View {
        let unpricedCount = cost.coverage?.unpriced ?? 0
        let baseText: String = {
            if cost.provenance == "listPriceEstimate" {
                return "Estimated at API list rates"
            }
            return "Local token & cost summary"
        }()

        return HStack(spacing: 4) {
            Image(systemName: "info.circle")
                .font(.system(size: 9.5))
            if unpricedCount > 0 {
                Text("\(baseText) · \(unpricedCount) unpriced")
            } else {
                Text(baseText)
            }
        }
        .font(.system(size: 9.5))
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func fallbackMetadataSection(providerID: ProviderID) -> some View {
        let displayName = quotaSnapshot?.displayName ?? providerID.displayName

        VStack(alignment: .leading, spacing: 8) {
            if store.isLoadingCosts {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading model & cost details…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else {
                let providerSessions = store.activeSessions(for: providerID)
                if !providerSessions.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(providerSessions.count > 1 ? "Active Sessions (\(providerSessions.count))" : "Active Session")
                            .font(DS.Typography.sectionLabel)
                            .foregroundStyle(.secondary)
                        ForEach(providerSessions) { session in
                            SessionContextRowView(session: session, now: store.now, showProviderHeader: false)
                                .appleInsetSurface(cornerRadius: DS.Radius.inset, padding: 9)
                        }
                    }
                    AppleDivider()
                }

                if let pace = quotaSnapshot?.paceSummary {
                    metadataBlock(title: "Quota Pace", value: pace)
                }

                if let credits = quotaSnapshot?.resetCreditsCount, credits > 0 {
                    let expiry = quotaSnapshot?.resetCreditsExpiresAt.map {
                        " (expires \(QuotaFormatter.countdownText(until: $0, now: store.now)))"
                    } ?? ""
                    metadataBlock(title: "Reset Credits", value: "\(credits) available\(expiry)")
                }

                if let details = quotaSnapshot?.details, !details.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Provider Details")
                            .font(DS.Typography.sectionLabel)
                            .foregroundStyle(.secondary)

                        ForEach(details) { row in
                            HStack(alignment: .top, spacing: 6) {
                                Text(row.label)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(row.value)
                                    .font(.system(size: 11, weight: .medium))
                                    .multilineTextAlignment(.trailing)
                                if let secondary = row.secondaryValue {
                                    Text("(\(secondary))")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                Text("No local token/cost history available for \(displayName).")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
        }
    }

    private func metadataBlock(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(DS.Typography.sectionLabel)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ConversationsLinkRowView: View {
    let historyLabel: String
    let conversationsCount: Int
    let isLoading: Bool
    let isAllOpen: Bool
    let onOpenAllConversations: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: onOpenAllConversations) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(isAllOpen || isHovered ? .primary : .secondary)

                Text("Conversations (\(historyLabel))")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Text("\(conversationsCount)")
                        .font(DS.Typography.micro)
                        .monospacedDigit()
                        .foregroundStyle(isAllOpen || isHovered ? .primary : .secondary)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(DS.Colors.controlFill(for: colorScheme)))
                        .overlay(Capsule().strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5))
                }
            }
            .appleInsetSurface(isHighlighted: isAllOpen || isHovered, cornerRadius: DS.Radius.inset, padding: 9)
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
        .help("Click to browse conversations on the left")
    }
}

/// Stacked multi-color bar chart rendered natively in SwiftUI for day, week, or month buckets.
private struct StackedUsageBarChartView: View {
    let buckets: [CostChartBucket]
    let granularity: CostChartGranularity
    let metricMode: DetailMetricMode
    let currencyCode: String
    let modelOrder: [String]
    let colorMap: [String: Color]
    let inspectedBucketID: String?
    let pinnedBucketID: String?
    let onHoverBucket: (String?) -> Void
    let onTapBucket: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private let plotHeight: CGFloat = 92
    private let dotHeadroom: CGFloat = 8
    private let yAxisWidth: CGFloat = 36

    private var maxChartValue: Double {
        let rawMax: Double = buckets.map { bucketValue($0) }.max() ?? 0
        if rawMax <= 0 {
            return metricMode == .cost ? 1.0 : 1_000.0
        }
        return rawMax
    }

    private var yTickLabels: (top: String, mid: String, bottom: String) {
        switch metricMode {
        case .cost:
            return (
                QuotaFormatter.compactCurrencyAxisText(maxChartValue, currencyCode: currencyCode),
                QuotaFormatter.compactCurrencyAxisText(maxChartValue * 0.5, currencyCode: currencyCode),
                QuotaFormatter.compactCurrencyAxisText(0, currencyCode: currencyCode)
            )
        case .tokens:
            return (
                QuotaFormatter.compactTokenText(Int(maxChartValue.rounded())),
                QuotaFormatter.compactTokenText(Int((maxChartValue * 0.5).rounded())),
                "0"
            )
        }
    }

    var body: some View {
        let ticks = yTickLabels
        let barSpacing: CGFloat = buckets.count <= 6 ? 6 : (buckets.count <= 14 ? 3 : (buckets.count > 36 ? 1.5 : 2))

        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .bottom, spacing: 6) {
                VStack(alignment: .trailing) {
                    Text(ticks.top)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer()
                    Text(ticks.mid)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer()
                    Text(ticks.bottom)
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
                        ForEach(buckets) { bucket in
                            barColumn(for: bucket)
                        }
                    }
                    .frame(height: plotHeight + dotHeadroom, alignment: .bottom)
                }
            }

            HStack(spacing: 6) {
                Color.clear
                    .frame(width: yAxisWidth, height: 1)

                if granularity != .day && buckets.count <= 6 {
                    HStack(spacing: barSpacing) {
                        ForEach(buckets) { bucket in
                            let isInspected = inspectedBucketID == bucket.id
                            Text(bucket.label)
                                .fontWeight(isInspected ? .semibold : .regular)
                                .foregroundStyle(isInspected ? .primary : .secondary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .font(.system(size: 9))
                } else {
                    HStack {
                        if let first = buckets.first {
                            Text(first.label)
                                .lineLimit(1)
                        }
                        Spacer()
                        if let inspectedBucketID,
                           let inspected = buckets.first(where: { $0.id == inspectedBucketID }) {
                            Text(granularity == .day ? inspected.label : inspected.detailTitle)
                                .fontWeight(.semibold)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                        }
                        if let last = buckets.last {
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

    private func barColumn(for bucket: CostChartBucket) -> some View {
        let totalValue = bucketValue(bucket)
        let isUnpricedStub = (totalValue == 0 && bucket.hasUsage)
        let isInspected = inspectedBucketID == bucket.id
        let isPinned = pinnedBucketID == bucket.id
        let hasOtherInspection = inspectedBucketID != nil && !isInspected
        let fraction = maxChartValue > 0 ? min(1, totalValue / maxChartValue) : 0
        let totalBarHeight: CGFloat = {
            if totalValue > 0 {
                return max(3.0, CGFloat(fraction) * plotHeight)
            }
            if isUnpricedStub {
                return 2.5
            }
            return 0
        }()
        let maxBarWidth: CGFloat? = buckets.count <= 6 ? 28 : (buckets.count <= 14 ? 20 : nil)

        let segments = orderedSegments(for: bucket)
        let segmentGap: CGFloat = (totalBarHeight >= 10 && segments.count > 1) ? 0.5 : 0
        let usableSegmentHeight = max(1, totalBarHeight - segmentGap * CGFloat(max(0, segments.count - 1)))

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

                    if isUnpricedStub || segments.isEmpty {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(Color.secondary.opacity(0.45))
                            .frame(maxWidth: maxBarWidth ?? .infinity)
                            .frame(height: totalBarHeight)
                    } else {
                        VStack(spacing: segmentGap) {
                            ForEach(segments.reversed()) { segment in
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
                }
                .opacity(hasOtherInspection ? 0.50 : 1.0)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: plotHeight + dotHeadroom, alignment: .bottom)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                onHoverBucket(bucket.id)
            } else if inspectedBucketID == bucket.id {
                onHoverBucket(nil)
            }
        }
        .onTapGesture {
            if bucket.hasUsage {
                onTapBucket(bucket.id)
            }
        }
    }

    private struct BarSegment: Identifiable {
        let id: String
        let color: Color
        let share: Double
    }

    private func orderedSegments(for bucket: CostChartBucket) -> [BarSegment] {
        guard !bucket.modelBreakdowns.isEmpty else {
            return []
        }

        let rankIndex = Dictionary(uniqueKeysWithValues: modelOrder.enumerated().map { ($1, $0) })
        let sortedBreakdowns = bucket.modelBreakdowns.sorted { lhs, rhs in
            let leftRank = rankIndex[lhs.modelName] ?? Int.max
            let rightRank = rankIndex[rhs.modelName] ?? Int.max
            if leftRank != rightRank {
                return leftRank < rightRank
            }
            return lhs.modelName < rhs.modelName
        }

        let metricSum: Double = sortedBreakdowns.reduce(0) { sum, item in
            sum + segmentValue(item)
        }
        guard metricSum > 0 else { return [] }

        return sortedBreakdowns.compactMap { item in
            let value = segmentValue(item)
            guard value > 0 else { return nil }
            return BarSegment(
                id: "\(bucket.id)-\(item.modelName)",
                color: ModelColorPalette.color(for: item.modelName, in: colorMap),
                share: value / metricSum
            )
        }
    }

    private func bucketValue(_ bucket: CostChartBucket) -> Double {
        switch metricMode {
        case .cost:
            if let cost = bucket.totalCostUSD, cost > 0 {
                return cost
            }
            return 0
        case .tokens:
            return Double(bucket.totalTokens)
        }
    }

    private func segmentValue(_ item: ModelCostBreakdown) -> Double {
        switch metricMode {
        case .cost:
            if let cost = item.costUSD, cost > 0 {
                return cost
            }
            return 0
        default:
            return Double(item.totalTokens)
        }
    }
}

private struct InteractiveModelBreakdownRow: View {
    let modelName: String
    let color: Color
    let costText: String
    let tokenText: String
    let averageDetailText: String
    let shareFraction: Double
    let hasUnpricedTag: Bool
    let isSelected: Bool
    let onSelect: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let clampedShare = max(0, min(1, shareFraction))
        let sharePercentText = QuotaFormatter.usedPercentText(clampedShare * 100.0)
        let hoverFill = DS.Colors.insetHoverFill(for: colorScheme)

        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 7) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(color)
                    .frame(width: 3, height: 28)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(modelName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if hasUnpricedTag {
                            Text("partial")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(DS.Colors.severityText(.warning, for: colorScheme))
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(Color.orange.opacity(colorScheme == .dark ? 0.16 : 0.11))
                                .overlay(Capsule().strokeBorder(Color.orange.opacity(0.30), lineWidth: 0.5))
                                .clipShape(Capsule())
                        }

                        Spacer(minLength: 4)

                        Text(sharePercentText)
                            .font(.system(size: 10, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)

                        Image(systemName: "chevron.left")
                            .font(.system(size: 8, weight: .medium))
                            .foregroundStyle(isSelected ? Color.primary.opacity(0.9) : (isHovered ? Color.secondary : Color.secondary.opacity(0.65)))
                            .padding(.leading, 2)
                    }

                    HStack(spacing: 4) {
                        Text(costText)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(costText == "Unpriced" ? .secondary : .primary)

                        Text("· \(tokenText)")
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)

                        Spacer(minLength: 4)

                        Text(averageDetailText)
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }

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
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .fill(isSelected || isHovered ? hoverFill : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .strokeBorder(
                        isSelected ? DS.Colors.highlightedBorder(for: colorScheme) : (isHovered ? DS.Colors.hairlineBorder(for: colorScheme) : Color.clear),
                        lineWidth: 0.75
                    )
            )
            .contentShape(Rectangle())
            .animation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .help("Click to filter conversations using \(modelName)")
    }
}
