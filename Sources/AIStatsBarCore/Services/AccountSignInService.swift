import Foundation
import os

/// Pure utilities for extracting interactive OAuth login URLs from CLI output streams.
public enum AccountSignInService {
    private static let ansiEscapePattern = try? NSRegularExpression(
        pattern: "\\x1B\\[[0-9;?]*[ -/]*[@-~]",
        options: []
    )
    private static let trailingPunctuation = CharacterSet(charactersIn: ".,);]>\"'")

    /// Extracts the first valid `https://` URL from CLI output, stripping ANSI codes and trailing punctuation.
    public static func extractFirstHTTPSURL(from text: String) -> URL? {
        guard !text.isEmpty else { return nil }
        let cleaned: String
        if let regex = ansiEscapePattern {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            cleaned = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
        } else {
            cleaned = text
        }

        for rawToken in cleaned.components(separatedBy: .whitespacesAndNewlines) where !rawToken.isEmpty {
            guard let httpsRange = rawToken.range(of: "https://", options: [.caseInsensitive]) else {
                continue
            }
            var candidate = String(rawToken[httpsRange.lowerBound...])
            while let lastScalar = candidate.unicodeScalars.last,
                  trailingPunctuation.contains(lastScalar) {
                candidate.removeLast()
            }
            if let url = URL(string: candidate),
               url.scheme?.lowercased() == "https",
               let host = url.host,
               !host.isEmpty {
                return url
            }
        }
        return nil
    }
}

/// Manages a long-lived background CLI sign-in subprocess (such as `codex login`),
/// streaming stdout/stderr to extract browser OAuth URLs and reporting exit status safely.
public final class BackgroundLoginSession: @unchecked Sendable {
    private struct State: Sendable {
        var process: Process?
        var outputBuffer = ""
        var discoveredURL: URL?
        var isCancelled = false
        var didExit = false
    }

    private let executablePath: String
    private let arguments: [String]
    private let environment: [String: String]
    private let onDiscoveredURL: @Sendable (URL) -> Void
    private let onExit: @Sendable (Int32, String) -> Void
    private let lock = OSAllocatedUnfairLock(initialState: State())
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?

    public init(
        executablePath: String,
        arguments: [String],
        environment: [String: String],
        onDiscoveredURL: @escaping @Sendable (URL) -> Void,
        onExit: @escaping @Sendable (Int32, String) -> Void
    ) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.environment = environment
        self.onDiscoveredURL = onDiscoveredURL
        self.onExit = onExit
    }

    public func start() throws {
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            throw ProcessRunnerError.executableNotFound(executablePath)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        self.stdoutPipe = outPipe
        self.stderrPipe = errPipe

        let stateLock = self.lock
        let urlCallback = self.onDiscoveredURL
        let exitCallback = self.onExit

        let appendChunk: @Sendable (Data) -> Void = { chunk in
            guard !chunk.isEmpty else { return }
            let text = String(decoding: chunk, as: UTF8.self)
            let newlyDiscoveredURL: URL? = stateLock.withLock { state in
                guard !state.isCancelled, !state.didExit else { return nil }
                state.outputBuffer.append(text)
                if state.outputBuffer.count > 16_384 {
                    state.outputBuffer = String(state.outputBuffer.suffix(16_384))
                }
                guard state.discoveredURL == nil,
                      let found = AccountSignInService.extractFirstHTTPSURL(from: state.outputBuffer) else {
                    return nil
                }
                state.discoveredURL = found
                return found
            }
            if let newlyDiscoveredURL {
                urlCallback(newlyDiscoveredURL)
            }
        }

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                appendChunk(chunk)
            }
        }

        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                appendChunk(chunk)
            }
        }

        process.terminationHandler = { terminatedProcess in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil

            let result: (shouldNotify: Bool, summary: String) = stateLock.withLock { state in
                guard !state.didExit else { return (false, "") }
                state.didExit = true
                state.process = nil
                guard !state.isCancelled else { return (false, "") }
                let trimmed = state.outputBuffer
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let tail = String(trimmed.suffix(400))
                return (true, tail)
            }

            if result.shouldNotify {
                exitCallback(terminatedProcess.terminationStatus, result.summary)
            }
        }

        lock.withLock { state in
            state.process = process
        }

        do {
            try process.run()
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            lock.withLock { state in
                state.process = nil
                state.didExit = true
            }
            throw ProcessRunnerError.launchFailed(error.localizedDescription)
        }
    }

    public func cancel() {
        stdoutPipe?.fileHandleForReading.readabilityHandler = nil
        stderrPipe?.fileHandleForReading.readabilityHandler = nil

        let runningProcess: Process? = lock.withLock { state in
            state.isCancelled = true
            let proc = state.process
            state.process = nil
            return proc
        }

        if let runningProcess, runningProcess.isRunning {
            runningProcess.terminate()
        }
    }
}
