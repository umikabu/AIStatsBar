import SwiftUI
import AIStatsBarCore

enum ConversationSortMode: String, CaseIterable {
    case recent = "Recent"
    case cost = "Cost"
}

@MainActor
@Observable
final class ConversationsPanelModel {
    var providerID: ProviderID?
    var selectedModelFilter: String?
    var sortMode: ConversationSortMode = .recent

    func configure(providerID: ProviderID?, modelFilter: String?) {
        self.providerID = providerID
        self.selectedModelFilter = modelFilter
    }
}

private struct ConversationsHeaderHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

private struct ConversationsListHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

/// Secondary floating popover opened to the left of the cost detail panel,
/// listing per-conversation costs and token counts with model chip filtering.
struct ProviderConversationsPanelView: View {
    static let panelWidth: CGFloat = 344
    static let maxPanelHeight: CGFloat = 560

    let store: UsageStore
    @Bindable var model: ConversationsPanelModel
    let onHoverChanged: (Bool) -> Void
    let onHeightChanged: (CGFloat) -> Void
    let onClose: () -> Void
    var onFilterChanged: (String?) -> Void = { _ in }

    @State private var headerHeight: CGFloat = 76
    @State private var listHeight: CGFloat = 180
    @Namespace private var filterLensNamespace
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeProviderID: ProviderID? {
        model.providerID
    }

    private var costSnapshot: ProviderCostSnapshot? {
        guard let activeProviderID else { return nil }
        return store.costSnapshot(for: activeProviderID)
    }

    private var currencyCode: String {
        costSnapshot?.currencyCode ?? "USD"
    }

    private var allConversations: [ConversationCostSummary] {
        guard let activeProviderID else { return [] }
        return store.conversations(for: activeProviderID)
    }

    private var isLoading: Bool {
        guard let activeProviderID else { return false }
        return store.isLoadingConversations(for: activeProviderID)
    }

    private var colorMap: [String: Color] {
        ModelColorPalette.colorMap(for: costSnapshot?.aggregatedModelSummaries ?? [])
    }

    private var availableFilterModels: [String] {
        var ordered: [String] = []
        var seen: Set<String> = []

        if let aggregated = costSnapshot?.aggregatedModelSummaries {
            for item in aggregated {
                let key = item.modelName.lowercased()
                if seen.insert(key).inserted {
                    ordered.append(item.modelName)
                }
            }
        }

        for conv in allConversations {
            for modelName in conv.modelsUsed {
                let key = modelName.lowercased()
                if seen.insert(key).inserted {
                    ordered.append(modelName)
                }
            }
        }

        if let selected = model.selectedModelFilter,
           !selected.isEmpty,
           seen.insert(selected.lowercased()).inserted {
            ordered.append(selected)
        }

        return ordered
    }

    private var displayedConversations: [ConversationCostSummary] {
        let filtered: [ConversationCostSummary]
        if let filter = model.selectedModelFilter, !filter.isEmpty {
            filtered = allConversations.filter { $0.matchesModel(filter) }
        } else {
            filtered = allConversations
        }

        switch model.sortMode {
        case .recent:
            return filtered
        case .cost:
            return filtered.sorted { lhs, rhs in
                let leftCost = lhs.totalCostUSD ?? -1
                let rightCost = rhs.totalCostUSD ?? -1
                if abs(leftCost - rightCost) > 1e-9 {
                    return leftCost > rightCost
                }
                return lhs.totalTokens > rhs.totalTokens
            }
        }
    }

    private var clampedTotalHeight: CGFloat {
        let total = headerHeight + listHeight + 1 // 1pt divider
        return min(Self.maxPanelHeight, max(150, ceil(total)))
    }

    var body: some View {
        VStack(spacing: 0) {
            stickyHeaderSection
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: ConversationsHeaderHeightPreferenceKey.self,
                            value: proxy.size.height
                        )
                    }
                )

            AppleDivider()

            ScrollView(.vertical, showsIndicators: (headerHeight + listHeight) > Self.maxPanelHeight) {
                conversationsListBody
                    .id("\(activeProviderID?.rawValue ?? "none")|\(model.selectedModelFilter ?? "all")|\(model.sortMode.rawValue)")
                    .fixedSize(horizontal: false, vertical: true)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: ConversationsListHeightPreferenceKey.self,
                                value: proxy.size.height
                            )
                        }
                    )
            }
            .appleSoftScrollEdges()
        }
        .frame(width: Self.panelWidth, height: clampedTotalHeight)
        .sidePanelSurface()
        .onPreferenceChange(ConversationsHeaderHeightPreferenceKey.self) { height in
            guard height > 1 else { return }
            if abs(headerHeight - height) > 0.5 {
                headerHeight = height
            }
            let nextTotal = min(Self.maxPanelHeight, max(150, ceil(height + listHeight + 1)))
            onHeightChanged(nextTotal)
        }
        .onPreferenceChange(ConversationsListHeightPreferenceKey.self) { height in
            guard height > 1 else { return }
            if abs(listHeight - height) > 0.5 {
                listHeight = height
            }
            let nextTotal = min(Self.maxPanelHeight, max(150, ceil(headerHeight + height + 1)))
            onHeightChanged(nextTotal)
        }
        .onHover(perform: onHoverChanged)
    }

    private var stickyHeaderSection: some View {
        let filterModels = availableFilterModels
        let countBadgeText: String = {
            if model.selectedModelFilter != nil {
                return "\(displayedConversations.count)/\(allConversations.count)"
            }
            return "\(allConversations.count)"
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if let providerID = activeProviderID {
                    ProviderIconView(providerID: providerID, size: 14)
                }

                Text("Conversations")
                    .font(DS.Typography.cardTitle)
                    .lineLimit(1)

                Text(countBadgeText)
                    .font(DS.Typography.micro)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .contentTransition(.numericText())

                Spacer(minLength: 2)

                GlassSegmentedControl(
                    options: ConversationSortMode.allCases,
                    selection: $model.sortMode,
                    size: .compact
                ) { $0.rawValue }
                .fixedSize()

                AppleCircleIconButton(
                    systemName: "xmark",
                    size: 22,
                    iconSize: 9.5,
                    helpText: "Close conversations",
                    action: onClose
                )
            }
            .padding(.horizontal, 14)

            if filterModels.count > 1 || model.selectedModelFilter != nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        GlassFilterPill(
                            title: "All",
                            isSelected: model.selectedModelFilter == nil,
                            namespace: filterLensNamespace,
                            lensID: "convFilterLens"
                        ) {
                            model.selectedModelFilter = nil
                            onFilterChanged(nil)
                        }

                        ForEach(filterModels, id: \.self) { modelName in
                            let isSelected = model.selectedModelFilter?.lowercased() == modelName.lowercased()
                            let chipColor = ModelColorPalette.color(for: modelName, in: colorMap)
                            GlassFilterPill(
                                title: modelName,
                                isSelected: isSelected,
                                namespace: filterLensNamespace,
                                lensID: "convFilterLens"
                            ) {
                                let nextFilter = isSelected ? nil : modelName
                                model.selectedModelFilter = nextFilter
                                onFilterChanged(nextFilter)
                            } leading: {
                                Circle()
                                    .fill(chipColor)
                                    .frame(width: 6, height: 6)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.never)
                .appleSoftScrollEdges(.horizontal)
            }
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var conversationsListBody: some View {
        let items = displayedConversations

        if isLoading && allConversations.isEmpty {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading conversations…")
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
        } else if items.isEmpty {
            VStack(spacing: 8) {
                Text(
                    model.selectedModelFilter != nil
                        ? "No conversations matched \(model.selectedModelFilter!)."
                        : "No recent conversations found."
                )
                .font(DS.Typography.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

                if model.selectedModelFilter != nil {
                    Button("Show all conversations") {
                        withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                            model.selectedModelFilter = nil
                            onFilterChanged(nil)
                        }
                    }
                    .appleGlassButtonStyle(prominent: false)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.vertical, 26)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        AppleDivider()
                            .padding(.horizontal, 14)
                    }
                    conversationRow(item)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func conversationRow(_ item: ConversationCostSummary) -> some View {
        let barColor: Color = {
            if let primary = item.primaryModel {
                return ModelColorPalette.color(for: primary, in: colorMap)
            }
            return Color.secondary.opacity(0.45)
        }()

        let middleMetricsText: String = {
            var parts: [String] = []
            if let input = item.inputTokens, let cacheRead = item.cacheReadTokens {
                parts.append("\(QuotaFormatter.compactTokenText(input)) in")
                parts.append("\(QuotaFormatter.compactTokenText(cacheRead)) cache")
            } else {
                parts.append("\(QuotaFormatter.compactTokenText(item.totalTokens)) tok")
                if let reqCount = item.requestCount, reqCount > 0 {
                    parts.append("\(reqCount) req")
                }
            }
            return parts.joined(separator: " · ")
        }()

        let timestampText: String? = {
            if let label = item.timestampLabel, !label.isEmpty {
                return label
            }
            if let updatedAt = item.updatedAt {
                return QuotaFormatter.relativeUpdatedText(from: updatedAt, now: store.now)
            }
            return nil
        }()

        let hasLeadingModelInfo = item.primaryModel != nil || item.additionalModelCount > 0

        return HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(barColor)
                .frame(width: 3)
                .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title)
                        .font(DS.Typography.sectionLabel)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 4)

                    Text(QuotaFormatter.currencyText(item.totalCostUSD, currencyCode: currencyCode))
                        .font(DS.Typography.metric(11.5))
                        .monospacedDigit()
                        .foregroundStyle(item.totalCostUSD == nil ? .secondary : .primary)
                        .lineLimit(1)
                        .layoutPriority(1)
                        .contentTransition(.numericText())
                }

                HStack(spacing: 4) {
                    if let primary = item.primaryModel {
                        Text(primary)
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if item.additionalModelCount > 0 {
                        Text("+\(item.additionalModelCount)")
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 0.5)
                            .background(DS.Colors.controlFill(for: colorScheme))
                            .overlay(Capsule().strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5))
                            .clipShape(Capsule())
                    }

                    Text(hasLeadingModelInfo ? "· \(middleMetricsText)" : middleMetricsText)
                        .font(DS.Typography.micro)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                if timestampText != nil || item.subtitle != nil {
                    HStack(spacing: 5) {
                        if let timestampText {
                            Text(timestampText)
                                .monospacedDigit()
                                .lineLimit(1)
                                .layoutPriority(1)
                        }
                        if let subtitle = item.subtitle, !subtitle.isEmpty {
                            if timestampText != nil {
                                Text("·")
                                    .foregroundStyle(.secondary.opacity(0.65))
                            }
                            Text(subtitle)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}
