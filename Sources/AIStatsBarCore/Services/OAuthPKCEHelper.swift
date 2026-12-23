import CryptoKit
import Foundation
import Network
import os
import Security

public enum OAuthPKCEError: Error, LocalizedError, Equatable, Sendable {
    case invalidURL(String)
    case listenerFailed(String)
    case timedOut
    case stateMismatch
    case authorizationError(String)
    case missingAuthorizationCode
    case tokenExchangeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "Invalid OAuth URL: \(url)"
        case .listenerFailed(let reason):
            return "Failed to start local OAuth callback listener: \(reason)"
        case .timedOut:
            return "OAuth sign-in timed out before completing in browser."
        case .stateMismatch:
            return "OAuth callback state validation failed."
        case .authorizationError(let message):
            return "OAuth authorization rejected: \(message)"
        case .missingAuthorizationCode:
            return "OAuth callback did not contain an authorization code."
        case .tokenExchangeFailed(let reason):
            return "OAuth token exchange failed: \(reason)"
        }
    }
}

public struct OAuthTokenResponse: Codable, Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String?
    public let expiresIn: Int?
    public let tokenType: String?
    public let scope: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case tokenType = "token_type"
        case scope
    }

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        expiresIn: Int? = nil,
        tokenType: String? = nil,
        scope: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresIn = expiresIn
        self.tokenType = tokenType
        self.scope = scope
    }
}

/// Pure RFC 7636 PKCE & OAuth URL helpers.
public enum OAuthPKCEHelper {
    public static func generateCodeVerifier(byteCount: Int = 32) -> String {
        let count = max(32, byteCount)
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status == errSecSuccess {
            return base64URLEncode(Data(bytes))
        }
        var rng = SystemRandomNumberGenerator()
        for idx in bytes.indices {
            bytes[idx] = UInt8.random(in: .min ... .max, using: &rng)
        }
        return base64URLEncode(Data(bytes))
    }

    private static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let lhsBytes = Array(lhs.utf8)
        let rhsBytes = Array(rhs.utf8)
        guard lhsBytes.count == rhsBytes.count else {
            return false
        }
        var diff: UInt8 = 0
        for (a, b) in zip(lhsBytes, rhsBytes) {
            diff |= (a ^ b)
        }
        return diff == 0
    }

    public static func generateState() -> String {
        generateCodeVerifier(byteCount: 24)
    }

    public static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    public static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func buildAuthorizationURL(
        authorizeEndpoint: String,
        clientID: String,
        redirectURI: String,
        scopes: String?,
        codeChallenge: String,
        state: String
    ) throws -> URL {
        guard var components = URLComponents(string: authorizeEndpoint),
              components.scheme?.lowercased() == "https",
              let host = components.host,
              !host.isEmpty,
              components.user == nil,
              components.password == nil else {
            throw OAuthPKCEError.invalidURL(authorizeEndpoint)
        }

        var items = components.queryItems ?? []
        items.append(contentsOf: [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state)
        ])

        if let trimmedScopes = scopes?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedScopes.isEmpty {
            items.append(URLQueryItem(name: "scope", value: trimmedScopes))
        }

        components.queryItems = items
        guard let url = components.url else {
            throw OAuthPKCEError.invalidURL(authorizeEndpoint)
        }
        return url
    }

    public static func parseCallbackURL(_ url: URL, expectedState: String) throws -> String {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw OAuthPKCEError.missingAuthorizationCode
        }
        let items = components.queryItems ?? []
        let queryMap = Dictionary(items.compactMap { item -> (String, String)? in
            guard let value = item.value else { return nil }
            return (item.name, value)
        }, uniquingKeysWith: { first, _ in first })

        guard let returnedState = queryMap["state"],
              constantTimeEquals(returnedState, expectedState) else {
            throw OAuthPKCEError.stateMismatch
        }

        if let error = queryMap["error"] {
            let description = queryMap["error_description"] ?? error
            throw OAuthPKCEError.authorizationError(description)
        }

        guard let code = queryMap["code"], !code.isEmpty else {
            throw OAuthPKCEError.missingAuthorizationCode
        }
        return code
    }
}

/// RFC 8252 loopback HTTP callback listener & OAuth 2.0 PKCE token exchanger.
public final class LoopbackOAuthAuthenticator: Sendable {
    private final class SessionBox: @unchecked Sendable {
        struct State {
            var listener: NWListener?
            var timeoutTask: Task<Void, Never>?
            var isCompleted = false
            var callbackContinuation: CheckedContinuation<URL, Error>?
            var earlyCallbackOutcome: Result<URL, Error>?
        }

        let lock = OSAllocatedUnfairLock(initialState: State())
    }

    private let session: URLSession

    public init(session: URLSession = AIStatsBarURLSession.shared) {
        self.session = session
    }

    /// Starts an ephemeral loopback HTTP listener on `127.0.0.1`, opens the authorization URL
    /// via `openBrowser`, waits for the redirect callback, and exchanges the code for tokens.
    public func authenticate(
        authorizeEndpoint: String,
        tokenEndpoint: String,
        clientID: String,
        scopes: String?,
        timeoutSeconds: TimeInterval = 90,
        openBrowser: @escaping @Sendable (URL) async -> Void
    ) async throws -> OAuthTokenResponse {
        let verifier = OAuthPKCEHelper.generateCodeVerifier()
        let challenge = OAuthPKCEHelper.codeChallenge(for: verifier)
        let state = OAuthPKCEHelper.generateState()

        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: params, on: .any)

        let box = SessionBox()
        box.lock.withLock { $0.listener = listener }

        let port = try await startAndAwaitPort(listener: listener)
        let redirectURI = "http://127.0.0.1:\(port)/callback"

        let authURL = try OAuthPKCEHelper.buildAuthorizationURL(
            authorizeEndpoint: authorizeEndpoint,
            clientID: clientID,
            redirectURI: redirectURI,
            scopes: scopes,
            codeChallenge: challenge,
            state: state
        )

        let finishCallback: @Sendable (Result<URL, Error>) -> Void = { outcome in
            let action: (CheckedContinuation<URL, Error>?, Task<Void, Never>?, NWListener?) = box.lock.withLock { st in
                guard !st.isCompleted else { return (nil, nil, nil) }
                st.isCompleted = true
                let timer = st.timeoutTask
                st.timeoutTask = nil
                let activeListener = st.listener
                st.listener = nil
                if let cont = st.callbackContinuation {
                    st.callbackContinuation = nil
                    return (cont, timer, activeListener)
                }
                st.earlyCallbackOutcome = outcome
                return (nil, timer, activeListener)
            }

            action.1?.cancel()
            action.2?.cancel()
            if let cont = action.0 {
                switch outcome {
                case .success(let url):
                    cont.resume(returning: url)
                case .failure(let error):
                    cont.resume(throwing: error)
                }
            }
        }

        listener.newConnectionHandler = { connection in
            connection.start(queue: DispatchQueue.global(qos: .userInitiated))
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, error in
                if error != nil {
                    connection.cancel()
                    return
                }

                guard let data,
                      let requestText = String(data: data, encoding: .utf8),
                      let firstLine = requestText.split(whereSeparator: \.isNewline).first else {
                    connection.cancel()
                    return
                }

                let parts = firstLine.split(separator: " ")
                guard parts.count >= 2, parts[0] == "GET" else {
                    let response = "HTTP/1.1 405 Method Not Allowed\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                    return
                }

                let path = String(parts[1])
                guard path == "/callback" || path.hasPrefix("/callback?") else {
                    let response = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                    return
                }

                guard let callbackURL = URL(string: "http://127.0.0.1:\(port)\(path)") else {
                    Self.sendHTMLResponse(
                        on: connection,
                        statusLine: "HTTP/1.1 400 Bad Request",
                        title: "Authorization Failed",
                        message: "Authorization did not complete. Return to AIStatsBar."
                    )
                    finishCallback(.failure(OAuthPKCEError.missingAuthorizationCode))
                    return
                }

                do {
                    _ = try OAuthPKCEHelper.parseCallbackURL(callbackURL, expectedState: state)
                    Self.sendHTMLResponse(
                        on: connection,
                        statusLine: "HTTP/1.1 200 OK",
                        title: "Connected to AIStatsBar",
                        message: "Authorization complete. You may close this browser tab."
                    )
                    finishCallback(.success(callbackURL))
                } catch OAuthPKCEError.stateMismatch {
                    // Reject forged or mismatched state without terminating the legitimate sign-in listener.
                    Self.sendHTMLResponse(
                        on: connection,
                        statusLine: "HTTP/1.1 400 Bad Request",
                        title: "Authorization Failed",
                        message: "Authorization failed: state mismatch."
                    )
                } catch {
                    Self.sendHTMLResponse(
                        on: connection,
                        statusLine: "HTTP/1.1 400 Bad Request",
                        title: "Authorization Failed",
                        message: "Authorization did not complete. Return to AIStatsBar."
                    )
                    finishCallback(.failure(error))
                }
            }
        }

        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(10, timeoutSeconds) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            finishCallback(.failure(OAuthPKCEError.timedOut))
        }
        box.lock.withLock { $0.timeoutTask = timeoutTask }

        await openBrowser(authURL)

        let callbackURL = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let early: Result<URL, Error>? = box.lock.withLock { st in
                    if let outcome = st.earlyCallbackOutcome {
                        st.earlyCallbackOutcome = nil
                        return outcome
                    }
                    st.callbackContinuation = continuation
                    return nil
                }
                if let early {
                    switch early {
                    case .success(let url): continuation.resume(returning: url)
                    case .failure(let err): continuation.resume(throwing: err)
                    }
                }
            }
        } onCancel: {
            finishCallback(.failure(CancellationError()))
        }

        let code = try OAuthPKCEHelper.parseCallbackURL(callbackURL, expectedState: state)
        return try await exchangeCodeForToken(
            tokenEndpoint: tokenEndpoint,
            clientID: clientID,
            code: code,
            codeVerifier: verifier,
            redirectURI: redirectURI
        )
    }

    public func exchangeCodeForToken(
        tokenEndpoint: String,
        clientID: String,
        code: String,
        codeVerifier: String,
        redirectURI: String
    ) async throws -> OAuthTokenResponse {
        guard let url = URL(string: tokenEndpoint),
              url.scheme?.lowercased() == "https",
              let host = url.host,
              !host.isEmpty,
              url.user == nil,
              url.password == nil else {
            throw OAuthPKCEError.invalidURL(tokenEndpoint)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "code_verifier", value: codeVerifier),
            URLQueryItem(name: "redirect_uri", value: redirectURI)
        ]
        request.httpBody = Data((components.percentEncodedQuery ?? "").utf8)

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw OAuthPKCEError.tokenExchangeFailed("Non-HTTP response received.")
        }
        guard data.count <= 1_048_576 else {
            throw OAuthPKCEError.tokenExchangeFailed("Token response exceeded 1 MB limit.")
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            let rawBody = String(data: data, encoding: .utf8) ?? ""
            let collapsed = rawBody
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw OAuthPKCEError.tokenExchangeFailed("HTTP \(httpResponse.statusCode): \(String(collapsed.prefix(200)))")
        }

        do {
            return try JSONDecoder().decode(OAuthTokenResponse.self, from: data)
        } catch {
            throw OAuthPKCEError.tokenExchangeFailed(error.localizedDescription)
        }
    }

    private static func sendHTMLResponse(
        on connection: NWConnection,
        statusLine: String,
        title: String,
        message: String
    ) {
        let html = """
        <!doctype html><html><body style="font-family:-apple-system,sans-serif;padding:32px;">
        <h3>\(title)</h3>
        <p>\(message)</p>
        </body></html>
        """
        let headers = [
            statusLine,
            "Content-Type: text/html; charset=utf-8",
            "Content-Length: \(html.utf8.count)",
            "Cache-Control: no-store",
            "X-Content-Type-Options: nosniff",
            "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'",
            "Connection: close"
        ].joined(separator: "\r\n")
        let payload = "\(headers)\r\n\r\n\(html)"
        connection.send(content: Data(payload.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func startAndAwaitPort(listener: NWListener) async throws -> UInt16 {
        final class PortBox: @unchecked Sendable {
            let lock = OSAllocatedUnfairLock(initialState: (done: false, continuation: CheckedContinuation<UInt16, Error>?.none))
        }
        let portBox = PortBox()

        let complete: @Sendable (Result<UInt16, Error>) -> Void = { result in
            let cont = portBox.lock.withLock { st -> CheckedContinuation<UInt16, Error>? in
                guard !st.done else { return nil }
                st.done = true
                let c = st.continuation
                st.continuation = nil
                return c
            }
            if let cont {
                switch result {
                case .success(let port): cont.resume(returning: port)
                case .failure(let err): cont.resume(throwing: err)
                }
            }
        }

        return try await withCheckedThrowingContinuation { continuation in
            portBox.lock.withLock { $0.continuation = continuation }
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let port = listener.port?.rawValue, port > 0 {
                        complete(.success(port))
                    } else {
                        complete(.failure(OAuthPKCEError.listenerFailed("OS assigned invalid port.")))
                    }
                case .failed(let error):
                    complete(.failure(OAuthPKCEError.listenerFailed(error.localizedDescription)))
                case .cancelled:
                    complete(.failure(OAuthPKCEError.listenerFailed("Listener cancelled before binding.")))
                default:
                    break
                }
            }
            listener.start(queue: DispatchQueue.global(qos: .userInitiated))
        }
    }
}
