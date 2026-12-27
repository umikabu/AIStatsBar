import Foundation
import os

/// Remembers the last good snapshot per account so one slow or failed CLI call never blanks a card.
final class CLIUsageCache: Sendable {
    private struct Entry: Sendable {
        let snapshot: ProviderQuotaSnapshot
        let fetchedAt: Date
        var needsRefetch = false
    }

    /// Oldest reading still shown after a failed fetch before the error itself is surfaced.
    static let staleLimit: TimeInterval = 30 * 60

    private let entries = OSAllocatedUnfairLock<[String: Entry]>(initialState: [:])

    func store(_ snapshot: ProviderQuotaSnapshot, forKey key: String, at date: Date) {
        entries.withLock { $0[key] = Entry(snapshot: snapshot, fetchedAt: date) }
    }

    /// Forces the next fetch to query the CLI, keeping the readings as a fallback if that call fails.
    func markForRefetch() {
        entries.withLock { entries in
            for key in entries.keys { entries[key]?.needsRefetch = true }
        }
    }

    /// A reading recent enough to skip querying the CLI.
    func freshSnapshot(forKey key: String, maxAge: TimeInterval, now: Date) -> ProviderQuotaSnapshot? {
        guard entries.withLock({ $0[key]?.needsRefetch }) == false else { return nil }
        return snapshot(forKey: key, maxAge: maxAge, now: now)
    }

    /// Returns the cached snapshot when it is younger than `maxAge` and none of its windows has reset since.
    func snapshot(forKey key: String, maxAge: TimeInterval, now: Date) -> ProviderQuotaSnapshot? {
        guard let entry = entries.withLock({ $0[key] }),
              now.timeIntervalSince(entry.fetchedAt) < maxAge else {
            return nil
        }
        let hasResetWindow = entry.snapshot.rateWindows.contains { window in
            window.resetsAt.map { $0 <= now } ?? false
        }
        return hasResetWindow ? nil : entry.snapshot
    }
}
