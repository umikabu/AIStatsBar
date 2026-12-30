import AppKit
import SwiftUI
import AIStatsBarCore

// MARK: - Environment Keys

private struct IsInsideGlassPanelKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

extension EnvironmentValues {
    var isInsideGlassPanel: Bool {
        get { self[IsInsideGlassPanelKey.self] }
        set { self[IsInsideGlassPanelKey.self] = newValue }
    }
}

// MARK: - Glass Container & Surface Modifiers

/// Groups interactive Liquid Glass surfaces so macOS 26 merges and renders them in a single pass.
struct GlassGroupContainer<Content: View>: View {
    var spacing: CGFloat? = nil
    @ViewBuilder let content: Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

private struct AppleCardSurfaceModifier: ViewModifier {
    let isHighlighted: Bool
    let cornerRadius: CGFloat
    let padding: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let fillColor = isHighlighted
            ? DS.Colors.cardHoverFill(for: colorScheme)
            : DS.Colors.cardFill(for: colorScheme)
        let borderColor = isHighlighted
            ? DS.Colors.highlightedBorder(for: colorScheme)
            : DS.Colors.hairlineBorder(for: colorScheme)

        content
            .padding(padding)
            .background(shape.fill(fillColor))
            .overlay(
                shape
                    .inset(by: 0.75)
                    .strokeBorder(DS.Colors.specularHighlight(for: colorScheme), lineWidth: 0.75)
            )
            .overlay(
                shape
                    .strokeBorder(borderColor, lineWidth: 0.75)
            )
            .clipShape(shape)
            .animation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion), value: isHighlighted)
    }
}

private struct AppleInsetSurfaceModifier: ViewModifier {
    let isHighlighted: Bool
    let cornerRadius: CGFloat
    let padding: CGFloat
    let recessed: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let fillColor: Color = {
            if recessed {
                return DS.Colors.recessedFill(for: colorScheme)
            }
            return isHighlighted
                ? DS.Colors.insetHoverFill(for: colorScheme)
                : DS.Colors.insetFill(for: colorScheme)
        }()
        let borderColor = isHighlighted
            ? DS.Colors.highlightedBorder(for: colorScheme)
            : DS.Colors.hairlineBorder(for: colorScheme)

        content
            .padding(padding)
            .background(shape.fill(fillColor))
            .overlay(
                shape
                    .strokeBorder(borderColor, lineWidth: 0.75)
            )
            .clipShape(shape)
            .animation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion), value: isHighlighted)
    }
}

private struct SidePanelSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            content
                .background(DS.Colors.panelScrim(for: colorScheme))
                .clipShape(shape)
                .environment(\.isInsideGlassPanel, true)
        } else {
            content
                .background(VisualEffectBlurView(material: .popover, blendingMode: .behindWindow))
                .clipShape(shape)
                .overlay(
                    shape
                        .inset(by: 0.75)
                        .strokeBorder(DS.Colors.specularHighlight(for: colorScheme), lineWidth: 0.75)
                )
                .overlay(
                    shape
                        .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.75)
                )
                .environment(\.isInsideGlassPanel, true)
        }
    }
}

/// Non-glass adaptive capsule button style for controls hosted inside `NSGlassEffectView` panels
/// or tinted banners, preventing double-glass artifacts and inactive-panel muddiness.
struct ApplePanelPillButtonStyle: ButtonStyle {
    var prominent: Bool = false
    var tint: Color? = nil
    var controlSize: ControlSize = .small

    func makeBody(configuration: Configuration) -> some View {
        PanelPillBody(
            configuration: configuration,
            prominent: prominent,
            tint: tint,
            controlSize: controlSize
        )
    }

    private struct PanelPillBody: View {
        let configuration: Configuration
        let prominent: Bool
        let tint: Color?
        let controlSize: ControlSize

        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovered = false

        var body: some View {
            let height: CGFloat = controlSize == .regular ? 28 : 24
            let horizontalPadding: CGFloat = controlSize == .regular ? 12 : 9
            let resolvedTint = tint ?? .accentColor
            let isPressed = configuration.isPressed && isEnabled

            configuration.label
                .font(controlSize == .regular ? DS.Typography.bodyMedium : DS.Typography.captionMedium)
                .lineLimit(1)
                .foregroundStyle(prominent ? Color.white : Color.primary)
                .padding(.horizontal, horizontalPadding)
                .frame(height: height)
                .background(
                    Capsule()
                        .fill(fillColor(resolvedTint: resolvedTint, isPressed: isPressed))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(borderColor(resolvedTint: resolvedTint, isPressed: isPressed), lineWidth: 0.75)
                )
                .shadow(
                    color: (!prominent && tint == nil && colorScheme == .light)
                        ? Color.black.opacity(0.06)
                        : .clear,
                    radius: 1.5,
                    y: 0.5
                )
                .contentShape(Capsule())
                .opacity(isEnabled ? (isPressed ? 0.88 : 1.0) : 0.45)
                .scaleEffect(isPressed && !reduceMotion ? 0.98 : 1.0)
                .onHover { hovering in
                    withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                        isHovered = hovering
                    }
                }
        }

        private func fillColor(resolvedTint: Color, isPressed: Bool) -> Color {
            if prominent {
                return resolvedTint.opacity(isPressed ? 0.82 : (isHovered ? 0.96 : 0.88))
            }
            if let tint {
                if colorScheme == .dark {
                    return tint.opacity(isPressed ? 0.28 : (isHovered ? 0.22 : 0.15))
                } else {
                    return tint.opacity(isPressed ? 0.20 : (isHovered ? 0.15 : 0.10))
                }
            }
            if colorScheme == .dark {
                return Color.white.opacity(isPressed ? 0.22 : (isHovered ? 0.17 : 0.11))
            } else {
                return Color.white.opacity(isPressed ? 0.96 : (isHovered ? 0.92 : 0.78))
            }
        }

        private func borderColor(resolvedTint: Color, isPressed: Bool) -> Color {
            if prominent {
                return colorScheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.14)
            }
            if let tint {
                return tint.opacity(isPressed || isHovered ? 0.48 : 0.34)
            }
            return colorScheme == .dark
                ? Color.white.opacity(isHovered ? 0.28 : 0.18)
                : Color.black.opacity(isHovered ? 0.18 : 0.12)
        }
    }
}

private struct AppleGlassButtonModifier: ViewModifier {
    let prominent: Bool
    let tint: Color?
    let controlSize: ControlSize

    @Environment(\.isInsideGlassPanel) private var isInsideGlassPanel

    func body(content: Content) -> some View {
        if isInsideGlassPanel {
            content.buttonStyle(
                ApplePanelPillButtonStyle(
                    prominent: prominent,
                    tint: tint,
                    controlSize: controlSize
                )
            )
        } else if #available(macOS 26.0, *) {
            if prominent {
                content
                    .buttonStyle(.glassProminent)
                    .controlSize(controlSize)
                    .tint(tint)
            } else {
                content
                    .buttonStyle(.glass)
                    .controlSize(controlSize)
                    .tint(tint)
            }
        } else {
            if prominent {
                content
                    .buttonStyle(.borderedProminent)
                    .controlSize(controlSize)
                    .tint(tint)
            } else {
                content
                    .buttonStyle(.bordered)
                    .controlSize(controlSize)
                    .tint(tint)
            }
        }
    }
}

private struct AppleGlassFallbackOverlayModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.overlay(
            shape.strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.75)
        )
    }
}

private struct AppleTextFieldModifier: ViewModifier {
    let cornerRadius: CGFloat
    let height: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let borderColor: Color = isFocused
            ? Color.accentColor.opacity(0.80)
            : DS.Colors.hairlineBorder(for: colorScheme)

        content
            .textFieldStyle(.plain)
            .focused($isFocused)
            .padding(.horizontal, 8)
            .frame(height: height)
            .background(shape.fill(DS.Colors.recessedFill(for: colorScheme)))
            .overlay(
                shape.strokeBorder(borderColor, lineWidth: isFocused ? 1.25 : 0.75)
            )
            .opacity(isEnabled ? 1.0 : 0.55)
    }
}

extension View {
    /// Calm translucent content card surface with subtle specular edge highlight.
    func appleCardSurface(
        isHighlighted: Bool = false,
        cornerRadius: CGFloat = DS.Radius.card,
        padding: CGFloat = DS.Spacing.lg
    ) -> some View {
        modifier(
            AppleCardSurfaceModifier(
                isHighlighted: isHighlighted,
                cornerRadius: cornerRadius,
                padding: padding
            )
        )
    }

    /// Nested surface for KPI tiles, embedded sections, and inline editors.
    func appleInsetSurface(
        isHighlighted: Bool = false,
        cornerRadius: CGFloat = DS.Radius.inset,
        padding: CGFloat = 10,
        recessed: Bool = false
    ) -> some View {
        modifier(
            AppleInsetSurfaceModifier(
                isHighlighted: isHighlighted,
                cornerRadius: cornerRadius,
                padding: padding,
                recessed: recessed
            )
        )
    }

    /// Native macOS 26 Liquid Glass capsule with translucent material fallback on macOS 14-15.
    @ViewBuilder
    func appleGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            let baseGlass = Glass.regular
            let tinted = tint.map { baseGlass.tint($0) } ?? baseGlass
            let resolved = interactive ? tinted.interactive(true) : tinted
            self.glassEffect(resolved, in: Capsule())
        } else {
            self
                .background {
                    ZStack {
                        Capsule().fill(.ultraThinMaterial)
                        if let tint {
                            Capsule().fill(tint.opacity(0.14))
                        }
                    }
                }
                .modifier(AppleGlassFallbackOverlayModifier(shape: Capsule()))
        }
    }

    /// Native macOS 26 Liquid Glass rounded rectangle with translucent material fallback on macOS 14-15.
    @ViewBuilder
    func appleGlassRoundedRect(
        cornerRadius: CGFloat = DS.Radius.control,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            let baseGlass = Glass.regular
            let tinted = tint.map { baseGlass.tint($0) } ?? baseGlass
            let resolved = interactive ? tinted.interactive(true) : tinted
            self.glassEffect(resolved, in: shape)
        } else {
            self
                .background {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        if let tint {
                            shape.fill(tint.opacity(0.14))
                        }
                    }
                }
                .modifier(AppleGlassFallbackOverlayModifier(shape: shape))
        }
    }

    /// Applies panel-safe adaptive pill styles inside floating glass panels, or native Liquid Glass button styles in the popover.
    func appleGlassButtonStyle(
        prominent: Bool = false,
        tint: Color? = nil,
        controlSize: ControlSize = .small
    ) -> some View {
        modifier(
            AppleGlassButtonModifier(
                prominent: prominent,
                tint: tint,
                controlSize: controlSize
            )
        )
    }

    /// Unified translucent text field bezel matching Liquid Glass & Dark/Light Mode cards.
    func appleTextFieldStyle(
        cornerRadius: CGFloat = DS.Radius.control,
        height: CGFloat = 26
    ) -> some View {
        modifier(AppleTextFieldModifier(cornerRadius: cornerRadius, height: height))
    }

    /// Softens scroll edges under headers and floating controls on macOS 26+.
    @ViewBuilder
    func appleSoftScrollEdges(_ axes: Edge.Set = .vertical) -> some View {
        if #available(macOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: axes)
        } else {
            self
        }
    }

    /// Enforces overlay scrollbars on the enclosing `NSScrollView` so scrollable and non-scrollable
    /// views keep identical content widths even when macOS prefers legacy space-reserving scrollbars.
    /// Attach to content inside a `ScrollView` so it configures the enclosing `NSScrollView`.
    func appleOverlayScrollIndicators() -> some View {
        self.background(OverlayScrollIndicatorConfigurator())
    }

    /// Floating side panel container styling.
    /// On macOS 26+, pairs hosting NSGlassEffectView with a subtle adaptive scrim and sets `isInsideGlassPanel`.
    func sidePanelSurface(cornerRadius: CGFloat = DS.Radius.panel) -> some View {
        modifier(SidePanelSurfaceModifier(cornerRadius: cornerRadius))
    }
}

private final class ScrollerStyleObserverBox: @unchecked Sendable {
    private let lock = NSLock()
    private var token: NSObjectProtocol?

    func setIfNil(_ factory: () -> NSObjectProtocol) {
        lock.lock()
        defer { lock.unlock() }
        if token == nil {
            token = factory()
        }
    }

    deinit {
        lock.lock()
        let current = token
        token = nil
        lock.unlock()
        if let current {
            NotificationCenter.default.removeObserver(current)
        }
    }
}

private struct OverlayScrollIndicatorConfigurator: NSViewRepresentable {
    final class OverlayScrollerView: NSView {
        private let observerBox = ScrollerStyleObserverBox()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
            observerBox.setIfNil {
                NotificationCenter.default.addObserver(
                    forName: NSScroller.preferredScrollerStyleDidChangeNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.apply()
                    }
                }
            }
        }

        override func layout() {
            super.layout()
            apply()
        }

        func apply() {
            var cursor = superview
            while let view = cursor {
                if let scrollView = view as? NSScrollView {
                    if scrollView.scrollerStyle != .overlay {
                        scrollView.scrollerStyle = .overlay
                    }
                    if !scrollView.autohidesScrollers {
                        scrollView.autohidesScrollers = true
                    }
                    break
                }
                cursor = view.superview
            }
        }
    }

    func makeNSView(context: Context) -> OverlayScrollerView {
        OverlayScrollerView()
    }

    func updateNSView(_ nsView: OverlayScrollerView, context: Context) {
        nsView.apply()
    }
}

// MARK: - Toolbar Glass Controls

/// Unified Liquid Glass pill hosting related toolbar actions.
struct GlassToolbarGroup<Content: View>: View {
    @ViewBuilder let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 2) {
            content
        }
        .padding(.horizontal, 4)
        .frame(height: 28)
        .appleGlassCapsule()
    }
}

/// Adaptive non-glass selection capsule that stays beneath foreground labels in both Light and
/// Dark Mode without triggering macOS 26 `GlassEffectContainer` Z-order elevation.
struct AppleSelectionLens: View {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat? = nil

    var body: some View {
        let fillColor = colorScheme == .dark
            ? Color.white.opacity(0.16)
            : Color.white.opacity(0.94)
        let shadowColor = colorScheme == .dark
            ? Color.black.opacity(0.24)
            : Color.black.opacity(0.11)

        if let cornerRadius {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(fillColor)
                .overlay(borderOverlay(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
                .shadow(color: shadowColor, radius: 2, y: 1)
        } else {
            Capsule()
                .fill(fillColor)
                .overlay(borderOverlay(shape: Capsule()))
                .shadow(color: shadowColor, radius: 2, y: 1)
        }
    }

    @ViewBuilder
    private func borderOverlay<S: InsettableShape>(shape: S) -> some View {
        if colorScheme == .dark {
            shape.strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(0.24), Color.white.opacity(0.08)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.75
            )
        } else {
            shape.strokeBorder(Color.black.opacity(0.11), lineWidth: 0.75)
        }
    }
}

/// Tactile toolbar icon button designed to live inside a `GlassToolbarGroup`.
struct GlassToolbarIconButton: View {
    let systemName: String
    var isActive: Bool = false
    var isDisabled: Bool = false
    var helpText: String
    var opticalYOffset: CGFloat = 0
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .offset(y: opticalYOffset)
                .foregroundStyle(foregroundColor)
                .frame(width: 26, height: 22)
                .background(
                    Capsule()
                        .fill(backgroundColor)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(activeBorderColor, lineWidth: 0.6)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(TactileScaleButtonStyle(reduceMotion: reduceMotion))
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.35 : 1.0)
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
        .help(helpText)
    }

    private var foregroundColor: Color {
        if isActive {
            return colorScheme == .light ? Color.black.opacity(0.88) : Color.white
        }
        return isHovered ? Color.primary : Color.primary.opacity(0.84)
    }

    private var backgroundColor: Color {
        if isActive {
            return DS.Colors.activeToolbarFill(for: colorScheme)
        }
        if isHovered && !isDisabled {
            return DS.Colors.controlHoverFill(for: colorScheme)
        }
        return Color.clear
    }

    private var activeBorderColor: Color {
        guard isActive else { return .clear }
        return colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.11)
    }
}

/// Consistent 24x24 circular icon action button with smooth hover/press feedback and zero-shift loading state.
struct AppleCircleIconButton: View {
    let systemName: String
    var size: CGFloat = 24
    var iconSize: CGFloat = 10.5
    var isLoading: Bool = false
    var isDestructive: Bool = false
    var isActive: Bool = false
    var helpText: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack {
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.76)
                } else {
                    Image(systemName: systemName)
                        .font(.system(size: iconSize, weight: .medium))
                        .foregroundStyle(iconColor)
                }
            }
            .frame(width: size, height: size)
            .background(Circle().fill(fillColor))
            .overlay(Circle().strokeBorder(borderColor, lineWidth: 0.6))
            .contentShape(Circle())
        }
        .buttonStyle(TactileScaleButtonStyle(reduceMotion: reduceMotion))
        .disabled(isLoading || !isEnabled)
        .opacity(isEnabled ? 1.0 : 0.45)
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
        .help(helpText)
    }

    private var iconColor: Color {
        if isDestructive {
            return isHovered
                ? DS.Colors.severityText(.critical, for: colorScheme)
                : DS.Colors.severityText(.critical, for: colorScheme).opacity(0.85)
        }
        if isActive {
            return colorScheme == .dark ? Color(red: 0.42, green: 0.74, blue: 1.0) : Color.accentColor
        }
        return isHovered ? .primary : .secondary
    }

    private var fillColor: Color {
        if isDestructive && isHovered {
            return Color.red.opacity(colorScheme == .dark ? 0.20 : 0.13)
        }
        if isActive {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14)
        }
        return isHovered ? DS.Colors.controlHoverFill(for: colorScheme) : DS.Colors.controlFill(for: colorScheme)
    }

    private var borderColor: Color {
        if isDestructive && isHovered {
            return Color.red.opacity(0.35)
        }
        if isActive {
            return Color.accentColor.opacity(0.40)
        }
        return isHovered ? DS.Colors.highlightedBorder(for: colorScheme) : DS.Colors.hairlineBorder(for: colorScheme)
    }
}

/// Interactive hover-aware tag/preset capsule chip with consistent Light/Dark Mode contrast.
struct AppleTagChipButton: View {
    let title: String
    let isSelected: Bool
    var paddingHorizontal: CGFloat = 9
    var paddingVertical: CGFloat = 3.5
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(DS.Typography.micro)
                .fontWeight(isSelected ? .semibold : .medium)
                .lineLimit(1)
                .padding(.horizontal, paddingHorizontal)
                .padding(.vertical, paddingVertical)
                .foregroundStyle(isSelected || isHovered ? .primary : .secondary)
                .background(
                    Capsule()
                        .fill(fillColor)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(borderColor, lineWidth: 0.75)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(TactileScaleButtonStyle(reduceMotion: reduceMotion))
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }

    private var fillColor: Color {
        if isSelected {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.16)
        }
        return isHovered ? DS.Colors.controlHoverFill(for: colorScheme) : DS.Colors.controlFill(for: colorScheme)
    }

    private var borderColor: Color {
        if isSelected {
            return Color.accentColor.opacity(0.45)
        }
        return isHovered ? DS.Colors.highlightedBorder(for: colorScheme) : DS.Colors.hairlineBorder(for: colorScheme)
    }
}

/// Subtle non-glass capsule pill for in-scroll toggles, back navigation links, and secondary triggers.
struct AppleQuietPillButton: View {
    let title: String
    var systemName: String? = nil
    var isEmphasized: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemName {
                    Image(systemName: systemName)
                        .font(.system(size: 9.5, weight: .semibold))
                }
                Text(title)
                    .font(DS.Typography.micro)
                    .fontWeight(isEmphasized ? .semibold : .medium)
                    .lineLimit(1)
            }
            .foregroundStyle(isHovered || isEmphasized ? .primary : .secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(isHovered ? DS.Colors.controlHoverFill(for: colorScheme) : DS.Colors.controlFill(for: colorScheme))
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isHovered ? DS.Colors.highlightedBorder(for: colorScheme) : DS.Colors.hairlineBorder(for: colorScheme),
                        lineWidth: 0.75
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(TactileScaleButtonStyle(reduceMotion: reduceMotion))
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}

private struct TactileScaleButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(reduceMotion ? .easeOut(duration: 0.08) : .easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

// MARK: - Travelling-Lens Segmented Control

/// Segmented control with a smooth travelling selection lens over the active option.
struct GlassSegmentedControl<Option: Hashable>: View {
    enum Size {
        case regular
        case compact

        var height: CGFloat {
            switch self {
            case .regular: return 28
            case .compact: return 24
            }
        }

        var font: Font {
            switch self {
            case .regular: return DS.Typography.captionMedium
            case .compact: return DS.Typography.micro
            }
        }

        var horizontalPadding: CGFloat {
            switch self {
            case .regular: return 10
            case .compact: return 7
            }
        }
    }

    let options: [Option]
    let selection: Option
    var size: Size = .regular
    var equalWidth: Bool? = nil
    let label: (Option) -> String
    let onSelect: (Option) -> Void

    @Namespace private var lensNamespace
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredOption: Option?

    init(
        options: [Option],
        selection: Binding<Option>,
        size: Size = .regular,
        equalWidth: Bool? = nil,
        label: @escaping (Option) -> String
    ) {
        self.options = options
        self.selection = selection.wrappedValue
        self.size = size
        self.equalWidth = equalWidth
        self.label = label
        self.onSelect = { selection.wrappedValue = $0 }
    }

    init(
        options: [Option],
        selection: Option,
        size: Size = .regular,
        equalWidth: Bool? = nil,
        label: @escaping (Option) -> String,
        onSelect: @escaping (Option) -> Void
    ) {
        self.options = options
        self.selection = selection
        self.size = size
        self.equalWidth = equalWidth
        self.label = label
        self.onSelect = onSelect
    }

    private var usesEqualWidth: Bool {
        equalWidth ?? (size == .regular)
    }

    var body: some View {
        let hoverFill = colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)

        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selection
                let isHovered = hoveredOption == option

                Button {
                    guard option != selection else { return }
                    withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                        onSelect(option)
                    }
                } label: {
                    Text(label(option))
                        .font(size.font)
                        .fontWeight(isSelected ? .semibold : .medium)
                        .foregroundStyle(isSelected ? .primary : (isHovered ? .primary : .secondary))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, size.horizontalPadding)
                        .frame(maxWidth: usesEqualWidth ? .infinity : nil)
                        .frame(height: size.height - 5)
                        .background {
                            if isSelected {
                                AppleSelectionLens()
                                    .matchedGeometryEffect(id: "activeLens", in: lensNamespace)
                            } else if isHovered {
                                Capsule()
                                    .fill(hoverFill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(TactileScaleButtonStyle(reduceMotion: reduceMotion))
                .onHover { hovering in
                    withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                        hoveredOption = hovering ? option : (hoveredOption == option ? nil : hoveredOption)
                    }
                }
            }
        }
        .padding(2.5)
        .frame(height: size.height)
        .background(
            Capsule()
                .fill(DS.Colors.segmentedTrack(for: colorScheme))
        )
        .overlay(
            Capsule()
                .strokeBorder(DS.Colors.segmentedTrackBorder(for: colorScheme), lineWidth: 0.5)
        )
    }
}

// MARK: - Travelling-Lens Filter Pill

/// Individual pill inside a horizontal travelling-lens filter bar.
struct GlassFilterPill<LeadingContent: View>: View {
    let title: String
    let isSelected: Bool
    var dotColor: Color? = nil
    let namespace: Namespace.ID
    var lensID: String = "filterLens"
    let action: () -> Void
    @ViewBuilder let leadingContent: LeadingContent

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        title: String,
        isSelected: Bool,
        dotColor: Color? = nil,
        namespace: Namespace.ID,
        lensID: String = "filterLens",
        action: @escaping () -> Void,
        @ViewBuilder leading: () -> LeadingContent = { EmptyView() }
    ) {
        self.title = title
        self.isSelected = isSelected
        self.dotColor = dotColor
        self.namespace = namespace
        self.lensID = lensID
        self.action = action
        self.leadingContent = leading()
    }

    var body: some View {
        let hoverFill = colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.065)
        let restingFill = colorScheme == .dark ? Color.white.opacity(0.03) : Color.black.opacity(0.025)

        Button {
            withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                action()
            }
        } label: {
            HStack(spacing: 5) {
                leadingContent

                Text(title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .primary : (isHovered ? .primary : .secondary))
                    .lineLimit(1)

                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 5, height: 5)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background {
                if isSelected {
                    AppleSelectionLens()
                        .matchedGeometryEffect(id: lensID, in: namespace)
                } else {
                    Capsule()
                        .fill(isHovered ? hoverFill : restingFill)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(TactileScaleButtonStyle(reduceMotion: reduceMotion))
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Search Field with Droplet Clear Button

/// Capsule search field whose clear button appears and disappears smoothly as text changes.
struct AppleSearchField: View {
    let prompt: String
    @Binding var text: String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool
    @State private var isClearHovered = false

    var body: some View {
        let borderColor: Color = isFocused
            ? Color.accentColor.opacity(0.80)
            : DS.Colors.hairlineBorder(for: colorScheme)

        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isFocused ? Color.primary.opacity(0.8) : Color.secondary)

            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(DS.Typography.body)
                .focused($isFocused)

            if !text.isEmpty {
                Button {
                    withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                        text = ""
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(isClearHovered ? .primary : .secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isClearHovered = hovering
                }
                .help("Clear search")
                .transition(.scale(scale: 0.65).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(
            Capsule()
                .fill(DS.Colors.recessedFill(for: colorScheme))
        )
        .overlay(
            Capsule()
                .strokeBorder(borderColor, lineWidth: isFocused ? 1.25 : 0.75)
        )
        .animation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion), value: text.isEmpty)
        .animation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion), value: isFocused)
    }
}

// MARK: - Notice Banner

/// Unified semantic banner for errors, warnings, success confirmations, maintenance alerts, and inline prompts.
struct AppleNoticeBanner: View {
    enum Tone {
        case error
        case warning
        case maintenance
        case success
        case info

        var tint: Color {
            switch self {
            case .error: return .red
            case .warning: return .orange
            case .maintenance: return .blue
            case .success: return .green
            case .info: return .accentColor
            }
        }

        func iconColor(for colorScheme: ColorScheme) -> Color {
            switch self {
            case .error: return DS.Colors.serviceStateText(.majorOutage, for: colorScheme)
            case .warning: return DS.Colors.serviceStateText(.degraded, for: colorScheme)
            case .maintenance: return DS.Colors.serviceStateText(.maintenance, for: colorScheme)
            case .success: return DS.Colors.severityText(.healthy, for: colorScheme)
            case .info: return .accentColor
            }
        }

        var symbolName: String {
            switch self {
            case .error: return "exclamationmark.triangle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .maintenance: return "wrench.and.screwdriver.fill"
            case .success: return "checkmark.circle.fill"
            case .info: return "info.circle.fill"
            }
        }
    }

    let text: String
    var tone: Tone = .info
    var symbolOverride: String? = nil
    var actionTitle: String? = nil
    var onAction: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var isDismissHovered = false

    var body: some View {
        let fillOpacity: Double = colorScheme == .dark ? 0.15 : 0.10
        let borderOpacity: Double = colorScheme == .dark ? 0.30 : 0.24

        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbolOverride ?? tone.symbolName)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(tone.iconColor(for: colorScheme))
                .padding(.top, 1.5)

            Text(text)
                .font(DS.Typography.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(3)
                .help(text)

            Spacer(minLength: 4)

            if let actionTitle, let onAction {
                Button(actionTitle, action: onAction)
                    .buttonStyle(
                        ApplePanelPillButtonStyle(
                            prominent: false,
                            tint: tone.tint,
                            controlSize: .small
                        )
                    )
            }

            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(isDismissHovered ? .primary : .secondary)
                        .frame(width: 20, height: 20)
                        .background(
                            Circle()
                                .fill(isDismissHovered ? DS.Colors.controlHoverFill(for: colorScheme) : Color.clear)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isDismissHovered = hovering
                }
                .help("Dismiss")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous)
                .fill(tone.tint.opacity(fillOpacity))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous)
                .strokeBorder(tone.tint.opacity(borderOpacity), lineWidth: 0.75)
        )
    }
}

// MARK: - Structural Primitives

/// Whisper-quiet horizontal separator matching Apple macOS 26 card and panel rhythm.
struct AppleDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(DS.Colors.divider(for: colorScheme))
            .frame(height: 0.75)
    }
}

/// Compact KPI summary tile with rolling numeric transitions and uniform row height.
struct AppleMetricTile: View {
    let title: String
    let primary: String
    let secondary: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(DS.Typography.micro)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(primary)
                .font(DS.Typography.metric(13.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .contentTransition(.numericText())
                .animation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion), value: primary)

            Text(secondary)
                .font(DS.Typography.micro)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .appleInsetSurface(cornerRadius: DS.Radius.inset, padding: 8)
    }
}

/// Consistent squircle icon container for official provider brand logos.
struct ProviderIconWell: View {
    let providerID: ProviderID
    var iconSize: CGFloat = 17
    var containerSize: CGFloat = 28
    var cornerRadius: CGFloat = DS.Radius.control

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let brandTint = ProviderIconView.brandColor(for: providerID)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let fillOpacity: Double = colorScheme == .dark ? 0.18 : 0.13

        ProviderIconView(providerID: providerID, size: iconSize)
            .frame(width: containerSize, height: containerSize)
            .background(shape.fill(brandTint.opacity(fillOpacity)))
            .overlay(
                shape.strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.6)
            )
            .clipShape(shape)
    }
}
