import os
import XCTest
@testable import AIStatsBarCore

private final class MockProcessRunner: ProcessRunning {
    private struct RecordedCall: Sendable {
        let executablePath: String
        let arguments: [String]
        let environment: [String: String]?
    }

    private let resultProvider: @Sendable (Int) throws -> ProcessOutput
    private let lock = OSAllocatedUnfairLock(initialState: [RecordedCall]())

    init(resultProvider: @escaping @Sendable () throws -> ProcessOutput) {
        self.resultProvider = { _ in try resultProvider() }
    }

    init(indexedResultProvider: @escaping @Sendable (Int) throws -> ProcessOutput) {
        self.resultProvider = indexedResultProvider
    }

    func run(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?,
        standardInput: Data?,
        timeout: TimeInterval
    ) async throws -> ProcessOutput {
        let callIndex = lock.withLock { calls in
            let index = calls.count
            calls.append(
                RecordedCall(
                    executablePath: executablePath,
                    arguments: arguments,
                    environment: environment
                )
            )
            return index
        }
        return try resultProvider(callIndex)
    }

    var recordedEnvironments: [[String: String]?] {
        lock.withLock { $0.map(\.environment) }
    }

    var recordedArguments: [[String]] {
        lock.withLock { $0.map(\.arguments) }
    }
}

final class AntigravityParserTests: XCTestCase {
    func testParsesLiveCapturedAgyEnvelopeJSON() throws {
        let json = """
        {
          "conversation_id": "",
          "status": "SUCCESS",
          "response": "Gemini Models\\tWeekly Limit Remaining\\t95%\\t2026-12-09T20:22:14Z\\n",
          "command": {
            "name": "usage",
            "data": {
              "description": "Within each group, models share a weekly limit and a 5-hour limit.",
              "groups": [
                {
                  "name": "Gemini Models",
                  "description": "Models within this group: Gemini 4 Neon, Gemini 4 Carbon",
                  "buckets": [
                    {
                      "id": "gemini-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.9486202597618103,
                      "reset_time": "2026-12-09T20:22:14Z"
                    },
                    {
                      "id": "gemini-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 0.8117627501487732,
                      "reset_time": "2026-12-03T01:22:14Z"
                    }
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "description": "Models within this group: Claude Opus 5.5, Claude Sonnet 5.5",
                  "buckets": [
                    {
                      "id": "3p-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.5,
                      "reset_time": "2026-12-07T21:58:51Z"
                    },
                    {
                      "id": "3p-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 1,
                      "reset_time": "1970-01-01T00:00:00Z"
                    }
                  ]
                }
              ]
            }
          }
        }
        """

        let snapshots = try AntigravityUsageParser.parse(data: Data(json.utf8))
        XCTAssertEqual(snapshots.count, 1)

        let snapshot = snapshots[0]
        XCTAssertEqual(snapshot.providerID, .antigravity)
        XCTAssertEqual(snapshot.source, "agy-cli")
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(
            snapshot.rateWindows.map(\.title),
            ["Gemini 5-hour", "Gemini Weekly", "Claude/GPT 5-hour", "Claude/GPT Weekly"]
        )

        XCTAssertEqual(snapshot.rateWindows[0].remainingPercent, 81.17627501487732, accuracy: 0.0001)
        XCTAssertEqual(snapshot.rateWindows[0].windowMinutes, 300)
        XCTAssertNotNil(snapshot.rateWindows[0].resetsAt)

        XCTAssertEqual(snapshot.rateWindows[1].remainingPercent, 94.86202597618103, accuracy: 0.0001)
        XCTAssertEqual(snapshot.rateWindows[1].windowMinutes, 10080)
        XCTAssertNotNil(snapshot.rateWindows[1].resetsAt)

        // Epoch-zero placeholder must become nil.
        XCTAssertEqual(snapshot.rateWindows[2].remainingPercent, 100, accuracy: 0.0001)
        XCTAssertNil(snapshot.rateWindows[2].resetsAt)

        XCTAssertEqual(snapshot.rateWindows[3].remainingPercent, 50, accuracy: 0.0001)
        XCTAssertNotNil(snapshot.rateWindows[3].resetsAt)

        XCTAssertEqual(snapshot.details.count, 2)
        XCTAssertEqual(snapshot.details[0].label, "Gemini Models")
        XCTAssertEqual(snapshot.details[0].value, "Gemini 4 Neon, Gemini 4 Carbon")
    }

    func testParsesDirectGroupsPayload() throws {
        let json = """
        {
          "groups": [
            {
              "id": "gemini",
              "name": "Gemini Models",
              "buckets": [
                {
                  "id": "gemini-weekly",
                  "name": "Weekly Limit Remaining",
                  "remaining_fraction": 0.0000769,
                  "reset_time": "2026-12-08T06:03:51Z"
                }
              ]
            }
          ]
        }
        """

        let snapshots = try AntigravityUsageParser.parse(data: Data(json.utf8))
        XCTAssertEqual(snapshots.count, 1)
        XCTAssertEqual(snapshots[0].status, .ok)
        XCTAssertEqual(snapshots[0].rateWindows.map(\.title), ["Gemini Weekly"])
        XCTAssertEqual(snapshots[0].rateWindows[0].remainingPercent, 0.00769, accuracy: 0.0001)
    }

    func testParsesTSVFallbackWhenGroupsMissing() throws {
        let json = """
        {
          "status": "SUCCESS",
          "response": "Gemini Models\\tFive Hour Limit Remaining\\t81%\\t2026-12-03T01:22:14Z\\nClaude and GPT models\\tWeekly Limit Remaining\\t100%\\t1970-01-01T00:00:00Z\\n"
        }
        """

        let snapshots = try AntigravityUsageParser.parse(data: Data(json.utf8))
        XCTAssertEqual(snapshots.count, 1)
        XCTAssertEqual(snapshots[0].status, .ok)
        XCTAssertEqual(snapshots[0].rateWindows.map(\.title), ["Gemini 5-hour", "Claude/GPT Weekly"])
        XCTAssertEqual(snapshots[0].rateWindows[0].remainingPercent, 81, accuracy: 0.001)
        XCTAssertNotNil(snapshots[0].rateWindows[0].resetsAt)
        XCTAssertEqual(snapshots[0].rateWindows[1].remainingPercent, 100, accuracy: 0.001)
        XCTAssertNil(snapshots[0].rateWindows[1].resetsAt)
    }

    func testAdapterInjectsDisableAutoUpdateEnv() async throws {
        let samplePayload = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": "gemini-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 0.9,
                      "reset_time": "2026-12-03T01:22:14Z"
                    }
                  ]
                }
              ]
            }
          }
        }
        """

        let mockRunner = MockProcessRunner {
            ProcessOutput(stdout: Data(samplePayload.utf8), stderr: Data(), exitCode: 0)
        }
        let adapter = AntigravityCLIAdapter(executablePath: "/mock/agy", runner: mockRunner)
        let snapshots = try await adapter.fetchSnapshots()

        XCTAssertEqual(snapshots.count, 1)
        XCTAssertEqual(snapshots[0].rateWindows.first?.remainingPercent ?? -1, 90, accuracy: 0.001)
        XCTAssertEqual(mockRunner.recordedArguments, [["usage", "--json"]])
        XCTAssertEqual(
            mockRunner.recordedEnvironments.first??["AGY_CLI_DISABLE_AUTO_UPDATE"],
            "true"
        )
    }

    func testExtractsJSONWhenPrecededBySpinnerOrBannerNoise() throws {
        let noisyStdout = """
        Checking account...
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.68,"reset_time":"2026-12-03T01:22:14Z"}]}]}}}
        Done.
        """

        let snapshots = try AntigravityUsageParser.parse(data: Data(noisyStdout.utf8))
        XCTAssertEqual(snapshots.count, 1)
        XCTAssertEqual(snapshots[0].status, .ok)
        XCTAssertEqual(snapshots[0].rateWindows.first?.remainingPercent ?? -1, 68, accuracy: 0.001)
    }

    func testProcessRunnerSanitizesAntigravityAgentProxyAndEphemeralCertEnvironment() {
        let baseEnv: [String: String] = [
            "USER": "tester",
            "HOME": "/Users/tester",
            "PATH": "/usr/bin:/bin",
            "ANTIGRAVITY_CLI_PATH": "/Users/tester/.local/bin/agy",
            "ANTIGRAVITY_AGENT": "1",
            "ANTIGRAVITY_LS_ADDRESS": "localhost:57593",
            "ANTIGRAVITY_CSRF_TOKEN": "secret-csrf",
            "ANTIGRAVITY_CONVERSATION_ID": "conv-123",
            "ANTIGRAVITY_TRAJECTORY_ID": "traj-123",
            "ANTIGRAVITY_PROJECT_ID": "proj-123",
            "ANTIGRAVITY_SOURCE_METADATA": "{}",
            "ANTIGRAVITY_AGENTAPI_EXE": "/Applications/Antigravity.app/Contents/Resources/bin/language_server",
            "ANTIGRAVITY_APP_DATA_DIR": "/Users/tester/.gemini/antigravity",
            "ANTIGRAVITY_LS_VERSION": "hub-2.40.0",
            "AGY_REQUIRE_AUTHENTICATED_UI_BOOTSTRAP": "1",
            "HTTP_PROXY": "http://127.0.0.1:55108",
            "HTTPS_PROXY": "http://127.0.0.1:55108",
            "http_proxy": "http://localhost:55108",
            "https_proxy": "http://[::1]:55108",
            "NO_PROXY": "localhost,127.0.0.1",
            "SSL_CERT_FILE": "/var/folders/gs/abc/T/proxy_cert_410270162.pem",
            "CURL_CA_BUNDLE": "/var/folders/gs/abc/T/proxy_cert_410270162.pem",
            "NODE_EXTRA_CA_CERTS": "/var/folders/gs/abc/T/proxy_cert_410270162.pem",
            "GIT_SSL_CAINFO": "/var/folders/gs/abc/T/proxy_cert_410270162.pem",
            "PIP_CERT": "/var/folders/gs/abc/T/proxy_cert_410270162.pem",
            "AWS_CA_BUNDLE": "/var/folders/gs/abc/T/proxy_cert_410270162.pem",
            "REQUESTS_CA_BUNDLE": "/var/folders/gs/abc/T/proxy_cert_410270162.pem",
            "GRPC_DEFAULT_SSL_ROOTS_FILE_PATH": "/var/folders/gs/abc/T/proxy_cert_410270162.pem"
        ]

        let sanitized = ProcessRunner.defaultEnvironment(base: baseEnv, fileExists: { _ in true })

        XCTAssertEqual(sanitized["USER"], "tester")
        XCTAssertEqual(sanitized["HOME"], "/Users/tester")
        XCTAssertEqual(sanitized["ANTIGRAVITY_CLI_PATH"], "/Users/tester/.local/bin/agy")
        XCTAssertFalse((sanitized["PATH"] ?? "").isEmpty)

        let strippedKeys = [
            "ANTIGRAVITY_AGENT",
            "ANTIGRAVITY_LS_ADDRESS",
            "ANTIGRAVITY_CSRF_TOKEN",
            "ANTIGRAVITY_CONVERSATION_ID",
            "ANTIGRAVITY_TRAJECTORY_ID",
            "ANTIGRAVITY_PROJECT_ID",
            "ANTIGRAVITY_SOURCE_METADATA",
            "ANTIGRAVITY_AGENTAPI_EXE",
            "ANTIGRAVITY_APP_DATA_DIR",
            "ANTIGRAVITY_LS_VERSION",
            "AGY_REQUIRE_AUTHENTICATED_UI_BOOTSTRAP",
            "HTTP_PROXY",
            "HTTPS_PROXY",
            "http_proxy",
            "https_proxy",
            "NO_PROXY",
            "SSL_CERT_FILE",
            "CURL_CA_BUNDLE",
            "NODE_EXTRA_CA_CERTS",
            "GIT_SSL_CAINFO",
            "PIP_CERT",
            "AWS_CA_BUNDLE",
            "REQUESTS_CA_BUNDLE",
            "GRPC_DEFAULT_SSL_ROOTS_FILE_PATH"
        ]
        for key in strippedKeys {
            XCTAssertNil(sanitized[key], "Expected \(key) to be stripped")
        }
    }

    func testProcessRunnerPreservesLegitimateProxyAndExistingCABundleAndStripsMissingCAFile() {
        let regularEnv: [String: String] = [
            "HTTP_PROXY": "http://proxy.corp.internal:8080",
            "HTTPS_PROXY": "http://127.0.0.1:7890",
            "NO_PROXY": "localhost,internal",
            "SSL_CERT_FILE": "/etc/ssl/corp-ca.pem",
            "CURL_CA_BUNDLE": "/tmp/missing-ca.pem"
        ]

        let sanitizedRegular = ProcessRunner.defaultEnvironment(base: regularEnv) { path in
            path == "/etc/ssl/corp-ca.pem"
        }

        XCTAssertEqual(sanitizedRegular["HTTP_PROXY"], "http://proxy.corp.internal:8080")
        XCTAssertEqual(sanitizedRegular["HTTPS_PROXY"], "http://127.0.0.1:7890")
        XCTAssertEqual(sanitizedRegular["NO_PROXY"], "localhost,internal")
        XCTAssertEqual(sanitizedRegular["SSL_CERT_FILE"], "/etc/ssl/corp-ca.pem")
        XCTAssertNil(sanitizedRegular["CURL_CA_BUNDLE"])

        // When an ephemeral proxy_cert_*.pem is present alongside a corporate proxy and a loopback proxy,
        // only the loopback proxy is stripped while the corporate proxy remains intact.
        let mixedAgentCertEnv: [String: String] = [
            "HTTP_PROXY": "http://proxy.corp.internal:8080",
            "HTTPS_PROXY": "http://127.0.0.1:55108",
            "NO_PROXY": "localhost,internal",
            "SSL_CERT_FILE": "/tmp/proxy_cert_999.pem"
        ]
        let sanitizedMixed = ProcessRunner.defaultEnvironment(base: mixedAgentCertEnv, fileExists: { _ in true })
        XCTAssertEqual(sanitizedMixed["HTTP_PROXY"], "http://proxy.corp.internal:8080")
        XCTAssertNil(sanitizedMixed["HTTPS_PROXY"])
        XCTAssertEqual(sanitizedMixed["NO_PROXY"], "localhost,internal")
        XCTAssertNil(sanitizedMixed["SSL_CERT_FILE"])
    }

    func testAdapterRetriesWithoutProxyEnvironmentWhenFirstAttemptFails() async throws {
        let validPayload = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": "gemini-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 0.9,
                      "reset_time": "2026-12-03T01:22:14Z"
                    },
                    {
                      "id": "gemini-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.5,
                      "reset_time": "2026-12-09T20:22:14Z"
                    }
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "buckets": [
                    {
                      "id": "3p-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 1.0
                    },
                    {
                      "id": "3p-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 1.0
                    }
                  ]
                }
              ]
            }
          }
        }
        """

        let mockRunner = MockProcessRunner { callIndex in
            if callIndex == 0 {
                return ProcessOutput(
                    stdout: Data(),
                    stderr: Data("Error: Please sign in to view account usage.".utf8),
                    exitCode: 1
                )
            }
            return ProcessOutput(stdout: Data(validPayload.utf8), stderr: Data(), exitCode: 0)
        }

        let adapter = AntigravityCLIAdapter(
            executablePath: "/mock/agy",
            runner: mockRunner,
            environmentProvider: {
                [
                    "PATH": "/usr/bin:/bin",
                    "HOME": "/Users/tester",
                    "HTTPS_PROXY": "http://127.0.0.1:55108",
                    "SSL_CERT_FILE": "/tmp/custom.pem"
                ]
            }
        )

        let snapshots = try await adapter.fetchSnapshots()
        XCTAssertEqual(snapshots.count, 1)
        XCTAssertEqual(snapshots[0].status, .ok)
        XCTAssertEqual(snapshots[0].rateWindows.count, 4)

        XCTAssertEqual(mockRunner.recordedEnvironments.count, 2)
        XCTAssertEqual(mockRunner.recordedEnvironments[0]?["HTTPS_PROXY"], "http://127.0.0.1:55108")
        XCTAssertEqual(mockRunner.recordedEnvironments[0]?["SSL_CERT_FILE"], "/tmp/custom.pem")
        XCTAssertEqual(mockRunner.recordedEnvironments[0]?["AGY_CLI_DISABLE_AUTO_UPDATE"], "true")

        XCTAssertNil(mockRunner.recordedEnvironments[1]?["HTTPS_PROXY"])
        XCTAssertNil(mockRunner.recordedEnvironments[1]?["SSL_CERT_FILE"])
        XCTAssertEqual(mockRunner.recordedEnvironments[1]?["AGY_CLI_DISABLE_AUTO_UPDATE"], "true")
        XCTAssertEqual(mockRunner.recordedEnvironments[1]?["HOME"], "/Users/tester")
    }
}
