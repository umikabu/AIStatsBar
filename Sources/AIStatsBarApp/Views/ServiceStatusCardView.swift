import SwiftUI
import AIStatsBarCore

/// Compact single-row trigger card shown at the bottom of individual AI provider tabs.
/// Hovering reveals full components, incidents, and links in the floating side panel.
struct ServiceStatusCardView: View {
    let status: ProviderServiceStatus?
    let isLoading: Bool
    var isDetailHighlighted: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let isHighlighted = isDetailHighlighted || isHovered
        let dotTint = status.map { DS.Colors.serviceState($0.overallState) } ?? .secondary
        let textTint = status.map { DS.Colors.serviceStateText($0.overallState, for: colorScheme) } ?? .secondary
        let shape = RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)

        HStack(spacing: 8) {
            if status != nil || !isLoading {
                Circle()
                    .fill(dotTint)
                    .frame(width: 7, height: 7)
            }

            Text("Service Status")
                .font(DS.Typography.cardTitle)
                .lineLimit(1)

            if status?.isLiveProbe == true {
                Text("Live probe")
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(DS.Colors.controlFill(for: colorScheme)))
                    .overlay(
                        Capsule()
                            .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5)
                    )
            }

            Spacer(minLength: 8)

            if let status {
                HStack(spacing: 5) {
                    Text(status.overallState.label)
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(status.overallState == .operational ? AnyShapeStyle(.secondary) : AnyShapeStyle(textTint))
                        .lineLimit(1)

                    if !status.activeIncidents.isEmpty {
                        let count = status.activeIncidents.count
                        Text("· \(count) \(count == 1 ? "incident" : "incidents")")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .monospacedDigit()
                    }

                    Image(systemName: "chevron.left")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(DS.Colors.disclosureChevron(highlighted: isHighlighted))
                        .padding(.leading, 2)
                }
                .layoutPriority(1)
            } else if isLoading {
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.74)
                    Text("Checking…")
                        .font(DS.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .appleCardSurface(isHighlighted: isHighlighted, padding: DS.Spacing.lg)
        .contentShape(shape)
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
        .help("Hover to inspect individual servers & status details")
    }
}
