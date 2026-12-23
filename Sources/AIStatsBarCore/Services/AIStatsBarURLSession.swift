import Foundation

/// Shared ephemeral `URLSession` configured without persistent URL cache or cookie storage,
/// enforcing HTTPS downgrade protection and cross-origin sensitive header stripping on redirects.
public enum AIStatsBarURLSession {
    private static let safeCrossOriginHeaders: Set<String> = [
        "accept",
        "accept-language",
        "user-agent",
        "cache-control",
        "if-none-match",
        "if-modified-since"
    ]

    private static let redirectDelegate = SecurityRedirectDelegate()

    public static let shared: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration, delegate: redirectDelegate, delegateQueue: nil)
    }()

    /// Validates a proposed HTTP redirect request against scheme downgrade and cross-origin credential leakage.
    internal static func sanitizedRedirectRequest(
        originalRequest: URLRequest?,
        newRequest: URLRequest
    ) -> URLRequest? {
        guard let originalURL = originalRequest?.url,
              let targetURL = newRequest.url,
              let originalScheme = originalURL.scheme?.lowercased(),
              let targetScheme = targetURL.scheme?.lowercased(),
              targetScheme == "https" || targetScheme == "http" else {
            return nil
        }

        // Never downgrade from HTTPS to HTTP.
        if originalScheme == "https" && targetScheme != "https" {
            return nil
        }

        if isSameOrigin(originalURL, targetURL) {
            return newRequest
        }

        // Cross-origin redirect: explicitly remove Authorization, x-api-key, Cookie, and custom auth headers.
        // Note: Assigning `allHTTPHeaderFields` alone on macOS Foundation merges keys instead of deleting omitted ones.
        var sanitized = newRequest
        let keysToInspect = Set((newRequest.allHTTPHeaderFields ?? [:]).keys)
            .union((originalRequest?.allHTTPHeaderFields ?? [:]).keys)
        for key in keysToInspect where !safeCrossOriginHeaders.contains(key.lowercased()) {
            sanitized.setValue(nil, forHTTPHeaderField: key)
        }
        return sanitized
    }

    private static func isSameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let lhsScheme = lhs.scheme?.lowercased(),
              let rhsScheme = rhs.scheme?.lowercased(),
              lhsScheme == rhsScheme,
              let lhsHost = lhs.host?.lowercased(),
              let rhsHost = rhs.host?.lowercased(),
              lhsHost == rhsHost else {
            return false
        }
        return effectivePort(for: lhs, scheme: lhsScheme) == effectivePort(for: rhs, scheme: rhsScheme)
    }

    private static func effectivePort(for url: URL, scheme: String) -> Int? {
        if let port = url.port {
            return port
        }
        switch scheme {
        case "https": return 443
        case "http": return 80
        default: return nil
        }
    }

    private final class SecurityRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(
                AIStatsBarURLSession.sanitizedRedirectRequest(
                    originalRequest: task.originalRequest ?? task.currentRequest,
                    newRequest: request
                )
            )
        }
    }
}
