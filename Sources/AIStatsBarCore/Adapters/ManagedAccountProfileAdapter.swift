import Foundation

/// Pure parser for Anthropic OAuth usage responses (`GET https://api.anthropic.com/api/oauth/usage`).
public enum ClaudeOAuthUsageParser {
    private struct OAuthUsageResponseDTO: Decodable {
        struct UsageWindowDTO: Decodable {
            let utilization: Double?
            let resetsAt: String?

            enum CodingKeys: String, CodingKey {
                case utilization
                case resetsAt = "resets_at"
            }
        }

        let fiveHour: UsageWindowDTO?
        let sevenDay: UsageWindowDTO?
        let sevenDayOpus: UsageWindowDTO?
        let sevenDaySonnet: UsageWindowDTO?

        enum CodingKeys: String, CodingKey {
            case fiveHour = "five_hour"
            case sevenDay = "seven_day"
            case sevenDayOpus = "seven_day_opus"
            case sevenDaySonnet = "seven_day_sonnet"
        }
    }

    public static func parse(
        data: Data,
        profile: ManagedAccountProfile,
        fallbackPlanName: String? = nil
    ) throws -> ProviderQuotaSnapshot {
        let dto: OAuthUsageResponseDTO
        do {
            dto = try JSONDecoder().decode(OAuthUsageResponseDTO.self, from: data)
        } catch {
            throw CustomProviderAdapterError.invalidResponse(error.localizedDescription)
        }

        var windows: [RateWindow] = []
        if let fiveHour = dto.fiveHour, let utilization = fiveHour.utilization {
            windows.append(
                RateWindow(
                    id: "\(profile.id.uuidString)-5h",
                    title: "5-hour",
                    usedPercent: utilization,
                    windowMinutes: 300,
                    resetsAt: QuotaFormatter.parseISO8601Date(fiveHour.resetsAt)
                )
            )
        }
        if let sevenDay = dto.sevenDay, let utilization = sevenDay.utilization {
            windows.append(
                RateWindow(
                    id: "\(profile.id.uuidString)-weekly",
                    title: "Weekly",
                    usedPercent: utilization,
                    windowMinutes: 10_080,
                    resetsAt: QuotaFormatter.parseISO8601Date(sevenDay.resetsAt)
                )
            )
        }
        if let opus = dto.sevenDayOpus, let utilization = opus.utilization {
            windows.append(
                RateWindow(
                    id: "\(profile.id.uuidString)-opus",
                    title: "Weekly Opus",
                    usedPercent: utilization,
                    windowMinutes: 10_080,
                    resetsAt: QuotaFormatter.parseISO8601Date(opus.resetsAt)
                )
            )
        }
        if let sonnet = dto.sevenDaySonnet, let utilization = sonnet.utilization {
            windows.append(
                RateWindow(
                    id: "\(profile.id.uuidString)-sonnet",
                    title: "Weekly Sonnet",
                    usedPercent: utilization,
                    windowMinutes: 10_080,
                    resetsAt: QuotaFormatter.parseISO8601Date(sonnet.resetsAt)
                )
            )
        }

        guard !windows.isEmpty else {
            throw CustomProviderAdapterError.invalidResponse("Claude OAuth usage payload omitted quota windows.")
        }

        let details = [
            QuotaDetailRow(id: "profile-dir", label: "Profile Dir", value: profile.normalizedDirectoryPath),
            QuotaDetailRow(id: "profile-env", label: "Env Var", value: profile.kind.environmentVariableName)
        ]

        let resolvedPlanName: String
        if let trimmedFallback = fallbackPlanName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedFallback.isEmpty {
            resolvedPlanName = trimmedFallback
        } else {
            resolvedPlanName = "OAuth"
        }

        return ProviderQuotaSnapshot(
            providerID: profile.providerID,
            displayName: profile.providerID.displayName,
            accountEmail: profile.accountEmail,
            planName: resolvedPlanName,
            source: "oauth",
            rateWindows: windows,
            details: details,
            updatedAt: Date(),
            status: .ok,
            accountKey: profile.accountKey,
            accountLabel: profile.resolvedDisplayLabel(),
            accountSourceKind: .managedCLIProfile,
            isActiveAccount: false
        )
    }
}

/// Fetches quota and readiness snapshots for standalone AIStatsBar-managed CLI profiles
/// (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`).
public struct ManagedAccountProfileAdapter: UsageProviderAdapter {
    public let adapterName = "Managed Account Profiles"

    private let profilesProvider: @Sendable () -> [ManagedAccountProfile]
    private let activeCLIDefaultsProvider: @Sendable () -> [ProviderID: UUID]
    private let secretStore: SecretStoring
    private let runner: any ProcessRunning & InteractiveProcessRunning
    private let session: URLSession
    private let claudeExecutablePathProvider: @Sendable () -> String?
    private let codexExecutablePathProvider: @Sendable () -> String?
    private let usageCache = CLIUsageCache()
    private let switchService: AccountSwitchService

    public init(
        profilesProvider: @escaping @Sendable () -> [ManagedAccountProfile],
        activeCLIDefaultsProvider: @escaping @Sendable () -> [ProviderID: UUID] = { [:] },
        secretStore: SecretStoring = KeychainStore(),
        runner: any ProcessRunning & InteractiveProcessRunning = ProcessRunner(),
        session: URLSession = AIStatsBarURLSession.shared,
        claudeExecutablePathProvider: @escaping @Sendable () -> String? = { ClaudeCLIUsageAdapter.resolveExecutablePath() },
        codexExecutablePathProvider: @escaping @Sendable () -> String? = { CodexCLIUsageAdapter.resolveExecutablePath() },
        switchService: AccountSwitchService = AccountSwitchService()
    ) {
        self.profilesProvider = profilesProvider
        self.activeCLIDefaultsProvider = activeCLIDefaultsProvider
        self.secretStore = secretStore
        self.runner = runner
        self.session = session
        self.claudeExecutablePathProvider = claudeExecutablePathProvider
        self.codexExecutablePathProvider = codexExecutablePathProvider
        self.switchService = switchService
    }

    /// Makes the next fetch query every profile's CLI even if a recent reading is cached.
    public func invalidateCache() {
        usageCache.markForRefetch()
    }

    public func fetchSnapshots() async throws -> [ProviderQuotaSnapshot] {
        let profiles = profilesProvider()
        guard !profiles.isEmpty else { return [] }
        let activeDefaults = activeCLIDefaultsProvider()

        return await withTaskGroup(of: ProviderQuotaSnapshot.self) { group in
            for profile in profiles {
                let isActiveDefault = (activeDefaults[profile.providerID] == profile.id)
                group.addTask {
                    await fetchSnapshot(for: profile, isActiveDefault: isActiveDefault)
                }
            }

            var collected: [ProviderQuotaSnapshot] = []
            for await snapshot in group {
                collected.append(snapshot)
            }
            return collected
        }
    }

    private func fetchSnapshot(
        for profile: ManagedAccountProfile,
        isActiveDefault: Bool
    ) async -> ProviderQuotaSnapshot {
        switch profile.kind {
        case .claudeConfigDir:
            return await fetchClaudeProfileSnapshot(profile, isActiveDefault: isActiveDefault)
        case .codexHome:
            return await fetchCodexProfileSnapshot(profile, isActiveDefault: isActiveDefault)
        }
    }

    private func fetchClaudeProfileSnapshot(
        _ profile: ManagedAccountProfile,
        isActiveDefault: Bool
    ) async -> ProviderQuotaSnapshot {
        let dirStatus = switchService.inspectProfileDirectory(profile.normalizedDirectoryPath, kind: .claudeConfigDir)
        let resolvedEmail = profile.accountEmail ?? dirStatus.detectedAccountEmail
        let effectiveProfile = profile.withAccountEmail(resolvedEmail)
        let detectedPlanName = resolveSafeDetectedPlanName(
            profileEmail: profile.accountEmail,
            dirEmail: dirStatus.detectedAccountEmail,
            dirPlanName: dirStatus.detectedPlanName
        )
        let profileDetails = [
            QuotaDetailRow(id: "profile-dir", label: "Profile Dir", value: effectiveProfile.normalizedDirectoryPath),
            QuotaDetailRow(id: "profile-env", label: "Env Var", value: effectiveProfile.kind.environmentVariableName)
        ]

        guard effectiveProfile.hasKeychainCredential else {
            let isSignedIn = dirStatus.hasConfirmedSignIn || dirStatus.hasAuthArtifacts
            if isSignedIn, let executablePath = claudeExecutablePathProvider() {
                let cacheKey = effectiveProfile.id.uuidString
                let now = Date()
                var usage = usageCache.freshSnapshot(
                    forKey: cacheKey,
                    maxAge: ClaudeCLIUsageAdapter.minimumFetchInterval,
                    now: now
                )
                if usage == nil {
                    if let windows = try? await ClaudeCLIUsageAdapter.fetchWindows(
                        executablePath: executablePath,
                        configDirectory: effectiveProfile.normalizedDirectoryPath,
                        runner: runner,
                        timeout: 30
                    ) {
                        let fetched = ProviderQuotaSnapshot(
                            providerID: .claude,
                            accountEmail: resolvedEmail,
                            source: "claude-cli",
                            rateWindows: windows,
                            updatedAt: now
                        )
                        usageCache.store(fetched, forKey: cacheKey, at: now)
                        usage = fetched
                    } else {
                        usage = usageCache.snapshot(forKey: cacheKey, maxAge: CLIUsageCache.staleLimit, now: now)
                    }
                }
                if let usage {
                    return tagSnapshot(
                        usage,
                        profile: effectiveProfile,
                        isActiveDefault: isActiveDefault,
                        extraDetails: profileDetails,
                        fallbackPlanName: detectedPlanName
                    )
                }
            }

            let signInValue = isSignedIn
                ? "Signed in"
                : (dirStatus.exists ? "Empty directory" : "Folder missing")
            let notice = isSignedIn
                ? "Signed in · Ready for Easy Switch"
                : "Not signed in yet — click Sign In."

            return ProviderQuotaSnapshot(
                providerID: effectiveProfile.providerID,
                displayName: effectiveProfile.providerID.displayName,
                accountEmail: resolvedEmail,
                planName: detectedPlanName ?? "CLI Profile",
                source: "profile",
                rateWindows: [],
                details: profileDetails + [
                    QuotaDetailRow(id: "profile-status", label: "Sign-In Status", value: signInValue)
                ],
                updatedAt: Date(),
                status: .partial(notice),
                accountKey: effectiveProfile.accountKey,
                accountLabel: effectiveProfile.resolvedDisplayLabel(),
                accountSourceKind: .managedCLIProfile,
                isActiveAccount: isActiveDefault
            )
        }

        do {
            guard let rawSecret = try secretStore.load(forKey: effectiveProfile.secretKey) else {
                throw CustomProviderAdapterError.missingCredential(effectiveProfile.label)
            }
            let secret = rawSecret.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !secret.isEmpty else {
                throw CustomProviderAdapterError.missingCredential(effectiveProfile.label)
            }

            if secret.lowercased().hasPrefix("sk-ant-api") {
                let config = CustomProviderConfig(
                    id: effectiveProfile.id,
                    preset: .anthropic,
                    providerIDRaw: ProviderID.claude.rawValue,
                    displayName: effectiveProfile.providerID.displayName,
                    authMethod: .apiKey,
                    endpointURL: CustomProviderPreset.anthropic.defaultEndpointURL,
                    authHeaderName: "x-api-key",
                    authPrefix: "",
                    additionalHeaders: CustomProviderPreset.anthropic.defaultAdditionalHeaders
                )
                let url = try CustomProviderAdapter.validateEndpointURL(config.endpointURL)
                var request = URLRequest(url: url)
                request.httpMethod = "GET"
                request.timeoutInterval = 15
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                request.setValue(secret, forHTTPHeaderField: "x-api-key")
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

                let (data, response) = try await session.data(for: request)
                guard let httpResponse = response as? HTTPURLResponse else {
                    throw CustomProviderAdapterError.invalidResponse("Non-HTTP response.")
                }
                guard (200..<300).contains(httpResponse.statusCode) else {
                    let body = String(data: data, encoding: .utf8) ?? ""
                    throw CustomProviderAdapterError.httpError(statusCode: httpResponse.statusCode, body: body)
                }

                let parsed = CustomProviderResponseParser.parseModelsRateHeaders(
                    response: httpResponse,
                    data: data,
                    config: config
                )
                return tagSnapshot(
                    parsed,
                    profile: effectiveProfile,
                    isActiveDefault: isActiveDefault,
                    extraDetails: profileDetails
                )
            } else {
                let url = try CustomProviderAdapter.validateEndpointURL("https://api.anthropic.com/api/oauth/usage")
                var request = URLRequest(url: url)
                request.httpMethod = "GET"
                request.timeoutInterval = 15
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
                request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")

                let (data, response) = try await session.data(for: request)
                guard let httpResponse = response as? HTTPURLResponse else {
                    throw CustomProviderAdapterError.invalidResponse("Non-HTTP response.")
                }
                guard (200..<300).contains(httpResponse.statusCode) else {
                    let body = String(data: data, encoding: .utf8) ?? ""
                    throw CustomProviderAdapterError.httpError(statusCode: httpResponse.statusCode, body: body)
                }

                let parsed = try ClaudeOAuthUsageParser.parse(
                    data: data,
                    profile: effectiveProfile,
                    fallbackPlanName: detectedPlanName
                )
                return tagSnapshot(
                    parsed,
                    profile: effectiveProfile,
                    isActiveDefault: isActiveDefault,
                    fallbackPlanName: detectedPlanName
                )
            }
        } catch {
            return ProviderQuotaSnapshot(
                providerID: effectiveProfile.providerID,
                displayName: effectiveProfile.providerID.displayName,
                accountEmail: resolvedEmail,
                source: "oauth",
                details: profileDetails,
                updatedAt: Date(),
                status: .error(error.localizedDescription),
                accountKey: effectiveProfile.accountKey,
                accountLabel: effectiveProfile.resolvedDisplayLabel(),
                accountSourceKind: .managedCLIProfile,
                isActiveAccount: isActiveDefault
            )
        }
    }

    private func fetchCodexProfileSnapshot(
        _ profile: ManagedAccountProfile,
        isActiveDefault: Bool
    ) async -> ProviderQuotaSnapshot {
        let dirPath = profile.normalizedDirectoryPath
        let dirStatus = switchService.inspectProfileDirectory(dirPath, kind: .codexHome)
        let authFilePath = URL(fileURLWithPath: dirPath).appendingPathComponent("auth.json").path
        let hasAuthJSON = dirStatus.exists && FileManager.default.fileExists(atPath: authFilePath)

        let profileDetails = [
            QuotaDetailRow(id: "profile-dir", label: "Profile Dir", value: dirPath),
            QuotaDetailRow(id: "profile-env", label: "Env Var", value: profile.kind.environmentVariableName),
            QuotaDetailRow(
                id: "profile-status",
                label: "Sign-In Status",
                value: hasAuthJSON ? "auth.json present" : (dirStatus.exists ? "Not signed in" : "Folder missing")
            )
        ]

        if hasAuthJSON, let executablePath = codexExecutablePathProvider() {
            let cacheKey = profile.id.uuidString
            let now = Date()
            var usage: ProviderQuotaSnapshot?
            if let reading = try? await CodexCLIUsageAdapter.fetchReading(
                executablePath: executablePath,
                codexHome: dirPath,
                runner: runner,
                timeout: 20
            ) {
                let fetched = ProviderQuotaSnapshot(
                    providerID: .codex,
                    accountEmail: reading.email,
                    planName: reading.planName,
                    source: "codex-cli",
                    rateWindows: reading.windows,
                    resetCreditsCount: reading.resetCreditsCount,
                    updatedAt: now
                )
                usageCache.store(fetched, forKey: cacheKey, at: now)
                usage = fetched
            } else {
                usage = usageCache.snapshot(forKey: cacheKey, maxAge: CLIUsageCache.staleLimit, now: now)
            }
            if let usage {
                return tagSnapshot(
                    usage,
                    profile: profile,
                    isActiveDefault: isActiveDefault,
                    extraDetails: profileDetails
                )
            }
        }

        let notice = hasAuthJSON
            ? "Signed in · CODEX_HOME ready"
            : "Not signed in — open Terminal Sign-In"

        return ProviderQuotaSnapshot(
            providerID: profile.providerID,
            displayName: profile.providerID.displayName,
            accountEmail: profile.accountEmail,
            planName: "CLI Profile",
            source: "profile",
            rateWindows: [],
            details: profileDetails,
            updatedAt: Date(),
            status: .partial(notice),
            accountKey: profile.accountKey,
            accountLabel: profile.resolvedDisplayLabel(),
            accountSourceKind: .managedCLIProfile,
            isActiveAccount: isActiveDefault
        )
    }

    private func resolveSafeDetectedPlanName(
        profileEmail: String?,
        dirEmail: String?,
        dirPlanName: String?
    ) -> String? {
        guard let dirPlan = dirPlanName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !dirPlan.isEmpty else {
            return nil
        }
        if let profileEmail = profileEmail?.trimmingCharacters(in: .whitespacesAndNewlines),
           !profileEmail.isEmpty,
           let dirEmail = dirEmail?.trimmingCharacters(in: .whitespacesAndNewlines),
           !dirEmail.isEmpty,
           profileEmail.lowercased() != dirEmail.lowercased() {
            return nil
        }
        return dirPlan
    }

    private func tagSnapshot(
        _ snapshot: ProviderQuotaSnapshot,
        profile: ManagedAccountProfile,
        isActiveDefault: Bool,
        extraDetails: [QuotaDetailRow] = [],
        fallbackPlanName: String? = nil
    ) -> ProviderQuotaSnapshot {
        let resolvedEmail = snapshot.accountEmail ?? profile.accountEmail
        return ProviderQuotaSnapshot(
            providerID: snapshot.providerID,
            displayName: snapshot.displayName,
            accountEmail: resolvedEmail,
            accountOrganization: snapshot.accountOrganization,
            planName: snapshot.planName ?? fallbackPlanName,
            source: snapshot.source,
            rateWindows: snapshot.rateWindows,
            details: snapshot.details + extraDetails,
            paceSummary: snapshot.paceSummary,
            resetCreditsCount: snapshot.resetCreditsCount,
            resetCreditsExpiresAt: snapshot.resetCreditsExpiresAt,
            updatedAt: snapshot.updatedAt,
            status: snapshot.status,
            accountKey: profile.accountKey,
            accountLabel: profile.resolvedDisplayLabel(emailOverride: resolvedEmail),
            accountSourceKind: .managedCLIProfile,
            isActiveAccount: isActiveDefault
        )
    }
}
