#if DEBUG
import AppKit
import Foundation
import SwiftUI
import AIStatsBarCore

/// Offscreen Retina showcase screenshot generator using completely anonymized demo fixtures.
@MainActor
enum ShowcaseRenderer {
    private final class InMemorySecretStore: SecretStoring, @unchecked Sendable {
        func save(secret: String, forKey key: String) throws {}
        func load(forKey key: String) throws -> String? { nil }
        func delete(forKey key: String) throws {}
    }

    static func renderAll(to outputDirectory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let suiteName = "com.umikabu.aistatsbar.showcase.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            throw NSError(domain: "ShowcaseRenderer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create ephemeral UserDefaults"])
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = UsageStore(
            adapters: [],
            secretStore: InMemorySecretStore(),
            defaults: defaults
        )
        populateDemoState(into: store)

        // 1. Popover All-tab Dark & Light
        try renderWindowView(
            MenuBarPopoverView(store: store),
            width: 480,
            minHeight: 780,
            maxHeight: 840,
            colorScheme: .dark,
            outputURL: outputDirectory.appendingPathComponent("popover-all-dark.png")
        )

        try renderWindowView(
            MenuBarPopoverView(store: store),
            width: 480,
            minHeight: 780,
            maxHeight: 840,
            colorScheme: .light,
            outputURL: outputDirectory.appendingPathComponent("popover-all-light.png")
        )

        // 2. Provider Cost Analytics Side Panel (Claude, Day Cost)
        let costModel = ProviderDetailPanelModel()
        costModel.setProvider(.claude)
        costModel.metricMode = .cost
        costModel.period = .day
        try renderWindowView(
            ProviderDetailPanelView(
                store: store,
                model: costModel,
                onHoverChanged: { _ in },
                onHeightChanged: { _ in }
            ),
            width: ProviderDetailPanelView.panelWidth,
            minHeight: 540,
            maxHeight: ProviderDetailPanelView.maxPanelHeight,
            colorScheme: .dark,
            outputURL: outputDirectory.appendingPathComponent("cost-analytics-dark.png")
        )

        // 3. MCP & Built-in Tools Detail Panel
        let mcpModel = MCPDetailPanelModel()
        mcpModel.toolScope = .all
        mcpModel.granularity = .day
        try renderWindowView(
            MCPDetailPanelView(
                store: store,
                model: mcpModel,
                onHoverChanged: { _ in },
                onHeightChanged: { _ in }
            ),
            width: MCPDetailPanelView.panelWidth,
            minHeight: 540,
            maxHeight: MCPDetailPanelView.maxPanelHeight,
            colorScheme: .dark,
            outputURL: outputDirectory.appendingPathComponent("mcp-hub-dark.png")
        )

        // 4. Source Control Hub & Branch DAG Panel
        let scModel = SourceControlDetailPanelModel()
        scModel.selectedRepoPath = "/Users/developer/workspace/AIStatsBar"
        try renderWindowView(
            SourceControlDetailPanelView(
                store: store,
                model: scModel,
                onHoverChanged: { _ in },
                onHeightChanged: { _ in }
            ),
            width: SourceControlDetailPanelView.panelWidth,
            minHeight: 540,
            maxHeight: SourceControlDetailPanelView.maxPanelHeight,
            colorScheme: .dark,
            outputURL: outputDirectory.appendingPathComponent("source-control-dark.png")
        )

        // 5. Menu Bar Multi-Provider 5h Strip (Dark & Light)
        let presentation = store.menuBarPresentation
        let darkStrip = MenuBarIconRenderer.multiProviderStripImage(
            items: presentation.multiProviderItems,
            iconStyle: .logoAndRing,
            contextLabelText: presentation.contextLabelText,
            colorScheme: .dark
        )
        try writeRetinaPNG(from: darkStrip, scale: 3, to: outputDirectory.appendingPathComponent("menubar-strip-dark.png"))

        let lightStrip = MenuBarIconRenderer.multiProviderStripImage(
            items: presentation.multiProviderItems,
            iconStyle: .logoAndRing,
            contextLabelText: presentation.contextLabelText,
            colorScheme: .light
        )
        try writeRetinaPNG(from: lightStrip, scale: 3, to: outputDirectory.appendingPathComponent("menubar-strip-light.png"))

        try renderOnboarding(store: store, to: outputDirectory)

        defaults.removePersistentDomain(forName: "com.umikabu.aistatsbar.showcase.boot")
    }

    private static func renderOnboarding(store: UsageStore, to outputDirectory: URL) throws {
        let documents = ProtectedFolder(id: "documents", title: "Documents", path: "/Users/developer/Documents")
        let desktop = ProtectedFolder(id: "desktop", title: "Desktop", path: "/Users/developer/Desktop")
        store.permissions.setDemoState(
            folders: [.init(folder: documents, state: .granted), .init(folder: desktop, state: .notAsked)],
            keychain: .needed
        )
        for (index, name) in ["welcome", "permissions", "done"].enumerated() {
            for scheme in [ColorScheme.dark, .light] {
                try renderWindowView(
                    OnboardingView(store: store, steps: OnboardingStep.allCases, index: index, close: {}),
                    width: OnboardingWindow.size.width,
                    minHeight: OnboardingWindow.size.height,
                    maxHeight: OnboardingWindow.size.height,
                    colorScheme: scheme,
                    outputURL: outputDirectory
                        .appendingPathComponent("onboarding-\(name)-\(scheme == .dark ? "dark" : "light").png")
                )
            }
        }
    }

    private static func renderWindowView<Content: View>(
        _ content: Content,
        width: CGFloat,
        minHeight: CGFloat,
        maxHeight: CGFloat,
        colorScheme: ColorScheme,
        outputURL: URL
    ) throws {
        let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        NSApp.appearance = appearance
        defer { NSApp.appearance = nil }

        let wrapped = ShowcaseSurfaceBackdrop(colorScheme: colorScheme) {
            content
        }
        .preferredColorScheme(colorScheme)
        .frame(width: width)

        let hostingView = NSHostingView(rootView: wrapped)
        hostingView.sizingOptions = [.intrinsicContentSize]
        hostingView.appearance = appearance
        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: maxHeight)

        let window = NSWindow(
            contentRect: NSRect(x: -12000, y: -12000, width: width, height: maxHeight),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.appearance = appearance
        window.contentView = hostingView
        window.orderFrontRegardless()

        // Let SwiftUI settle internal preference-measured ScrollView heights & Canvas layers.
        for _ in 0..<6 {
            hostingView.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.12))
        }

        let measuredSize = hostingView.fittingSize
        let finalHeight = min(maxHeight, max(minHeight, ceil(measuredSize.height)))
        let finalSize = NSSize(width: width, height: finalHeight)
        window.setContentSize(finalSize)
        hostingView.frame = NSRect(origin: .zero, size: finalSize)

        for _ in 0..<3 {
            hostingView.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        }
        hostingView.displayIfNeeded()

        let scale = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(finalSize.width) * scale,
            pixelsHigh: Int(finalSize.height) * scale,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            window.orderOut(nil)
            throw NSError(domain: "ShowcaseRenderer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not allocate bitmap rep"])
        }
        rep.size = finalSize

        hostingView.cacheDisplay(in: NSRect(origin: .zero, size: finalSize), to: rep)
        window.orderOut(nil)

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "ShowcaseRenderer", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not encode PNG"])
        }
        try pngData.write(to: outputURL, options: .atomic)
    }

    private static func writeRetinaPNG(from image: NSImage, scale: Int, to url: URL) throws {
        let size = image.size
        let pixelsW = max(1, Int(ceil(size.width)) * scale)
        let pixelsH = max(1, Int(ceil(size.height)) * scale)

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelsW,
            pixelsHigh: pixelsH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "ShowcaseRenderer", code: 4, userInfo: [NSLocalizedDescriptionKey: "Could not allocate strip bitmap rep"])
        }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.imageInterpolation = .high
            image.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1.0)
        }
        NSGraphicsContext.restoreGraphicsState()

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "ShowcaseRenderer", code: 5, userInfo: [NSLocalizedDescriptionKey: "Could not encode strip PNG"])
        }
        try pngData.write(to: url, options: .atomic)
    }

    // MARK: - Anonymized Showcase Fixtures

    private static func populateDemoState(into store: UsageStore) {
        let now = Date()
        let calendar = Calendar.current

        let snapshots: [ProviderQuotaSnapshot] = [
            ProviderQuotaSnapshot(
                providerID: .antigravity,
                displayName: "Antigravity",
                accountEmail: "dev@umikabu.dev",
                planName: "Ultra",
                source: "cli",
                rateWindows: [
                    RateWindow(
                        id: "gemini-5h",
                        title: "Gemini 5-Hour",
                        usedPercent: 18,
                        windowMinutes: 300,
                        resetsAt: now.addingTimeInterval(3 * 3600 + 22 * 60)
                    ),
                    RateWindow(
                        id: "gemini-weekly",
                        title: "Gemini Weekly",
                        usedPercent: 24,
                        windowMinutes: 10_080,
                        resetsAt: now.addingTimeInterval(4 * 86_400 + 11 * 3600)
                    ),
                    RateWindow(
                        id: "3p-5h",
                        title: "Claude & GPT 5-Hour",
                        usedPercent: 48,
                        windowMinutes: 300,
                        resetsAt: now.addingTimeInterval(2 * 3600 + 40 * 60)
                    ),
                    RateWindow(
                        id: "3p-weekly",
                        title: "Claude & GPT Weekly",
                        usedPercent: 34,
                        windowMinutes: 10_080,
                        resetsAt: now.addingTimeInterval(4 * 86_400 + 11 * 3600)
                    )
                ],
                updatedAt: now.addingTimeInterval(-35),
                status: .ok,
                accountKey: "dev@umikabu.dev",
                accountSourceKind: .primary,
                isActiveAccount: true
            ),
            ProviderQuotaSnapshot(
                providerID: .claude,
                displayName: "Claude",
                accountEmail: nil,
                planName: "Max 20x",
                source: "oauth",
                rateWindows: [
                    RateWindow(
                        id: "claude-5h",
                        title: "5-Hour Session",
                        usedPercent: 32,
                        windowMinutes: 300,
                        resetsAt: now.addingTimeInterval(3 * 3600 + 14 * 60)
                    ),
                    RateWindow(
                        id: "claude-weekly",
                        title: "Weekly",
                        usedPercent: 19,
                        windowMinutes: 10_080,
                        resetsAt: now.addingTimeInterval(5 * 86_400 + 6 * 3600)
                    )
                ],
                updatedAt: now.addingTimeInterval(-30),
                status: .ok,
                accountKey: "personal",
                accountLabel: "Personal",
                accountSourceKind: .managedCLIProfile,
                isActiveAccount: true
            ),
            ProviderQuotaSnapshot(
                providerID: .claude,
                displayName: "Claude",
                accountEmail: "team@umikabu.dev",
                planName: "Team",
                source: "oauth",
                rateWindows: [
                    RateWindow(
                        id: "claude-5h-work",
                        title: "5-Hour Session",
                        usedPercent: 14,
                        windowMinutes: 300,
                        resetsAt: now.addingTimeInterval(4 * 3600 + 5 * 60)
                    ),
                    RateWindow(
                        id: "claude-weekly-work",
                        title: "Weekly",
                        usedPercent: 28,
                        windowMinutes: 10_080,
                        resetsAt: now.addingTimeInterval(4 * 86_400 + 18 * 3600)
                    )
                ],
                updatedAt: now.addingTimeInterval(-42),
                status: .ok,
                accountKey: "work",
                accountLabel: "Work",
                accountSourceKind: .managedCLIProfile,
                isActiveAccount: false
            ),
            ProviderQuotaSnapshot(
                providerID: .codex,
                displayName: "Codex",
                accountEmail: "dev@umikabu.dev",
                planName: "Pro",
                source: "cli",
                rateWindows: [
                    RateWindow(
                        id: "codex-5h",
                        title: "5-Hour",
                        usedPercent: 15,
                        windowMinutes: 300,
                        resetsAt: now.addingTimeInterval(4 * 3600 + 12 * 60)
                    ),
                    RateWindow(
                        id: "codex-weekly",
                        title: "Weekly",
                        usedPercent: 28,
                        windowMinutes: 10_080,
                        resetsAt: now.addingTimeInterval(3 * 86_400 + 9 * 3600)
                    )
                ],
                updatedAt: now.addingTimeInterval(-28),
                status: .ok,
                accountKey: "dev@umikabu.dev",
                accountSourceKind: .primary,
                isActiveAccount: true
            ),
            ProviderQuotaSnapshot(
                providerID: .zai,
                displayName: "Z.AI",
                planName: "GLM Coding Pro",
                source: "api",
                rateWindows: [
                    RateWindow(
                        id: "zai-5h",
                        title: "5-Hour Prompts",
                        usedPercent: 9,
                        windowMinutes: 300,
                        resetsAt: now.addingTimeInterval(4 * 3600 + 38 * 60)
                    ),
                    RateWindow(
                        id: "zai-mcp",
                        title: "Monthly MCP",
                        usedPercent: 12,
                        windowMinutes: 43_200,
                        resetsAt: now.addingTimeInterval(18 * 86_400)
                    )
                ],
                updatedAt: now.addingTimeInterval(-24),
                status: .ok,
                accountKey: "zai-primary",
                accountSourceKind: .customKeychain,
                isActiveAccount: true
            )
        ]

        // 30-day realistic daily cost timelines
        let claudeDaily = buildDemoDailyCosts(
            endingOn: now,
            calendar: calendar,
            weights: [
                12.4, 15.8, 9.6, 19.2, 22.4, 11.0, 7.8, 17.5, 21.8, 16.4,
                25.2, 14.9, 20.1, 18.7, 13.5, 16.2, 18.4, 24.1, 14.2, 29.8,
                34.5, 12.6, 8.9, 26.4, 31.2, 22.7, 38.6, 19.5, 27.9, 24.6
            ],
            models: [
                ("claude-opus-4-6", 0.56, 3_600_000),
                ("claude-sonnet-4-6", 0.31, 4_900_000),
                ("claude-haiku-4-5", 0.13, 2_800_000)
            ]
        )
        let agyDaily = buildDemoDailyCosts(
            endingOn: now,
            calendar: calendar,
            weights: [
                7.2, 9.4, 6.8, 11.5, 13.2, 5.9, 4.8, 10.6, 14.1, 9.8,
                15.2, 11.4, 13.0, 10.2, 8.6, 11.9, 9.2, 12.5, 11.1, 16.4,
                14.8, 7.3, 6.2, 15.9, 19.4, 13.8, 21.0, 14.2, 16.8, 13.5
            ],
            models: [
                ("gemini-3-pro", 0.52, 5_100_000),
                ("claude-opus-4-6", 0.34, 1_900_000),
                ("gemini-3-flash", 0.14, 6_400_000)
            ]
        )
        let codexDaily = buildDemoDailyCosts(
            endingOn: now,
            calendar: calendar,
            weights: [
                4.2, 5.8, 3.9, 7.4, 8.1, 3.6, 2.9, 6.8, 9.2, 6.1,
                10.4, 7.2, 8.5, 6.9, 5.4, 7.8, 6.4, 8.8, 5.2, 11.0,
                9.5, 4.1, 3.8, 10.2, 12.4, 8.6, 13.1, 7.9, 11.4, 9.8
            ],
            models: [
                ("gpt-5.4-codex", 0.72, 4_300_000),
                ("gpt-5.4-mini", 0.28, 3_700_000)
            ]
        )

        let claudeCost = ProviderCostSnapshot(
            providerID: .claude,
            source: "local",
            currencyCode: "USD",
            historyDays: 30,
            historyLabel: "Last 30 days",
            todayCostUSD: 24.60,
            todayTokens: 18_400_000,
            last30DaysCostUSD: 333.60,
            last30DaysTokens: 326_400_000,
            allTimeCostUSD: 842.10,
            allTimeTokens: 890_000_000,
            daily: claudeDaily,
            projects: [
                ProjectCostSummary(name: "AIStatsBar", path: "/Users/developer/workspace/AIStatsBar", totalCostUSD: 148.20, totalTokens: 142_000_000),
                ProjectCostSummary(name: "nova-engine", path: "/Users/developer/workspace/nova-engine", totalCostUSD: 112.40, totalTokens: 108_200_000),
                ProjectCostSummary(name: "atlas-cli", path: "/Users/developer/workspace/atlas-cli", totalCostUSD: 73.00, totalTokens: 76_200_000)
            ],
            coverage: CostCoverage(priced: 14, estimated: 0, unpriced: 0, unmetered: 0),
            updatedAt: now
        )

        let agyCost = ProviderCostSnapshot(
            providerID: .antigravity,
            source: "local",
            currencyCode: "USD",
            historyDays: 30,
            historyLabel: "Last 30 days",
            todayCostUSD: 13.50,
            todayTokens: 16_800_000,
            last30DaysCostUSD: 182.10,
            last30DaysTokens: 214_500_000,
            allTimeCostUSD: 412.80,
            allTimeTokens: 510_000_000,
            daily: agyDaily,
            projects: [
                ProjectCostSummary(name: "AIStatsBar", path: "/Users/developer/workspace/AIStatsBar", totalCostUSD: 118.40, totalTokens: 138_000_000),
                ProjectCostSummary(name: "nova-engine", path: "/Users/developer/workspace/nova-engine", totalCostUSD: 63.70, totalTokens: 76_500_000)
            ],
            coverage: CostCoverage(priced: 14, estimated: 0, unpriced: 0, unmetered: 0),
            updatedAt: now
        )

        let codexCost = ProviderCostSnapshot(
            providerID: .codex,
            source: "local",
            currencyCode: "USD",
            historyDays: 30,
            historyLabel: "Last 30 days",
            todayCostUSD: 9.80,
            todayTokens: 11_200_000,
            last30DaysCostUSD: 122.20,
            last30DaysTokens: 148_000_000,
            allTimeCostUSD: 295.40,
            allTimeTokens: 340_000_000,
            daily: codexDaily,
            projects: [
                ProjectCostSummary(name: "nova-engine", path: "/Users/developer/workspace/nova-engine", totalCostUSD: 78.90, totalTokens: 96_000_000),
                ProjectCostSummary(name: "atlas-cli", path: "/Users/developer/workspace/atlas-cli", totalCostUSD: 43.30, totalTokens: 52_000_000)
            ],
            coverage: CostCoverage(priced: 14, estimated: 0, unpriced: 0, unmetered: 0),
            updatedAt: now
        )

        let conversations: [ProviderID: [ConversationCostSummary]] = [
            .claude: [
                ConversationCostSummary(
                    id: "conv-1",
                    providerID: .claude,
                    title: "Refactor Liquid Glass side panel geometry",
                    projectName: "AIStatsBar",
                    primaryModel: "claude-opus-4-6",
                    modelsUsed: ["claude-opus-4-6", "claude-sonnet-4-6"],
                    totalCostUSD: 8.42,
                    totalTokens: 4_850_000,
                    requestCount: 42,
                    updatedAt: now.addingTimeInterval(-180)
                ),
                ConversationCostSummary(
                    id: "conv-2",
                    providerID: .claude,
                    title: "Implement branch DAG topological lane layout",
                    projectName: "AIStatsBar",
                    primaryModel: "claude-sonnet-4-6",
                    modelsUsed: ["claude-sonnet-4-6"],
                    totalCostUSD: 4.18,
                    totalTokens: 3_120_000,
                    requestCount: 28,
                    updatedAt: now.addingTimeInterval(-3600)
                )
            ]
        ]

        let sessions: [SessionContextSnapshot] = [
            SessionContextSnapshot(
                providerID: .claude,
                sessionID: "sess-aistatsbar",
                title: "AIStatsBar",
                modelName: "claude-opus-4-6",
                usedTokens: 218_400,
                contextWindowTokens: 1_000_000,
                compactThresholdTokens: 367_000,
                isWindowEstimated: false,
                isCompactCalibrated: true,
                updatedAt: now.addingTimeInterval(-45),
                isLive: true,
                subagents: [
                    SessionContextSnapshot(
                        providerID: .claude,
                        sessionID: "sub-explorer",
                        title: "Verify glass panel tests",
                        modelName: "claude-haiku-4-5",
                        usedTokens: 42_000,
                        contextWindowTokens: 200_000,
                        compactThresholdTokens: 167_000,
                        isWindowEstimated: true,
                        isCompactCalibrated: false,
                        updatedAt: now.addingTimeInterval(-18),
                        isLive: true,
                        parentSessionID: "sess-aistatsbar",
                        agentRole: "Explore",
                        isRunning: true
                    )
                ]
            ),
            SessionContextSnapshot(
                providerID: .antigravity,
                sessionID: "sess-nova",
                title: "nova-engine",
                modelName: "gemini-3-pro",
                usedTokens: 312_000,
                contextWindowTokens: 1_000_000,
                compactThresholdTokens: 540_000,
                isWindowEstimated: false,
                isCompactCalibrated: true,
                updatedAt: now.addingTimeInterval(-90),
                isLive: true
            )
        ]

        let mcpSummaries = buildDemoMCPSummaries(endingOn: now, calendar: calendar)
        let gitRepositories = buildDemoGitRepositories(now: now)
        let commitStats: [String: GitCommitStats] = [
            "/Users/developer/workspace/AIStatsBar:746ce3a9c81f": GitCommitStats(filesChanged: 6, insertions: 184, deletions: 42)
        ]

        let statuses: [ProviderID: ProviderServiceStatus] = [
            .antigravity: ProviderServiceStatus(
                providerID: .antigravity,
                overallState: .operational,
                statusDescription: "All systems operational",
                components: [
                    ServiceStatusComponent(id: "gem-api", name: "Gemini API", state: .operational),
                    ServiceStatusComponent(id: "agy-cloud", name: "Cloud Auth & Sync", state: .operational)
                ],
                statusPageURL: URL(string: "https://status.cloud.google.com")!,
                updatedAt: now
            ),
            .claude: ProviderServiceStatus(
                providerID: .claude,
                overallState: .operational,
                statusDescription: "All systems operational",
                components: [
                    ServiceStatusComponent(id: "claude-code", name: "Claude Code", state: .operational),
                    ServiceStatusComponent(id: "claude-api", name: "Anthropic API", state: .operational)
                ],
                statusPageURL: URL(string: "https://status.anthropic.com")!,
                updatedAt: now
            ),
            .codex: ProviderServiceStatus(
                providerID: .codex,
                overallState: .operational,
                statusDescription: "All systems operational",
                components: [
                    ServiceStatusComponent(id: "codex-cli", name: "Codex CLI", state: .operational),
                    ServiceStatusComponent(id: "openai-responses", name: "Responses API", state: .operational)
                ],
                statusPageURL: URL(string: "https://status.openai.com")!,
                updatedAt: now
            )
        ]

        store.applyShowcaseDemoState(
            now: now,
            lastUpdated: now.addingTimeInterval(-18),
            snapshots: snapshots,
            costSnapshotsByProvider: [
                .claude: claudeCost,
                .antigravity: agyCost,
                .codex: codexCost
            ],
            conversationsByProvider: conversations,
            activeSessions: sessions,
            mcpSummaries: mcpSummaries,
            gitRepositories: gitRepositories,
            commitStatsByHash: commitStats,
            serviceStatusByProvider: statuses,
            accountTagsByKey: [
                "claude#personal": "Personal",
                "claude#work": "Work"
            ],
            selectedAccountKeyByProvider: [
                .claude: "personal"
            ],
            multiProviderIDs: [.antigravity, .claude, .codex, .zai]
        )
    }

    private static func buildDemoDailyCosts(
        endingOn endDate: Date,
        calendar: Calendar,
        weights: [Double],
        models: [(name: String, share: Double, baseTokens: Int)]
    ) -> [DailyCostEntry] {
        var entries: [DailyCostEntry] = []
        let endDay = calendar.startOfDay(for: endDate)
        let count = weights.count

        for (index, cost) in weights.enumerated() {
            let offset = index - (count - 1)
            guard let dayDate = calendar.date(byAdding: .day, value: offset, to: endDay) else { continue }
            let dayString = QuotaFormatter.isoDateString(from: dayDate, calendar: calendar)
            let scale = max(0.3, cost / 18.0)

            var breakdowns: [ModelCostBreakdown] = []
            var totalTokens = 0
            for model in models {
                let tokens = Int((Double(model.baseTokens) * scale).rounded())
                let modelCost = (cost * model.share * 100).rounded() / 100
                totalTokens += tokens
                breakdowns.append(ModelCostBreakdown(modelName: model.name, totalTokens: tokens, costUSD: modelCost))
            }
            entries.append(
                DailyCostEntry(
                    date: dayString,
                    inputTokens: Int(Double(totalTokens) * 0.14),
                    outputTokens: Int(Double(totalTokens) * 0.04),
                    cacheReadTokens: Int(Double(totalTokens) * 0.82),
                    totalTokens: totalTokens,
                    totalCostUSD: cost,
                    modelBreakdowns: breakdowns
                )
            )
        }
        return entries
    }

    private static func buildDemoMCPSummaries(endingOn endDate: Date, calendar: Calendar) -> [ProviderMCPSummary] {
        let endDay = calendar.startOfDay(for: endDate)

        func makeDailyMCP(_ counts: [(context7: Int, github: Int, xcode: Int, postgres: Int)]) -> [DailyMCPUsageEntry] {
            counts.enumerated().compactMap { idx, row in
                let offset = idx - (counts.count - 1)
                guard let day = calendar.date(byAdding: .day, value: offset, to: endDay) else { return nil }
                let total = row.context7 + row.github + row.xcode + row.postgres
                return DailyMCPUsageEntry(
                    date: QuotaFormatter.isoDateString(from: day, calendar: calendar),
                    totalCalls: total,
                    callsByServer: [
                        "context7": row.context7,
                        "github": row.github,
                        "XcodeBuildMCP": row.xcode,
                        "postgres": row.postgres
                    ].filter { $0.value > 0 }
                )
            }
        }

        func makeDailyBuiltIn(_ totals: [Int]) -> [DailyBuiltInUsageEntry] {
            totals.enumerated().compactMap { idx, total in
                let offset = idx - (totals.count - 1)
                guard let day = calendar.date(byAdding: .day, value: offset, to: endDay) else { return nil }
                let files = Int(Double(total) * 0.52)
                let shell = Int(Double(total) * 0.28)
                let web = Int(Double(total) * 0.12)
                let agents = max(0, total - files - shell - web)
                return DailyBuiltInUsageEntry(
                    date: QuotaFormatter.isoDateString(from: day, calendar: calendar),
                    totalCalls: total,
                    callsByCategory: [
                        "files": files,
                        "shell": shell,
                        "web": web,
                        "agents": agents
                    ].filter { $0.value > 0 }
                )
            }
        }

        let claudeServers: [MCPServerUsage] = [
            MCPServerUsage(
                providerID: .claude,
                serverName: "context7",
                displayName: "Context7",
                callCount: 168,
                sessionCount: 19,
                topTools: [
                    MCPToolCallCount(toolName: "query-docs", callCount: 112, summary: "Fetch up-to-date library docs and code examples."),
                    MCPToolCallCount(toolName: "resolve-library-id", callCount: 56, summary: "Resolve package name to Context7 library ID.")
                ],
                lastUsedAt: endDate.addingTimeInterval(-120),
                isConfigured: true,
                isActiveSession: true,
                summary: "Up-to-date documentation and API reference lookup."
            ),
            MCPServerUsage(
                providerID: .claude,
                serverName: "github",
                displayName: "GitHub",
                callCount: 94,
                sessionCount: 14,
                topTools: [
                    MCPToolCallCount(toolName: "get_pull_request", callCount: 48, summary: "Inspect pull request metadata, status checks, and diff."),
                    MCPToolCallCount(toolName: "search_code", callCount: 46, summary: "Search repositories and files across GitHub.")
                ],
                lastUsedAt: endDate.addingTimeInterval(-600),
                isConfigured: true,
                isActiveSession: true,
                summary: "Inspect issues, pull requests, and repository branches."
            ),
            MCPServerUsage(
                providerID: .claude,
                serverName: "XcodeBuildMCP",
                displayName: "XcodeBuildMCP",
                callCount: 72,
                sessionCount: 9,
                topTools: [
                    MCPToolCallCount(toolName: "build_run_sim", callCount: 41, summary: "Build and launch app target in iOS Simulator."),
                    MCPToolCallCount(toolName: "screenshot", callCount: 31, summary: "Capture simulator UI frame for visual inspection.")
                ],
                lastUsedAt: endDate.addingTimeInterval(-2_400),
                isConfigured: true,
                isActiveSession: false,
                summary: "Build, run, and inspect Apple Xcode & Simulator targets."
            )
        ]

        let claudeBuiltIn: [BuiltInToolCategoryUsage] = [
            BuiltInToolCategoryUsage(
                providerID: .claude,
                category: .files,
                callCount: 412,
                sessionCount: 24,
                topTools: [
                    MCPToolCallCount(toolName: "Read", callCount: 215, summary: "Read workspace source files and line ranges."),
                    MCPToolCallCount(toolName: "Edit", callCount: 197, summary: "Apply targeted file diffs in place.")
                ],
                lastUsedAt: endDate.addingTimeInterval(-30),
                isActiveSession: true
            ),
            BuiltInToolCategoryUsage(
                providerID: .claude,
                category: .shell,
                callCount: 186,
                sessionCount: 21,
                topTools: [
                    MCPToolCallCount(toolName: "Bash", callCount: 186, summary: "Run terminal builds, tests, and git checks.")
                ],
                lastUsedAt: endDate.addingTimeInterval(-60),
                isActiveSession: true
            ),
            BuiltInToolCategoryUsage(
                providerID: .claude,
                category: .web,
                callCount: 58,
                sessionCount: 11,
                topTools: [
                    MCPToolCallCount(toolName: "WebSearch", callCount: 58, summary: "Search official vendor documentation and specs.")
                ],
                lastUsedAt: endDate.addingTimeInterval(-900),
                isActiveSession: false
            ),
            BuiltInToolCategoryUsage(
                providerID: .claude,
                category: .agents,
                callCount: 44,
                sessionCount: 10,
                topTools: [
                    MCPToolCallCount(toolName: "Agent", callCount: 44, summary: "Delegate focused subagent tasks in parallel.")
                ],
                lastUsedAt: endDate.addingTimeInterval(-420),
                isActiveSession: true
            )
        ]

        let agyServers: [MCPServerUsage] = [
            MCPServerUsage(
                providerID: .antigravity,
                serverName: "postgres",
                displayName: "Postgres",
                callCount: 64,
                sessionCount: 8,
                topTools: [
                    MCPToolCallCount(toolName: "query", callCount: 46, summary: "Execute read-only SQL schema & latency queries."),
                    MCPToolCallCount(toolName: "list_tables", callCount: 18, summary: "Inspect relational tables and indexes.")
                ],
                lastUsedAt: endDate.addingTimeInterval(-300),
                isConfigured: true,
                isActiveSession: true,
                summary: "Read-only Postgres schema and query inspection."
            ),
            MCPServerUsage(
                providerID: .antigravity,
                serverName: "context7",
                displayName: "Context7",
                callCount: 52,
                sessionCount: 7,
                topTools: [
                    MCPToolCallCount(toolName: "query-docs", callCount: 52, summary: "Fetch framework reference docs.")
                ],
                lastUsedAt: endDate.addingTimeInterval(-1_800),
                isConfigured: true,
                isActiveSession: false,
                summary: "Up-to-date documentation and API reference lookup."
            )
        ]

        let agyBuiltIn: [BuiltInToolCategoryUsage] = [
            BuiltInToolCategoryUsage(
                providerID: .antigravity,
                category: .files,
                callCount: 280,
                sessionCount: 16,
                topTools: [
                    MCPToolCallCount(toolName: "read_file", callCount: 170),
                    MCPToolCallCount(toolName: "edit_file", callCount: 110)
                ],
                lastUsedAt: endDate.addingTimeInterval(-100),
                isActiveSession: true
            ),
            BuiltInToolCategoryUsage(
                providerID: .antigravity,
                category: .shell,
                callCount: 118,
                sessionCount: 14,
                topTools: [
                    MCPToolCallCount(toolName: "run_command", callCount: 118)
                ],
                lastUsedAt: endDate.addingTimeInterval(-140),
                isActiveSession: true
            )
        ]

        let claudeDailyCounts = [
            (8, 4, 2, 0), (10, 5, 3, 0), (7, 3, 2, 0), (12, 6, 4, 0),
            (14, 7, 5, 0), (6, 3, 2, 0), (5, 2, 1, 0), (11, 6, 4, 0),
            (13, 7, 5, 0), (9, 5, 3, 0), (15, 8, 6, 0), (10, 5, 4, 0),
            (12, 6, 4, 0), (11, 5, 3, 0), (9, 4, 3, 0), (13, 7, 5, 0),
            (12, 6, 4, 0), (14, 8, 6, 0), (9, 5, 3, 0), (16, 10, 8, 0),
            (18, 9, 7, 0), (8, 4, 2, 0), (6, 3, 2, 0), (15, 8, 6, 0),
            (19, 11, 8, 0), (13, 7, 6, 0), (20, 12, 9, 0), (11, 6, 5, 0),
            (15, 9, 7, 0), (18, 10, 8, 0)
        ]
        let agyDailyCounts = [
            (3, 0, 0, 4), (4, 0, 0, 5), (2, 0, 0, 3), (5, 0, 0, 6),
            (4, 0, 0, 5), (2, 0, 0, 2), (1, 0, 0, 2), (4, 0, 0, 4),
            (5, 0, 0, 6), (3, 0, 0, 4), (6, 0, 0, 7), (4, 0, 0, 5),
            (4, 0, 0, 4), (3, 0, 0, 4), (3, 0, 0, 3), (5, 0, 0, 6),
            (4, 0, 0, 5), (5, 0, 0, 6), (3, 0, 0, 4), (6, 0, 0, 7),
            (5, 0, 0, 6), (2, 0, 0, 3), (2, 0, 0, 2), (4, 0, 0, 5),
            (6, 0, 0, 8), (4, 0, 0, 5), (7, 0, 0, 8), (3, 0, 0, 4),
            (5, 0, 0, 6), (6, 0, 0, 7)
        ]

        return [
            ProviderMCPSummary(
                providerID: .claude,
                servers: claudeServers,
                daily: makeDailyMCP(claudeDailyCounts),
                builtInCategories: claudeBuiltIn,
                builtInDaily: makeDailyBuiltIn([
                    28, 36, 24, 44, 52, 21, 18, 42, 48, 33,
                    58, 39, 45, 38, 31, 47, 42, 54, 38, 66,
                    72, 29, 24, 58, 76, 49, 82, 46, 61, 68
                ]),
                activeSession: ActiveSessionToolUsage(
                    sessionID: "sess-aistatsbar",
                    updatedAt: endDate,
                    servers: [claudeServers[0], claudeServers[1]],
                    builtInCategories: [claudeBuiltIn[0], claudeBuiltIn[1], claudeBuiltIn[3]]
                )
            ),
            ProviderMCPSummary(
                providerID: .antigravity,
                servers: agyServers,
                daily: makeDailyMCP(agyDailyCounts),
                builtInCategories: agyBuiltIn,
                builtInDaily: makeDailyBuiltIn([
                    18, 22, 16, 26, 29, 14, 12, 24, 31, 21,
                    34, 25, 28, 23, 19, 29, 24, 31, 22, 38,
                    35, 16, 14, 34, 42, 28, 45, 27, 36, 39
                ]),
                activeSession: ActiveSessionToolUsage(
                    sessionID: "sess-nova",
                    updatedAt: endDate,
                    servers: [agyServers[0]],
                    builtInCategories: agyBuiltIn
                )
            )
        ]
    }

    private static func buildDemoGitRepositories(now: Date) -> [GitRepositorySnapshot] {
        let commits: [GitCommitNode] = [
            GitCommitNode(
                hash: "746ce3a9c81f",
                shortHash: "746ce3a",
                parentHashes: ["b98afe03d102", "f219a08c441e"],
                subject: "feat(menubar): add multi-provider 5h limit strip & pace ticks",
                authorName: "umikabu",
                authorEmail: "dev@umikabu.dev",
                committerName: "umikabu",
                committerEmail: "dev@umikabu.dev",
                committedAt: now.addingTimeInterval(-1_400),
                refs: [
                    GitRefLabel(name: "HEAD", kind: .head),
                    GitRefLabel(name: "main", kind: .localBranch),
                    GitRefLabel(name: "origin/main", kind: .remoteBranch)
                ],
                trailers: ["Co-Authored-By: Claude Opus 4.6 <noreply@anthropic.com>"],
                origin: CommitOrigin(kind: .aiProvider, providerID: .claude, label: "Claude", detail: "Co-Authored-By trailer"),
                isSigned: true
            ),
            GitCommitNode(
                hash: "f219a08c441e",
                shortHash: "f219a08",
                parentHashes: ["9f22308a11c0"],
                subject: "feat(ui): anchor side panel frame during macOS 26 glass resizes",
                authorName: "umikabu",
                authorEmail: "dev@umikabu.dev",
                committerName: "umikabu",
                committerEmail: "dev@umikabu.dev",
                committedAt: now.addingTimeInterval(-5_400),
                refs: [
                    GitRefLabel(name: "feat/liquid-glass", kind: .localBranch)
                ],
                origin: CommitOrigin(kind: .aiProvider, providerID: .antigravity, label: "Antigravity", detail: "Matched session SHA"),
                isSigned: true
            ),
            GitCommitNode(
                hash: "b98afe03d102",
                shortHash: "b98afe0",
                parentHashes: ["3ca90ef28a11"],
                subject: "feat(mcp): add 4-layer descriptions for MCP servers and tools",
                authorName: "umikabu",
                authorEmail: "dev@umikabu.dev",
                committerName: "umikabu",
                committerEmail: "dev@umikabu.dev",
                committedAt: now.addingTimeInterval(-14_400),
                refs: [],
                origin: CommitOrigin(kind: .aiProvider, providerID: .codex, label: "Codex", detail: "Co-Authored-By trailer"),
                isSigned: true
            ),
            GitCommitNode(
                hash: "9f22308a11c0",
                shortHash: "9f22308",
                parentHashes: ["3ca90ef28a11"],
                subject: "fix(catalog): validate HTTPS status feeds and model context limits",
                authorName: "umikabu",
                authorEmail: "dev@umikabu.dev",
                committerName: "umikabu",
                committerEmail: "dev@umikabu.dev",
                committedAt: now.addingTimeInterval(-38_000),
                refs: [
                    GitRefLabel(name: "fix/pace-tick", kind: .localBranch)
                ],
                origin: CommitOrigin(kind: .localCLI, providerID: nil, label: "Local CLI", detail: "Signed git commit"),
                isSigned: true
            ),
            GitCommitNode(
                hash: "3ca90ef28a11",
                shortHash: "3ca90ef",
                parentHashes: ["ef71778a0192"],
                subject: "feat(catalog): add parametric catalog, OTA updates, and DMG packaging",
                authorName: "umikabu",
                authorEmail: "dev@umikabu.dev",
                committerName: "umikabu",
                committerEmail: "dev@umikabu.dev",
                committedAt: now.addingTimeInterval(-86_400),
                refs: [
                    GitRefLabel(name: "v1.0.2", kind: .tag)
                ],
                origin: CommitOrigin(kind: .aiProvider, providerID: .claude, label: "Claude", detail: "Matched session SHA"),
                isSigned: true
            ),
            GitCommitNode(
                hash: "ef71778a0192",
                shortHash: "ef71778",
                parentHashes: [],
                subject: "fix(security): harden Keychain storage, loopback OAuth, and TLS",
                authorName: "umikabu",
                authorEmail: "dev@umikabu.dev",
                committerName: "umikabu",
                committerEmail: "dev@umikabu.dev",
                committedAt: now.addingTimeInterval(-172_800),
                refs: [],
                origin: CommitOrigin(kind: .localCLI, providerID: nil, label: "Local CLI"),
                isSigned: true
            )
        ]

        let mainBranches: [GitBranchInfo] = [
            GitBranchInfo(name: "main", headHash: "746ce3a9c81f", isCurrent: true, upstreamName: "origin/main", aheadCount: 1, behindCount: 0, lastCommitAt: now.addingTimeInterval(-1_400)),
            GitBranchInfo(name: "feat/liquid-glass", headHash: "f219a08c441e", isCurrent: false, upstreamName: "origin/feat/liquid-glass", aheadCount: 2, behindCount: 0, lastCommitAt: now.addingTimeInterval(-5_400), worktreePath: "/Users/developer/workspace/AIStatsBar-glass"),
            GitBranchInfo(name: "fix/pace-tick", headHash: "9f22308a11c0", isCurrent: false, lastCommitAt: now.addingTimeInterval(-38_000))
        ]

        let worktrees: [GitWorktreeInfo] = [
            GitWorktreeInfo(path: "/Users/developer/workspace/AIStatsBar", displayName: "AIStatsBar", branchName: "main", headHash: "746ce3a9c81f", isMain: true),
            GitWorktreeInfo(path: "/Users/developer/workspace/AIStatsBar-glass", displayName: "AIStatsBar-glass", branchName: "feat/liquid-glass", headHash: "f219a08c441e", isMain: false)
        ]

        let novaCommits: [GitCommitNode] = [
            GitCommitNode(
                hash: "a84f102c9e11",
                shortHash: "a84f102",
                parentHashes: [],
                subject: "perf(scheduler): optimize token stream batching and zero-copy parser",
                authorName: "umikabu",
                authorEmail: "dev@umikabu.dev",
                committerName: "umikabu",
                committerEmail: "dev@umikabu.dev",
                committedAt: now.addingTimeInterval(-12_000),
                refs: [
                    GitRefLabel(name: "HEAD", kind: .head),
                    GitRefLabel(name: "main", kind: .localBranch)
                ],
                origin: CommitOrigin(kind: .aiProvider, providerID: .antigravity, label: "Antigravity"),
                isSigned: true
            )
        ]

        return [
            GitRepositorySnapshot(
                rootPath: "/Users/developer/workspace/AIStatsBar",
                name: "AIStatsBar",
                currentBranch: "main",
                dirtyFileCount: 0,
                aheadCount: 1,
                behindCount: 0,
                branches: mainBranches,
                worktrees: worktrees,
                commits: commits,
                totalCommits30d: 48,
                aiCommits30d: 35,
                associatedProviders: [.claude, .antigravity, .codex],
                isPinnedManual: true
            ),
            GitRepositorySnapshot(
                rootPath: "/Users/developer/workspace/nova-engine",
                name: "nova-engine",
                currentBranch: "main",
                dirtyFileCount: 2,
                aheadCount: 0,
                behindCount: 0,
                branches: [
                    GitBranchInfo(name: "main", headHash: "a84f102c9e11", isCurrent: true, upstreamName: "origin/main", lastCommitAt: now.addingTimeInterval(-12_000))
                ],
                worktrees: [
                    GitWorktreeInfo(path: "/Users/developer/workspace/nova-engine", displayName: "nova-engine", branchName: "main", headHash: "a84f102c9e11", isMain: true)
                ],
                commits: novaCommits,
                totalCommits30d: 26,
                aiCommits30d: 18,
                associatedProviders: [.antigravity, .codex]
            )
        ]
    }
}

private struct ShowcaseSurfaceBackdrop<Content: View>: View {
    let colorScheme: ColorScheme
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.panel, style: .continuous)
        let baseGradient = colorScheme == .dark
            ? LinearGradient(
                colors: [
                    Color(red: 0.085, green: 0.100, blue: 0.130),
                    Color(red: 0.068, green: 0.078, blue: 0.102)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            : LinearGradient(
                colors: [
                    Color(red: 0.968, green: 0.974, blue: 0.986),
                    Color(red: 0.938, green: 0.946, blue: 0.962)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

        content
            .background(
                ZStack {
                    shape.fill(baseGradient)
                    RadialGradient(
                        colors: [
                            Color(red: 0.024, green: 0.714, blue: 0.831).opacity(colorScheme == .dark ? 0.12 : 0.07),
                            .clear
                        ],
                        center: .topLeading,
                        startRadius: 10,
                        endRadius: 340
                    )
                    RadialGradient(
                        colors: [
                            Color(red: 0.133, green: 0.773, blue: 0.369).opacity(colorScheme == .dark ? 0.08 : 0.04),
                            .clear
                        ],
                        center: .bottomTrailing,
                        startRadius: 10,
                        endRadius: 320
                    )
                }
            )
            .overlay(
                shape.strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10),
                    lineWidth: 1
                )
            )
            .clipShape(shape)
    }
}
#endif
