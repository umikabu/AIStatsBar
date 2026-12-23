import Foundation

/// High-level source classification for how a git commit was authored or created.
public enum CommitOriginKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case aiProvider
    case githubWeb
    case bot
    case localCLI

    public var id: String { rawValue }
}

/// Resolved commit origin metadata combining provider identity, short badge label, and attribution detail.
public struct CommitOrigin: Equatable, Codable, Sendable {
    public let kind: CommitOriginKind
    public let providerID: ProviderID?
    public let label: String
    public let detail: String?

    public var isAI: Bool {
        kind == .aiProvider
    }

    public init(
        kind: CommitOriginKind,
        providerID: ProviderID? = nil,
        label: String,
        detail: String? = nil
    ) {
        self.kind = kind
        self.providerID = providerID
        self.label = label
        self.detail = detail
    }
}

/// Category of git decoration attached to a commit node.
public enum GitRefKind: String, CaseIterable, Codable, Sendable {
    case head
    case localBranch
    case remoteBranch
    case tag
    case worktree
}

/// Individual git branch, tag, HEAD, or linked-worktree label shown on a commit node.
public struct GitRefLabel: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let name: String
    public let kind: GitRefKind

    public init(name: String, kind: GitRefKind) {
        self.name = name
        self.kind = kind
        self.id = "\(kind.rawValue):\(name)"
    }
}

/// Lazy-loaded diff summary (`git show --shortstat`) for an expanded commit node.
public struct GitCommitStats: Equatable, Codable, Sendable {
    public let filesChanged: Int
    public let insertions: Int
    public let deletions: Int

    public init(filesChanged: Int, insertions: Int, deletions: Int) {
        self.filesChanged = max(0, filesChanged)
        self.insertions = max(0, insertions)
        self.deletions = max(0, deletions)
    }

    public var compactSummaryText: String {
        let fileWord = filesChanged == 1 ? "file" : "files"
        return "\(filesChanged) \(fileWord) · +\(insertions) -\(deletions)"
    }
}

/// A commit node in a repository's topological commit graph.
public struct GitCommitNode: Identifiable, Equatable, Codable, Sendable {
    public let hash: String
    public let shortHash: String
    public let parentHashes: [String]
    public let subject: String
    public let authorName: String
    public let authorEmail: String
    public let committerName: String
    public let committerEmail: String
    public let committedAt: Date
    public let refs: [GitRefLabel]
    public let trailers: [String]
    public let origin: CommitOrigin
    public let isSigned: Bool

    public var id: String { hash }

    public var isMerge: Bool {
        parentHashes.count > 1
    }

    public var isHEAD: Bool {
        refs.contains { $0.kind == .head }
    }

    public init(
        hash: String,
        shortHash: String,
        parentHashes: [String] = [],
        subject: String,
        authorName: String,
        authorEmail: String,
        committerName: String,
        committerEmail: String,
        committedAt: Date,
        refs: [GitRefLabel] = [],
        trailers: [String] = [],
        origin: CommitOrigin,
        isSigned: Bool = false
    ) {
        self.hash = hash
        self.shortHash = shortHash
        self.parentHashes = parentHashes
        self.subject = subject
        self.authorName = authorName
        self.authorEmail = authorEmail
        self.committerName = committerName
        self.committerEmail = committerEmail
        self.committedAt = committedAt
        self.refs = refs
        self.trailers = trailers
        self.origin = origin
        self.isSigned = isSigned
    }
}

/// Summary metadata for a local git branch.
public struct GitBranchInfo: Identifiable, Equatable, Codable, Sendable {
    public let name: String
    public let headHash: String
    public let isCurrent: Bool
    public let upstreamName: String?
    public let aheadCount: Int
    public let behindCount: Int
    public let lastCommitAt: Date?
    public let worktreePath: String?

    public var id: String { name }

    public init(
        name: String,
        headHash: String,
        isCurrent: Bool = false,
        upstreamName: String? = nil,
        aheadCount: Int = 0,
        behindCount: Int = 0,
        lastCommitAt: Date? = nil,
        worktreePath: String? = nil
    ) {
        self.name = name
        self.headHash = headHash
        self.isCurrent = isCurrent
        self.upstreamName = upstreamName
        self.aheadCount = max(0, aheadCount)
        self.behindCount = max(0, behindCount)
        self.lastCommitAt = lastCommitAt
        self.worktreePath = worktreePath
    }
}

/// Metadata for a main or linked git worktree belonging to a canonical repository.
public struct GitWorktreeInfo: Identifiable, Equatable, Codable, Sendable {
    public let path: String
    public let displayName: String
    public let branchName: String?
    public let headHash: String?
    public let isMain: Bool

    public var id: String { path }

    public init(
        path: String,
        displayName: String? = nil,
        branchName: String? = nil,
        headHash: String? = nil,
        isMain: Bool = false
    ) {
        self.path = path
        if let displayName, !displayName.isEmpty {
            self.displayName = displayName
        } else {
            let last = URL(fileURLWithPath: path).lastPathComponent
            self.displayName = last.isEmpty ? path : last
        }
        self.branchName = branchName
        self.headHash = headHash
        self.isMain = isMain
    }
}

/// Complete read-only source-control snapshot for a canonical local git repository.
public struct GitRepositorySnapshot: Identifiable, Equatable, Codable, Sendable {
    public let rootPath: String
    public let name: String
    public let currentBranch: String
    public let isDetachedHEAD: Bool
    public let dirtyFileCount: Int
    public let aheadCount: Int
    public let behindCount: Int
    public let branches: [GitBranchInfo]
    public let worktrees: [GitWorktreeInfo]
    public let commits: [GitCommitNode]
    public let totalCommits30d: Int
    public let aiCommits30d: Int
    public let associatedProviders: [ProviderID]
    public let isPinnedManual: Bool

    public var id: String { rootPath }

    public var latestCommit: GitCommitNode? {
        commits.first
    }

    public var lastCommitAt: Date? {
        latestCommit?.committedAt ?? branches.compactMap(\.lastCommitAt).max()
    }

    public var linkedWorktreeCount: Int {
        max(0, worktrees.filter { !$0.isMain }.count)
    }

    public var aiCommitPercent30d: Double {
        guard totalCommits30d > 0 else { return 0 }
        return (Double(aiCommits30d) / Double(totalCommits30d)) * 100.0
    }

    public init(
        rootPath: String,
        name: String,
        currentBranch: String,
        isDetachedHEAD: Bool = false,
        dirtyFileCount: Int = 0,
        aheadCount: Int = 0,
        behindCount: Int = 0,
        branches: [GitBranchInfo] = [],
        worktrees: [GitWorktreeInfo] = [],
        commits: [GitCommitNode] = [],
        totalCommits30d: Int = 0,
        aiCommits30d: Int = 0,
        associatedProviders: [ProviderID] = [],
        isPinnedManual: Bool = false
    ) {
        self.rootPath = rootPath
        self.name = name
        self.currentBranch = currentBranch
        self.isDetachedHEAD = isDetachedHEAD
        self.dirtyFileCount = max(0, dirtyFileCount)
        self.aheadCount = max(0, aheadCount)
        self.behindCount = max(0, behindCount)
        self.branches = branches
        self.worktrees = worktrees
        self.commits = commits
        self.totalCommits30d = max(0, totalCommits30d)
        self.aiCommits30d = max(0, aiCommits30d)
        self.associatedProviders = associatedProviders
        self.isPinnedManual = isPinnedManual
    }
}

/// Controls where the Source Control card renders in the popover.
public enum SourceControlCardPlacement: String, CaseIterable, Codable, Sendable, Identifiable {
    case belowMCP = "belowMCP"
    case insideProviderCards = "insideProviderCards"
    case bottomSummary = "bottomSummary"
    case hidden = "hidden"

    /// Placements offered when `showSourceControl` is enabled.
    public static var visibleCases: [SourceControlCardPlacement] {
        [.belowMCP, .insideProviderCards, .bottomSummary]
    }

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .belowMCP:
            return "Top (below MCP & Built-in Tools)"
        case .insideProviderCards:
            return "Inside each provider card"
        case .bottomSummary:
            return "Bottom of All tab"
        case .hidden:
            return "Hidden"
        }
    }
}

/// Concise age formatter supporting hours, days, months, and years for git history rows.
public enum GitHistoryAgeFormatter {
    public static func relativeAgeText(from date: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 {
            return seconds < 10 ? "Just now" : "\(seconds)s ago"
        }
        let minutes = seconds / 60
        if minutes < 60 {
            return "\(minutes)m ago"
        }
        let hours = minutes / 60
        if hours < 24 {
            return "\(hours)h ago"
        }
        let days = hours / 24
        if days < 30 {
            return "\(days)d ago"
        }
        let months = days / 30
        if months < 12 {
            return "\(months)mo ago"
        }
        let years = max(1, days / 365)
        return "\(years)y ago"
    }
}

/// Identifies summary hub cards whose vertical order and placement on the All tab can be customized.
public enum AllTabHubCard: String, CaseIterable, Codable, Sendable, Identifiable {
    case activeSessions
    case toolsAndMCP
    case sourceControl

    public static let defaultOrder: [AllTabHubCard] = [
        .activeSessions,
        .toolsAndMCP,
        .sourceControl
    ]

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .activeSessions:
            return "Active Sessions"
        case .toolsAndMCP:
            return "MCP & Built-in Tools"
        case .sourceControl:
            return "Source Control"
        }
    }

    public var symbolName: String {
        switch self {
        case .activeSessions:
            return "gauge.with.dots.needle.67percent"
        case .toolsAndMCP:
            return "puzzlepiece.extension"
        case .sourceControl:
            return "arrow.triangle.branch"
        }
    }

    public static func normalizedOrder(_ rawOrder: [AllTabHubCard]) -> [AllTabHubCard] {
        var result: [AllTabHubCard] = []
        var seen: Set<AllTabHubCard> = []
        for card in rawOrder where seen.insert(card).inserted {
            result.append(card)
        }
        for fallback in defaultOrder where seen.insert(fallback).inserted {
            result.append(fallback)
        }
        return result
    }
}
