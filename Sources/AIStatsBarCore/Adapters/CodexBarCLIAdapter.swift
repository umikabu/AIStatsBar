import Foundation

/// Errors specific to CodexBar CLI discovery or payload decoding.
public enum CodexBarAdapterError: Error, LocalizedError, Equatable, Sendable {
    case cliNotInstalled
    case invalidPayload(String)

    public var errorDescription: String? {
        switch self {
        case .cliNotInstalled:
            return "CodexBar CLI (`codexbar`) was not found on this Mac."
        case .invalidPayload(let reason):
            return "Failed to decode CodexBar JSON output: \(reason)"
        }
    }
}

/// Fetches provider quota snapshots via the local `codexbar usage --format json` command.
public struct CodexBarCLIAdapter: UsageProviderAdapter {
    public let adapterName = "CodexBar CLI"

    private let executablePathOverride: String?
    private let runner: ProcessRunning
    private let timeoutSeconds: TimeInterval
    private let claudeMetadataProvider: @Sendable () -> ClaudeLocalAccountMetadata?

    public init(
        executablePath: String? = nil,
        runner: ProcessRunning = ProcessRunner(),
        timeoutSeconds: TimeInterval = 30,
        claudeMetadataProvider: @escaping @Sendable () -> ClaudeLocalAccountMetadata? = {
            ClaudeAccountMetadataReader.readDefaultUserMetadata()
        }
    ) {
        self.executablePathOverride = executablePath
        self.runner = runner
        self.timeoutSeconds = timeoutSeconds
        self.claudeMetadataProvider = claudeMetadataProvider
    }

    public static func resolveExecutablePath(
        environment: [String: String] = ProcessRunner.defaultEnvironment()
    ) -> String? {
        ProcessRunner.resolveExecutable(
            named: "codexbar",
            preferredPaths: [
                "/opt/homebrew/bin/codexbar",
                "/usr/local/bin/codexbar"
            ],
            environment: environment
        )
    }

    public var isInstalled: Bool {
        (executablePathOverride.flatMap { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil })
            ?? Self.resolveExecutablePath() != nil
    }

    public func fetchSnapshots() async throws -> [ProviderQuotaSnapshot] {
        let resolvedPath = executablePathOverride ?? Self.resolveExecutablePath()
        guard let executablePath = resolvedPath else {
            throw CodexBarAdapterError.cliNotInstalled
        }

        var environment = ProcessRunner.defaultEnvironment()
        // When AIStatsBar already queries official `agy` directly, skip CodexBar's redundant `agy` probe
        // to eliminate session lock contention and speed up refreshes.
        if AntigravityCLIAdapter.resolveExecutablePath() != nil {
            environment["ANTIGRAVITY_CLI_PATH"] = ""
        }

        let configManager = CodexBarConfigManager(
            executablePath: executablePath,
            runner: runner,
            timeoutSeconds: min(timeoutSeconds, 15)
        )

        async let usageOutputTask = runner.run(
            executablePath: executablePath,
            arguments: ["usage", "--format", "json"],
            environment: environment,
            timeout: timeoutSeconds
        )
        async let configDumpTask: CodexBarConfigDumpResult? = try? await configManager.fetchConfigDump()

        let output = try await usageOutputTask
        let configDump = await configDumpTask
        let tokenAccountsByProvider = configDump?.tokenAccountsByProvider ?? [:]

        var baseline: [ProviderQuotaSnapshot]
        if output.exitCode == 0 {
            baseline = try CodexBarParser.parse(
                data: output.stdout,
                tokenAccounts: tokenAccountsByProvider
            )
        } else if !output.stdout.isEmpty,
                  let parsed = try? CodexBarParser.parse(
                    data: output.stdout,
                    tokenAccounts: tokenAccountsByProvider
                  ) {
            baseline = parsed
        } else {
            throw ProcessRunnerError.nonZeroExit(
                command: "codexbar",
                exitCode: output.exitCode,
                stderr: output.utf8Stderr
            )
        }

        // Collect providers configured with >1 token account, plus `codex` when active/enabled
        // because CodexBar discovers multiple visible Codex accounts via `--all-accounts`.
        var multiAccountSlugs: Set<String> = []
        if let configDump {
            for (providerID, accounts) in configDump.tokenAccountsByProvider
            where accounts.count > 1 && configDump.enabledProviders.contains(providerID) {
                multiAccountSlugs.insert(providerID.rawValue)
            }
            if configDump.enabledProviders.contains(.codex) {
                multiAccountSlugs.insert("codex")
            }
        }
        if baseline.contains(where: { $0.providerID == .codex }) {
            multiAccountSlugs.insert("codex")
        }

        if !multiAccountSlugs.isEmpty {
            let fetchedMulti = await fetchMultiAccountProviders(
                slugs: multiAccountSlugs.sorted(),
                executablePath: executablePath,
                environment: environment,
                tokenAccountsByProvider: tokenAccountsByProvider
            )

            for (providerID, accounts) in fetchedMulti where !accounts.isEmpty {
                let configuredCount = tokenAccountsByProvider[providerID]?.count ?? 0
                if accounts.count > 1 || configuredCount > 1 {
                    baseline.removeAll { $0.providerID == providerID }
                    baseline.append(contentsOf: accounts)
                } else if let singleAllAccount = accounts.first {
                    if let existingIndex = baseline.firstIndex(where: { $0.providerID == providerID }) {
                        let merged = SnapshotMerger.merge([[baseline[existingIndex]], [singleAllAccount]])
                        baseline.remove(at: existingIndex)
                        baseline.append(contentsOf: merged)
                    } else {
                        baseline.append(singleAllAccount)
                    }
                }
            }
        }

        let needsClaudePlanFallback = baseline.contains {
            $0.providerID == .claude && $0.planName == nil && !$0.status.isError
        }
        if needsClaudePlanFallback {
            return ClaudeAccountMetadataReader.enrichClaudeSnapshots(
                baseline,
                with: claudeMetadataProvider()
            )
        }
        return baseline
    }

    private func fetchMultiAccountProviders(
        slugs: [String],
        executablePath: String,
        environment: [String: String],
        tokenAccountsByProvider: [ProviderID: [CodexBarTokenAccountInfo]]
    ) async -> [ProviderID: [ProviderQuotaSnapshot]] {
        let runner = self.runner
        let timeoutSeconds = self.timeoutSeconds

        return await withTaskGroup(of: (ProviderID, [ProviderQuotaSnapshot])?.self) { group in
            for slug in slugs {
                let providerID = ProviderID(slug)
                let configuredAccounts = tokenAccountsByProvider[providerID] ?? []
                group.addTask {
                    do {
                        let result = try await runner.run(
                            executablePath: executablePath,
                            arguments: ["usage", "--provider", slug, "--all-accounts", "--format", "json"],
                            environment: environment,
                            timeout: timeoutSeconds
                        )
                        guard !result.stdout.isEmpty else { return nil }
                        let parsed = try CodexBarParser.parse(
                            data: result.stdout,
                            tokenAccounts: [providerID: configuredAccounts],
                            defaultSourceKind: .codexBarTokenAccount
                        )
                        let usable = parsed.filter { !CodexBarParser.isMissingTokenAccountsError($0) }
                        guard !usable.isEmpty else { return nil }
                        return (providerID, usable)
                    } catch {
                        return nil
                    }
                }
            }

            var collected: [ProviderID: [ProviderQuotaSnapshot]] = [:]
            for await item in group {
                if let (providerID, snapshots) = item {
                    collected[providerID] = snapshots
                }
            }
            return collected
        }
    }
}

/// Pure, side-effect-free parser for `codexbar usage --format json`.
public enum CodexBarParser {
    private struct EntryDTO: Decodable {
        let provider: String
        let account: String?
        let source: String?
        let rateWindowLabels: [String: String]?
        let resetCredits: ResetCreditsSummaryDTO?
        let pace: PaceDTO?
        let usage: UsageDTO?
        let error: ErrorDTO?
    }

    private struct ErrorDTO: Decodable {
        let code: Int?
        let kind: String?
        let message: String?
    }

    private struct ResetCreditsSummaryDTO: Decodable {
        let available: Int?
        let nextExpiresAt: String?
    }

    private struct PaceDTO: Decodable {
        let primary: PaceWindowDTO?
        let secondary: PaceWindowDTO?
        let tertiary: PaceWindowDTO?
    }

    private struct PaceWindowDTO: Decodable {
        let summary: String?
    }

    private struct UsageDTO: Decodable {
        let accountEmail: String?
        let accountOrganization: String?
        let loginMethod: String?
        let identity: IdentityDTO?
        let primary: RateWindowDTO?
        let secondary: RateWindowDTO?
        let tertiary: RateWindowDTO?
        let extraRateWindows: [ExtraRateWindowDTO]?
        let details: [DetailSectionDTO]?
        let codexResetCredits: CodexResetCreditsDTO?
        let updatedAt: String?
    }

    private struct IdentityDTO: Decodable {
        let accountEmail: String?
        let accountOrganization: String?
        let loginMethod: String?
    }

    private struct RateWindowDTO: Decodable {
        let resetDescription: String?
        let resetsAt: String?
        let usedPercent: Double?
        let windowMinutes: Int?
    }

    private struct ExtraRateWindowDTO: Decodable {
        let id: String?
        let title: String?
        let window: RateWindowDTO?
    }

    private struct DetailSectionDTO: Decodable {
        let title: String?
        let rows: [DetailRowDTO]?
    }

    private struct DetailRowDTO: Decodable {
        let label: String
        let value: String
        let secondaryValue: String?
    }

    private struct CodexResetCreditsDTO: Decodable {
        let availableCount: Int?
    }

    public static func isMissingTokenAccountsError(_ snapshot: ProviderQuotaSnapshot) -> Bool {
        if case .error(let message) = snapshot.status {
            return message.lowercased().contains("no token accounts configured")
        }
        return false
    }

    public static func parse(
        data: Data,
        tokenAccounts: [ProviderID: [CodexBarTokenAccountInfo]] = [:],
        defaultSourceKind: AccountSourceKind = .primary
    ) throws -> [ProviderQuotaSnapshot] {
        guard !data.isEmpty else {
            throw CodexBarAdapterError.invalidPayload("Output was empty.")
        }

        let decoder = JSONDecoder()
        let entries: [EntryDTO]
        do {
            entries = try decoder.decode([EntryDTO].self, from: data)
        } catch {
            throw CodexBarAdapterError.invalidPayload(error.localizedDescription)
        }

        var countByProvider: [ProviderID: Int] = [:]
        return entries.map { entry in
            let providerID = ProviderID(rawValue: entry.provider)
            let indexForProvider = countByProvider[providerID, default: 0]
            countByProvider[providerID] = indexForProvider + 1
            return mapEntry(
                entry,
                indexForProvider: indexForProvider,
                configuredTokenAccounts: tokenAccounts[providerID] ?? [],
                defaultSourceKind: defaultSourceKind
            )
        }
    }

    private static func mapEntry(
        _ entry: EntryDTO,
        indexForProvider: Int,
        configuredTokenAccounts: [CodexBarTokenAccountInfo],
        defaultSourceKind: AccountSourceKind
    ) -> ProviderQuotaSnapshot {
        let providerID = ProviderID(rawValue: entry.provider)
        let source = entry.source ?? "unknown"
        let trimmedAccount = entry.account?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyEntryAccount = (trimmedAccount?.isEmpty == false) ? trimmedAccount : nil

        let usageEmail = entry.usage?.accountEmail ?? entry.usage?.identity?.accountEmail
        let resolvedEmail = usageEmail ?? entry.account

        let matchedTokenAccount = matchTokenAccount(
            in: configuredTokenAccounts,
            entryAccount: nonEmptyEntryAccount,
            email: resolvedEmail
        )

        let resolvedLabel = matchedTokenAccount?.label ?? nonEmptyEntryAccount
        let resolvedAccountKey = resolveAccountKey(
            matchedTokenAccount: matchedTokenAccount,
            email: resolvedEmail,
            entryAccount: nonEmptyEntryAccount
        )
        let resolvedSourceKind: AccountSourceKind = matchedTokenAccount != nil
            ? .codexBarTokenAccount
            : defaultSourceKind
        let isActiveAccount = matchedTokenAccount?.isActive ?? (indexForProvider == 0)

        if let error = entry.error {
            let message = error.message?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ProviderQuotaSnapshot(
                providerID: providerID,
                accountEmail: entry.account,
                source: source,
                status: .error(message?.isEmpty == false ? message! : "Provider returned an unknown error."),
                accountKey: resolvedAccountKey,
                accountLabel: resolvedLabel,
                accountSourceKind: resolvedSourceKind,
                isActiveAccount: isActiveAccount
            )
        }

        guard let usage = entry.usage else {
            return ProviderQuotaSnapshot(
                providerID: providerID,
                accountEmail: entry.account,
                source: source,
                status: .error("Provider payload omitted usage data."),
                accountKey: resolvedAccountKey,
                accountLabel: resolvedLabel,
                accountSourceKind: resolvedSourceKind,
                isActiveAccount: isActiveAccount
            )
        }

        let organization = usage.accountOrganization ?? usage.identity?.accountOrganization
        let planName = QuotaFormatter.formatPlanName(usage.loginMethod ?? usage.identity?.loginMethod)

        let extraWindows = mapExtraWindows(usage.extraRateWindows ?? [], providerID: providerID)
        let standardWindows = mapStandardWindows(
            usage: usage,
            labels: entry.rateWindowLabels ?? [:],
            extraWindows: extraWindows,
            providerID: providerID
        )
        let windows = standardWindows + extraWindows

        let details = mapDetails(usage.details ?? [])
        let paceSummary = buildPaceSummary(entry.pace)
        let resetCreditsCount = entry.resetCredits?.available ?? usage.codexResetCredits?.availableCount
        let resetCreditsExpiresAt = QuotaFormatter.parseISO8601Date(entry.resetCredits?.nextExpiresAt)
        let updatedAt = QuotaFormatter.parseISO8601Date(usage.updatedAt)

        let status: SnapshotStatus
        if providerID == .antigravity && usage.primary == nil {
            status = .partial(
                "Gemini pool unavailable via OAuth (Claude/GPT only). Connect official agy CLI for full quota."
            )
        } else if windows.isEmpty {
            status = .partial("No rate windows reported by provider.")
        } else {
            status = .ok
        }

        return ProviderQuotaSnapshot(
            providerID: providerID,
            accountEmail: resolvedEmail,
            accountOrganization: organization,
            planName: planName,
            source: source,
            rateWindows: windows,
            details: details,
            paceSummary: paceSummary,
            resetCreditsCount: resetCreditsCount,
            resetCreditsExpiresAt: resetCreditsExpiresAt,
            updatedAt: updatedAt,
            status: status,
            accountKey: resolvedAccountKey,
            accountLabel: resolvedLabel,
            accountSourceKind: resolvedSourceKind,
            isActiveAccount: isActiveAccount
        )
    }

    private static func matchTokenAccount(
        in accounts: [CodexBarTokenAccountInfo],
        entryAccount: String?,
        email: String?
    ) -> CodexBarTokenAccountInfo? {
        let candidates = [email, entryAccount]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        guard !candidates.isEmpty else { return nil }

        return accounts.first { account in
            let ext = account.externalIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let label = account.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return candidates.contains { candidate in
                candidate == ext || candidate == label
            }
        }
    }

    private static func resolveAccountKey(
        matchedTokenAccount: CodexBarTokenAccountInfo?,
        email: String?,
        entryAccount: String?
    ) -> String? {
        if let matchedTokenAccount {
            return matchedTokenAccount.normalizedAccountKey
        }
        if let email {
            let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed.lowercased()
            }
        }
        if let entryAccount {
            let trimmed = entryAccount.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed.lowercased()
            }
        }
        return nil
    }

    private static func mapExtraWindows(
        _ dtos: [ExtraRateWindowDTO],
        providerID: ProviderID
    ) -> [RateWindow] {
        dtos.enumerated().compactMap { index, extra in
            guard let window = extra.window, let used = window.usedPercent else {
                return nil
            }
            let id = extra.id ?? "\(providerID.rawValue)-extra-\(index)"
            let title = extra.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            return RateWindow(
                id: id,
                title: (title?.isEmpty == false ? title! : id),
                usedPercent: used,
                windowMinutes: window.windowMinutes,
                resetsAt: QuotaFormatter.parseISO8601Date(window.resetsAt),
                resetDescription: window.resetDescription
            )
        }
    }

    private static func mapStandardWindows(
        usage: UsageDTO,
        labels: [String: String],
        extraWindows: [RateWindow],
        providerID: ProviderID
    ) -> [RateWindow] {
        let slots: [(key: String, defaultTitle: String, dto: RateWindowDTO?)] = [
            ("primary", "Primary", usage.primary),
            ("secondary", "Secondary", usage.secondary),
            ("tertiary", "Tertiary", usage.tertiary)
        ]

        return slots.compactMap { slot in
            guard let dto = slot.dto, let used = dto.usedPercent else {
                return nil
            }

            // Skip standard slots already represented with the same duration and usage in extraRateWindows.
            let isDuplicateOfExtra = extraWindows.contains { extra in
                extra.windowMinutes == dto.windowMinutes &&
                    abs(extra.usedPercent - max(0, min(100, used))) < 0.001
            }
            if isDuplicateOfExtra {
                return nil
            }

            let label = labels[slot.key]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (label?.isEmpty == false ? label! : slot.defaultTitle)

            return RateWindow(
                id: "\(providerID.rawValue)-\(slot.key)",
                title: title,
                usedPercent: used,
                windowMinutes: dto.windowMinutes,
                resetsAt: QuotaFormatter.parseISO8601Date(dto.resetsAt),
                resetDescription: dto.resetDescription
            )
        }
    }

    private static func mapDetails(_ sections: [DetailSectionDTO]) -> [QuotaDetailRow] {
        var rows: [QuotaDetailRow] = []
        for (sectionIndex, section) in sections.enumerated() {
            let prefix = section.title ?? "section-\(sectionIndex)"
            for (rowIndex, row) in (section.rows ?? []).enumerated() {
                rows.append(
                    QuotaDetailRow(
                        id: "\(prefix)-\(rowIndex)-\(row.label)",
                        label: row.label,
                        value: row.value,
                        secondaryValue: row.secondaryValue
                    )
                )
            }
        }
        return rows
    }

    private static func buildPaceSummary(_ pace: PaceDTO?) -> String? {
        guard let pace else { return nil }
        let summaries = [pace.primary?.summary, pace.secondary?.summary, pace.tertiary?.summary]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !summaries.isEmpty else { return nil }
        var unique: [String] = []
        for summary in summaries where !unique.contains(summary) {
            unique.append(summary)
        }
        return unique.joined(separator: " · ")
    }
}
