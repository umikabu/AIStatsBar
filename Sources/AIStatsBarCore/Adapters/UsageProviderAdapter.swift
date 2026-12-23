import Foundation

/// Contract implemented by all AI provider data sources (CLI wrappers, direct API adapters, etc.).
public protocol UsageProviderAdapter: Sendable {
    var adapterName: String { get }
    func fetchSnapshots() async throws -> [ProviderQuotaSnapshot]
}
