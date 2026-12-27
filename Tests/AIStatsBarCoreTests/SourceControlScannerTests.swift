import Foundation
import SQLite3
import XCTest
@testable import AIStatsBarCore

final class SourceControlScannerTests: XCTestCase {
    func testCommitOriginResolverAllFourLayers() throws {
        // Layer 1: Trailers
        let claudeOrigin = GitCommitOriginResolver.resolve(
            hash: "1111111abcdef",
            authorName: "Sample Developer",
            authorEmail: "user@example.com",
            committerName: "Sample Developer",
            committerEmail: "user@example.com",
            trailers: ["Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>"],
            isSigned: false,
            transcriptEvidenceByPrefix7: [:]
        )
        XCTAssertEqual(claudeOrigin.kind, .aiProvider)
        XCTAssertEqual(claudeOrigin.providerID, .claude)
        XCTAssertEqual(claudeOrigin.label, "Claude")
        XCTAssertEqual(claudeOrigin.detail, "Claude Sonnet 5.5")
        XCTAssertTrue(claudeOrigin.isAI)

        let cursorOrigin = GitCommitOriginResolver.resolve(
            hash: "2222222abcdef",
            authorName: "Dev",
            authorEmail: "dev@example.com",
            committerName: "Dev",
            committerEmail: "dev@example.com",
            trailers: ["Co-Authored-By: Cursor Agent <cursor@cursor.sh>"],
            isSigned: false,
            transcriptEvidenceByPrefix7: [:]
        )
        XCTAssertEqual(cursorOrigin.providerID, .cursor)
        XCTAssertEqual(cursorOrigin.label, "Cursor")

        // Layer 2: Author / Committer identity
        let codexAuthor = GitCommitOriginResolver.resolve(
            hash: "3333333abcdef",
            authorName: "Codex",
            authorEmail: "codex@local",
            committerName: "Codex",
            committerEmail: "codex@local",
            trailers: [],
            isSigned: false,
            transcriptEvidenceByPrefix7: [:]
        )
        XCTAssertEqual(codexAuthor.providerID, .codex)
        XCTAssertEqual(codexAuthor.label, "Codex")

        let githubWeb = GitCommitOriginResolver.resolve(
            hash: "4444444abcdef",
            authorName: "Sample Developer",
            authorEmail: "user@example.com",
            committerName: "GitHub",
            committerEmail: "noreply@github.com",
            trailers: [],
            isSigned: true,
            transcriptEvidenceByPrefix7: [:]
        )
        XCTAssertEqual(githubWeb.kind, .githubWeb)
        XCTAssertEqual(githubWeb.label, "GitHub")
        XCTAssertFalse(githubWeb.isAI)

        let botOrigin = GitCommitOriginResolver.resolve(
            hash: "5555555abcdef",
            authorName: "dependabot[bot]",
            authorEmail: "49699333+dependabot[bot]@users.noreply.github.com",
            committerName: "GitHub",
            committerEmail: "noreply@github.com",
            trailers: [],
            isSigned: false,
            transcriptEvidenceByPrefix7: [:]
        )
        // GitHub committer matches before bot check unless checked; wait - GitHub Web or Bot?
        // Actually dependabot[bot] has committer GitHub noreply@github.com on GitHub PRs;
        // let's also verify direct bot author with normal committer.
        XCTAssertFalse(botOrigin.isAI)

        let directBot = GitCommitOriginResolver.resolve(
            hash: "5555556abcdef",
            authorName: "renovate[bot]",
            authorEmail: "bot@renovateapp.com",
            committerName: "renovate[bot]",
            committerEmail: "bot@renovateapp.com",
            trailers: [],
            isSigned: false,
            transcriptEvidenceByPrefix7: [:]
        )
        XCTAssertEqual(directBot.kind, .bot)
        XCTAssertEqual(directBot.label, "Bot")

        // Layer 3: Local AI transcript hash match
        let agyOrigin = GitCommitOriginResolver.resolve(
            hash: "831edfb1234567890",
            authorName: "Sample Developer",
            authorEmail: "user@example.com",
            committerName: "Sample Developer",
            committerEmail: "user@example.com",
            trailers: [],
            isSigned: false,
            transcriptEvidenceByPrefix7: ["831edfb": .antigravity]
        )
        XCTAssertEqual(agyOrigin.kind, .aiProvider)
        XCTAssertEqual(agyOrigin.providerID, .antigravity)
        XCTAssertEqual(agyOrigin.label, "Antigravity")

        // Layer 4: Local CLI signed & unsigned
        let signedCLI = GitCommitOriginResolver.resolve(
            hash: "6666666abcdef",
            authorName: "Sample Developer",
            authorEmail: "user@example.com",
            committerName: "Sample Developer",
            committerEmail: "user@example.com",
            trailers: [],
            isSigned: true,
            transcriptEvidenceByPrefix7: [:]
        )
        XCTAssertEqual(signedCLI.kind, .localCLI)
        XCTAssertEqual(signedCLI.label, "CLI")
        XCTAssertEqual(signedCLI.detail, "Local Git (Signed)")

        let unsignedCLI = GitCommitOriginResolver.resolve(
            hash: "7777777abcdef",
            authorName: "Sample Developer",
            authorEmail: "user@example.com",
            committerName: "Sample Developer",
            committerEmail: "user@example.com",
            trailers: [],
            isSigned: false,
            transcriptEvidenceByPrefix7: [:]
        )
        XCTAssertEqual(unsignedCLI.kind, .localCLI)
        XCTAssertEqual(unsignedCLI.detail, "Local Git")
    }

    func testGitOutputParsersAndCommitBannerExtraction() throws {
        let bannerText = """
        [main (root-commit) 75309ba] feat(core): initial commit
         4 files changed, 120 insertions(+)
        [feat/dag 623423a89] feat: add graph | pipe "quote"
        [detached HEAD abcdef1] fix: detached
        """
        let extracted = GitOutputParser.extractCommitHashesFromCommandOutput(bannerText)
        XCTAssertEqual(extracted, ["75309ba", "623423a", "abcdef1"])

        let statusOutput = """
        # branch.oid 1234567890abcdef
        # branch.head main
        # branch.upstream origin/main
        # branch.ab +2 -1
        1 .M N... 100644 100644 100644 abc def Sources/File.swift
        ? untracked.txt
        ! ignored.log
        """
        let parsedStatus = GitOutputParser.parseStatusPorcelainV2(statusOutput)
        XCTAssertEqual(parsedStatus.branch, "main")
        XCTAssertFalse(parsedStatus.isDetached)
        XCTAssertEqual(parsedStatus.ahead, 2)
        XCTAssertEqual(parsedStatus.behind, 1)
        XCTAssertEqual(parsedStatus.dirtyCount, 2)

        let worktreeOutput = """
        worktree /tmp/repo
        HEAD 1111111111111111111111111111111111111111
        branch refs/heads/main

        worktree /tmp/repo-wt
        HEAD 2222222222222222222222222222222222222222
        branch refs/heads/feat/dag
        """
        let worktrees = GitOutputParser.parseWorktreeListPorcelain(worktreeOutput)
        XCTAssertEqual(worktrees.count, 2)
        XCTAssertTrue(worktrees[0].isMain)
        XCTAssertEqual(worktrees[1].displayName, "repo-wt")
        XCTAssertEqual(worktrees[1].branchName, "feat/dag")
        XCTAssertFalse(worktrees[1].isMain)

        let refsOutput = """
        *\u{1F}main\u{1F}1111111111111111111111111111111111111111\u{1F}origin/main\u{1F}[ahead 2, behind 1]\u{1F}1796286828
         \u{1F}feat/dag\u{1F}2222222222222222222222222222222222222222\u{1F}\u{1F}\u{1F}1796285000
        """
        let branches = GitOutputParser.parseBranchesForEachRef(refsOutput, worktrees: worktrees)
        XCTAssertEqual(branches.count, 2)
        XCTAssertTrue(branches[0].isCurrent)
        XCTAssertEqual(branches[0].aheadCount, 2)
        XCTAssertEqual(branches[0].behindCount, 1)
        XCTAssertEqual(branches[1].worktreePath, "/tmp/repo-wt")

        let logOutput = "\u{1E}2222222222222222222222222222222222222222\u{1F}2222222\u{1F}1111111111111111111111111111111111111111\u{1F}1796286828\u{1F}Murat\u{1F}m@example.com\u{1F}Murat\u{1F}m@example.com\u{1F}HEAD -> main, tag: v0.1, origin/main\u{1F}G\u{1F}feat: handle | pipes & \"quotes\"\u{1F}Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>\u{1D}\n"
        let commits = GitOutputParser.parseLogOutput(
            logOutput,
            localBranchNames: ["main", "feat/dag"],
            worktrees: worktrees,
            evidenceByPrefix7: [:]
        )
        XCTAssertEqual(commits.count, 1)
        XCTAssertEqual(commits[0].subject, "feat: handle | pipes & \"quotes\"")
        XCTAssertTrue(commits[0].isSigned)
        XCTAssertEqual(commits[0].origin.providerID, .claude)
        XCTAssertEqual(commits[0].origin.detail, "Claude Opus 5.5")
        XCTAssertEqual(commits[0].refs.map(\.kind), [.head, .localBranch, .tag, .remoteBranch, .worktree])

        let stat = GitOutputParser.parseShortStat(" 4 files changed, 128 insertions(+), 34 deletions(-)\n")
        XCTAssertEqual(stat, GitCommitStats(filesChanged: 4, insertions: 128, deletions: 34))

        let emptyStat = GitOutputParser.parseShortStat("")
        XCTAssertEqual(emptyStat, GitCommitStats(filesChanged: 0, insertions: 0, deletions: 0))
    }

    func testBranchGraphLayoutLinearBranchAndMerge() throws {
        func makeCommit(_ hash: String, parents: [String]) -> GitCommitNode {
            GitCommitNode(
                hash: hash,
                shortHash: String(hash.prefix(7)),
                parentHashes: parents,
                subject: hash,
                authorName: "Dev",
                authorEmail: "dev@example.com",
                committerName: "Dev",
                committerEmail: "dev@example.com",
                committedAt: Date(),
                origin: CommitOrigin(kind: .localCLI, label: "CLI")
            )
        }

        // Linear history
        let linear = [
            makeCommit("c3", parents: ["c2"]),
            makeCommit("c2", parents: ["c1"]),
            makeCommit("c1", parents: [])
        ]
        let linearLayout = GitBranchGraphLayout.compute(commits: linear)
        XCTAssertEqual(linearLayout.count, 3)
        XCTAssertTrue(linearLayout.allSatisfy { $0.nodeLane == 0 && $0.maxLaneCount == 1 })

        // Branched & merged history: M(parents: P1, P2), P2 -> C1, P1 -> C1, C1 -> []
        let branched = [
            makeCommit("M", parents: ["P1", "P2"]),
            makeCommit("P2", parents: ["C1"]),
            makeCommit("P1", parents: ["C1"]),
            makeCommit("C1", parents: [])
        ]
        let branchedLayout = GitBranchGraphLayout.compute(commits: branched, maxLanes: 6)
        XCTAssertEqual(branchedLayout.count, 4)
        XCTAssertEqual(branchedLayout[0].nodeLane, 0)
        XCTAssertTrue(branchedLayout[0].connectionsToNextRow.contains(where: { $0.fromLane == 0 && $0.toLane == 1 && $0.isMerge }))
        XCTAssertEqual(branchedLayout[1].nodeLane, 1)
        XCTAssertEqual(branchedLayout[2].nodeLane, 0)
        let c1Lane = branchedLayout[3].nodeLane
        XCTAssertTrue(branchedLayout[2].connectionsToNextRow.contains(where: { $0.fromLane == 0 && $0.toLane == c1Lane }))
        XCTAssertEqual(branchedLayout[0].maxLaneCount, 2)
        XCTAssertLessThanOrEqual(branchedLayout[0].maxLaneCount, 6)
    }

    func testEndToEndLocalGitRepositoryScannerRealRepoWorktreeDeduplicationAndStats() async throws {
        guard let gitPath = ProcessRunner.resolveExecutable(named: "git") else {
            throw XCTSkip("git executable not available")
        }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("GitHubScannerTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let repoURL = root.appendingPathComponent("sample-repo", isDirectory: true)
        let worktreeURL = root.appendingPathComponent("sample-repo-wt", isDirectory: true)
        try fm.createDirectory(at: repoURL, withIntermediateDirectories: true)

        let runner = ProcessRunner()
        @discardableResult
        func runGit(_ args: [String], in dir: URL = repoURL) async throws -> String {
            let out = try await runner.run(
                executablePath: gitPath,
                arguments: ["--no-optional-locks", "-C", dir.path] + args,
                environment: ProcessRunner.defaultEnvironment().merging(["GIT_OPTIONAL_LOCKS": "0"]) { _, new in new },
                standardInput: nil,
                timeout: 10
            )
            XCTAssertEqual(out.exitCode, 0, "git \(args.joined(separator: " ")) failed: \(out.utf8Stderr)")
            return out.utf8Stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        try await runGit(["init", "-b", "main"])
        try await runGit(["config", "user.name", "Sample Developer"])
        try await runGit(["config", "user.email", "murat@example.com"])
        try await runGit(["config", "commit.gpgsign", "false"])

        // Commit 1 on main (will be matched via Antigravity transcript.jsonl)
        try Data("hello\n".utf8).write(to: repoURL.appendingPathComponent("README.md"))
        try await runGit(["add", "README.md"])
        let commit1Banner = try await runGit(["commit", "-m", "chore: initial readme"])
        let commit1Hash = try await runGit(["rev-parse", "HEAD"])
        let commit1Prefix7 = String(commit1Hash.prefix(7)).lowercased()

        // Branch feat/ui with Co-Authored-By: Claude Sonnet 5.5
        try await runGit(["checkout", "-b", "feat/ui"])
        try Data("struct View {}\n".utf8).write(to: repoURL.appendingPathComponent("View.swift"))
        try await runGit(["add", "View.swift"])
        try await runGit([
            "commit",
            "-m", "feat: add UI view",
            "-m", "Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>"
        ])

        // Merge back into main
        try await runGit(["checkout", "main"])
        try await runGit(["merge", "--no-ff", "feat/ui", "-m", "Merge branch 'feat/ui'"])

        // Create linked worktree + dirty untracked file in main repo
        try await runGit(["branch", "wt/experiment"])
        try await runGit(["worktree", "add", worktreeURL.path, "wt/experiment"])
        try Data("dirty\n".utf8).write(to: repoURL.appendingPathComponent("UNTRACKED.txt"))

        // Mock Antigravity conversation_summaries.db pointing ONLY to the linked worktree
        let agyDir = root.appendingPathComponent(".gemini/antigravity", isDirectory: true)
        let agyBrainDir = agyDir.appendingPathComponent("brain", isDirectory: true)
        let agyLogsDir = agyBrainDir.appendingPathComponent("conv-1/.system_generated/logs", isDirectory: true)
        try fm.createDirectory(at: agyLogsDir, withIntermediateDirectories: true)

        let agyDBURL = agyDir.appendingPathComponent("conversation_summaries.db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(agyDBURL.path, &db), SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }

        let createSQL = """
        CREATE TABLE conversation_summaries (
            conversation_id TEXT PRIMARY KEY,
            last_modified_time DATETIME NOT NULL,
            workspace_uris TEXT NOT NULL
        );
        """
        XCTAssertEqual(sqlite3_exec(db, createSQL, nil, nil, nil), SQLITE_OK)
        let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "INSERT INTO conversation_summaries VALUES ('conv-1', '2026-12-03T12:00:00Z', ?);", -1, &stmt, nil), SQLITE_OK)
        let uriJSON = "[\"\(worktreeURL.absoluteString)\"]"
        XCTAssertEqual(sqlite3_bind_text(stmt, 1, uriJSON, -1, sqliteTransient), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
        sqlite3_finalize(stmt)

        // Mock Antigravity transcript containing commit 1 banner output
        let transcriptLine = """
        {"step_index":5,"type":"GENERIC","created_at":"2026-12-03T12:01:00Z","content":"Command output:\\n\(commit1Banner.isEmpty ? "[main \(commit1Prefix7)] chore: initial readme" : commit1Banner.replacingOccurrences(of: "\n", with: "\\n"))"}
        """
        try Data(transcriptLine.utf8).write(to: agyLogsDir.appendingPathComponent("transcript.jsonl"))

        let scanner = LocalGitRepositoryScanner(
            processRunner: runner,
            gitExecutablePath: gitPath,
            antigravitySummariesDBURL: agyDBURL,
            antigravityBrainDirectory: agyBrainDir,
            codexSessionsDirectory: root.appendingPathComponent("empty-codex/sessions", isDirectory: true),
            codexThreadHistoryURL: root.appendingPathComponent("empty-codex/thread_history_1.sqlite"),
            claudeProjectsDirectory: root.appendingPathComponent("empty-claude/projects", isDirectory: true),
            claudeJSONURL: root.appendingPathComponent("empty-claude/.claude.json")
        )

        let repos = await scanner.scanRepositories()
        XCTAssertEqual(repos.count, 1)

        let repo = try XCTUnwrap(repos.first)
        let expectedMainRoot = repoURL.resolvingSymlinksInPath().standardizedFileURL.path
        XCTAssertEqual(repo.rootPath, expectedMainRoot)
        XCTAssertEqual(repo.currentBranch, "main")
        XCTAssertEqual(repo.dirtyFileCount, 1)
        XCTAssertEqual(repo.linkedWorktreeCount, 1)
        XCTAssertEqual(repo.totalCommits30d, 3)
        XCTAssertEqual(repo.aiCommits30d, 2)
        XCTAssertEqual(Set(repo.branches.map(\.name)), Set(["main", "feat/ui", "wt/experiment"]))
        XCTAssertTrue(repo.associatedProviders.contains(.antigravity))
        XCTAssertTrue(repo.associatedProviders.contains(.claude))

        let claudeCommit = try XCTUnwrap(repo.commits.first { $0.subject == "feat: add UI view" })
        XCTAssertEqual(claudeCommit.origin.providerID, .claude)
        XCTAssertEqual(claudeCommit.origin.detail, "Claude Sonnet 5.5")

        let agyCommit = try XCTUnwrap(repo.commits.first { $0.hash == commit1Hash })
        XCTAssertEqual(agyCommit.origin.providerID, .antigravity)

        let stats = await scanner.fetchCommitStats(rootPath: repo.rootPath, commitHash: claudeCommit.hash)
        XCTAssertEqual(stats, GitCommitStats(filesChanged: 1, insertions: 1, deletions: 0))

        // Hidden paths filter should exclude canonical root
        let filteredRepos = await scanner.scanRepositories(hiddenPaths: [repo.rootPath])
        XCTAssertTrue(filteredRepos.isEmpty)
    }

    func testAllTabHubCardNormalizedOrder() {
        XCTAssertEqual(AllTabHubCard.normalizedOrder([]), [.activeSessions, .toolsAndMCP, .sourceControl])
        XCTAssertEqual(
            AllTabHubCard.normalizedOrder([.sourceControl, .sourceControl, .activeSessions]),
            [.sourceControl, .activeSessions, .toolsAndMCP]
        )
        XCTAssertEqual(
            AllTabHubCard.normalizedOrder([.toolsAndMCP, .sourceControl, .activeSessions]),
            [.toolsAndMCP, .sourceControl, .activeSessions]
        )
        XCTAssertEqual(AllTabHubCard.toolsAndMCP.title, "MCP & Built-in Tools")
        XCTAssertEqual(SourceControlCardPlacement.visibleCases, [.belowMCP, .insideProviderCards, .bottomSummary])
    }

    func testAntigravityPrefersFullTranscriptAndDiscoversWorkspaceFallbackWithoutDB() async throws {
        guard let gitPath = ProcessRunner.resolveExecutable(named: "git") else {
            throw XCTSkip("git executable not available")
        }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("AntigravityFullTranscriptTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let repoURL = root.appendingPathComponent("fallback-repo", isDirectory: true)
        let srcDir = repoURL.appendingPathComponent("Sources", isDirectory: true)
        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)

        let runner = ProcessRunner()
        @discardableResult
        func runGit(_ args: [String]) async throws -> String {
            let out = try await runner.run(
                executablePath: gitPath,
                arguments: ["--no-optional-locks", "-C", repoURL.path] + args,
                environment: ProcessRunner.defaultEnvironment().merging(["GIT_OPTIONAL_LOCKS": "0"]) { _, new in new },
                standardInput: nil,
                timeout: 10
            )
            XCTAssertEqual(out.exitCode, 0, out.utf8Stderr)
            return out.utf8Stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        try await runGit(["init", "-b", "main"])
        try await runGit(["config", "user.name", "Sample Developer"])
        try await runGit(["config", "user.email", "murat@example.com"])
        try await runGit(["config", "commit.gpgsign", "false"])

        let fileA = srcDir.appendingPathComponent("Alpha.swift")
        try Data("struct Alpha {}\n".utf8).write(to: fileA)
        try await runGit(["add", "."])
        let banner1 = try await runGit(["commit", "-m", "feat: first"])

        try Data("struct Alpha { let x = 1 }\n".utf8).write(to: fileA)
        try await runGit(["add", "."])
        let banner2 = try await runGit(["commit", "-m", "feat: second"])

        let agyBrainDir = root.appendingPathComponent("agy/brain", isDirectory: true)
        let agyLogsDir = agyBrainDir.appendingPathComponent("conv-full/.system_generated/logs", isDirectory: true)
        try fm.createDirectory(at: agyLogsDir, withIntermediateDirectories: true)

        // Compact transcript.jsonl only mentions banner1
        let compactLine = """
        {"step_index":1,"type":"GENERIC","content":"\(banner1.replacingOccurrences(of: "\n", with: "\\n"))"}
        """
        try Data(compactLine.utf8).write(to: agyLogsDir.appendingPathComponent("transcript.jsonl"))

        // Full transcript_full.jsonl has PLANNER_RESPONSE Path + both banners
        let fullLines = """
        {"step_index":1,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"read_file","args":{"Path":"\(fileA.path)"}}]}
        {"step_index":2,"type":"GENERIC","content":"\(banner1.replacingOccurrences(of: "\n", with: "\\n"))"}
        {"step_index":3,"type":"GENERIC","content":"\(banner2.replacingOccurrences(of: "\n", with: "\\n"))"}
        """
        try Data(fullLines.utf8).write(to: agyLogsDir.appendingPathComponent("transcript_full.jsonl"))

        let scanner = LocalGitRepositoryScanner(
            processRunner: runner,
            gitExecutablePath: gitPath,
            antigravitySummariesDBURL: root.appendingPathComponent("missing/conversation_summaries.db"),
            antigravityBrainDirectory: agyBrainDir,
            codexSessionsDirectory: root.appendingPathComponent("empty-codex/sessions", isDirectory: true),
            codexThreadHistoryURL: root.appendingPathComponent("empty-codex/thread_history_1.sqlite"),
            claudeProjectsDirectory: root.appendingPathComponent("empty-claude/projects", isDirectory: true),
            claudeJSONURL: root.appendingPathComponent("empty-claude/.claude.json")
        )

        let repos = await scanner.scanRepositories()
        XCTAssertEqual(repos.count, 1)
        let repo = try XCTUnwrap(repos.first)
        XCTAssertEqual(repo.rootPath, repoURL.resolvingSymlinksInPath().standardizedFileURL.path)
        XCTAssertTrue(repo.associatedProviders.contains(.antigravity))
        XCTAssertEqual(repo.commits.count, 2)
        XCTAssertTrue(repo.commits.allSatisfy { $0.origin.providerID == .antigravity })
    }
}
