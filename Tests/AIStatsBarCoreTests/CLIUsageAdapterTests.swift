import os
import XCTest
@testable import AIStatsBarCore

private final class ScriptedRunner: ProcessRunning, InteractiveProcessRunning {
    private let results: OSAllocatedUnfairLock<[Result<String, ProcessRunnerError>]>
    private let count = OSAllocatedUnfairLock(initialState: 0)

    init(_ results: [Result<String, ProcessRunnerError>]) {
        self.results = OSAllocatedUnfairLock(initialState: results)
    }

    var callCount: Int { count.withLock { $0 } }

    func run(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?,
        standardInput: Data?,
        timeout: TimeInterval
    ) async throws -> ProcessOutput {
        count.withLock { $0 += 1 }
        let text = try results.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }.get()
        return ProcessOutput(stdout: Data(text.utf8), stderr: Data(), exitCode: 0)
    }

    func runUntilComplete(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?,
        standardInput: Data,
        timeout: TimeInterval,
        isComplete: @escaping @Sendable (Data) -> Bool
    ) async throws -> ProcessOutput {
        try await run(
            executablePath: executablePath,
            arguments: arguments,
            environment: environment,
            standardInput: standardInput,
            timeout: timeout
        )
    }
}

final class CLIUsageAdapterTests: XCTestCase {
    private func date(_ iso: String) throws -> Date {
        try XCTUnwrap(QuotaFormatter.parseISO8601Date(iso))
    }

    // MARK: - Claude

    func testParsesClaudeUsageWindows() throws {
        let now = try date("2026-12-27T17:00:00Z")
        let text = """
        You are currently using your subscription to power your Claude Code usage

        Current session: 9% used · resets Dec 27 at 8:40pm (Europe/Istanbul)
        Current week (all models): 64% used · resets Dec 31 at 10am (Europe/Istanbul)
        Current week (Fable): 3% used
        """
        let windows = ClaudeCLIUsageParser.parseWindows(text: text, now: now)
        XCTAssertEqual(windows.map(\.id), ["claude-primary", "claude-secondary", "claude-weekly-scoped-fable"])
        XCTAssertEqual(windows.map(\.usedPercent), [9, 64, 3])
        XCTAssertEqual(windows[0].resetsAt, try date("2026-12-27T17:40:00Z"))
        XCTAssertEqual(windows[1].resetsAt, try date("2026-12-31T07:00:00Z"))
        XCTAssertNil(windows[2].resetsAt)
    }

    func testClaudeResetRollsOverYearAndDay() throws {
        XCTAssertEqual(
            ClaudeCLIUsageParser.parseReset("Jan 2 at 10am (UTC)", now: try date("2026-12-30T12:00:00Z")),
            try date("2027-01-02T10:00:00Z")
        )
        XCTAssertEqual(
            ClaudeCLIUsageParser.parseReset("1:30am (UTC)", now: try date("2026-12-31T23:00:00Z")),
            try date("2027-01-01T01:30:00Z")
        )
        XCTAssertNil(ClaudeCLIUsageParser.parseReset("soon", now: Date()))
    }

    func testClaudeUsageWithoutWindowsThrows() {
        XCTAssertThrowsError(try ClaudeCLIUsageParser.parseWindows(data: Data(#"{"result":"Not logged in · Please run /login"}"#.utf8))) {
            XCTAssertEqual($0 as? ClaudeCLIUsageError, .notSignedIn)
        }
        XCTAssertThrowsError(try ClaudeCLIUsageParser.parseWindows(data: Data("nope".utf8)))
    }

    func testClaudeAdapterReusesReadingAndSurvivesOneTimeout() async throws {
        let runner = ScriptedRunner([
            .success(#"{"result":"Current session: 9% used"}"#),
            .failure(.timedOut(command: "claude", timeoutSeconds: 30))
        ])
        let adapter = ClaudeCLIUsageAdapter(
            executablePathProvider: { "/mock/claude" },
            runner: runner,
            metadataProvider: { nil }
        )
        let first = try await adapter.fetchSnapshots()
        let second = try await adapter.fetchSnapshots()
        XCTAssertEqual(first, second)
        XCTAssertEqual(runner.callCount, 1)

        adapter.invalidateCache()
        let afterTimeout = try await adapter.fetchSnapshots()
        XCTAssertEqual(runner.callCount, 2)
        XCTAssertEqual(afterTimeout, first)

        let neverRead = ClaudeCLIUsageAdapter(
            executablePathProvider: { "/mock/claude" },
            runner: ScriptedRunner([.failure(.timedOut(command: "claude", timeoutSeconds: 30))]),
            metadataProvider: { nil }
        )
        let failed = try await neverRead.fetchSnapshots()
        guard case .error? = failed.first?.status else { return XCTFail("Expected the error to surface") }

        let missing = ClaudeCLIUsageAdapter(executablePathProvider: { nil }, runner: runner, metadataProvider: { nil })
        let none = try await missing.fetchSnapshots()
        XCTAssertTrue(none.isEmpty)
    }

    func testCacheExpiresByAgeAndWindowReset() throws {
        let now = Date()
        let cache = CLIUsageCache()
        let snapshot = ProviderQuotaSnapshot(
            providerID: .claude,
            source: "claude-cli",
            rateWindows: [RateWindow(id: "w", title: "Session", usedPercent: 1, resetsAt: now.addingTimeInterval(60))]
        )
        cache.store(snapshot, forKey: "a", at: now)
        XCTAssertNotNil(cache.snapshot(forKey: "a", maxAge: 300, now: now.addingTimeInterval(30)))
        XCTAssertNil(cache.snapshot(forKey: "a", maxAge: 300, now: now.addingTimeInterval(61)), "A reset window is out of date")
        XCTAssertNil(cache.snapshot(forKey: "a", maxAge: 20, now: now.addingTimeInterval(30)))
        XCTAssertNil(cache.snapshot(forKey: "b", maxAge: 300, now: now))
    }

    // MARK: - Codex

    private let codexReplies = """
    {"id":0,"result":{"userAgent":"x"}}
    {"method":"some/notification","params":{}}
    {"id":1,"result":{"account":{"type":"chatgpt","email":"Dev@example.com","planType":"plus"}}}
    {"id":2,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":4,"windowDurationMins":300,"resetsAt":4102444800},"secondary":{"usedPercent":5,"windowDurationMins":10080,"resetsAt":4103000000}},"rateLimitsByLimitId":{"codex":{"limitId":"codex"},"spark":{"limitId":"spark","limitName":"Spark","primary":{"usedPercent":7,"windowDurationMins":10080}}},"rateLimitResetCredits":{"availableCount":2}}}

    """

    func testParsesCodexAppServerReplies() throws {
        let reading = try CodexAppServerProtocol.parse(Data(codexReplies.utf8))
        XCTAssertEqual(reading.email, "Dev@example.com")
        XCTAssertEqual(reading.planName, "Plus")
        XCTAssertEqual(reading.resetCreditsCount, 2)
        XCTAssertEqual(reading.windows.map(\.title), ["Session", "Weekly", "Spark Weekly"])
        XCTAssertEqual(reading.windows.map(\.usedPercent), [4, 5, 7])
        XCTAssertEqual(reading.windows[0].resetsAt, Date(timeIntervalSince1970: 4_102_444_800))
    }

    func testCodexRepliesAreCompleteOnlyAfterTheFinalNewline() {
        let full = Data(codexReplies.utf8)
        XCTAssertTrue(CodexAppServerProtocol.hasAllReplies(full))
        XCTAssertFalse(CodexAppServerProtocol.hasAllReplies(Data(full.dropLast(2))))
    }

    func testCodexErrorsDistinguishSignedOut() {
        let signedOut = #"{"id":1,"result":{"account":null}}"# + "\n" + #"{"id":2,"error":{"message":"auth required"}}"# + "\n"
        XCTAssertThrowsError(try CodexAppServerProtocol.parse(Data(signedOut.utf8))) {
            XCTAssertEqual($0 as? CodexCLIUsageError, .notSignedIn)
        }
        let failed = #"{"id":1,"result":{"account":{"email":"a@b.c"}}}"# + "\n" + #"{"id":2,"error":{"message":"busy"}}"# + "\n"
        XCTAssertThrowsError(try CodexAppServerProtocol.parse(Data(failed.utf8))) {
            XCTAssertEqual($0 as? CodexCLIUsageError, .server("busy"))
        }
    }

    func testCodexAdapterKeepsLastReadingAfterATimeout() async throws {
        let runner = ScriptedRunner([.success(codexReplies), .failure(.timedOut(command: "codex", timeoutSeconds: 20))])
        let adapter = CodexCLIUsageAdapter(executablePathProvider: { "/mock/codex" }, runner: runner)
        let first = try await adapter.fetchSnapshots()
        let second = try await adapter.fetchSnapshots()
        XCTAssertEqual(first.first?.accountKey, "dev@example.com")
        XCTAssertEqual(first, second)
    }

    // MARK: - Interactive process

    func testRunUntilCompleteKeepsStdinOpenAndStopsOnCompletion() async throws {
        // Replies only while stdin is open, then would wait forever.
        let script = "read line; sleep 0.2; if read -t 0 _; then echo closed; else echo \"got $line\"; fi; sleep 30"
        let started = Date()
        let output = try await ProcessRunner().runUntilComplete(
            executablePath: "/bin/bash",
            arguments: ["-c", script],
            environment: nil,
            standardInput: Data("hello\n".utf8),
            timeout: 10,
            isComplete: { $0.last == UInt8(ascii: "\n") }
        )
        XCTAssertEqual(String(decoding: output.stdout, as: UTF8.self), "got hello\n")
        XCTAssertLessThan(Date().timeIntervalSince(started), 8)
    }

    func testRunUntilCompleteTimesOut() async {
        do {
            _ = try await ProcessRunner().runUntilComplete(
                executablePath: "/bin/cat",
                arguments: [],
                environment: nil,
                standardInput: Data("x\n".utf8),
                timeout: 1,
                isComplete: { _ in false }
            )
            XCTFail("Expected a timeout")
        } catch {
            guard case ProcessRunnerError.timedOut? = error as? ProcessRunnerError else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }
}
