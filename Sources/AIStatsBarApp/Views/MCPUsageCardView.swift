import SwiftUI
import AIStatsBarCore

/// Flow layout that wraps chips neatly across rows within available horizontal space.
struct WrappingFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 5
    var verticalSpacing: CGFloat = 5

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let placement = computePlacement(maxWidth: maxWidth, subviews: subviews)
        let resolvedWidth = maxWidth.isFinite ? maxWidth : placement.contentWidth
        return CGSize(width: resolvedWidth, height: placement.totalHeight)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let placement = computePlacement(maxWidth: bounds.width, subviews: subviews)
        for item in placement.items {
            subviews[item.index].place(
                at: CGPoint(x: bounds.minX + item.origin.x, y: bounds.minY + item.origin.y),
                anchor: .topLeading,
                proposal: ProposedViewSize(item.size)
            )
        }
    }

    private struct PlacedItem {
        let index: Int
        let origin: CGPoint
        let size: CGSize
    }

    private struct PlacementResult {
        let items: [PlacedItem]
        let contentWidth: CGFloat
        let totalHeight: CGFloat
    }

    private func computePlacement(maxWidth: CGFloat, subviews: Subviews) -> PlacementResult {
        guard !subviews.isEmpty else {
            return PlacementResult(items: [], contentWidth: 0, totalHeight: 0)
        }

        var items: [PlacedItem] = []
        items.reserveCapacity(subviews.count)

        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var currentRowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0

        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            let clampedWidth = maxWidth.isFinite ? min(size.width, maxWidth) : size.width

            if currentX > 0 && currentX + clampedWidth > maxWidth {
                maxRowWidth = max(maxRowWidth, currentX - horizontalSpacing)
                currentX = 0
                currentY += currentRowHeight + verticalSpacing
                currentRowHeight = 0
            }

            let resolvedSize = CGSize(width: clampedWidth, height: size.height)
            items.append(PlacedItem(index: index, origin: CGPoint(x: currentX, y: currentY), size: resolvedSize))

            currentX += clampedWidth + horizontalSpacing
            currentRowHeight = max(currentRowHeight, size.height)
        }

        if currentX > 0 {
            maxRowWidth = max(maxRowWidth, currentX - horizontalSpacing)
        }

        return PlacementResult(
            items: items,
            contentWidth: maxRowWidth,
            totalHeight: currentY + currentRowHeight
        )
    }
}

/// Shared pill chip for an observed or configured MCP server.
struct MCPServerChipView: View {
    let server: MCPServerUsage
    let now: Date
    var compact: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if server.hasObservedUsage {
            HStack(spacing: compact ? 4 : 4.5) {
                if server.isActiveSession {
                    Circle()
                        .fill(Color.green)
                        .frame(width: compact ? 4.5 : 5, height: compact ? 4.5 : 5)
                }

                Text(server.displayName)
                    .font(compact ? DS.Typography.micro : DS.Typography.captionMedium)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(QuotaFormatter.compactTokenText(server.callCount))
                    .font(DS.Typography.metric(compact ? 9.5 : 10))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .layoutPriority(1)
            }
            .padding(.horizontal, compact ? 7 : 8)
            .padding(.vertical, compact ? 3 : 3.5)
            .background(Capsule().fill(DS.Colors.controlFill(for: colorScheme)))
            .overlay(
                Capsule()
                    .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5)
            )
            .help(Self.usedTooltipText(for: server, now: now))
        } else {
            Text(server.displayName)
                .font(DS.Typography.micro)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, compact ? 7 : 8)
                .padding(.vertical, compact ? 3 : 3.5)
                .background(
                    Capsule()
                        .fill(DS.Colors.recessedFill(for: colorScheme).opacity(colorScheme == .dark ? 0.55 : 0.7))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            DS.Colors.hairlineBorder(for: colorScheme).opacity(0.75),
                            style: StrokeStyle(lineWidth: 0.6, dash: [2.5, 2])
                        )
                )
                .help(
                    server.summary.map {
                        "\(server.displayName) — \($0) · Configured locally (no tool calls observed in last 30d logs)"
                    } ?? "\(server.displayName) · Configured locally (no tool calls observed in last 30d logs)"
                )
        }
    }

    private static func usedTooltipText(for server: MCPServerUsage, now: Date) -> String {
        var parts: [String] = []
        if server.displayName != server.serverName {
            parts.append("\(server.displayName) (\(server.serverName))")
        } else {
            parts.append(server.serverName)
        }

        if let summary = server.summary, !summary.isEmpty {
            parts.append(summary)
        }

        let sessionWord = server.sessionCount == 1 ? "session" : "sessions"
        parts.append("\(server.callCount.formatted()) calls across \(server.sessionCount) \(sessionWord)")

        if let lastUsed = server.lastUsedAt {
            parts.append("Last used \(QuotaFormatter.relativeUpdatedText(from: lastUsed, now: now))")
        }

        if !server.topTools.isEmpty {
            let toolSummary = server.topTools
                .prefix(3)
                .map { "\($0.toolName) ×\($0.callCount)" }
                .joined(separator: ", ")
            parts.append("Top tools: \(toolSummary)")
        }

        return parts.joined(separator: " · ")
    }
}

/// Shared pill chip for a native built-in tool category.
struct BuiltInToolCategoryChipView: View {
    let usage: BuiltInToolCategoryUsage
    let now: Date

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 4) {
            if usage.isActiveSession {
                Circle()
                    .fill(Color.green)
                    .frame(width: 4.5, height: 4.5)
            }

            Image(systemName: usage.category.symbolName)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(DS.Colors.tealText(for: colorScheme))

            Text(usage.category.displayName)
                .font(DS.Typography.micro)
                .foregroundStyle(.primary)
                .lineLimit(1)

            Text(QuotaFormatter.compactTokenText(usage.callCount))
                .font(DS.Typography.metric(10))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .layoutPriority(1)
        }
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3)
        .background(Capsule().fill(DS.Colors.controlFill(for: colorScheme)))
        .overlay(
            Capsule()
                .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5)
        )
        .help(Self.tooltipText(for: usage, now: now))
    }

    private static func tooltipText(for usage: BuiltInToolCategoryUsage, now: Date) -> String {
        var parts: [String] = []
        parts.append("\(usage.category.displayName) (Built-in)")

        let sessionWord = usage.sessionCount == 1 ? "session" : "sessions"
        parts.append("\(usage.callCount.formatted()) calls across \(usage.sessionCount) \(sessionWord)")

        if let lastUsed = usage.lastUsedAt {
            parts.append("Last used \(QuotaFormatter.relativeUpdatedText(from: lastUsed, now: now))")
        }

        if !usage.topTools.isEmpty {
            let toolSummary = usage.topTools
                .prefix(4)
                .map { "\($0.toolName) ×\($0.callCount)" }
                .joined(separator: ", ")
            parts.append("Tools: \(toolSummary)")
        }

        return parts.joined(separator: " · ")
    }
}

/// Overview card showing per-AI observed MCP server tool calls, configured MCPs, and built-in tool categories.
struct MCPUsageCardView: View {
    let summaries: [ProviderMCPSummary]
    let now: Date
    var showBuiltInTools: Bool = true
    var showProviderHeaders: Bool = true
    var isDetailHighlighted: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandedProviderIDs: Set<ProviderID> = []
    @State private var isHovered = false

    private var summaryBadgeText: String {
        let totalMCPCalls = summaries.reduce(0) { $0 + $1.totalCalls }
        let totalBuiltInCalls = showBuiltInTools ? summaries.reduce(0) { $0 + $1.totalBuiltInCalls } : 0
        let usedMCPCount = summaries.reduce(0) { $0 + $1.usedServers.count }
        let configuredCount = summaries.reduce(0) { $0 + $1.servers.count }

        if totalMCPCalls > 0 && totalBuiltInCalls > 0 {
            return "\(usedMCPCount) MCP · \(QuotaFormatter.compactTokenText(totalBuiltInCalls)) built-in"
        }
        if totalMCPCalls > 0 {
            return "\(usedMCPCount) MCP · \(QuotaFormatter.compactTokenText(totalMCPCalls)) calls"
        }
        if totalBuiltInCalls > 0 {
            if configuredCount > 0 {
                return "\(configuredCount) MCP · \(QuotaFormatter.compactTokenText(totalBuiltInCalls)) built-in"
            }
            return "\(QuotaFormatter.compactTokenText(totalBuiltInCalls)) built-in"
        }
        return "\(configuredCount) configured"
    }

    var body: some View {
        let cardTitle = showBuiltInTools ? "Tools & MCP" : "MCP"
        let helpTooltip = showBuiltInTools
            ? "Hover to inspect MCP & Built-in Tools breakdown"
            : "Hover to inspect MCP breakdown"
        let isHighlighted = isDetailHighlighted || isHovered
        let shape = RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text(cardTitle)
                    .font(DS.Typography.cardTitle)
                    .lineLimit(1)

                Spacer()

                Text(summaryBadgeText)
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)

                Image(systemName: "chevron.left")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(DS.Colors.disclosureChevron(highlighted: isHighlighted))
                    .padding(.leading, 2)
            }
            .help(helpTooltip)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(summaries.enumerated()), id: \.element.id) { index, summary in
                    if index > 0 {
                        AppleDivider()
                    }
                    providerSection(summary)
                }
            }
        }
        .appleCardSurface(isHighlighted: isHighlighted)
        .contentShape(shape)
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }

    @ViewBuilder
    private func providerSection(_ summary: ProviderMCPSummary) -> some View {
        let used = summary.usedServers
        let configuredOnly = summary.configuredOnlyServers
        let builtInCategories = showBuiltInTools ? summary.builtInCategories : []
        let isExpanded = expandedProviderIDs.contains(summary.providerID)

        VStack(alignment: .leading, spacing: 6) {
            if showProviderHeaders {
                HStack(spacing: 6) {
                    ProviderIconView(providerID: summary.providerID, size: 13)
                    Text(summary.providerID.displayName)
                        .font(DS.Typography.sectionLabel)
                        .lineLimit(1)

                    Spacer(minLength: 6)

                    providerHeaderMetric(summary, configuredOnlyCount: configuredOnly.count)
                }
            }

            if !used.isEmpty || !configuredOnly.isEmpty {
                WrappingFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                    ForEach(used) { server in
                        MCPServerChipView(server: server, now: now)
                    }

                    if !configuredOnly.isEmpty {
                        if !used.isEmpty {
                            if isExpanded {
                                ForEach(configuredOnly) { server in
                                    MCPServerChipView(server: server, now: now)
                                }
                                toggleConfiguredButton(providerID: summary.providerID, label: "Show less", isExpanded: true)
                            } else {
                                toggleConfiguredButton(
                                    providerID: summary.providerID,
                                    label: "+\(configuredOnly.count) ready",
                                    isExpanded: false
                                )
                            }
                        } else {
                            let visibleCount = isExpanded ? configuredOnly.count : min(4, configuredOnly.count)
                            ForEach(configuredOnly.prefix(visibleCount)) { server in
                                MCPServerChipView(server: server, now: now)
                            }
                            if configuredOnly.count > 4 {
                                toggleConfiguredButton(
                                    providerID: summary.providerID,
                                    label: isExpanded ? "Show less" : "+\(configuredOnly.count - 4) more",
                                    isExpanded: isExpanded
                                )
                            }
                        }
                    }
                }
            }

            if !builtInCategories.isEmpty {
                WrappingFlowLayout(horizontalSpacing: 5, verticalSpacing: 4) {
                    ForEach(builtInCategories.prefix(4)) { categoryUsage in
                        BuiltInToolCategoryChipView(usage: categoryUsage, now: now)
                    }
                    if builtInCategories.count > 4 {
                        Text("+\(builtInCategories.count - 4)")
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(DS.Colors.controlFill(for: colorScheme)))
                            .overlay(
                                Capsule()
                                    .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5)
                            )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func providerHeaderMetric(_ summary: ProviderMCPSummary, configuredOnlyCount: Int) -> some View {
        let mcpCalls = summary.totalCalls
        let builtInCalls = showBuiltInTools ? summary.totalBuiltInCalls : 0
        let lastActivity = showBuiltInTools ? summary.latestActivityAt : summary.lastUsedAt

        if mcpCalls > 0 || builtInCalls > 0 {
            HStack(spacing: 4) {
                if mcpCalls > 0 && builtInCalls > 0 {
                    Text("\(QuotaFormatter.compactTokenText(mcpCalls)) MCP · \(QuotaFormatter.compactTokenText(builtInCalls)) built-in")
                } else if mcpCalls > 0 {
                    Text("\(QuotaFormatter.compactTokenText(mcpCalls)) calls")
                } else {
                    Text("\(QuotaFormatter.compactTokenText(builtInCalls)) built-in")
                }

                if let lastActivity {
                    Text("·")
                    Text(QuotaFormatter.relativeUpdatedText(from: lastActivity, now: now))
                }
            }
            .font(DS.Typography.micro)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
        } else {
            Text("\(configuredOnlyCount) configured")
                .font(DS.Typography.micro)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
        }
    }

    private func toggleConfiguredButton(providerID: ProviderID, label: String, isExpanded: Bool) -> some View {
        AppleQuietPillButton(
            title: label,
            systemName: isExpanded ? "chevron.up" : "plus"
        ) {
            withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                if expandedProviderIDs.contains(providerID) {
                    expandedProviderIDs.remove(providerID)
                } else {
                    expandedProviderIDs.insert(providerID)
                }
            }
        }
    }
}
