import Foundation
import os

/// Result returned by `StatusHTTPFetching` including measured round-trip latency.
public struct StatusHTTPResponse: Sendable {
    public let statusCode: Int
    public let data: Data
    public let elapsedMilliseconds: Int

    public init(statusCode: Int, data: Data, elapsedMilliseconds: Int) {
        self.statusCode = statusCode
        self.data = data
        self.elapsedMilliseconds = max(0, elapsedMilliseconds)
    }
}

/// Minimal HTTP transport interface for status feeds and endpoint probes.
public protocol StatusHTTPFetching: Sendable {
    func fetch(url: URL, method: String, timeout: TimeInterval) async throws -> StatusHTTPResponse
}

/// Default `URLSession`-backed fetcher bypassing caches for live status checks.
public struct URLSessionStatusHTTPFetcher: StatusHTTPFetching {
    public init() {}

    public func fetch(url: URL, method: String, timeout: TimeInterval) async throws -> StatusHTTPResponse {
        var request = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: timeout
        )
        request.httpMethod = method
        request.setValue("AIStatsBar/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let startNs = DispatchTime.now().uptimeNanoseconds
        let (data, response) = try await AIStatsBarURLSession.shared.data(for: request)
        let elapsedMs = max(1, Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000))
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        return StatusHTTPResponse(statusCode: statusCode, data: data, elapsedMilliseconds: elapsedMs)
    }
}

/// Product identifier watched inside Google Cloud or Workspace status feeds.
public struct GoogleWatchedProduct: Equatable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Configuration for a single Google incidents JSON feed and the products it covers.
public struct GoogleStatusFeedSpec: Equatable, Sendable {
    public let feedURL: URL
    public let baseURL: URL
    public let products: [GoogleWatchedProduct]

    public init(feedURL: URL, baseURL: URL, products: [GoogleWatchedProduct]) {
        self.feedURL = feedURL
        self.baseURL = baseURL
        self.products = products
    }
}

/// Target HTTP endpoint used when a vendor lacks a machine-readable status page.
public struct EndpointProbeSpec: Equatable, Sendable {
    public let id: String
    public let name: String
    public let url: URL

    public init(id: String, name: String, url: URL) {
        self.id = id
        self.name = name
        self.url = url
    }
}

/// Status source specification for a provider.
public enum ProviderStatusEndpoint: Equatable, Sendable {
    case incidentIO(host: String, pageURL: URL)
    case statuspageV2(summaryURL: URL, pageURL: URL, excludeNameSubstrings: [String])
    case googleStatusFeeds(feeds: [GoogleStatusFeedSpec], pageURL: URL)
    case httpEndpointProbes(probes: [EndpointProbeSpec], pageURL: URL)
}

/// Registry mapping known AI providers to their official status feeds or liveness probes.
public enum ProviderStatusCatalog {
    private static let gcpFeedURL = URL(string: "https://status.cloud.google.com/incidents.json")!
    private static let gcpBaseURL = URL(string: "https://status.cloud.google.com/")!
    private static let gwsFeedURL = URL(string: "https://www.google.com/appsstatus/dashboard/incidents.json")!
    private static let gwsBaseURL = URL(string: "https://www.google.com/appsstatus/dashboard/")!

    public static func endpoint(for providerID: ProviderID) -> ProviderStatusEndpoint? {
        if let catalogEndpoint = ParametricCatalogStore.shared.activeCatalog.statusEndpoint(for: providerID) {
            return catalogEndpoint
        }
        switch providerID {
        case .codex, ProviderID("openai"):
            return .incidentIO(
                host: "status.openai.com",
                pageURL: URL(string: "https://status.openai.com")!
            )

        case .claude, ProviderID("anthropic"):
            return .statuspageV2(
                summaryURL: URL(string: "https://status.claude.com/api/v2/summary.json")!,
                pageURL: URL(string: "https://status.claude.com")!,
                excludeNameSubstrings: []
            )

        case .antigravity:
            return .googleStatusFeeds(
                feeds: [
                    GoogleStatusFeedSpec(
                        feedURL: gcpFeedURL,
                        baseURL: gcpBaseURL,
                        products: [
                            GoogleWatchedProduct(id: "hZpxrZf6wIdajCN6y30V", name: "Google Antigravity"),
                            GoogleWatchedProduct(id: "Z0FZJAMvEB4j3NbCJs6B", name: "Vertex Gemini API"),
                            GoogleWatchedProduct(id: "deUeOEPYanfJ9w8cpyBJ", name: "Gemini Code Assist")
                        ]
                    ),
                    GoogleStatusFeedSpec(
                        feedURL: gwsFeedURL,
                        baseURL: gwsBaseURL,
                        products: [
                            GoogleWatchedProduct(id: "npdyhgECDJ6tB66MxXyo", name: "Gemini")
                        ]
                    )
                ],
                pageURL: URL(string: "https://status.cloud.google.com")!
            )

        case .gemini:
            return .googleStatusFeeds(
                feeds: [
                    GoogleStatusFeedSpec(
                        feedURL: gwsFeedURL,
                        baseURL: gwsBaseURL,
                        products: [
                            GoogleWatchedProduct(id: "npdyhgECDJ6tB66MxXyo", name: "Gemini"),
                            GoogleWatchedProduct(id: "sqTm5ZmzCmb66kvyzcNS", name: "Gemini Notebook")
                        ]
                    ),
                    GoogleStatusFeedSpec(
                        feedURL: gcpFeedURL,
                        baseURL: gcpBaseURL,
                        products: [
                            GoogleWatchedProduct(id: "Z0FZJAMvEB4j3NbCJs6B", name: "Vertex Gemini API"),
                            GoogleWatchedProduct(id: "deUeOEPYanfJ9w8cpyBJ", name: "Gemini Code Assist")
                        ]
                    )
                ],
                pageURL: gwsBaseURL
            )

        case .vertexai:
            return .googleStatusFeeds(
                feeds: [
                    GoogleStatusFeedSpec(
                        feedURL: gcpFeedURL,
                        baseURL: gcpBaseURL,
                        products: [
                            GoogleWatchedProduct(id: "Z0FZJAMvEB4j3NbCJs6B", name: "Vertex Gemini API"),
                            GoogleWatchedProduct(id: "sdXM79fz1FS6ekNpu37K", name: "Vertex AI Online Prediction"),
                            GoogleWatchedProduct(id: "s0huLpuA7LiYVMlVc8lv", name: "Vertex AI Agent Engine"),
                            GoogleWatchedProduct(id: "yVW8aiPWipjd3j67XzDL", name: "Vertex AI Batch Prediction")
                        ]
                    )
                ],
                pageURL: URL(string: "https://status.cloud.google.com")!
            )

        case .zai:
            return .httpEndpointProbes(
                probes: [
                    EndpointProbeSpec(id: "zai-api", name: "Z.AI API", url: URL(string: "https://api.z.ai")!),
                    EndpointProbeSpec(id: "zai-chat", name: "Z.AI Chat", url: URL(string: "https://chat.z.ai")!)
                ],
                pageURL: URL(string: "https://z.ai")!
            )

        case .copilot:
            return .statuspageV2(
                summaryURL: URL(string: "https://www.githubstatus.com/api/v2/summary.json")!,
                pageURL: URL(string: "https://www.githubstatus.com")!,
                excludeNameSubstrings: ["Visit www.githubstatus.com"]
            )

        case .cursor:
            return .statuspageV2(
                summaryURL: URL(string: "https://status.cursor.com/api/v2/summary.json")!,
                pageURL: URL(string: "https://status.cursor.com")!,
                excludeNameSubstrings: []
            )

        case .windsurf:
            return .statuspageV2(
                summaryURL: URL(string: "https://status.windsurf.com/api/v2/summary.json")!,
                pageURL: URL(string: "https://status.windsurf.com")!,
                excludeNameSubstrings: []
            )

        case .mistral:
            return .statuspageV2(
                summaryURL: URL(string: "https://status.mistral.ai/api/v2/summary.json")!,
                pageURL: URL(string: "https://status.mistral.ai")!,
                excludeNameSubstrings: []
            )

        case .perplexity:
            return .incidentIO(
                host: "status.perplexity.com",
                pageURL: URL(string: "https://status.perplexity.com")!
            )

        case .elevenlabs:
            return .incidentIO(
                host: "status.elevenlabs.io",
                pageURL: URL(string: "https://status.elevenlabs.io")!
            )

        case .fireworks:
            return .incidentIO(
                host: "status.fireworks.ai",
                pageURL: URL(string: "https://status.fireworks.ai")!
            )

        case .notion:
            return .incidentIO(
                host: "www.notion-status.com",
                pageURL: URL(string: "https://www.notion-status.com")!
            )

        case .vercel, .v0:
            return .statuspageV2(
                summaryURL: URL(string: "https://www.vercel-status.com/api/v2/summary.json")!,
                pageURL: URL(string: "https://www.vercel-status.com")!,
                excludeNameSubstrings: []
            )

        case .moonshot, .kimi:
            return .statuspageV2(
                summaryURL: URL(string: "https://status.moonshot.cn/api/v2/summary.json")!,
                pageURL: URL(string: "https://status.moonshot.cn")!,
                excludeNameSubstrings: []
            )

        case .deepseek:
            return .httpEndpointProbes(
                probes: [
                    EndpointProbeSpec(id: "deepseek-api", name: "DeepSeek API", url: URL(string: "https://api.deepseek.com")!),
                    EndpointProbeSpec(id: "deepseek-chat", name: "DeepSeek Chat", url: URL(string: "https://chat.deepseek.com")!)
                ],
                pageURL: URL(string: "https://status.deepseek.com")!
            )

        case .openrouter:
            return .httpEndpointProbes(
                probes: [
                    EndpointProbeSpec(id: "openrouter-api", name: "OpenRouter API", url: URL(string: "https://openrouter.ai/api/v1/models")!)
                ],
                pageURL: URL(string: "https://status.openrouter.ai")!
            )

        case .groq:
            return .httpEndpointProbes(
                probes: [
                    EndpointProbeSpec(id: "groq-api", name: "Groq API", url: URL(string: "https://api.groq.com")!)
                ],
                pageURL: URL(string: "https://status.groq.com")!
            )

        case .xai, .grok:
            return .httpEndpointProbes(
                probes: [
                    EndpointProbeSpec(id: "xai-api", name: "xAI API", url: URL(string: "https://api.x.ai")!)
                ],
                pageURL: URL(string: "https://status.x.ai")!
            )

        default:
            return nil
        }
    }
}

/// Errors thrown by pure JSON status decoders.
public enum ServiceStatusParseError: Error, LocalizedError, Sendable {
    case invalidHTTPStatus(Int)
    case invalidPayload(String)

    public var errorDescription: String? {
        switch self {
        case .invalidHTTPStatus(let code):
            return "Status feed returned HTTP \(code)"
        case .invalidPayload(let reason):
            return "Failed to parse status feed payload: \(reason)"
        }
    }
}

/// Pure static decoders for incident.io, Atlassian Statuspage v2, and Google incident feeds.
public enum ServiceStatusParser {
    // MARK: - incident.io proxy JSON

    private struct IncidentIOEnvelopeDTO: Decodable {
        let summary: IncidentIOSummaryDTO
    }

    private struct IncidentIOSummaryDTO: Decodable {
        let public_url: String?
        let structure: IncidentIOStructureDTO?
        let components: [IncidentIOFlatComponentDTO]?
        let affected_components: [IncidentIOAffectedComponentDTO]?
        let ongoing_incidents: [IncidentIOIncidentDTO]?
        let in_progress_maintenances: [IncidentIOMaintenanceDTO]?
        let scheduled_maintenances: [IncidentIOMaintenanceDTO]?
    }

    private struct IncidentIOStructureDTO: Decodable {
        let items: [IncidentIOStructureItemDTO]?
    }

    private struct IncidentIOStructureItemDTO: Decodable {
        let component_id: String?
        let name: String?
        let hidden: Bool?
        let component: IncidentIOChildComponentDTO?
        let group: IncidentIOGroupDTO?

        var resolvedComponentID: String? {
            component_id ?? component?.resolvedID
        }

        var resolvedName: String? {
            name ?? component?.name
        }

        var isHidden: Bool {
            hidden == true || component?.hidden == true
        }
    }

    private struct IncidentIOGroupDTO: Decodable {
        let id: String?
        let name: String
        let hidden: Bool?
        let components: [IncidentIOChildComponentDTO]?
    }

    private struct IncidentIOChildComponentDTO: Decodable {
        let component_id: String?
        let id: String?
        let name: String?
        let hidden: Bool?

        var resolvedID: String? {
            component_id ?? id
        }
    }

    private struct IncidentIOFlatComponentDTO: Decodable {
        let id: String
        let name: String?
    }

    private struct IncidentIOAffectedComponentDTO: Decodable {
        let component_id: String?
        let id: String?
        let current_status: String?
        let status: String?
        let impact: String?

        var resolvedID: String? {
            component_id ?? id
        }

        var resolvedStatusRaw: String? {
            current_status ?? status ?? impact
        }
    }

    private struct IncidentIOIncidentDTO: Decodable {
        let id: String?
        let name: String
        let status: String?
        let current_worst_impact: String?
        let updated_at: String?
        let last_update_at: String?
        let permalink: String?
        let url: String?
        let affected_components: [IncidentIOAffectedComponentDTO]?
    }

    private struct IncidentIOMaintenanceDTO: Decodable {
        let id: String?
        let name: String?
        let status: String?
        let updated_at: String?
        let permalink: String?
        let url: String?
        let affected_components: [IncidentIOAffectedComponentDTO]?
    }

    public static func parseIncidentIOProxy(
        data: Data,
        providerID: ProviderID,
        pageURL: URL,
        now: Date = Date()
    ) throws -> ProviderServiceStatus {
        let envelope: IncidentIOEnvelopeDTO
        do {
            envelope = try JSONDecoder().decode(IncidentIOEnvelopeDTO.self, from: data)
        } catch {
            throw ServiceStatusParseError.invalidPayload(error.localizedDescription)
        }

        let summary = envelope.summary
        let resolvedPageURL = summary.public_url.flatMap(URL.init(string:)).flatMap(validatedHTTPSURL) ?? pageURL

        var nameByID: [String: String] = [:]
        for comp in summary.components ?? [] {
            if let name = comp.name, !name.isEmpty {
                nameByID[comp.id] = name
            }
        }

        var impactByComponentID: [String: ServiceOperationalState] = [:]

        for affected in summary.affected_components ?? [] {
            guard let cid = affected.resolvedID else { continue }
            let mapped = affected.resolvedStatusRaw.map(ServiceOperationalState.fromStatuspageRaw) ?? .degraded
            let state = mapped == .unknown ? .degraded : mapped
            recordImpact(&impactByComponentID, componentID: cid, state: state)
        }

        var activeIncidents: [ServiceStatusIncident] = []
        var seenIncidentIDs: Set<String> = []

        for incident in summary.ongoing_incidents ?? [] {
            let incRaw = incident.current_worst_impact ?? incident.status ?? "degraded"
            let rawState = ServiceOperationalState.fromStatuspageRaw(incRaw)
            let incidentState = (rawState == .unknown || rawState == .operational) ? .degraded : rawState

            for affected in incident.affected_components ?? [] {
                guard let cid = affected.resolvedID else { continue }
                let compMapped = affected.resolvedStatusRaw.map(ServiceOperationalState.fromStatuspageRaw) ?? .unknown
                let resolvedState = (compMapped == .unknown || compMapped == .operational) ? incidentState : compMapped
                recordImpact(&impactByComponentID, componentID: cid, state: resolvedState)
            }

            let incidentID = incident.id ?? "inc-\(incident.name)"
            guard seenIncidentIDs.insert(incidentID).inserted else { continue }
            let incURL = resolveURL(incident.permalink ?? incident.url, baseURL: resolvedPageURL)
            let updatedAt = QuotaFormatter.parseISO8601Date(incident.last_update_at ?? incident.updated_at)
            activeIncidents.append(
                ServiceStatusIncident(
                    id: incidentID,
                    title: incident.name,
                    state: incidentState,
                    updatedAt: updatedAt,
                    url: incURL
                )
            )
        }

        for maintenance in summary.in_progress_maintenances ?? [] {
            applyMaintenance(maintenance, to: &impactByComponentID, incidents: &activeIncidents, seenIDs: &seenIncidentIDs, pageURL: resolvedPageURL)
        }
        for maintenance in summary.scheduled_maintenances ?? [] {
            let statusLower = (maintenance.status ?? "").lowercased()
            if statusLower == "in_progress" || statusLower == "verifying" {
                applyMaintenance(maintenance, to: &impactByComponentID, incidents: &activeIncidents, seenIDs: &seenIncidentIDs, pageURL: resolvedPageURL)
            }
        }

        var components: [ServiceStatusComponent] = []
        if let items = summary.structure?.items, !items.isEmpty {
            for item in items where !item.isHidden {
                if let group = item.group {
                    guard group.hidden != true else { continue }
                    let children: [ServiceStatusComponent] = (group.components ?? []).compactMap { child in
                        guard child.hidden != true, let cid = child.resolvedID else { return nil }
                        let childName = child.name ?? nameByID[cid] ?? cid
                        return ServiceStatusComponent(
                            id: cid,
                            name: childName,
                            state: impactByComponentID[cid] ?? .operational
                        )
                    }
                    let groupState = ServiceOperationalState.worst(of: children.map(\.state))
                    components.append(
                        ServiceStatusComponent(
                            id: group.id ?? "group-\(group.name)",
                            name: group.name,
                            state: groupState,
                            children: children
                        )
                    )
                } else if let cid = item.resolvedComponentID {
                    let compName = item.resolvedName ?? nameByID[cid] ?? cid
                    components.append(
                        ServiceStatusComponent(
                            id: cid,
                            name: compName,
                            state: impactByComponentID[cid] ?? .operational
                        )
                    )
                }
            }
        } else {
            for comp in summary.components ?? [] {
                let compName = comp.name ?? comp.id
                components.append(
                    ServiceStatusComponent(
                        id: comp.id,
                        name: compName,
                        state: impactByComponentID[comp.id] ?? .operational
                    )
                )
            }
        }

        let overallState = ServiceOperationalState.worst(
            of: components.map(\.state) + activeIncidents.map(\.state)
        )
        let description = activeIncidents.first?.title
            ?? (overallState == .operational ? "All Systems Operational" : overallState.label)

        return ProviderServiceStatus(
            providerID: providerID,
            overallState: overallState,
            statusDescription: description,
            components: components,
            activeIncidents: activeIncidents,
            statusPageURL: resolvedPageURL,
            isLiveProbe: false,
            updatedAt: now
        )
    }

    private static func applyMaintenance(
        _ maintenance: IncidentIOMaintenanceDTO,
        to impactByComponentID: inout [String: ServiceOperationalState],
        incidents: inout [ServiceStatusIncident],
        seenIDs: inout Set<String>,
        pageURL: URL
    ) {
        for affected in maintenance.affected_components ?? [] {
            guard let cid = affected.resolvedID else { continue }
            recordImpact(&impactByComponentID, componentID: cid, state: .maintenance)
        }
        if let name = maintenance.name, !name.isEmpty {
            let maintID = maintenance.id ?? "maint-\(name)"
            guard seenIDs.insert(maintID).inserted else { return }
            incidents.append(
                ServiceStatusIncident(
                    id: maintID,
                    title: name,
                    state: .maintenance,
                    updatedAt: QuotaFormatter.parseISO8601Date(maintenance.updated_at),
                    url: resolveURL(maintenance.permalink ?? maintenance.url, baseURL: pageURL)
                )
            )
        }
    }

    // MARK: - Atlassian Statuspage v2 JSON

    private struct StatuspageV2DTO: Decodable {
        let page: StatuspageV2PageDTO?
        let status: StatuspageV2OverallDTO?
        let components: [StatuspageV2ComponentDTO]?
        let incidents: [StatuspageV2IncidentDTO]?
    }

    private struct StatuspageV2PageDTO: Decodable {
        let url: String?
    }

    private struct StatuspageV2OverallDTO: Decodable {
        let indicator: String?
        let description: String?
    }

    private struct StatuspageV2ComponentDTO: Decodable {
        let id: String
        let name: String
        let status: String
        let position: Int?
        let group: Bool?
        let group_id: String?
        let only_show_if_degraded: Bool?
    }

    private struct StatuspageV2IncidentDTO: Decodable {
        let id: String
        let name: String
        let status: String?
        let impact: String?
        let updated_at: String?
        let shortlink: String?
    }

    public static func parseStatuspageV2(
        data: Data,
        providerID: ProviderID,
        pageURL: URL,
        excludeNameSubstrings: [String] = [],
        now: Date = Date()
    ) throws -> ProviderServiceStatus {
        let payload: StatuspageV2DTO
        do {
            payload = try JSONDecoder().decode(StatuspageV2DTO.self, from: data)
        } catch {
            throw ServiceStatusParseError.invalidPayload(error.localizedDescription)
        }

        let resolvedPageURL = payload.page?.url.flatMap(URL.init(string:)).flatMap(validatedHTTPSURL) ?? pageURL

        let filteredRaw = (payload.components ?? []).filter { comp in
            if excludeNameSubstrings.contains(where: { comp.name.localizedCaseInsensitiveContains($0) }) {
                return false
            }
            let state = ServiceOperationalState.fromStatuspageRaw(comp.status)
            if comp.only_show_if_degraded == true && state == .operational {
                return false
            }
            return true
        }

        var childrenByGroupID: [String: [(Int, ServiceStatusComponent)]] = [:]
        for (index, comp) in filteredRaw.enumerated() {
            guard let gid = comp.group_id, !gid.isEmpty else { continue }
            let state = ServiceOperationalState.fromStatuspageRaw(comp.status)
            let child = ServiceStatusComponent(id: comp.id, name: comp.name, state: state)
            childrenByGroupID[gid, default: []].append((comp.position ?? index, child))
        }

        var topLevel: [(Int, ServiceStatusComponent)] = []
        for (index, comp) in filteredRaw.enumerated() where comp.group_id == nil {
            let ownState = ServiceOperationalState.fromStatuspageRaw(comp.status)
            let children = (childrenByGroupID[comp.id] ?? [])
                .sorted { $0.0 < $1.0 }
                .map(\.1)

            let resolvedState: ServiceOperationalState
            if comp.group == true || !children.isEmpty {
                resolvedState = ServiceOperationalState.worst(of: [ownState] + children.map(\.state))
            } else {
                resolvedState = ownState
            }

            topLevel.append((
                comp.position ?? index,
                ServiceStatusComponent(
                    id: comp.id,
                    name: comp.name,
                    state: resolvedState,
                    children: children
                )
            ))
        }

        let components = topLevel
            .sorted { $0.0 < $1.0 }
            .map(\.1)

        let activeIncidents: [ServiceStatusIncident] = (payload.incidents ?? []).compactMap { inc in
            let incStatusLower = (inc.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard incStatusLower != "resolved" && incStatusLower != "postmortem" else {
                return nil
            }
            let impactState = ServiceOperationalState.fromStatuspageRaw(inc.impact ?? inc.status ?? "degraded")
            let resolvedState = (impactState == .unknown || impactState == .operational) ? .degraded : impactState
            return ServiceStatusIncident(
                id: inc.id,
                title: inc.name,
                state: resolvedState,
                updatedAt: QuotaFormatter.parseISO8601Date(inc.updated_at),
                url: resolveURL(inc.shortlink, baseURL: resolvedPageURL)
            )
        }

        let indicatorState = payload.status?.indicator.map(ServiceOperationalState.fromStatuspageRaw) ?? .operational
        let overallState = ServiceOperationalState.worst(
            of: [indicatorState] + components.map(\.state) + activeIncidents.map(\.state)
        )
        let description = activeIncidents.first?.title
            ?? payload.status?.description
            ?? (overallState == .operational ? "All Systems Operational" : overallState.label)

        return ProviderServiceStatus(
            providerID: providerID,
            overallState: overallState,
            statusDescription: description,
            components: components,
            activeIncidents: activeIncidents,
            statusPageURL: resolvedPageURL,
            isLiveProbe: false,
            updatedAt: now
        )
    }

    // MARK: - Google Cloud / Workspace Incidents JSON

    private struct GoogleIncidentDTO: Decodable {
        let id: String
        let end: String?
        let external_desc: String?
        let status_impact: String?
        let severity: String?
        let modified: String?
        let begin: String?
        let uri: String?
        let affected_products: [GoogleAffectedProductDTO]?
        let most_recent_update: GoogleIncidentUpdateDTO?
    }

    private struct GoogleAffectedProductDTO: Decodable {
        let id: String?
        let title: String?
    }

    private struct GoogleIncidentUpdateDTO: Decodable {
        let status: String?
        let when: String?
        let text: String?
    }

    public static func parseGoogleIncidents(
        feedsData: [(GoogleStatusFeedSpec, Data)],
        providerID: ProviderID,
        pageURL: URL,
        now: Date = Date()
    ) throws -> ProviderServiceStatus {
        var stateByProductID: [String: (state: ServiceOperationalState, detail: String?)] = [:]
        var activeIncidents: [ServiceStatusIncident] = []
        var seenIncidentIDs: Set<String> = []

        for (feedSpec, data) in feedsData {
            try autoreleasepool {
                let incidents: [GoogleIncidentDTO]
                do {
                    incidents = try JSONDecoder().decode([GoogleIncidentDTO].self, from: data)
                } catch {
                    throw ServiceStatusParseError.invalidPayload(error.localizedDescription)
                }

                let watchedIDs = Set(feedSpec.products.map(\.id))

                for incident in incidents {
                    let isEnded = !(incident.end ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    guard !isEnded else { continue }

                    let affectedWatchedIDs = (incident.affected_products ?? [])
                        .compactMap(\.id)
                        .filter { watchedIDs.contains($0) }
                    guard !affectedWatchedIDs.isEmpty else { continue }

                    let rawImpact = incident.most_recent_update?.status
                        ?? incident.status_impact
                        ?? incident.severity
                        ?? "degraded"
                    let mappedState = ServiceOperationalState.fromStatuspageRaw(rawImpact)
                    let incState = (mappedState == .unknown || mappedState == .operational) ? .degraded : mappedState
                    let detailText = incident.external_desc?
                        .trimmingCharacters(in: .whitespacesAndNewlines)

                    for pid in affectedWatchedIDs {
                        if let existing = stateByProductID[pid] {
                            if incState > existing.state {
                                stateByProductID[pid] = (incState, detailText ?? existing.detail)
                            }
                        } else {
                            stateByProductID[pid] = (incState, detailText)
                        }
                    }

                    if seenIncidentIDs.insert(incident.id).inserted {
                        let title = (detailText?.isEmpty == false ? detailText! : "Service incident")
                        let updatedAt = QuotaFormatter.parseISO8601Date(
                            incident.most_recent_update?.when ?? incident.modified ?? incident.begin
                        )
                        let incURL = resolveURL(incident.uri, baseURL: feedSpec.baseURL) ?? pageURL
                        activeIncidents.append(
                            ServiceStatusIncident(
                                id: incident.id,
                                title: title,
                                state: incState,
                                updatedAt: updatedAt,
                                url: incURL
                            )
                        )
                    }
                }
            }
        }

        var components: [ServiceStatusComponent] = []
        var seenProductIDs: Set<String> = []
        for (feedSpec, _) in feedsData {
            for product in feedSpec.products {
                guard seenProductIDs.insert(product.id).inserted else { continue }
                if let active = stateByProductID[product.id] {
                    components.append(
                        ServiceStatusComponent(
                            id: product.id,
                            name: product.name,
                            state: active.state,
                            detail: active.detail
                        )
                    )
                } else {
                    components.append(
                        ServiceStatusComponent(
                            id: product.id,
                            name: product.name,
                            state: .operational
                        )
                    )
                }
            }
        }

        let overallState = ServiceOperationalState.worst(
            of: components.map(\.state) + activeIncidents.map(\.state)
        )
        let description = activeIncidents.first?.title
            ?? (overallState == .operational ? "All Systems Operational" : overallState.label)

        return ProviderServiceStatus(
            providerID: providerID,
            overallState: overallState,
            statusDescription: description,
            components: components,
            activeIncidents: activeIncidents,
            statusPageURL: pageURL,
            isLiveProbe: false,
            updatedAt: now
        )
    }

    private static func recordImpact(
        _ map: inout [String: ServiceOperationalState],
        componentID: String,
        state: ServiceOperationalState
    ) {
        if let existing = map[componentID] {
            if state > existing {
                map[componentID] = state
            }
        } else {
            map[componentID] = state
        }
    }

    /// Validates that an untrusted external URL uses `https://` with a non-empty host and no embedded credentials.
    public static func validatedHTTPSURL(_ url: URL?) -> URL? {
        guard let url,
              url.scheme?.lowercased() == "https",
              let host = url.host,
              !host.isEmpty,
              url.user == nil,
              url.password == nil else {
            return nil
        }
        return url
    }

    private static func resolveURL(_ raw: String?, baseURL: URL) -> URL? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        if let direct = URL(string: trimmed), direct.scheme != nil {
            return validatedHTTPSURL(direct)
        }
        return validatedHTTPSURL(URL(string: trimmed, relativeTo: baseURL)?.absoluteURL)
    }
}

/// Asynchronous service fetching, deduplicating, and normalizing live provider status feeds.
public struct ServiceStatusService: Sendable {
    private static let logger = Logger(subsystem: "com.umikabu.aistatsbar", category: "service-status")

    private actor URLResponseCache {
        private let fetcher: any StatusHTTPFetching
        private let timeout: TimeInterval
        private var inFlight: [String: Task<StatusHTTPResponse, Error>] = [:]

        init(fetcher: any StatusHTTPFetching, timeout: TimeInterval) {
            self.fetcher = fetcher
            self.timeout = timeout
        }

        func fetch(url: URL, method: String = "GET") async throws -> StatusHTTPResponse {
            let key = "\(method):\(url.absoluteString)"
            if let existing = inFlight[key] {
                return try await existing.value
            }

            let fetcher = self.fetcher
            let timeout = self.timeout
            let task = Task<StatusHTTPResponse, Error> {
                try await fetcher.fetch(url: url, method: method, timeout: timeout)
            }
            inFlight[key] = task
            do {
                return try await task.value
            } catch {
                inFlight.removeValue(forKey: key)
                throw error
            }
        }
    }

    private let fetcher: any StatusHTTPFetching
    private let timeoutSeconds: TimeInterval

    public init(
        fetcher: any StatusHTTPFetching = URLSessionStatusHTTPFetcher(),
        timeoutSeconds: TimeInterval = 8
    ) {
        self.fetcher = fetcher
        self.timeoutSeconds = timeoutSeconds
    }

    public func fetchStatus(for providerID: ProviderID, now: Date = Date()) async -> ProviderServiceStatus? {
        let cache = URLResponseCache(fetcher: fetcher, timeout: timeoutSeconds)
        return await fetchSingleStatus(for: providerID, cache: cache, now: now)
    }

    public func fetchStatuses(
        for providerIDs: [ProviderID],
        now: Date = Date()
    ) async -> [ProviderID: ProviderServiceStatus] {
        var uniqueIDs: [ProviderID] = []
        var seen: Set<ProviderID> = []
        for id in providerIDs where seen.insert(id).inserted {
            if ProviderStatusCatalog.endpoint(for: id) != nil {
                uniqueIDs.append(id)
            }
        }
        guard !uniqueIDs.isEmpty else { return [:] }

        let cache = URLResponseCache(fetcher: fetcher, timeout: timeoutSeconds)
        var results: [ProviderID: ProviderServiceStatus] = [:]

        await withTaskGroup(of: (ProviderID, ProviderServiceStatus?).self) { group in
            for providerID in uniqueIDs {
                group.addTask {
                    let status = await fetchSingleStatus(for: providerID, cache: cache, now: now)
                    return (providerID, status)
                }
            }

            for await (providerID, status) in group {
                if let status {
                    results[providerID] = status
                }
            }
        }

        return results
    }

    private func fetchSingleStatus(
        for providerID: ProviderID,
        cache: URLResponseCache,
        now: Date
    ) async -> ProviderServiceStatus? {
        guard let endpoint = ProviderStatusCatalog.endpoint(for: providerID) else {
            return nil
        }

        do {
            switch endpoint {
            case .incidentIO(let host, let pageURL):
                if let proxyURL = URL(string: "https://\(host)/proxy/\(host)") {
                    do {
                        let response = try await cache.fetch(url: proxyURL, method: "GET")
                        if (200..<300).contains(response.statusCode) {
                            return try ServiceStatusParser.parseIncidentIOProxy(
                                data: response.data,
                                providerID: providerID,
                                pageURL: pageURL,
                                now: now
                            )
                        }
                    } catch {
                        Self.logger.debug("incident.io proxy fallback for \(providerID.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    }
                }

                guard let fallbackURL = URL(string: "https://\(host)/api/v2/summary.json") else {
                    return nil
                }
                let fallbackResponse = try await cache.fetch(url: fallbackURL, method: "GET")
                guard (200..<300).contains(fallbackResponse.statusCode) else {
                    throw ServiceStatusParseError.invalidHTTPStatus(fallbackResponse.statusCode)
                }
                return try ServiceStatusParser.parseStatuspageV2(
                    data: fallbackResponse.data,
                    providerID: providerID,
                    pageURL: pageURL,
                    excludeNameSubstrings: [],
                    now: now
                )

            case .statuspageV2(let summaryURL, let pageURL, let excludeSubstrings):
                let response = try await cache.fetch(url: summaryURL, method: "GET")
                guard (200..<300).contains(response.statusCode) else {
                    throw ServiceStatusParseError.invalidHTTPStatus(response.statusCode)
                }
                return try ServiceStatusParser.parseStatuspageV2(
                    data: response.data,
                    providerID: providerID,
                    pageURL: pageURL,
                    excludeNameSubstrings: excludeSubstrings,
                    now: now
                )

            case .googleStatusFeeds(let feeds, let pageURL):
                var feedsData: [(GoogleStatusFeedSpec, Data)] = []
                feedsData.reserveCapacity(feeds.count)
                for feed in feeds {
                    let response = try await cache.fetch(url: feed.feedURL, method: "GET")
                    guard (200..<300).contains(response.statusCode) else {
                        throw ServiceStatusParseError.invalidHTTPStatus(response.statusCode)
                    }
                    feedsData.append((feed, response.data))
                }
                return try ServiceStatusParser.parseGoogleIncidents(
                    feedsData: feedsData,
                    providerID: providerID,
                    pageURL: pageURL,
                    now: now
                )

            case .httpEndpointProbes(let probes, let pageURL):
                return await runEndpointProbes(
                    probes: probes,
                    providerID: providerID,
                    pageURL: pageURL,
                    cache: cache,
                    now: now
                )
            }
        } catch {
            Self.logger.error("Status fetch failed for \(providerID.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func runEndpointProbes(
        probes: [EndpointProbeSpec],
        providerID: ProviderID,
        pageURL: URL,
        cache: URLResponseCache,
        now: Date
    ) async -> ProviderServiceStatus {
        var componentsByIndex: [(Int, ServiceStatusComponent)] = []

        await withTaskGroup(of: (Int, ServiceStatusComponent).self) { group in
            for (index, probe) in probes.enumerated() {
                group.addTask {
                    do {
                        var response = try await cache.fetch(url: probe.url, method: "HEAD")
                        if response.statusCode == 405 {
                            response = try await cache.fetch(url: probe.url, method: "GET")
                        }

                        if response.statusCode >= 100 && response.statusCode < 500 {
                            let state: ServiceOperationalState = response.elapsedMilliseconds >= 4_000
                                ? .degraded
                                : .operational
                            return (
                                index,
                                ServiceStatusComponent(
                                    id: probe.id,
                                    name: probe.name,
                                    state: state,
                                    detail: "\(response.elapsedMilliseconds)ms"
                                )
                            )
                        }

                        return (
                            index,
                            ServiceStatusComponent(
                                id: probe.id,
                                name: probe.name,
                                state: .majorOutage,
                                detail: "HTTP \(response.statusCode)"
                            )
                        )
                    } catch {
                        return (
                            index,
                            ServiceStatusComponent(
                                id: probe.id,
                                name: probe.name,
                                state: .majorOutage,
                                detail: "Unreachable"
                            )
                        )
                    }
                }
            }

            for await pair in group {
                componentsByIndex.append(pair)
            }
        }

        let components = componentsByIndex
            .sorted { $0.0 < $1.0 }
            .map(\.1)

        let overallState = ServiceOperationalState.worst(of: components.map(\.state))
        let description = overallState == .operational ? "Endpoints Reachable" : overallState.label

        return ProviderServiceStatus(
            providerID: providerID,
            overallState: overallState,
            statusDescription: description,
            components: components,
            activeIncidents: [],
            statusPageURL: pageURL,
            isLiveProbe: true,
            updatedAt: now
        )
    }
}
