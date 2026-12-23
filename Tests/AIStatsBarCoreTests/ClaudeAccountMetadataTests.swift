import os
import XCTest
@testable import AIStatsBarCore

private final class MockClaudeMetadataProcessRunner: ProcessRunning {
    private let handler: @Sendable (String, [String], [String: String]?) throws -> ProcessOutput
    private let lock = OSAllocatedUnfairLock(initialState: [[String]]())

    init(handler: @escaping @Sendable (String, [String], [String: String]?) throws -> ProcessOutput) {
        self.handler = handler
    }

    func run(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?,
        standardInput: Data?,
        timeout: TimeInterval
    ) async throws -> ProcessOutput {
        lock.withLock { $0.append(arguments) }
        return try handler(executablePath, arguments, environment)
    }
}

final class ClaudeAccountMetadataTests: XCTestCase {
    func testResolvePlanNameForKnownTiersAndGenericFallback() {
        XCTAssertEqual(
            ClaudeAccountMetadataReader.resolvePlanName(
                organizationType: "claude_pro",
                organizationRateLimitTier: "default_claude_ai",
                userRateLimitTier: nil,
                seatTier: nil
            ),
            "Pro"
        )
        XCTAssertEqual(
            ClaudeAccountMetadataReader.resolvePlanName(
                organizationType: "claude_max",
                organizationRateLimitTier: "default_claude_max_5x",
                userRateLimitTier: nil,
                seatTier: nil
            ),
            "Max 5x"
        )
        XCTAssertEqual(
            ClaudeAccountMetadataReader.resolvePlanName(
                organizationType: "claude_max",
                organizationRateLimitTier: "default_claude_max_20x",
                userRateLimitTier: nil,
                seatTier: nil
            ),
            "Max 20x"
        )
        XCTAssertEqual(
            ClaudeAccountMetadataReader.resolvePlanName(
                organizationType: "claude_max",
                organizationRateLimitTier: "default_claude_ai",
                userRateLimitTier: nil,
                seatTier: nil
            ),
            "Max"
        )
        XCTAssertEqual(
            ClaudeAccountMetadataReader.resolvePlanName(
                organizationType: "claude_team",
                organizationRateLimitTier: nil,
                userRateLimitTier: nil,
                seatTier: nil
            ),
            "Team"
        )
        XCTAssertEqual(
            ClaudeAccountMetadataReader.resolvePlanName(
                organizationType: "claude_enterprise",
                organizationRateLimitTier: nil,
                userRateLimitTier: nil,
                seatTier: nil
            ),
            "Enterprise"
        )
        XCTAssertEqual(
            ClaudeAccountMetadataReader.resolvePlanName(
                organizationType: "claude_edu",
                organizationRateLimitTier: nil,
                userRateLimitTier: nil,
                seatTier: nil
            ),
            "Edu"
        )
        XCTAssertEqual(
            ClaudeAccountMetadataReader.resolvePlanName(
                organizationType: "claude_free",
                organizationRateLimitTier: nil,
                userRateLimitTier: nil,
                seatTier: nil
            ),
            "Free"
        )
        // userRateLimitTier takes precedence over organizationRateLimitTier
        XCTAssertEqual(
            ClaudeAccountMetadataReader.resolvePlanName(
                organizationType: "claude_max",
                organizationRateLimitTier: "default_claude_max_20x",
                userRateLimitTier: "default_claude_max_5x",
                seatTier: nil
            ),
            "Max 5x"
        )
        // seatTier fallback when organizationType & rateLimitTiers are absent or generic
        XCTAssertEqual(
            ClaudeAccountMetadataReader.resolvePlanName(
                organizationType: nil,
                organizationRateLimitTier: "default_claude_ai",
                userRateLimitTier: nil,
                seatTier: "enterprise_seat"
            ),
            "Enterprise"
        )
        XCTAssertEqual(
            ClaudeAccountMetadataReader.resolvePlanName(
                organizationType: nil,
                organizationRateLimitTier: nil,
                userRateLimitTier: nil,
                seatTier: "team"
            ),
            "Team"
        )
        XCTAssertEqual(
            ClaudeAccountMetadataReader.resolvePlanName(
                organizationType: nil,
                organizationRateLimitTier: nil,
                userRateLimitTier: nil,
                seatTier: "pro"
            ),
            "Pro"
        )
        // Generic tier string alone must never leak raw `default_claude_ai`
        XCTAssertNil(
            ClaudeAccountMetadataReader.resolvePlanName(
                organizationType: nil,
                organizationRateLimitTier: "default_claude_ai",
                userRateLimitTier: nil,
                seatTier: nil
            )
        )
    }

    func testEnrichClaudeSnapshotsEnforcesEmailMatchAndNeverOverwrites() async throws {
        let metadata = ClaudeLocalAccountMetadata(
            emailAddress: "user@example.com",
            planName: "Pro",
            organizationType: "claude_pro",
            rateLimitTier: "default_claude_ai"
        )

        let matchingPrimary = ProviderQuotaSnapshot(
            providerID: .claude,
            accountEmail: "USER@example.com",
            planName: nil,
            source: "web",
            status: .ok,
            accountSourceKind: .primary
        )
        let mismatchedPrimary = ProviderQuotaSnapshot(
            providerID: .claude,
            accountEmail: "other@example.com",
            planName: nil,
            source: "web",
            status: .ok,
            accountSourceKind: .primary
        )
        let explicitPlanPrimary = ProviderQuotaSnapshot(
            providerID: .claude,
            accountEmail: "user@example.com",
            planName: "Max",
            source: "web",
            status: .ok,
            accountSourceKind: .primary
        )
        let erroredPrimary = ProviderQuotaSnapshot(
            providerID: .claude,
            accountEmail: "user@example.com",
            planName: nil,
            source: "web",
            status: .error("Auth expired"),
            accountSourceKind: .primary
        )
        let codexSnapshot = ProviderQuotaSnapshot(
            providerID: .codex,
            accountEmail: "user@example.com",
            planName: nil,
            source: "oauth",
            status: .ok,
            accountSourceKind: .primary
        )
        let antigravitySnapshot = ProviderQuotaSnapshot(
            providerID: .antigravity,
            accountEmail: "user@example.com",
            planName: "Google AI Pro",
            source: "oauth",
            status: .ok,
            accountSourceKind: .primary
        )
        let tokenAccountNilEmail = ProviderQuotaSnapshot(
            providerID: .claude,
            accountEmail: nil,
            planName: nil,
            source: "oauth",
            status: .ok,
            accountKey: "token-2",
            accountLabel: "Token 2",
            accountSourceKind: .codexBarTokenAccount
        )
        let tokenAccountMismatchedEmail = ProviderQuotaSnapshot(
            providerID: .claude,
            accountEmail: "team@example.com",
            planName: nil,
            source: "oauth",
            status: .ok,
            accountKey: "token-3",
            accountLabel: "Token 3",
            accountSourceKind: .codexBarTokenAccount
        )
        let tokenAccountMatchingEmail = ProviderQuotaSnapshot(
            providerID: .claude,
            accountEmail: "user@example.com",
            planName: nil,
            source: "oauth",
            status: .ok,
            accountKey: "token-1",
            accountLabel: "Token 1",
            accountSourceKind: .codexBarTokenAccount
        )

        let enriched = ClaudeAccountMetadataReader.enrichClaudeSnapshots(
            [
                matchingPrimary,
                mismatchedPrimary,
                explicitPlanPrimary,
                erroredPrimary,
                codexSnapshot,
                antigravitySnapshot,
                tokenAccountNilEmail,
                tokenAccountMismatchedEmail,
                tokenAccountMatchingEmail
            ],
            with: metadata
        )

        XCTAssertEqual(enriched[0].planName, "Pro")
        XCTAssertNil(enriched[1].planName)
        XCTAssertEqual(enriched[2].planName, "Max")
        XCTAssertNil(enriched[3].planName)
        XCTAssertNil(enriched[4].planName)
        XCTAssertEqual(enriched[5].planName, "Google AI Pro")
        XCTAssertNil(enriched[6].planName)
        XCTAssertNil(enriched[7].planName)
        XCTAssertEqual(enriched[8].planName, "Pro")

        // Verify CodexBarCLIAdapter invokes claudeMetadataProvider when Claude planName is nil.
        let usagePayload = """
        [
          {
            "provider": "claude",
            "source": "web",
            "usage": {
              "accountEmail": "user@example.com",
              "primary": { "usedPercent": 12, "windowMinutes": 300 }
            }
          }
        ]
        """
        let runner = MockClaudeMetadataProcessRunner { _, arguments, _ in
            if arguments == ["usage", "--format", "json"] {
                return ProcessOutput(stdout: Data(usagePayload.utf8), stderr: Data(), exitCode: 0)
            }
            return ProcessOutput(stdout: Data("{\"providers\":[]}".utf8), stderr: Data(), exitCode: 0)
        }
        let adapter = CodexBarCLIAdapter(
            executablePath: "/mock/codexbar",
            runner: runner,
            claudeMetadataProvider: { metadata }
        )
        let fetched = try await adapter.fetchSnapshots()
        XCTAssertEqual(fetched.first?.providerID, .claude)
        XCTAssertEqual(fetched.first?.planName, "Pro")
    }

    func testAccountSwitchServiceDetectsClaudeEmailAndPlan() throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("aistatsbar-claudemeta-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let switchService = AccountSwitchService(baseDirectoryURL: tempBase)
        let profileDir = try switchService.createProfileDirectory(
            for: .claudeConfigDir,
            label: "Work",
            id: UUID()
        )
        let claudeJSON = """
        {
          "oauthAccount": {
            "emailAddress": "work@company.com",
            "organizationType": "claude_max",
            "organizationRateLimitTier": "default_claude_max_5x",
            "billingType": "stripe_subscription"
          }
        }
        """
        try claudeJSON.write(
            to: URL(fileURLWithPath: profileDir).appendingPathComponent(".claude.json"),
            atomically: true,
            encoding: .utf8
        )

        let status = switchService.inspectProfileDirectory(profileDir, kind: .claudeConfigDir)
        XCTAssertTrue(status.exists)
        XCTAssertTrue(status.hasConfirmedSignIn)
        XCTAssertEqual(status.detectedAccountEmail, "work@company.com")
        XCTAssertEqual(status.detectedPlanName, "Max 5x")
    }

    func testManagedAccountProfileAdapterAppliesDetectedClaudePlanFallback() async throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("aistatsbar-claudefallback-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let switchService = AccountSwitchService(baseDirectoryURL: tempBase)
        let profileID = UUID()
        let dirPath = try switchService.createProfileDirectory(
            for: .claudeConfigDir,
            label: "Pro Account",
            id: profileID
        )
        let claudeJSON = """
        {
          "oauthAccount": {
            "emailAddress": "pro.user@example.com",
            "organizationType": "claude_pro",
            "organizationRateLimitTier": "default_claude_ai"
          }
        }
        """
        try claudeJSON.write(
            to: URL(fileURLWithPath: dirPath).appendingPathComponent(".claude.json"),
            atomically: true,
            encoding: .utf8
        )

        let profile = ManagedAccountProfile(
            id: profileID,
            label: "Pro Account",
            kind: .claudeConfigDir,
            configDirectoryPath: dirPath,
            hasKeychainCredential: false
        )

        // 1. Mock `codexbar --source cli` omitting `loginMethod` -> enriched to `Pro`.
        let cliPayloadWithoutPlan = """
        [
          {
            "provider": "claude",
            "source": "cli",
            "rateWindowLabels": {
              "primary": "5-hour",
              "secondary": "Weekly"
            },
            "usage": {
              "accountEmail": "pro.user@example.com",
              "primary": { "usedPercent": 10, "windowMinutes": 300 },
              "secondary": { "usedPercent": 20, "windowMinutes": 10080 }
            }
          }
        ]
        """
        let successRunner = MockClaudeMetadataProcessRunner { _, _, _ in
            ProcessOutput(stdout: Data(cliPayloadWithoutPlan.utf8), stderr: Data(), exitCode: 0)
        }
        let adapter = ManagedAccountProfileAdapter(
            profilesProvider: { [profile] },
            activeCLIDefaultsProvider: { [.claude: profileID] },
            secretStore: InMemorySecretStore(),
            runner: successRunner,
            codexBarExecutablePathProvider: { "/mock/codexbar" },
            switchService: switchService
        )
        let cliSnapshots = try await adapter.fetchSnapshots()
        XCTAssertEqual(cliSnapshots.count, 1)
        XCTAssertEqual(cliSnapshots[0].status, .ok)
        XCTAssertEqual(cliSnapshots[0].planName, "Pro")

        // 2. Failing runner fallback readiness snapshot -> receives detected `Pro` instead of `"CLI Profile"`.
        let failingRunner = MockClaudeMetadataProcessRunner { _, _, _ in
            throw ProcessRunnerError.nonZeroExit(command: "codexbar", exitCode: 1, stderr: "CLI error")
        }
        let fallbackAdapter = ManagedAccountProfileAdapter(
            profilesProvider: { [profile] },
            activeCLIDefaultsProvider: { [.claude: profileID] },
            secretStore: InMemorySecretStore(),
            runner: failingRunner,
            codexBarExecutablePathProvider: { "/mock/codexbar" },
            switchService: switchService
        )
        let fallbackSnapshots = try await fallbackAdapter.fetchSnapshots()
        XCTAssertEqual(fallbackSnapshots.count, 1)
        XCTAssertEqual(fallbackSnapshots[0].planName, "Pro")

        // 3. Disagreed profile email must NOT inherit directory's planName.
        let mismatchedProfile = profile.withAccountEmail("different@example.com")
        let mismatchedAdapter = ManagedAccountProfileAdapter(
            profilesProvider: { [mismatchedProfile] },
            activeCLIDefaultsProvider: { [:] },
            secretStore: InMemorySecretStore(),
            runner: failingRunner,
            codexBarExecutablePathProvider: { "/mock/codexbar" },
            switchService: switchService
        )
        let mismatchedSnapshots = try await mismatchedAdapter.fetchSnapshots()
        XCTAssertEqual(mismatchedSnapshots.first?.planName, "CLI Profile")

        // 4. ClaudeOAuthUsageParser uses fallbackPlanName when provided and `"OAuth"` when nil.
        let oauthPayload = """
        {
          "five_hour": { "utilization": 15.0, "resets_at": "2026-12-04T20:00:00Z" },
          "seven_day": { "utilization": 30.0, "resets_at": "2026-12-10T20:00:00Z" }
        }
        """
        let oauthWithFallback = try ClaudeOAuthUsageParser.parse(
            data: Data(oauthPayload.utf8),
            profile: profile,
            fallbackPlanName: "Max 5x"
        )
        XCTAssertEqual(oauthWithFallback.planName, "Max 5x")

        let oauthWithoutFallback = try ClaudeOAuthUsageParser.parse(
            data: Data(oauthPayload.utf8),
            profile: profile
        )
        XCTAssertEqual(oauthWithoutFallback.planName, "OAuth")
    }
}
