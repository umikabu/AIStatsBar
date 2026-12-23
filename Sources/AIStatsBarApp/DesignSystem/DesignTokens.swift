import SwiftUI
import AIStatsBarCore

/// Shared design tokens for AIStatsBar's Apple-native Liquid Glass interface.
enum DS {
    enum Radius {
        static let panel: CGFloat = 18
        static let card: CGFloat = 14
        static let inset: CGFloat = 10
        static let control: CGFloat = 8
        static let compact: CGFloat = 6
    }

    enum Spacing {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 6
        static let sm: CGFloat = 8
        static let md: CGFloat = 10
        static let lg: CGFloat = 14
        static let xl: CGFloat = 16
    }

    enum Typography {
        static let appTitle: Font = .system(size: 14, weight: .semibold)
        static let cardTitle: Font = .system(size: 13, weight: .semibold)
        static let sectionLabel: Font = .system(size: 11.5, weight: .semibold)
        static let body: Font = .system(size: 12, weight: .regular)
        static let bodyMedium: Font = .system(size: 12, weight: .medium)
        static let caption: Font = .system(size: 11, weight: .regular)
        static let captionMedium: Font = .system(size: 11, weight: .medium)
        static let micro: Font = .system(size: 10, weight: .medium)

        static func metric(_ size: CGFloat = 11.5, weight: Font.Weight = .semibold) -> Font {
            .system(size: size, weight: weight, design: .rounded)
        }

        static func mono(_ size: CGFloat = 10, weight: Font.Weight = .medium) -> Font {
            .system(size: size, weight: weight, design: .monospaced)
        }
    }

    enum Colors {
        // Legacy fallbacks for call sites without an explicit colorScheme environment
        static let cardFill = Color.primary.opacity(0.055)
        static let cardHoverFill = Color.primary.opacity(0.095)
        static let insetFill = Color.primary.opacity(0.045)
        static let insetHoverFill = Color.primary.opacity(0.085)
        static let controlFill = Color.primary.opacity(0.075)
        static let hairlineBorder = Color.primary.opacity(0.10)
        static let divider = Color.primary.opacity(0.09)
        static let track = Color.primary.opacity(0.12)

        // MARK: - ColorScheme-Adaptive Surfaces

        static func cardFill(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.62)
        }

        static func cardHoverFill(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.white.opacity(0.10) : Color.white.opacity(0.82)
        }

        static func insetFill(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.042)
        }

        static func insetHoverFill(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.white.opacity(0.095) : Color.black.opacity(0.075)
        }

        static func recessedFill(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.black.opacity(0.24) : Color.black.opacity(0.052)
        }

        static func controlFill(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)
        }

        static func controlHoverFill(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.white.opacity(0.15) : Color.black.opacity(0.10)
        }

        static func hairlineBorder(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.095)
        }

        static func highlightedBorder(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.white.opacity(0.20) : Color.black.opacity(0.17)
        }

        static func divider(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
        }

        static func track(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)
        }

        static func chartGridline(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.09)
        }

        static func chartHoverColumn(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.08)
        }

        static func segmentedTrack(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.black.opacity(0.24) : Color.black.opacity(0.08)
        }

        static func segmentedTrackBorder(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.09)
        }

        static func activeToolbarFill(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.white.opacity(0.18) : Color.white.opacity(0.84)
        }

        static func panelScrim(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? Color.black.opacity(0.18) : Color.white.opacity(0.22)
        }

        static func specularHighlight(for colorScheme: ColorScheme) -> LinearGradient {
            let topOpacity: Double = colorScheme == .dark ? 0.14 : 0.72
            let midOpacity: Double = colorScheme == .dark ? 0.025 : 0.14
            return LinearGradient(
                colors: [
                    Color.white.opacity(topOpacity),
                    Color.white.opacity(midOpacity),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }

        static let specularHighlight = LinearGradient(
            colors: [
                Color.white.opacity(0.14),
                Color.white.opacity(0.03),
                Color.clear
            ],
            startPoint: .top,
            endPoint: .bottom
        )

        // MARK: - Semantic Graphical & Accessible Text Colors

        static func severity(_ severity: QuotaSeverity) -> Color {
            switch severity {
            case .healthy: return .green
            case .warning: return .orange
            case .critical: return .red
            }
        }

        static func severityText(_ severity: QuotaSeverity, for colorScheme: ColorScheme) -> Color {
            switch severity {
            case .healthy:
                return colorScheme == .dark
                    ? Color(red: 0.30, green: 0.85, blue: 0.45)
                    : Color(red: 0.08, green: 0.50, blue: 0.22)
            case .warning:
                return colorScheme == .dark
                    ? Color(red: 1.00, green: 0.68, blue: 0.24)
                    : Color(red: 0.72, green: 0.38, blue: 0.00)
            case .critical:
                return colorScheme == .dark
                    ? Color(red: 1.00, green: 0.42, blue: 0.40)
                    : Color(red: 0.78, green: 0.12, blue: 0.14)
            }
        }

        static func serviceState(_ state: ServiceOperationalState) -> Color {
            switch state {
            case .operational:
                return .green
            case .maintenance:
                return .blue
            case .degraded, .partialOutage:
                return .orange
            case .majorOutage:
                return .red
            case .unknown:
                return .secondary
            }
        }

        static func serviceStateText(_ state: ServiceOperationalState, for colorScheme: ColorScheme) -> Color {
            switch state {
            case .operational:
                return severityText(.healthy, for: colorScheme)
            case .maintenance:
                return colorScheme == .dark
                    ? Color(red: 0.42, green: 0.74, blue: 1.00)
                    : Color(red: 0.06, green: 0.38, blue: 0.78)
            case .degraded, .partialOutage:
                return severityText(.warning, for: colorScheme)
            case .majorOutage:
                return severityText(.critical, for: colorScheme)
            case .unknown:
                return .secondary
            }
        }

        static func cyanText(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color(red: 0.35, green: 0.84, blue: 0.96)
                : Color(red: 0.02, green: 0.46, blue: 0.60)
        }

        static func tealText(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color(red: 0.30, green: 0.84, blue: 0.78)
                : Color(red: 0.04, green: 0.48, blue: 0.46)
        }

        static func disclosureChevron(highlighted: Bool) -> Color {
            highlighted ? Color.primary.opacity(0.85) : Color.primary.opacity(0.42)
        }
    }

    enum Motion {
        static let hover = Animation.easeOut(duration: 0.14)
        static let snappy = Animation.spring(response: 0.28, dampingFraction: 0.84)
        static let smooth = Animation.spring(response: 0.36, dampingFraction: 0.88)
        static let gentle = Animation.spring(response: 0.45, dampingFraction: 0.90)

        static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation {
            reduceMotion ? .easeOut(duration: 0.14) : animation
        }
    }
}
