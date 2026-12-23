import Foundation

/// Operational health severity normalized across external status pages and live probes.
public enum ServiceOperationalState: String, Codable, Sendable, Comparable {
    case operational
    case maintenance
    case degraded
    case partialOutage
    case majorOutage
    case unknown

    public var severityRank: Int {
        switch self {
        case .unknown: return -1
        case .operational: return 0
        case .maintenance: return 1
        case .degraded: return 2
        case .partialOutage: return 3
        case .majorOutage: return 4
        }
    }

    public static func < (lhs: ServiceOperationalState, rhs: ServiceOperationalState) -> Bool {
        lhs.severityRank < rhs.severityRank
    }

    public var label: String {
        switch self {
        case .operational: return "Operational"
        case .maintenance: return "Maintenance"
        case .degraded: return "Degraded"
        case .partialOutage: return "Partial outage"
        case .majorOutage: return "Major outage"
        case .unknown: return "Unknown"
        }
    }

    /// Maps Statuspage, incident.io, and Google Cloud/Workspace status strings into normalized states.
    public static func fromStatuspageRaw(_ raw: String) -> ServiceOperationalState {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "operational", "none":
            return .operational
        case "under_maintenance", "maintenance":
            return .maintenance
        case "degraded_performance", "degraded", "minor", "service_information":
            return .degraded
        case "partial_outage", "major", "service_disruption":
            return .partialOutage
        case "major_outage", "full_outage", "critical", "service_outage":
            return .majorOutage
        default:
            return .unknown
        }
    }

    /// Returns the worst severity among known states (ignoring `.unknown` when any known state exists).
    public static func worst(of states: [ServiceOperationalState]) -> ServiceOperationalState {
        guard !states.isEmpty else { return .operational }
        let known = states.filter { $0 != .unknown }
        return known.max() ?? .unknown
    }
}

/// A single component or grouped service row reported on a provider's status feed.
public struct ServiceStatusComponent: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let name: String
    public let state: ServiceOperationalState
    public let detail: String?
    public let children: [ServiceStatusComponent]

    public init(
        id: String,
        name: String,
        state: ServiceOperationalState,
        detail: String? = nil,
        children: [ServiceStatusComponent] = []
    ) {
        self.id = id
        self.name = name
        self.state = state
        self.detail = detail
        self.children = children
    }
}

/// An ongoing service incident or maintenance event affecting a provider.
public struct ServiceStatusIncident: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let title: String
    public let state: ServiceOperationalState
    public let updatedAt: Date?
    public let url: URL?

    public init(
        id: String,
        title: String,
        state: ServiceOperationalState,
        updatedAt: Date? = nil,
        url: URL? = nil
    ) {
        self.id = id
        self.title = title
        self.state = state
        self.updatedAt = updatedAt
        self.url = url
    }
}

/// Aggregated live server status snapshot for an AI provider.
public struct ProviderServiceStatus: Identifiable, Equatable, Codable, Sendable {
    public var id: ProviderID { providerID }

    public let providerID: ProviderID
    public let overallState: ServiceOperationalState
    public let statusDescription: String
    public let components: [ServiceStatusComponent]
    public let activeIncidents: [ServiceStatusIncident]
    public let statusPageURL: URL?
    public let isLiveProbe: Bool
    public let updatedAt: Date

    public init(
        providerID: ProviderID,
        overallState: ServiceOperationalState,
        statusDescription: String,
        components: [ServiceStatusComponent] = [],
        activeIncidents: [ServiceStatusIncident] = [],
        statusPageURL: URL? = nil,
        isLiveProbe: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.providerID = providerID
        self.overallState = overallState
        self.statusDescription = statusDescription
        self.components = components
        self.activeIncidents = activeIncidents
        self.statusPageURL = statusPageURL
        self.isLiveProbe = isLiveProbe
        self.updatedAt = updatedAt
    }
}
