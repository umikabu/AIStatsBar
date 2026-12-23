import Foundation

/// Merges snapshots from multiple adapters by provider and account identity, preferring healthier
/// and fuller snapshots while preserving distinct accounts and supplementary metadata.
public enum SnapshotMerger {
    private static let preferredOrder: [String] = [
        "antigravity",
        "claude",
        "codex",
        "zai",
        "gemini",
        "copilot"
    ]

    public static func merge(_ snapshotGroups: [[ProviderQuotaSnapshot]]) -> [ProviderQuotaSnapshot] {
        var candidatesByProvider: [ProviderID: [ProviderQuotaSnapshot]] = [:]
        for group in snapshotGroups {
            for candidate in group {
                candidatesByProvider[candidate.providerID, default: []].append(candidate)
            }
        }

        var mergedResults: [ProviderQuotaSnapshot] = []
        for (_, candidates) in candidatesByProvider {
            mergedResults.append(contentsOf: mergeSameProviderCandidates(candidates))
        }

        return mergedResults.sorted { lhs, rhs in
            let leftRank = orderRank(for: lhs.providerID)
            let rightRank = orderRank(for: rhs.providerID)
            if leftRank != rightRank {
                return leftRank < rightRank
            }
            let providerCompare = lhs.providerID.rawValue.localizedCaseInsensitiveCompare(rhs.providerID.rawValue)
            if providerCompare != .orderedSame {
                return providerCompare == .orderedAscending
            }
            if lhs.isActiveAccount != rhs.isActiveAccount {
                return lhs.isActiveAccount && !rhs.isActiveAccount
            }
            let labelCompare = lhs.compactAccountLabel.localizedCaseInsensitiveCompare(rhs.compactAccountLabel)
            if labelCompare != .orderedSame {
                return labelCompare == .orderedAscending
            }
            return lhs.snapshotKey < rhs.snapshotKey
        }
    }

    /// Groups merged snapshots by `ProviderID` while preserving existing provider order.
    public static func groupByProvider(_ snapshots: [ProviderQuotaSnapshot]) -> [ProviderAccountGroup] {
        var orderedIDs: [ProviderID] = []
        var grouped: [ProviderID: [ProviderQuotaSnapshot]] = [:]

        for snapshot in snapshots {
            if grouped[snapshot.providerID] == nil {
                orderedIDs.append(snapshot.providerID)
                grouped[snapshot.providerID] = [snapshot]
            } else {
                grouped[snapshot.providerID]?.append(snapshot)
            }
        }

        return orderedIDs.compactMap { providerID in
            guard let accounts = grouped[providerID], !accounts.isEmpty else { return nil }
            return ProviderAccountGroup(providerID: providerID, accounts: accounts)
        }
    }

    private static func mergeSameProviderCandidates(_ candidates: [ProviderQuotaSnapshot]) -> [ProviderQuotaSnapshot] {
        var identified: [String: ProviderQuotaSnapshot] = [:]
        var unidentified: [ProviderQuotaSnapshot] = []

        for candidate in candidates {
            if let identity = normalizedIdentity(for: candidate) {
                if let existing = identified[identity] {
                    identified[identity] = chooseAndMerge(existing: existing, candidate: candidate)
                } else {
                    identified[identity] = candidate
                }
            } else {
                unidentified.append(candidate)
            }
        }

        guard !unidentified.isEmpty else {
            return Array(identified.values)
        }

        var mergedUnidentified = unidentified[0]
        for extra in unidentified.dropFirst() {
            mergedUnidentified = chooseAndMerge(existing: mergedUnidentified, candidate: extra)
        }

        if identified.isEmpty {
            return [mergedUnidentified]
        }

        let sortedKeys = identified.keys.sorted()
        let targetKey = sortedKeys.first(where: { identified[$0]?.isActiveAccount == true })
            ?? sortedKeys.first(where: {
                guard let kind = identified[$0]?.accountSourceKind else { return false }
                return kind == .primary || kind == .codexBarTokenAccount
            })

        if let targetKey, let target = identified[targetKey] {
            identified[targetKey] = chooseAndMerge(existing: target, candidate: mergedUnidentified)
            return Array(identified.values)
        }

        return Array(identified.values) + [mergedUnidentified]
    }

    private static func normalizedIdentity(for snapshot: ProviderQuotaSnapshot) -> String? {
        if let accountKey = snapshot.normalizedAccountKey {
            return accountKey
        }
        if let email = snapshot.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines),
           !email.isEmpty {
            return email.lowercased()
        }
        if let label = snapshot.accountLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !label.isEmpty {
            return label.lowercased()
        }
        return nil
    }

    private static func chooseAndMerge(
        existing: ProviderQuotaSnapshot,
        candidate: ProviderQuotaSnapshot
    ) -> ProviderQuotaSnapshot {
        if shouldPrefer(candidate, over: existing) {
            return mergeMetadata(winner: candidate, loser: existing)
        }
        return mergeMetadata(winner: existing, loser: candidate)
    }

    private static func mergeMetadata(
        winner: ProviderQuotaSnapshot,
        loser: ProviderQuotaSnapshot
    ) -> ProviderQuotaSnapshot {
        ProviderQuotaSnapshot(
            providerID: winner.providerID,
            displayName: winner.displayName,
            accountEmail: winner.accountEmail ?? loser.accountEmail,
            accountOrganization: winner.accountOrganization ?? loser.accountOrganization,
            planName: winner.planName ?? loser.planName,
            source: winner.source,
            rateWindows: winner.rateWindows,
            details: winner.details.isEmpty ? loser.details : winner.details,
            paceSummary: winner.paceSummary ?? loser.paceSummary,
            resetCreditsCount: winner.resetCreditsCount ?? loser.resetCreditsCount,
            resetCreditsExpiresAt: winner.resetCreditsExpiresAt ?? loser.resetCreditsExpiresAt,
            updatedAt: winner.updatedAt ?? loser.updatedAt,
            status: resolveMergedStatus(winner: winner, loser: loser),
            accountKey: winner.accountKey ?? loser.accountKey,
            accountLabel: winner.accountLabel ?? loser.accountLabel,
            accountSourceKind: winner.accountSourceKind != .primary ? winner.accountSourceKind : loser.accountSourceKind,
            isActiveAccount: winner.isActiveAccount || loser.isActiveAccount
        )
    }

    private static func resolveMergedStatus(
        winner: ProviderQuotaSnapshot,
        loser: ProviderQuotaSnapshot
    ) -> SnapshotStatus {
        if winner.providerID == .antigravity,
           case .partial = winner.status,
           loser.source == "agy-cli",
           case .error(let rawError) = loser.status {
            return .partial(formatAntigravityCLIFailurePartialMessage(from: rawError))
        }
        return winner.status
    }

    private static func formatAntigravityCLIFailurePartialMessage(from rawError: String) -> String {
        var cleaned = rawError
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        let prefixes = ["Antigravity CLI (agy) failed:", "Error:"]
        var strippedPrefix = true
        while strippedPrefix {
            strippedPrefix = false
            for prefix in prefixes {
                if let range = cleaned.range(of: prefix, options: [.anchored, .caseInsensitive]) {
                    cleaned = String(cleaned[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    strippedPrefix = true
                }
            }
        }

        if cleaned.isEmpty {
            cleaned = "CLI failed"
        } else if cleaned.count > 140 {
            cleaned = String(cleaned.prefix(139)).trimmingCharacters(in: .whitespaces) + "…"
        }

        return "Gemini pool unavailable (agy CLI: \(cleaned)). Showing Claude/GPT via OAuth."
    }

    private static func orderRank(for providerID: ProviderID) -> Int {
        preferredOrder.firstIndex(of: providerID.rawValue) ?? Int.max
    }

    private static func shouldPrefer(
        _ candidate: ProviderQuotaSnapshot,
        over existing: ProviderQuotaSnapshot
    ) -> Bool {
        let candidateRank = statusRank(candidate.status)
        let existingRank = statusRank(existing.status)
        if candidateRank != existingRank {
            return candidateRank > existingRank
        }

        if candidate.rateWindows.count != existing.rateWindows.count {
            return candidate.rateWindows.count > existing.rateWindows.count
        }

        switch (candidate.updatedAt, existing.updatedAt) {
        case (.some(let candidateDate), .some(let existingDate)):
            return candidateDate > existingDate
        case (.some, .none):
            return true
        case (.none, .some), (.none, .none):
            return false
        }
    }

    private static func statusRank(_ status: SnapshotStatus) -> Int {
        switch status {
        case .ok: return 3
        case .partial: return 2
        case .error: return 1
        }
    }
}
