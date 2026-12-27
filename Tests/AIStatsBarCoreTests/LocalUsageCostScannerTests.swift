import XCTest
@testable import AIStatsBarCore

final class LocalUsageCostScannerTests: XCTestCase {
    private var home = URL(fileURLWithPath: "/")
    private let now = QuotaFormatter.parseISO8601Date("2026-12-25T12:00:00Z")!
    private var utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("cost-scan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: home)
    }

    private func makeScanner(zstd: String? = nil) -> LocalUsageCostScanner {
        LocalUsageCostScanner(
            homeDirectory: home,
            cacheURL: home.appendingPathComponent("cache/usage.plist"),
            zstdExecutablePathProvider: { zstd }
        )
    }

    @discardableResult
    private func write(_ lines: [String], to path: String) throws -> URL {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        return url
    }

    private func append(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    private func claudeLine(_ id: String, output: Int, write5m: Int = 0, write1h: Int = 0, at time: String = "2026-12-25T10:00:00.000Z") -> String {
        """
        {"type":"assistant","timestamp":"\(time)","cwd":"/work/app","requestId":"req-\(id)","message":{"id":"\(id)","model":"claude-opus-5-6","usage":{"input_tokens":1000000,"cache_read_input_tokens":0,"cache_creation_input_tokens":\(write5m + write1h),"cache_creation":{"ephemeral_5m_input_tokens":\(write5m),"ephemeral_1h_input_tokens":\(write1h)},"output_tokens":\(output)}}}
        """
    }

    private func codexCount(total: Int, input: Int, output: Int, at time: String) -> String {
        """
        {"type":"event_msg","timestamp":"\(time)","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":\(total)},"last_token_usage":{"input_tokens":\(input),"cached_input_tokens":0,"output_tokens":\(output)}}}}
        """
    }

    private func codexHeader(_ id: String) -> [String] {
        [
            #"{"type":"session_meta","timestamp":"2026-12-25T09:00:00Z","payload":{"id":"\#(id)","cwd":"/work/app"}}"#,
            #"{"type":"turn_context","timestamp":"2026-12-25T09:00:00Z","payload":{"model":"gpt-6.3-astra"}}"#
        ]
    }

    private func snapshot(_ scanner: LocalUsageCostScanner, _ provider: ProviderID) async -> ProviderCostSnapshot? {
        await scanner.costSnapshots(now: now, calendar: utc).first { $0.providerID == provider }
    }

    func testClaudeCountsRepeatedAndCopiedRequestsOnce() async throws {
        // One request is written once per content block; the last line has the final output count.
        try write([claudeLine("a", output: 1), claudeLine("a", output: 100_000)], to: ".claude/projects/p/s1.jsonl")
        // A resumed session copies earlier lines; subagents belong to their parent session.
        try write([claudeLine("a", output: 100_000), claudeLine("b", output: 0, at: "2026-12-25T11:00:00Z")], to: ".claude/projects/p/s2.jsonl")
        try write([claudeLine("c", output: 0, at: "2026-12-25T11:30:00Z")], to: ".claude/projects/p/s1/subagents/agent-1.jsonl")

        let scanner = makeScanner()
        let result = await snapshot(scanner, .claude)
        let cost = try XCTUnwrap(result)
        XCTAssertEqual(cost.allTimeTokens, 3_100_000)
        XCTAssertEqual(cost.allTimeCostUSD ?? 0, 3 * 4 + 0.1 * 20, accuracy: 0.0001)
        XCTAssertEqual(cost.projects.map(\.name), ["app"])

        let conversations = await scanner.conversations(for: .claude, now: now)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: conversations.map { ($0.id, $0.totalTokens) }),
                       ["claude:s1": 2_100_000, "claude:s2": 1_000_000])
    }

    func testCacheWritesArePricedByLifetime() async throws {
        try write([claudeLine("a", output: 0, write5m: 1_000_000, write1h: 1_000_000)], to: ".claude/projects/p/s.jsonl")
        let result = await snapshot(makeScanner(), .claude)
        XCTAssertEqual(try XCTUnwrap(result?.allTimeCostUSD), 4 + 5 + 8, accuracy: 0.0001)
    }

    func testCodexSkipsRepeatedTotalsAndReplayedForkHistory() async throws {
        let first = codexCount(total: 1_000, input: 900, output: 100, at: "2026-12-25T09:01:00Z")
        let repeated = codexCount(total: 1_000, input: 900, output: 100, at: "2026-12-25T09:01:05Z")
        let second = codexCount(total: 3_000, input: 1_800, output: 200, at: "2026-12-25T09:02:00Z")
        try write(codexHeader("parent") + [first, repeated, second], to: ".codex/sessions/2026/12/25/parent.jsonl")
        // A fork replays the parent's counts under its own timestamps before adding usage.
        try write(
            codexHeader("fork") + [
                codexCount(total: 1_000, input: 900, output: 100, at: "2026-12-25T10:00:00Z"),
                codexCount(total: 3_000, input: 1_800, output: 200, at: "2026-12-25T10:00:00Z"),
                codexCount(total: 3_500, input: 450, output: 50, at: "2026-12-25T10:01:00Z")
            ],
            to: ".codex/archived_sessions/fork.jsonl"
        )
        try write([#"{"id":"parent","thread_name":"Fix login"}"#], to: ".codex/session_index.jsonl")

        let scanner = makeScanner()
        let result = await snapshot(scanner, .codex)
        XCTAssertEqual(result?.allTimeTokens, 3_500)
        XCTAssertEqual(result?.daily.first?.modelBreakdowns.map(\.modelName), ["gpt-6.3-astra"])
        let conversations = await scanner.conversations(for: .codex, now: now)
        XCTAssertEqual(conversations.first { $0.id == "codex:parent" }?.title, "Fix login")
        XCTAssertEqual(conversations.first { $0.id == "codex:fork" }?.totalTokens, 500)
    }

    func testReadsOnlyAppendedLinesAndPersistsAcrossLaunches() async throws {
        let url = try write([claudeLine("a", output: 0)], to: ".claude/projects/p/s.jsonl")
        let scanner = makeScanner()
        var tokens = await snapshot(scanner, .claude)?.allTimeTokens
        XCTAssertEqual(tokens, 1_000_000)

        // A half-written line counts only once it is finished.
        let next = claudeLine("b", output: 0) + "\n"
        try append(String(next.prefix(80)), to: url)
        tokens = await snapshot(scanner, .claude)?.allTimeTokens
        XCTAssertEqual(tokens, 1_000_000)
        try append(String(next.dropFirst(80)), to: url)

        // A new launch continues from the saved position.
        let relaunched = makeScanner()
        tokens = await snapshot(relaunched, .claude)?.allTimeTokens
        XCTAssertEqual(tokens, 2_000_000)

        // A rewritten, shorter file is read from the start.
        try write([claudeLine("c", output: 0)], to: ".claude/projects/p/s.jsonl")
        tokens = await snapshot(relaunched, .claude)?.allTimeTokens
        XCTAssertEqual(tokens, 1_000_000)
    }

    func testReadsCompressedCodexSessions() async throws {
        guard let zstd = ProcessRunner.resolveExecutable(named: "zstd") else {
            throw XCTSkip("zstd isn't installed")
        }
        let url = try write(
            codexHeader("old") + [codexCount(total: 1_000, input: 900, output: 100, at: "2026-12-25T09:01:00Z")],
            to: ".codex/sessions/2026/12/25/old.jsonl"
        )
        _ = try await ProcessRunner().run(executablePath: zstd, arguments: ["-q", "--rm", url.path])
        let withTool = await snapshot(makeScanner(zstd: zstd), .codex)
        XCTAssertEqual(withTool?.allTimeTokens, 1_000)
        try FileManager.default.removeItem(at: home.appendingPathComponent("cache"))
        let withoutTool = await snapshot(makeScanner(), .codex)
        XCTAssertNil(withoutTool)
    }
}
