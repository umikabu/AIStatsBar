import XCTest
@testable import AIStatsBarCore

final class CustomProviderAdapterTests: XCTestCase {
    func testParsesOpenRouterKeyQuota() throws {
        let json = """
        {
          "data": {
            "label": "My Key",
            "limit": 10.0,
            "limit_remaining": 6.42,
            "limit_reset": "monthly",
            "usage": 3.58,
            "usage_daily": 0.50,
            "usage_weekly": 2.10,
            "usage_monthly": 3.58,
            "is_free_tier": false
          }
        }
        """

        let config = CustomProviderConfig(
            preset: .openRouter,
            displayName: "OpenRouter",
            authMethod: .apiKey,
            endpointURL: "https://openrouter.ai/api/v1/key"
        )

        let snapshot = try CustomProviderResponseParser.parseOpenRouter(data: Data(json.utf8), config: config)
        XCTAssertEqual(snapshot.providerID, ProviderID("openrouter"))
        XCTAssertEqual(snapshot.displayName, "OpenRouter")
        XCTAssertEqual(snapshot.planName, "Capped Key")
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(snapshot.rateWindows.count, 1)
        XCTAssertEqual(snapshot.rateWindows[0].title, "Monthly Limit")
        XCTAssertEqual(snapshot.rateWindows[0].remainingPercent, 64.2, accuracy: 0.01)
        XCTAssertEqual(snapshot.rateWindows[0].windowMinutes, 43200)
        XCTAssertTrue(snapshot.details.contains { $0.label == "Daily Usage" && $0.value == "$0.50" })

        let reportedCost = try XCTUnwrap(snapshot.reportedCostSnapshot)
        XCTAssertEqual(reportedCost.providerID, ProviderID("openrouter"))
        XCTAssertEqual(reportedCost.provenance, "providerReported")
        XCTAssertEqual(reportedCost.todayCostUSD ?? -1, 0.50, accuracy: 0.001)
        XCTAssertEqual(reportedCost.last30DaysCostUSD ?? -1, 3.58, accuracy: 0.001)
        XCTAssertEqual(reportedCost.allTimeCostUSD ?? -1, 3.58, accuracy: 0.001)
    }

    func testParsesDeepSeekBalance() throws {
        let json = """
        {
          "is_available": true,
          "balance_infos": [
            {
              "currency": "USD",
              "total_balance": "15.00",
              "granted_balance": "5.00",
              "topped_up_balance": "20.00"
            }
          ]
        }
        """

        let config = CustomProviderConfig(
            preset: .deepSeek,
            displayName: "DeepSeek",
            authMethod: .apiKey,
            endpointURL: "https://api.deepseek.com/user/balance"
        )

        let snapshot = try CustomProviderResponseParser.parseDeepSeek(data: Data(json.utf8), config: config)
        XCTAssertEqual(snapshot.providerID, ProviderID("deepseek"))
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(snapshot.planName, "15.00 USD")
        XCTAssertEqual(snapshot.rateWindows.count, 1)
        XCTAssertEqual(snapshot.rateWindows[0].remainingPercent, 60.0, accuracy: 0.01)
        XCTAssertTrue(snapshot.details.contains { $0.label == "API Available" && $0.value == "Yes" })
    }

    func testParsesGenericJSONAndValidatesURL() throws {
        let json = """
        {
          "remaining_percent": 73.5,
          "tier": "pro"
        }
        """
        let config = CustomProviderConfig(
            preset: .custom,
            displayName: "Custom Quota",
            authMethod: .apiKey,
            endpointURL: "https://quota.example.com/v1/usage"
        )

        let snapshot = try CustomProviderResponseParser.parseGenericJSON(data: Data(json.utf8), config: config)
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(snapshot.rateWindows.count, 1)
        XCTAssertEqual(snapshot.rateWindows[0].remainingPercent, 73.5, accuracy: 0.01)
        XCTAssertTrue(snapshot.details.contains { $0.label == "tier" && $0.value == "pro" })

        XCTAssertNoThrow(try CustomProviderAdapter.validateEndpointURL("https://api.example.com/usage"))
        XCTAssertNoThrow(try CustomProviderAdapter.validateEndpointURL("http://127.0.0.1:8080/usage"))
        XCTAssertThrowsError(try CustomProviderAdapter.validateEndpointURL("http://api.example.com/usage"))
    }

    func testOAuthPKCEChallengeAndCallbackParsing() throws {
        let verifier = OAuthPKCEHelper.generateCodeVerifier()
        let challenge = OAuthPKCEHelper.codeChallenge(for: verifier)
        XCTAssertFalse(verifier.isEmpty)
        XCTAssertFalse(challenge.contains("="))
        XCTAssertFalse(challenge.contains("+"))
        XCTAssertFalse(challenge.contains("/"))

        let state = "state-123"
        let authURL = try OAuthPKCEHelper.buildAuthorizationURL(
            authorizeEndpoint: "https://auth.example.com/oauth/authorize",
            clientID: "client-abc",
            redirectURI: "http://127.0.0.1:54321/callback",
            scopes: "read:usage",
            codeChallenge: challenge,
            state: state
        )

        let components = try XCTUnwrap(URLComponents(url: authURL, resolvingAgainstBaseURL: false))
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
            item.value.map { (item.name, $0) }
        })
        XCTAssertEqual(query["code_challenge_method"], "S256")
        XCTAssertEqual(query["code_challenge"], challenge)
        XCTAssertEqual(query["state"], state)

        let validCallback = try XCTUnwrap(URL(string: "http://127.0.0.1:54321/callback?code=auth-code-99&state=state-123"))
        XCTAssertEqual(try OAuthPKCEHelper.parseCallbackURL(validCallback, expectedState: state), "auth-code-99")

        let mismatchedCallback = try XCTUnwrap(URL(string: "http://127.0.0.1:54321/callback?code=auth-code-99&state=wrong"))
        XCTAssertThrowsError(try OAuthPKCEHelper.parseCallbackURL(mismatchedCallback, expectedState: state))
    }

    func testParsesZaiQuotaLimits() throws {
        let json = """
        {
          "code": 200,
          "msg": "Operation successful",
          "success": true,
          "data": {
            "level": "lite",
            "limits": [
              {
                "type": "TOKENS_LIMIT",
                "unit": 3,
                "number": 5,
                "usage": 40000000,
                "currentValue": 10000000,
                "remaining": 30000000,
                "percentage": 25,
                "nextResetTime": 1767373239000
              },
              {
                "type": "TIME_LIMIT",
                "unit": 5,
                "number": 1,
                "usage": 100,
                "currentValue": 15,
                "remaining": 85,
                "percentage": 15,
                "nextResetTime": 1767373239000
              }
            ]
          }
        }
        """

        let config = CustomProviderConfig(
            preset: .zai,
            displayName: "Z.AI",
            authMethod: .apiKey,
            endpointURL: "https://api.z.ai/api/monitor/usage/quota/limit"
        )

        let snapshot = try CustomProviderResponseParser.parseZai(data: Data(json.utf8), config: config)
        XCTAssertEqual(snapshot.providerID, .zai)
        XCTAssertEqual(snapshot.planName, "Lite")
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(snapshot.rateWindows.count, 2)
        XCTAssertEqual(snapshot.rateWindows[0].title, "5-hour Tokens")
        XCTAssertEqual(snapshot.rateWindows[0].remainingPercent, 75, accuracy: 0.01)
        XCTAssertEqual(snapshot.rateWindows[0].windowMinutes, 300)
        XCTAssertEqual(snapshot.rateWindows[1].title, "MCP / Time Limit")
        XCTAssertEqual(snapshot.rateWindows[1].remainingPercent, 85, accuracy: 0.01)
        XCTAssertEqual(snapshot.rateWindows[1].windowMinutes, 43200)
    }

    func testParsesMoonshotKimiBalance() throws {
        let json = """
        {
          "code": 0,
          "data": {
            "available_balance": 50.25,
            "voucher_balance": 10.00,
            "cash_balance": 40.25
          }
        }
        """

        let config = CustomProviderConfig(
            preset: .moonshot,
            displayName: "Kimi / Moonshot",
            authMethod: .apiKey,
            endpointURL: "https://api.moonshot.ai/v1/users/me/balance"
        )

        let snapshot = try CustomProviderResponseParser.parseMoonshot(data: Data(json.utf8), config: config)
        XCTAssertEqual(snapshot.providerID, .moonshot)
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(snapshot.planName, "$50.25")
        XCTAssertTrue(snapshot.details.contains { $0.label == "Available Balance" && $0.value == "$50.25" })
        XCTAssertTrue(snapshot.details.contains { $0.label == "Cash Balance" && $0.value == "$40.25" })
        XCTAssertTrue(snapshot.details.contains { $0.label == "Voucher Balance" && $0.value == "$10.00" })
    }

    func testInMemorySecretStoreLifecycle() throws {
        let store = InMemorySecretStore()
        XCTAssertNil(try store.load(forKey: "k1"))
        try store.save(secret: "secret-val", forKey: "k1")
        XCTAssertEqual(try store.load(forKey: "k1"), "secret-val")
        try store.delete(forKey: "k1")
        XCTAssertNil(try store.load(forKey: "k1"))
    }
}
