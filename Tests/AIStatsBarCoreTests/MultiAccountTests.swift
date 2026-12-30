import os
import XCTest
@testable import AIStatsBarCore

private final class MockManagedProfileProcessRunner: ProcessRunning, InteractiveProcessRunning {
    struct Call: Sendable {
        let executablePath: String
        let arguments: [String]
        let environment: [String: String]?
    }

    private let resultProvider: @Sendable () throws -> ProcessOutput
    private let lock = OSAllocatedUnfairLock(initialState: [Call]())

    init(resultProvider: @escaping @Sendable () throws -> ProcessOutput) {
        self.resultProvider = resultProvider
    }

    func run(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?,
        standardInput: Data?,
        timeout: TimeInterval
    ) async throws -> ProcessOutput {
        lock.withLock {
            $0.append(Call(executablePath: executablePath, arguments: arguments, environment: environment))
        }
        return try resultProvider()
    }

    func runUntilComplete(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?,
        standardInput: Data,
        timeout: TimeInterval,
        isComplete: @escaping @Sendable (Data) -> Bool
    ) async throws -> ProcessOutput {
        try await run(
            executablePath: executablePath,
            arguments: arguments,
            environment: environment,
            standardInput: standardInput,
            timeout: timeout
        )
    }

    var recordedCalls: [Call] {
        lock.withLock { $0 }
    }
}

final class MultiAccountTests: XCTestCase {
    func testSnapshotKeyCompactLabelAndLegacyDecoding() throws {
        let single = ProviderQuotaSnapshot(providerID: .claude, source: "oauth")
        XCTAssertEqual(single.id, "claude")
        XCTAssertEqual(single.snapshotKey, "claude")
        XCTAssertEqual(single.compactAccountLabel, "Default")

        let keyed = ProviderQuotaSnapshot(
            providerID: .claude,
            accountEmail: "work@company.com",
            source: "oauth",
            accountKey: "Work-Key",
            accountLabel: "Work",
            accountSourceKind: .managedCLIProfile,
            isActiveAccount: true
        )
        XCTAssertEqual(keyed.normalizedAccountKey, "work-key")
        XCTAssertEqual(keyed.snapshotKey, "claude#work-key")
        XCTAssertEqual(keyed.id, "claude#work-key")
        XCTAssertEqual(keyed.compactAccountLabel, "Work")

        let emailOnly = ProviderQuotaSnapshot(
            providerID: .codex,
            accountEmail: "personal.dev@example.com",
            source: "oauth"
        )
        XCTAssertEqual(emailOnly.compactAccountLabel, "personal.dev")

        // Legacy JSON serialized without multi-account fields must decode cleanly with defaults.
        let legacyJSON = """
        {
          "providerID": "zai",
          "displayName": "Z.AI",
          "source": "api",
          "rateWindows": [],
          "details": [],
          "status": { "ok": {} }
        }
        """
        let decoded = try JSONDecoder().decode(ProviderQuotaSnapshot.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.providerID, .zai)
        XCTAssertNil(decoded.accountKey)
        XCTAssertNil(decoded.accountLabel)
        XCTAssertEqual(decoded.accountSourceKind, .primary)
        XCTAssertFalse(decoded.isActiveAccount)
    }

    func testSnapshotMergerPreservesMultiAccountsAndMergesUnidentifiedActiveTarget() throws {
        let claudePersonal = ProviderQuotaSnapshot(
            providerID: .claude,
            accountEmail: "personal@example.com",
            planName: "Pro",
            source: "web",
            rateWindows: [RateWindow(id: "p-5h", title: "5-hour", usedPercent: 20, windowMinutes: 300)],
            status: .ok,
            accountKey: "personal@example.com",
            accountLabel: "Personal",
            accountSourceKind: .primary,
            isActiveAccount: true
        )
        let claudeWork = ProviderQuotaSnapshot(
            providerID: .claude,
            accountEmail: "work@company.com",
            planName: "Team",
            source: "oauth",
            rateWindows: [RateWindow(id: "w-5h", title: "5-hour", usedPercent: 75, windowMinutes: 300)],
            status: .ok,
            accountKey: "profile:11111111-1111-1111-1111-111111111111",
            accountLabel: "Work",
            accountSourceKind: .managedCLIProfile,
            isActiveAccount: false
        )

        let zai1Config = CustomProviderConfig(preset: .zai, displayName: "Z.AI Personal", authMethod: .apiKey, endpointURL: CustomProviderPreset.zai.defaultEndpointURL)
        let zai2Config = CustomProviderConfig(preset: .zai, displayName: "Z.AI Work", authMethod: .apiKey, endpointURL: CustomProviderPreset.zai.defaultEndpointURL)
        let zai1 = ProviderQuotaSnapshot(
            providerID: .zai,
            displayName: zai1Config.displayName,
            source: "api key",
            rateWindows: [RateWindow(id: "z1", title: "5-hour Tokens", usedPercent: 10, windowMinutes: 300)],
            status: .ok,
            accountKey: "custom:\(zai1Config.id.uuidString)",
            accountLabel: zai1Config.displayName,
            accountSourceKind: .customKeychain
        )
        let zai2 = ProviderQuotaSnapshot(
            providerID: .zai,
            displayName: zai2Config.displayName,
            source: "api key",
            rateWindows: [RateWindow(id: "z2", title: "5-hour Tokens", usedPercent: 45, windowMinutes: 300)],
            status: .ok,
            accountKey: "custom:\(zai2Config.id.uuidString)",
            accountLabel: zai2Config.displayName,
            accountSourceKind: .customKeychain
        )

        let agyActiveOAuth = ProviderQuotaSnapshot(
            providerID: .antigravity,
            accountEmail: "primary@example.com",
            planName: "Google AI Pro",
            source: "oauth",
            rateWindows: [
                RateWindow(id: "3p-5h", title: "Claude/GPT 5-hour", usedPercent: 0, windowMinutes: 300),
                RateWindow(id: "3p-w", title: "Claude/GPT weekly", usedPercent: 0, windowMinutes: 10080)
            ],
            status: .partial("Gemini pool unavailable"),
            accountKey: "primary@example.com",
            accountLabel: "Primary",
            accountSourceKind: .primary,
            isActiveAccount: true
        )
        let agySecondOAuth = ProviderQuotaSnapshot(
            providerID: .antigravity,
            accountEmail: "secondary@example.com",
            planName: "Free",
            source: "oauth",
            rateWindows: [
                RateWindow(id: "3p-5h-2", title: "Claude/GPT 5-hour", usedPercent: 30, windowMinutes: 300)
            ],
            status: .partial("Gemini pool unavailable"),
            accountKey: "secondary@example.com",
            accountLabel: "Secondary",
            accountSourceKind: .primary,
            isActiveAccount: false
        )
        let agyCLIUnidentified = ProviderQuotaSnapshot(
            providerID: .antigravity,
            source: "agy-cli",
            rateWindows: [
                RateWindow(id: "gemini-5h", title: "Gemini 5-hour", usedPercent: 12, windowMinutes: 300),
                RateWindow(id: "gemini-w", title: "Gemini Weekly", usedPercent: 8, windowMinutes: 10080),
                RateWindow(id: "3p-5h", title: "Claude/GPT 5-hour", usedPercent: 0, windowMinutes: 300),
                RateWindow(id: "3p-w", title: "Claude/GPT weekly", usedPercent: 0, windowMinutes: 10080)
            ],
            status: .ok
        )

        let merged = SnapshotMerger.merge([
            [claudeWork, claudePersonal, zai1, zai2, agySecondOAuth, agyActiveOAuth],
            [agyCLIUnidentified]
        ])

        XCTAssertEqual(merged.filter { $0.providerID == .claude }.count, 2)
        XCTAssertEqual(merged.filter { $0.providerID == .zai }.count, 2)
        let agyMerged = merged.filter { $0.providerID == .antigravity }
        XCTAssertEqual(agyMerged.count, 2)

        let agyActiveResult = try XCTUnwrap(agyMerged.first { $0.accountEmail == "primary@example.com" })
        XCTAssertEqual(agyActiveResult.source, "agy-cli")
        XCTAssertEqual(agyActiveResult.rateWindows.count, 4)
        XCTAssertEqual(agyActiveResult.status, .ok)
        XCTAssertEqual(agyActiveResult.accountLabel, "Primary")

        let agySecondaryResult = try XCTUnwrap(agyMerged.first { $0.accountEmail == "secondary@example.com" })
        XCTAssertEqual(agySecondaryResult.source, "oauth")
        XCTAssertEqual(agySecondaryResult.rateWindows.count, 1)

        let groups = SnapshotMerger.groupByProvider(merged)
        XCTAssertEqual(groups.map(\.providerID), [.antigravity, .claude, .zai])

        let claudeGroup = try XCTUnwrap(groups.first { $0.providerID == .claude })
        XCTAssertTrue(claudeGroup.hasMultipleAccounts)
        XCTAssertEqual(claudeGroup.selectedSnapshot(preferredAccountKey: nil).accountLabel, "Personal")
        XCTAssertEqual(
            claudeGroup.selectedSnapshot(preferredAccountKey: claudeWork.snapshotKey).accountLabel,
            "Work"
        )
    }

    func testClaudeOAuthUsageParserBuildsRateWindows() throws {
        let profile = ManagedAccountProfile(
            label: "Work Claude",
            kind: .claudeConfigDir,
            configDirectoryPath: "/tmp/claude-work",
            hasKeychainCredential: true
        )

        let json = """
        {
          "five_hour": { "utilization": 18.5, "resets_at": "2026-12-03T18:00:00Z" },
          "seven_day": { "utilization": 42.0, "resets_at": "2026-12-09T00:00:00Z" },
          "seven_day_sonnet": { "utilization": 12.0, "resets_at": "2026-12-09T00:00:00Z" }
        }
        """

        let snapshot = try ClaudeOAuthUsageParser.parse(data: Data(json.utf8), profile: profile)
        XCTAssertEqual(snapshot.providerID, .claude)
        XCTAssertEqual(snapshot.accountKey, profile.accountKey)
        XCTAssertEqual(snapshot.accountLabel, "Work Claude")
        XCTAssertEqual(snapshot.accountSourceKind, .managedCLIProfile)
        XCTAssertEqual(snapshot.rateWindows.count, 3)
        XCTAssertEqual(snapshot.primaryShortTermWindow?.title, "5-hour")
        XCTAssertEqual(snapshot.primaryShortTermWindow?.remainingPercent ?? -1, 81.5, accuracy: 0.01)
        XCTAssertEqual(snapshot.primaryLongTermWindow?.title, "Weekly")
        XCTAssertEqual(snapshot.primaryLongTermWindow?.remainingPercent ?? -1, 58.0, accuracy: 0.01)
    }

    func testAccountSwitchServiceQuotingPermissionsAndShellHook() throws {
        XCTAssertEqual(AccountSwitchService.shellSingleQuote("/tmp/my path"), "'/tmp/my path'")
        XCTAssertEqual(AccountSwitchService.shellSingleQuote("/tmp/it's"), "'/tmp/it'\\''s'")

        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("aistatsbar-switch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let service = AccountSwitchService(baseDirectoryURL: tempBase)
        let profileID = UUID()
        let dirPath = try service.createProfileDirectory(for: .claudeConfigDir, label: "Work's Profile", id: profileID)
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: dirPath, isDirectory: &isDir))
        XCTAssertTrue(isDir.boolValue)

        let dirAttrs = try FileManager.default.attributesOfItem(atPath: dirPath)
        let dirPerms = dirAttrs[.posixPermissions] as? Int
        XCTAssertEqual(dirPerms, 0o700)

        let profile = ManagedAccountProfile(
            id: profileID,
            label: "Work's Profile",
            kind: .claudeConfigDir,
            configDirectoryPath: dirPath
        )

        let hookURL = try service.writeActiveShellProfile(activeProfilesByProvider: [.claude: profile])
        let hookContent = try String(contentsOf: hookURL, encoding: .utf8)
        XCTAssertTrue(hookContent.contains("export CLAUDE_CONFIG_DIR='"))
        XCTAssertTrue(hookContent.contains("unset CODEX_HOME"))

        let hookAttrs = try FileManager.default.attributesOfItem(atPath: hookURL.path)
        let hookPerms = hookAttrs[.posixPermissions] as? Int
        XCTAssertEqual(hookPerms, 0o600)

        _ = try service.writeActiveShellProfile(activeProfilesByProvider: [:])
        let clearedContent = try String(contentsOf: hookURL, encoding: .utf8)
        XCTAssertTrue(clearedContent.contains("unset CLAUDE_CONFIG_DIR"))
        XCTAssertTrue(clearedContent.contains("unset CODEX_HOME"))
        XCTAssertFalse(clearedContent.contains("sk-ant"))
    }

    func testMenuBarPresentationResolverWithMultiAccountSelection() {
        let claudePersonal = ProviderQuotaSnapshot(
            providerID: .claude,
            source: "web",
            rateWindows: [
                RateWindow(id: "p-5h", title: "5-hour", usedPercent: 10, windowMinutes: 300),
                RateWindow(id: "p-w", title: "Weekly", usedPercent: 20, windowMinutes: 10080)
            ],
            status: .ok,
            accountKey: "personal",
            accountLabel: "Personal",
            isActiveAccount: true
        )
        let claudeWork = ProviderQuotaSnapshot(
            providerID: .claude,
            source: "oauth",
            rateWindows: [
                RateWindow(id: "w-5h", title: "5-hour", usedPercent: 70, windowMinutes: 300),
                RateWindow(id: "w-w", title: "Weekly", usedPercent: 50, windowMinutes: 10080)
            ],
            status: .ok,
            accountKey: "work",
            accountLabel: "Work",
            isActiveAccount: false
        )
        let codexHealthy = ProviderQuotaSnapshot(
            providerID: .codex,
            source: "oauth",
            rateWindows: [
                RateWindow(id: "c-5h", title: "Session", usedPercent: 15, windowMinutes: 300),
                RateWindow(id: "c-w", title: "Weekly", usedPercent: 10, windowMinutes: 10080)
            ],
            status: .ok
        )

        let lastClickedDefault = MenuBarPresentationResolver.resolve(
            snapshots: [claudePersonal, claudeWork, codexHealthy],
            sourceMode: .lastClicked,
            lastSelectedProviderID: .claude,
            pinnedProviderID: .codex,
            percentStyle: .dual5hWeekly
        )
        XCTAssertEqual(lastClickedDefault.accountLabel, "Personal")
        XCTAssertEqual(lastClickedDefault.labelText, "90%/80%")

        let lastClickedWork = MenuBarPresentationResolver.resolve(
            snapshots: [claudePersonal, claudeWork, codexHealthy],
            sourceMode: .lastClicked,
            lastSelectedProviderID: .claude,
            pinnedProviderID: .codex,
            percentStyle: .dual5hWeekly,
            selectedAccountKeysByProvider: [.claude: claudeWork.snapshotKey]
        )
        XCTAssertEqual(lastClickedWork.accountLabel, "Work")
        XCTAssertEqual(lastClickedWork.labelText, "30%/50%")

        let pinnedWork = MenuBarPresentationResolver.resolve(
            snapshots: [claudePersonal, claudeWork, codexHealthy],
            sourceMode: .pinnedProvider,
            lastSelectedProviderID: .codex,
            pinnedProviderID: .claude,
            percentStyle: .singleLowest,
            selectedAccountKeysByProvider: [.claude: claudeWork.snapshotKey]
        )
        XCTAssertEqual(pinnedWork.accountLabel, "Work")
        XCTAssertEqual(pinnedWork.labelText, "30%")

        let aggregatePersonal = MenuBarPresentationResolver.resolve(
            snapshots: [claudePersonal, claudeWork, codexHealthy],
            sourceMode: .lowestAcrossAll,
            lastSelectedProviderID: .claude,
            pinnedProviderID: .claude,
            percentStyle: .dual5hWeekly,
            selectedAccountKeysByProvider: [.claude: claudePersonal.snapshotKey]
        )
        // With Personal selected (90%/80%) and Codex (85%/90%), lowest short=85%, long=80%.
        XCTAssertEqual(aggregatePersonal.labelText, "85%/80%")

        let aggregateWork = MenuBarPresentationResolver.resolve(
            snapshots: [claudePersonal, claudeWork, codexHealthy],
            sourceMode: .lowestAcrossAll,
            lastSelectedProviderID: .claude,
            pinnedProviderID: .claude,
            percentStyle: .dual5hWeekly,
            selectedAccountKeysByProvider: [.claude: claudeWork.snapshotKey]
        )
        // Switching Claude pill to Work (30%/50%) immediately updates lowestAcrossAll.
        XCTAssertEqual(aggregateWork.labelText, "30%/50%")
    }

    func testAccountSwitchServiceShellHookInstallIdempotencyAndUninstall() throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("aistatsbar-hook-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }
        try FileManager.default.createDirectory(at: tempBase, withIntermediateDirectories: true)

        let service = AccountSwitchService(baseDirectoryURL: tempBase.appendingPathComponent("app-support"))
        let zshrcURL = tempBase.appendingPathComponent(".zshrc")
        let originalRC = "export PATH=\"/usr/local/bin:$PATH\"\n"
        try originalRC.write(to: zshrcURL, atomically: true, encoding: .utf8)

        XCTAssertFalse(service.isShellHookInstalled(in: zshrcURL))

        try service.installShellHook(in: zshrcURL)
        XCTAssertTrue(service.isShellHookInstalled(in: zshrcURL))
        XCTAssertTrue(FileManager.default.fileExists(atPath: service.activeShellProfileURL.path))

        let installedContent = try String(contentsOf: zshrcURL, encoding: .utf8)
        XCTAssertTrue(installedContent.contains(AccountSwitchService.shellHookStartMarker))
        XCTAssertTrue(installedContent.contains("active-profile.sh"))

        // Second install must be a no-op (no duplicate blocks).
        try service.installShellHook(in: zshrcURL)
        let afterSecondInstall = try String(contentsOf: zshrcURL, encoding: .utf8)
        let markerCount = afterSecondInstall.components(separatedBy: AccountSwitchService.shellHookStartMarker).count - 1
        XCTAssertEqual(markerCount, 1)

        try service.uninstallShellHook(in: zshrcURL)
        XCTAssertFalse(service.isShellHookInstalled(in: zshrcURL))
        let uninstalledContent = try String(contentsOf: zshrcURL, encoding: .utf8)
        XCTAssertEqual(uninstalledContent, originalRC)
    }

    func testInspectProfileDirectoryDetectsConfirmedSignInAndClaudeEmailSafely() throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("aistatsbar-inspect-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let service = AccountSwitchService(baseDirectoryURL: tempBase)
        let claudeDir = tempBase.appendingPathComponent("claude-prof", isDirectory: true)
        let codexDir = tempBase.appendingPathComponent("codex-prof", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)

        // Initial onboarding .claude.json without oauthAccount must not trigger early completion.
        try "{}".write(to: claudeDir.appendingPathComponent(".claude.json"), atomically: true, encoding: .utf8)
        let preAuthStatus = service.inspectProfileDirectory(claudeDir.path, kind: .claudeConfigDir)
        XCTAssertTrue(preAuthStatus.exists)
        XCTAssertTrue(preAuthStatus.hasAuthArtifacts)
        XCTAssertFalse(preAuthStatus.hasConfirmedSignIn)
        XCTAssertNil(preAuthStatus.detectedAccountEmail)

        // Populated oauthAccount email confirms Claude sign-in.
        let metadataJSON = """
        {
          "oauthAccount": {
            "emailAddress": "work@company.com"
          }
        }
        """
        try metadataJSON.write(to: claudeDir.appendingPathComponent(".claude.json"), atomically: true, encoding: .utf8)
        let emailAuthStatus = service.inspectProfileDirectory(claudeDir.path, kind: .claudeConfigDir)
        XCTAssertTrue(emailAuthStatus.hasConfirmedSignIn)
        XCTAssertEqual(emailAuthStatus.detectedAccountEmail, "work@company.com")

        // Presence of .credentials.json also confirms sign-in without reading its contents.
        try "{}".write(to: claudeDir.appendingPathComponent(".claude.json"), atomically: true, encoding: .utf8)
        try "secret".write(to: claudeDir.appendingPathComponent(".credentials.json"), atomically: true, encoding: .utf8)
        let credsStatus = service.inspectProfileDirectory(claudeDir.path, kind: .claudeConfigDir)
        XCTAssertTrue(credsStatus.hasConfirmedSignIn)

        // Codex config.toml alone is not confirmed sign-in; auth.json confirms it.
        try "model = \"gpt-5\"".write(to: codexDir.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)
        let codexPreAuth = service.inspectProfileDirectory(codexDir.path, kind: .codexHome)
        XCTAssertTrue(codexPreAuth.exists)
        XCTAssertTrue(codexPreAuth.hasAuthArtifacts)
        XCTAssertFalse(codexPreAuth.hasConfirmedSignIn)

        try "{}".write(to: codexDir.appendingPathComponent("auth.json"), atomically: true, encoding: .utf8)
        let codexSignedIn = service.inspectProfileDirectory(codexDir.path, kind: .codexHome)
        XCTAssertTrue(codexSignedIn.hasConfirmedSignIn)
    }

    func testAccountLabelSuggestionAndHTTPSURLExtraction() {
        XCTAssertEqual(AccountSwitchService.suggestNextAccountLabel(existingLabels: []), "Account 2")
        XCTAssertEqual(AccountSwitchService.suggestNextAccountLabel(existingLabels: ["Work"]), "Account 2")
        XCTAssertEqual(
            AccountSwitchService.suggestNextAccountLabel(existingLabels: ["Personal", "Account 2"]),
            "Account 3"
        )

        let ansiOutput = "\u{001B}[32mVisit:\u{001B}[0m (https://auth.openai.com/oauth/authorize?client_id=abc&state=123)."
        let extracted = AccountSignInService.extractFirstHTTPSURL(from: ansiOutput)
        XCTAssertEqual(extracted?.absoluteString, "https://auth.openai.com/oauth/authorize?client_id=abc&state=123")

        XCTAssertNil(AccountSignInService.extractFirstHTTPSURL(from: "Open http://localhost:8080/login"))
    }

    func testManagedAccountProfileAdapterQueriesClaudeCLIAndFallsBack() async throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("aistatsbar-claude-cli-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let switchService = AccountSwitchService(baseDirectoryURL: tempBase)
        let profileID = UUID()
        let dirPath = try switchService.createProfileDirectory(for: .claudeConfigDir, label: "Work", id: profileID)
        try #"{"oauthAccount":{"emailAddress":"claude.work@company.com"}}"#.write(
            to: URL(fileURLWithPath: dirPath).appendingPathComponent(".claude.json"),
            atomically: true,
            encoding: .utf8
        )
        try "{}".write(
            to: URL(fileURLWithPath: dirPath).appendingPathComponent(".credentials.json"),
            atomically: true,
            encoding: .utf8
        )

        let profile = ManagedAccountProfile(
            id: profileID,
            label: "Work",
            kind: .claudeConfigDir,
            configDirectoryPath: dirPath,
            hasKeychainCredential: false
        )

        let cliPayload = #"{"result":"Current session: 22% used · resets 8:40pm\nCurrent week (all models): 45% used"}"#

        let successRunner = MockManagedProfileProcessRunner {
            ProcessOutput(stdout: Data(cliPayload.utf8), stderr: Data(), exitCode: 0)
        }
        let adapter = ManagedAccountProfileAdapter(
            profilesProvider: { [profile] },
            activeCLIDefaultsProvider: { [.claude: profileID] },
            secretStore: InMemorySecretStore(),
            runner: successRunner,
            claudeExecutablePathProvider: { "/opt/homebrew/bin/claude" },
            switchService: switchService
        )

        let snapshots = try await adapter.fetchSnapshots()
        XCTAssertEqual(snapshots.count, 1)
        let snap = try XCTUnwrap(snapshots.first)
        XCTAssertEqual(snap.status, .ok)
        XCTAssertEqual(snap.rateWindows.count, 2)
        XCTAssertEqual(snap.accountKey, profile.accountKey)
        XCTAssertEqual(snap.accountLabel, "Work")
        XCTAssertEqual(snap.accountEmail, "claude.work@company.com")
        XCTAssertTrue(snap.isActiveAccount)

        let calls = successRunner.recordedCalls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].executablePath, "/opt/homebrew/bin/claude")
        XCTAssertEqual(calls[0].arguments.prefix(2), ["-p", "/usage"])
        XCTAssertTrue(calls[0].arguments.contains("--no-session-persistence"))
        XCTAssertEqual(calls[0].environment?["CLAUDE_CONFIG_DIR"], profile.normalizedDirectoryPath)

        let failingRunner = MockManagedProfileProcessRunner {
            throw ProcessRunnerError.nonZeroExit(command: "claude", exitCode: 1, stderr: "CLI error")
        }
        let fallbackAdapter = ManagedAccountProfileAdapter(
            profilesProvider: { [profile] },
            activeCLIDefaultsProvider: { [.claude: profileID] },
            secretStore: InMemorySecretStore(),
            runner: failingRunner,
            claudeExecutablePathProvider: { "/opt/homebrew/bin/claude" },
            switchService: switchService
        )

        let fallbackSnapshots = try await fallbackAdapter.fetchSnapshots()
        XCTAssertEqual(fallbackSnapshots.count, 1)
        XCTAssertEqual(fallbackSnapshots[0].status, .partial("Signed in · Ready for Easy Switch"))
    }

    func testCustomProviderPresetConsoleURLsAndShortNames() {
        for preset in CustomProviderPreset.allCases {
            XCTAssertFalse(preset.shortDisplayName.isEmpty)
            if preset == .custom {
                XCTAssertNil(preset.apiKeyConsoleURL)
            } else {
                XCTAssertEqual(preset.apiKeyConsoleURL?.scheme, "https")
                XCTAssertFalse(preset.apiKeyConsoleURL?.host?.isEmpty ?? true)
            }
        }
    }

    func testSnapshotApplyingAccountTagsExactEmailAndSinglePrimaryFallback() {
        let agySingle = ProviderQuotaSnapshot(
            providerID: .antigravity,
            accountEmail: "personal@example.com",
            planName: "Pro",
            source: "agy-cli",
            rateWindows: [RateWindow(id: "g-5h", title: "5-hour", usedPercent: 10, windowMinutes: 300)],
            status: .ok,
            accountKey: "personal@example.com",
            accountSourceKind: .primary,
            isActiveAccount: true
        )
        let claudePersonal = ProviderQuotaSnapshot(
            providerID: .claude,
            accountEmail: "personal@example.com",
            source: "oauth",
            status: .ok,
            accountKey: "personal@example.com",
            accountSourceKind: .primary,
            isActiveAccount: true
        )
        let claudeWork = ProviderQuotaSnapshot(
            providerID: .claude,
            accountEmail: "work@company.com",
            source: "oauth",
            status: .ok,
            accountKey: "profile:11111111-1111-1111-1111-111111111111",
            accountLabel: "Initial Work",
            accountSourceKind: .managedCLIProfile,
            isActiveAccount: false
        )

        let tags: [String: String] = [
            // Single-account primary fallback (unkeyed -> email-keyed primary)
            "antigravity": "Main Google",
            // Exact email-based tag override for Claude primary
            "claude#personal@example.com": "Personal",
            // Exact profile snapshotKey override
            "claude#profile:11111111-1111-1111-1111-111111111111": "Work",
            // Bare multi-account key MUST NOT bleed when provider has >1 accounts
            "claude": "ShouldNotBleed"
        ]

        let tagged = ProviderQuotaSnapshot.applyingAccountTags(
            [agySingle, claudePersonal, claudeWork],
            tagsBySnapshotKey: tags
        )

        XCTAssertEqual(tagged[0].accountLabel, "Main Google")
        XCTAssertEqual(tagged[0].compactAccountLabel, "Main Google")
        XCTAssertEqual(tagged[0].accountEmail, "personal@example.com")
        XCTAssertEqual(tagged[0].planName, "Pro")

        XCTAssertEqual(tagged[1].accountLabel, "Personal")
        XCTAssertEqual(tagged[2].accountLabel, "Work")

        // Verify bare primary fallback does NOT bleed onto keyed accounts when >1 accounts share a provider
        let multiTagged = ProviderQuotaSnapshot.applyingAccountTags(
            [claudePersonal, claudeWork],
            tagsBySnapshotKey: ["claude": "ShouldNotBleed"]
        )
        XCTAssertNil(multiTagged[0].accountLabel)
        XCTAssertEqual(multiTagged[1].accountLabel, "Initial Work")

        // Verify an unkeyed primary snapshot (`snapshotKey == "claude"`) keeps its own exact tag when a second profile is added
        let claudeUnkeyedPrimary = ProviderQuotaSnapshot(
            providerID: .claude,
            source: "cli",
            status: .ok,
            accountSourceKind: .primary
        )
        let unkeyedWithProfile = ProviderQuotaSnapshot.applyingAccountTags(
            [claudeUnkeyedPrimary, claudeWork],
            tagsBySnapshotKey: ["claude": "Main"]
        )
        XCTAssertEqual(unkeyedWithProfile[0].accountLabel, "Main")
        XCTAssertEqual(unkeyedWithProfile[1].accountLabel, "Initial Work")

        // Direct withAccountLabel preservation
        let cleared = tagged[0].withAccountLabel(nil)
        XCTAssertNil(cleared.accountLabel)
        XCTAssertEqual(cleared.accountEmail, "personal@example.com")
        XCTAssertEqual(cleared.rateWindows.count, 1)
    }

    func testApplyingAccountTagsTitlesCustomAccountsByUserTag() {
        // Two Z.AI API-key accounts whose config names are generated placeholders.
        // The user's real account names live in account tags, and every surface where
        // one account stands in for its provider (filter tabs, pin picker, detail
        // headers) reads `displayName`, so the tag must become the display name.
        let zaiLite = ProviderQuotaSnapshot(
            providerID: .zai,
            displayName: "Z.AI (GLM Coding Plan)",
            planName: "Lite",
            source: "api key",
            rateWindows: [RateWindow(id: "z-lite-5h", title: "5-hour Tokens", usedPercent: 0, windowMinutes: 300)],
            status: .ok,
            accountKey: "custom:11111111-1111-4111-8111-111111111111",
            accountLabel: "Z.AI (GLM Coding Plan)",
            accountSourceKind: .customKeychain
        )
        let zaiPro = ProviderQuotaSnapshot(
            providerID: .zai,
            displayName: "Z.AI (Account 2)",
            planName: "Pro",
            source: "api key",
            rateWindows: [RateWindow(id: "z-pro-5h", title: "5-hour Tokens", usedPercent: 4, windowMinutes: 300)],
            status: .ok,
            accountKey: "custom:22222222-2222-4222-8222-222222222222",
            accountLabel: "Z.AI (Account 2)",
            accountSourceKind: .customKeychain
        )

        let tagged = ProviderQuotaSnapshot.applyingAccountTags(
            [zaiLite, zaiPro],
            tagsBySnapshotKey: [
                "zai#custom:11111111-1111-4111-8111-111111111111": "Z.AI Lite",
                "zai#custom:22222222-2222-4222-8222-222222222222": "Z.AI Pro"
            ]
        )

        XCTAssertEqual(tagged[0].displayName, "Z.AI Lite")
        XCTAssertEqual(tagged[0].accountLabel, "Z.AI Lite")
        XCTAssertEqual(tagged[1].displayName, "Z.AI Pro")
        XCTAssertEqual(tagged[1].accountLabel, "Z.AI Pro")
        XCTAssertEqual(tagged[1].planName, "Pro")
        XCTAssertEqual(tagged[1].accountKey, "custom:22222222-2222-4222-8222-222222222222")

        // Without a tag the config name stays a sensible stand-in title.
        let untagged = ProviderQuotaSnapshot.applyingAccountTags(
            [zaiLite, zaiPro],
            tagsBySnapshotKey: [:]
        )
        XCTAssertEqual(untagged[0].displayName, "Z.AI (GLM Coding Plan)")
        XCTAssertEqual(untagged[1].displayName, "Z.AI (Account 2)")

        // Built-in and CLI-profile accounts keep their provider display name even
        // when tagged, so their filter tabs never change.
        let claudeWork = ProviderQuotaSnapshot(
            providerID: .claude,
            displayName: "Claude",
            source: "oauth",
            status: .ok,
            accountKey: "profile:11111111-1111-1111-1111-111111111111",
            accountLabel: "Initial Work",
            accountSourceKind: .managedCLIProfile
        )
        let claudeTagged = ProviderQuotaSnapshot.applyingAccountTags(
            [claudeWork],
            tagsBySnapshotKey: ["claude#profile:11111111-1111-1111-1111-111111111111": "Work"]
        )
        XCTAssertEqual(claudeTagged[0].accountLabel, "Work")
        XCTAssertEqual(claudeTagged[0].displayName, "Claude")
    }

    func testDisplayedGroupRetainsSelectedAccountWhileItsFetchFails() {
        // Two Z.AI API-key accounts with the Pro one selected. While the Pro fetch
        // fails temporarily, the selected account must stay visible (marked errored)
        // instead of silently handing the provider's card and tab over to Lite.
        let zaiLite = ProviderQuotaSnapshot(
            providerID: .zai,
            displayName: "Z.AI Lite",
            planName: "Lite",
            source: "api key",
            rateWindows: [RateWindow(id: "z-lite-5h", title: "5-hour Tokens", usedPercent: 0, windowMinutes: 300)],
            status: .ok,
            accountKey: "custom:11111111-1111-4111-8111-111111111111",
            accountLabel: "Z.AI Lite",
            accountSourceKind: .customKeychain
        )
        let zaiProErrored = ProviderQuotaSnapshot(
            providerID: .zai,
            displayName: "Z.AI Pro",
            planName: "Pro",
            source: "api key",
            status: .error("HTTP 429"),
            accountKey: "custom:22222222-2222-4222-8222-222222222222",
            accountLabel: "Z.AI Pro",
            accountSourceKind: .customKeychain
        )
        let selectedKey = "zai#custom:22222222-2222-4222-8222-222222222222"
        let group = ProviderAccountGroup(providerID: .zai, accounts: [zaiLite, zaiProErrored])

        let shown = group.displayedGroup(hidingErrors: true, preferredAccountKey: selectedKey)
        XCTAssertEqual(shown.accounts.count, 2)
        let representative = shown.selectedSnapshot(preferredAccountKey: selectedKey)
        XCTAssertEqual(representative.accountKey, "custom:22222222-2222-4222-8222-222222222222")
        XCTAssertTrue(representative.status.isError)

        // Without a stored selection the errored account stays hidden, as before.
        let unselected = group.displayedGroup(hidingErrors: true, preferredAccountKey: nil)
        XCTAssertEqual(unselected.accounts.count, 1)
        XCTAssertEqual(unselected.accounts[0].accountKey, "custom:11111111-1111-4111-8111-111111111111")

        // A provider whose accounts are all errored stays fully hidden.
        let liteErrored = ProviderQuotaSnapshot(
            providerID: .zai,
            displayName: "Z.AI Lite",
            source: "api key",
            status: .error("HTTP 500"),
            accountKey: "custom:11111111-1111-4111-8111-111111111111",
            accountLabel: "Z.AI Lite",
            accountSourceKind: .customKeychain
        )
        let allErrored = ProviderAccountGroup(providerID: .zai, accounts: [liteErrored, zaiProErrored])
        XCTAssertTrue(allErrored.displayedGroup(hidingErrors: true, preferredAccountKey: selectedKey).accounts.isEmpty)

        // Raw account keys ("custom:<uuid>") select the same account as full snapshot keys.
        let rawKeyShown = group.displayedGroup(hidingErrors: true, preferredAccountKey: "custom:22222222-2222-4222-8222-222222222222")
        XCTAssertEqual(rawKeyShown.accounts.count, 2)
        XCTAssertEqual(
            rawKeyShown.selectedSnapshot(preferredAccountKey: "custom:22222222-2222-4222-8222-222222222222").accountKey,
            "custom:22222222-2222-4222-8222-222222222222"
        )

        // With hiding disabled every account stays visible.
        XCTAssertEqual(group.displayedGroup(hidingErrors: false, preferredAccountKey: nil).accounts.count, 2)
    }

    func testManagedAccountProfileWithLabelPreservesFields() {
        let created = Date(timeIntervalSince1970: 1_700_000_000)
        let id = UUID()
        let original = ManagedAccountProfile(
            id: id,
            providerID: .claude,
            label: "Account 2",
            kind: .claudeConfigDir,
            configDirectoryPath: "/tmp/claude-2",
            accountEmail: "dev@example.com",
            hasKeychainCredential: true,
            createdAt: created
        )

        let renamed = original.withLabel("Work")
        XCTAssertEqual(renamed.label, "Work")
        XCTAssertEqual(renamed.id, id)
        XCTAssertEqual(renamed.providerID, .claude)
        XCTAssertEqual(renamed.kind, .claudeConfigDir)
        XCTAssertEqual(renamed.configDirectoryPath, "/tmp/claude-2")
        XCTAssertEqual(renamed.accountEmail, "dev@example.com")
        XCTAssertTrue(renamed.hasKeychainCredential)
        XCTAssertEqual(renamed.createdAt, created)
    }

    func testCreateTemporaryTerminalCommandFilePermissionsQuotingAndPruning() throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("aistatsbar-cmd-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let service = AccountSwitchService(baseDirectoryURL: tempBase)
        let tmpDir = tempBase.appendingPathComponent("tmp", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        // Seed stale and fresh .command files in tmp/
        let staleURL = tmpDir.appendingPathComponent("signin-stale.command")
        let freshURL = tmpDir.appendingPathComponent("signin-fresh.command")
        try "echo stale".write(to: staleURL, atomically: true, encoding: .utf8)
        try "echo fresh".write(to: freshURL, atomically: true, encoding: .utf8)
        let twoHoursAgo = Date().addingTimeInterval(-7200)
        try FileManager.default.setAttributes([.modificationDate: twoHoursAgo], ofItemAtPath: staleURL.path)

        let scriptURL = try service.createTemporaryTerminalCommandFile(
            command: "CODEX_HOME='/tmp/work' codex login",
            title: "Sign in to 'Codex' ($WORK)",
            fallbackPATH: "/opt/homebrew/bin:/usr/local/bin"
        )

        XCTAssertEqual(scriptURL.deletingLastPathComponent().standardizedFileURL.path, tmpDir.standardizedFileURL.path)
        XCTAssertEqual(scriptURL.pathExtension, "command")
        XCTAssertTrue(FileManager.default.fileExists(atPath: scriptURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: freshURL.path))

        let attrs = try FileManager.default.attributesOfItem(atPath: scriptURL.path)
        XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o700)

        let content = try String(contentsOf: scriptURL, encoding: .utf8)
        XCTAssertTrue(content.hasPrefix("#!/bin/zsh -l\n"))
        XCTAssertTrue(content.contains("trap 'rm -f \"$0\"' EXIT"))
        XCTAssertTrue(content.contains("export PATH=\"$PATH:\"'/opt/homebrew/bin:/usr/local/bin'"))
        XCTAssertTrue(content.contains("'Sign in to '\\''Codex'\\'' ($WORK)'"))
        XCTAssertTrue(content.contains("CODEX_HOME='/tmp/work' codex login"))
        XCTAssertTrue(content.contains("exit_code=$?"))
    }

    func testDefaultPlaceholderLabelAndEmailFallback() async throws {
        XCTAssertTrue(AccountSwitchService.isDefaultPlaceholderLabel("Account"))
        XCTAssertTrue(AccountSwitchService.isDefaultPlaceholderLabel("Account 2"))
        XCTAssertTrue(AccountSwitchService.isDefaultPlaceholderLabel("Account2"))
        XCTAssertTrue(AccountSwitchService.isDefaultPlaceholderLabel("  account 12  "))
        XCTAssertFalse(AccountSwitchService.isDefaultPlaceholderLabel("Work"))
        XCTAssertFalse(AccountSwitchService.isDefaultPlaceholderLabel("Personal"))
        XCTAssertFalse(AccountSwitchService.isDefaultPlaceholderLabel("Account Team"))
        XCTAssertFalse(AccountSwitchService.isDefaultPlaceholderLabel("user@example.com"))
        XCTAssertFalse(AccountSwitchService.isDefaultPlaceholderLabel("myaccount2"))

        let placeholderNoEmail = ManagedAccountProfile(
            label: "Account 2",
            kind: .claudeConfigDir,
            configDirectoryPath: "/tmp/claude-2",
            accountEmail: nil
        )
        XCTAssertEqual(placeholderNoEmail.resolvedDisplayLabel(), "Account 2")
        XCTAssertEqual(placeholderNoEmail.resolvedDisplayLabel(emailOverride: "second@company.com"), "second@company.com")

        let placeholderWithEmail = placeholderNoEmail.withAccountEmail("stored@company.com")
        XCTAssertEqual(placeholderWithEmail.resolvedDisplayLabel(), "stored@company.com")
        XCTAssertEqual(placeholderWithEmail.resolvedDisplayLabel(emailOverride: "override@company.com"), "override@company.com")

        let customLabelWithEmail = ManagedAccountProfile(
            label: "Work",
            kind: .claudeConfigDir,
            configDirectoryPath: "/tmp/claude-work",
            accountEmail: "work@company.com"
        )
        XCTAssertEqual(customLabelWithEmail.resolvedDisplayLabel(), "Work")
        XCTAssertEqual(customLabelWithEmail.resolvedDisplayLabel(emailOverride: "other@company.com"), "Work")

        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("aistatsbar-email-label-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let switchService = AccountSwitchService(baseDirectoryURL: tempBase)
        let profileID = UUID()
        let dirPath = try switchService.createProfileDirectory(for: .claudeConfigDir, label: "Account 2", id: profileID)
        try #"{"oauthAccount":{"emailAddress":"second@company.com"}}"#.write(
            to: URL(fileURLWithPath: dirPath).appendingPathComponent(".claude.json"),
            atomically: true,
            encoding: .utf8
        )
        try "{}".write(
            to: URL(fileURLWithPath: dirPath).appendingPathComponent(".credentials.json"),
            atomically: true,
            encoding: .utf8
        )

        let profile = ManagedAccountProfile(
            id: profileID,
            label: "Account 2",
            kind: .claudeConfigDir,
            configDirectoryPath: dirPath,
            accountEmail: nil,
            hasKeychainCredential: false
        )

        let cliPayload = #"{"result":"Current session: 15% used"}"#

        let runner = MockManagedProfileProcessRunner {
            ProcessOutput(stdout: Data(cliPayload.utf8), stderr: Data(), exitCode: 0)
        }
        let adapter = ManagedAccountProfileAdapter(
            profilesProvider: { [profile] },
            activeCLIDefaultsProvider: { [:] },
            secretStore: InMemorySecretStore(),
            runner: runner,
            claudeExecutablePathProvider: { "/mock/claude" },
            switchService: switchService
        )

        let snapshots = try await adapter.fetchSnapshots()
        XCTAssertEqual(snapshots.count, 1)
        XCTAssertEqual(snapshots[0].accountEmail, "second@company.com")
        XCTAssertEqual(snapshots[0].accountLabel, "second@company.com")
        XCTAssertEqual(snapshots[0].compactAccountLabel, "second@company.com")
    }

    func testTemporaryTerminalCommandFileWithWorkingDirectoryAndPrimaryCLICommands() throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("aistatsbar-wd-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let service = AccountSwitchService(baseDirectoryURL: tempBase)
        let workingDir = "/tmp/My Project's App"
        let subtitle = "Directory: \(workingDir)"
        let scriptURL = try service.createTemporaryTerminalCommandFile(
            command: "env -u CLAUDE_CONFIG_DIR claude",
            title: "AIStatsBar — Claude (System Default)",
            subtitle: subtitle,
            workingDirectory: workingDir,
            fallbackPATH: "/opt/homebrew/bin"
        )

        let attrs = try FileManager.default.attributesOfItem(atPath: scriptURL.path)
        XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o700)

        let content = try String(contentsOf: scriptURL, encoding: .utf8)
        let expectedCD = "cd '/tmp/My Project'\\''s App' || exit 1"
        XCTAssertTrue(content.contains(expectedCD))
        XCTAssertTrue(content.contains("'Directory: /tmp/My Project'\\''s App'"))
        XCTAssertFalse(content.contains("Complete sign-in in your browser"))

        let cdRange = try XCTUnwrap(content.range(of: expectedCD))
        let cmdRange = try XCTUnwrap(content.range(of: "env -u CLAUDE_CONFIG_DIR claude"))
        XCTAssertLessThan(cdRange.lowerBound, cmdRange.lowerBound)

        XCTAssertTrue(AccountSwitchService.supportsCLIEasySwitch(for: .claude))
        XCTAssertTrue(AccountSwitchService.supportsCLIEasySwitch(for: .codex))
        XCTAssertFalse(AccountSwitchService.supportsCLIEasySwitch(for: .antigravity))

        XCTAssertEqual(AccountSwitchService.primaryTerminalLaunchCommand(for: .claude), "env -u CLAUDE_CONFIG_DIR claude")
        XCTAssertEqual(AccountSwitchService.primaryTerminalLaunchCommand(for: .codex), "env -u CODEX_HOME codex")
        XCTAssertNil(AccountSwitchService.primaryTerminalLaunchCommand(for: .antigravity))

        XCTAssertEqual(AccountSwitchService.primaryShellResetCommand(for: .claude), "unset CLAUDE_CONFIG_DIR")
        XCTAssertEqual(AccountSwitchService.primaryShellResetCommand(for: .codex), "unset CODEX_HOME")
        XCTAssertNil(AccountSwitchService.primaryShellResetCommand(for: .antigravity))
    }
}
