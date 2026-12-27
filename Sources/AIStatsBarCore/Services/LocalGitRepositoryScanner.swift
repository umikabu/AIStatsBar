import Foundation
import SQLite3
import os

/// 4-layer attribution resolver identifying whether a commit came from an AI agent, GitHub Web, bot, or local CLI.
public enum GitCommitOriginResolver {
    public static func resolve(
        hash: String,
        authorName: String,
        authorEmail: String,
        committerName: String,
        committerEmail: String,
        trailers: [String],
        isSigned: Bool,
        transcriptEvidenceByPrefix7: [String: ProviderID]
    ) -> CommitOrigin {
        // Layer 1: Commit trailers (Co-Authored-By / Generated-By / Signed-off-by)
        for trailer in trailers {
            guard let colonIndex = trailer.firstIndex(of: ":") else { continue }
            let key = trailer[..<colonIndex]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard key == "co-authored-by" || key == "generated-by" || key == "signed-off-by" else {
                continue
            }

            let rawValue = String(trailer[trailer.index(after: colonIndex)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawValue.isEmpty else { continue }
            let lowerValue = rawValue.lowercased()
            let detail = stripEmailAngleBrackets(rawValue) ?? rawValue

            if lowerValue.contains("claude") || lowerValue.contains("anthropic.com") {
                return CommitOrigin(kind: .aiProvider, providerID: .claude, label: "Claude", detail: detail)
            }
            if lowerValue.contains("codex") || lowerValue.contains("openai") {
                return CommitOrigin(kind: .aiProvider, providerID: .codex, label: "Codex", detail: detail)
            }
            if lowerValue.contains("antigravity") || lowerValue.contains("gemini") {
                return CommitOrigin(kind: .aiProvider, providerID: .antigravity, label: "Antigravity", detail: detail)
            }
            if lowerValue.contains("cursor") {
                return CommitOrigin(kind: .aiProvider, providerID: .cursor, label: "Cursor", detail: detail)
            }
            if lowerValue.contains("copilot") {
                return CommitOrigin(kind: .aiProvider, providerID: .copilot, label: "Copilot", detail: detail)
            }
            if lowerValue.contains("windsurf") || lowerValue.contains("codeium") {
                return CommitOrigin(kind: .aiProvider, providerID: .windsurf, label: "Windsurf", detail: detail)
            }
        }

        // Layer 2: Author / Committer signature
        let authorNameLower = authorName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let authorEmailLower = authorEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let committerNameLower = committerName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let committerEmailLower = committerEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let authorDisplay = authorName.trimmingCharacters(in: .whitespacesAndNewlines)

        if authorNameLower == "codex"
            || authorEmailLower == "codex@local"
            || committerNameLower == "codex"
            || committerEmailLower == "codex@local" {
            let detail = authorDisplay.isEmpty ? "Codex <codex@local>" : "\(authorDisplay) <\(authorEmail)>"
            return CommitOrigin(kind: .aiProvider, providerID: .codex, label: "Codex", detail: detail)
        }

        if authorNameLower.contains("claude")
            || authorEmailLower.contains("anthropic.com")
            || committerNameLower.contains("claude")
            || committerEmailLower.contains("anthropic.com") {
            let detail = authorDisplay.isEmpty ? "Claude" : authorDisplay
            return CommitOrigin(kind: .aiProvider, providerID: .claude, label: "Claude", detail: detail)
        }

        if authorNameLower.contains("antigravity")
            || authorEmailLower.contains("antigravity")
            || committerNameLower.contains("antigravity")
            || committerEmailLower.contains("antigravity") {
            let detail = authorDisplay.isEmpty ? "Antigravity" : authorDisplay
            return CommitOrigin(kind: .aiProvider, providerID: .antigravity, label: "Antigravity", detail: detail)
        }

        if committerNameLower == "github" && committerEmailLower == "noreply@github.com" {
            return CommitOrigin(kind: .githubWeb, providerID: nil, label: "GitHub", detail: "GitHub Web / PR")
        }

        if authorNameLower.contains("dependabot")
            || authorEmailLower.contains("dependabot")
            || authorNameLower.contains("renovate")
            || authorEmailLower.contains("renovate")
            || authorNameLower.contains("[bot]")
            || authorEmailLower.contains("[bot]") {
            return CommitOrigin(
                kind: .bot,
                providerID: nil,
                label: "Bot",
                detail: authorDisplay.isEmpty ? "Automated Bot" : authorDisplay
            )
        }

        // Layer 3: Local AI transcript SHA correlation
        let prefix7 = String(hash.prefix(7)).lowercased()
        if prefix7.count == 7, let matchedProvider = transcriptEvidenceByPrefix7[prefix7] {
            let label: String
            switch matchedProvider {
            case .antigravity:
                label = "Antigravity"
            case .claude:
                label = "Claude"
            case .codex:
                label = "Codex"
            default:
                label = matchedProvider.displayName
            }
            return CommitOrigin(
                kind: .aiProvider,
                providerID: matchedProvider,
                label: label,
                detail: "Matched \(matchedProvider.displayName) session log"
            )
        }

        // Layer 4: Fallback to Local CLI
        return CommitOrigin(
            kind: .localCLI,
            providerID: nil,
            label: "CLI",
            detail: isSigned ? "Local Git (Signed)" : "Local Git"
        )
    }

    private static func stripEmailAngleBrackets(_ raw: String) -> String? {
        guard let ltIndex = raw.firstIndex(of: "<") else {
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let prefix = raw[..<ltIndex].trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix.isEmpty ? nil : prefix
    }
}

/// Pure parsers for git CLI output and AI transcript commit stdout evidence.
public enum GitOutputParser {
    private static let commitBannerRegex = try? NSRegularExpression(
        pattern: #"\[[^\]]+\s([0-9a-fA-F]{7,40})\]"#
    )
    private static let aheadRegex = try? NSRegularExpression(pattern: #"ahead\s+(\d+)"#)
    private static let behindRegex = try? NSRegularExpression(pattern: #"behind\s+(\d+)"#)
    private static let filesChangedRegex = try? NSRegularExpression(pattern: #"(\d+)\s+files?\s+changed"#)
    private static let insertionsRegex = try? NSRegularExpression(pattern: #"(\d+)\s+insertions?"#)
    private static let deletionsRegex = try? NSRegularExpression(pattern: #"(\d+)\s+deletions?"#)

    /// Extracts normalized 7-character lowercase SHA prefixes from `git commit` banner output (e.g. `[main 623423a]`).
    public static func extractCommitHashesFromCommandOutput(_ text: String) -> [String] {
        guard !text.isEmpty, text.contains("["), text.contains("]"), let regex = commitBannerRegex else { return [] }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, options: [], range: nsRange)
        var hashes: [String] = []
        hashes.reserveCapacity(matches.count)

        for match in matches {
            guard match.numberOfRanges > 1,
                  let range = Range(match.range(at: 1), in: text) else {
                continue
            }
            let hex = String(text[range].prefix(7)).lowercased()
            if hex.count == 7 {
                hashes.append(hex)
            }
        }
        return hashes
    }

    public static func parseStatusPorcelainV2(
        _ output: String
    ) -> (branch: String, isDetached: Bool, ahead: Int, behind: Int, dirtyCount: Int) {
        var branch = "HEAD"
        var oidPrefix = ""
        var isDetached = false
        var ahead = 0
        var behind = 0
        var dirtyCount = 0

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.hasPrefix("# branch.oid ") {
                let rawOID = String(line.dropFirst("# branch.oid ".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if rawOID != "(initial)" && !rawOID.isEmpty {
                    oidPrefix = String(rawOID.prefix(7))
                }
            } else if line.hasPrefix("# branch.head ") {
                let headValue = String(line.dropFirst("# branch.head ".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if headValue == "(detached)" {
                    isDetached = true
                    branch = oidPrefix.isEmpty ? "HEAD" : "HEAD (\(oidPrefix))"
                } else if !headValue.isEmpty {
                    branch = headValue
                }
            } else if line.hasPrefix("# branch.ab ") {
                let abValue = String(line.dropFirst("# branch.ab ".count))
                for part in abValue.split(separator: " ") {
                    if part.hasPrefix("+"), let value = Int(part.dropFirst()) {
                        ahead = max(0, value)
                    } else if part.hasPrefix("-"), let value = Int(part.dropFirst()) {
                        behind = max(0, value)
                    }
                }
            } else if !line.hasPrefix("# ") && !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if !line.hasPrefix("! ") {
                    dirtyCount += 1
                }
            }
        }

        if isDetached && branch == "HEAD" && !oidPrefix.isEmpty {
            branch = "HEAD (\(oidPrefix))"
        }

        return (branch, isDetached, ahead, behind, dirtyCount)
    }

    public static func parseWorktreeListPorcelain(_ output: String) -> [GitWorktreeInfo] {
        var results: [GitWorktreeInfo] = []
        var currentPath: String?
        var currentHead: String?
        var currentBranch: String?

        func flushStanza() {
            guard let path = currentPath, !path.isEmpty else { return }
            let isMain = results.isEmpty
            results.append(
                GitWorktreeInfo(
                    path: path,
                    displayName: URL(fileURLWithPath: path).lastPathComponent,
                    branchName: currentBranch,
                    headHash: currentHead,
                    isMain: isMain
                )
            )
            currentPath = nil
            currentHead = nil
            currentBranch = nil
        }

        for rawLine in output.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flushStanza()
                continue
            }
            if line.hasPrefix("worktree ") {
                flushStanza()
                currentPath = String(line.dropFirst("worktree ".count))
            } else if line.hasPrefix("HEAD ") {
                currentHead = String(line.dropFirst("HEAD ".count))
            } else if line.hasPrefix("branch ") {
                let ref = String(line.dropFirst("branch ".count))
                if ref.hasPrefix("refs/heads/") {
                    currentBranch = String(ref.dropFirst("refs/heads/".count))
                } else {
                    currentBranch = ref
                }
            }
        }
        flushStanza()

        return results
    }

    public static func parseBranchesForEachRef(
        _ output: String,
        worktrees: [GitWorktreeInfo] = []
    ) -> [GitBranchInfo] {
        var branches: [GitBranchInfo] = []

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard !line.isEmpty else { continue }
            let fields = line.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 6 else { continue }

            let headMarker = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let name = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }

            let headHash = fields[2].trimmingCharacters(in: .whitespacesAndNewlines)
            let upstreamRaw = fields[3].trimmingCharacters(in: .whitespacesAndNewlines)
            let trackRaw = fields[4].trimmingCharacters(in: .whitespacesAndNewlines)
            let unixRaw = fields[5].trimmingCharacters(in: .whitespacesAndNewlines)

            let aheadCount = firstIntMatch(aheadRegex, in: trackRaw) ?? 0
            let behindCount = firstIntMatch(behindRegex, in: trackRaw) ?? 0
            let lastCommitAt = TimeInterval(unixRaw).map { Date(timeIntervalSince1970: $0) }
            let linkedWT = worktrees.first(where: { !$0.isMain && $0.branchName == name })
                ?? worktrees.first(where: { $0.branchName == name })

            branches.append(
                GitBranchInfo(
                    name: name,
                    headHash: headHash,
                    isCurrent: headMarker == "*",
                    upstreamName: upstreamRaw.isEmpty ? nil : upstreamRaw,
                    aheadCount: aheadCount,
                    behindCount: behindCount,
                    lastCommitAt: lastCommitAt,
                    worktreePath: linkedWT?.path
                )
            )
        }

        return branches
    }

    public static func parseDecorations(
        _ raw: String,
        localBranchNames: Set<String> = [],
        worktrees: [GitWorktreeInfo] = [],
        commitHash: String = ""
    ) -> [GitRefLabel] {
        let trimmedRaw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var labels: [GitRefLabel] = []
        var seen: Set<String> = []

        func appendUnique(_ label: GitRefLabel) {
            if seen.insert(label.id).inserted {
                labels.append(label)
            }
        }

        if !trimmedRaw.isEmpty {
            for part in trimmedRaw.split(separator: ",") {
                let item = String(part).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !item.isEmpty else { continue }

                if item.hasPrefix("HEAD -> ") {
                    let branch = String(item.dropFirst("HEAD -> ".count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    appendUnique(GitRefLabel(name: "HEAD", kind: .head))
                    if !branch.isEmpty {
                        appendUnique(GitRefLabel(name: branch, kind: .localBranch))
                    }
                } else if item == "HEAD" {
                    appendUnique(GitRefLabel(name: "HEAD", kind: .head))
                } else if item.hasPrefix("tag: ") {
                    let tagName = String(item.dropFirst("tag: ".count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !tagName.isEmpty {
                        appendUnique(GitRefLabel(name: tagName, kind: .tag))
                    }
                } else if localBranchNames.contains(item) {
                    appendUnique(GitRefLabel(name: item, kind: .localBranch))
                } else if item.hasPrefix("origin/") || item.hasPrefix("upstream/") || (!localBranchNames.isEmpty && item.contains("/")) {
                    appendUnique(GitRefLabel(name: item, kind: .remoteBranch))
                } else {
                    appendUnique(GitRefLabel(name: item, kind: .localBranch))
                }
            }
        }

        if !commitHash.isEmpty {
            for wt in worktrees where !wt.isMain {
                let matchesHash = wt.headHash == commitHash
                let matchesBranch = wt.branchName.map { branch in
                    labels.contains(where: { $0.kind == .localBranch && $0.name == branch })
                } ?? false
                if matchesHash || matchesBranch {
                    appendUnique(GitRefLabel(name: wt.displayName, kind: .worktree))
                }
            }
        }

        return labels
    }

    public static func parseLogOutput(
        _ output: String,
        localBranchNames: Set<String> = [],
        worktrees: [GitWorktreeInfo] = [],
        evidenceByPrefix7: [String: ProviderID] = [:]
    ) -> [GitCommitNode] {
        guard !output.isEmpty else { return [] }
        var commits: [GitCommitNode] = []

        for rawRecord in output.split(separator: "\u{1E}", omittingEmptySubsequences: true) {
            let record = String(rawRecord).trimmingCharacters(in: .newlines)
            guard !record.isEmpty else { continue }
            let fields = record.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 12 else { continue }

            let hash = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !hash.isEmpty else { continue }

            let shortHashRaw = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
            let shortHash = shortHashRaw.isEmpty ? String(hash.prefix(7)) : shortHashRaw
            let parentHashes = fields[2]
                .split(whereSeparator: \.isWhitespace)
                .map(String.init)
                .filter { !$0.isEmpty }
            let timestamp = TimeInterval(fields[3].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            let committedAt = Date(timeIntervalSince1970: timestamp)
            let authorName = fields[4].trimmingCharacters(in: .whitespacesAndNewlines)
            let authorEmail = fields[5].trimmingCharacters(in: .whitespacesAndNewlines)
            let committerName = fields[6].trimmingCharacters(in: .whitespacesAndNewlines)
            let committerEmail = fields[7].trimmingCharacters(in: .whitespacesAndNewlines)
            let decorationsRaw = fields[8]
            let gpgStatus = fields[9].trimmingCharacters(in: .whitespacesAndNewlines)
            let isSigned = gpgStatus == "G" || gpgStatus == "U" || gpgStatus == "Y"
            let subject = fields[10].trimmingCharacters(in: .whitespacesAndNewlines)
            let trailers = fields[11]
                .split(separator: "\u{1D}", omittingEmptySubsequences: true)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            let refs = parseDecorations(
                decorationsRaw,
                localBranchNames: localBranchNames,
                worktrees: worktrees,
                commitHash: hash
            )

            let origin = GitCommitOriginResolver.resolve(
                hash: hash,
                authorName: authorName,
                authorEmail: authorEmail,
                committerName: committerName,
                committerEmail: committerEmail,
                trailers: trailers,
                isSigned: isSigned,
                transcriptEvidenceByPrefix7: evidenceByPrefix7
            )

            commits.append(
                GitCommitNode(
                    hash: hash,
                    shortHash: shortHash,
                    parentHashes: parentHashes,
                    subject: subject,
                    authorName: authorName,
                    authorEmail: authorEmail,
                    committerName: committerName,
                    committerEmail: committerEmail,
                    committedAt: committedAt,
                    refs: refs,
                    trailers: trailers,
                    origin: origin,
                    isSigned: isSigned
                )
            )
        }

        return commits
    }

    public static func parseShortStat(_ output: String) -> GitCommitStats? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return GitCommitStats(filesChanged: 0, insertions: 0, deletions: 0)
        }
        guard let files = firstIntMatch(filesChangedRegex, in: trimmed) else {
            return nil
        }
        let insertions = firstIntMatch(insertionsRegex, in: trimmed) ?? 0
        let deletions = firstIntMatch(deletionsRegex, in: trimmed) ?? 0
        return GitCommitStats(filesChanged: files, insertions: insertions, deletions: deletions)
    }

    private static func firstIntMatch(_ regex: NSRegularExpression?, in text: String) -> Int? {
        guard let regex, !text.isEmpty else { return nil }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: nsRange),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return Int(text[range])
    }
}

/// Read-only local git repository & worktree scanner correlating branches, DAG history, and AI commit origins.
public final class LocalGitRepositoryScanner: Sendable {
    private struct CachedTranscriptEvidence: Sendable {
        let fileSize: UInt64
        let modifiedAt: Date
        let directories: [String]
        let commitPrefix7s: [String]
    }

    private struct CachedCodexSQLiteEvidence: Sendable {
        let dbSize: UInt64
        let dbModifiedAt: Date
        let walSize: UInt64
        let walModifiedAt: Date?
        let cutoffMs: Int64
        let directories: [String]
        let commitPrefix7s: [String]
    }

    private struct DiscoveryAndEvidence: Sendable {
        var providersByDirectory: [String: Set<ProviderID>] = [:]
        var evidenceByPrefix7: [String: ProviderID] = [:]

        mutating func addDirectory(_ rawPath: String, provider: ProviderID?) {
            let normalized = LocalGitRepositoryScanner.normalizePath(rawPath)
            guard !normalized.isEmpty else { return }
            if let provider {
                providersByDirectory[normalized, default: []].insert(provider)
            } else if providersByDirectory[normalized] == nil {
                providersByDirectory[normalized] = []
            }
        }

        mutating func addCommitEvidence(_ prefix7: String, provider: ProviderID) {
            let normalized = String(prefix7.prefix(7)).lowercased()
            guard normalized.count == 7 else { return }
            if evidenceByPrefix7[normalized] == nil {
                evidenceByPrefix7[normalized] = provider
            }
        }
    }

    private struct AntigravityGenericLineDTO: Decodable {
        let type: String?
        let content: String?
    }

    private struct AntigravityPlannerLineDTO: Decodable {
        struct ToolCallDTO: Decodable {
            struct FlexibleArgString: Decodable {
                let value: String?

                init(from decoder: Decoder) throws {
                    let container = try decoder.singleValueContainer()
                    self.value = try? container.decode(String.self)
                }
            }

            let args: [String: FlexibleArgString]?
            let arguments: [String: FlexibleArgString]?

            var mergedArgs: [String: FlexibleArgString] {
                args ?? arguments ?? [:]
            }
        }

        let type: String?
        let toolCalls: [ToolCallDTO]?

        enum CodingKeys: String, CodingKey {
            case type
            case toolCalls = "tool_calls"
        }
    }

    private struct ClaudeLineEvidenceDTO: Decodable {
        struct MessageDTO: Decodable {
            struct ContentBlockDTO: Decodable {
                let type: String?
                let text: String?
                let contentText: String?

                enum CodingKeys: String, CodingKey {
                    case type
                    case text
                    case content
                }

                init(from decoder: Decoder) throws {
                    let container = try decoder.container(keyedBy: CodingKeys.self)
                    self.type = try container.decodeIfPresent(String.self, forKey: .type)
                    self.text = try container.decodeIfPresent(String.self, forKey: .text)
                    if let direct = try? container.decodeIfPresent(String.self, forKey: .content) {
                        self.contentText = direct
                    } else if let nested = try? container.decodeIfPresent([NestedTextDTO].self, forKey: .content) {
                        self.contentText = nested.compactMap(\.text).joined(separator: "\n")
                    } else {
                        self.contentText = nil
                    }
                }

                private struct NestedTextDTO: Decodable {
                    let text: String?
                }
            }

            let content: [ContentBlockDTO]?

            enum CodingKeys: String, CodingKey {
                case content
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.content = try? container.decode([ContentBlockDTO].self, forKey: .content)
            }
        }

        let cwd: String?
        let message: MessageDTO?
    }

    private struct CodexRolloutEvidenceLineDTO: Decodable {
        struct PayloadDTO: Decodable {
            let type: String?
            let cwd: String?
            let output: String?
            let item: ItemDTO?
        }

        struct ItemDTO: Decodable {
            let aggregatedOutput: String?
            let output: String?
        }

        let type: String?
        let payload: PayloadDTO?
    }

    private let processRunner: any ProcessRunning
    private let gitExecutablePath: String?
    private let antigravitySummariesDBURL: URL
    private let antigravityBrainDirectory: URL
    private let codexSessionsDirectory: URL
    private let codexThreadHistoryURL: URL
    private let claudeProjectsDirectory: URL
    private let claudeJSONURL: URL
    private let folderAccess: FolderAccessStore
    private let maxCandidates = 64
    private let maxTranscriptsPerProvider = 45
    private let lookbackWindowSeconds: TimeInterval = 30 * 24 * 60 * 60

    private let transcriptEvidenceCacheLock = OSAllocatedUnfairLock<[String: CachedTranscriptEvidence]>(initialState: [:])
    private let codexSQLiteEvidenceCacheLock = OSAllocatedUnfairLock<CachedCodexSQLiteEvidence?>(initialState: nil)
    private let commitStatsCacheLock = OSAllocatedUnfairLock<[String: GitCommitStats]>(initialState: [:])

    public init(
        processRunner: any ProcessRunning = ProcessRunner(),
        gitExecutablePath: String? = ProcessRunner.resolveExecutable(
            named: "git",
            preferredPaths: ["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"]
        ),
        antigravitySummariesDBURL: URL? = nil,
        antigravityBrainDirectory: URL? = nil,
        codexSessionsDirectory: URL? = nil,
        codexThreadHistoryURL: URL? = nil,
        claudeProjectsDirectory: URL? = nil,
        claudeJSONURL: URL? = nil,
        folderAccess: FolderAccessStore = .shared
    ) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.folderAccess = folderAccess

        self.processRunner = processRunner
        self.gitExecutablePath = gitExecutablePath

        let resolvedBrainDir = antigravityBrainDirectory
            ?? home.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
        self.antigravityBrainDirectory = resolvedBrainDir
        self.antigravitySummariesDBURL = antigravitySummariesDBURL
            ?? resolvedBrainDir
                .deletingLastPathComponent()
                .appendingPathComponent("conversation_summaries.db", isDirectory: false)

        let resolvedCodexSessions = codexSessionsDirectory
            ?? home.appendingPathComponent(".codex/sessions", isDirectory: true)
        self.codexSessionsDirectory = resolvedCodexSessions
        self.codexThreadHistoryURL = codexThreadHistoryURL
            ?? resolvedCodexSessions
                .deletingLastPathComponent()
                .appendingPathComponent("thread_history_1.sqlite", isDirectory: false)

        let resolvedClaudeProjects = claudeProjectsDirectory
            ?? home.appendingPathComponent(".claude/projects", isDirectory: true)
        self.claudeProjectsDirectory = resolvedClaudeProjects
        if let claudeJSONURL {
            self.claudeJSONURL = claudeJSONURL
        } else if let claudeProjectsDirectory {
            self.claudeJSONURL = claudeProjectsDirectory
                .deletingLastPathComponent()
                .appendingPathComponent(".claude.json", isDirectory: false)
        } else {
            self.claudeJSONURL = home.appendingPathComponent(".claude.json", isDirectory: false)
        }
    }

    /// Notes in `folderAccess` which guarded folders hold projects, without opening those folders.
    /// Reads only where each session started, so it takes a moment instead of a full transcript scan;
    /// `scanRepositories` adds whatever this misses.
    public func findProtectedProjectFolders(now: Date = Date()) {
        var paths = Set(readAntigravityWorkspacePaths() + readClaudeProjectPaths())
        let cutoffDate = now.addingTimeInterval(-lookbackWindowSeconds)
        for directory in [claudeProjectsDirectory, codexSessionsDirectory] {
            paths.formUnion(readSessionStartPaths(in: directory, since: cutoffDate))
        }
        for path in paths where FileManager.default.fileExists(atPath: path) {
            _ = canInspect(path)
        }
    }

    private func readClaudeProjectPaths() -> [String] {
        guard let data = try? Data(contentsOf: claudeJSONURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let projects = root["projects"] as? [String: Any] else {
            return []
        }
        return projects.keys.filter { !$0.isEmpty }
    }

    private func readSessionStartPaths(in directory: URL, since cutoffDate: Date) -> Set<String> {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var transcripts: [(url: URL, modifiedAt: Date)] = []
        for case let url as URL in enumerator where url.pathExtension.lowercased() == "jsonl" {
            if let meta = fileMetadata(of: url), meta.modifiedAt >= cutoffDate {
                transcripts.append((url, meta.modifiedAt))
            }
        }

        var paths: Set<String> = []
        for transcript in transcripts.sorted(by: { $0.modifiedAt > $1.modifiedAt }).prefix(300) {
            guard let handle = try? FileHandle(forReadingFrom: transcript.url) else { continue }
            defer { try? handle.close() }
            guard let head = try? handle.read(upToCount: 65_536) else { continue }
            let text = String(decoding: head, as: UTF8.self)
            guard let match = text.firstMatch(of: /"cwd"\s*:\s*("(?:[^"\\]|\\.)*")/),
                  let path = try? JSONDecoder().decode(String.self, from: Data(match.1.utf8)),
                  path.hasPrefix("/") else {
                continue
            }
            paths.insert(path)
        }
        return paths
    }

    public func scanRepositories(
        manualPaths: [String] = [],
        hiddenPaths: [String] = [],
        now: Date = Date()
    ) async -> [GitRepositorySnapshot] {
        guard let gitExecutablePath else { return [] }

        let cutoffDate = now.addingTimeInterval(-lookbackWindowSeconds)
        var discovery = collectDiscoveryAndEvidence(since: cutoffDate)

        var manualRootsNormalized: Set<String> = []
        for manualPath in manualPaths {
            let normalized = Self.normalizePath(manualPath)
            guard !normalized.isEmpty else { continue }
            manualRootsNormalized.insert(normalized)
            discovery.addDirectory(normalized, provider: nil)
        }

        let hiddenRootsNormalized = Set(hiddenPaths.map(Self.normalizePath).filter { !$0.isEmpty })

        let fileManager = FileManager.default
        let homeNormalized = Self.normalizePath(fileManager.homeDirectoryForCurrentUser.path)
        let homeHasGitRepo = fileManager.fileExists(atPath: URL(fileURLWithPath: homeNormalized).appendingPathComponent(".git").path)

        let existingDirectories = discovery.providersByDirectory.keys.filter { path in
            guard path != "/" else { return false }
            if path == homeNormalized && !homeHasGitRepo {
                return false
            }
            var isDir: ObjCBool = false
            return fileManager.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue && canInspect(path)
        }
        let manualCandidates = existingDirectories.filter { manualRootsNormalized.contains($0) }.sorted()
        let autoCandidates = existingDirectories
            .filter { !manualRootsNormalized.contains($0) }
            .sorted { lhs, rhs in
                let lhsDepth = lhs.split(separator: "/").count
                let rhsDepth = rhs.split(separator: "/").count
                if lhsDepth != rhsDepth {
                    return lhsDepth < rhsDepth
                }
                return lhs < rhs
            }
        let candidateDirectories = Array((manualCandidates + autoCandidates).prefix(max(maxCandidates, manualCandidates.count)))

        guard !candidateDirectories.isEmpty else { return [] }

        struct ResolvedCandidate: Sendable {
            let canonicalRoot: String
            let providers: Set<ProviderID>
            let isManual: Bool
        }

        let gitEnv: [String: String] = {
            var env = ProcessRunner.defaultEnvironment()
            env["GIT_OPTIONAL_LOCKS"] = "0"
            return env
        }()

        let resolvedCandidates: [ResolvedCandidate] = await withTaskGroup(of: ResolvedCandidate?.self) { group in
            let maxConcurrent = 4
            var iterator = candidateDirectories.makeIterator()

            for _ in 0..<maxConcurrent {
                guard let dirPath = iterator.next() else { break }
                let providers = discovery.providersByDirectory[dirPath] ?? []
                let isManual = manualRootsNormalized.contains(dirPath)
                group.addTask { [self] in
                    guard let canonicalRoot = await self.resolveCanonicalRepoRoot(
                        gitPath: gitExecutablePath,
                        directory: dirPath,
                        environment: gitEnv
                    ) else {
                        return nil
                    }
                    return ResolvedCandidate(canonicalRoot: canonicalRoot, providers: providers, isManual: isManual)
                }
            }

            var items: [ResolvedCandidate] = []
            while let item = await group.next() {
                if let item {
                    items.append(item)
                }
                if let dirPath = iterator.next() {
                    let providers = discovery.providersByDirectory[dirPath] ?? []
                    let isManual = manualRootsNormalized.contains(dirPath)
                    group.addTask { [self] in
                        guard let canonicalRoot = await self.resolveCanonicalRepoRoot(
                            gitPath: gitExecutablePath,
                            directory: dirPath,
                            environment: gitEnv
                        ) else {
                            return nil
                        }
                        return ResolvedCandidate(canonicalRoot: canonicalRoot, providers: providers, isManual: isManual)
                    }
                }
            }
            return items
        }

        var mergedProvidersByRoot: [String: Set<ProviderID>] = [:]
        var manualFlagByRoot: [String: Bool] = [:]

        for item in resolvedCandidates {
            guard !hiddenRootsNormalized.contains(item.canonicalRoot) else { continue }
            mergedProvidersByRoot[item.canonicalRoot, default: []].formUnion(item.providers)
            if item.isManual || manualRootsNormalized.contains(item.canonicalRoot) {
                manualFlagByRoot[item.canonicalRoot] = true
            }
        }

        let uniqueRoots = mergedProvidersByRoot.keys.sorted()
        guard !uniqueRoots.isEmpty else { return [] }

        let evidenceByPrefix7 = discovery.evidenceByPrefix7
        let snapshots: [GitRepositorySnapshot] = await withTaskGroup(of: GitRepositorySnapshot?.self) { group in
            let maxConcurrent = 4
            var iterator = uniqueRoots.makeIterator()

            for _ in 0..<maxConcurrent {
                guard let rootPath = iterator.next() else { break }
                let initialProviders = mergedProvidersByRoot[rootPath] ?? []
                let isPinnedManual = manualFlagByRoot[rootPath] ?? false
                group.addTask { [self] in
                    await self.inspectRepository(
                        gitPath: gitExecutablePath,
                        rootPath: rootPath,
                        initialProviders: initialProviders,
                        isPinnedManual: isPinnedManual,
                        evidenceByPrefix7: evidenceByPrefix7,
                        cutoffDate: cutoffDate,
                        environment: gitEnv
                    )
                }
            }

            var collected: [GitRepositorySnapshot] = []
            while let snapshot = await group.next() {
                if let snapshot {
                    collected.append(snapshot)
                }
                if let rootPath = iterator.next() {
                    let initialProviders = mergedProvidersByRoot[rootPath] ?? []
                    let isPinnedManual = manualFlagByRoot[rootPath] ?? false
                    group.addTask { [self] in
                        await self.inspectRepository(
                            gitPath: gitExecutablePath,
                            rootPath: rootPath,
                            initialProviders: initialProviders,
                            isPinnedManual: isPinnedManual,
                            evidenceByPrefix7: evidenceByPrefix7,
                            cutoffDate: cutoffDate,
                            environment: gitEnv
                        )
                    }
                }
            }
            return collected
        }

        return snapshots.sorted { lhs, rhs in
            let lhsDate = lhs.lastCommitAt ?? .distantPast
            let rhsDate = rhs.lastCommitAt ?? .distantPast
            if lhsDate != rhsDate {
                return lhsDate > rhsDate
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public func fetchCommitStats(rootPath: String, commitHash: String) async -> GitCommitStats? {
        guard let gitExecutablePath,
              (7...40).contains(commitHash.count),
              commitHash.allSatisfy(\.isHexDigit) else {
            return nil
        }
        let normalizedRoot = Self.normalizePath(rootPath)
        let cacheKey = "\(normalizedRoot):\(commitHash)"
        if let cached = commitStatsCacheLock.withLock({ $0[cacheKey] }) {
            return cached
        }

        guard let output = await runGit(
            gitPath: gitExecutablePath,
            directory: normalizedRoot,
            arguments: ["show", "--shortstat", "--format=", commitHash, "--"],
            timeout: 3
        ) else {
            return nil
        }

        guard let stats = GitOutputParser.parseShortStat(output) else {
            return nil
        }
        commitStatsCacheLock.withLock { cache in
            cache[cacheKey] = stats
            if cache.count > 256 {
                let keysToDrop = cache.count - 256
                for key in cache.keys.prefix(keysToDrop) {
                    cache.removeValue(forKey: key)
                }
            }
        }
        return stats
    }

    // MARK: - Folder Permissions

    /// Whether `git` can run in `directory` without macOS asking for a folder permission.
    /// A linked worktree also counts the main repository it points to.
    private func canInspect(_ directory: String) -> Bool {
        guard folderAccess.allowsReading(directory) else { return false }
        var current = URL(fileURLWithPath: directory, isDirectory: true)
        while current.path != "/" {
            let gitURL = current.appendingPathComponent(".git", isDirectory: false)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: gitURL.path, isDirectory: &isDirectory) {
                guard !isDirectory.boolValue,
                      let link = try? String(contentsOf: gitURL, encoding: .utf8),
                      link.hasPrefix("gitdir:") else {
                    return true
                }
                let target = link.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                return folderAccess.allowsReading(URL(fileURLWithPath: target, relativeTo: current).path)
            }
            current.deleteLastPathComponent()
        }
        return true
    }

    /// `git worktree list` opens every linked worktree, wherever it is.
    private func canListWorktrees(commonDirectory: String) -> Bool {
        let linksURL = URL(fileURLWithPath: commonDirectory).appendingPathComponent("worktrees", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: linksURL.path)) ?? []
        return names.allSatisfy { name in
            let linkURL = linksURL.appendingPathComponent(name).appendingPathComponent("gitdir")
            guard let path = try? String(contentsOf: linkURL, encoding: .utf8) else { return true }
            return folderAccess.allowsReading(path)
        }
    }

    // MARK: - Git Inspection

    private func resolveCanonicalRepoRoot(
        gitPath: String,
        directory: String,
        environment: [String: String]? = nil
    ) async -> String? {
        guard let output = await runGit(
            gitPath: gitPath,
            directory: directory,
            arguments: ["rev-parse", "--path-format=absolute", "--git-common-dir", "--show-toplevel"],
            timeout: 3,
            environment: environment
        ) else {
            return nil
        }

        let lines = output
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard lines.count >= 2 else { return nil }

        let commonDir = Self.normalizePath(lines[0])
        let showTopLevel = Self.normalizePath(lines[1])

        if URL(fileURLWithPath: commonDir).lastPathComponent == ".git" {
            return Self.normalizePath(URL(fileURLWithPath: commonDir).deletingLastPathComponent().path)
        }

        if canListWorktrees(commonDirectory: commonDir), let worktreesOutput = await runGit(
            gitPath: gitPath,
            directory: showTopLevel,
            arguments: ["worktree", "list", "--porcelain"],
            timeout: 3,
            environment: environment
        ) {
            let worktrees = GitOutputParser.parseWorktreeListPorcelain(worktreesOutput)
            if let mainPath = worktrees.first?.path, !mainPath.isEmpty {
                return Self.normalizePath(mainPath)
            }
        }

        return showTopLevel
    }

    private func inspectRepository(
        gitPath: String,
        rootPath: String,
        initialProviders: Set<ProviderID>,
        isPinnedManual: Bool,
        evidenceByPrefix7: [String: ProviderID],
        cutoffDate: Date,
        environment: [String: String]? = nil
    ) async -> GitRepositorySnapshot? {
        let resolvedEnv: [String: String]
        if let environment {
            resolvedEnv = environment
        } else {
            var env = ProcessRunner.defaultEnvironment()
            env["GIT_OPTIONAL_LOCKS"] = "0"
            resolvedEnv = env
        }

        async let statusOut = runGit(
            gitPath: gitPath,
            directory: rootPath,
            arguments: ["status", "--porcelain=v2", "--branch"],
            timeout: 4,
            environment: resolvedEnv
        )
        let canListWorktrees = canListWorktrees(commonDirectory: rootPath + "/.git")
        async let worktreeOut = canListWorktrees ? runGit(
            gitPath: gitPath,
            directory: rootPath,
            arguments: ["worktree", "list", "--porcelain"],
            timeout: 4,
            environment: resolvedEnv
        ) : nil
        async let branchOut = runGit(
            gitPath: gitPath,
            directory: rootPath,
            arguments: [
                "for-each-ref",
                "--sort=-committerdate",
                "--count=25",
                "--format=%(HEAD)%1f%(refname:short)%1f%(objectname)%1f%(upstream:short)%1f%(upstream:track)%1f%(committerdate:unix)",
                "refs/heads"
            ],
            timeout: 4,
            environment: resolvedEnv
        )
        async let logOut = runGit(
            gitPath: gitPath,
            directory: rootPath,
            arguments: [
                "log",
                "--topo-order",
                "--branches",
                "--tags",
                "--max-count=55",
                "--format=%x1e%H%x1f%h%x1f%P%x1f%ct%x1f%an%x1f%ae%x1f%cn%x1f%ce%x1f%D%x1f%G?%x1f%s%x1f%(trailers:separator=%x1d)"
            ],
            timeout: 4,
            environment: resolvedEnv
        )

        let statusText = await statusOut
        let worktreeText = await worktreeOut
        let branchText = await branchOut
        let logText = await logOut

        guard let statusText else { return nil }

        let parsedStatus = GitOutputParser.parseStatusPorcelainV2(statusText)
        let worktrees = (worktreeText.map { GitOutputParser.parseWorktreeListPorcelain($0) } ?? [])
            .map { wt in
                GitWorktreeInfo(
                    path: Self.normalizePath(wt.path),
                    displayName: wt.displayName,
                    branchName: wt.branchName,
                    headHash: wt.headHash,
                    isMain: wt.isMain
                )
            }
        let branches = branchText.map { GitOutputParser.parseBranchesForEachRef($0, worktrees: worktrees) } ?? []
        let localBranchNames = Set(branches.map(\.name))

        let commits = logText.map {
            GitOutputParser.parseLogOutput(
                $0,
                localBranchNames: localBranchNames,
                worktrees: worktrees,
                evidenceByPrefix7: evidenceByPrefix7
            )
        } ?? []

        let recentCommits = commits.filter { $0.committedAt >= cutoffDate }
        let totalCommits30d = recentCommits.count
        let aiCommits30d = recentCommits.filter(\.origin.isAI).count

        var providers = initialProviders
        for commit in commits {
            if let providerID = commit.origin.providerID {
                providers.insert(providerID)
            }
        }
        let sortedProviders = providers.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }

        let repoName = URL(fileURLWithPath: rootPath).lastPathComponent
        return GitRepositorySnapshot(
            rootPath: rootPath,
            name: repoName.isEmpty ? rootPath : repoName,
            currentBranch: parsedStatus.branch,
            isDetachedHEAD: parsedStatus.isDetached,
            dirtyFileCount: parsedStatus.dirtyCount,
            aheadCount: parsedStatus.ahead,
            behindCount: parsedStatus.behind,
            branches: branches,
            worktrees: worktrees,
            commits: commits,
            totalCommits30d: totalCommits30d,
            aiCommits30d: aiCommits30d,
            associatedProviders: sortedProviders,
            isPinnedManual: isPinnedManual
        )
    }

    private func runGit(
        gitPath: String,
        directory: String,
        arguments: [String],
        timeout: TimeInterval,
        environment: [String: String]? = nil
    ) async -> String? {
        let resolvedEnv: [String: String]
        if let environment {
            resolvedEnv = environment
        } else {
            var env = ProcessRunner.defaultEnvironment()
            env["GIT_OPTIONAL_LOCKS"] = "0"
            resolvedEnv = env
        }
        let fullArgs = ["--no-optional-locks", "-C", directory] + arguments
        do {
            let output = try await processRunner.run(
                executablePath: gitPath,
                arguments: fullArgs,
                environment: resolvedEnv,
                standardInput: nil,
                timeout: timeout
            )
            guard output.exitCode == 0 else { return nil }
            return output.utf8Stdout
        } catch {
            return nil
        }
    }

    // MARK: - AI Transcript Discovery & Commit Hash Evidence

    private func collectDiscoveryAndEvidence(since cutoffDate: Date) -> DiscoveryAndEvidence {
        var result = DiscoveryAndEvidence()
        collectAntigravityDiscovery(into: &result, since: cutoffDate)
        collectClaudeDiscovery(into: &result, since: cutoffDate)
        collectCodexDiscovery(into: &result, since: cutoffDate)
        return result
    }

    private func collectAntigravityDiscovery(into result: inout DiscoveryAndEvidence, since cutoffDate: Date) {
        for path in readAntigravityWorkspacePaths() {
            result.addDirectory(path, provider: .antigravity)
        }

        let fileManager = FileManager.default
        guard let folders = try? fileManager.contentsOfDirectory(
            at: antigravityBrainDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        var candidates: [(url: URL, fileSize: UInt64, modifiedAt: Date)] = []
        for folderURL in folders {
            let logsDir = folderURL
                .appendingPathComponent(".system_generated", isDirectory: true)
                .appendingPathComponent("logs", isDirectory: true)
            let fullURL = logsDir.appendingPathComponent("transcript_full.jsonl", isDirectory: false)
            let compactURL = logsDir.appendingPathComponent("transcript.jsonl", isDirectory: false)

            if let meta = fileMetadata(of: fullURL), meta.modifiedAt >= cutoffDate {
                candidates.append((fullURL, meta.fileSize, meta.modifiedAt))
            } else if let meta = fileMetadata(of: compactURL), meta.modifiedAt >= cutoffDate {
                candidates.append((compactURL, meta.fileSize, meta.modifiedAt))
            }
        }

        let genericNeedle = Data("GENERIC".utf8)
        let plannerNeedle = Data("PLANNER_RESPONSE".utf8)
        let bracketNeedle = Data("[".utf8)
        let pathArgNeedles = [
            Data("\"Path\"".utf8),
            Data("\"Cwd\"".utf8),
            Data("\"path\"".utf8),
            Data("\"cwd\"".utf8)
        ]
        let geminiPrefix = Self.normalizePath(
            fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".gemini").path
        )
        let agentsPrefix = Self.normalizePath(
            fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".agents").path
        )
        let decoder = JSONDecoder()

        for candidate in candidates.sorted(by: { $0.modifiedAt > $1.modifiedAt }).prefix(maxTranscriptsPerProvider) {
            let evidence = scanTranscriptEvidenceCached(
                url: candidate.url,
                fileSize: candidate.fileSize,
                modifiedAt: candidate.modifiedAt
            ) {
                var dirs: Set<String> = []
                var hashes: Set<String> = []
                LocalMCPUsageScanner.readLinesStreaming(url: candidate.url) { lineData in
                    if lineData.range(of: genericNeedle) != nil,
                       lineData.range(of: bracketNeedle) != nil,
                       let dto = try? decoder.decode(AntigravityGenericLineDTO.self, from: lineData),
                       dto.type == "GENERIC",
                       let content = dto.content {
                        for hash in GitOutputParser.extractCommitHashesFromCommandOutput(content) {
                            hashes.insert(hash)
                        }
                    } else if dirs.count < 4,
                              lineData.range(of: plannerNeedle) != nil,
                              pathArgNeedles.contains(where: { lineData.range(of: $0) != nil }),
                              let planner = try? decoder.decode(AntigravityPlannerLineDTO.self, from: lineData),
                              planner.type == "PLANNER_RESPONSE",
                              let calls = planner.toolCalls {
                        for call in calls {
                            let args = call.mergedArgs
                            for key in ["Path", "Cwd", "path", "cwd"] {
                                guard let rawVal = args[key]?.value else { continue }
                                let cleaned = rawVal
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                                guard cleaned.hasPrefix("/") else { continue }
                                let normalized = Self.normalizePath(cleaned)
                                guard !normalized.hasPrefix(geminiPrefix),
                                      !normalized.hasPrefix(agentsPrefix) else {
                                    continue
                                }
                                var isDir: ObjCBool = false
                                if fileManager.fileExists(atPath: normalized, isDirectory: &isDir) {
                                    let resolvedDir = isDir.boolValue
                                        ? normalized
                                        : URL(fileURLWithPath: normalized).deletingLastPathComponent().path
                                    dirs.insert(resolvedDir)
                                }
                                if dirs.count >= 4 {
                                    break
                                }
                            }
                            if dirs.count >= 4 {
                                break
                            }
                        }
                    }
                }
                return (Array(dirs), Array(hashes))
            }

            for dir in evidence.directories {
                result.addDirectory(dir, provider: .antigravity)
            }
            for hash in evidence.commitPrefix7s {
                result.addCommitEvidence(hash, provider: .antigravity)
            }
        }
    }

    private func readAntigravityWorkspacePaths() -> [String] {
        guard FileManager.default.isReadableFile(atPath: antigravitySummariesDBURL.path) else {
            return []
        }

        let query = """
        SELECT workspace_uris
        FROM conversation_summaries
        WHERE workspace_uris != ''
        ORDER BY last_modified_time DESC
        LIMIT 100
        """

        func queryPaths(uriOrPath: String, flags: Int32) -> [String] {
            var db: OpaquePointer?
            guard sqlite3_open_v2(uriOrPath, &db, flags, nil) == SQLITE_OK, let db else {
                if let db { sqlite3_close(db) }
                return []
            }
            defer { sqlite3_close(db) }
            sqlite3_busy_timeout(db, 2000)

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                return []
            }
            defer { sqlite3_finalize(stmt) }

            var discovered: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let ptr = sqlite3_column_text(stmt, 0) else { continue }
                let rawURIs = String(cString: ptr)
                discovered.append(contentsOf: Self.decodeWorkspaceURIs(rawURIs))
            }
            return discovered
        }

        let direct = queryPaths(
            uriOrPath: antigravitySummariesDBURL.path,
            flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        )
        if !direct.isEmpty {
            return direct
        }

        let escapedPath = antigravitySummariesDBURL.path
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? antigravitySummariesDBURL.path
        return queryPaths(
            uriOrPath: "file:\(escapedPath)?mode=ro&immutable=1",
            flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        )
    }

    private func collectClaudeDiscovery(into result: inout DiscoveryAndEvidence, since cutoffDate: Date) {
        if let claudeJSONData = try? Data(contentsOf: claudeJSONURL),
           !claudeJSONData.isEmpty,
           let root = try? JSONSerialization.jsonObject(with: claudeJSONData) as? [String: Any],
           let projects = root["projects"] as? [String: Any] {
            for projectPath in projects.keys where !projectPath.isEmpty {
                result.addDirectory(projectPath, provider: .claude)
            }
        }

        let fileManager = FileManager.default
        guard let projectDirs = try? fileManager.contentsOfDirectory(
            at: claudeProjectsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        var candidates: [(url: URL, fileSize: UInt64, modifiedAt: Date)] = []
        for dirURL in projectDirs {
            guard let files = try? fileManager.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for fileURL in files where fileURL.pathExtension.lowercased() == "jsonl" {
                if let meta = fileMetadata(of: fileURL), meta.modifiedAt >= cutoffDate {
                    candidates.append((fileURL, meta.fileSize, meta.modifiedAt))
                }
            }
        }

        let cwdNeedle = Data("cwd".utf8)
        let toolResultNeedle = Data("tool_result".utf8)
        let bracketNeedle = Data("[".utf8)
        let filesChangedNeedle = Data("files changed".utf8)
        let decoder = JSONDecoder()

        for candidate in candidates.sorted(by: { $0.modifiedAt > $1.modifiedAt }).prefix(maxTranscriptsPerProvider) {
            let evidence = scanTranscriptEvidenceCached(
                url: candidate.url,
                fileSize: candidate.fileSize,
                modifiedAt: candidate.modifiedAt
            ) {
                var dirs: Set<String> = []
                var foundCwd = false
                var hashes: Set<String> = []

                LocalMCPUsageScanner.readLinesStreaming(url: candidate.url) { lineData in
                    let needsCwd = !foundCwd && lineData.range(of: cwdNeedle) != nil
                    let hasToolResult = lineData.range(of: toolResultNeedle) != nil
                        && lineData.range(of: bracketNeedle) != nil
                        && (lineData.count <= 262_144 || lineData.range(of: filesChangedNeedle) != nil)
                    guard needsCwd || hasToolResult,
                          let dto = try? decoder.decode(ClaudeLineEvidenceDTO.self, from: lineData) else {
                        return
                    }
                    if !foundCwd, let cwd = dto.cwd, !cwd.isEmpty {
                        dirs.insert(cwd)
                        foundCwd = true
                    }
                    if hasToolResult, let blocks = dto.message?.content {
                        for block in blocks where block.type == "tool_result" {
                            if let text = block.text {
                                for hash in GitOutputParser.extractCommitHashesFromCommandOutput(text) {
                                    hashes.insert(hash)
                                }
                            }
                            if let text = block.contentText {
                                for hash in GitOutputParser.extractCommitHashesFromCommandOutput(text) {
                                    hashes.insert(hash)
                                }
                            }
                        }
                    }
                }

                return (Array(dirs), Array(hashes))
            }

            for dir in evidence.directories {
                result.addDirectory(dir, provider: .claude)
            }
            for hash in evidence.commitPrefix7s {
                result.addCommitEvidence(hash, provider: .claude)
            }
        }
    }

    private func collectCodexDiscovery(into result: inout DiscoveryAndEvidence, since cutoffDate: Date) {
        let sqliteEvidence = loadCodexSQLiteCommitEvidence(since: cutoffDate)
        for dir in sqliteEvidence.directories {
            result.addDirectory(dir, provider: .codex)
        }
        for hash in sqliteEvidence.commitPrefix7s {
            result.addCommitEvidence(hash, provider: .codex)
        }

        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: codexSessionsDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        var candidates: [(url: URL, fileSize: UInt64, modifiedAt: Date)] = []
        while let fileURL = enumerator.nextObject() as? URL {
            guard fileURL.pathExtension.lowercased() == "jsonl",
                  let meta = fileMetadata(of: fileURL),
                  meta.modifiedAt >= cutoffDate else {
                continue
            }
            candidates.append((fileURL, meta.fileSize, meta.modifiedAt))
        }

        let cwdNeedle = Data("cwd".utf8)
        let outputNeedle = Data("output".utf8)
        let bracketNeedle = Data("[".utf8)
        let decoder = JSONDecoder()

        for candidate in candidates.sorted(by: { $0.modifiedAt > $1.modifiedAt }).prefix(maxTranscriptsPerProvider) {
            let evidence = scanTranscriptEvidenceCached(
                url: candidate.url,
                fileSize: candidate.fileSize,
                modifiedAt: candidate.modifiedAt
            ) {
                var dirs: Set<String> = []
                var foundCwd = false
                var hashes: Set<String> = []

                LocalMCPUsageScanner.readLinesStreaming(url: candidate.url) { lineData in
                    let needsCwd = !foundCwd && lineData.range(of: cwdNeedle) != nil
                    let hasOutput = lineData.range(of: outputNeedle) != nil
                        && lineData.range(of: bracketNeedle) != nil
                    guard needsCwd || hasOutput,
                          let dto = try? decoder.decode(CodexRolloutEvidenceLineDTO.self, from: lineData),
                          let payload = dto.payload else {
                        return
                    }
                    if !foundCwd, let cwd = payload.cwd, !cwd.isEmpty {
                        dirs.insert(cwd)
                        foundCwd = true
                    }
                    if hasOutput {
                        if let output = payload.output {
                            for hash in GitOutputParser.extractCommitHashesFromCommandOutput(output) {
                                hashes.insert(hash)
                            }
                        }
                        if let aggOutput = payload.item?.aggregatedOutput {
                            for hash in GitOutputParser.extractCommitHashesFromCommandOutput(aggOutput) {
                                hashes.insert(hash)
                            }
                        }
                        if let itemOutput = payload.item?.output {
                            for hash in GitOutputParser.extractCommitHashesFromCommandOutput(itemOutput) {
                                hashes.insert(hash)
                            }
                        }
                    }
                }

                return (Array(dirs), Array(hashes))
            }

            for dir in evidence.directories {
                result.addDirectory(dir, provider: .codex)
            }
            for hash in evidence.commitPrefix7s {
                result.addCommitEvidence(hash, provider: .codex)
            }
        }
    }

    private func loadCodexSQLiteCommitEvidence(since cutoffDate: Date) -> (directories: [String], commitPrefix7s: [String]) {
        guard let dbMeta = fileMetadata(of: codexThreadHistoryURL) else {
            return ([], [])
        }

        let walURL = URL(fileURLWithPath: codexThreadHistoryURL.path + "-wal")
        let walMeta = fileMetadata(of: walURL)
        let walSize = walMeta?.fileSize ?? 0
        let walModifiedAt = walMeta?.modifiedAt
        let cutoffMs = Int64((cutoffDate.timeIntervalSince1970 * 1000.0).rounded())

        if let cached = codexSQLiteEvidenceCacheLock.withLock({ $0 }),
           cached.dbSize == dbMeta.fileSize,
           cached.dbModifiedAt == dbMeta.modifiedAt,
           cached.walSize == walSize,
           cached.walModifiedAt == walModifiedAt,
           abs(cached.cutoffMs - cutoffMs) < 60_000 {
            return (cached.directories, cached.commitPrefix7s)
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(
            codexThreadHistoryURL.path,
            &db,
            SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX,
            nil
        ) == SQLITE_OK, let db else {
            if let db {
                sqlite3_close(db)
            }
            return ([], [])
        }
        defer { sqlite3_close(db) }

        sqlite3_busy_timeout(db, 1000)

        let query = """
        SELECT json_extract(item_json, '$.cwd'),
               json_extract(item_json, '$.aggregatedOutput')
        FROM thread_items
        WHERE item_type = 'commandExecution'
          AND created_at_ms >= ?
          AND json_valid(item_json) = 1
          AND item_json LIKE '%git%commit%'
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return ([], [])
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, cutoffMs)

        var dirs: Set<String> = []
        var hashes: Set<String> = []

        while sqlite3_step(stmt) == SQLITE_ROW {
            autoreleasepool {
                if let cwdPtr = sqlite3_column_text(stmt, 0) {
                    let cwd = String(cString: cwdPtr)
                    if !cwd.isEmpty {
                        dirs.insert(cwd)
                    }
                }
                if let outPtr = sqlite3_column_text(stmt, 1) {
                    let output = String(cString: outPtr)
                    if !output.isEmpty {
                        for hash in GitOutputParser.extractCommitHashesFromCommandOutput(output) {
                            hashes.insert(hash)
                        }
                    }
                }
            }
        }

        let dirArray = Array(dirs)
        let hashArray = Array(hashes)
        let cacheEntry = CachedCodexSQLiteEvidence(
            dbSize: dbMeta.fileSize,
            dbModifiedAt: dbMeta.modifiedAt,
            walSize: walSize,
            walModifiedAt: walModifiedAt,
            cutoffMs: cutoffMs,
            directories: dirArray,
            commitPrefix7s: hashArray
        )
        codexSQLiteEvidenceCacheLock.withLock { $0 = cacheEntry }
        return (dirArray, hashArray)
    }

    private func scanTranscriptEvidenceCached(
        url: URL,
        fileSize: UInt64,
        modifiedAt: Date,
        scan: () -> (directories: [String], commitPrefix7s: [String])
    ) -> CachedTranscriptEvidence {
        let pathKey = url.path
        if let cached = transcriptEvidenceCacheLock.withLock({ $0[pathKey] }),
           cached.fileSize == fileSize,
           cached.modifiedAt == modifiedAt {
            return cached
        }

        let result = scan()
        let entry = CachedTranscriptEvidence(
            fileSize: fileSize,
            modifiedAt: modifiedAt,
            directories: result.directories,
            commitPrefix7s: result.commitPrefix7s
        )
        transcriptEvidenceCacheLock.withLock { cache in
            cache[pathKey] = entry
            if cache.count > 192 {
                let ordered = cache.sorted { $0.value.modifiedAt > $1.value.modifiedAt }
                cache = Dictionary(uniqueKeysWithValues: ordered.prefix(192).map { ($0.key, $0.value) })
            }
        }
        return entry
    }

    private func fileMetadata(of url: URL) -> (fileSize: UInt64, modifiedAt: Date)? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true,
              let modifiedAt = values.contentModificationDate else {
            return nil
        }
        return (UInt64(max(0, values.fileSize ?? 0)), modifiedAt)
    }

    static func decodeWorkspaceURIs(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        if let data = trimmed.data(using: .utf8),
           let array = try? JSONDecoder().decode([String].self, from: data) {
            return array.compactMap { entry in
                if let url = URL(string: entry), url.isFileURL {
                    return url.path
                }
                return entry.hasPrefix("/") ? entry : nil
            }
        }

        if let url = URL(string: trimmed), url.isFileURL {
            return [url.path]
        }
        return trimmed.hasPrefix("/") ? [trimmed] : []
    }

    static func normalizePath(_ rawPath: String) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return URL(fileURLWithPath: trimmed)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
    }
}
