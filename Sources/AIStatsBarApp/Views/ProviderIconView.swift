import AppKit
import ImageIO
import SwiftUI
import AIStatsBarCore

/// Loads bundled official brand PNG icons safely from either `.app` resources or SwiftPM build bundles.
@MainActor
enum ProviderIconLoader {
    struct LoadedIcon {
        let image: NSImage
        let isMonochrome: Bool
        let needsLightBackdropInDarkMode: Bool
        let needsDarkBackdropInLightMode: Bool
        let supportsTemplateSilhouette: Bool
    }

    private struct IconSpec {
        let fileName: String
        let isMonochrome: Bool
        var needsLightBackdropInDarkMode: Bool = false
        var needsDarkBackdropInLightMode: Bool = false
        var supportsTemplateSilhouette: Bool = true
    }

    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        cache.totalCostLimit = 2 * 1024 * 1024
        return cache
    }()

    static func icon(for providerID: ProviderID) -> LoadedIcon? {
        guard let spec = spec(for: providerID) else { return nil }
        let key = spec.fileName as NSString
        if let cached = cache.object(forKey: key) {
            return LoadedIcon(
                image: cached,
                isMonochrome: spec.isMonochrome,
                needsLightBackdropInDarkMode: spec.needsLightBackdropInDarkMode,
                needsDarkBackdropInLightMode: spec.needsDarkBackdropInLightMode,
                supportsTemplateSilhouette: spec.supportsTemplateSilhouette
            )
        }
        guard let url = resolveIconURL(fileName: spec.fileName),
              let decoded = decodeThumbnailImage(from: url) else {
            return nil
        }
        cache.setObject(decoded.image, forKey: key, cost: decoded.cost)
        return LoadedIcon(
            image: decoded.image,
            isMonochrome: spec.isMonochrome,
            needsLightBackdropInDarkMode: spec.needsLightBackdropInDarkMode,
            needsDarkBackdropInLightMode: spec.needsDarkBackdropInLightMode,
            supportsTemplateSilhouette: spec.supportsTemplateSilhouette
        )
    }

    private static func decodeThumbnailImage(from url: URL) -> (image: NSImage, cost: Int)? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldCache: false
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            return nil
        }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: 32, height: 32))
        let cost = max(1, cgImage.bytesPerRow * cgImage.height)
        return (image, cost)
    }

    private static let specsByProviderID: [String: IconSpec] = [
        // Existing bundled assets
        "claude": IconSpec(fileName: "claude", isMonochrome: false),
        "claudeplatform": IconSpec(fileName: "claude", isMonochrome: false),
        "codex": IconSpec(fileName: "codex", isMonochrome: true),
        "openai": IconSpec(fileName: "codex", isMonochrome: true),
        "antigravity": IconSpec(fileName: "antigravity", isMonochrome: false),
        "gemini": IconSpec(fileName: "gemini", isMonochrome: false),
        "zai": IconSpec(fileName: "zai", isMonochrome: true),
        "copilot": IconSpec(fileName: "copilot", isMonochrome: true),
        "openrouter": IconSpec(fileName: "openrouter", isMonochrome: true),
        "deepseek": IconSpec(fileName: "deepseek", isMonochrome: false),
        "anthropic": IconSpec(fileName: "anthropic", isMonochrome: true),
        // Newly bundled official PNG assets (color)
        "kimi": IconSpec(fileName: "kimi", isMonochrome: true),
        "minimax": IconSpec(fileName: "minimax", isMonochrome: false),
        "perplexity": IconSpec(fileName: "perplexity", isMonochrome: false),
        "mistral": IconSpec(fileName: "mistral", isMonochrome: false),
        "huggingface": IconSpec(fileName: "huggingface", isMonochrome: false, supportsTemplateSilhouette: false),
        "alibaba": IconSpec(fileName: "qwen", isMonochrome: false, needsLightBackdropInDarkMode: true),
        "alibabatokenplan": IconSpec(fileName: "qwen", isMonochrome: false, needsLightBackdropInDarkMode: true),
        "qwencloud": IconSpec(fileName: "qwen", isMonochrome: false, needsLightBackdropInDarkMode: true),
        "qwen-cloud": IconSpec(fileName: "qwen", isMonochrome: false, needsLightBackdropInDarkMode: true),
        "vertexai": IconSpec(fileName: "vertexai", isMonochrome: false),
        "bedrock": IconSpec(fileName: "bedrock", isMonochrome: false),
        "fireworks": IconSpec(fileName: "fireworks", isMonochrome: false, needsLightBackdropInDarkMode: true),
        "poe": IconSpec(fileName: "poe", isMonochrome: false, needsDarkBackdropInLightMode: true),
        "stepfun": IconSpec(fileName: "stepfun", isMonochrome: false),
        "doubao": IconSpec(fileName: "doubao", isMonochrome: false),
        "exa": IconSpec(fileName: "exa", isMonochrome: false, needsLightBackdropInDarkMode: true),
        "tavily": IconSpec(fileName: "tavily", isMonochrome: false),
        "deepinfra": IconSpec(fileName: "deepinfra", isMonochrome: false, needsLightBackdropInDarkMode: true),
        "azureopenai": IconSpec(fileName: "azureopenai", isMonochrome: false, supportsTemplateSilhouette: false),
        "azure-openai": IconSpec(fileName: "azureopenai", isMonochrome: false, supportsTemplateSilhouette: false),
        // Newly bundled official PNG assets (monochrome)
        "moonshot": IconSpec(fileName: "moonshot", isMonochrome: true),
        "cursor": IconSpec(fileName: "cursor", isMonochrome: true),
        "windsurf": IconSpec(fileName: "windsurf", isMonochrome: true),
        "grok": IconSpec(fileName: "grok", isMonochrome: true),
        "groq": IconSpec(fileName: "groq", isMonochrome: true),
        "groqcloud": IconSpec(fileName: "groq", isMonochrome: true),
        "ollama": IconSpec(fileName: "ollama", isMonochrome: true),
        "vercel": IconSpec(fileName: "vercel", isMonochrome: true),
        "v0": IconSpec(fileName: "v0", isMonochrome: true),
        "replicate": IconSpec(fileName: "replicate", isMonochrome: true),
        "manus": IconSpec(fileName: "manus", isMonochrome: true),
        "notion": IconSpec(fileName: "notion", isMonochrome: true),
        "fal": IconSpec(fileName: "fal", isMonochrome: true),
        "xai": IconSpec(fileName: "xai", isMonochrome: true),
        "elevenlabs": IconSpec(fileName: "elevenlabs", isMonochrome: true)
    ]

    private static func spec(for providerID: ProviderID) -> IconSpec? {
        specsByProviderID[providerID.rawValue]
    }

    private static func resolveIconURL(fileName: String) -> URL? {
        let fileManager = FileManager.default

        if let mainURL = Bundle.main.url(forResource: fileName, withExtension: "png", subdirectory: "Icons"),
           fileManager.fileExists(atPath: mainURL.path) {
            return mainURL
        }

        if let resourceURL = Bundle.main.resourceURL {
            let bundledInApp = resourceURL
                .appendingPathComponent("AIStatsBar_AIStatsBarApp.bundle/Icons/\(fileName).png")
            if fileManager.fileExists(atPath: bundledInApp.path) {
                return bundledInApp
            }
        }

        let siblingBundleURL = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("AIStatsBar_AIStatsBarApp.bundle/Icons/\(fileName).png")
        if fileManager.fileExists(atPath: siblingBundleURL.path) {
            return siblingBundleURL
        }

        return nil
    }
}

/// Displays an official bundled brand PNG icon (falling back to SF Symbols for unknown providers).
struct ProviderIconView: View {
    let providerID: ProviderID
    var size: CGFloat = 16
    var monochrome: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    static func brandColor(for providerID: ProviderID) -> Color {
        switch providerID.rawValue {
        case "claude", "claudeplatform", "anthropic":
            return Color(red: 0.851, green: 0.467, blue: 0.341)
        case "codex", "openai":
            return Color(red: 0.063, green: 0.639, blue: 0.498)
        case "antigravity":
            return Color(red: 0.357, green: 0.431, blue: 0.961)
        case "gemini", "vertexai":
            return Color(red: 0.259, green: 0.522, blue: 0.957)
        case "zai":
            return Color(red: 0.310, green: 0.275, blue: 0.898)
        case "copilot":
            return Color(red: 0.486, green: 0.227, blue: 0.929)
        case "openrouter":
            return Color(red: 0.388, green: 0.400, blue: 0.945)
        case "deepseek":
            return Color(red: 0.302, green: 0.420, blue: 0.996)
        case "kimi", "moonshot":
            return Color(red: 0.220, green: 0.486, blue: 0.980)
        case "cursor", "windsurf":
            return Color(red: 0.086, green: 0.690, blue: 0.651)
        case "minimax":
            return Color(red: 0.949, green: 0.349, blue: 0.349)
        case "perplexity":
            return Color(red: 0.133, green: 0.651, blue: 0.686)
        case "mistral":
            return Color(red: 0.969, green: 0.482, blue: 0.145)
        case "huggingface":
            return Color(red: 0.980, green: 0.725, blue: 0.157)
        case "alibaba", "alibabatokenplan", "qwencloud", "qwen-cloud":
            return Color(red: 0.388, green: 0.357, blue: 0.961)
        case "bedrock", "azureopenai", "azure-openai":
            return Color(red: 0.125, green: 0.541, blue: 0.922)
        case "grok", "xai", "vercel", "v0", "ollama", "replicate", "notion", "fal", "elevenlabs":
            return Color(red: 0.450, green: 0.490, blue: 0.560)
        case "groq", "groqcloud":
            return Color(red: 0.933, green: 0.365, blue: 0.196)
        case "fireworks":
            return Color(red: 0.490, green: 0.310, blue: 0.961)
        case "poe", "manus", "stepfun", "doubao", "deepinfra":
            return Color(red: 0.467, green: 0.369, blue: 0.929)
        case "exa", "tavily":
            return Color(red: 0.180, green: 0.580, blue: 0.950)
        default:
            return .accentColor
        }
    }

    var body: some View {
        Group {
            if let loaded = ProviderIconLoader.icon(for: providerID) {
                let useTemplate = monochrome || loaded.isMonochrome
                let needsBackdrop = !useTemplate && (
                    (colorScheme == .dark && loaded.needsLightBackdropInDarkMode)
                    || (colorScheme == .light && loaded.needsDarkBackdropInLightMode)
                )

                Image(nsImage: loaded.image)
                    .resizable()
                    .renderingMode(useTemplate ? .template : .original)
                    .interpolation(.high)
                    .antialiased(true)
                    .scaledToFit()
                    .padding(needsBackdrop ? max(1, size * 0.10) : 0)
                    .background {
                        if needsBackdrop {
                            RoundedRectangle(cornerRadius: max(3, size * 0.24), style: .continuous)
                                .fill(colorScheme == .dark ? Color.white.opacity(0.84) : Color.black.opacity(0.76))
                        }
                    }
            } else {
                if monochrome {
                    Image(systemName: providerID.symbolName)
                        .font(.system(size: size * 0.82, weight: .semibold))
                } else {
                    Image(systemName: providerID.symbolName)
                        .font(.system(size: size * 0.82, weight: .semibold))
                        .foregroundStyle(Self.brandColor(for: providerID))
                }
            }
        }
        .frame(width: size, height: size)
    }
}

/// Renders crisp Retina `NSImage` icons for the macOS menu bar extra.
/// Outer ring represents Weekly / Long-term limit; inner ring represents 5h / Session limit.
@MainActor
enum MenuBarIconRenderer {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        return cache
    }()

    private static func quantizedKeyPart(_ value: Double?) -> String {
        value.map { String(Int(($0 * 2.0).rounded())) } ?? "nil"
    }

    private static func appearanceKeyPart(for colorScheme: ColorScheme?) -> String {
        if let colorScheme {
            return colorScheme == .dark ? "dark" : "light"
        }
        return NSApp?.effectiveAppearance.name.rawValue ?? "default"
    }

    static func concentricGaugeImage(
        outerWeeklyRemaining: Double?,
        innerShortTermRemaining: Double?,
        size: CGFloat = 18,
        colorScheme: ColorScheme? = nil
    ) -> NSImage {
        let key = "gauge|\(Int(size.rounded()))|\(quantizedKeyPart(outerWeeklyRemaining))|\(quantizedKeyPart(innerShortTermRemaining))|\(appearanceKeyPart(for: colorScheme))" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let isDark: Bool = {
            if let colorScheme { return colorScheme == .dark }
            return NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }()

        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { bounds in
            let center = NSPoint(x: bounds.midX, y: bounds.midY)
            let outerWidth: CGFloat = 2.6
            let innerWidth: CGFloat = 2.2
            let outerRadius = (min(bounds.width, bounds.height) - outerWidth) / 2.0 - 0.5
            let innerRadius = outerRadius - outerWidth / 2.0 - innerWidth / 2.0 - 1.7

            let trackColor = (isDark ? NSColor.white : NSColor.black).withAlphaComponent(isDark ? 0.24 : 0.20)

            if let outerWeeklyRemaining {
                drawRing(
                    center: center,
                    radius: outerRadius,
                    lineWidth: outerWidth,
                    fraction: max(0, min(1, outerWeeklyRemaining / 100.0)),
                    trackColor: trackColor,
                    fillColor: outerWeeklyNSColor(for: outerWeeklyRemaining)
                )
            } else {
                drawTrack(center: center, radius: outerRadius, lineWidth: outerWidth, color: trackColor)
            }

            if let innerShortTermRemaining {
                drawRing(
                    center: center,
                    radius: innerRadius,
                    lineWidth: innerWidth,
                    fraction: max(0, min(1, innerShortTermRemaining / 100.0)),
                    trackColor: trackColor,
                    fillColor: innerShortTermNSColor(for: innerShortTermRemaining)
                )
            } else {
                drawTrack(center: center, radius: innerRadius, lineWidth: innerWidth, color: trackColor)
            }

            return true
        }
        image.isTemplate = false
        cache.setObject(image, forKey: key)
        return image
    }

    static func brandTemplateImage(for providerID: ProviderID, size: CGFloat = 16) -> NSImage {
        let key = "brand|\(providerID.rawValue)|\(Int(size.rounded()))|\(appearanceKeyPart(for: nil))" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        guard let loaded = ProviderIconLoader.icon(for: providerID), loaded.supportsTemplateSilhouette else {
            let symbol = NSImage(
                systemSymbolName: providerID.symbolName,
                accessibilityDescription: providerID.displayName
            ) ?? NSImage(systemSymbolName: "cpu", accessibilityDescription: nil)!
            symbol.isTemplate = true
            cache.setObject(symbol, forKey: key)
            return symbol
        }

        let targetSize = NSSize(width: size, height: size)
        let image = NSImage(size: targetSize, flipped: false) { bounds in
            loaded.image.draw(
                in: bounds,
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )
            return true
        }
        image.isTemplate = true
        cache.setObject(image, forKey: key)
        return image
    }

    static func combinedLogoAndRingImage(
        providerID: ProviderID,
        outerWeeklyRemaining: Double?,
        innerShortTermRemaining: Double?,
        colorScheme: ColorScheme? = nil
    ) -> NSImage {
        let key = "combined|\(providerID.rawValue)|\(quantizedKeyPart(outerWeeklyRemaining))|\(quantizedKeyPart(innerShortTermRemaining))|\(appearanceKeyPart(for: colorScheme))" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let logoSize: CGFloat = 16
        let ringSize: CGFloat = 18
        let spacing: CGFloat = 3
        let totalSize = NSSize(width: logoSize + spacing + ringSize, height: ringSize)

        let brandImage = brandTemplateImage(for: providerID, size: logoSize)
        let ringImage = concentricGaugeImage(
            outerWeeklyRemaining: outerWeeklyRemaining,
            innerShortTermRemaining: innerShortTermRemaining,
            size: ringSize,
            colorScheme: colorScheme
        )
        let isDark: Bool = {
            if let colorScheme { return colorScheme == .dark }
            return NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }()
        let glyphColor: NSColor = isDark ? .white : .black

        // Composite into one NSImage because MenuBarExtra labels only reliably render a single Image alongside Text.
        let combined = NSImage(size: totalSize, flipped: false) { _ in
            let logoRect = NSRect(
                x: 0,
                y: (ringSize - logoSize) / 2,
                width: logoSize,
                height: logoSize
            )
            let ringRect = NSRect(
                x: logoSize + spacing,
                y: 0,
                width: ringSize,
                height: ringSize
            )

            if brandImage.isTemplate, let cgContext = NSGraphicsContext.current?.cgContext {
                cgContext.saveGState()
                cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
                brandImage.draw(in: logoRect, from: .zero, operation: .sourceOver, fraction: 1.0)
                glyphColor.setFill()
                logoRect.fill(using: .sourceIn)
                cgContext.endTransparencyLayer()
                cgContext.restoreGState()
            } else {
                brandImage.draw(in: logoRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            }

            ringImage.draw(in: ringRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
        combined.isTemplate = false
        cache.setObject(combined, forKey: key)
        return combined
    }

    /// Composites multiple providers (each with strictly its 5h limit) into one Retina `NSImage`
    /// because macOS `MenuBarExtra` labels only reliably render a single `Image` alongside `Text`.
    static func multiProviderStripImage(
        items: [MenuBarProviderItem],
        iconStyle: MenuBarIconStyle,
        contextLabelText: String?,
        colorScheme: ColorScheme? = nil
    ) -> NSImage {
        let itemsKey = items.map { item in
            [
                item.providerID.rawValue,
                item.shortCode,
                item.isAvailable ? "1" : "0",
                quantizedKeyPart(item.shortTermRemainingPercent),
                item.percentText ?? "nil",
                item.resetCountdownText ?? "nil"
            ].joined(separator: ":")
        }.joined(separator: ",")
        let key = "multi|\(iconStyle.rawValue)|\(appearanceKeyPart(for: colorScheme))|\(contextLabelText ?? "nil")|\(itemsKey)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let stripHeight: CGFloat = 18
        let logoSize: CGFloat = (iconStyle == .logoAndRing) ? 13.5 : 14
        let ringSize: CGFloat = 14
        let itemGap: CGFloat = 9
        let dividerWidth: CGFloat = 1
        let dividerHeight: CGFloat = 10

        let percentFont = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
        let codeFont = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        let metaFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)

        let useTemplate = (iconStyle == .providerLogo)
        let isDark: Bool = {
            if let colorScheme { return colorScheme == .dark }
            return NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }()
        let baseForeground: NSColor = useTemplate ? .black : (isDark ? .white : .black)

        struct MeasuredItem {
            let item: MenuBarProviderItem
            let width: CGFloat
            let brandImage: NSImage?
            let codeString: NSAttributedString?
            let percentString: NSAttributedString?
            let resetString: NSAttributedString?
        }

        func attributed(_ text: String, font: NSFont, color: NSColor) -> NSAttributedString {
            NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        }

        var measured: [MeasuredItem] = []
        measured.reserveCapacity(items.count)

        for item in items {
            let itemAlpha: CGFloat = item.isAvailable ? 1.0 : 0.45
            let fg = baseForeground.withAlphaComponent(itemAlpha)
            let metaFg = baseForeground.withAlphaComponent(itemAlpha * 0.78)

            let brandImage: NSImage? = (iconStyle == .concentricRing)
                ? nil
                : brandTemplateImage(for: item.providerID, size: logoSize)
            let codeString: NSAttributedString? = (iconStyle == .concentricRing)
                ? attributed(item.shortCode, font: codeFont, color: fg)
                : nil
            let percentString: NSAttributedString? = item.percentText.map {
                attributed($0, font: percentFont, color: fg)
            }
            let resetString: NSAttributedString? = item.resetCountdownText.map {
                attributed("(\($0))", font: metaFont, color: metaFg)
            }

            var itemWidth: CGFloat = 0
            switch iconStyle {
            case .providerLogo:
                itemWidth += logoSize
                if let percentString {
                    itemWidth += 3 + percentString.size().width
                }
            case .logoAndRing:
                itemWidth += logoSize + 2.5 + ringSize
                if let percentString {
                    itemWidth += 3.5 + percentString.size().width
                }
            case .concentricRing:
                itemWidth += ringSize
                if let codeString {
                    itemWidth += 3 + codeString.size().width
                }
                if let percentString {
                    itemWidth += 3 + percentString.size().width
                }
            }
            if let resetString {
                itemWidth += 2.5 + resetString.size().width
            }

            measured.append(
                MeasuredItem(
                    item: item,
                    width: itemWidth,
                    brandImage: brandImage,
                    codeString: codeString,
                    percentString: percentString,
                    resetString: resetString
                )
            )
        }

        let contextString: NSAttributedString? = contextLabelText.map {
            attributed($0, font: metaFont, color: baseForeground.withAlphaComponent(0.85))
        }

        var totalWidth: CGFloat = 0
        for (index, entry) in measured.enumerated() {
            if index > 0 {
                totalWidth += itemGap
            }
            totalWidth += entry.width
        }
        if let contextString {
            if !measured.isEmpty {
                totalWidth += itemGap
            }
            totalWidth += contextString.size().width
        }

        let imageWidth = max(1, ceil(totalWidth))
        let dividerColor = baseForeground.withAlphaComponent(useTemplate ? 0.28 : (isDark ? 0.24 : 0.20))

        let image = NSImage(size: NSSize(width: imageWidth, height: stripHeight), flipped: false) { _ in
            var x: CGFloat = 0

            func drawText(_ text: NSAttributedString, at originX: CGFloat) -> CGFloat {
                let size = text.size()
                let y = round((stripHeight - size.height) / 2.0)
                text.draw(at: NSPoint(x: originX, y: y))
                return size.width
            }

            func drawDivider(centeredInGapStart gapStart: CGFloat) {
                let dividerX = round((gapStart + (itemGap - dividerWidth) / 2.0) * 2.0) / 2.0
                let dividerY = (stripHeight - dividerHeight) / 2.0
                dividerColor.setFill()
                NSRect(x: dividerX, y: dividerY, width: dividerWidth, height: dividerHeight).fill()
            }

            for (index, entry) in measured.enumerated() {
                if index > 0 {
                    drawDivider(centeredInGapStart: x)
                    x += itemGap
                }

                let itemAlpha: CGFloat = entry.item.isAvailable ? 1.0 : 0.45
                let logoTint = baseForeground.withAlphaComponent(itemAlpha)

                if let brandImage = entry.brandImage {
                    let logoRect = NSRect(
                        x: x,
                        y: (stripHeight - logoSize) / 2.0,
                        width: logoSize,
                        height: logoSize
                    )
                    if brandImage.isTemplate, let cgContext = NSGraphicsContext.current?.cgContext {
                        cgContext.saveGState()
                        cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
                        brandImage.draw(in: logoRect, from: .zero, operation: .sourceOver, fraction: 1.0)
                        logoTint.setFill()
                        logoRect.fill(using: .sourceIn)
                        cgContext.endTransparencyLayer()
                        cgContext.restoreGState()
                    } else {
                        brandImage.draw(in: logoRect, from: .zero, operation: .sourceOver, fraction: itemAlpha)
                    }
                    x += logoSize
                }

                switch iconStyle {
                case .providerLogo:
                    if let percentString = entry.percentString {
                        x += 3
                        x += drawText(percentString, at: x)
                    }
                case .logoAndRing:
                    x += 2.5
                    let ringCenter = NSPoint(x: x + ringSize / 2.0, y: stripHeight / 2.0)
                    let lineWidth: CGFloat = 2.0
                    let radius = (ringSize - lineWidth) / 2.0 - 0.5
                    drawSingleShortTermRing(
                        center: ringCenter,
                        radius: radius,
                        lineWidth: lineWidth,
                        remainingPercent: entry.item.shortTermRemainingPercent,
                        isDark: isDark,
                        alpha: itemAlpha
                    )
                    x += ringSize
                    if let percentString = entry.percentString {
                        x += 3.5
                        x += drawText(percentString, at: x)
                    }
                case .concentricRing:
                    let ringCenter = NSPoint(x: x + ringSize / 2.0, y: stripHeight / 2.0)
                    let lineWidth: CGFloat = 2.0
                    let radius = (ringSize - lineWidth) / 2.0 - 0.5
                    drawSingleShortTermRing(
                        center: ringCenter,
                        radius: radius,
                        lineWidth: lineWidth,
                        remainingPercent: entry.item.shortTermRemainingPercent,
                        isDark: isDark,
                        alpha: itemAlpha
                    )
                    x += ringSize
                    if let codeString = entry.codeString {
                        x += 3
                        x += drawText(codeString, at: x)
                    }
                    if let percentString = entry.percentString {
                        x += 3
                        x += drawText(percentString, at: x)
                    }
                }

                if let resetString = entry.resetString {
                    x += 2.5
                    x += drawText(resetString, at: x)
                }
            }

            if let contextString {
                if !measured.isEmpty {
                    drawDivider(centeredInGapStart: x)
                    x += itemGap
                }
                _ = drawText(contextString, at: x)
            }

            return true
        }
        image.isTemplate = useTemplate
        cache.setObject(image, forKey: key)
        return image
    }

    private static func drawSingleShortTermRing(
        center: NSPoint,
        radius: CGFloat,
        lineWidth: CGFloat,
        remainingPercent: Double?,
        isDark: Bool,
        alpha: CGFloat
    ) {
        let trackColor = (isDark ? NSColor.white : NSColor.black)
            .withAlphaComponent((isDark ? 0.24 : 0.20) * alpha)
        if let remainingPercent {
            drawRing(
                center: center,
                radius: radius,
                lineWidth: lineWidth,
                fraction: max(0, min(1, remainingPercent / 100.0)),
                trackColor: trackColor,
                fillColor: innerShortTermNSColor(for: remainingPercent).withAlphaComponent(alpha)
            )
        } else {
            drawTrack(center: center, radius: radius, lineWidth: lineWidth, color: trackColor)
        }
    }

    private static func drawTrack(
        center: NSPoint,
        radius: CGFloat,
        lineWidth: CGFloat,
        color: NSColor
    ) {
        let track = NSBezierPath()
        track.lineWidth = lineWidth
        track.appendArc(
            withCenter: center,
            radius: radius,
            startAngle: 0,
            endAngle: 360,
            clockwise: false
        )
        color.setStroke()
        track.stroke()
    }

    private static func drawRing(
        center: NSPoint,
        radius: CGFloat,
        lineWidth: CGFloat,
        fraction: Double,
        trackColor: NSColor,
        fillColor: NSColor
    ) {
        drawTrack(center: center, radius: radius, lineWidth: lineWidth, color: trackColor)
        guard fraction > 0.001 else { return }

        let arc = NSBezierPath()
        arc.lineWidth = lineWidth
        arc.lineCapStyle = .round
        let startAngle: CGFloat = 90
        let endAngle: CGFloat = startAngle - CGFloat(fraction * 360.0)
        arc.appendArc(
            withCenter: center,
            radius: radius,
            startAngle: startAngle,
            endAngle: endAngle,
            clockwise: true
        )
        fillColor.setStroke()
        arc.stroke()
    }

    private static func outerWeeklyNSColor(for remainingPercent: Double) -> NSColor {
        switch QuotaFormatter.severity(remainingPercent: remainingPercent) {
        case .healthy: return .systemCyan
        case .warning: return .systemOrange
        case .critical: return .systemRed
        }
    }

    private static func innerShortTermNSColor(for remainingPercent: Double) -> NSColor {
        switch QuotaFormatter.severity(remainingPercent: remainingPercent) {
        case .healthy: return .systemGreen
        case .warning: return .systemOrange
        case .critical: return .systemRed
        }
    }
}
