import AppKit
import SwiftUI
import AIStatsBarCore

private struct CardFramePreferenceKey: PreferenceKey {
    static let defaultValue: [ProviderID: CGRect] = [:]

    static func reduce(value: inout [ProviderID: CGRect], nextValue: () -> [ProviderID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

private struct MCPCardFramePreferenceKey: PreferenceKey {
    static let defaultValue: CGRect? = nil

    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        if let next = nextValue() {
            value = next
        }
    }
}

private struct SourceControlCardFramePreferenceKey: PreferenceKey {
    static let defaultValue: CGRect? = nil

    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        if let next = nextValue() {
            value = next
        }
    }
}

private struct ServiceStatusCardFramePreferenceKey: PreferenceKey {
    static let defaultValue: CGRect? = nil

    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        if let next = nextValue() {
            value = next
        }
    }
}

private struct PopoverCardsHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

private struct PopoverSubViewHeightPreferenceKey: PreferenceKey {
    static let defaultValue: [PopoverDestination: CGFloat] = [:]

    static func reduce(
        value: inout [PopoverDestination: CGFloat],
        nextValue: () -> [PopoverDestination: CGFloat]
    ) {
        for (destination, height) in nextValue() where height > 0 {
            value[destination] = height
        }
    }
}

struct MenuBarPopoverView: View {
    @Bindable var store: UsageStore
    @State private var detailPanelController = ProviderDetailPanelController()
    @State private var screenVisibleHeight: CGFloat = NSScreen.main?.visibleFrame.height ?? 900
    @State private var measuredCardsHeight: CGFloat = 320
    @State private var measuredSubViewHeights: [PopoverDestination: CGFloat] = [:]
    @State private var shellHookPromptError: String?
    @State private var isBrandHovered = false
    @State private var isBackHovered = false
    @Namespace private var filterLensNamespace
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            destinationContent
            AppleDivider()
            developerSignatureFooter
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .coordinateSpace(name: "popoverRoot")
        .background(
            WindowAccessorView(anchorsTopEdgeOnResize: shouldAnchorTopEdgeOnResize) { window in
                handleWindowChange(window)
            }
        )
        .onPreferenceChange(CardFramePreferenceKey.self) { frames in
            detailPanelController.updateCardFrames(frames)
        }
        .onPreferenceChange(MCPCardFramePreferenceKey.self) { frame in
            detailPanelController.updateMCPCardFrame(frame)
        }
        .onPreferenceChange(SourceControlCardFramePreferenceKey.self) { frame in
            detailPanelController.updateSourceControlCardFrame(frame)
        }
        .onPreferenceChange(ServiceStatusCardFramePreferenceKey.self) { frame in
            detailPanelController.updateServiceStatusCardFrame(frame)
        }
        .onPreferenceChange(PopoverCardsHeightPreferenceKey.self) { height in
            guard height > 1 else { return }
            if abs(measuredCardsHeight - height) > 0.5 {
                measuredCardsHeight = height
            }
        }
        .onPreferenceChange(PopoverSubViewHeightPreferenceKey.self) { heights in
            applyMeasuredSubViewHeights(heights)
        }
        .onChange(of: store.activeDestination) { _, destination in
            if destination != .quotas {
                detailPanelController.dismissImmediately()
            }
        }
        .onChange(of: store.selectedFilter) { _, _ in
            detailPanelController.updateServiceStatusCardFrame(nil)
            pruneDetailPanelIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { _ in
            syncScreenVisibleHeight(detailPanelController.currentScreenVisibleHeight)
        }
        .onChange(of: store.visibleProviderGroups.map(\.providerID)) { _, visibleIDs in
            pruneDetailPanelIfNeeded(visibleIDs: visibleIDs)
        }
        .onChange(of: store.hasAnyMCPSurface) { _, hasMCP in
            pruneDetailPanelIfNeeded(showsMCPCard: hasMCP)
        }
        .onChange(of: store.hasAnySourceControlSurface) { _, hasSC in
            pruneDetailPanelIfNeeded(showsSourceControlCard: hasSC)
        }
        .onChange(of: store.showsMCPCard) { _, showsStandaloneMCP in
            if !showsStandaloneMCP {
                detailPanelController.updateMCPCardFrame(nil)
            }
        }
        .onChange(of: store.showsSourceControlCard) { _, showsStandaloneSC in
            if !showsStandaloneSC {
                detailPanelController.updateSourceControlCardFrame(nil)
            }
        }
        .onAppear {
            handlePopoverAppear()
        }
        .onDisappear {
            store.setPopoverOpen(false)
            detailPanelController.dismissImmediately()
        }
    }

    private var destinationContent: some View {
        ZStack(alignment: .top) {
            switch store.activeDestination {
            case .quotas:
                mainContent
            case .addAccount:
                scrollableSubView(for: .addAccount, title: "Add Account", AddAccountView(store: store))
            case .addProvider:
                scrollableSubView(for: .addProvider, title: "Manage Providers", AddProviderView(store: store))
            case .settings:
                scrollableSubView(for: .settings, title: "Settings", SettingsView(store: store))
            }
        }
    }

    private var shouldAnchorTopEdgeOnResize: Bool {
#if DEBUG
        !store.isShowcaseMode
#else
        true
#endif
    }

    private func handleWindowChange(_ window: NSWindow?) {
        detailPanelController.attach(parentWindow: window)
        let nextScreenHeight = window?.screen?.visibleFrame.height ?? NSScreen.main?.visibleFrame.height ?? 900
        syncScreenVisibleHeight(nextScreenHeight)
    }

    private func syncScreenVisibleHeight(_ candidateHeight: CGFloat?) {
        guard let candidateHeight, abs(screenVisibleHeight - candidateHeight) > 0.5 else { return }
        screenVisibleHeight = candidateHeight
    }

    private func applyMeasuredSubViewHeights(_ heights: [PopoverDestination: CGFloat]) {
        for (destination, height) in heights where height > 1 && destination != .quotas {
            let current = measuredSubViewHeights[destination] ?? 0
            if abs(current - height) > 0.5 {
                measuredSubViewHeights[destination] = height
            }
        }
    }

    private func pruneDetailPanelIfNeeded(
        visibleIDs: [ProviderID]? = nil,
        showsMCPCard: Bool? = nil,
        showsSourceControlCard: Bool? = nil
    ) {
        detailPanelController.pruneIfHidden(
            visibleIDs: visibleIDs ?? store.visibleProviderGroups.map(\.providerID),
            showsMCPCard: showsMCPCard ?? store.hasAnyMCPSurface,
            showsSourceControlCard: showsSourceControlCard ?? store.hasAnySourceControlSurface,
            activeServiceStatusFilterID: activeProviderFilterID
        )
    }

    private func handlePopoverAppear() {
        store.setPopoverOpen(true)
        syncScreenVisibleHeight(detailPanelController.currentScreenVisibleHeight)
        if store.pendingSignIn != nil {
            store.activeDestination = .addAccount
        } else {
            store.activeDestination = .quotas
        }
        store.start()
        Task {
            await store.refreshSessionContexts()
            await store.refreshMCPUsage()
            await store.refreshSourceControl()
            if store.refreshOnPopoverOpen {
                await store.refresh()
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: DS.Spacing.sm) {
            Button {
                withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                    store.activeDestination = .quotas
                }
            } label: {
                HStack(spacing: 9) {
                    Image(nsImage: MenuBarIconRenderer.concentricGaugeImage(
                        outerWeeklyRemaining: store.menuBarPresentation.outerWeeklyRemainingPercent,
                        innerShortTermRemaining: store.menuBarPresentation.innerShortTermRemainingPercent,
                        size: 20,
                        colorScheme: colorScheme
                    ))

                    VStack(alignment: .leading, spacing: 1) {
                        Text("AIStatsBar")
                            .font(DS.Typography.appTitle)

                        if let updated = store.lastUpdated {
                            Text("Updated \(QuotaFormatter.relativeUpdatedText(from: updated, now: store.now))")
                                .font(DS.Typography.micro)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(store.isRefreshing ? "Syncing providers…" : "Waiting for first sync")
                                .font(DS.Typography.micro)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .opacity(isBrandHovered && store.activeDestination != .quotas ? 0.78 : 1.0)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                    isBrandHovered = hovering
                }
            }
            .help("Show quotas overview")

            Spacer()

            GlassGroupContainer {
                HStack(alignment: .center, spacing: DS.Spacing.sm) {
                    GlassToolbarGroup {
                        GlassToolbarIconButton(
                            systemName: store.activeDestination == .quotas ? "house.fill" : "house",
                            isActive: store.activeDestination == .quotas,
                            helpText: "Home (Quotas)",
                            opticalYOffset: -0.5
                        ) {
                            withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                                store.activeDestination = .quotas
                            }
                        }

                        let isAddSurface = (store.activeDestination == .addAccount || store.activeDestination == .addProvider)
                        GlassToolbarIconButton(
                            systemName: isAddSurface ? "plus.circle.fill" : "plus.circle",
                            isActive: isAddSurface,
                            helpText: isAddSurface ? "Home (Quotas)" : "Add account"
                        ) {
                            withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                                if isAddSurface {
                                    store.activeDestination = .quotas
                                } else {
                                    store.openAddAccount(for: nil)
                                }
                            }
                        }

                        GlassToolbarIconButton(
                            systemName: store.activeDestination == .settings ? "gearshape.fill" : "gearshape",
                            isActive: store.activeDestination == .settings,
                            helpText: store.activeDestination == .settings ? "Home (Quotas)" : "Settings"
                        ) {
                            withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                                store.activeDestination = (store.activeDestination == .settings) ? .quotas : .settings
                            }
                        }
                    }

                    GlassToolbarGroup {
                        if store.isRefreshing {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.72)
                                .frame(width: 26, height: 22, alignment: .center)
                                .help("Refreshing quotas…")
                        } else {
                            GlassToolbarIconButton(
                                systemName: "arrow.clockwise",
                                helpText: "Refresh quotas"
                            ) {
                                Task {
                                    await store.refresh(force: true)
                                }
                            }
                        }

                        GlassToolbarIconButton(
                            systemName: "power",
                            helpText: "Quit AIStatsBar"
                        ) {
                            NSApplication.shared.terminate(nil)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, DS.Spacing.xl)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            if let error = store.lastError {
                AppleNoticeBanner(text: error, tone: .error)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if !store.filterProviders.isEmpty {
                filterBar
            }

            let showsActiveSessionsCard = store.showsSummarySessionsCardOnAllTab
            let hasAllTabCostSummary = store.allTabCostSummary != nil

            if store.visibleProviderGroups.isEmpty && !showsActiveSessionsCard && !store.hasAnyMCPSurface && !store.hasAnySourceControlSurface && !hasAllTabCostSummary {
                emptyStateView
            } else {
                ScrollView(.vertical) {
                    cardsStack
                        .padding(.horizontal, 14)
                        .padding(.top, 4)
                        .padding(.bottom, 14)
                        .fixedSize(horizontal: false, vertical: true)
                        .background(
                            GeometryReader { proxy in
                                Color.clear.preference(
                                    key: PopoverCardsHeightPreferenceKey.self,
                                    value: proxy.size.height
                                )
                            }
                        )
                        .appleOverlayScrollIndicators()
                }
                .appleSoftScrollEdges()
                .scrollIndicators(measuredCardsHeight > maxCardsScrollHeight ? .automatic : .hidden)
                .frame(height: min(maxCardsScrollHeight, max(120, measuredCardsHeight)))
            }
        }
    }

    private var maxCardsScrollHeight: CGFloat {
        let chromeOverhead: CGFloat = store.lastError != nil ? 222 : 178
        return max(260, screenVisibleHeight - chromeOverhead)
    }

    private var maxSubViewScrollHeight: CGFloat {
        max(280, screenVisibleHeight - 174)
    }

    private func scrollableSubView<Content: View>(
        for destination: PopoverDestination,
        title: String,
        _ content: Content
    ) -> some View {
        let subViewHeight = measuredSubViewHeights[destination] ?? 420

        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                        store.activeDestination = .quotas
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Back")
                            .font(DS.Typography.captionMedium)
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(
                        Capsule()
                            .fill(isBackHovered ? DS.Colors.controlHoverFill(for: colorScheme) : Color.clear)
                    )
                    .appleGlassCapsule(interactive: true)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                        isBackHovered = hovering
                    }
                }
                .help("Return to main quotas screen")

                Text(title)
                    .font(DS.Typography.cardTitle)
                    .foregroundStyle(.primary)

                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            AppleDivider()

            ScrollView(.vertical) {
                content
                    .fixedSize(horizontal: false, vertical: true)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: PopoverSubViewHeightPreferenceKey.self,
                                value: [destination: proxy.size.height]
                            )
                        }
                    )
                    .appleOverlayScrollIndicators()
            }
            .appleSoftScrollEdges()
            .scrollIndicators(subViewHeight > maxSubViewScrollHeight ? .automatic : .hidden)
            .frame(height: min(maxSubViewScrollHeight, max(180, subViewHeight)))
        }
    }

    private var activeProviderFilterID: ProviderID? {
        if case .provider(let providerID) = store.selectedFilter {
            return providerID
        }
        return nil
    }

    @ViewBuilder
    private func mcpActivityCard(showProviderHeaders: Bool) -> some View {
        let filterID = activeProviderFilterID
        MCPUsageCardView(
            summaries: store.visibleMCPSummaries,
            now: store.now,
            showBuiltInTools: store.showBuiltInTools,
            showProviderHeaders: showProviderHeaders,
            isDetailHighlighted: detailPanelController.isMCPDetailActive
        )
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: MCPCardFramePreferenceKey.self,
                    value: proxy.frame(in: .named("popoverRoot"))
                )
            }
        )
        .onHover { hovering in
            detailPanelController.mcpHoverChanged(
                isHovering: hovering,
                providerFilter: filterID,
                store: store
            )
        }
    }

    @ViewBuilder
    private func sourceControlCard() -> some View {
        let filterID = activeProviderFilterID
        SourceControlCardView(
            repositories: store.visibleGitRepositories,
            now: store.now,
            isDetailHighlighted: detailPanelController.isSourceControlDetailActive,
            highlightedRepoPath: detailPanelController.hoveredSourceControlRepoPath,
            onHoverRepo: { repoPath in
                detailPanelController.sourceControlRepoHoverChanged(
                    repoPath: repoPath,
                    providerFilter: filterID,
                    store: store
                )
            }
        )
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: SourceControlCardFramePreferenceKey.self,
                    value: proxy.frame(in: .named("popoverRoot"))
                )
            }
        )
        .onHover { hovering in
            detailPanelController.sourceControlHoverChanged(
                isHovering: hovering,
                providerFilter: filterID,
                store: store
            )
        }
    }

    private func allTabTotalCostStrip(_ summary: AggregatedCostSummary) -> some View {
        let hasToday = (summary.todayCostUSD ?? 0) > 0
        let hasTotal = summary.totalCostUSD != nil

        return HStack(spacing: 6) {
            Image(systemName: "dollarsign.circle")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            Text("Total")
                .font(DS.Typography.captionMedium)
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                if let today = summary.todayCostUSD, today > 0 {
                    HStack(spacing: 3) {
                        Text("Today")
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                        Text(QuotaFormatter.currencyText(today, currencyCode: summary.currencyCode))
                            .font(DS.Typography.metric(11.5))
                            .foregroundStyle(.primary)
                            .contentTransition(.numericText())
                    }
                }

                if let total = summary.totalCostUSD {
                    if hasToday {
                        Text("·")
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary.opacity(0.7))
                    }
                    HStack(spacing: 3) {
                        Text("30d")
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                        Text(QuotaFormatter.currencyText(total, currencyCode: summary.currencyCode))
                            .font(DS.Typography.metric(11.5))
                            .foregroundStyle(.primary)
                            .contentTransition(.numericText())
                    }
                }

                if summary.totalTokens > 0 {
                    if hasToday || hasTotal {
                        Text("·")
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary.opacity(0.7))
                    }
                    Text("\(QuotaFormatter.compactTokenText(summary.totalTokens)) tok")
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }
            .monospacedDigit()
            .lineLimit(1)
        }
        .appleCardSurface(cornerRadius: DS.Radius.inset, padding: 10)
        .help(totalCostTooltip(summary))
    }

    private func totalCostTooltip(_ summary: AggregatedCostSummary) -> String {
        let parts: [String] = summary.contributions.compactMap { contribution in
            let name = contribution.providerID.displayName
            if let cost = contribution.totalCostUSD {
                return "\(name) \(QuotaFormatter.currencyText(cost, currencyCode: summary.currencyCode))"
            }
            if contribution.totalTokens > 0 {
                return "\(name) \(QuotaFormatter.compactTokenText(contribution.totalTokens)) tok"
            }
            return nil
        }
        guard !parts.isEmpty else { return "" }
        let providerLabel = summary.providerCount == 1 ? "provider" : "providers"
        return "30d breakdown across \(summary.providerCount) \(providerLabel): \(parts.joined(separator: " · "))"
    }

    @ViewBuilder
    private func allTabHubCardView(for card: AllTabHubCard) -> some View {
        switch card {
        case .activeSessions:
            if !store.visibleActiveSessions.isEmpty {
                ActiveSessionsCardView(sessions: store.visibleActiveSessions, now: store.now)
            }
        case .toolsAndMCP:
            if store.showsMCPCard {
                mcpActivityCard(showProviderHeaders: true)
            }
        case .sourceControl:
            if store.showsSourceControlCard {
                sourceControlCard()
            }
        }
    }

    private var cardsStack: some View {
        VStack(spacing: DS.Spacing.md) {
            if store.permissions.needsAttention {
                AppleNoticeBanner(
                    text: "AIStatsBar needs a permission to show everything.",
                    tone: .warning,
                    symbolOverride: "lock.fill",
                    actionTitle: "Review"
                ) {
                    OnboardingWindow.show(store: store, steps: [.permissions])
                }
            }

            if let message = store.transientBannerMessage {
                AppleNoticeBanner(
                    text: message,
                    tone: .success,
                    onDismiss: {
                        withAnimation(DS.Motion.resolved(DS.Motion.smooth, reduceMotion: reduceMotion)) {
                            store.transientBannerMessage = nil
                        }
                    }
                )
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if store.showShellHookPromptBanner && !store.isShellHookInstalled {
                VStack(alignment: .leading, spacing: 5) {
                    AppleNoticeBanner(
                        text: "Auto-switch new terminals to your active CLI account?",
                        tone: .info,
                        symbolOverride: "terminal",
                        actionTitle: "Enable",
                        onAction: {
                            do {
                                shellHookPromptError = nil
                                try store.installShellHook()
                            } catch {
                                shellHookPromptError = error.localizedDescription
                            }
                        },
                        onDismiss: {
                            withAnimation(DS.Motion.resolved(DS.Motion.smooth, reduceMotion: reduceMotion)) {
                                shellHookPromptError = nil
                                store.showShellHookPromptBanner = false
                            }
                        }
                    )

                    if let shellHookPromptError {
                        AppleNoticeBanner(text: shellHookPromptError, tone: .error)
                    }
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if let totalCost = store.allTabCostSummary {
                allTabTotalCostStrip(totalCost)
            }

            if store.selectedFilter == .all {
                ForEach(store.allTabHubCards(inTopZone: true)) { card in
                    allTabHubCardView(for: card)
                }
            }

            ForEach(store.visibleProviderGroups) { group in
                let snapshot = store.selectedSnapshot(for: group)
                let providerID = group.providerID
                let activeProfile = store.managedProfile(for: snapshot)
                let isActiveDefault = store.isActiveCLIDefault(for: snapshot)
                let activeCustomTag = store.customTag(for: snapshot)

                ProviderCardView(
                    snapshot: snapshot,
                    now: store.now,
                    accounts: group.accounts,
                    activeManagedProfile: activeProfile,
                    isActiveCLIDefault: isActiveDefault,
                    activeAccountCustomTag: activeCustomTag,
                    sessionContexts: store.cardSessionContexts(for: providerID),
                    collapseAdditionalSessions: store.selectedFilter == .all,
                    costSnapshot: store.costSnapshot(for: providerID),
                    mcpSummary: store.cardMCPSummary(for: providerID),
                    showBuiltInTools: store.showBuiltInTools,
                    gitRepositories: store.cardGitRepositories(for: providerID),
                    recentProjects: store.recentProjectRepositories(for: providerID),
                    embeddedSectionOrder: store.allTabHubCardOrder,
                    isDetailHighlighted: detailPanelController.activeProviderID == providerID,
                    isMCPDetailHighlighted: detailPanelController.activeTarget == .mcpActivity(providerFilter: providerID),
                    isSourceControlDetailHighlighted: detailPanelController.activeTarget == .sourceControl(providerFilter: providerID),
                    highlightedRepoPath: detailPanelController.hoveredSourceControlRepoPath,
                    onSelectAccount: { selected in
                        withAnimation(.easeInOut(duration: 0.14)) {
                            store.selectAccount(providerID: providerID, snapshot: selected)
                        }
                    },
                    onLaunchTerminal: { profile, workingDirectory in
                        let label = activeCustomTag
                            ?? profile?.resolvedDisplayLabel(emailOverride: snapshot.accountEmail)
                            ?? snapshot.accountEmail
                            ?? "System Default"
                        _ = store.launchAccountTerminal(
                            providerID: providerID,
                            profile: profile,
                            displayLabel: label,
                            workingDirectory: workingDirectory
                        )
                    },
                    onLaunchTerminalInPickedFolder: { profile in
                        let label = activeCustomTag
                            ?? profile?.resolvedDisplayLabel(emailOverride: snapshot.accountEmail)
                            ?? snapshot.accountEmail
                            ?? "System Default"
                        store.chooseProjectFolderAndLaunchTerminal(
                            providerID: providerID,
                            profile: profile,
                            displayLabel: label
                        )
                    },
                    onSignInProfile: { profile in
                        store.launchTerminalSignIn(command: profile.terminalLoginCommand)
                    },
                    onSetCLIDefault: { targetProfile in
                        try? store.setActiveCLIDefaultProfile(targetProfile, for: providerID)
                    },
                    onCopyExport: { profile in
                        store.copyShellExport(providerID: providerID, profile: profile)
                    },
                    onAddAccount: {
                        store.openAddAccount(for: providerID)
                    },
                    onSetAccountTag: { targetSnapshot, tag in
                        store.setAccountTag(tag, for: targetSnapshot)
                    },
                    onRemoveAccount: { targetSnapshot in
                        store.removeAccount(for: targetSnapshot)
                    },
                    onHoverProvider: { hovering in
                        detailPanelController.cardHoverChanged(
                            providerID: providerID,
                            isHovering: hovering,
                            store: store
                        )
                    },
                    onHoverMCP: { hovering in
                        detailPanelController.mcpHoverChanged(
                            isHovering: hovering,
                            providerFilter: providerID,
                            store: store
                        )
                    },
                    onHoverSourceControl: { hovering in
                        detailPanelController.sourceControlHoverChanged(
                            isHovering: hovering,
                            providerFilter: providerID,
                            store: store
                        )
                    },
                    onHoverSourceControlRepo: { repoPath in
                        detailPanelController.sourceControlRepoHoverChanged(
                            repoPath: repoPath,
                            providerFilter: providerID,
                            store: store
                        )
                    }
                )
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: CardFramePreferenceKey.self,
                            value: [providerID: proxy.frame(in: .named("popoverRoot"))]
                        )
                    }
                )
            }

            if case .provider = store.selectedFilter,
               store.showsMCPCard {
                mcpActivityCard(showProviderHeaders: false)
            }

            if case .provider = store.selectedFilter,
               store.showsSourceControlCard {
                sourceControlCard()
            }

            if case .provider(let providerID) = store.selectedFilter,
               store.hasServiceStatusSupport(for: providerID),
               store.serviceStatus(for: providerID) != nil || store.isLoadingServiceStatus(for: providerID) {
                ServiceStatusCardView(
                    status: store.serviceStatus(for: providerID),
                    isLoading: store.isLoadingServiceStatus(for: providerID),
                    isDetailHighlighted: detailPanelController.activeServiceStatusProviderID == providerID
                )
                .id("service-status-\(providerID.rawValue)")
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: ServiceStatusCardFramePreferenceKey.self,
                            value: proxy.frame(in: .named("popoverRoot"))
                        )
                    }
                )
                .onHover { hovering in
                    detailPanelController.serviceStatusHoverChanged(
                        providerID: providerID,
                        isHovering: hovering,
                        store: store
                    )
                }
            }

            if store.selectedFilter == .all {
                ForEach(store.allTabHubCards(inTopZone: false)) { card in
                    allTabHubCardView(for: card)
                }
            }

            if store.hiddenErrorCount > 0 {
                Button {
                    withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                        store.hideErroredProviders = false
                    }
                } label: {
                    Text("Show \(store.hiddenErrorCount) unavailable provider(s)")
                        .font(DS.Typography.caption)
                        .foregroundStyle(.primary)
                }
                .appleGlassButtonStyle(prominent: false)
                .padding(.top, 2)
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                GlassFilterPill(
                    title: "All",
                    isSelected: store.selectedFilter == .all,
                    namespace: filterLensNamespace
                ) {
                    store.selectedFilter = .all
                }

                ForEach(store.filterProviders) { snapshot in
                    let dotColor: Color = {
                        if snapshot.status.isError {
                            return DS.Colors.serviceStateText(.majorOutage, for: colorScheme)
                        }
                        guard let lowest = snapshot.lowestRemainingPercent else {
                            return Color.secondary.opacity(0.8)
                        }
                        return DS.Colors.severity(QuotaFormatter.severity(remainingPercent: lowest))
                    }()

                    GlassFilterPill(
                        title: snapshot.displayName,
                        isSelected: store.selectedFilter == .provider(snapshot.providerID),
                        dotColor: dotColor,
                        namespace: filterLensNamespace
                    ) {
                        store.selectedFilter = .provider(snapshot.providerID)
                    } leading: {
                        ProviderIconView(providerID: snapshot.providerID, size: 12)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.never)
        .appleSoftScrollEdges(.horizontal)
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            if store.isRefreshing {
                ProgressView()
                    .controlSize(.regular)
            } else {
                Image(systemName: "tray")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.secondary)
            }

            Text(store.isRefreshing ? "Loading provider quotas…" : "No active quota snapshots")
                .font(DS.Typography.cardTitle)
                .foregroundStyle(.primary)

            Button("Refresh Now") {
                Task {
                    await store.refresh(force: true)
                }
            }
            .appleGlassButtonStyle(prominent: true)
            .disabled(store.isRefreshing)
        }
        .padding(32)
        .frame(maxWidth: .infinity, minHeight: 160)
    }

    private var developerSignatureFooter: some View {
        HStack(spacing: 6) {
            Text("© 2026 \(store.developerName)")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Color.secondary.opacity(0.85))

            Spacer(minLength: 8)

            Text("AIStatsBar v\(store.appVersionDisplay)")
                .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                .foregroundStyle(Color.secondary.opacity(0.78))
                .monospacedDigit()
        }
        .padding(.horizontal, DS.Spacing.xl)
        .padding(.vertical, 6)
    }
}
