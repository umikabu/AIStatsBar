import Foundation
import os
import XCTest
@testable import AIStatsBarCore

private final class MockCatalogFetcher: CatalogHTTPFetching {
    private let lock = OSAllocatedUnfairLock(initialState: [URL]())
    private let handler: @Sendable (URL) throws -> (data: Data, statusCode: Int)

    init(handler: @escaping @Sendable (URL) throws -> (data: Data, statusCode: Int)) {
        self.handler = handler
    }

    func fetch(url: URL, timeout: TimeInterval) async throws -> (data: Data, statusCode: Int) {
        lock.withLock { $0.append(url) }
        return try handler(url)
    }

    var requestCount: Int {
        lock.withLock { $0.count }
    }
}

final class ParametricCatalogTests: XCTestCase {
    func testBundledCatalogLoadsWithValidSchemaAndCoverage() throws {
        let store = ParametricCatalogStore.shared
        XCTAssertEqual(store.source, .bundled)

        let catalog = store.activeCatalog
        XCTAssertEqual(catalog.schemaVersion, 1)
        XCTAssertEqual(catalog.refreshIntervalDays, 15)
        XCTAssertFalse(catalog.modelPricing.isEmpty)
        XCTAssertFalse(catalog.serviceStatusFeeds.isEmpty)
        XCTAssertNotNil(catalog.statusEndpoint(for: .antigravity))
        XCTAssertNotNil(catalog.statusEndpoint(for: .claude))
        XCTAssertNotNil(catalog.statusEndpoint(for: .codex))
        XCTAssertFalse(catalog.mcpServerDescriptions.isEmpty)
        XCTAssertFalse(catalog.builtInToolDescriptions.isEmpty)
        XCTAssertNotNil(catalog.mcpServerDescription(for: "context-mode"))
        XCTAssertNotNil(catalog.builtInToolDescription(for: "read_file"))
        XCTAssertNoThrow(try catalog.validated())
    }

    func testValidationRejectsUnsafeAndOutOfBoundsPayloads() {
        let base = ParametricCatalogStore.shared.activeCatalog

        let wrongSchema = ParametricCatalog(
            schemaVersion: 2,
            catalogVersion: base.catalogVersion,
            updatedAt: base.updatedAt,
            refreshIntervalDays: base.refreshIntervalDays,
            effortSuffixes: base.effortSuffixes,
            claudeCompaction: base.claudeCompaction,
            providerContextDefaults: base.providerContextDefaults,
            modelContextRules: base.modelContextRules,
            modelPricing: base.modelPricing,
            providerPresets: base.providerPresets,
            providerDisplayNames: base.providerDisplayNames,
            serviceStatusFeeds: base.serviceStatusFeeds
        )
        XCTAssertThrowsError(try wrongSchema.validated())

        let httpPreset = ParametricCatalog(
            schemaVersion: 1,
            catalogVersion: base.catalogVersion,
            updatedAt: base.updatedAt,
            refreshIntervalDays: base.refreshIntervalDays,
            effortSuffixes: base.effortSuffixes,
            claudeCompaction: base.claudeCompaction,
            providerContextDefaults: base.providerContextDefaults,
            modelContextRules: base.modelContextRules,
            modelPricing: base.modelPricing,
            providerPresets: [
                "bad": ProviderPresetConfig(
                    providerID: "bad",
                    endpointURL: "http://insecure.example.com/v1/usage",
                    authHeaderName: "Authorization",
                    authPrefix: "Bearer "
                )
            ],
            providerDisplayNames: base.providerDisplayNames,
            serviceStatusFeeds: base.serviceStatusFeeds
        )
        XCTAssertThrowsError(try httpPreset.validated())

        let credentialPreset = ParametricCatalog(
            schemaVersion: 1,
            catalogVersion: base.catalogVersion,
            updatedAt: base.updatedAt,
            refreshIntervalDays: base.refreshIntervalDays,
            effortSuffixes: base.effortSuffixes,
            claudeCompaction: base.claudeCompaction,
            providerContextDefaults: base.providerContextDefaults,
            modelContextRules: base.modelContextRules,
            modelPricing: base.modelPricing,
            providerPresets: [
                "bad": ProviderPresetConfig(
                    providerID: "bad",
                    endpointURL: "https://user:secret@api.example.com/v1/usage",
                    authHeaderName: "Authorization",
                    authPrefix: "Bearer "
                )
            ],
            providerDisplayNames: base.providerDisplayNames,
            serviceStatusFeeds: base.serviceStatusFeeds
        )
        XCTAssertThrowsError(try credentialPreset.validated())

        let badPrice = ParametricCatalog(
            schemaVersion: 1,
            catalogVersion: base.catalogVersion,
            updatedAt: base.updatedAt,
            refreshIntervalDays: base.refreshIntervalDays,
            effortSuffixes: base.effortSuffixes,
            claudeCompaction: base.claudeCompaction,
            providerContextDefaults: base.providerContextDefaults,
            modelContextRules: base.modelContextRules,
            modelPricing: [
                ModelPricingEntry(
                    id: "bad-price",
                    providerID: "openai",
                    matchPatterns: ["bad-model"],
                    inputPerMillionUSD: -1.0,
                    outputPerMillionUSD: 10.0
                )
            ],
            providerPresets: base.providerPresets,
            providerDisplayNames: base.providerDisplayNames,
            serviceStatusFeeds: base.serviceStatusFeeds
        )
        XCTAssertThrowsError(try badPrice.validated())

        let badContextRule = ParametricCatalog(
            schemaVersion: 1,
            catalogVersion: base.catalogVersion,
            updatedAt: base.updatedAt,
            refreshIntervalDays: base.refreshIntervalDays,
            effortSuffixes: base.effortSuffixes,
            claudeCompaction: base.claudeCompaction,
            providerContextDefaults: base.providerContextDefaults,
            modelContextRules: [
                ModelContextRule(
                    id: "bad-ctx",
                    matchPatterns: ["bad-ctx"],
                    contextWindowTokens: 100_000,
                    compactThresholdTokens: 150_000
                )
            ],
            modelPricing: base.modelPricing,
            providerPresets: base.providerPresets,
            providerDisplayNames: base.providerDisplayNames,
            serviceStatusFeeds: base.serviceStatusFeeds
        )
        XCTAssertThrowsError(try badContextRule.validated())
    }

    func testVersionOrderingAndAntiDowngradeCacheBehavior() throws {
        XCTAssertEqual(
            ParametricCatalog.compareVersions("2026.12.15.1", "2026.12.07.1"),
            .orderedDescending
        )
        XCTAssertEqual(
            ParametricCatalog.compareVersions("2026.12.07.10", "2026.12.07.2"),
            .orderedDescending
        )
        XCTAssertEqual(
            ParametricCatalog.compareVersions("2026.12.07.1", "2026.12.07.1"),
            .orderedSame
        )

        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("CatalogAntiDowngrade-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let suiteName = "aistatsbar.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let base = ParametricCatalogStore.shared.activeCatalog
        let bundledURL = tempDir.appendingPathComponent("bundled.json")
        let cacheURL = tempDir.appendingPathComponent("cache.json")

        let newerBundled = makeCatalog(from: base, version: "2026.12.20.1")
        let staleCache = makeCatalog(from: base, version: "2026.12.01.1")
        try JSONEncoder().encode(newerBundled).write(to: bundledURL)
        try JSONEncoder().encode(staleCache).write(to: cacheURL)

        let storeKeepBundled = ParametricCatalogStore(
            bundledCatalogURL: bundledURL,
            cacheFileURL: cacheURL,
            defaults: defaults
        )
        XCTAssertEqual(storeKeepBundled.source, .bundled)
        XCTAssertEqual(storeKeepBundled.activeCatalog.catalogVersion, "2026.12.20.1")

        let newerCache = makeCatalog(from: base, version: "2026.12.25.1")
        try JSONEncoder().encode(newerCache).write(to: cacheURL)

        let storeAdoptCache = ParametricCatalogStore(
            bundledCatalogURL: bundledURL,
            cacheFileURL: cacheURL,
            defaults: defaults
        )
        XCTAssertEqual(storeAdoptCache.source, .cachedRemote)
        XCTAssertEqual(storeAdoptCache.activeCatalog.catalogVersion, "2026.12.25.1")
    }

    func testModelPricingLookupAndFreeModel() throws {
        let catalog = ParametricCatalogStore.shared.activeCatalog

        let solDotted = try XCTUnwrap(catalog.pricing(forModel: "gpt-6.2-sol"))
        XCTAssertEqual(solDotted.id, "gpt-6-2-sol")
        XCTAssertEqual(solDotted.inputPerMillionUSD, 2.0, accuracy: 0.0001)
        XCTAssertEqual(solDotted.outputPerMillionUSD, 10.0, accuracy: 0.0001)

        let neon = try XCTUnwrap(catalog.pricing(forModel: "gemini-4-neon-xhigh"))
        XCTAssertEqual(neon.id, "gemini-4-neon")
        XCTAssertEqual(neon.inputPerMillionUSD, 3.0, accuracy: 0.0001)
        XCTAssertEqual(neon.outputPerMillionUSD, 15.0, accuracy: 0.0001)

        let glmFlash = try XCTUnwrap(catalog.pricing(forModel: "glm-5-3-flash"))
        XCTAssertEqual(glmFlash.id, "glm-5-3-flash")
        XCTAssertEqual(glmFlash.inputPerMillionUSD, 0.15, accuracy: 0.0001)

        let glmFreeCost = try XCTUnwrap(
            catalog.estimateCostUSD(modelName: "glm-4.7-flash", inputTokens: 1_000_000, cacheReadTokens: 0, outputTokens: 500_000)
        )
        XCTAssertEqual(glmFreeCost, 0.0, accuracy: 0.0001)

        XCTAssertNil(catalog.pricing(forModel: "completely-unknown-local-model"))
    }

    func testConversationCostServiceUsesCatalogFallbackWhenCostSnapshotIsNil() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("ConvCatalogCost-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let sessionDir = tempRoot
            .appendingPathComponent("11111111-2222-3333-4444-555555555555", isDirectory: true)
            .appendingPathComponent(".system_generated/logs", isDirectory: true)
        try fm.createDirectory(at: sessionDir, withIntermediateDirectories: true)

        let nowString = ISO8601DateFormatter().string(from: Date())
        let transcript = """
        {"type":"USER_INPUT","content":"Check pricing fallback","created_at":"\(nowString)"}
        {"type":"PLANNER_RESPONSE","model":"gemini-4-neon-xhigh","input_tokens":1000000,"cache_read_tokens":0,"output_tokens":0,"created_at":"\(nowString)"}
        """
        try Data(transcript.utf8).write(to: sessionDir.appendingPathComponent("transcript.jsonl"))

        let service = ConversationCostService(antigravityBrainDirectory: tempRoot)
        let conversations = await service.fetchConversations(for: .antigravity, costSnapshot: nil)
        XCTAssertEqual(conversations.count, 1)
        // gemini-4-neon catalog input rate is $3.00 / 1M tokens.
        XCTAssertEqual(conversations[0].totalCostUSD ?? -1, 3.00, accuracy: 0.001)
    }

    func testCostSnapshotFillingMissingCostsPricesUnpricedAndPreservesExisting() throws {
        let catalog = ParametricCatalogStore.shared.activeCatalog
        let refDate = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-07T12:00:00Z"))
        let snapshot = ProviderCostSnapshot(
            providerID: .claude,
            todayCostUSD: 12.34,
            todayTokens: 1_200_000,
            last30DaysCostUSD: 12.34,
            last30DaysTokens: 1_200_000,
            allTimeCostUSD: 12.34,
            allTimeTokens: 1_200_000,
            daily: [
                DailyCostEntry(
                    date: "2026-12-07",
                    totalTokens: 1_200_000,
                    totalCostUSD: 12.34,
                    modelBreakdowns: [
                        ModelCostBreakdown(modelName: "claude-opus-5-5", totalTokens: 1_000_000, costUSD: 12.34),
                        ModelCostBreakdown(modelName: "glm-5.3", totalTokens: 100_000, costUSD: nil),
                        ModelCostBreakdown(modelName: "unknown-private-model", totalTokens: 100_000, costUSD: nil)
                    ]
                )
            ]
        )

        let enriched = snapshot.fillingMissingCosts(using: catalog, referenceDate: refDate)
        let breakdowns = try XCTUnwrap(enriched.daily.first?.modelBreakdowns)
        XCTAssertEqual(breakdowns[0].costUSD ?? -1, 12.34, accuracy: 0.0001)
        let glmEstimated = try XCTUnwrap(breakdowns[1].costUSD)
        XCTAssertGreaterThan(glmEstimated, 0.10)
        XCTAssertNil(breakdowns[2].costUSD)
        XCTAssertEqual(enriched.todayCostUSD ?? -1, 12.34 + glmEstimated, accuracy: 0.001)
        XCTAssertEqual(enriched.last30DaysCostUSD ?? -1, 12.34 + glmEstimated, accuracy: 0.001)
    }

    func testRemoteOTARefresh15DayCadenceAndAtomic0600Cache() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("CatalogOTA-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let suiteName = "aistatsbar.ota.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let base = ParametricCatalogStore.shared.activeCatalog
        let bundledURL = tempDir.appendingPathComponent("bundled.json")
        let cacheURL = tempDir.appendingPathComponent("cache.json")
        try JSONEncoder().encode(makeCatalog(from: base, version: "2026.12.07.1")).write(to: bundledURL)

        let remotePayload = try JSONEncoder().encode(makeCatalog(from: base, version: "2026.12.22.1"))
        let fetcher = MockCatalogFetcher { _ in
            (data: remotePayload, statusCode: 200)
        }

        let store = ParametricCatalogStore(
            bundledCatalogURL: bundledURL,
            cacheFileURL: cacheURL,
            remoteCatalogURL: URL(string: "https://raw.githubusercontent.com/umikabu/AIStatsBar/main/Sources/AIStatsBarCore/Resources/catalog.json")!,
            fetcher: fetcher,
            defaults: defaults
        )

        let t0 = Date(timeIntervalSince1970: 1_796_640_000)
        let first = await store.refreshFromRemoteIfDue(now: t0)
        XCTAssertTrue(first.updated)
        XCTAssertFalse(first.skippedBecauseNotDue)
        XCTAssertEqual(first.source, .cachedRemote)
        XCTAssertEqual(store.activeCatalog.catalogVersion, "2026.12.22.1")
        XCTAssertEqual(fetcher.requestCount, 1)

        let attrs = try fm.attributesOfItem(atPath: cacheURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(perms, 0o600)

        let tenDaysLater = t0.addingTimeInterval(10 * 86_400)
        let skipped = await store.refreshFromRemoteIfDue(now: tenDaysLater)
        XCTAssertFalse(skipped.updated)
        XCTAssertTrue(skipped.skippedBecauseNotDue)
        XCTAssertEqual(fetcher.requestCount, 1)

        let fifteenDaysLater = t0.addingTimeInterval(15 * 86_400 + 5)
        let dueAgain = await store.refreshFromRemoteIfDue(now: fifteenDaysLater)
        XCTAssertFalse(dueAgain.skippedBecauseNotDue)
        XCTAssertEqual(fetcher.requestCount, 2)
    }

    func testAppUpdateServiceSemVerValidationAndCadence() async throws {
        XCTAssertGreaterThan(try XCTUnwrap(AppSemVer(parsing: "v1.0.0")), try XCTUnwrap(AppSemVer(parsing: "0.1.0-beta.2")))
        XCTAssertGreaterThan(try XCTUnwrap(AppSemVer(parsing: "1.0.1")), try XCTUnwrap(AppSemVer(parsing: "1.0.0")))
        XCTAssertGreaterThan(try XCTUnwrap(AppSemVer(parsing: "1.0.0")), try XCTUnwrap(AppSemVer(parsing: "1.0.0-rc.1")))

        let suiteName = "aistatsbar.update.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let validReleaseJSON = """
        {
          "tag_name": "v1.1.0",
          "html_url": "https://github.com/umikabu/AIStatsBar/releases/tag/v1.1.0",
          "body": "## Highlights\\nAdded Gemini 4.5 pricing and DMG updater.",
          "draft": false,
          "prerelease": false,
          "published_at": "2026-12-22T10:00:00Z"
        }
        """
        let fetcher = MockCatalogFetcher { _ in
            (data: Data(validReleaseJSON.utf8), statusCode: 200)
        }
        let service = AppUpdateService(
            currentVersion: "1.0.0",
            releasesAPIURL: AppUpdateService.defaultReleasesAPIURL,
            fetcher: fetcher,
            defaults: defaults,
            checkIntervalDays: 15
        )

        let t0 = Date(timeIntervalSince1970: 1_796_640_000)
        let dueResult = await service.checkIfDue(now: t0)
        guard case .updateAvailable(let info) = dueResult else {
            return XCTFail("Expected .updateAvailable, got \(String(describing: dueResult))")
        }
        XCTAssertEqual(info.currentVersion, "1.0.0")
        XCTAssertEqual(info.latestVersion, "1.1.0")
        XCTAssertEqual(info.releaseURL.host, "github.com")
        XCTAssertEqual(fetcher.requestCount, 1)

        // Not due again after 7 days
        let skipped = await service.checkIfDue(now: t0.addingTimeInterval(7 * 86_400))
        XCTAssertNil(skipped)
        XCTAssertEqual(fetcher.requestCount, 1)

        // Rejects non-GitHub release URLs
        let evilReleaseJSON = """
        {
          "tag_name": "v2.0.0",
          "html_url": "https://evil.example/AIStatsBar.dmg",
          "draft": false,
          "prerelease": false
        }
        """
        let evilService = AppUpdateService(
            currentVersion: "1.0.0",
            fetcher: MockCatalogFetcher { _ in (data: Data(evilReleaseJSON.utf8), statusCode: 200) },
            defaults: defaults
        )
        let evilResult = await evilService.checkNow(now: t0)
        guard case .failed = evilResult else {
            return XCTFail("Expected .failed for untrusted release host, got \(evilResult)")
        }

        // Ignores drafts / prereleases
        let prereleaseJSON = """
        {
          "tag_name": "v1.2.0-rc.1",
          "html_url": "https://github.com/umikabu/AIStatsBar/releases/tag/v1.2.0-rc.1",
          "draft": false,
          "prerelease": true
        }
        """
        let preService = AppUpdateService(
            currentVersion: "1.0.0",
            fetcher: MockCatalogFetcher { _ in (data: Data(prereleaseJSON.utf8), statusCode: 200) },
            defaults: defaults
        )
        let preResult = await preService.checkNow(now: t0)
        guard case .upToDate = preResult else {
            return XCTFail("Expected .upToDate when latest is prerelease, got \(preResult)")
        }
    }

    func testCatalogBackwardCompatibilityAndDescriptionValidation() throws {
        let base = ParametricCatalogStore.shared.activeCatalog
        let encoded = try JSONEncoder().encode(base)
        var rawDict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        rawDict.removeValue(forKey: "mcpServerDescriptions")
        rawDict.removeValue(forKey: "builtInToolDescriptions")

        let legacyData = try JSONSerialization.data(withJSONObject: rawDict)
        let decodedLegacy = try JSONDecoder().decode(ParametricCatalog.self, from: legacyData)
        XCTAssertTrue(decodedLegacy.mcpServerDescriptions.isEmpty)
        XCTAssertTrue(decodedLegacy.builtInToolDescriptions.isEmpty)
        XCTAssertNoThrow(try decodedLegacy.validated())

        let emptyServerDesc = ParametricCatalog(
            schemaVersion: 1,
            catalogVersion: base.catalogVersion,
            updatedAt: base.updatedAt,
            refreshIntervalDays: base.refreshIntervalDays,
            effortSuffixes: base.effortSuffixes,
            claudeCompaction: base.claudeCompaction,
            providerContextDefaults: base.providerContextDefaults,
            modelContextRules: base.modelContextRules,
            modelPricing: base.modelPricing,
            providerPresets: base.providerPresets,
            providerDisplayNames: base.providerDisplayNames,
            serviceStatusFeeds: base.serviceStatusFeeds,
            mcpServerDescriptions: ["demo": "   "]
        )
        XCTAssertThrowsError(try emptyServerDesc.validated())

        let oversizedToolDesc = ParametricCatalog(
            schemaVersion: 1,
            catalogVersion: base.catalogVersion,
            updatedAt: base.updatedAt,
            refreshIntervalDays: base.refreshIntervalDays,
            effortSuffixes: base.effortSuffixes,
            claudeCompaction: base.claudeCompaction,
            providerContextDefaults: base.providerContextDefaults,
            modelContextRules: base.modelContextRules,
            modelPricing: base.modelPricing,
            providerPresets: base.providerPresets,
            providerDisplayNames: base.providerDisplayNames,
            serviceStatusFeeds: base.serviceStatusFeeds,
            builtInToolDescriptions: ["bash": String(repeating: "a", count: 281)]
        )
        XCTAssertThrowsError(try oversizedToolDesc.validated())
    }

    private func makeCatalog(from base: ParametricCatalog, version: String) -> ParametricCatalog {
        ParametricCatalog(
            schemaVersion: base.schemaVersion,
            catalogVersion: version,
            updatedAt: base.updatedAt,
            refreshIntervalDays: base.refreshIntervalDays,
            notes: base.notes,
            effortSuffixes: base.effortSuffixes,
            claudeCompaction: base.claudeCompaction,
            providerContextDefaults: base.providerContextDefaults,
            modelContextRules: base.modelContextRules,
            modelPricing: base.modelPricing,
            providerPresets: base.providerPresets,
            providerDisplayNames: base.providerDisplayNames,
            serviceStatusFeeds: base.serviceStatusFeeds,
            mcpServerDescriptions: base.mcpServerDescriptions,
            builtInToolDescriptions: base.builtInToolDescriptions
        )
    }
}
