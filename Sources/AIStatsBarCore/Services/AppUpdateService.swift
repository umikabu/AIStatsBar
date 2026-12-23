import Foundation
import os

public struct AppSemVer: Equatable, Comparable, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?
    public let rawString: String

    public init?(parsing raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let strippedV = (trimmed.hasPrefix("v") || trimmed.hasPrefix("V"))
            ? String(trimmed.dropFirst())
            : trimmed
        guard !strippedV.isEmpty else { return nil }

        let plusParts = strippedV.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        let coreAndPre = String(plusParts[0])
        let dashParts = coreAndPre.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numericString = String(dashParts[0])
        let prereleaseString: String? = dashParts.count > 1 && !dashParts[1].isEmpty
            ? String(dashParts[1])
            : nil

        let numbers = numericString.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(numbers.count) else { return nil }
        var parsed: [Int] = []
        for token in numbers {
            guard let val = Int(token), val >= 0 else { return nil }
            parsed.append(val)
        }

        self.major = parsed[0]
        self.minor = parsed.count > 1 ? parsed[1] : 0
        self.patch = parsed.count > 2 ? parsed[2] : 0
        self.prerelease = prereleaseString
        self.rawString = trimmed
    }

    public var normalizedString: String {
        if let prerelease {
            return "\(major).\(minor).\(patch)-\(prerelease)"
        }
        return "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: AppSemVer, rhs: AppSemVer) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        switch (lhs.prerelease, rhs.prerelease) {
        case (.none, .none):
            return false
        case (.some, .none):
            return true // Pre-release is lower precedence than final release
        case (.none, .some):
            return false
        case (.some(let lPre), .some(let rPre)):
            return comparePrerelease(lPre, rPre) == .orderedAscending
        }
    }

    private static func comparePrerelease(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let lParts = lhs.split(separator: ".")
        let rParts = rhs.split(separator: ".")
        let count = max(lParts.count, rParts.count)

        for idx in 0..<count {
            if idx >= lParts.count { return .orderedAscending }
            if idx >= rParts.count { return .orderedDescending }

            let lPart = String(lParts[idx])
            let rPart = String(rParts[idx])
            switch (Int(lPart), Int(rPart)) {
            case (.some(let li), .some(let ri)):
                if li != ri { return li < ri ? .orderedAscending : .orderedDescending }
            case (.some, .none):
                return .orderedAscending
            case (.none, .some):
                return .orderedDescending
            case (.none, .none):
                let cmp = lPart.compare(rPart)
                if cmp != .orderedSame { return cmp }
            }
        }
        return .orderedSame
    }
}

public struct AppUpdateInfo: Equatable, Sendable {
    public let currentVersion: String
    public let latestVersion: String
    public let releaseTag: String
    public let releaseURL: URL
    public let publishedAt: Date?
    public let releaseNotesSummary: String?
    public let isUpdateAvailable: Bool

    public init(
        currentVersion: String,
        latestVersion: String,
        releaseTag: String,
        releaseURL: URL,
        publishedAt: Date? = nil,
        releaseNotesSummary: String? = nil,
        isUpdateAvailable: Bool
    ) {
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
        self.releaseTag = releaseTag
        self.releaseURL = releaseURL
        self.publishedAt = publishedAt
        self.releaseNotesSummary = releaseNotesSummary
        self.isUpdateAvailable = isUpdateAvailable
    }
}

public enum AppUpdateStatus: Equatable, Sendable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case updateAvailable(AppUpdateInfo)
    case failed(String)
}

public enum AppUpdateError: Error, LocalizedError, Equatable, Sendable {
    case invalidEndpointURL
    case invalidHTTPStatus(Int)
    case payloadTooLarge(Int)
    case invalidPayload(String)
    case unsafeReleaseURL

    public var errorDescription: String? {
        switch self {
        case .invalidEndpointURL:
            return "Update endpoint URL is invalid."
        case .invalidHTTPStatus(let code):
            return "Update check failed (HTTP \(code))."
        case .payloadTooLarge(let bytes):
            return "Release metadata exceeded size limit (\(bytes) bytes)."
        case .invalidPayload(let reason):
            return "Invalid release metadata: \(reason)"
        case .unsafeReleaseURL:
            return "Release URL failed host verification."
        }
    }
}

/// Checks GitHub Releases for newer AIStatsBar versions with strict URL & SemVer validation.
public final class AppUpdateService: Sendable {
    public static let defaultReleasesAPIURL = URL(
        string: "https://api.github.com/repos/umikabu/AIStatsBar/releases/latest"
    )!
    public static let defaultCheckIntervalDays = 15

    private enum DefaultsKey {
        static let lastCheckedAt = "aistatsbar.updates.lastCheckedAt"
    }

    private struct GitHubReleaseDTO: Decodable {
        let tagName: String
        let htmlURL: String
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
        let publishedAt: String?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case body
            case draft
            case prerelease
            case publishedAt = "published_at"
        }
    }

    private static let logger = Logger(subsystem: "com.umikabu.aistatsbar", category: "updates")
    private static let maxPayloadBytes = 1_048_576
    private static let allowedReleaseHosts: Set<String> = ["github.com", "www.github.com"]

    public let currentVersion: String
    private let releasesAPIURL: URL?
    private let fetcher: any CatalogHTTPFetching
    private let defaultsStore: LockedUserDefaults
    private let checkIntervalDays: Int

    public init(
        currentVersion: String? = nil,
        releasesAPIURL: URL? = nil,
        fetcher: any CatalogHTTPFetching = URLSessionCatalogHTTPFetcher(acceptHeader: "application/vnd.github+json"),
        defaults: UserDefaults = .standard,
        checkIntervalDays: Int = AppUpdateService.defaultCheckIntervalDays
    ) {
        self.currentVersion = Self.resolveCurrentVersion(override: currentVersion)
        self.releasesAPIURL = Self.resolveReleasesURL(override: releasesAPIURL)
        self.fetcher = fetcher
        self.defaultsStore = LockedUserDefaults(defaults)
        self.checkIntervalDays = max(1, checkIntervalDays)
    }

    public var lastCheckedAt: Date? {
        defaultsStore.date(forKey: DefaultsKey.lastCheckedAt)
    }

    public func isCheckDue(now: Date = Date()) -> Bool {
        guard let lastChecked = lastCheckedAt else { return true }
        let interval = TimeInterval(checkIntervalDays * 86_400)
        return now.timeIntervalSince(lastChecked) >= interval
    }

    public func checkIfDue(now: Date = Date()) async -> AppUpdateStatus? {
        guard isCheckDue(now: now) else { return nil }
        return await checkNow(now: now)
    }

    public func checkNow(now: Date = Date()) async -> AppUpdateStatus {
        guard let targetURL = releasesAPIURL else {
            return .failed(AppUpdateError.invalidEndpointURL.localizedDescription)
        }

        do {
            let (data, statusCode) = try await fetcher.fetch(url: targetURL, timeout: 15)
            guard (200..<300).contains(statusCode) else {
                if statusCode == 404 {
                    // Repository may not have a published release yet.
                    defaultsStore.set(now, forKey: DefaultsKey.lastCheckedAt)
                    return .upToDate(checkedAt: now)
                }
                throw AppUpdateError.invalidHTTPStatus(statusCode)
            }
            guard data.count <= Self.maxPayloadBytes else {
                throw AppUpdateError.payloadTooLarge(data.count)
            }

            let dto: GitHubReleaseDTO
            do {
                dto = try JSONDecoder().decode(GitHubReleaseDTO.self, from: data)
            } catch {
                throw AppUpdateError.invalidPayload(error.localizedDescription)
            }

            if dto.draft == true || dto.prerelease == true {
                defaultsStore.set(now, forKey: DefaultsKey.lastCheckedAt)
                return .upToDate(checkedAt: now)
            }

            guard let validatedURL = ServiceStatusParser.validatedHTTPSURL(URL(string: dto.htmlURL)),
                  let host = validatedURL.host?.lowercased(),
                  Self.allowedReleaseHosts.contains(host) else {
                throw AppUpdateError.unsafeReleaseURL
            }

            guard let latestVer = AppSemVer(parsing: dto.tagName),
                  let currentVer = AppSemVer(parsing: currentVersion) else {
                throw AppUpdateError.invalidPayload("Unparseable semantic version.")
            }

            defaultsStore.set(now, forKey: DefaultsKey.lastCheckedAt)

            let updateAvailable = latestVer > currentVer
            if updateAvailable {
                let summary = Self.summarizeReleaseNotes(dto.body)
                let info = AppUpdateInfo(
                    currentVersion: currentVer.normalizedString,
                    latestVersion: latestVer.normalizedString,
                    releaseTag: dto.tagName,
                    releaseURL: validatedURL,
                    publishedAt: QuotaFormatter.parseISO8601Date(dto.publishedAt),
                    releaseNotesSummary: summary,
                    isUpdateAvailable: true
                )
                return .updateAvailable(info)
            }

            return .upToDate(checkedAt: now)
        } catch {
            Self.logger.error("App update check failed: \(error.localizedDescription, privacy: .private)")
            return .failed(error.localizedDescription)
        }
    }

    private static func resolveCurrentVersion(override: String?) -> String {
        if let override {
            let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if let tag = Bundle.main.infoDictionary?["AIStatsBarReleaseTag"] as? String {
            let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
            let trimmed = short.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return "1.0.0"
    }

    private static func resolveReleasesURL(override: URL?) -> URL? {
        if let override {
            return ServiceStatusParser.validatedHTTPSURL(override)
        }
        if let raw = Bundle.main.infoDictionary?["AIStatsBarReleasesAPIURL"] as? String,
           let parsed = ServiceStatusParser.validatedHTTPSURL(URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines))) {
            return parsed
        }
        return ServiceStatusParser.validatedHTTPSURL(defaultReleasesAPIURL)
    }

    private static func summarizeReleaseNotes(_ body: String?) -> String? {
        guard let body else { return nil }
        let lines = body
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        guard !lines.isEmpty else { return nil }
        let joined = lines.prefix(3).joined(separator: " ")
        if joined.count <= 180 {
            return joined
        }
        return String(joined.prefix(177)) + "…"
    }
}
