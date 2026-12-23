import Foundation

/// Determines which provider (or aggregate) supplies the quota data shown in the menu bar.
public enum MenuBarSourceMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case lastClicked
    case pinnedProvider
    case multipleProviders
    case lowestAcrossAll

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .lastClicked:
            return "Last Clicked Provider"
        case .pinnedProvider:
            return "Pinned Provider"
        case .multipleProviders:
            return "Multiple Providers (5h)"
        case .lowestAcrossAll:
            return "Lowest Across All"
        }
    }
}

/// Determines which icon visualization appears in the menu bar label.
public enum MenuBarIconStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case logoAndRing
    case providerLogo
    case concentricRing

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .logoAndRing:
            return "Logo + Ring"
        case .providerLogo:
            return "Provider Logo"
        case .concentricRing:
            return "Concentric Ring"
        }
    }
}

/// Determines whether and how numeric percentages appear next to the menu bar icon.
public enum MenuBarPercentStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case dual5hWeekly
    case singleLowest
    case hidden

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dual5hWeekly:
            return "5h / Weekly (0%/86%)"
        case .singleLowest:
            return "Lowest Only (86%)"
        case .hidden:
            return "Hidden (Icon Only)"
        }
    }
}

/// Single provider slot displayed inside the multi-provider 5h menu bar strip.
public struct MenuBarProviderItem: Identifiable, Equatable, Sendable {
    public let providerID: ProviderID
    public let shortCode: String
    public let accountLabel: String?
    public let shortTermRemainingPercent: Double?
    public let shortTermResetsAt: Date?
    public let isAvailable: Bool
    public let percentText: String?
    public let resetCountdownText: String?

    public var id: ProviderID { providerID }

    public init(
        providerID: ProviderID,
        shortCode: String,
        accountLabel: String? = nil,
        shortTermRemainingPercent: Double?,
        shortTermResetsAt: Date? = nil,
        isAvailable: Bool,
        percentText: String?,
        resetCountdownText: String? = nil
    ) {
        self.providerID = providerID
        self.shortCode = shortCode
        self.accountLabel = accountLabel
        self.shortTermRemainingPercent = shortTermRemainingPercent
        self.shortTermResetsAt = shortTermResetsAt
        self.isAvailable = isAvailable
        self.percentText = percentText
        self.resetCountdownText = resetCountdownText
    }
}

/// Resolved menu bar state combining provider identity, ring gauges, and formatted percentage text.
public struct MenuBarPresentation: Equatable, Sendable {
    public let providerID: ProviderID?
    public let accountLabel: String?
    public let outerWeeklyRemainingPercent: Double?
    public let innerShortTermRemainingPercent: Double?
    public let lowestRemainingPercent: Double?
    public let contextPercent: Double?
    public let shortTermResetsAt: Date?
    public let longTermResetsAt: Date?
    public let labelText: String?
    public let multiProviderItems: [MenuBarProviderItem]
    public let contextLabelText: String?

    public var isMultiProvider: Bool {
        !multiProviderItems.isEmpty
    }

    public init(
        providerID: ProviderID?,
        accountLabel: String? = nil,
        outerWeeklyRemainingPercent: Double?,
        innerShortTermRemainingPercent: Double?,
        lowestRemainingPercent: Double?,
        contextPercent: Double? = nil,
        shortTermResetsAt: Date? = nil,
        longTermResetsAt: Date? = nil,
        labelText: String?,
        multiProviderItems: [MenuBarProviderItem] = [],
        contextLabelText: String? = nil
    ) {
        self.providerID = providerID
        self.accountLabel = accountLabel
        self.outerWeeklyRemainingPercent = outerWeeklyRemainingPercent
        self.innerShortTermRemainingPercent = innerShortTermRemainingPercent
        self.lowestRemainingPercent = lowestRemainingPercent
        self.contextPercent = contextPercent
        self.shortTermResetsAt = shortTermResetsAt
        self.longTermResetsAt = longTermResetsAt
        self.labelText = labelText
        self.multiProviderItems = multiProviderItems
        self.contextLabelText = contextLabelText
    }
}

/// Pure resolver that separates provider source selection from percentage formatting.
public enum MenuBarPresentationResolver {
    private static let defaultMultiProviderPriority: [ProviderID] = [
        .antigravity,
        .claude,
        .codex
    ]

    /// Returns a compact 3-letter uppercase code for menu bar badges and accessibility summaries.
    public static func shortMenuBarCode(for providerID: ProviderID) -> String {
        switch providerID.rawValue.lowercased() {
        case "antigravity":
            return "AGY"
        case "claude", "claudeplatform", "anthropic":
            return "CLD"
        case "codex", "openai":
            return "CDX"
        case "gemini", "vertexai":
            return "GEM"
        case "zai":
            return "ZAI"
        case "kimi", "moonshot":
            return "KMI"
        case "cursor":
            return "CUR"
        case "copilot":
            return "CPL"
        case "windsurf":
            return "WND"
        case "deepseek":
            return "DSK"
        case "openrouter":
            return "OPR"
        case "grok", "xai":
            return "XAI"
        case "groq", "groqcloud":
            return "GRQ"
        default:
            let asciiAlnum = providerID.displayName.unicodeScalars.compactMap { scalar -> Character? in
                guard scalar.isASCII else { return nil }
                let ch = Character(scalar)
                return (ch.isLetter || ch.isNumber) ? ch : nil
            }
            if !asciiAlnum.isEmpty {
                return String(asciiAlnum.prefix(3)).uppercased()
            }
            return String(providerID.rawValue.prefix(3)).uppercased()
        }
    }

    /// Selects default providers for multi-provider mode, prioritizing Antigravity, Claude, and Codex.
    public static func defaultMultiProviderIDs(
        from snapshots: [ProviderQuotaSnapshot],
        limit: Int = 4
    ) -> [ProviderID] {
        let cap = max(1, limit)
        let healthyGroups = SnapshotMerger.groupByProvider(snapshots).filter { group in
            group.accounts.contains { !$0.status.isError }
        }
        guard !healthyGroups.isEmpty else {
            return Array(defaultMultiProviderPriority.prefix(cap))
        }

        let healthyIDs = healthyGroups.map(\.providerID)
        var selected: [ProviderID] = []
        for preferred in defaultMultiProviderPriority where healthyIDs.contains(preferred) {
            selected.append(preferred)
            if selected.count >= cap {
                return selected
            }
        }
        for id in healthyIDs where !selected.contains(id) {
            selected.append(id)
            if selected.count >= cap {
                break
            }
        }
        return selected
    }

    public static func resolve(
        snapshots: [ProviderQuotaSnapshot],
        sourceMode: MenuBarSourceMode,
        lastSelectedProviderID: ProviderID,
        pinnedProviderID: ProviderID,
        percentStyle: MenuBarPercentStyle,
        activeSessions: [SessionContextSnapshot] = [],
        showContextPercent: Bool = false,
        showResetCountdowns: Bool = false,
        selectedAccountKeysByProvider: [ProviderID: String] = [:],
        multiProviderIDs: [ProviderID] = [],
        now: Date = Date()
    ) -> MenuBarPresentation {
        let parentSessions = activeSessions.filter { !$0.isSubagent }

        if sourceMode == .multipleProviders {
            return resolveMultipleProviders(
                snapshots: snapshots,
                multiProviderIDs: multiProviderIDs,
                percentStyle: percentStyle,
                parentSessions: parentSessions,
                showContextPercent: showContextPercent,
                showResetCountdowns: showResetCountdowns,
                selectedAccountKeysByProvider: selectedAccountKeysByProvider,
                now: now
            )
        }

        let matchedSession: SessionContextSnapshot?
        let base: MenuBarPresentation

        switch sourceMode {
        case .lastClicked:
            matchedSession = preferredParentSession(
                in: parentSessions,
                providerID: lastSelectedProviderID
            )
            base = resolveSingleProvider(
                targetProviderID: lastSelectedProviderID,
                snapshots: snapshots,
                percentStyle: percentStyle,
                selectedAccountKeysByProvider: selectedAccountKeysByProvider
            )
        case .pinnedProvider:
            matchedSession = preferredParentSession(
                in: parentSessions,
                providerID: pinnedProviderID
            )
            base = resolveSingleProvider(
                targetProviderID: pinnedProviderID,
                snapshots: snapshots,
                percentStyle: percentStyle,
                selectedAccountKeysByProvider: selectedAccountKeysByProvider
            )
        case .multipleProviders:
            // Handled above before switching on single/aggregate modes.
            return resolveMultipleProviders(
                snapshots: snapshots,
                multiProviderIDs: multiProviderIDs,
                percentStyle: percentStyle,
                parentSessions: parentSessions,
                showContextPercent: showContextPercent,
                showResetCountdowns: showResetCountdowns,
                selectedAccountKeysByProvider: selectedAccountKeysByProvider,
                now: now
            )
        case .lowestAcrossAll:
            let liveParents = parentSessions.filter(\.isLive)
            let liveWithMetrics = liveParents.filter(\.hasContextMetrics)
            let allWithMetrics = parentSessions.filter(\.hasContextMetrics)
            let pool = !liveWithMetrics.isEmpty
                ? liveWithMetrics
                : (!liveParents.isEmpty ? liveParents : (!allWithMetrics.isEmpty ? allWithMetrics : parentSessions))
            matchedSession = pool.max(by: { $0.updatedAt < $1.updatedAt })
            base = resolveAggregate(
                snapshots: snapshots,
                percentStyle: percentStyle,
                selectedAccountKeysByProvider: selectedAccountKeysByProvider
            )
        }

        var partsLabel = base.labelText
        if showResetCountdowns,
           let resetTag = QuotaFormatter.menuBarResetText(
               shortTermResetsAt: base.shortTermResetsAt,
               longTermResetsAt: base.longTermResetsAt,
               now: now
           ) {
            partsLabel = partsLabel.map { "\($0) \(resetTag)" } ?? resetTag
        }

        let contextPercent = (matchedSession?.hasContextMetrics == true) ? matchedSession?.usedPercent : nil
        let finalLabel: String?
        if showContextPercent, let contextPercent {
            let ctxTag = "ctx \(QuotaFormatter.usedPercentText(contextPercent))"
            if let partsLabel {
                finalLabel = "\(partsLabel) · \(ctxTag)"
            } else {
                finalLabel = ctxTag
            }
        } else {
            finalLabel = partsLabel
        }

        return MenuBarPresentation(
            providerID: base.providerID,
            accountLabel: base.accountLabel,
            outerWeeklyRemainingPercent: base.outerWeeklyRemainingPercent,
            innerShortTermRemainingPercent: base.innerShortTermRemainingPercent,
            lowestRemainingPercent: base.lowestRemainingPercent,
            contextPercent: contextPercent,
            shortTermResetsAt: base.shortTermResetsAt,
            longTermResetsAt: base.longTermResetsAt,
            labelText: finalLabel
        )
    }

    private static func resolveMultipleProviders(
        snapshots: [ProviderQuotaSnapshot],
        multiProviderIDs: [ProviderID],
        percentStyle: MenuBarPercentStyle,
        parentSessions: [SessionContextSnapshot],
        showContextPercent: Bool,
        showResetCountdowns: Bool,
        selectedAccountKeysByProvider: [ProviderID: String],
        now: Date
    ) -> MenuBarPresentation {
        var dedupedIDs: [ProviderID] = []
        var seenIDs = Set<ProviderID>()
        for id in multiProviderIDs where seenIDs.insert(id).inserted {
            dedupedIDs.append(id)
        }
        let targetIDs = dedupedIDs.isEmpty
            ? defaultMultiProviderIDs(from: snapshots)
            : dedupedIDs

        var items: [MenuBarProviderItem] = []
        items.reserveCapacity(targetIDs.count)
        var availableShortWindows: [RateWindow] = []

        for providerID in targetIDs {
            let shortCode = shortMenuBarCode(for: providerID)
            let matchingCount = snapshots.filter { $0.providerID == providerID }.count
            guard let snapshot = selectActiveSnapshot(
                for: providerID,
                from: snapshots,
                selectedAccountKeysByProvider: selectedAccountKeysByProvider
            ), !snapshot.status.isError else {
                items.append(
                    MenuBarProviderItem(
                        providerID: providerID,
                        shortCode: shortCode,
                        accountLabel: nil,
                        shortTermRemainingPercent: nil,
                        shortTermResetsAt: nil,
                        isAvailable: false,
                        percentText: percentStyle == .hidden ? nil : "—",
                        resetCountdownText: nil
                    )
                )
                continue
            }

            let shortWindow = snapshot.primaryShortTermWindow
            if let shortWindow {
                availableShortWindows.append(shortWindow)
            }
            let remaining = shortWindow?.remainingPercent ?? snapshot.lowestRemainingPercent
            let resetsAt = shortWindow?.resetsAt
            let resolvedPercentText: String? = {
                guard percentStyle != .hidden else { return nil }
                return remaining.map(QuotaFormatter.compactMenuBarPercentText) ?? "—"
            }()
            let resolvedResetText: String? = {
                guard showResetCountdowns, let resetsAt else { return nil }
                return QuotaFormatter.compactMenuBarCountdownText(until: resetsAt, now: now)
            }()
            let resolvedAccountLabel = snapshot.accountLabel ?? (matchingCount > 1 ? snapshot.compactAccountLabel : nil)

            items.append(
                MenuBarProviderItem(
                    providerID: providerID,
                    shortCode: shortCode,
                    accountLabel: resolvedAccountLabel,
                    shortTermRemainingPercent: remaining,
                    shortTermResetsAt: resetsAt,
                    isAvailable: remaining != nil,
                    percentText: resolvedPercentText,
                    resetCountdownText: resolvedResetText
                )
            )
        }

        let targetSet = Set(targetIDs)
        let matchedSession = parentSessions
            .filter { targetSet.contains($0.providerID) }
            .max { lhs, rhs in
                if lhs.isLive != rhs.isLive {
                    return !lhs.isLive
                }
                if lhs.hasContextMetrics != rhs.hasContextMetrics {
                    return !lhs.hasContextMetrics
                }
                return lhs.updatedAt < rhs.updatedAt
            }

        let contextPercent = (matchedSession?.hasContextMetrics == true) ? matchedSession?.usedPercent : nil
        let contextLabelText: String? = {
            guard showContextPercent, let contextPercent else { return nil }
            return "ctx \(QuotaFormatter.usedPercentText(contextPercent))"
        }()

        let itemSummaries: [String] = items.map { item in
            var parts: [String] = [item.shortCode]
            if let percentText = item.percentText {
                parts.append(percentText)
            }
            if let resetCountdownText = item.resetCountdownText {
                parts.append("(\(resetCountdownText))")
            }
            return parts.joined(separator: " ")
        }
        var summaryParts = itemSummaries
        if let contextLabelText {
            summaryParts.append(contextLabelText)
        }
        let finalLabel: String? = summaryParts.isEmpty ? nil : summaryParts.joined(separator: " · ")

        let lowestShortTerm = items.compactMap(\.shortTermRemainingPercent).min()
        let earliestShortReset = pickLowestWindow(availableShortWindows)?.resetsAt

        return MenuBarPresentation(
            providerID: items.first?.providerID,
            accountLabel: nil,
            outerWeeklyRemainingPercent: nil,
            innerShortTermRemainingPercent: lowestShortTerm,
            lowestRemainingPercent: lowestShortTerm,
            contextPercent: contextPercent,
            shortTermResetsAt: earliestShortReset,
            longTermResetsAt: nil,
            labelText: finalLabel,
            multiProviderItems: items,
            contextLabelText: contextLabelText
        )
    }

    private static func preferredParentSession(
        in parentSessions: [SessionContextSnapshot],
        providerID: ProviderID
    ) -> SessionContextSnapshot? {
        parentSessions
            .filter { $0.providerID == providerID }
            .max { lhs, rhs in
                if lhs.isLive != rhs.isLive {
                    return !lhs.isLive
                }
                if lhs.hasContextMetrics != rhs.hasContextMetrics {
                    return !lhs.hasContextMetrics
                }
                return lhs.updatedAt < rhs.updatedAt
            }
    }

    public static func selectActiveSnapshot(
        for providerID: ProviderID,
        from snapshots: [ProviderQuotaSnapshot],
        selectedAccountKeysByProvider: [ProviderID: String]
    ) -> ProviderQuotaSnapshot? {
        let matching = snapshots.filter { $0.providerID == providerID }
        guard !matching.isEmpty else { return nil }

        if let preferredKey = selectedAccountKeysByProvider[providerID]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !preferredKey.isEmpty,
           let matched = matching.first(where: { candidate in
               candidate.snapshotKey.caseInsensitiveCompare(preferredKey) == .orderedSame ||
                   (candidate.accountKey?.caseInsensitiveCompare(preferredKey) == .orderedSame)
           }) {
            return matched
        }

        if let activeHealthy = matching.first(where: { !$0.status.isError && $0.isActiveAccount }) {
            return activeHealthy
        }
        if let firstHealthy = matching.first(where: { !$0.status.isError }) {
            return firstHealthy
        }
        return matching.first
    }

    private static func resolveSingleProvider(
        targetProviderID: ProviderID,
        snapshots: [ProviderQuotaSnapshot],
        percentStyle: MenuBarPercentStyle,
        selectedAccountKeysByProvider: [ProviderID: String]
    ) -> MenuBarPresentation {
        let matchingCount = snapshots.filter { $0.providerID == targetProviderID }.count
        guard let snapshot = selectActiveSnapshot(
            for: targetProviderID,
            from: snapshots,
            selectedAccountKeysByProvider: selectedAccountKeysByProvider
        ), !snapshot.status.isError else {
            return MenuBarPresentation(
                providerID: targetProviderID,
                accountLabel: nil,
                outerWeeklyRemainingPercent: nil,
                innerShortTermRemainingPercent: nil,
                lowestRemainingPercent: nil,
                labelText: nil
            )
        }

        let shortWindow = snapshot.primaryShortTermWindow
        let longWindow = snapshot.primaryLongTermWindow
        let shortTerm = shortWindow?.remainingPercent
        let longTerm = longWindow?.remainingPercent
        let lowest = snapshot.lowestRemainingPercent
        let labelText = formatLabel(
            shortTermRemaining: shortTerm,
            longTermRemaining: longTerm,
            fallbackLowestRemaining: lowest,
            percentStyle: percentStyle
        )
        let resolvedAccountLabel = snapshot.accountLabel ?? (matchingCount > 1 ? snapshot.compactAccountLabel : nil)

        return MenuBarPresentation(
            providerID: targetProviderID,
            accountLabel: resolvedAccountLabel,
            outerWeeklyRemainingPercent: longTerm ?? lowest,
            innerShortTermRemainingPercent: shortTerm,
            lowestRemainingPercent: lowest,
            shortTermResetsAt: shortWindow?.resetsAt,
            longTermResetsAt: longWindow?.resetsAt,
            labelText: labelText
        )
    }

    private static func resolveAggregate(
        snapshots: [ProviderQuotaSnapshot],
        percentStyle: MenuBarPercentStyle,
        selectedAccountKeysByProvider: [ProviderID: String]
    ) -> MenuBarPresentation {
        let activePerProvider = SnapshotMerger.groupByProvider(snapshots).compactMap { group in
            selectActiveSnapshot(
                for: group.providerID,
                from: group.accounts,
                selectedAccountKeysByProvider: selectedAccountKeysByProvider
            )
        }
        let healthy = activePerProvider.filter { !$0.status.isError }
        let shortWindow = pickLowestWindow(healthy.compactMap(\.primaryShortTermWindow))
        let longWindow = pickLowestWindow(healthy.compactMap(\.primaryLongTermWindow))
        let shortTermMin = shortWindow?.remainingPercent
        let longTermMin = longWindow?.remainingPercent
        let lowestMin = healthy.compactMap(\.lowestRemainingPercent).min()
        let outerRingMin = longTermMin ?? lowestMin

        let labelText = formatLabel(
            shortTermRemaining: shortTermMin,
            longTermRemaining: longTermMin,
            fallbackLowestRemaining: lowestMin,
            percentStyle: percentStyle
        )

        return MenuBarPresentation(
            providerID: nil,
            accountLabel: nil,
            outerWeeklyRemainingPercent: outerRingMin,
            innerShortTermRemainingPercent: shortTermMin,
            lowestRemainingPercent: lowestMin,
            shortTermResetsAt: shortWindow?.resetsAt,
            longTermResetsAt: longWindow?.resetsAt,
            labelText: labelText
        )
    }

    private static func pickLowestWindow(_ windows: [RateWindow]) -> RateWindow? {
        windows.min { lhs, rhs in
            if abs(lhs.remainingPercent - rhs.remainingPercent) > 1e-6 {
                return lhs.remainingPercent < rhs.remainingPercent
            }
            switch (lhs.resetsAt, rhs.resetsAt) {
            case (.some(let lDate), .some(let rDate)):
                return lDate < rDate
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                return false
            }
        }
    }

    private static func formatLabel(
        shortTermRemaining: Double?,
        longTermRemaining: Double?,
        fallbackLowestRemaining: Double?,
        percentStyle: MenuBarPercentStyle
    ) -> String? {
        switch percentStyle {
        case .dual5hWeekly:
            return QuotaFormatter.menuBarPercentText(
                shortTermRemaining: shortTermRemaining,
                longTermRemaining: longTermRemaining,
                fallbackLowestRemaining: fallbackLowestRemaining,
                showDual: true
            )
        case .singleLowest:
            return QuotaFormatter.menuBarPercentText(
                shortTermRemaining: shortTermRemaining,
                longTermRemaining: longTermRemaining,
                fallbackLowestRemaining: fallbackLowestRemaining,
                showDual: false
            )
        case .hidden:
            return nil
        }
    }
}
