import Foundation
import os
import XCTest
@testable import AIStatsBarCore

private struct MockStatusFetcher: StatusHTTPFetching {
    enum StubResult: Sendable {
        case response(StatusHTTPResponse)
        case error(Error)
    }

    let handler: @Sendable (URL, String) -> StubResult
    let recordedRequests = OSAllocatedUnfairLock(initialState: [(String, String)]())

    func fetch(url: URL, method: String, timeout: TimeInterval) async throws -> StatusHTTPResponse {
        recordedRequests.withLock { $0.append((method, url.absoluteString)) }
        switch handler(url, method) {
        case .response(let response):
            return response
        case .error(let error):
            throw error
        }
    }
}

private enum MockTransportError: Error {
    case unreachable
}

final class ServiceStatusServiceTests: XCTestCase {
    func testParsesIncidentIOProxyWithHierarchyAndPropagatesIncidentState() throws {
        let payload = """
        {
          "summary": {
            "public_url": "https://status.openai.com/",
            "structure": {
              "items": [
                {
                  "group": {
                    "id": "grp-apis",
                    "name": "APIs",
                    "hidden": false,
                    "components": [
                      { "component_id": "cmp-chat-comp", "name": "Chat Completions", "hidden": false }
                    ]
                  }
                },
                {
                  "group": {
                    "id": "grp-codex",
                    "name": "Codex",
                    "hidden": false,
                    "components": [
                      { "component_id": "cmp-codex-web", "name": "Codex Web", "hidden": false },
                      { "component_id": "cmp-codex-cli", "name": "CLI", "hidden": false },
                      { "component_id": "cmp-codex-hidden", "name": "Internal", "hidden": true }
                    ]
                  }
                },
                {
                  "group": {
                    "id": "grp-hidden",
                    "name": "Hidden Group",
                    "hidden": true,
                    "components": []
                  }
                }
              ]
            },
            "ongoing_incidents": [
              {
                "id": "inc-codex-1",
                "name": "Elevated errors in Codex CLI",
                "status": "investigating",
                "current_worst_impact": "partial_outage",
                "updated_at": "2026-12-03T11:30:00Z",
                "permalink": "/incidents/inc-codex-1",
                "affected_components": [
                  {
                    "component_id": "cmp-codex-cli",
                    "current_status": "partial_outage"
                  }
                ]
              }
            ]
          }
        }
        """

        let fixedNow = try XCTUnwrap(QuotaFormatter.parseISO8601Date("2026-12-03T11:45:00Z"))
        let status = try ServiceStatusParser.parseIncidentIOProxy(
            data: Data(payload.utf8),
            providerID: .codex,
            pageURL: URL(string: "https://status.openai.com")!,
            now: fixedNow
        )

        XCTAssertEqual(status.overallState, .partialOutage)
        XCTAssertEqual(status.components.map(\.name), ["APIs", "Codex"])

        let apisGroup = try XCTUnwrap(status.components.first { $0.name == "APIs" })
        XCTAssertEqual(apisGroup.state, .operational)
        XCTAssertEqual(apisGroup.children.map(\.name), ["Chat Completions"])

        let codexGroup = try XCTUnwrap(status.components.first { $0.name == "Codex" })
        XCTAssertEqual(codexGroup.state, .partialOutage)
        XCTAssertEqual(codexGroup.children.map(\.name), ["Codex Web", "CLI"])
        XCTAssertEqual(codexGroup.children[0].state, .operational)
        XCTAssertEqual(codexGroup.children[1].state, .partialOutage)

        XCTAssertEqual(status.activeIncidents.count, 1)
        XCTAssertEqual(status.activeIncidents[0].title, "Elevated errors in Codex CLI")
        XCTAssertEqual(status.activeIncidents[0].url?.absoluteString, "https://status.openai.com/incidents/inc-codex-1")
    }

    func testServiceFallsBackFromIncidentIOProxyErrorToStatuspageV2() async throws {
        let v2Fallback = """
        {
          "page": { "url": "https://status.openai.com/" },
          "status": { "indicator": "none", "description": "All Systems Operational" },
          "components": [
            { "id": "c1", "name": "Chat Completions", "status": "operational", "position": 1 },
            { "id": "c2", "name": "Responses", "status": "operational", "position": 2 }
          ],
          "incidents": []
        }
        """

        let fetcher = MockStatusFetcher { url, _ in
            if url.path.hasPrefix("/proxy/") {
                return .response(StatusHTTPResponse(statusCode: 404, data: Data(), elapsedMilliseconds: 20))
            }
            return .response(StatusHTTPResponse(statusCode: 200, data: Data(v2Fallback.utf8), elapsedMilliseconds: 30))
        }

        let service = ServiceStatusService(fetcher: fetcher)
        let fetchedStatus = await service.fetchStatus(for: .codex)
        let status = try XCTUnwrap(fetchedStatus)

        XCTAssertEqual(status.overallState, .operational)
        XCTAssertEqual(status.components.map(\.name), ["Chat Completions", "Responses"])
        let requestedURLs = fetcher.recordedRequests.withLock { $0.map(\.1) }
        XCTAssertEqual(requestedURLs, [
            "https://status.openai.com/proxy/status.openai.com",
            "https://status.openai.com/api/v2/summary.json"
        ])
    }

    func testParsesStatuspageV2GroupsFilteringAndUnresolvedIncidents() throws {
        let payload = """
        {
          "page": { "url": "https://status.claude.com" },
          "status": { "indicator": "minor", "description": "Minor Service Outage" },
          "components": [
            { "id": "c-ai", "name": "claude.ai", "status": "operational", "position": 1, "group": false },
            { "id": "c-api", "name": "Claude API", "status": "degraded_performance", "position": 2, "group": false },
            { "id": "c-degraded-only", "name": "Hidden Unless Degraded", "status": "operational", "position": 3, "only_show_if_degraded": true },
            { "id": "c-promo", "name": "Visit www.githubstatus.com for more information", "status": "operational", "position": 4 },
            { "id": "grp-cloud", "name": "Claude on Cloud Platforms", "status": "operational", "position": 5, "group": true },
            { "id": "c-aws", "name": "Claude Platform on AWS", "status": "partial_outage", "position": 1, "group": false, "group_id": "grp-cloud" },
            { "id": "c-gcp", "name": "Claude Models on Google Cloud", "status": "operational", "position": 2, "group": false, "group_id": "grp-cloud" }
          ],
          "incidents": [
            { "id": "inc-open", "name": "Elevated API latency", "status": "investigating", "impact": "minor", "shortlink": "https://stspg.io/abc" },
            { "id": "inc-old", "name": "Yesterday's resolved issue", "status": "resolved", "impact": "minor" }
          ]
        }
        """

        let status = try ServiceStatusParser.parseStatuspageV2(
            data: Data(payload.utf8),
            providerID: .claude,
            pageURL: URL(string: "https://status.claude.com")!,
            excludeNameSubstrings: ["Visit www.githubstatus.com"]
        )

        XCTAssertEqual(status.overallState, .partialOutage)
        XCTAssertEqual(status.components.map(\.name), ["claude.ai", "Claude API", "Claude on Cloud Platforms"])

        let cloudGroup = try XCTUnwrap(status.components.last)
        XCTAssertEqual(cloudGroup.state, .partialOutage)
        XCTAssertEqual(cloudGroup.children.map(\.name), ["Claude Platform on AWS", "Claude Models on Google Cloud"])
        XCTAssertEqual(status.activeIncidents.map(\.id), ["inc-open"])
    }

    func testParsesGoogleIncidentsActiveVsResolvedAndDeduplicatesSharedFeeds() async throws {
        let gcpIncidents = """
        [
          {
            "id": "gcp-active-1",
            "begin": "2026-12-03T09:00:00Z",
            "modified": "2026-12-03T10:00:00Z",
            "end": null,
            "external_desc": "Vertex Gemini API experiencing elevated 5xx errors",
            "status_impact": "SERVICE_DISRUPTION",
            "severity": "medium",
            "uri": "incidents/gcp-active-1",
            "affected_products": [
              { "id": "Z0FZJAMvEB4j3NbCJs6B", "title": "Vertex Gemini API" }
            ]
          },
          {
            "id": "gcp-ended-2",
            "begin": "2026-12-01T09:00:00Z",
            "end": "2026-12-01T11:00:00Z",
            "external_desc": "Resolved incident",
            "status_impact": "SERVICE_OUTAGE",
            "affected_products": [
              { "id": "hZpxrZf6wIdajCN6y30V", "title": "Google Antigravity" }
            ]
          }
        ]
        """
        let gwsIncidents = """
        [
          {
            "id": "gws-ended-1",
            "begin": "2026-12-01T09:00:00Z",
            "end": "2026-12-01T09:30:00Z",
            "external_desc": "Resolved Gemini Workspace notice",
            "status_impact": "SERVICE_INFORMATION",
            "affected_products": [
              { "id": "npdyhgECDJ6tB66MxXyo", "title": "Gemini" }
            ]
          }
        ]
        """

        let fetcher = MockStatusFetcher { url, _ in
            if url.host == "status.cloud.google.com" {
                return .response(StatusHTTPResponse(statusCode: 200, data: Data(gcpIncidents.utf8), elapsedMilliseconds: 25))
            }
            return .response(StatusHTTPResponse(statusCode: 200, data: Data(gwsIncidents.utf8), elapsedMilliseconds: 25))
        }

        let service = ServiceStatusService(fetcher: fetcher)
        let batch = await service.fetchStatuses(for: [.antigravity, .gemini])

        let antigravity = try XCTUnwrap(batch[.antigravity])
        XCTAssertEqual(antigravity.overallState, .partialOutage)
        XCTAssertEqual(
            antigravity.components.first { $0.id == "hZpxrZf6wIdajCN6y30V" }?.state,
            .operational
        )
        XCTAssertEqual(
            antigravity.components.first { $0.id == "Z0FZJAMvEB4j3NbCJs6B" }?.state,
            .partialOutage
        )
        XCTAssertEqual(antigravity.activeIncidents.count, 1)
        XCTAssertEqual(antigravity.activeIncidents[0].url?.absoluteString, "https://status.cloud.google.com/incidents/gcp-active-1")

        let gemini = try XCTUnwrap(batch[.gemini])
        XCTAssertEqual(gemini.overallState, .partialOutage)

        // Shared GCP & GWS JSON feeds must be fetched only once across both providers in the same batch.
        let calls = fetcher.recordedRequests.withLock { $0.map(\.1) }
        XCTAssertEqual(calls.filter { $0.contains("status.cloud.google.com") }.count, 1)
        XCTAssertEqual(calls.filter { $0.contains("google.com/appsstatus") }.count, 1)
    }

    func testEndpointProbesHandleHeadGetFallbackLatencyOutageAndErrors() async throws {
        let fetcher = MockStatusFetcher { url, method in
            if url.host == "api.z.ai" {
                if method == "HEAD" {
                    return .response(StatusHTTPResponse(statusCode: 405, data: Data(), elapsedMilliseconds: 40))
                }
                return .response(StatusHTTPResponse(statusCode: 200, data: Data(), elapsedMilliseconds: 85))
            }
            if url.host == "chat.z.ai" {
                return .response(StatusHTTPResponse(statusCode: 503, data: Data(), elapsedMilliseconds: 120))
            }
            return .error(MockTransportError.unreachable)
        }

        let service = ServiceStatusService(fetcher: fetcher)
        let fetchedZai = await service.fetchStatus(for: .zai)
        let zaiStatus = try XCTUnwrap(fetchedZai)

        XCTAssertTrue(zaiStatus.isLiveProbe)
        XCTAssertEqual(zaiStatus.overallState, .majorOutage)
        XCTAssertEqual(zaiStatus.components[0].name, "Z.AI API")
        XCTAssertEqual(zaiStatus.components[0].state, .operational)
        XCTAssertEqual(zaiStatus.components[0].detail, "85ms")
        XCTAssertEqual(zaiStatus.components[1].name, "Z.AI Chat")
        XCTAssertEqual(zaiStatus.components[1].state, .majorOutage)
        XCTAssertEqual(zaiStatus.components[1].detail, "HTTP 503")

        let requests = fetcher.recordedRequests.withLock { $0 }
        XCTAssertTrue(requests.contains { $0.0 == "HEAD" && $0.1 == "https://api.z.ai" })
        XCTAssertTrue(requests.contains { $0.0 == "GET" && $0.1 == "https://api.z.ai" })

        let unreachableFetcher = MockStatusFetcher { _, _ in
            .error(MockTransportError.unreachable)
        }
        let fetchedOpenRouter = await ServiceStatusService(fetcher: unreachableFetcher).fetchStatus(for: .openrouter)
        let openRouterStatus = try XCTUnwrap(fetchedOpenRouter)
        XCTAssertEqual(openRouterStatus.overallState, .majorOutage)
        XCTAssertEqual(openRouterStatus.components.first?.detail, "Unreachable")
    }
}
