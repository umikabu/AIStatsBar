import Foundation

/// Authentication and local integration capabilities supported natively by AIStatsBar.
public enum ProviderAuthCapability: String, Hashable, Codable, Sendable {
    case cli
    case oauth
    case apiKey
    case localLogs

    public var badgeTitle: String {
        switch self {
        case .cli: return "CLI"
        case .oauth: return "OAuth"
        case .apiKey: return "API"
        case .localLogs: return "Local"
        }
    }
}

/// Metadata describing a standalone built-in AIStatsBar provider entry.
public struct BuiltInProviderDescriptor: Identifiable, Equatable, Sendable {
    public let id: String
    public let providerID: ProviderID
    public let displayName: String
    public let summary: String
    public let capabilities: [ProviderAuthCapability]
    public let directAPIPreset: CustomProviderPreset?
    public let cliBinaryName: String?
    public let cliLoginCommand: String?
    public let cliInstallAndLoginCommand: String?
    public let cliInstallDocsURL: URL?
    public let localDataRelativePath: String?

    public init(
        id: String,
        providerID: ProviderID,
        displayName: String,
        summary: String,
        capabilities: [ProviderAuthCapability],
        directAPIPreset: CustomProviderPreset? = nil,
        cliBinaryName: String? = nil,
        cliLoginCommand: String? = nil,
        cliInstallAndLoginCommand: String? = nil,
        cliInstallDocsURL: URL? = nil,
        localDataRelativePath: String? = nil
    ) {
        self.id = id
        self.providerID = providerID
        self.displayName = displayName
        self.summary = summary
        self.capabilities = capabilities
        self.directAPIPreset = directAPIPreset
        self.cliBinaryName = cliBinaryName
        self.cliLoginCommand = cliLoginCommand
        self.cliInstallAndLoginCommand = cliInstallAndLoginCommand
        self.cliInstallDocsURL = cliInstallDocsURL
        self.localDataRelativePath = localDataRelativePath
    }
}

/// Detection status of a provider's local CLI or transcript footprint on this Mac.
public struct BuiltInProviderDetection: Equatable, Sendable {
    public let isCLIInstalled: Bool
    public let hasLocalData: Bool

    public init(isCLIInstalled: Bool = false, hasLocalData: Bool = false) {
        self.isCLIInstalled = isCLIInstalled
        self.hasLocalData = hasLocalData
    }

    public var isDetectedLocally: Bool {
        isCLIInstalled || hasLocalData
    }
}

/// Standalone provider catalog and local environment detector independent of CodexBar.
public enum BuiltInProviderCatalog {
    public static let all: [BuiltInProviderDescriptor] = [
        BuiltInProviderDescriptor(
            id: "antigravity",
            providerID: .antigravity,
            displayName: "Antigravity",
            summary: "Direct `agy` CLI quotas (Gemini + Claude & GPT pools) and local session context tracking.",
            capabilities: [.cli, .oauth, .localLogs],
            cliBinaryName: "agy",
            cliLoginCommand: "agy",
            cliInstallAndLoginCommand: nil,
            cliInstallDocsURL: URL(string: "https://antigravity.google"),
            localDataRelativePath: ".gemini/antigravity/brain"
        ),
        BuiltInProviderDescriptor(
            id: "claude",
            providerID: .claude,
            displayName: "Claude",
            summary: "Claude Code local context & compaction tracking, plus direct Anthropic API or optional CodexBar quota import.",
            capabilities: [.cli, .oauth, .localLogs],
            cliBinaryName: "claude",
            cliLoginCommand: "claude",
            localDataRelativePath: ".claude/projects"
        ),
        BuiltInProviderDescriptor(
            id: "codex",
            providerID: .codex,
            displayName: "Codex",
            summary: "Codex CLI local session context & thread tracking, plus direct OpenAI API or optional CodexBar quota import.",
            capabilities: [.cli, .oauth, .localLogs],
            cliBinaryName: "codex",
            cliLoginCommand: "codex login",
            localDataRelativePath: ".codex/sessions"
        ),
        BuiltInProviderDescriptor(
            id: "zai",
            providerID: .zai,
            displayName: "Z.AI",
            summary: "Direct Z.AI / BigModel GLM Coding Plan 5h token & monthly MCP quota via Keychain API key.",
            capabilities: [.apiKey],
            directAPIPreset: .zai
        ),
        BuiltInProviderDescriptor(
            id: "moonshot",
            providerID: .moonshot,
            displayName: "Kimi / Moonshot",
            summary: "Direct Moonshot Open Platform balance & voucher limits via Keychain API key.",
            capabilities: [.apiKey],
            directAPIPreset: .moonshot
        ),
        BuiltInProviderDescriptor(
            id: "openrouter",
            providerID: .openrouter,
            displayName: "OpenRouter",
            summary: "Key credit limits, remaining USD balance, and daily/weekly/monthly spend via Keychain API key.",
            capabilities: [.apiKey],
            directAPIPreset: .openRouter
        ),
        BuiltInProviderDescriptor(
            id: "deepseek",
            providerID: .deepseek,
            displayName: "DeepSeek",
            summary: "Account balance (total, granted, topped-up) and live API status via Keychain API key.",
            capabilities: [.apiKey],
            directAPIPreset: .deepSeek
        ),
        BuiltInProviderDescriptor(
            id: "openai",
            providerID: ProviderID("openai"),
            displayName: "OpenAI API",
            summary: "Direct OpenAI API connectivity and rate-limit header inspection via Keychain API key.",
            capabilities: [.apiKey],
            directAPIPreset: .openAI
        ),
        BuiltInProviderDescriptor(
            id: "anthropic",
            providerID: ProviderID("anthropic"),
            displayName: "Anthropic API",
            summary: "Direct Anthropic API connectivity and rate-limit header inspection via Keychain API key.",
            capabilities: [.apiKey],
            directAPIPreset: .anthropic
        ),
        BuiltInProviderDescriptor(
            id: "gemini",
            providerID: .gemini,
            displayName: "Gemini",
            summary: "Gemini CLI Google OAuth session and custom API/OAuth endpoint support.",
            capabilities: [.cli, .oauth],
            cliBinaryName: "gemini",
            cliLoginCommand: "gemini",
            localDataRelativePath: ".gemini/oauth_creds.json"
        ),
        BuiltInProviderDescriptor(
            id: "vertexai",
            providerID: .vertexai,
            displayName: "Vertex AI",
            summary: "Google Cloud Application Default Credentials (`gcloud`) and custom endpoint support.",
            capabilities: [.cli, .oauth],
            cliBinaryName: "gcloud",
            cliLoginCommand: "gcloud auth application-default login"
        ),
        BuiltInProviderDescriptor(
            id: "copilot",
            providerID: .copilot,
            displayName: "Copilot",
            summary: "GitHub Copilot via Custom OAuth 2.0 PKCE, Direct API, or optional CodexBar import.",
            capabilities: [.oauth, .apiKey]
        ),
        BuiltInProviderDescriptor(
            id: "cursor",
            providerID: .cursor,
            displayName: "Cursor",
            summary: "Track Cursor usage via Custom API / OAuth 2.0 PKCE or optional CodexBar import.",
            capabilities: [.oauth, .apiKey]
        ),
        BuiltInProviderDescriptor(
            id: "windsurf",
            providerID: .windsurf,
            displayName: "Windsurf",
            summary: "Track Windsurf usage via Custom API / OAuth 2.0 PKCE or optional CodexBar import.",
            capabilities: [.oauth, .apiKey]
        ),
        BuiltInProviderDescriptor(
            id: "mistral",
            providerID: .mistral,
            displayName: "Mistral",
            summary: "Connect Mistral API or custom usage endpoint stored securely in macOS Keychain.",
            capabilities: [.apiKey]
        ),
        BuiltInProviderDescriptor(
            id: "perplexity",
            providerID: .perplexity,
            displayName: "Perplexity",
            summary: "Connect Perplexity API or custom usage endpoint stored securely in macOS Keychain.",
            capabilities: [.apiKey]
        ),
        BuiltInProviderDescriptor(
            id: "grok",
            providerID: .grok,
            displayName: "Grok / xAI",
            summary: "Connect xAI / Grok custom API or usage endpoint stored securely in macOS Keychain.",
            capabilities: [.apiKey]
        ),
        BuiltInProviderDescriptor(
            id: "groq",
            providerID: .groq,
            displayName: "Groq",
            summary: "Connect Groq Cloud API or custom usage endpoint stored securely in macOS Keychain.",
            capabilities: [.apiKey]
        ),
        BuiltInProviderDescriptor(
            id: "minimax",
            providerID: .minimax,
            displayName: "MiniMax",
            summary: "Connect MiniMax API or custom usage endpoint stored securely in macOS Keychain.",
            capabilities: [.apiKey]
        ),
        BuiltInProviderDescriptor(
            id: "ollama",
            providerID: .ollama,
            displayName: "Ollama",
            summary: "Local `ollama` CLI detection and local/custom endpoint monitoring.",
            capabilities: [.cli, .apiKey],
            cliBinaryName: "ollama",
            cliLoginCommand: "ollama list",
            localDataRelativePath: ".ollama"
        ),
        BuiltInProviderDescriptor(
            id: "huggingface",
            providerID: .huggingface,
            displayName: "Hugging Face",
            summary: "Connect Hugging Face API or OAuth 2.0 PKCE endpoint stored in macOS Keychain.",
            capabilities: [.oauth, .apiKey]
        ),
        BuiltInProviderDescriptor(
            id: "bedrock",
            providerID: .bedrock,
            displayName: "AWS Bedrock",
            summary: "Connect AWS Bedrock custom proxy endpoint or optional CodexBar import.",
            capabilities: [.apiKey]
        ),
        BuiltInProviderDescriptor(
            id: "vercel",
            providerID: .vercel,
            displayName: "Vercel AI Gateway",
            summary: "Connect Vercel AI Gateway via Custom API or Browser OAuth 2.0 PKCE.",
            capabilities: [.oauth, .apiKey]
        ),
        BuiltInProviderDescriptor(
            id: "v0",
            providerID: .v0,
            displayName: "v0",
            summary: "Connect v0 usage via Custom API or Browser OAuth 2.0 PKCE.",
            capabilities: [.oauth, .apiKey]
        ),
        BuiltInProviderDescriptor(
            id: "custom",
            providerID: ProviderID("custom"),
            displayName: "Custom API / OAuth",
            summary: "Connect any HTTPS JSON quota endpoint or RFC 8252 Browser OAuth 2.0 PKCE provider.",
            capabilities: [.apiKey, .oauth],
            directAPIPreset: .custom
        )
    ]

    public static func descriptor(for providerID: ProviderID) -> BuiltInProviderDescriptor? {
        all.first { $0.providerID == providerID }
    }

    public static func detectLocalEnvironment(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        executableResolver: (String) -> String? = defaultExecutableResolver
    ) -> [ProviderID: BuiltInProviderDetection] {
        let fileManager = FileManager.default
        var results: [ProviderID: BuiltInProviderDetection] = [:]

        for item in all {
            let cliInstalled: Bool
            if let binary = item.cliBinaryName, !binary.isEmpty {
                cliInstalled = executableResolver(binary) != nil
            } else {
                cliInstalled = false
            }

            let hasLocalData: Bool
            if let relPath = item.localDataRelativePath, !relPath.isEmpty {
                let targetURL = homeDirectory.appendingPathComponent(relPath)
                hasLocalData = fileManager.fileExists(atPath: targetURL.path)
            } else {
                hasLocalData = false
            }

            results[item.providerID] = BuiltInProviderDetection(
                isCLIInstalled: cliInstalled,
                hasLocalData: hasLocalData
            )
        }

        return results
    }

    public static func defaultExecutableResolver(_ binaryName: String) -> String? {
        if binaryName == "agy" {
            return AntigravityCLIAdapter.resolveExecutablePath()
        }
        return ProcessRunner.resolveExecutable(named: binaryName)
    }
}
