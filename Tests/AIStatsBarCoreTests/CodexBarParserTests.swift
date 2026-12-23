import XCTest
@testable import AIStatsBarCore

final class CodexBarParserTests: XCTestCase {
    func testParsesLiveCapturedMultiProviderPayload() throws {
        let json = """
        [
          {
            "credits": {
              "balanceIsWorkspace": false,
              "balanceReadSucceeded": true,
              "creditsAvailable": false,
              "remaining": 0
            },
            "provider": "codex",
            "rateWindowLabels": {
              "primary": "Session",
              "secondary": "Weekly"
            },
            "resetCredits": {
              "available": 2,
              "nextExpiresAt": "2026-12-12T21:58:13Z"
            },
            "source": "oauth",
            "usage": {
              "accountEmail": "user@example.com",
              "loginMethod": "plus",
              "primary": {
                "resetDescription": "5:17 AM",
                "resetsAt": "2026-12-03T02:17:02Z",
                "usedPercent": 0,
                "windowMinutes": 300
              },
              "secondary": {
                "resetDescription": "Dec 10 at 12:17 AM",
                "resetsAt": "2026-12-09T21:17:02Z",
                "usedPercent": 0,
                "windowMinutes": 10080
              },
              "tertiary": null,
              "updatedAt": "2026-12-02T21:17:02Z"
            }
          },
          {
            "pace": {
              "secondary": {
                "summary": "80% in reserve | Expected 94% used | Lasts until reset"
              }
            },
            "provider": "claude",
            "rateWindowLabels": {
              "primary": "Session",
              "secondary": "Weekly"
            },
            "source": "web",
            "usage": {
              "accountEmail": "user@example.com",
              "accountOrganization": "user@example.com's Organization",
              "primary": {
                "resetDescription": "Dec 3 at 4:10AM",
                "resetsAt": "2026-12-03T01:10:00Z",
                "usedPercent": 100,
                "windowMinutes": 300
              },
              "secondary": {
                "resetDescription": "Dec 3 at 10:00AM",
                "resetsAt": "2026-12-03T07:00:00Z",
                "usedPercent": 14,
                "windowMinutes": 10080
              },
              "tertiary": null,
              "updatedAt": "2026-12-02T21:16:58Z"
            }
          },
          {
            "provider": "zai",
            "rateWindowLabels": {
              "primary": "5-hour"
            },
            "source": "api",
            "usage": {
              "details": [
                {
                  "rows": [
                    {
                      "label": "Token quota",
                      "value": "0% used"
                    },
                    {
                      "label": "MCP quota",
                      "secondaryValue": "100 limit · 100 remaining",
                      "value": "0% used"
                    }
                  ],
                  "title": "Quota details"
                }
              ],
              "extraRateWindows": [
                {
                  "id": "zai-mcp",
                  "title": "MCP",
                  "window": {
                    "resetDescription": "MCP",
                    "resetsAt": "2026-12-20T11:07:05Z",
                    "usedPercent": 0,
                    "windowMinutes": 43200
                  }
                }
              ],
              "loginMethod": "lite",
              "primary": {
                "resetDescription": "5-hour",
                "usedPercent": 0,
                "windowMinutes": 300
              },
              "secondary": null,
              "tertiary": null,
              "updatedAt": "2026-12-02T21:17:09Z"
            }
          },
          {
            "account": "user@example.com",
            "provider": "antigravity",
            "rateWindowLabels": {
              "secondary": "Claude and GPT"
            },
            "source": "oauth",
            "usage": {
              "accountEmail": "user@example.com",
              "extraRateWindows": [
                {
                  "id": "antigravity-quota-summary-3p-5h",
                  "title": "Claude/GPT 5-hour",
                  "window": {
                    "usedPercent": 0,
                    "windowMinutes": 300
                  }
                },
                {
                  "id": "antigravity-quota-summary-3p-weekly",
                  "title": "Claude/GPT weekly",
                  "window": {
                    "usedPercent": 0,
                    "windowMinutes": 10080
                  }
                }
              ],
              "loginMethod": "Google AI Pro",
              "primary": null,
              "secondary": {
                "usedPercent": 0,
                "windowMinutes": 300
              },
              "tertiary": null,
              "updatedAt": "2026-12-02T21:10:39Z"
            }
          },
          {
            "error": {
              "code": 3,
              "kind": "provider",
              "message": "Google no longer supports Gemini CLI OAuth for individual, AI Pro, or Ultra accounts."
            },
            "provider": "gemini",
            "source": "auto"
          },
          {
            "error": {
              "code": 1,
              "kind": "provider",
              "message": "No available fetch strategy for copilot."
            },
            "provider": "copilot",
            "source": "auto"
          }
        ]
        """

        let snapshots = try CodexBarParser.parse(data: Data(json.utf8))
        XCTAssertEqual(snapshots.count, 6)

        let codex = try XCTUnwrap(snapshots.first { $0.providerID == .codex })
        XCTAssertEqual(codex.status, .ok)
        XCTAssertEqual(codex.planName, "Plus")
        XCTAssertEqual(codex.resetCreditsCount, 2)
        XCTAssertNotNil(codex.resetCreditsExpiresAt)
        XCTAssertEqual(codex.rateWindows.map(\.title), ["Session", "Weekly"])

        let claude = try XCTUnwrap(snapshots.first { $0.providerID == .claude })
        XCTAssertEqual(claude.status, .ok)
        XCTAssertEqual(claude.paceSummary, "80% in reserve | Expected 94% used | Lasts until reset")
        XCTAssertEqual(claude.rateWindows.count, 2)
        XCTAssertEqual(claude.rateWindows[0].remainingPercent, 0)
        XCTAssertEqual(claude.rateWindows[1].remainingPercent, 86)
        XCTAssertEqual(claude.lowestRemainingPercent, 0)

        let zai = try XCTUnwrap(snapshots.first { $0.providerID == .zai })
        XCTAssertEqual(zai.status, .ok)
        XCTAssertEqual(zai.planName, "Lite")
        XCTAssertEqual(zai.rateWindows.map(\.title), ["5-hour", "MCP"])
        XCTAssertEqual(zai.details.count, 2)
        XCTAssertEqual(zai.details[1].secondaryValue, "100 limit · 100 remaining")

        let antigravity = try XCTUnwrap(snapshots.first { $0.providerID == .antigravity })
        XCTAssertEqual(antigravity.planName, "Google AI Pro")
        // Secondary (300m, 0%) must be deduplicated against extraRateWindows[0].
        XCTAssertEqual(antigravity.rateWindows.map(\.title), ["Claude/GPT 5-hour", "Claude/GPT weekly"])
        if case .partial(let message) = antigravity.status {
            XCTAssertTrue(message.contains("Gemini pool unavailable"))
        } else {
            XCTFail("Expected partial status when Antigravity primary pool is null")
        }

        let gemini = try XCTUnwrap(snapshots.first { $0.providerID == .gemini })
        XCTAssertTrue(gemini.status.isError)
        XCTAssertNil(gemini.lowestRemainingPercent)

        let copilot = try XCTUnwrap(snapshots.first { $0.providerID == .copilot })
        XCTAssertTrue(copilot.status.isError)
    }

    func testThrowsOnEmptyOrMalformedJSON() {
        XCTAssertThrowsError(try CodexBarParser.parse(data: Data()))
        XCTAssertThrowsError(try CodexBarParser.parse(data: Data("{\"not\":\"an array\"}".utf8)))
    }
}
