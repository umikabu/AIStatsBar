import Foundation
import AIStatsBarCore

let claudeAdapter = ClaudeCLIUsageAdapter()
let codexAdapter = CodexCLIUsageAdapter()
let antigravityAdapter = AntigravityCLIAdapter()

do {
    async let claudeSnapshots = claudeAdapter.fetchSnapshots()
    async let codexSnapshots = codexAdapter.fetchSnapshots()
    async let antigravitySnapshots = antigravityAdapter.fetchSnapshots()
    async let costSnapshots = LocalUsageCostScanner.shared.costSnapshots()

    let merged = SnapshotMerger.merge([
        try await claudeSnapshots,
        try await codexSnapshots,
        try await antigravitySnapshots
    ])
    let costByProvider = Dictionary(
        uniqueKeysWithValues: await costSnapshots.map { ($0.providerID, $0) }
    )

    let now = Date()
    let uniqueProviders = Set(merged.map(\.providerID)).count
    print("AIStatsBar CLI Diagnostic (\(uniqueProviders) providers · \(merged.count) accounts detected)")
    print("==================================================")

    for snapshot in merged {
        let planPart = snapshot.planName.map { " [\($0)]" } ?? ""
        let labelPart = snapshot.accountLabel
            .flatMap { label -> String? in
                guard label.caseInsensitiveCompare(snapshot.displayName) != .orderedSame else { return nil }
                return " {\(label)}"
            } ?? ""
        let accountPart = snapshot.accountEmail.map { " (\($0))" } ?? ""
        print("\n[\(snapshot.displayName)]\(planPart)\(labelPart)\(accountPart) source=\(snapshot.source)")

        switch snapshot.status {
        case .ok:
            break
        case .partial(let notice):
            print("  Notice: \(notice)")
        case .error(let message):
            print("  Error: \(message)")
        }

        for window in snapshot.rateWindows {
            let remaining = QuotaFormatter.remainingPercentText(window.remainingPercent)
            let resetInfo: String
            if let resetsAt = window.resetsAt {
                resetInfo = "resets in \(QuotaFormatter.countdownText(until: resetsAt, now: now))"
            } else if let desc = window.resetDescription, !desc.isEmpty {
                resetInfo = desc
            } else {
                resetInfo = "no reset timestamp"
            }
            print("  - \(window.title): \(remaining) left (\(resetInfo))")
        }

        if let pace = snapshot.paceSummary {
            print("  Pace: \(pace)")
        }
        if let credits = snapshot.resetCreditsCount, credits > 0 {
            print("  Reset credits available: \(credits)")
        }
        if !snapshot.details.isEmpty {
            print("  Details:")
            for row in snapshot.details {
                let extra = row.secondaryValue.map { " (\($0))" } ?? ""
                print("    * \(row.label): \(row.value)\(extra)")
            }
        }
        if let cost = costByProvider[snapshot.providerID] {
            let totalText = QuotaFormatter.currencyText(cost.resolvedTotalCostUSD, currencyCode: cost.currencyCode)
            let tokensText = QuotaFormatter.compactTokenText(cost.resolvedTotalTokens)
            let avgDayText = QuotaFormatter.currencyText(cost.averageDailyCostUSD, currencyCode: cost.currencyCode)
            print("  Cost (\(cost.historyLabel)): \(totalText) · \(tokensText) tokens · avg \(avgDayText)/day")
            for model in cost.aggregatedModelSummaries {
                let mCost = QuotaFormatter.currencyText(model.totalCostUSD, currencyCode: cost.currencyCode)
                let mAvgDay = QuotaFormatter.currencyText(model.averageDailyCostUSD, currencyCode: cost.currencyCode)
                let mPerMillion = QuotaFormatter.currencyText(model.costPerMillionTokensUSD, currencyCode: cost.currencyCode)
                let mTokens = QuotaFormatter.compactTokenText(model.totalTokens)
                print("    - \(model.modelName): \(mCost) (avg \(mAvgDay)/d · \(mPerMillion)/1M) · \(mTokens)")
            }
        }
    }

    let sessions = LocalSessionContextScanner().scanActiveSessions()
    if !sessions.isEmpty {
        print("\nActive Session Contexts:")
        func printSubagents(_ subagents: [SessionContextSnapshot], indent: String) {
            for sub in subagents {
                let rolePart = sub.agentRole.map { "[\($0)] " } ?? ""
                let modelPart = sub.modelName.map { " [\($0)]" } ?? ""
                if sub.hasContextMetrics {
                    let pct = QuotaFormatter.usedPercentText(sub.usedPercent)
                    let used = QuotaFormatter.compactTokenText(sub.usedTokens)
                    let win = QuotaFormatter.compactTokenText(sub.contextWindowTokens)
                    print("\(indent)↳ [RUNNING] \(rolePart)\(sub.title)\(modelPart): \(pct) (\(used) / \(win))")
                } else {
                    print("\(indent)↳ [RUNNING] \(rolePart)\(sub.title)\(modelPart): awaiting token metrics")
                }
                if !sub.subagents.isEmpty {
                    printSubagents(sub.subagents, indent: indent + "  ")
                }
            }
        }

        for s in sessions {
            let liveTag = s.isLive ? "[LIVE] " : ""
            let modelPart = s.modelName.map { " [\($0)]" } ?? ""
            if s.hasContextMetrics {
                let pct = QuotaFormatter.usedPercentText(s.usedPercent)
                let used = QuotaFormatter.compactTokenText(s.usedTokens)
                let win = QuotaFormatter.compactTokenText(s.contextWindowTokens)
                let compact = QuotaFormatter.compactTokenText(s.compactThresholdTokens)
                let cal = s.isCompactCalibrated ? "calibrated" : "estimated"
                print("  - \(liveTag)\(s.providerID.displayName) · \(s.title)\(modelPart): \(pct) (\(used) / \(win), compact @ \(compact) \(cal))")
            } else {
                print("  - \(liveTag)\(s.providerID.displayName) · \(s.title)\(modelPart): awaiting token metrics")
            }
            if !s.subagents.isEmpty {
                printSubagents(s.subagents, indent: "      ")
            }
        }
    }

    let mcpSummaries = LocalMCPUsageScanner().scanAllProviders()
    if !mcpSummaries.isEmpty {
        print("\nMCP Activity (Last 30 days):")
        for summary in mcpSummaries {
            if !summary.usedServers.isEmpty {
                let usedText = summary.usedServers.map { server -> String in
                    let topPart = server.topTools.first.map { " (\($0.toolName))" } ?? ""
                    return "\(server.displayName) ×\(server.callCount)\(topPart)"
                }.joined(separator: ", ")
                print("  - \(summary.providerID.displayName): \(usedText)")
            } else {
                print("  - \(summary.providerID.displayName): (no calls observed)")
            }
            if !summary.configuredOnlyServers.isEmpty {
                let readyText = summary.configuredOnlyServers.map(\.displayName).joined(separator: ", ")
                print("      configured: \(readyText)")
            }
        }
    }
} catch {
    fputs("Error: \(error.localizedDescription)\n", stderr)
    exit(1)
}
