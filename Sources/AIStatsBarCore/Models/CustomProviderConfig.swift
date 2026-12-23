import Foundation

public enum CustomProviderAuthMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    case apiKey
    case oauthPKCE

    public var id: String { rawValue }

    public var badgeTitle: String {
        switch self {
        case .apiKey: return "API Key"
        case .oauthPKCE: return "OAuth"
        }
    }
}

public enum CustomProviderPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case zai
    case moonshot
    case openRouter
    case deepSeek
    case openAI
    case anthropic
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .zai: return "Z.AI (GLM Coding Plan)"
        case .moonshot: return "Kimi / Moonshot"
        case .openRouter: return "OpenRouter"
        case .deepSeek: return "DeepSeek"
        case .openAI: return "OpenAI API"
        case .anthropic: return "Anthropic API"
        case .custom: return "Custom API"
        }
    }

    public var shortDisplayName: String {
        switch self {
        case .zai: return "Z.AI"
        case .moonshot: return "Kimi"
        case .openRouter: return "OpenRouter"
        case .deepSeek: return "DeepSeek"
        case .openAI: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .custom: return "Custom API"
        }
    }

    public var apiKeyConsoleURL: URL? {
        if let preset = ParametricCatalogStore.shared.activeCatalog.presetOverride(for: self),
           let raw = preset.apiKeyConsoleURL,
           let url = ServiceStatusParser.validatedHTTPSURL(URL(string: raw)) {
            return url
        }
        switch self {
        case .zai: return URL(string: "https://z.ai/manage-apikey/apikey-list")
        case .moonshot: return URL(string: "https://platform.moonshot.ai/console/api-keys")
        case .openRouter: return URL(string: "https://openrouter.ai/settings/keys")
        case .deepSeek: return URL(string: "https://platform.deepseek.com/api_keys")
        case .openAI: return URL(string: "https://platform.openai.com/api-keys")
        case .anthropic: return URL(string: "https://console.anthropic.com/settings/keys")
        case .custom: return nil
        }
    }

    public var defaultKeyPlaceholder: String {
        switch self {
        case .zai: return "Paste Z.AI API key"
        case .moonshot: return "sk-..."
        case .openRouter: return "sk-or-v1-..."
        case .deepSeek: return "sk-..."
        case .openAI: return "sk-proj-..."
        case .anthropic: return "sk-ant-api03-..."
        case .custom: return "Paste API key or token"
        }
    }

    public var defaultProviderID: ProviderID {
        switch self {
        case .zai: return .zai
        case .moonshot: return .moonshot
        case .openRouter: return ProviderID("openrouter")
        case .deepSeek: return ProviderID("deepseek")
        case .openAI: return ProviderID("openai")
        case .anthropic: return ProviderID("anthropic")
        case .custom: return ProviderID("custom")
        }
    }

    public var defaultEndpointURL: String {
        if let preset = ParametricCatalogStore.shared.activeCatalog.presetOverride(for: self),
           !preset.endpointURL.isEmpty {
            return preset.endpointURL
        }
        switch self {
        case .zai: return "https://api.z.ai/api/monitor/usage/quota/limit"
        case .moonshot: return "https://api.moonshot.ai/v1/users/me/balance"
        case .openRouter: return "https://openrouter.ai/api/v1/key"
        case .deepSeek: return "https://api.deepseek.com/user/balance"
        case .openAI: return "https://api.openai.com/v1/models"
        case .anthropic: return "https://api.anthropic.com/v1/models"
        case .custom: return ""
        }
    }

    public var defaultAuthHeaderName: String {
        if let preset = ParametricCatalogStore.shared.activeCatalog.presetOverride(for: self),
           !preset.authHeaderName.isEmpty {
            return preset.authHeaderName
        }
        switch self {
        case .anthropic: return "x-api-key"
        case .zai, .moonshot, .openRouter, .deepSeek, .openAI, .custom: return "Authorization"
        }
    }

    public var defaultAuthPrefix: String {
        if let preset = ParametricCatalogStore.shared.activeCatalog.presetOverride(for: self) {
            return preset.authPrefix
        }
        switch self {
        case .anthropic: return ""
        case .zai, .moonshot, .openRouter, .deepSeek, .openAI, .custom: return "Bearer "
        }
    }

    public var defaultAdditionalHeaders: [String: String] {
        if let preset = ParametricCatalogStore.shared.activeCatalog.presetOverride(for: self) {
            return preset.additionalHeaders
        }
        switch self {
        case .anthropic:
            return ["anthropic-version": "2023-06-01"]
        case .zai, .moonshot, .openRouter, .deepSeek, .openAI, .custom:
            return [:]
        }
    }

    public var helpSummary: String {
        switch self {
        case .zai:
            return "Reads Z.AI / BigModel GLM Coding Plan 5h token & weekly/time limits. (China mainland: use open.bigmodel.cn)"
        case .moonshot:
            return "Reads Moonshot / Kimi Open Platform available, cash, and voucher balances. (China: api.moonshot.cn)"
        case .openRouter:
            return "Reads key credit limits, remaining USD balance, and daily/weekly/monthly spend."
        case .deepSeek:
            return "Reads account balance (total, granted, topped-up) and API availability."
        case .openAI:
            return "Checks live API connectivity and surfaces rate-limit headers if returned."
        case .anthropic:
            return "Checks live API connectivity and surfaces Anthropic rate-limit headers."
        case .custom:
            return "Queries any JSON HTTPS quota endpoint and displays scalar fields or rate windows."
        }
    }
}

/// Non-secret configuration for a user-added API key or OAuth PKCE provider.
/// Actual keys/tokens are always stored in macOS Keychain under `secretKey`.
public struct CustomProviderConfig: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let preset: CustomProviderPreset
    public let providerIDRaw: String
    public let displayName: String
    public let authMethod: CustomProviderAuthMethod
    public let endpointURL: String
    public let authHeaderName: String
    public let authPrefix: String
    public let additionalHeaders: [String: String]
    public let oauthClientID: String?
    public let oauthAuthorizeURL: String?
    public let oauthTokenURL: String?
    public let oauthScopes: String?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        preset: CustomProviderPreset,
        providerIDRaw: String? = nil,
        displayName: String,
        authMethod: CustomProviderAuthMethod,
        endpointURL: String,
        authHeaderName: String = "Authorization",
        authPrefix: String = "Bearer ",
        additionalHeaders: [String: String] = [:],
        oauthClientID: String? = nil,
        oauthAuthorizeURL: String? = nil,
        oauthTokenURL: String? = nil,
        oauthScopes: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.preset = preset
        let resolvedRaw = (providerIDRaw?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? providerIDRaw!
            : preset.defaultProviderID.rawValue
        self.providerIDRaw = resolvedRaw.lowercased()
        self.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.authMethod = authMethod
        self.endpointURL = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.authHeaderName = authHeaderName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.authPrefix = authPrefix
        self.additionalHeaders = additionalHeaders
        self.oauthClientID = oauthClientID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.oauthAuthorizeURL = oauthAuthorizeURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.oauthTokenURL = oauthTokenURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.oauthScopes = oauthScopes?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.createdAt = createdAt
    }

    public var providerID: ProviderID {
        ProviderID(providerIDRaw)
    }

    public var secretKey: String {
        "provider.\(id.uuidString)"
    }

    public var refreshSecretKey: String {
        "provider.\(id.uuidString).refresh"
    }
}
