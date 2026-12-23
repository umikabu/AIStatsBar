import os
import XCTest
@testable import AIStatsBarCore

private final class CapturingProcessRunner: ProcessRunning {
    struct Call: Sendable {
        let executablePath: String
        let arguments: [String]
        let environment: [String: String]?
        let standardInput: Data?
    }

    private let responseProvider: @Sendable () throws -> ProcessOutput
    private let lock = OSAllocatedUnfairLock(initialState: [Call]())

    init(responseProvider: @escaping @Sendable () throws -> ProcessOutput) {
        self.responseProvider = responseProvider
    }

    func run(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?,
        standardInput: Data?,
        timeout: TimeInterval
    ) async throws -> ProcessOutput {
        lock.withLock { calls in
            calls.append(
                Call(
                    executablePath: executablePath,
                    arguments: arguments,
                    environment: environment,
                    standardInput: standardInput
                )
            )
        }
        return try responseProvider()
    }

    var calls: [Call] {
        lock.withLock { $0 }
    }
}

final class CodexBarConfigManagerTests: XCTestCase {
    func testParsesProviderCatalogAndFiltersUnloadedPluginStubs() throws {
        let json = """
        [
          {
            "provider": "zai",
            "displayName": "z.ai / GLM",
            "enabled": true,
            "defaultEnabled": false,
            "authentication": {
              "sourceModes": ["api", "auto"],
              "supportsConfigAPIKey": true,
              "supportsConfigCookieHeader": false,
              "environmentVariables": ["Z_AI_API_KEY"],
              "tokenAccounts": {
                "title": "API tokens",
                "setupHint": "Stored in the CodexBar config file."
              }
            },
            "setup": { "routes": [] }
          },
          {
            "provider": "kimi",
            "displayName": "Kimi Code",
            "enabled": false,
            "defaultEnabled": false,
            "authentication": {
              "sourceModes": ["api", "auto", "web"],
              "supportsConfigAPIKey": true,
              "supportsConfigCookieHeader": true,
              "environmentVariables": ["KIMI_CODE_API_KEY", "KIMI_CODE_BASE_URL"]
            }
          },
          {
            "provider": "moonshot",
            "displayName": "Moonshot / Kimi Open Platform",
            "enabled": false,
            "defaultEnabled": false,
            "authentication": {
              "sourceModes": ["api", "auto"],
              "supportsConfigAPIKey": true,
              "supportsConfigCookieHeader": false,
              "environmentVariables": []
            }
          },
          {
            "provider": "copilot",
            "displayName": "Copilot",
            "enabled": false,
            "defaultEnabled": false,
            "authentication": {
              "sourceModes": ["api", "auto"],
              "supportsConfigAPIKey": true,
              "supportsConfigCookieHeader": true,
              "loginCommand": "codexbar config login --provider copilot"
            },
            "setup": {
              "routes": [
                {
                  "id": "device-login",
                  "method": "deviceCode",
                  "command": "codexbar config login --provider copilot",
                  "hint": "Authorize GitHub's device code."
                }
              ]
            }
          },
          {
            "provider": "cursor",
            "displayName": "Cursor",
            "enabled": false,
            "defaultEnabled": false,
            "authentication": {
              "sourceModes": ["auto", "cli", "web"],
              "supportsConfigAPIKey": false,
              "supportsConfigCookieHeader": true
            }
          },
          {
            "provider": "kimik2",
            "displayName": "plugin (not loaded)",
            "enabled": false,
            "defaultEnabled": false,
            "authentication": {
              "sourceModes": []
            }
          }
        ]
        """

        let entries = try CodexBarProviderCatalogParser.parse(data: Data(json.utf8))
        XCTAssertEqual(entries.map(\.id), ["zai", "kimi", "moonshot", "copilot", "cursor"])

        let zai = try XCTUnwrap(entries.first { $0.id == "zai" })
        XCTAssertTrue(zai.enabled)
        XCTAssertTrue(zai.authentication.supportsConfigAPIKey)
        XCTAssertFalse(zai.authentication.supportsConfigCookieHeader)
        XCTAssertEqual(zai.authentication.environmentVariables, ["Z_AI_API_KEY"])

        let kimi = try XCTUnwrap(entries.first { $0.id == "kimi" })
        XCTAssertTrue(kimi.authentication.supportsConfigAPIKey)
        XCTAssertTrue(kimi.authentication.supportsConfigCookieHeader)

        let copilot = try XCTUnwrap(entries.first { $0.id == "copilot" })
        XCTAssertTrue(copilot.supportsOAuth)
        XCTAssertEqual(copilot.suggestedLoginCommand, "codexbar config login --provider copilot")

        let cursor = try XCTUnwrap(entries.first { $0.id == "cursor" })
        XCTAssertTrue(cursor.supportsCLI)
        XCTAssertTrue(cursor.authentication.supportsConfigCookieHeader)
    }

    func testSetAPIKeyWritesSecretOnlyToStandardInputIncludingZaiTeamScope() async throws {
        let runner = CapturingProcessRunner {
            ProcessOutput(stdout: Data("{}".utf8), stderr: Data(), exitCode: 0)
        }
        let manager = CodexBarConfigManager(executablePath: "/opt/homebrew/bin/codexbar", runner: runner)

        let secret = "zai-super-secret-token-123"
        try await manager.setAPIKey(
            provider: "zai",
            apiKey: "  \(secret) \n",
            label: "Team Account",
            usageScope: "team",
            organizationID: "org_abc",
            workspaceID: "proj_xyz"
        )

        XCTAssertEqual(runner.calls.count, 1)
        let call = runner.calls[0]
        XCTAssertEqual(
            call.arguments,
            [
                "config", "set-api-key",
                "--provider", "zai",
                "--stdin",
                "--label", "Team Account",
                "--usage-scope", "team",
                "--organization-id", "org_abc",
                "--workspace-id", "proj_xyz",
                "--json"
            ]
        )
        XCTAssertFalse(call.arguments.contains(secret))
        XCTAssertEqual(call.standardInput, Data(secret.utf8))
    }

    func testSetCookieWritesCookieOnlyToStandardInput() async throws {
        let runner = CapturingProcessRunner {
            ProcessOutput(stdout: Data("{}".utf8), stderr: Data(), exitCode: 0)
        }
        let manager = CodexBarConfigManager(executablePath: "/opt/homebrew/bin/codexbar", runner: runner)

        let cookie = "sessionKey=sk-cookie-value; path=/"
        try await manager.setCookie(provider: "cursor", cookieHeader: "  \(cookie) ")

        XCTAssertEqual(runner.calls.count, 1)
        let call = runner.calls[0]
        XCTAssertEqual(call.arguments, ["config", "set-cookie", "--provider", "cursor", "--stdin", "--json"])
        XCTAssertFalse(call.arguments.contains(cookie))
        XCTAssertEqual(call.standardInput, Data(cookie.utf8))
    }

    func testEnableDisableSourceClearAndSlugValidation() async throws {
        let runner = CapturingProcessRunner {
            ProcessOutput(stdout: Data("{}".utf8), stderr: Data(), exitCode: 0)
        }
        let manager = CodexBarConfigManager(executablePath: "/opt/homebrew/bin/codexbar", runner: runner)

        try await manager.setEnabled(provider: "kimi", enabled: true)
        try await manager.setEnabled(provider: "kimi", enabled: false)
        try await manager.setSource(provider: "kimi", source: "api")
        try await manager.clearCredential(provider: "zai", apiKey: true, cookie: false)

        XCTAssertEqual(runner.calls.count, 4)
        XCTAssertEqual(runner.calls[0].arguments, ["config", "enable", "--provider", "kimi", "--json"])
        XCTAssertEqual(runner.calls[1].arguments, ["config", "disable", "--provider", "kimi", "--json"])
        XCTAssertEqual(runner.calls[2].arguments, ["config", "set-source", "--provider", "kimi", "--source", "api", "--json"])
        XCTAssertEqual(runner.calls[3].arguments, ["config", "clear-credential", "--provider", "zai", "--api-key", "--json"])

        for badSlug in ["", "../bad", "zai;ls", "ZAI"] {
            do {
                try await manager.setEnabled(provider: badSlug, enabled: true)
                XCTFail("Expected invalid slug rejection for '\(badSlug)'")
            } catch let error as CodexBarConfigError {
                XCTAssertEqual(error, .invalidProviderSlug(badSlug))
            }
        }
    }
}
