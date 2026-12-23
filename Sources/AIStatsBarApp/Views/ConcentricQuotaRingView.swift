import SwiftUI
import AIStatsBarCore

/// Concentric double ring displaying Weekly / Long-term on the outer ring
/// and 5-hour / Session on the inner ring with overlap-free spacing.
struct ConcentricQuotaRingView: View {
    let shortTermWindow: RateWindow?
    let longTermWindow: RateWindow?
    var size: CGFloat = 66

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let outerWidth: CGFloat = 5
    private let innerWidth: CGFloat = 5
    private let ringGap: CGFloat = 4

    static func shortTermColor(for remainingPercent: Double) -> Color {
        DS.Colors.severity(QuotaFormatter.severity(remainingPercent: remainingPercent))
    }

    static func longTermColor(for remainingPercent: Double, colorScheme: ColorScheme = .dark) -> Color {
        switch QuotaFormatter.severity(remainingPercent: remainingPercent) {
        case .healthy:
            return colorScheme == .dark
                ? .cyan
                : Color(red: 0.04, green: 0.56, blue: 0.72)
        case .warning:
            return .orange
        case .critical:
            return .red
        }
    }

    var body: some View {
        let outerDiameter = max(28, size - outerWidth)
        let innerDiameter = max(20, outerDiameter - outerWidth - (ringGap * 2) - innerWidth)
        let hasBoth = shortTermWindow != nil && longTermWindow != nil
        let activeShortDiameter = hasBoth ? innerDiameter : outerDiameter
        let innerHoleDiameter = max(16, (hasBoth ? innerDiameter : outerDiameter) - innerWidth)

        ZStack {
            // Outer ring: Weekly / Long-term limit
            if let longTermWindow {
                ringLayer(
                    diameter: outerDiameter,
                    lineWidth: outerWidth,
                    remainingPercent: longTermWindow.remainingPercent,
                    color: Self.longTermColor(for: longTermWindow.remainingPercent, colorScheme: colorScheme)
                )
            }

            // Inner (or solo) ring: 5-hour / Session limit
            if let shortTermWindow {
                ringLayer(
                    diameter: activeShortDiameter,
                    lineWidth: innerWidth,
                    remainingPercent: shortTermWindow.remainingPercent,
                    color: Self.shortTermColor(for: shortTermWindow.remainingPercent)
                )
            }

            if let headlinePercent {
                Text("\(Int(headlinePercent.rounded()))%")
                    .font(DS.Typography.metric(11, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(headlineColor)
                    .minimumScaleFactor(0.65)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                    .animation(DS.Motion.resolved(DS.Motion.gentle, reduceMotion: reduceMotion), value: headlinePercent)
                    .frame(width: max(18, innerHoleDiameter - 8))
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    private func ringLayer(
        diameter: CGFloat,
        lineWidth: CGFloat,
        remainingPercent: Double,
        color: Color
    ) -> some View {
        let fraction = max(0, min(1, remainingPercent / 100.0))

        return ZStack {
            Circle()
                .stroke(DS.Colors.track(for: colorScheme), lineWidth: lineWidth)

            if fraction > 0.001 {
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(
                        color,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(DS.Motion.resolved(DS.Motion.gentle, reduceMotion: reduceMotion), value: fraction)
            }
        }
        .frame(width: diameter, height: diameter)
    }

    private var headlinePercent: Double? {
        [shortTermWindow?.remainingPercent, longTermWindow?.remainingPercent]
            .compactMap { $0 }
            .min()
    }

    private var headlineColor: Color {
        guard let headlinePercent else { return .secondary }
        let severity = QuotaFormatter.severity(remainingPercent: headlinePercent)
        return severity == .healthy ? .primary : DS.Colors.severityText(severity, for: colorScheme)
    }

    private var accessibilitySummary: String {
        var parts: [String] = []
        if let shortTermWindow {
            parts.append("\(shortTermWindow.title) \(QuotaFormatter.remainingPercentText(shortTermWindow.remainingPercent)) remaining")
        }
        if let longTermWindow {
            parts.append("\(longTermWindow.title) \(QuotaFormatter.remainingPercentText(longTermWindow.remainingPercent)) remaining")
        }
        return parts.joined(separator: ", ")
    }
}
