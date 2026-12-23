import XCTest
@testable import AIStatsBarCore

final class BuiltInProviderCatalogTests: XCTestCase {
    func testBuiltInCatalogHasUniqueIDsNonEmptyNamesAndValidDirectPresets() {
        let items = BuiltInProviderCatalog.all
        XCTAssertFalse(items.isEmpty)

        let uniqueIDs = Set(items.map(\.id))
        XCTAssertEqual(uniqueIDs.count, items.count)

        for item in items {
            XCTAssertFalse(item.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertFalse(item.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let preset = item.directAPIPreset {
                XCTAssertEqual(preset.defaultProviderID, item.providerID)
            }
        }
    }

    func testDetectsLocalCLIsAndHomeDirectoriesWithoutCodexBarDependency() throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("BuiltInCatalogTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempHome) }

        try fm.createDirectory(
            at: tempHome.appendingPathComponent(".claude/projects", isDirectory: true),
            withIntermediateDirectories: true
        )
        try fm.createDirectory(
            at: tempHome.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true),
            withIntermediateDirectories: true
        )

        let detections = BuiltInProviderCatalog.detectLocalEnvironment(
            homeDirectory: tempHome,
            executableResolver: { binary in
                switch binary {
                case "agy", "codex":
                    return "/usr/local/bin/\(binary)"
                default:
                    return nil
                }
            }
        )

        XCTAssertEqual(detections[.antigravity], BuiltInProviderDetection(isCLIInstalled: true, hasLocalData: true))
        XCTAssertEqual(detections[.claude], BuiltInProviderDetection(isCLIInstalled: false, hasLocalData: true))
        XCTAssertEqual(detections[.codex], BuiltInProviderDetection(isCLIInstalled: true, hasLocalData: false))
        XCTAssertEqual(detections[.gemini], BuiltInProviderDetection(isCLIInstalled: false, hasLocalData: false))
        XCTAssertTrue(detections[.claude]?.isDetectedLocally ?? false)
        XCTAssertFalse(detections[.gemini]?.isDetectedLocally ?? true)
    }
}
