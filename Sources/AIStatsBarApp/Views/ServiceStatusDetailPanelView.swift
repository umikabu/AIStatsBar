import AppKit
import SwiftUI
import AIStatsBarCore

/// Floating left-side detail panel showing live server components, expandable groups,
/// active incidents, and quick links for a hovered provider's Service Status card.
struct ServiceStatusDetailPanelView: View {
    static let panelWidth: CGFloat = 344
    static let maxPanelHeight: CGFloat = 580

    let providerID: ProviderID
    let store: UsageStore
    let onHoverChanged: (Bool) -> Void
    let onHeightChanged: (CGFloat) -> Void

    @State private var measuredContentHeight: CGFloat = 200
    @State private var expandedComponentIDs: Set<String> = []
    @State private var showAllFlatComponents = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var status: ProviderServiceStatus? {
        store.serviceStatus(for: providerID)
    }

    private var isLoading: Bool {
        store.isLoadingServiceStatus(for: providerID)
    }

    private var quotaSnapshot: ProviderQuotaSnapshot? {
        store.selectedSnapshot(for: providerID)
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
        .onChange(of: providerID) { _, _ in
            expandedComponentIDs.removeAll()
            showAllFlatComponents = false
        }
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
        let displayName = quotaSnapshot?.displayName ?? providerID.displayName
        let overallTint = status.map { DS.Colors.serviceState($0.overallState) } ?? .secondary
        let overallTextTint = status.map { DS.Colors.serviceStateText($0.overallState, for: colorScheme) } ?? .secondary

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                ProviderIconWell(providerID: providerID, iconSize: 16, containerSize: 28, cornerRadius: DS.Radius.control)

                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 5) {
                        Text("Service Status")
                            .font(DS.Typography.cardTitle)
                            .lineLimit(1)

                        if status?.isLiveProbe == true {
                            Text("· Live probe")
                                .font(DS.Typography.micro)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }

                    Text(displayName)
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                if let status {
                    let pillFill: Color = status.overallState == .operational
                        ? DS.Colors.controlFill(for: colorScheme)
                        : overallTint.opacity(colorScheme == .dark ? 0.16 : 0.11)
                    let pillBorder: Color = status.overallState == .operational
                        ? DS.Colors.hairlineBorder(for: colorScheme)
                        : overallTint.opacity(0.32)

                    HStack(spacing: 5) {
                        Circle()
                            .fill(overallTint)
                            .frame(width: 6, height: 6)

                        Text(status.overallState.label)
                            .font(DS.Typography.micro)
                            .fontWeight(.semibold)
                            .foregroundStyle(status.overallState == .operational ? AnyShapeStyle(.secondary) : AnyShapeStyle(overallTextTint))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(pillFill))
                    .overlay(Capsule().strokeBorder(pillBorder, lineWidth: 0.75))
                } else if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.76)
                }
            }

            if let status {
                if !status.activeIncidents.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(status.activeIncidents) { incident in
                            incidentBanner(incident)
                        }
                    }
                }

                if !status.components.isEmpty {
                    AppleDivider()

                    let display = visibleComponents(from: status.components)
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(display.items) { component in
                            ServiceStatusComponentRowView(
                                component: component,
                                isLiveProbe: status.isLiveProbe,
                                isExpanded: expandedComponentIDs.contains(component.id),
                                onToggleExpand: {
                                    withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                                        if expandedComponentIDs.contains(component.id) {
                                            expandedComponentIDs.remove(component.id)
                                        } else {
                                            expandedComponentIDs.insert(component.id)
                                        }
                                    }
                                }
                            )
                        }

                        if display.canToggleCount {
                            AppleQuietPillButton(
                                title: showAllFlatComponents ? "Show fewer" : "Show all \(status.components.count) services",
                                systemName: showAllFlatComponents ? "chevron.up" : "chevron.down"
                            ) {
                                withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                                    showAllFlatComponents.toggle()
                                }
                            }
                            .padding(.top, 3)
                        }
                    }
                } else {
                    Text(status.statusDescription)
                        .font(DS.Typography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                AppleDivider()

                HStack(spacing: 8) {
                    if let pageURL = ServiceStatusParser.validatedHTTPSURL(status.statusPageURL) {
                        Button {
                            NSWorkspace.shared.open(pageURL)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.up.right.square")
                                    .font(.system(size: 10.5, weight: .medium))
                                Text("Status Page")
                                    .font(DS.Typography.captionMedium)
                                    .lineLimit(1)
                            }
                        }
                        .appleGlassButtonStyle(prominent: false)
                        .fixedSize(horizontal: true, vertical: false)
                    }

                    Spacer(minLength: 6)

                    Text("Updated \(QuotaFormatter.relativeUpdatedText(from: status.updatedAt, now: store.now))")
                        .font(DS.Typography.micro)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    AppleCircleIconButton(
                        systemName: "arrow.clockwise",
                        size: 24,
                        iconSize: 10.5,
                        isLoading: isLoading,
                        helpText: "Refresh server status"
                    ) {
                        Task {
                            await store.refreshServiceStatuses(for: [providerID])
                        }
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Text(isLoading ? "Checking live server status…" : "No status details available.")
                        .font(DS.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)

                    Spacer(minLength: 6)

                    if !isLoading {
                        AppleCircleIconButton(
                            systemName: "arrow.clockwise",
                            size: 24,
                            iconSize: 10.5,
                            isLoading: false,
                            helpText: "Retry server status check"
                        ) {
                            Task {
                                await store.refreshServiceStatuses(for: [providerID])
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .padding(DS.Spacing.lg)
    }

    @ViewBuilder
    private func incidentBanner(_ incident: ServiceStatusIncident) -> some View {
        let safeIncidentURL = ServiceStatusParser.validatedHTTPSURL(incident.url)
        let tone: AppleNoticeBanner.Tone = {
            switch incident.state {
            case .majorOutage:
                return .error
            case .maintenance:
                return .maintenance
            case .operational, .degraded, .partialOutage, .unknown:
                return .warning
            }
        }()

        AppleNoticeBanner(
            text: incident.title,
            tone: tone,
            actionTitle: safeIncidentURL != nil ? "Open" : nil,
            onAction: safeIncidentURL.map { url in
                { NSWorkspace.shared.open(url) }
            }
        )
    }

    private func visibleComponents(from components: [ServiceStatusComponent]) -> (items: [ServiceStatusComponent], canToggleCount: Bool) {
        let hasGroups = components.contains { !$0.children.isEmpty }
        guard !hasGroups, components.count > 6 else {
            return (components, false)
        }

        let nonOperationalCount = components.filter { $0.state != .operational }.count
        let operationalBudget = max(0, 6 - nonOperationalCount)
        let operationalCount = components.count - nonOperationalCount
        guard operationalCount > operationalBudget else {
            return (components, false)
        }

        if showAllFlatComponents {
            return (components, true)
        }

        var remainingOperationalSlots = operationalBudget
        let collapsed = components.filter { comp in
            if comp.state != .operational {
                return true
            }
            if remainingOperationalSlots > 0 {
                remainingOperationalSlots -= 1
                return true
            }
            return false
        }
        return (collapsed, true)
    }
}

private struct ServiceStatusComponentRowView: View {
    let component: ServiceStatusComponent
    let isLiveProbe: Bool
    let isExpanded: Bool
    let onToggleExpand: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var hasChildren: Bool {
        !component.children.isEmpty
    }

    private var statusText: String {
        if isLiveProbe, let detail = component.detail, !detail.isEmpty {
            return "\(component.state.label) · \(detail)"
        }
        return component.state.label
    }

    var body: some View {
        let dotTint = DS.Colors.serviceState(component.state)
        let textTint = DS.Colors.serviceStateText(component.state, for: colorScheme)

        let rowContent = HStack(spacing: 7) {
            Circle()
                .fill(dotTint)
                .frame(width: 6.5, height: 6.5)

            Text(component.name)
                .font(DS.Typography.bodyMedium)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            if hasChildren {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(isHovered ? .primary : .secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }

            Spacer(minLength: 8)

            Text(statusText)
                .font(isLiveProbe ? DS.Typography.metric(11, weight: .regular) : DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(component.state == .operational ? AnyShapeStyle(.secondary) : AnyShapeStyle(textTint))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
        }
        .padding(.horizontal, hasChildren ? 6 : 0)
        .padding(.vertical, hasChildren ? 4 : 2.5)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.compact, style: .continuous)
                .fill(hasChildren && (isHovered || isExpanded) ? DS.Colors.insetHoverFill(for: colorScheme) : Color.clear)
        )
        .contentShape(Rectangle())

        VStack(alignment: .leading, spacing: 3) {
            if hasChildren {
                Button(action: onToggleExpand) {
                    rowContent
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                        isHovered = hovering
                    }
                }

                if isExpanded {
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Color.primary.opacity(0.14))
                            .frame(width: 1.5)
                            .padding(.vertical, 2)

                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(component.children) { child in
                                let childDotTint = DS.Colors.serviceState(child.state)
                                let childTextTint = DS.Colors.serviceStateText(child.state, for: colorScheme)
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(childDotTint)
                                        .frame(width: 5, height: 5)

                                    Text(child.name)
                                        .font(DS.Typography.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.tail)

                                    Spacer(minLength: 8)

                                    Text(child.state.label)
                                        .font(DS.Typography.caption)
                                        .foregroundStyle(child.state == .operational ? AnyShapeStyle(.secondary) : AnyShapeStyle(childTextTint))
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .layoutPriority(1)
                                }
                            }
                        }
                    }
                    .padding(.leading, 9)
                    .padding(.vertical, 2)
                    .transition(.opacity)
                }
            } else if let detail = component.detail, !detail.isEmpty, !isLiveProbe {
                rowContent.help(detail)
            } else {
                rowContent
            }
        }
    }
}
