import AppKit
import Foundation
import SwiftUI
import AIStatsBarCore

/// High-contrast 12-color palette adapting dynamically between Light and Dark Mode
/// for differentiating models and tools in stacked charts, filter pills, and breakdown rows.
enum ModelColorPalette {
    private static func dynamicSwatch(
        dark: (Double, Double, Double),
        light: (Double, Double, Double)
    ) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let rgb = isDark ? dark : light
                return NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1.0)
            }
        )
    }

    static let swatches: [Color] = [
        dynamicSwatch(dark: (0.902, 0.455, 0.306), light: (0.780, 0.290, 0.130)), // Terracotta
        dynamicSwatch(dark: (0.925, 0.678, 0.220), light: (0.720, 0.440, 0.000)), // Amber gold
        dynamicSwatch(dark: (0.255, 0.569, 0.961), light: (0.110, 0.410, 0.850)), // Electric blue
        dynamicSwatch(dark: (0.176, 0.745, 0.557), light: (0.040, 0.520, 0.360)), // Emerald
        dynamicSwatch(dark: (0.624, 0.439, 0.961), light: (0.450, 0.270, 0.800)), // Violet
        dynamicSwatch(dark: (0.914, 0.369, 0.580), light: (0.760, 0.190, 0.430)), // Rose pink
        dynamicSwatch(dark: (0.165, 0.725, 0.835), light: (0.020, 0.470, 0.600)), // Cyan
        dynamicSwatch(dark: (0.576, 0.776, 0.275), light: (0.310, 0.520, 0.060)), // Olive / Lime
        dynamicSwatch(dark: (0.960, 0.520, 0.560), light: (0.760, 0.240, 0.300)), // Coral
        dynamicSwatch(dark: (0.420, 0.780, 0.880), light: (0.140, 0.480, 0.680)), // Sky
        dynamicSwatch(dark: (0.780, 0.560, 0.940), light: (0.550, 0.280, 0.720)), // Lavender
        dynamicSwatch(dark: (0.860, 0.640, 0.420), light: (0.620, 0.390, 0.160))  // Bronze
    ]

    /// Assigns non-colliding colors sequentially by sorted model rank, with a deterministic fallback beyond palette size.
    static func colorMap(for models: [AggregatedModelCost]) -> [String: Color] {
        colorMap(forNames: models.map(\.modelName))
    }

    /// Assigns non-colliding colors sequentially for any ordered list of series names (e.g. models or MCP servers).
    static func colorMap(forNames names: [String]) -> [String: Color] {
        var map: [String: Color] = [:]
        map.reserveCapacity(names.count)
        for (index, name) in names.enumerated() {
            let key = name.lowercased()
            if map[key] == nil {
                map[key] = color(at: index, modelName: key)
            }
        }
        return map
    }

    static func color(for modelName: String, in map: [String: Color]) -> Color {
        if let mapped = map[modelName.lowercased()] ?? map[modelName] {
            return mapped
        }
        return fallbackColor(for: modelName.lowercased())
    }

    private static func color(at index: Int, modelName: String) -> Color {
        if index < swatches.count {
            return swatches[index]
        }
        return fallbackColor(for: modelName)
    }

    private static func fallbackColor(for modelName: String) -> Color {
        var hash: UInt64 = 5381
        for byte in modelName.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        let overflowCount = max(1, swatches.count - 8)
        let offset = 8 + Int(hash % UInt64(overflowCount))
        return swatches[min(swatches.count - 1, offset)]
    }
}
