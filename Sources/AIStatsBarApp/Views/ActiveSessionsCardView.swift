import SwiftUI
import AIStatsBarCore

/// Shared progress bar color thresholds based on auto-compact progress percentage.
private func contextBarColor(compactProgressPercent: Double) -> Color {
    if compactProgressPercent >= 85 {
        return .red
    }
    if compactProgressPercent >= 65 {
        return .orange
    }
    return .cyan
}

/// Accessible foreground text color calibrated for Light & Dark Mode contrast.
private func contextTextColor(compactProgressPercent: Double, colorScheme: ColorScheme) -> Color {
    if compactProgressPercent >= 85 {
        return DS.Colors.severityText(.critical, for: colorScheme)
    }
    if compactProgressPercent >= 65 {
        return DS.Colors.severityText(.warning, for: colorScheme)
    }
    return DS.Colors.cyanText(for: colorScheme)
}

private struct SubagentsTogglePill: View {
    let count: Int
    let isExpanded: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 8.5, weight: .semibold))
                Text("\(count)")
                    .font(DS.Typography.metric(9.5))
                    .monospacedDigit()
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .rotationEffect(.degrees(isExpanded ? 0 : -90))
            }
            .foregroundStyle(isHovered ? .primary : .secondary)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(
                Capsule()
                    .fill(isHovered ? DS.Colors.controlHoverFill(for: colorScheme) : DS.Colors.controlFill(for: colorScheme))
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isHovered ? DS.Colors.highlightedBorder(for: colorScheme) : DS.Colors.hairlineBorder(for: colorScheme),
                        lineWidth: 0.6
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
        .help(
            isExpanded
                ? "Hide \(count) running subagent\(count == 1 ? "" : "s")"
                : "Show \(count) running subagent\(count == 1 ? "" : "s")"
        )
    }
}

/// Reusable context-window and compaction-threshold progress row for an active coding session.
struct SessionContextRowView: View {
    let session: SessionContextSnapshot
    let now: Date
    var showProviderHeader: Bool = true

    @State private var isSubagentsExpanded: Bool = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var barColor: Color {
        contextBarColor(compactProgressPercent: session.compactProgressPercent)
    }

    private var textColor: Color {
        contextTextColor(compactProgressPercent: session.compactProgressPercent, colorScheme: colorScheme)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if session.isLive {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 5.5, height: 5.5)
                        .help("Live active session")
                }

                if showProviderHeader {
                    ProviderIconView(providerID: session.providerID, size: 13)
                    Text(session.providerID.displayName)
                        .font(DS.Typography.sectionLabel)
                        .lineLimit(1)
                }

                Text(session.title)
                    .font(showProviderHeader ? DS.Typography.caption : DS.Typography.captionMedium)
                    .foregroundStyle(showProviderHeader ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 6)

                if session.hasRunningSubagents {
                    SubagentsTogglePill(
                        count: session.totalRunningSubagentCount,
                        isExpanded: isSubagentsExpanded
                    ) {
                        withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                            isSubagentsExpanded.toggle()
                        }
                    }
                }

                HStack(spacing: 3) {
                    if let modelName = session.modelName, !modelName.isEmpty {
                        Text(modelName)
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Text("·")
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary.opacity(0.7))
                    }

                    Text(QuotaFormatter.relativeUpdatedText(from: session.updatedAt, now: now))
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .layoutPriority(1)
                }
            }

            if session.hasContextMetrics {
                GeometryReader { geometry in
                    let usedFraction = max(0, min(1, session.usedPercent / 100.0))
                    let thresholdX = max(
                        1,
                        min(
                            geometry.size.width - 1,
                            geometry.size.width * session.compactThresholdFractionOfWindow
                        )
                    )

                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(DS.Colors.track(for: colorScheme))
                            .frame(height: 5)

                        Capsule()
                            .fill(barColor)
                            .frame(
                                width: max(usedFraction > 0 ? 4 : 0, geometry.size.width * usedFraction),
                                height: 5
                            )
                            .animation(DS.Motion.resolved(DS.Motion.gentle, reduceMotion: reduceMotion), value: usedFraction)

                        RoundedRectangle(cornerRadius: 0.75)
                            .fill(Color.primary.opacity(0.85))
                            .frame(width: 1.5, height: 8)
                            .shadow(
                                color: colorScheme == .dark ? Color.black.opacity(0.55) : Color.white.opacity(0.65),
                                radius: 0.5
                            )
                            .position(x: thresholdX, y: geometry.size.height / 2)
                    }
                }
                .frame(height: 8)

                HStack(spacing: 4) {
                    Text("\(QuotaFormatter.usedPercentText(session.usedPercent)) ctx")
                        .font(DS.Typography.metric(11))
                        .monospacedDigit()
                        .foregroundStyle(textColor)
                        .lineLimit(1)
                        .layoutPriority(1)
                        .contentTransition(.numericText())

                    Text("· \(QuotaFormatter.compactTokenText(session.usedTokens)) / \(QuotaFormatter.compactTokenText(session.contextWindowTokens))")
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 6)

                    let prefix = session.isCompactCalibrated ? "" : "~"
                    let thresholdText = QuotaFormatter.compactTokenText(session.compactThresholdTokens)
                    if session.tokensUntilCompact == 0 {
                        Text("Compact imminent (\(prefix)\(thresholdText))")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Colors.severityText(.critical, for: colorScheme))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    } else {
                        Text("\(prefix)\(QuotaFormatter.compactTokenText(session.tokensUntilCompact)) to compact (\(prefix)\(thresholdText))")
                            .font(session.compactProgressPercent >= 65 ? DS.Typography.captionMedium : DS.Typography.caption)
                            .monospacedDigit()
                            .foregroundStyle(session.compactProgressPercent >= 65 ? textColor : .secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
            } else {
                HStack(spacing: 5) {
                    Image(systemName: "bolt.horizontal.circle")
                        .font(.system(size: 10))
                        .foregroundStyle(DS.Colors.severityText(.healthy, for: colorScheme))
                    Text(session.isRunning ? "Running · awaiting token metrics" : "Live session · awaiting token metrics")
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if session.hasRunningSubagents && isSubagentsExpanded {
                HStack(alignment: .top, spacing: 8) {
                    RoundedRectangle(cornerRadius: 0.75)
                        .fill(Color.primary.opacity(0.14))
                        .frame(width: 1.5)

                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(session.subagents) { subagent in
                            SubagentContextRowView(subagent: subagent, now: now)
                        }
                    }
                }
                .padding(.leading, 5)
                .padding(.top, 2)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .help(sessionTooltipText)
    }

    private var sessionTooltipText: String {
        if session.hasContextMetrics {
            return "Context: \(session.usedTokens.formatted()) / \(session.contextWindowTokens.formatted()) tokens · Auto-compact threshold: \(session.compactThresholdTokens.formatted()) tokens (\(session.isCompactCalibrated ? "calibrated/configured" : "estimated default"))"
        }
        return "\(session.providerID.displayName) · \(session.title) · awaiting token metrics"
    }
}

/// Compact tree child row representing a currently running subagent and its independent context window.
struct SubagentContextRowView: View {
    let subagent: SessionContextSnapshot
    let now: Date

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var barColor: Color {
        contextBarColor(compactProgressPercent: subagent.compactProgressPercent)
    }

    private var textColor: Color {
        contextTextColor(compactProgressPercent: subagent.compactProgressPercent, colorScheme: colorScheme)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3.5) {
            HStack(spacing: 5) {
                Circle()
                    .fill(subagent.isRunning ? Color.green : Color.secondary)
                    .frame(width: 4.5, height: 4.5)

                if let role = subagent.agentRole, !role.isEmpty {
                    Text(role)
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(DS.Colors.controlFill(for: colorScheme))
                        .clipShape(Capsule())
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Text(subagent.title)
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                HStack(spacing: 3) {
                    if let modelName = subagent.modelName, !modelName.isEmpty {
                        Text(modelName)
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Text("·")
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary.opacity(0.7))
                    }

                    Text(QuotaFormatter.relativeUpdatedText(from: subagent.updatedAt, now: now))
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .layoutPriority(1)
                }
            }

            if subagent.hasContextMetrics {
                GeometryReader { geometry in
                    let usedFraction = max(0, min(1, subagent.usedPercent / 100.0))
                    let thresholdX = max(
                        1,
                        min(
                            geometry.size.width - 1,
                            geometry.size.width * subagent.compactThresholdFractionOfWindow
                        )
                    )

                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(DS.Colors.track(for: colorScheme))
                            .frame(height: 4)

                        Capsule()
                            .fill(barColor)
                            .frame(
                                width: max(usedFraction > 0 ? 3 : 0, geometry.size.width * usedFraction),
                                height: 4
                            )
                            .animation(DS.Motion.resolved(DS.Motion.gentle, reduceMotion: reduceMotion), value: usedFraction)

                        RoundedRectangle(cornerRadius: 0.75)
                            .fill(Color.primary.opacity(0.85))
                            .frame(width: 1.5, height: 6.5)
                            .shadow(
                                color: colorScheme == .dark ? Color.black.opacity(0.55) : Color.white.opacity(0.65),
                                radius: 0.5
                            )
                            .position(x: thresholdX, y: geometry.size.height / 2)
                    }
                }
                .frame(height: 6.5)

                HStack(spacing: 4) {
                    Text("\(QuotaFormatter.usedPercentText(subagent.usedPercent)) ctx")
                        .font(DS.Typography.metric(10))
                        .monospacedDigit()
                        .foregroundStyle(textColor)
                        .lineLimit(1)
                        .layoutPriority(1)
                        .contentTransition(.numericText())

                    Text("· \(QuotaFormatter.compactTokenText(subagent.usedTokens)) / \(QuotaFormatter.compactTokenText(subagent.contextWindowTokens))")
                        .font(DS.Typography.micro)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    let prefix = subagent.isCompactCalibrated ? "" : "~"
                    let thresholdText = QuotaFormatter.compactTokenText(subagent.compactThresholdTokens)
                    if subagent.tokensUntilCompact == 0 {
                        Text("Compact imminent (\(prefix)\(thresholdText))")
                            .font(DS.Typography.micro)
                            .fontWeight(.semibold)
                            .foregroundStyle(DS.Colors.severityText(.critical, for: colorScheme))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    } else {
                        Text("\(prefix)\(QuotaFormatter.compactTokenText(subagent.tokensUntilCompact)) to compact")
                            .font(DS.Typography.micro)
                            .monospacedDigit()
                            .foregroundStyle(subagent.compactProgressPercent >= 65 ? textColor : .secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
            } else {
                Text("Running · awaiting token metrics")
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if subagent.hasRunningSubagents {
                HStack(alignment: .top, spacing: 7) {
                    RoundedRectangle(cornerRadius: 0.75)
                        .fill(Color.primary.opacity(0.12))
                        .frame(width: 1.5)

                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(subagent.subagents) { nested in
                            SubagentContextRowView(subagent: nested, now: now)
                        }
                    }
                }
                .padding(.leading, 4)
                .padding(.top, 1)
            }
        }
        .help(subagentTooltipText)
    }

    private var subagentTooltipText: String {
        var parts: [String] = []
        if let role = subagent.agentRole, !role.isEmpty {
            parts.append("Role: \(role)")
        }
        if let desc = subagent.agentDescription, !desc.isEmpty {
            parts.append(desc)
        } else {
            parts.append(subagent.title)
        }
        if subagent.hasContextMetrics {
            parts.append("Context: \(subagent.usedTokens.formatted()) / \(subagent.contextWindowTokens.formatted()) tokens")
        } else {
            parts.append("Running subagent (awaiting token metrics)")
        }
        return parts.joined(separator: " · ")
    }
}

/// Overview card showing active local sessions and how close each is to auto-compaction.
struct ActiveSessionsCardView: View {
    let sessions: [SessionContextSnapshot]
    let now: Date

    private var runningSubagentsCount: Int {
        sessions.reduce(0) { $0 + $1.totalRunningSubagentCount }
    }

    private var liveSessionCount: Int {
        sessions.filter(\.isLive).count
    }

    private var headerMetadataText: String {
        var parts: [String] = []
        if liveSessionCount > 0 {
            parts.append("\(liveSessionCount) live")
        } else if sessions.count > 1 {
            parts.append("\(sessions.count) sessions")
        }
        if runningSubagentsCount > 0 {
            parts.append("\(runningSubagentsCount) \(runningSubagentsCount == 1 ? "subagent" : "subagents")")
        }
        if parts.isEmpty {
            return "Context"
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "text.bubble")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text("Active Sessions")
                    .font(DS.Typography.cardTitle)
                    .lineLimit(1)

                Spacer()

                HStack(spacing: 5) {
                    if liveSessionCount > 0 {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 5.5, height: 5.5)
                    }

                    Text(headerMetadataText)
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                    if index > 0 {
                        AppleDivider()
                    }
                    SessionContextRowView(session: session, now: now, showProviderHeader: true)
                }
            }
        }
        .appleCardSurface()
    }
}
