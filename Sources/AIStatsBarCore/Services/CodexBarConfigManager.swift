import Foundation

/// Setup route metadata reported by `codexbar config providers --format json`.
public struct CodexBarSetupRoute: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let method: String
    public let command: String?
    public let hint: String?

    public init(id: String, method: String, command: String? = nil, hint: String? = nil) {
        self.id = id
        self.method = method
        self.command = command
        self.hint = hint
    }
}

/// Authentication capabilities supported by a CodexBar provider.
public struct CodexBarProviderAuth: Codable, Equatable, Sendable {
    public let sourceModes: [String]
    public let supportsConfigAPIKey: Bool
    public let supportsConfigCookieHeader: Bool
    public let environmentVariables: [String]
    public let loginCommand: String?
    public let tokenAccountsTitle: String?
    public let tokenAccountsHint: String?

    public init(
        sourceModes: [String] = [],
        supportsConfigAPIKey: Bool = false,
        supportsConfigCookieHeader: Bool = false,
        environmentVariables: [String] = [],
        loginCommand: String? = nil,
        tokenAccountsTitle: String? = nil,
        tokenAccountsHint: String? = nil
    ) {
        self.sourceModes = sourceModes
        self.supportsConfigAPIKey = supportsConfigAPIKey
        self.supportsConfigCookieHeader = supportsConfigCookieHeader
        self.environmentVariables = environmentVariables
        self.loginCommand = loginCommand
        self.tokenAccountsTitle = tokenAccountsTitle
        self.tokenAccountsHint = tokenAccountsHint
    }
}

/// Represents a single provider entry from `codexbar config providers --format json`.
public struct CodexBarProviderEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let displayName: String
    public let enabled: Bool
    public let defaultEnabled: Bool
    public let authentication: CodexBarProviderAuth
    public let setupRoutes: [CodexBarSetupRoute]

    public init(
        id: String,
        displayName: String,
        enabled: Bool,
        defaultEnabled: Bool = false,
        authentication: CodexBarProviderAuth = CodexBarProviderAuth(),
        setupRoutes: [CodexBarSetupRoute] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.enabled = enabled
        self.defaultEnabled = defaultEnabled
        self.authentication = authentication
        self.setupRoutes = setupRoutes
    }

    public var providerID: ProviderID {
        ProviderID(id)
    }

    public var supportsOAuth: Bool {
        authentication.loginCommand != nil || authentication.sourceModes.contains("oauth")
    }

    public var supportsCLI: Bool {
        authentication.sourceModes.contains("cli")
    }

    public var suggestedLoginCommand: String? {
        if let loginCommand = CodexBarConfigManager.sanitizeLoginCommand(authentication.loginCommand) {
            return loginCommand
        }
        for route in setupRoutes {
            if let sanitized = CodexBarConfigManager.sanitizeLoginCommand(route.command) {
                return sanitized
            }
        }
        switch id {
        case "antigravity":
            return "agy"
        case "claude":
            return "claude"
        case "codex":
            return "codex login"
        case "gemini":
            return "gemini"
        case "vertexai":
            return "gcloud auth application-default login"
        case "claudeplatform":
            return "codexbar config login --provider claudeplatform"
        case "copilot":
            return "codexbar config login --provider copilot"
        case "kiro":
            return "kiro-cli login"
        default:
            return nil
        }
    }
}

/// Errors emitted when validating or invoking `codexbar config` commands.
public enum CodexBarConfigError: Error, LocalizedError, Equatable, Sendable {
    case cliNotInstalled
    case invalidProviderSlug(String)
    case invalidSourceMode(String)
    case invalidOptionValue(String)
    case emptyCredential(String)
    case invalidPayload(String)

    public var errorDescription: String? {
        switch self {
        case .cliNotInstalled:
            return "CodexBar CLI (`codexbar`) was not found on this Mac."
        case .invalidProviderSlug(let slug):
            return "Invalid provider identifier: \(slug)"
        case .invalidSourceMode(let mode):
            return "Unsupported source mode: \(mode)"
        case .invalidOptionValue(let field):
            return "Invalid characters in \(field)."
        case .emptyCredential(let field):
            return "\(field) cannot be empty."
        case .invalidPayload(let reason):
            return "Failed to decode CodexBar provider catalog: \(reason)"
        }
    }
}

/// Pure parser for `codexbar config providers --format json`.
public enum CodexBarProviderCatalogParser {
    private struct EntryDTO: Decodable {
        let provider: String
        let displayName: String?
        let enabled: Bool?
        let defaultEnabled: Bool?
        let authentication: AuthDTO?
        let setup: SetupDTO?
    }

    private struct AuthDTO: Decodable {
        let sourceModes: [String]?
        let supportsConfigAPIKey: Bool?
        let supportsConfigCookieHeader: Bool?
        let environmentVariables: [String]?
        let loginCommand: String?
        let tokenAccounts: TokenAccountsDTO?
    }

    private struct TokenAccountsDTO: Decodable {
        let title: String?
        let setupHint: String?
    }

    private struct SetupDTO: Decodable {
        let routes: [RouteDTO]?
    }

    private struct RouteDTO: Decodable {
        let id: String?
        let method: String?
        let command: String?
        let hint: String?
    }

    public static func parse(data: Data) throws -> [CodexBarProviderEntry] {
        guard !data.isEmpty else {
            throw CodexBarConfigError.invalidPayload("Output was empty.")
        }

        let dtos: [EntryDTO]
        do {
            dtos = try JSONDecoder().decode([EntryDTO].self, from: data)
        } catch {
            throw CodexBarConfigError.invalidPayload(error.localizedDescription)
        }

        return dtos.compactMap { dto -> CodexBarProviderEntry? in
            let slug = dto.provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !slug.isEmpty else { return nil }

            let sourceModes = dto.authentication?.sourceModes ?? []
            let displayName = dto.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // Exclude unloaded plugin stub entries (such as `kimik2` -> "plugin (not loaded)").
            if sourceModes.isEmpty && displayName.lowercased().contains("not loaded") {
                return nil
            }

            let resolvedName = displayName.isEmpty ? ProviderID(slug).displayName : displayName
            let auth = CodexBarProviderAuth(
                sourceModes: sourceModes,
                supportsConfigAPIKey: dto.authentication?.supportsConfigAPIKey ?? false,
                supportsConfigCookieHeader: dto.authentication?.supportsConfigCookieHeader ?? false,
                environmentVariables: dto.authentication?.environmentVariables ?? [],
                loginCommand: dto.authentication?.loginCommand,
                tokenAccountsTitle: dto.authentication?.tokenAccounts?.title,
                tokenAccountsHint: dto.authentication?.tokenAccounts?.setupHint
            )

            let routes = (dto.setup?.routes ?? []).enumerated().map { index, route in
                CodexBarSetupRoute(
                    id: route.id ?? "\(slug)-route-\(index)",
                    method: route.method ?? "unknown",
                    command: route.command,
                    hint: route.hint
                )
            }

            return CodexBarProviderEntry(
                id: slug,
                displayName: resolvedName,
                enabled: dto.enabled ?? false,
                defaultEnabled: dto.defaultEnabled ?? false,
                authentication: auth,
                setupRoutes: routes
            )
        }
    }
}

/// Redacted multi-account summary parsed from `codexbar config dump --format json`.
public struct CodexBarConfigDumpResult: Equatable, Sendable {
    public let enabledProviders: Set<ProviderID>
    public let tokenAccountsByProvider: [ProviderID: [CodexBarTokenAccountInfo]]

    public init(
        enabledProviders: Set<ProviderID> = [],
        tokenAccountsByProvider: [ProviderID: [CodexBarTokenAccountInfo]] = [:]
    ) {
        self.enabledProviders = enabledProviders
        self.tokenAccountsByProvider = tokenAccountsByProvider
    }
}

/// Pure parser for redacted `codexbar config dump --format json` payloads.
/// Never decodes or stores secret `token` values.
public enum CodexBarConfigDumpParser {
    private struct DumpEnvelopeDTO: Decodable {
        let providers: [ProviderDumpDTO]?
    }

    private struct ProviderDumpDTO: Decodable {
        let id: String?
        let enabled: Bool?
        let tokenAccounts: TokenAccountsBlockDTO?
    }

    private struct TokenAccountsBlockDTO: Decodable {
        let accounts: [TokenAccountDTO]?
        let activeIndex: Int?
    }

    private struct TokenAccountDTO: Decodable {
        let id: String?
        let label: String?
        let externalIdentifier: String?
    }

    public static func parse(data: Data) throws -> CodexBarConfigDumpResult {
        guard !data.isEmpty else {
            throw CodexBarConfigError.invalidPayload("Output was empty.")
        }

        let envelope: DumpEnvelopeDTO
        do {
            envelope = try JSONDecoder().decode(DumpEnvelopeDTO.self, from: data)
        } catch {
            throw CodexBarConfigError.invalidPayload(error.localizedDescription)
        }

        var enabledProviders: Set<ProviderID> = []
        var tokenAccountsByProvider: [ProviderID: [CodexBarTokenAccountInfo]] = [:]

        for providerDTO in envelope.providers ?? [] {
            guard let rawID = providerDTO.id?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !rawID.isEmpty else {
                continue
            }
            let providerID = ProviderID(rawID)
            if providerDTO.enabled == true {
                enabledProviders.insert(providerID)
            }

            if let rawAccounts = providerDTO.tokenAccounts?.accounts, !rawAccounts.isEmpty {
                let rawActiveIndex = providerDTO.tokenAccounts?.activeIndex ?? 0
                let validActiveIndex = (0..<rawAccounts.count).contains(rawActiveIndex) ? rawActiveIndex : 0

                let mapped = rawAccounts.enumerated().compactMap { index, accountDTO -> CodexBarTokenAccountInfo? in
                    let rawLabel = accountDTO.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let rawExt = accountDTO.externalIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let resolvedID = accountDTO.id?.trimmingCharacters(in: .whitespacesAndNewlines)
                        ?? "\(rawID)-\(index)"
                    let resolvedLabel: String
                    if !rawLabel.isEmpty {
                        resolvedLabel = rawLabel
                    } else if let rawExt, !rawExt.isEmpty {
                        resolvedLabel = rawExt
                    } else {
                        resolvedLabel = "Account \(index + 1)"
                    }

                    return CodexBarTokenAccountInfo(
                        id: resolvedID,
                        providerID: providerID,
                        label: resolvedLabel,
                        externalIdentifier: rawExt,
                        index: index,
                        isActive: index == validActiveIndex
                    )
                }

                if !mapped.isEmpty {
                    tokenAccountsByProvider[providerID] = mapped
                }
            }
        }

        return CodexBarConfigDumpResult(
            enabledProviders: enabledProviders,
            tokenAccountsByProvider: tokenAccountsByProvider
        )
    }
}

/// Manages CodexBar provider enablement, data sources, and stdin-safe credentials via `codexbar config`.
public struct CodexBarConfigManager: Sendable {
    private static let allowedSourceModes: Set<String> = ["auto", "api", "cli", "oauth", "web"]

    private let executablePathOverride: String?
    private let runner: ProcessRunning
    private let timeoutSeconds: TimeInterval

    public init(
        executablePath: String? = nil,
        runner: ProcessRunning = ProcessRunner(),
        timeoutSeconds: TimeInterval = 20
    ) {
        self.executablePathOverride = executablePath
        self.runner = runner
        self.timeoutSeconds = timeoutSeconds
    }

    public func fetchProviders() async throws -> [CodexBarProviderEntry] {
        let output = try await executeConfigCommand(
            arguments: ["config", "providers", "--format", "json"],
            standardInput: nil
        )
        return try CodexBarProviderCatalogParser.parse(data: output.stdout)
    }

    /// Reads CodexBar configuration without secrets (`--show-secrets` is never passed).
    public func fetchConfigDump() async throws -> CodexBarConfigDumpResult {
        let output = try await executeConfigCommand(
            arguments: ["config", "dump", "--format", "json"],
            standardInput: nil
        )
        return try CodexBarConfigDumpParser.parse(data: output.stdout)
    }

    public func setEnabled(provider: String, enabled: Bool) async throws {
        let slug = try Self.validateSlug(provider)
        let subcommand = enabled ? "enable" : "disable"
        _ = try await executeConfigCommand(
            arguments: ["config", subcommand, "--provider", slug, "--json"],
            standardInput: nil
        )
    }

    public func setSource(provider: String, source: String) async throws {
        let slug = try Self.validateSlug(provider)
        let validSource = try Self.validateSourceMode(source)
        _ = try await executeConfigCommand(
            arguments: ["config", "set-source", "--provider", slug, "--source", validSource, "--json"],
            standardInput: nil
        )
    }

    public func setAPIKey(
        provider: String,
        apiKey: String,
        label: String? = nil,
        usageScope: String? = nil,
        organizationID: String? = nil,
        workspaceID: String? = nil
    ) async throws {
        let slug = try Self.validateSlug(provider)
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw CodexBarConfigError.emptyCredential("API key")
        }

        var args = ["config", "set-api-key", "--provider", slug, "--stdin"]

        if let label {
            let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedLabel.isEmpty {
                let safeLabel = try Self.validateOptionValue(trimmedLabel, field: "label")
                args.append(contentsOf: ["--label", safeLabel])
            }
        }

        if let usageScope {
            let trimmedScope = usageScope.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trimmedScope == "team" {
                args.append(contentsOf: ["--usage-scope", "team"])
            }
        }

        if let organizationID {
            let trimmedOrg = organizationID.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedOrg.isEmpty {
                let safeOrg = try Self.validateOptionValue(trimmedOrg, field: "organization ID")
                args.append(contentsOf: ["--organization-id", safeOrg])
            }
        }

        if let workspaceID {
            let trimmedWorkspace = workspaceID.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedWorkspace.isEmpty {
                let safeWorkspace = try Self.validateOptionValue(trimmedWorkspace, field: "workspace ID")
                args.append(contentsOf: ["--workspace-id", safeWorkspace])
            }
        }

        args.append("--json")

        _ = try await executeConfigCommand(
            arguments: args,
            standardInput: Data(trimmedKey.utf8)
        )
    }

    public func setCookie(provider: String, cookieHeader: String) async throws {
        let slug = try Self.validateSlug(provider)
        let trimmedCookie = cookieHeader.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCookie.isEmpty else {
            throw CodexBarConfigError.emptyCredential("Cookie header")
        }

        _ = try await executeConfigCommand(
            arguments: ["config", "set-cookie", "--provider", slug, "--stdin", "--json"],
            standardInput: Data(trimmedCookie.utf8)
        )
    }

    public func clearCredential(
        provider: String,
        apiKey: Bool = false,
        cookie: Bool = false
    ) async throws {
        let slug = try Self.validateSlug(provider)
        var args = ["config", "clear-credential", "--provider", slug]
        if apiKey {
            args.append("--api-key")
        }
        if cookie {
            args.append("--cookie")
        }
        args.append("--json")

        _ = try await executeConfigCommand(arguments: args, standardInput: nil)
    }

    private func executeConfigCommand(
        arguments: [String],
        standardInput: Data?
    ) async throws -> ProcessOutput {
        let resolvedPath = executablePathOverride ?? CodexBarCLIAdapter.resolveExecutablePath()
        guard let executablePath = resolvedPath else {
            throw CodexBarConfigError.cliNotInstalled
        }

        let output = try await runner.run(
            executablePath: executablePath,
            arguments: arguments,
            environment: ProcessRunner.defaultEnvironment(),
            standardInput: standardInput,
            timeout: timeoutSeconds
        )

        guard output.exitCode == 0 else {
            let stderr = output.utf8Stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackDetail = stderr.isEmpty ? output.utf8Stdout : stderr
            throw ProcessRunnerError.nonZeroExit(
                command: "codexbar",
                exitCode: output.exitCode,
                stderr: fallbackDetail
            )
        }

        return output
    }

    private static let allowedLoginExecutables: Set<String> = [
        "codexbar", "agy", "claude", "codex", "gemini", "gcloud", "kiro-cli", "ollama", "gh"
    ]

    /// Validates an untrusted CLI login command from external JSON so arbitrary shell execution cannot occur.
    public static func sanitizeLoginCommand(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let forbiddenScalars: Set<UnicodeScalar> = [
            ";", "|", "&", "$", "`", ">", "<", "\n", "\r", "\0",
            "(", ")", "{", "}", "'", "\"", "\\"
        ]
        if trimmed.unicodeScalars.contains(where: { forbiddenScalars.contains($0) }) {
            return nil
        }

        let tokens = trimmed
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .map(String.init)
        guard let executable = tokens.first,
              allowedLoginExecutables.contains(executable) else {
            return nil
        }

        for arg in tokens.dropFirst() {
            let isSafeToken = !arg.isEmpty && arg.unicodeScalars.allSatisfy { scalar in
                guard scalar.isASCII else { return false }
                let v = scalar.value
                let isAlphaNum = (v >= 0x30 && v <= 0x39)
                    || (v >= 0x41 && v <= 0x5A)
                    || (v >= 0x61 && v <= 0x7A)
                if isAlphaNum {
                    return true
                }
                return scalar == "-" || scalar == "_" || scalar == "."
                    || scalar == "/" || scalar == ":" || scalar == "="
            }
            guard isSafeToken else {
                return nil
            }
        }

        return tokens.joined(separator: " ")
    }

    private static func validateSlug(_ raw: String) throws -> String {
        guard !raw.isEmpty,
              !raw.hasPrefix("-"),
              raw.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }) else {
            throw CodexBarConfigError.invalidProviderSlug(raw)
        }
        return raw
    }

    private static func validateOptionValue(_ raw: String, field: String) throws -> String {
        guard !raw.hasPrefix("-"),
              !raw.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            throw CodexBarConfigError.invalidOptionValue(field)
        }
        return raw
    }

    private static func validateSourceMode(_ raw: String) throws -> String {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard allowedSourceModes.contains(normalized) else {
            throw CodexBarConfigError.invalidSourceMode(raw)
        }
        return normalized
    }
}
