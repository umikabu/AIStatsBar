import Foundation

/// Errors specific to decoding local token/cost payloads from `codexbar cost`.
public enum CodexBarCostAdapterError: Error, LocalizedError, Equatable, Sendable {
    case invalidPayload(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPayload(let reason):
            return "Failed to decode CodexBar cost JSON output: \(reason)"
        }
    }
}

/// Fetches local token & estimated API-rate cost summaries via `codexbar cost --json-only`.
/// Returns `[]` cleanly when `codexbar` is not installed.
public struct CodexBarCostAdapter: Sendable {
    private let executablePathOverride: String?
    private let executableResolver: (@Sendable () -> String?)?
    private let runner: ProcessRunning
    private let timeoutSeconds: TimeInterval

    public init(
        executablePath: String? = nil,
        executableResolver: (@Sendable () -> String?)? = nil,
        runner: ProcessRunning = ProcessRunner(),
        timeoutSeconds: TimeInterval = 25
    ) {
        self.executablePathOverride = executablePath
        self.executableResolver = executableResolver
        self.runner = runner
        self.timeoutSeconds = timeoutSeconds
    }

    public func fetchCostSnapshots() async throws -> [ProviderCostSnapshot] {
        let resolvedPath = executablePathOverride
            ?? (executableResolver != nil ? executableResolver?() : CodexBarCLIAdapter.resolveExecutablePath())
        guard let executablePath = resolvedPath else {
            return []
        }

        var environment = ProcessRunner.defaultEnvironment()
        // Avoid spawning redundant agy CLI calls when AIStatsBar manages agy directly.
        if AntigravityCLIAdapter.resolveExecutablePath() != nil {
            environment["ANTIGRAVITY_CLI_PATH"] = ""
        }

        let primaryOutput = try await runner.run(
            executablePath: executablePath,
            arguments: ["cost", "--period", "all", "--json-only"],
            environment: environment,
            timeout: timeoutSeconds
        )

        if primaryOutput.exitCode == 0 {
            return try CodexBarCostParser.parse(data: primaryOutput.stdout)
        }
        if !primaryOutput.stdout.isEmpty, let snapshots = try? CodexBarCostParser.parse(data: primaryOutput.stdout) {
            return snapshots
        }

        // Fall back to default 30-day invocation for older codexbar CLI builds without `--period all`.
        let fallbackOutput = try await runner.run(
            executablePath: executablePath,
            arguments: ["cost", "--json-only"],
            environment: environment,
            timeout: timeoutSeconds
        )

        guard fallbackOutput.exitCode == 0 else {
            if !fallbackOutput.stdout.isEmpty, let snapshots = try? CodexBarCostParser.parse(data: fallbackOutput.stdout) {
                return snapshots
            }
            throw ProcessRunnerError.nonZeroExit(
                command: "codexbar cost",
                exitCode: fallbackOutput.exitCode,
                stderr: fallbackOutput.utf8Stderr
            )
        }

        return try CodexBarCostParser.parse(data: fallbackOutput.stdout)
    }
}

/// Pure, side-effect-free parser for `codexbar cost --json-only`.
public enum CodexBarCostParser {
    private struct EntryDTO: Decodable {
        let provider: String
        let source: String?
        let currencyCode: String?
        let provenance: String?
        let historyDays: Int?
        let historyLabel: String?
        let sessionCostUSD: Double?
        let sessionTokens: Int?
        let last30DaysCostUSD: Double?
        let last30DaysTokens: Int?
        let daily: [DailyDTO]?
        let projects: [ProjectDTO]?
        let coverage: CoverageDTO?
        let totals: TotalsDTO?
        let updatedAt: String?
    }

    private struct CoverageDTO: Decodable {
        let priced: Int?
        let estimated: Int?
        let unpriced: Int?
        let unmetered: Int?
    }

    private struct TotalsDTO: Decodable {
        let totalCost: Double?
        let totalTokens: Int?
        let coverage: CoverageDTO?
        let provenance: String?
    }

    private struct ModelBreakdownDTO: Decodable {
        let modelName: String
        let totalTokens: Int?
        let cost: Double?
    }

    private struct DailyDTO: Decodable {
        let date: String
        let inputTokens: Int?
        let outputTokens: Int?
        let cacheReadTokens: Int?
        let cacheCreationTokens: Int?
        let reasoningTokens: Int?
        let totalTokens: Int?
        let totalCost: Double?
        let modelBreakdowns: [ModelBreakdownDTO]?
        let modelsUsed: [String]?
    }

    private struct ProjectDTO: Decodable {
        let name: String?
        let path: String?
        let totalCost: Double?
        let totalTokens: Int?
        let modelBreakdowns: [ModelBreakdownDTO]?
    }

    public static func parse(data: Data) throws -> [ProviderCostSnapshot] {
        guard !data.isEmpty else {
            throw CodexBarCostAdapterError.invalidPayload("Output was empty.")
        }

        let jsonData = extractJSONArraySlice(from: data)
        let decoder = JSONDecoder()
        let entries: [EntryDTO]
        do {
            entries = try decoder.decode([EntryDTO].self, from: jsonData)
        } catch {
            throw CodexBarCostAdapterError.invalidPayload(error.localizedDescription)
        }

        return entries.map(mapEntry)
    }

    private static func extractJSONArraySlice(from data: Data) -> Data {
        guard let firstBracket = data.firstIndex(of: UInt8(ascii: "[")),
              let lastBracket = data.lastIndex(of: UInt8(ascii: "]")),
              firstBracket <= lastBracket else {
            return data
        }
        return data[firstBracket...lastBracket]
    }

    private static func mapEntry(_ entry: EntryDTO) -> ProviderCostSnapshot {
        let providerID = ProviderID(rawValue: entry.provider)
        let mappedDaily = (entry.daily ?? [])
            .map(mapDaily)
            .sorted { $0.date < $1.date }

        let mappedProjects = (entry.projects ?? [])
            .map(mapProject)
            .sorted { lhs, rhs in
                let leftCost = lhs.totalCostUSD ?? -1
                let rightCost = rhs.totalCostUSD ?? -1
                if abs(leftCost - rightCost) > 1e-9 {
                    return leftCost > rightCost
                }
                if lhs.totalTokens != rhs.totalTokens {
                    return lhs.totalTokens > rhs.totalTokens
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }

        let coverageDTO = entry.coverage ?? entry.totals?.coverage
        let coverage = coverageDTO.map {
            CostCoverage(
                priced: $0.priced ?? 0,
                estimated: $0.estimated ?? 0,
                unpriced: $0.unpriced ?? 0,
                unmetered: $0.unmetered ?? 0
            )
        }

        return ProviderCostSnapshot(
            providerID: providerID,
            source: entry.source ?? "local",
            currencyCode: entry.currencyCode ?? "USD",
            provenance: entry.provenance ?? entry.totals?.provenance,
            historyDays: entry.historyDays ?? 30,
            historyLabel: entry.historyLabel ?? "Last 30 days",
            todayCostUSD: entry.sessionCostUSD,
            todayTokens: entry.sessionTokens,
            last30DaysCostUSD: entry.last30DaysCostUSD ?? entry.totals?.totalCost,
            last30DaysTokens: entry.last30DaysTokens ?? entry.totals?.totalTokens,
            allTimeCostUSD: entry.totals?.totalCost,
            allTimeTokens: entry.totals?.totalTokens,
            daily: mappedDaily,
            projects: mappedProjects,
            coverage: coverage,
            updatedAt: QuotaFormatter.parseISO8601Date(entry.updatedAt)
        )
    }

    private static func mapDaily(_ dto: DailyDTO) -> DailyCostEntry {
        var breakdowns = mapModelBreakdowns(dto.modelBreakdowns ?? [])

        // Fallback when `modelBreakdowns` is omitted but a single model is listed in `modelsUsed`.
        if breakdowns.isEmpty,
           let modelsUsed = dto.modelsUsed?.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).filter({ !$0.isEmpty }),
           modelsUsed.count == 1,
           let onlyModel = modelsUsed.first {
            let tokens = dto.totalTokens ?? 0
            if tokens > 0 || dto.totalCost != nil {
                breakdowns = [
                    ModelCostBreakdown(
                        modelName: onlyModel,
                        totalTokens: tokens,
                        costUSD: dto.totalCost
                    )
                ]
            }
        }

        return DailyCostEntry(
            date: dto.date,
            inputTokens: dto.inputTokens ?? 0,
            outputTokens: dto.outputTokens ?? 0,
            cacheReadTokens: dto.cacheReadTokens ?? 0,
            cacheCreationTokens: dto.cacheCreationTokens ?? 0,
            reasoningTokens: dto.reasoningTokens ?? 0,
            totalTokens: dto.totalTokens ?? 0,
            totalCostUSD: dto.totalCost,
            modelBreakdowns: breakdowns
        )
    }

    private static func mapProject(_ dto: ProjectDTO) -> ProjectCostSummary {
        let rawPath = (dto.path ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawName = (dto.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName: String
        if !rawName.isEmpty {
            resolvedName = rawName
        } else if !rawPath.isEmpty {
            resolvedName = URL(fileURLWithPath: rawPath).lastPathComponent
        } else {
            resolvedName = "Unknown Project"
        }

        return ProjectCostSummary(
            name: resolvedName,
            path: rawPath,
            totalCostUSD: dto.totalCost,
            totalTokens: dto.totalTokens ?? 0,
            modelBreakdowns: mapModelBreakdowns(dto.modelBreakdowns ?? [])
        )
    }

    private static func mapModelBreakdowns(_ dtos: [ModelBreakdownDTO]) -> [ModelCostBreakdown] {
        dtos.compactMap { item in
            let name = item.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            return ModelCostBreakdown(
                modelName: name,
                totalTokens: item.totalTokens ?? 0,
                costUSD: item.cost
            )
        }
        .sorted { lhs, rhs in
            let leftCost = lhs.costUSD ?? -1
            let rightCost = rhs.costUSD ?? -1
            if abs(leftCost - rightCost) > 1e-9 {
                return leftCost > rightCost
            }
            if lhs.totalTokens != rhs.totalTokens {
                return lhs.totalTokens > rhs.totalTokens
            }
            return lhs.modelName.localizedCaseInsensitiveCompare(rhs.modelName) == .orderedAscending
        }
    }
}
