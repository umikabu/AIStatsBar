import Foundation

/// An API key found in CodexBar's settings that AIStatsBar can query on its own.
public struct CodexBarImportCandidate: Identifiable, Equatable, Sendable {
    public let preset: CustomProviderPreset
    public let apiKey: String
    public let endpointURL: String

    public var id: String { preset.rawValue }

    public func makeConfig() -> CustomProviderConfig {
        CustomProviderConfig(
            preset: preset,
            displayName: preset.displayName,
            authMethod: .apiKey,
            endpointURL: endpointURL,
            authHeaderName: preset.defaultAuthHeaderName,
            authPrefix: preset.defaultAuthPrefix,
            additionalHeaders: preset.defaultAdditionalHeaders
        )
    }
}

/// One-time setup helper that copies API keys out of CodexBar's config file.
/// It only reads that file: CodexBar is never launched, changed, or needed afterwards.
public struct CodexBarImportService: Sendable {
    private struct ConfigDTO: Decodable {
        struct ProviderDTO: Decodable {
            let id: String?
            let apiKey: String?
            let region: String?
        }
        let providers: [ProviderDTO]?
    }

    private static let presetsBySlug: [String: CustomProviderPreset] = [
        "zai": .zai,
        "moonshot": .moonshot,
        "openrouter": .openRouter,
        "deepseek": .deepSeek,
        "openai": .openAI
    ]

    private let configURL: URL

    public init(
        configURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codexbar/config.json")
    ) {
        self.configURL = configURL
    }

    public var hasConfig: Bool {
        FileManager.default.isReadableFile(atPath: configURL.path)
    }

    public func candidates() -> [CodexBarImportCandidate] {
        guard let data = try? Data(contentsOf: configURL),
              let config = try? JSONDecoder().decode(ConfigDTO.self, from: data) else {
            return []
        }
        return (config.providers ?? []).compactMap { provider in
            guard let slug = provider.id?.lowercased(),
                  let preset = Self.presetsBySlug[slug],
                  let key = provider.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !key.isEmpty else {
                return nil
            }
            var endpoint = preset.defaultEndpointURL
            let region = provider.region?.lowercased() ?? ""
            if region.contains("cn") || region.contains("china") {
                endpoint = endpoint
                    .replacingOccurrences(of: "api.z.ai", with: "open.bigmodel.cn")
                    .replacingOccurrences(of: "api.moonshot.ai", with: "api.moonshot.cn")
            }
            return CodexBarImportCandidate(preset: preset, apiKey: key, endpointURL: endpoint)
        }
    }
}
