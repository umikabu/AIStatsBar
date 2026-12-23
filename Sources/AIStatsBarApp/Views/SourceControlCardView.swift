import SwiftUI
import AIStatsBarCore

/// Compact badge displaying how a commit was created (AI provider, GitHub Web, bot, or local CLI).
struct CommitOriginBadgeView: View {
    let origin: CommitOrigin
    var compactIconOnly: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    private var tintColor: Color {
        switch origin.kind {
        case .aiProvider:
            if let providerID = origin.providerID {
                return ProviderIconView.brandColor(for: providerID)
            }
            return .purple
        case .githubWeb:
            return .blue
        case .bot:
            return .orange
        case .localCLI:
            return .secondary
        }
    }

    private var tooltipText: String {
        if let detail = origin.detail, !detail.isEmpty, detail != origin.label {
            return "\(origin.label) · \(detail)"
        }
        return origin.detail ?? origin.label
    }

    var body: some View {
        let fillOpacity: Double = origin.kind == .localCLI
            ? 0.08
            : (colorScheme == .dark ? 0.16 : 0.11)
        let borderOpacity: Double = origin.kind == .localCLI
            ? 0.16
            : (colorScheme == .dark ? 0.28 : 0.24)

        HStack(spacing: 3.5) {
            originIcon
            if !compactIconOnly {
                Text(origin.label)
                    .font(DS.Typography.micro)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(origin.kind == .localCLI ? Color.secondary : Color.primary.opacity(0.90))
        .padding(.horizontal, compactIconOnly ? 5.5 : 7)
        .padding(.vertical, compactIconOnly ? 2.5 : 2)
        .background(
            Capsule()
                .fill(tintColor.opacity(fillOpacity))
        )
        .overlay(
            Capsule()
                .strokeBorder(tintColor.opacity(borderOpacity), lineWidth: 0.6)
        )
        .help(tooltipText)
    }

    @ViewBuilder
    private var originIcon: some View {
        let iconSize: CGFloat = compactIconOnly ? 10.5 : 10
        if let providerID = origin.providerID {
            ProviderIconView(providerID: providerID, size: iconSize)
        } else {
            let symbolName: String = {
                switch origin.kind {
                case .aiProvider:
                    return "sparkles"
                case .githubWeb:
                    return "arrow.triangle.pull"
                case .bot:
                    return "gearshape.2"
                case .localCLI:
                    return "terminal"
                }
            }()
            Image(systemName: symbolName)
                .font(.system(size: iconSize - 1, weight: .semibold))
                .foregroundStyle(symbolForeground)
        }
    }

    private var symbolForeground: Color {
        switch origin.kind {
        case .aiProvider:
            return colorScheme == .dark ? Color(red: 0.78, green: 0.56, blue: 0.98) : Color(red: 0.45, green: 0.22, blue: 0.76)
        case .githubWeb:
            return DS.Colors.serviceStateText(.maintenance, for: colorScheme)
        case .bot:
            return DS.Colors.severityText(.warning, for: colorScheme)
        case .localCLI:
            return .secondary
        }
    }
}

/// Overview card summarizing recently active local git repositories, current branches, worktrees, and commit origins.
struct SourceControlCardView: View {
    static let accentColor = Color(red: 0.165, green: 0.725, blue: 0.835)

    let repositories: [GitRepositorySnapshot]
    let now: Date
    var isDetailHighlighted: Bool = false
    var highlightedRepoPath: String? = nil
    var onHoverRepo: (String?) -> Void = { _ in }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isExpanded = false
    @State private var isHovered = false
    @State private var hoveredRepoPath: String?

    private var summaryBadgeText: String {
        let repoWord = repositories.count == 1 ? "repo" : "repos"
        let totalBranches = repositories.reduce(0) { $0 + $1.branches.count }
        return "\(repositories.count) \(repoWord) · \(totalBranches) br"
    }

    var body: some View {
        let visibleRepos = isExpanded ? repositories : Array(repositories.prefix(4))
        let isHighlighted = isDetailHighlighted || isHovered
        let shape = RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text("Source Control")
                    .font(DS.Typography.cardTitle)
                    .lineLimit(1)

                Spacer()

                Text(summaryBadgeText)
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)

                Image(systemName: "chevron.left")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(DS.Colors.disclosureChevron(highlighted: isHighlighted))
                    .padding(.leading, 2)
            }
            .help("Hover to inspect branch graph & commit origins")

            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(visibleRepos.enumerated()), id: \.element.id) { index, repo in
                    if index > 0 {
                        AppleDivider()
                    }
                    repositoryRow(repo)
                }

                if repositories.count > 4 {
                    AppleQuietPillButton(
                        title: isExpanded ? "Show less" : "+\(repositories.count - 4) more",
                        systemName: isExpanded ? "chevron.up" : "chevron.down"
                    ) {
                        withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                            isExpanded.toggle()
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .appleCardSurface(isHighlighted: isHighlighted)
        .contentShape(shape)
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }

    private func repositoryRow(_ repo: GitRepositorySnapshot) -> some View {
        let isRowHighlighted = (isDetailHighlighted && highlightedRepoPath == repo.rootPath)
            || hoveredRepoPath == repo.rootPath

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(repo.name)
                    .font(DS.Typography.sectionLabel)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(repo.currentBranch)
                    .font(DS.Typography.mono(9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 110)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(DS.Colors.controlFill(for: colorScheme))
                    .overlay(
                        Capsule()
                            .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5)
                    )
                    .clipShape(Capsule())

                if repo.linkedWorktreeCount > 0 {
                    HStack(spacing: 2) {
                        Image(systemName: "square.stack")
                            .font(.system(size: 8, weight: .semibold))
                        Text("+\(repo.linkedWorktreeCount) wt")
                            .font(DS.Typography.micro)
                    }
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .background(DS.Colors.controlFill(for: colorScheme))
                    .overlay(
                        Capsule()
                            .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5)
                    )
                    .clipShape(Capsule())
                    .help("\(repo.linkedWorktreeCount) linked worktree(s)")
                }

                if repo.dirtyFileCount > 0 {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 5.5, height: 5.5)
                        .help("\(repo.dirtyFileCount) uncommitted change(s)")
                }

                if repo.aheadCount > 0 {
                    Text("↑\(repo.aheadCount)")
                        .font(DS.Typography.metric(9.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .help("\(repo.aheadCount) commit(s) ahead of upstream")
                }

                Spacer(minLength: 4)

                if let latest = repo.latestCommit {
                    CommitOriginBadgeView(origin: latest.origin, compactIconOnly: true)
                    Text(GitHistoryAgeFormatter.relativeAgeText(from: latest.committedAt, now: now))
                        .font(DS.Typography.micro)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                } else if let lastAt = repo.lastCommitAt {
                    Text(GitHistoryAgeFormatter.relativeAgeText(from: lastAt, now: now))
                        .font(DS.Typography.micro)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                } else {
                    Text("No commits")
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if let latest = repo.latestCommit {
                Text(latest.subject)
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4.5)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.compact, style: .continuous)
                .fill(isRowHighlighted ? DS.Colors.insetHoverFill(for: colorScheme) : Color.clear)
        )
        .contentShape(Rectangle())
        .animation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion), value: isRowHighlighted)
        .onHover { hovering in
            hoveredRepoPath = hovering ? repo.rootPath : (hoveredRepoPath == repo.rootPath ? nil : hoveredRepoPath)
            onHoverRepo(hovering ? repo.rootPath : nil)
        }
    }
}
