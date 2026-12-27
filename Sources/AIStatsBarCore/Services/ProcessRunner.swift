import Foundation
import os

/// Captured output from an external CLI process.
public struct ProcessOutput: Sendable, Equatable {
    public let stdout: Data
    public let stderr: Data
    public let exitCode: Int32

    public init(stdout: Data, stderr: Data, exitCode: Int32) {
        self.stdout = stdout
        self.stderr = stderr
        self.exitCode = exitCode
    }

    public var utf8Stdout: String {
        String(data: stdout, encoding: .utf8) ?? ""
    }

    public var utf8Stderr: String {
        String(data: stderr, encoding: .utf8) ?? ""
    }
}

/// Errors emitted when launching or waiting on a subprocess.
public enum ProcessRunnerError: Error, LocalizedError, Equatable, Sendable {
    case executableNotFound(String)
    case launchFailed(String)
    case timedOut(command: String, timeoutSeconds: TimeInterval)
    case nonZeroExit(command: String, exitCode: Int32, stderr: String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .executableNotFound(let path):
            return "Executable not found or not executable: \(path)"
        case .launchFailed(let message):
            return "Failed to launch process: \(message)"
        case .timedOut(let command, let timeoutSeconds):
            return "Command '\(command)' timed out after \(Int(timeoutSeconds))s"
        case .nonZeroExit(let command, let exitCode, let stderr):
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty
                ? "Command '\(command)' exited with code \(exitCode)"
                : "Command '\(command)' exited with code \(exitCode): \(detail)"
        case .cancelled:
            return "Process execution was cancelled"
        }
    }
}

/// Abstraction over subprocess invocation to enable unit testing without shelling out.
public protocol ProcessRunning: Sendable {
    func run(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?,
        standardInput: Data?,
        timeout: TimeInterval
    ) async throws -> ProcessOutput
}

public extension ProcessRunning {
    func run(
        executablePath: String,
        arguments: [String] = [],
        environment: [String: String]? = nil,
        timeout: TimeInterval = 20
    ) async throws -> ProcessOutput {
        try await run(
            executablePath: executablePath,
            arguments: arguments,
            environment: environment,
            standardInput: nil,
            timeout: timeout
        )
    }
}

/// Subprocess invocation for line-based request/response servers (e.g. `codex app-server`) that exit
/// as soon as stdin closes, so stdin has to stay open until every awaited reply has arrived.
public protocol InteractiveProcessRunning: Sendable {
    /// Writes `standardInput`, keeps stdin open, and terminates the process once `isComplete`
    /// accepts the stdout collected so far.
    func runUntilComplete(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?,
        standardInput: Data,
        timeout: TimeInterval,
        isComplete: @escaping @Sendable (Data) -> Bool
    ) async throws -> ProcessOutput
}

/// Timeout-safe and cancellation-safe async subprocess runner using Foundation `Process`.
public final class ProcessRunner: ProcessRunning, InteractiveProcessRunning {
    private struct ExecutionState: Sendable {
        var stdoutData = Data()
        var stderrData = Data()
        var stdoutEOF = false
        var stderrEOF = false
        var terminated = false
        var exitCode: Int32 = -1
        var isCompleted = false
        var earlyOutcome: Outcome?
        var continuation: CheckedContinuation<ProcessOutput, Error>?
        var timeoutTask: Task<Void, Never>?
        var postTerminationDrainTask: Task<Void, Never>?
    }

    private enum Outcome: Sendable {
        case success(ProcessOutput)
        case failure(ProcessRunnerError)
    }

    private struct CachedEnvironmentEntry: Sendable {
        let expiresAt: Date
        let env: [String: String]
    }

    private struct ExecutableCacheKey: Hashable, Sendable {
        let name: String
        let preferredPaths: [String]
        let pathValue: String
    }

    private struct CachedExecutableEntry: Sendable {
        let expiresAt: Date
        let resolvedPath: String?
    }

    private static let ephemeralAgentSessionKeys: Set<String> = [
        "ANTIGRAVITY_AGENT",
        "ANTIGRAVITY_AGENTAPI_EXE",
        "ANTIGRAVITY_APP_DATA_DIR",
        "ANTIGRAVITY_CONVERSATION_ID",
        "ANTIGRAVITY_CSRF_TOKEN",
        "ANTIGRAVITY_LS_ADDRESS",
        "ANTIGRAVITY_LS_VERSION",
        "ANTIGRAVITY_PROJECT_ID",
        "ANTIGRAVITY_SOURCE_METADATA",
        "ANTIGRAVITY_TRAJECTORY_ID",
        "AGY_REQUIRE_AUTHENTICATED_UI_BOOTSTRAP"
    ]

    private static let caCertificateKeys: Set<String> = [
        "SSL_CERT_FILE",
        "CURL_CA_BUNDLE",
        "NODE_EXTRA_CA_CERTS",
        "GIT_SSL_CAINFO",
        "PIP_CERT",
        "AWS_CA_BUNDLE",
        "REQUESTS_CA_BUNDLE",
        "GRPC_DEFAULT_SSL_ROOTS_FILE_PATH"
    ]

    private static let proxyURLKeys: Set<String> = [
        "HTTP_PROXY",
        "http_proxy",
        "HTTPS_PROXY",
        "https_proxy",
        "ALL_PROXY",
        "all_proxy",
        "GRPC_PROXY",
        "grpc_proxy"
    ]

    private static let noProxyKeys: Set<String> = [
        "NO_PROXY",
        "no_proxy"
    ]

    private static let defaultEnvironmentCacheLock = OSAllocatedUnfairLock<CachedEnvironmentEntry?>(initialState: nil)
    private static let executableCacheLock = OSAllocatedUnfairLock<[ExecutableCacheKey: CachedExecutableEntry]>(initialState: [:])

    public init() {}

    /// Standard macOS PATH including Homebrew and user-local bin directories for GUI launches (cached for 60s).
    public static func defaultEnvironment() -> [String: String] {
        let now = Date()
        if let cached = defaultEnvironmentCacheLock.withLock({ $0 }), cached.expiresAt > now {
            return cached.env
        }
        let computed = autoreleasepool {
            buildDefaultEnvironment(
                base: ProcessInfo.processInfo.environment,
                fileExists: { FileManager.default.isReadableFile(atPath: $0) }
            )
        }
        defaultEnvironmentCacheLock.withLock {
            $0 = CachedEnvironmentEntry(expiresAt: now.addingTimeInterval(60), env: computed)
        }
        return computed
    }

    /// Standard macOS PATH including Homebrew and user-local bin directories for an explicit base environment.
    public static func defaultEnvironment(
        base: [String: String]
    ) -> [String: String] {
        defaultEnvironment(
            base: base,
            fileExists: { FileManager.default.isReadableFile(atPath: $0) }
        )
    }

    internal static func defaultEnvironment(
        base: [String: String],
        fileExists: (String) -> Bool
    ) -> [String: String] {
        buildDefaultEnvironment(base: base, fileExists: fileExists)
    }

    /// Returns `true` when any HTTP/HTTPS/ALL/gRPC proxy variable in `environment` has a non-empty value.
    public static func hasProxyEnvironment(_ environment: [String: String]) -> Bool {
        proxyURLKeys.contains { key in
            guard let value = environment[key] else { return false }
            return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// Returns a copy of `environment` with proxy and CA override variables removed for direct connections.
    public static func removingProxyEnvironment(from environment: [String: String]) -> [String: String] {
        var stripped = environment
        for key in proxyURLKeys.union(noProxyKeys).union(caCertificateKeys) {
            stripped.removeValue(forKey: key)
        }
        return stripped
    }

    private static func buildDefaultEnvironment(
        base: [String: String],
        fileExists: (String) -> Bool
    ) -> [String: String] {
        var env = sanitizeInheritedEnvironment(base, fileExists: fileExists)
        let home = NSHomeDirectory()
        if env["HOME"]?.isEmpty ?? true {
            env["HOME"] = home
        }
        let nvmRoot = "\(home)/.nvm/versions/node"
        var nvmBinPaths: [String] = []
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: nvmRoot) {
            let sortedVersions = entries
                .filter { !$0.hasPrefix(".") }
                .sorted { $0.localizedStandardCompare($1) == .orderedDescending }
            for version in sortedVersions {
                let binPath = "\(nvmRoot)/\(version)/bin"
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: binPath, isDirectory: &isDir), isDir.boolValue {
                    nvmBinPaths.append(binPath)
                    break
                }
            }
        }

        let preferredPaths = [
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.claude/local",
            "\(home)/.bun/bin",
            "\(home)/.volta/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.fnm/current/bin",
            "\(home)/.mise/shims",
            "\(home)/.asdf/shims"
        ] + nvmBinPaths + [
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]

        let existingParts = (env["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        var merged: [String] = []
        for component in preferredPaths + existingParts where !component.isEmpty {
            if !merged.contains(component) {
                merged.append(component)
            }
        }
        env["PATH"] = merged.joined(separator: ":")
        return env
    }

    private static func sanitizeInheritedEnvironment(
        _ base: [String: String],
        fileExists: (String) -> Bool
    ) -> [String: String] {
        var env = base

        let hasAgentSessionMarker = base.keys.contains { ephemeralAgentSessionKeys.contains($0) }
        let hasEphemeralProxyCert = caCertificateKeys.contains { key in
            base[key].map(isEphemeralTempProxyCertPath) == true
        }
        let isEphemeralAgentProxy = hasAgentSessionMarker || hasEphemeralProxyCert

        for key in ephemeralAgentSessionKeys {
            env.removeValue(forKey: key)
        }

        for key in caCertificateKeys {
            guard let rawPath = env[key] else { continue }
            let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty ||
                isEphemeralAgentProxy ||
                isEphemeralTempProxyCertPath(trimmed) ||
                !fileExists(trimmed) {
                env.removeValue(forKey: key)
            }
        }

        if isEphemeralAgentProxy {
            var removedAnyLoopbackProxy = false
            for key in proxyURLKeys {
                if let rawValue = env[key], isLoopbackProxyURL(rawValue) {
                    env.removeValue(forKey: key)
                    removedAnyLoopbackProxy = true
                }
            }
            if removedAnyLoopbackProxy && !hasProxyEnvironment(env) {
                for key in noProxyKeys {
                    env.removeValue(forKey: key)
                }
            }
        }

        return env
    }

    private static func isEphemeralTempProxyCertPath(_ rawPath: String) -> Bool {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let fileName = URL(fileURLWithPath: trimmed).lastPathComponent.lowercased()
        guard fileName.hasPrefix("proxy_cert_"),
              fileName.hasSuffix(".pem") || fileName.hasSuffix(".crt") else {
            return false
        }
        let tempRoots = [
            "/var/folders/",
            "/private/var/folders/",
            "/tmp/",
            "/private/tmp/",
            NSTemporaryDirectory()
        ]
        return tempRoots.contains { trimmed.hasPrefix($0) }
    }

    private static func isLoopbackProxyURL(_ rawValue: String) -> Bool {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let normalized = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard let parsed = URL(string: normalized), var host = parsed.host?.lowercased() else {
            return false
        }
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasPrefix("127.")
    }

    /// Searches standard paths and `PATH` for an executable binary (cached for 30s per search parameters).
    public static func resolveExecutable(
        named name: String,
        preferredPaths: [String] = [],
        environment: [String: String] = defaultEnvironment()
    ) -> String? {
        let now = Date()
        let pathValue = environment["PATH"] ?? ""
        let cacheKey = ExecutableCacheKey(name: name, preferredPaths: preferredPaths, pathValue: pathValue)
        if let cached = executableCacheLock.withLock({ $0[cacheKey] }), cached.expiresAt > now {
            return cached.resolvedPath
        }

        let fileManager = FileManager.default
        var resolved: String?
        for path in preferredPaths where fileManager.isExecutableFile(atPath: path) {
            resolved = path
            break
        }

        if resolved == nil {
            let pathComponents = pathValue
                .split(separator: ":")
                .map(String.init)
            for directory in pathComponents {
                let candidate = URL(fileURLWithPath: directory).appendingPathComponent(name).path
                if fileManager.isExecutableFile(atPath: candidate) {
                    resolved = candidate
                    break
                }
            }
        }

        let resolvedPath = resolved
        executableCacheLock.withLock { cache in
            cache[cacheKey] = CachedExecutableEntry(expiresAt: now.addingTimeInterval(30), resolvedPath: resolvedPath)
            if cache.count > 64 {
                let ordered = cache.sorted { $0.value.expiresAt > $1.value.expiresAt }
                cache = Dictionary(uniqueKeysWithValues: ordered.prefix(64).map { ($0.key, $0.value) })
            }
        }
        return resolvedPath
    }

    public func run(
        executablePath: String,
        arguments: [String] = [],
        environment: [String: String]? = nil,
        standardInput: Data? = nil,
        timeout: TimeInterval = 20
    ) async throws -> ProcessOutput {
        try await execute(
            executablePath: executablePath,
            arguments: arguments,
            environment: environment,
            standardInput: standardInput,
            timeout: timeout,
            isComplete: nil
        )
    }

    public func runUntilComplete(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?,
        standardInput: Data,
        timeout: TimeInterval,
        isComplete: @escaping @Sendable (Data) -> Bool
    ) async throws -> ProcessOutput {
        try await execute(
            executablePath: executablePath,
            arguments: arguments,
            environment: environment,
            standardInput: standardInput,
            timeout: timeout,
            isComplete: isComplete
        )
    }

    private func execute(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?,
        standardInput: Data?,
        timeout: TimeInterval,
        isComplete: (@Sendable (Data) -> Bool)?
    ) async throws -> ProcessOutput {
        if Task.isCancelled {
            throw ProcessRunnerError.cancelled
        }

        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            throw ProcessRunnerError.executableNotFound(executablePath)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.environment = environment ?? Self.defaultEnvironment()
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser

        let stdinPipe: Pipe? = standardInput == nil ? nil : Pipe()
        if let stdinPipe {
            // A child that exits before reading must surface as EPIPE, not kill this app with SIGPIPE.
            _ = fcntl(stdinPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            process.standardInput = stdinPipe
        } else {
            process.standardInput = FileHandle.nullDevice
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stateLock = OSAllocatedUnfairLock(initialState: ExecutionState())
        let commandName = URL(fileURLWithPath: executablePath).lastPathComponent

        let finishWithOutcome: @Sendable (Outcome) -> Void = { outcome in
            let action: (CheckedContinuation<ProcessOutput, Error>?, Task<Void, Never>?, Task<Void, Never>?) = stateLock.withLock { state in
                guard !state.isCompleted else {
                    return (nil, nil, nil)
                }
                state.isCompleted = true
                let task = state.timeoutTask
                state.timeoutTask = nil
                let drainTask = state.postTerminationDrainTask
                state.postTerminationDrainTask = nil

                if let continuation = state.continuation {
                    state.continuation = nil
                    return (continuation, task, drainTask)
                }
                state.earlyOutcome = outcome
                return (nil, task, drainTask)
            }

            action.1?.cancel()
            action.2?.cancel()
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            try? stdoutPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForReading.close()

            if let continuation = action.0 {
                switch outcome {
                case .success(let output):
                    continuation.resume(returning: output)
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
        }

        let tryCompleteNormalExit: @Sendable () -> Void = {
            let maybeOutput: ProcessOutput? = stateLock.withLock { state in
                guard !state.isCompleted,
                      state.terminated,
                      state.stdoutEOF,
                      state.stderrEOF else {
                    return nil
                }
                return ProcessOutput(
                    stdout: state.stdoutData,
                    stderr: state.stderrData,
                    exitCode: state.exitCode
                )
            }
            if let output = maybeOutput {
                finishWithOutcome(.success(output))
            }
        }

        let maxStdoutBytes = 16 * 1024 * 1024
        let maxStderrBytes = 2 * 1024 * 1024

        // Drain stdout/stderr asynchronously before termination to avoid pipe buffer deadlocks,
        // bounding retained memory to prevent unbounded subprocess output OOM.
        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                stateLock.withLock { $0.stdoutEOF = true }
                tryCompleteNormalExit()
            } else {
                let collected: Data = stateLock.withLock { state in
                    let remaining = maxStdoutBytes - state.stdoutData.count
                    if remaining > 0 {
                        state.stdoutData.append(contentsOf: chunk.prefix(remaining))
                    }
                    return state.stdoutData
                }
                if let isComplete, isComplete(collected) {
                    finishWithOutcome(.success(ProcessOutput(stdout: collected, stderr: Data(), exitCode: 0)))
                    try? stdinPipe?.fileHandleForWriting.close()
                    if process.isRunning {
                        process.terminate()
                    }
                }
            }
        }

        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                stateLock.withLock { $0.stderrEOF = true }
                tryCompleteNormalExit()
            } else {
                stateLock.withLock { state in
                    let remaining = maxStderrBytes - state.stderrData.count
                    if remaining > 0 {
                        state.stderrData.append(contentsOf: chunk.prefix(remaining))
                    }
                }
            }
        }

        process.terminationHandler = { terminatedProcess in
            let needsDrainGuard = stateLock.withLock { state -> Bool in
                state.terminated = true
                state.exitCode = terminatedProcess.terminationStatus
                return !state.isCompleted && !(state.stdoutEOF && state.stderrEOF)
            }
            tryCompleteNormalExit()

            if needsDrainGuard {
                // Guard against detached child processes holding pipe descriptors open past exit.
                let drainTask = Task {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    guard !Task.isCancelled else { return }
                    let fallbackOutput: ProcessOutput? = stateLock.withLock { state in
                        guard !state.isCompleted, state.terminated else {
                            return nil
                        }
                        return ProcessOutput(
                            stdout: state.stdoutData,
                            stderr: state.stderrData,
                            exitCode: state.exitCode
                        )
                    }
                    if let fallbackOutput {
                        finishWithOutcome(.success(fallbackOutput))
                    }
                }
                stateLock.withLock { state in
                    if !state.isCompleted {
                        state.postTerminationDrainTask = drainTask
                    } else {
                        drainTask.cancel()
                    }
                }
            }
        }

        do {
            try process.run()
            if let inputData = standardInput, let stdinPipe {
                try? stdinPipe.fileHandleForWriting.write(contentsOf: inputData)
                if isComplete == nil {
                    try? stdinPipe.fileHandleForWriting.close()
                }
            }
        } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            try? stdoutPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForReading.close()
            try? stdinPipe?.fileHandleForWriting.close()
            throw ProcessRunnerError.launchFailed(error.localizedDescription)
        }

        let timeoutTask = Task {
            let nanoseconds = UInt64(max(0.1, timeout) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }

            let shouldTerminate = stateLock.withLock { !$0.isCompleted }
            if shouldTerminate {
                if process.isRunning {
                    process.terminate()
                }
                if isComplete != nil {
                    try? stdinPipe?.fileHandleForWriting.close()
                }
                finishWithOutcome(.failure(.timedOut(command: commandName, timeoutSeconds: timeout)))
            }
        }

        stateLock.withLock { state in
            if !state.isCompleted {
                state.timeoutTask = timeoutTask
            } else {
                timeoutTask.cancel()
            }
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let immediateOutcome: Outcome? = stateLock.withLock { state in
                    if let outcome = state.earlyOutcome {
                        state.earlyOutcome = nil
                        return outcome
                    }
                    state.continuation = continuation
                    return nil
                }

                if let immediateOutcome {
                    switch immediateOutcome {
                    case .success(let output):
                        continuation.resume(returning: output)
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
            finishWithOutcome(.failure(.cancelled))
        }
    }
}
