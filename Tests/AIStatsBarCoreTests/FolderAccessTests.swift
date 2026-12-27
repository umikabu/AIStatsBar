import os
import XCTest
@testable import AIStatsBarCore

final class FolderAccessTests: XCTestCase {
    private var root: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Documents"), withIntermediateDirectories: true
        )
        suiteName = "FolderAccessTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func makeStore(
        signature: String = "A",
        probe: @escaping FolderAccessStore.Probe = { _ in XCTFail("Must not touch a guarded folder"); return nil }
    ) -> FolderAccessStore {
        FolderAccessStore(homeDirectory: root, defaults: defaults, signature: signature, probe: probe)
    }

    private func path(_ relative: String) -> String { root.appendingPathComponent(relative).path }

    func testGuardedFolderStaysClosedUntilAllowed() throws {
        let store = makeStore(probe: { _ in true })
        XCTAssertTrue(store.allowsReading(path("code/app")))
        XCTAssertTrue(store.allowsReading(path("DocumentsBackup/app")))
        XCTAssertTrue(store.relevantFolders.isEmpty)

        XCTAssertFalse(store.allowsReading(path("Documents/app")))
        let documents = try XCTUnwrap(store.relevantFolders.first)
        XCTAssertEqual(documents.id, "documents")
        XCTAssertEqual(store.state(of: documents), .notAsked)

        XCTAssertEqual(store.requestAccess(to: documents), .granted)
        XCTAssertTrue(store.allowsReading(path("Documents/app")))
        XCTAssertTrue(makeStore().allowsReading(path("Documents/app")), "The answer survives a relaunch")
    }

    func testSymlinkIntoGuardedFolderIsRecognized() throws {
        try FileManager.default.createDirectory(atPath: path("Documents/app"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: path("link"), withDestinationPath: path("Documents/app"))
        XCTAssertFalse(makeStore().allowsReading(path("link")))
    }

    func testExternalVolumeIsGuarded() {
        XCTAssertEqual(makeStore().folder(containing: "/Volumes/Work Disk/app")?.title, "Work Disk")
    }

    func testAnswersForAnotherSignatureAreNotReused() throws {
        let first = makeStore(probe: { !$0.hasSuffix("Desktop") })
        for name in ["Documents", "Desktop"] {
            first.requestAccess(to: try XCTUnwrap(first.folder(containing: path(name))))
        }

        let next = makeStore(signature: "B")
        next.recheckAnsweredFolders()
        XCTAssertEqual(next.relevantFolders.map { next.state(of: $0) }, [.notAsked, .skipped])
        next.skipUnansweredFolders()
        XCTAssertEqual(next.relevantFolders.map { next.state(of: $0) }, [.skipped, .skipped])
        XCTAssertFalse(next.allowsReading(path("Documents/app")))
    }

    func testMissingFolderLeavesTheAnswerOpen() throws {
        let store = makeStore(probe: FolderAccessStore.listFolder)
        let desktop = try XCTUnwrap(store.folder(containing: path("Desktop")))
        XCTAssertEqual(store.requestAccess(to: desktop), .notAsked)
    }

    func testProjectFoldersAreFoundFromSessionStarts() throws {
        for name in ["Documents/app", "Desktop/tool", "sessions", "projects"] {
            try FileManager.default.createDirectory(atPath: path(name), withIntermediateDirectories: true)
        }
        func line(_ cwd: String) throws -> Data { try JSONSerialization.data(withJSONObject: ["cwd": cwd]) }
        try line(path("Documents/app")).write(to: root.appendingPathComponent("sessions/a.jsonl"))
        try line(path("Downloads/deleted")).write(to: root.appendingPathComponent("sessions/b.jsonl"))
        try JSONSerialization.data(withJSONObject: ["projects": [path("Desktop/tool"): [String: String]()]])
            .write(to: root.appendingPathComponent("claude.json"))

        let store = makeStore()
        LocalGitRepositoryScanner(
            antigravitySummariesDBURL: root.appendingPathComponent("none.db"),
            antigravityBrainDirectory: root.appendingPathComponent("none"),
            codexSessionsDirectory: root.appendingPathComponent("sessions"),
            codexThreadHistoryURL: root.appendingPathComponent("none.sqlite"),
            claudeProjectsDirectory: root.appendingPathComponent("projects"),
            claudeJSONURL: root.appendingPathComponent("claude.json"),
            folderAccess: store
        ).findProtectedProjectFolders()
        XCTAssertEqual(store.relevantFolders.map(\.id), ["documents", "desktop"])
    }

    func testScannerRunsGitOnlyWhereAllowed() async throws {
        let git = "/usr/bin/git"
        let runner = RecordingRunner()
        func run(_ arguments: [String], in directory: String) async throws {
            let output = try await ProcessRunner().run(
                executablePath: git,
                arguments: ["-C", directory, "-c", "user.name=Dev", "-c", "user.email=dev@example.com"] + arguments,
                environment: nil, standardInput: nil, timeout: 20
            )
            XCTAssertEqual(output.exitCode, 0, "git \(arguments)")
        }
        // `outside` has a worktree in Documents; `linked` is a worktree whose main repository is in Documents.
        for name in ["outside", "Documents/inside"] {
            try FileManager.default.createDirectory(atPath: path(name), withIntermediateDirectories: true)
            try await run(["init", "-q"], in: path(name))
            try await run(["commit", "-q", "--allow-empty", "-m", "First"], in: path(name))
        }
        try await run(["worktree", "add", "-q", path("Documents/tree")], in: path("outside"))
        try await run(["worktree", "add", "-q", path("linked")], in: path("Documents/inside"))

        func scan(_ access: FolderAccessStore) async -> [String] {
            await LocalGitRepositoryScanner(
                processRunner: runner,
                gitExecutablePath: git,
                antigravitySummariesDBURL: root.appendingPathComponent("none.db"),
                antigravityBrainDirectory: root.appendingPathComponent("none"),
                codexSessionsDirectory: root.appendingPathComponent("none/sessions"),
                codexThreadHistoryURL: root.appendingPathComponent("none.sqlite"),
                claudeProjectsDirectory: root.appendingPathComponent("none/projects"),
                claudeJSONURL: root.appendingPathComponent("none.json"),
                folderAccess: access
            )
            .scanRepositories(manualPaths: [path("outside"), path("linked"), path("Documents/inside")])
            .map(\.name).sorted()
        }

        let closed = makeStore()
        let namesWhileClosed = await scan(closed)
        XCTAssertEqual(namesWhileClosed, ["outside"])
        XCTAssertFalse(runner.commands.isEmpty)
        XCTAssertFalse(runner.commands.contains { $0.contains("/Documents") || $0.contains("/linked") })
        XCTAssertFalse(runner.commands.contains { $0.contains("worktree list") }, "It would open Documents/tree")
        XCTAssertEqual(closed.relevantFolders.map(\.id), ["documents"])

        let open = makeStore(probe: { _ in true })
        open.requestAccess(to: try XCTUnwrap(open.folder(containing: path("Documents"))))
        let namesWhenOpen = await scan(open)
        XCTAssertEqual(namesWhenOpen, ["inside", "outside"])
        XCTAssertTrue(runner.commands.contains { $0.contains("worktree list") })
    }
}

private final class RecordingRunner: ProcessRunning {
    private let log = OSAllocatedUnfairLock<[String]>(initialState: [])
    var commands: [String] { log.withLock { $0 } }

    func run(
        executablePath: String,
        arguments: [String],
        environment: [String: String]?,
        standardInput: Data?,
        timeout: TimeInterval
    ) async throws -> ProcessOutput {
        log.withLock { $0.append(arguments.joined(separator: " ")) }
        return try await ProcessRunner().run(
            executablePath: executablePath, arguments: arguments, environment: environment,
            standardInput: standardInput, timeout: timeout
        )
    }
}
