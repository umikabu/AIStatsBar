import AppKit
import SwiftUI
import AIStatsBarCore

@MainActor
@Observable
final class SourceControlDetailPanelModel {
    var initialProviderFilter: ProviderID?
    var selectedRepoPath: String?
    var selectedBranchName: String?
    var expandedCommitHash: String?
    var copiedCommitHash: String?
    var showAllBranches = false

    func configure(repoPath: String?, providerFilter: ProviderID?) {
        let contextChanged = initialProviderFilter != providerFilter
        initialProviderFilter = providerFilter

        if contextChanged {
            selectedRepoPath = repoPath
            selectedBranchName = nil
            expandedCommitHash = nil
            copiedCommitHash = nil
            showAllBranches = false
        } else if let repoPath, selectedRepoPath != repoPath {
            selectedRepoPath = repoPath
            selectedBranchName = nil
            expandedCommitHash = nil
            copiedCommitHash = nil
            showAllBranches = false
        }
    }

    func reset() {
        initialProviderFilter = nil
        selectedRepoPath = nil
        selectedBranchName = nil
        expandedCommitHash = nil
        copiedCommitHash = nil
        showAllBranches = false
    }

    func selectRepo(_ repoPath: String?) {
        guard selectedRepoPath != repoPath else { return }
        selectedRepoPath = repoPath
        selectedBranchName = nil
        expandedCommitHash = nil
        copiedCommitHash = nil
        showAllBranches = false
    }

    func toggleBranch(_ branchName: String) {
        if selectedBranchName == branchName {
            selectedBranchName = nil
        } else {
            selectedBranchName = branchName
        }
        expandedCommitHash = nil
    }

    func toggleCommit(_ commitHash: String) {
        if expandedCommitHash == commitHash {
            expandedCommitHash = nil
        } else {
            expandedCommitHash = commitHash
        }
    }
}

/// Floating left-side Source Control Hub displaying cross-repo commit activity,
/// branch & worktree topology, native Canvas DAG branch graph, and 4-layer commit origin attribution.
struct SourceControlDetailPanelView: View {
    static let panelWidth: CGFloat = 368
    static let maxPanelHeight: CGFloat = 580

    private static func lanePalette(for colorScheme: ColorScheme) -> [Color] {
        [
            DS.Colors.cyanText(for: colorScheme), // Cyan
            colorScheme == .dark ? Color(red: 0.624, green: 0.439, blue: 0.961) : Color(red: 0.430, green: 0.240, blue: 0.780), // Violet
            DS.Colors.severityText(.healthy, for: colorScheme), // Emerald
            colorScheme == .dark ? Color(red: 0.925, green: 0.678, blue: 0.220) : Color(red: 0.720, green: 0.430, blue: 0.000), // Amber
            colorScheme == .dark ? Color(red: 0.902, green: 0.455, blue: 0.306) : Color(red: 0.760, green: 0.270, blue: 0.120), // Terracotta
            colorScheme == .dark ? Color(red: 0.914, green: 0.369, blue: 0.580) : Color(red: 0.740, green: 0.170, blue: 0.400)  // Rose
        ]
    }

    let store: UsageStore
    @Bindable var model: SourceControlDetailPanelModel
    let onHoverChanged: (Bool) -> Void
    let onHeightChanged: (CGFloat) -> Void

    @State private var measuredContentHeight: CGFloat = 280
    @Namespace private var repoFilterNamespace
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var availableRepositories: [GitRepositorySnapshot] {
        if let filter = model.initialProviderFilter {
            return store.gitRepositories.filter { $0.associatedProviders.contains(filter) }
        }
        return store.visibleGitRepositories
    }

    private var selectedRepository: GitRepositorySnapshot? {
        if let selectedPath = model.selectedRepoPath,
           let matched = availableRepositories.first(where: { $0.rootPath == selectedPath }) {
            return matched
        }
        if availableRepositories.count == 1 {
            return availableRepositories.first
        }
        return nil
    }

    private var clampedHeight: CGFloat {
        min(Self.maxPanelHeight, max(120, ceil(measuredContentHeight)))
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: measuredContentHeight > Self.maxPanelHeight) {
            panelContent
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: DetailPanelHeightPreferenceKey.self,
                            value: proxy.size.height
                        )
                    }
                )
        }
        .appleSoftScrollEdges()
        .frame(width: Self.panelWidth, height: clampedHeight)
        .sidePanelSurface()
        .onPreferenceChange(DetailPanelHeightPreferenceKey.self) { height in
            guard height > 1 else { return }
            let ceiled = ceil(height)
            let nextHeight = min(Self.maxPanelHeight, max(120, ceiled))
            if abs(measuredContentHeight - ceiled) > 0.5 {
                measuredContentHeight = ceiled
            }
            onHeightChanged(nextHeight)
        }
        .onHover(perform: onHoverChanged)
    }

    private var panelContent: some View {
        VStack(alignment: .leading, spacing: 11) {
            headerSection

            if availableRepositories.count > 1 {
                repoSwitcherBar
            }

            if let repo = selectedRepository {
                focusedRepositorySection(repo)
            } else {
                allRepositoriesSection
            }
        }
        .padding(DS.Spacing.lg)
    }

    private var headerSection: some View {
        let titleText = selectedRepository?.name ?? "Source Control"
        let statusSuffix: String? = {
            guard let repo = selectedRepository else { return nil }
            var parts: [String] = [repo.dirtyFileCount > 0 ? "\(repo.dirtyFileCount) dirty" : "Clean"]
            if repo.aheadCount > 0 { parts.append("↑\(repo.aheadCount)") }
            if repo.behindCount > 0 { parts.append("↓\(repo.behindCount)") }
            return parts.joined(separator: " · ")
        }()

        let badgeText: String = {
            if let repo = selectedRepository {
                let wtSuffix = repo.linkedWorktreeCount > 0 ? " · \(repo.linkedWorktreeCount) wt" : ""
                return "\(repo.branches.count) br\(wtSuffix)"
            }
            let repoWord = availableRepositories.count == 1 ? "repo" : "repos"
            return "\(availableRepositories.count) \(repoWord)"
        }()

        let iconShape = RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
        return HStack(spacing: 9) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(iconShape.fill(DS.Colors.controlFill(for: colorScheme)))
                .overlay(iconShape.strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.6))

            VStack(alignment: .leading, spacing: 1.5) {
                Text(titleText)
                    .font(DS.Typography.cardTitle)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let repo = selectedRepository {
                    HStack(spacing: 4) {
                        Text(repo.currentBranch)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if let statusSuffix {
                            Text("· \(statusSuffix)")
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .layoutPriority(1)
                        }
                    }
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                } else {
                    Text("Branches, worktrees & commit attribution")
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Text(badgeText)
                .font(DS.Typography.micro)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .layoutPriority(1)
        }
    }

    private var repoSwitcherBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                GlassFilterPill(
                    title: "All",
                    isSelected: selectedRepository == nil,
                    namespace: repoFilterNamespace,
                    lensID: "scRepoLens"
                ) {
                    model.selectRepo(nil)
                }

                ForEach(availableRepositories) { repo in
                    GlassFilterPill(
                        title: repo.name,
                        isSelected: selectedRepository?.rootPath == repo.rootPath,
                        dotColor: repo.dirtyFileCount > 0 ? .orange : nil,
                        namespace: repoFilterNamespace,
                        lensID: "scRepoLens"
                    ) {
                        model.selectRepo(repo.rootPath)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.never)
        .appleSoftScrollEdges(.horizontal)
    }

    // MARK: - All Repositories Overview

    private var allRepositoriesSection: some View {
        let totalBranches = availableRepositories.reduce(0) { $0 + $1.branches.count }
        let totalWorktrees = availableRepositories.reduce(0) { $0 + $1.linkedWorktreeCount }
        let totalCommits30d = availableRepositories.reduce(0) { $0 + $1.totalCommits30d }
        let totalAICommits30d = availableRepositories.reduce(0) { $0 + $1.aiCommits30d }
        let aiSharePct = totalCommits30d > 0 ? (Double(totalAICommits30d) / Double(totalCommits30d)) * 100.0 : 0
        let cutoff30d = store.now.addingTimeInterval(-30 * 24 * 3600)
        let commits30d = availableRepositories
            .flatMap(\.commits)
            .filter { $0.committedAt >= cutoff30d }
        let topProvider = topOriginLabel(across: commits30d)
        let aiShareSecondary: String = {
            if totalCommits30d == 0 {
                return "No 30d commits"
            }
            if totalAICommits30d == 0 {
                return "0/\(totalCommits30d) · Manual"
            }
            if let topProvider {
                return "\(totalAICommits30d)/\(totalCommits30d) · \(topProvider)"
            }
            return "\(totalAICommits30d)/\(totalCommits30d) AI"
        }()

        let mergedCommits: [(repo: GitRepositorySnapshot, commit: GitCommitNode)] = availableRepositories
            .flatMap { repo in repo.commits.map { (repo: repo, commit: $0) } }
            .sorted { $0.commit.committedAt > $1.commit.committedAt }

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                kpiTile(
                    title: "Repos",
                    primary: "\(availableRepositories.count)",
                    secondary: totalWorktrees > 0 ? "\(totalWorktrees) linked wt" : "\(totalBranches) branches"
                )
                kpiTile(
                    title: "30d Commits",
                    primary: "\(totalCommits30d)",
                    secondary: "\(totalAICommits30d) AI"
                )
                kpiTile(
                    title: "30d AI Share",
                    primary: totalCommits30d > 0 ? QuotaFormatter.usedPercentText(aiSharePct) : "—",
                    secondary: aiShareSecondary
                )
                .help("\(totalAICommits30d) of \(totalCommits30d) commits in the last 30 days attributed to AI")
            }
            .fixedSize(horizontal: false, vertical: true)

            AppleDivider()

            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Recent Commits (All Repos)")
                        .font(DS.Typography.sectionLabel)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(min(20, mergedCommits.count)) shown")
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                }

                if mergedCommits.isEmpty {
                    Text("No recent commits found across tracked repositories.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(mergedCommits.prefix(20), id: \.commit.id) { item in
                            AllRepoCommitRowView(
                                repo: item.repo,
                                commit: item.commit,
                                now: store.now,
                                onSelect: {
                                    model.selectRepo(item.repo.rootPath)
                                },
                                refBadgeBuilder: { ref in
                                    refBadgePill(ref)
                                }
                            )
                        }
                    }
                }
            }

            allProvenanceFooter
        }
    }

    // MARK: - Focused Repository View (Branches, Worktrees, DAG)

    private func focusedRepositorySection(_ repo: GitRepositorySnapshot) -> some View {
        let effectiveBranchName: String? = {
            guard let branchName = model.selectedBranchName,
                  repo.branches.contains(where: { $0.name == branchName }) else {
                return nil
            }
            return branchName
        }()
        let displayedCommits = Self.filteredCommits(for: effectiveBranchName, in: repo)
        let graphRows = GitBranchGraphLayout.compute(commits: displayedCommits, maxLanes: 6)
        let maxLanes = graphRows.first?.maxLaneCount ?? 1
        let laneSpacing: CGFloat = 11
        let graphColumnWidth = CGFloat(max(1, maxLanes)) * laneSpacing + 8
        let palette = Self.lanePalette(for: colorScheme)
        let cutoff30d = store.now.addingTimeInterval(-30 * 24 * 3600)
        let commits30d = repo.commits.filter { $0.committedAt >= cutoff30d }
        let topProvider = topOriginLabel(across: commits30d)
        let aiShareSecondary: String = {
            if repo.totalCommits30d == 0 {
                return "No 30d commits"
            }
            if repo.aiCommits30d == 0 {
                return "0/\(repo.totalCommits30d) · Manual"
            }
            if let topProvider {
                return "\(repo.aiCommits30d)/\(repo.totalCommits30d) · \(topProvider)"
            }
            return "\(repo.aiCommits30d)/\(repo.totalCommits30d) AI"
        }()

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                kpiTile(
                    title: "Branches",
                    primary: "\(repo.branches.count)",
                    secondary: repo.dirtyFileCount > 0
                        ? "\(repo.dirtyFileCount) dirty"
                        : (repo.linkedWorktreeCount > 0 ? "\(repo.linkedWorktreeCount) linked wt" : "Clean tree")
                )
                kpiTile(
                    title: "30d Commits",
                    primary: "\(repo.totalCommits30d)",
                    secondary: "\(repo.aiCommits30d) AI"
                )
                kpiTile(
                    title: "30d AI Share",
                    primary: repo.totalCommits30d > 0 ? QuotaFormatter.usedPercentText(repo.aiCommitPercent30d) : "—",
                    secondary: aiShareSecondary
                )
                .help("\(repo.aiCommits30d) of \(repo.totalCommits30d) commits in the last 30 days attributed to AI")
            }
            .fixedSize(horizontal: false, vertical: true)

            if !repo.branches.isEmpty {
                AppleDivider()
                branchesAndWorktreesSection(repo, effectiveBranchName: effectiveBranchName)
            }

            AppleDivider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(effectiveBranchName.map { "Branch Graph · \($0)" } ?? "Branch Graph")
                        .font(DS.Typography.sectionLabel)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text("\(displayedCommits.count) \(displayedCommits.count == 1 ? "commit" : "commits")")
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                if displayedCommits.isEmpty {
                    Text("No commits recorded on this repository yet.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(zip(displayedCommits, graphRows).enumerated()), id: \.element.0.id) { index, pair in
                            let commit = pair.0
                            let graphRow = pair.1
                            let isLastRow = index == displayedCommits.count - 1
                            let laneColor = palette[graphRow.nodeColorIndex % palette.count]

                            CommitGraphRowView(
                                repo: repo,
                                commit: commit,
                                graphRow: graphRow,
                                graphColumnWidth: graphColumnWidth,
                                laneSpacing: laneSpacing,
                                isLastRow: isLastRow,
                                palette: palette,
                                laneColor: laneColor,
                                now: store.now,
                                isExpanded: model.expandedCommitHash == commit.hash,
                                stats: store.commitStats(rootPath: repo.rootPath, commitHash: commit.hash),
                                onToggleExpand: {
                                    withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                                        model.toggleCommit(commit.hash)
                                    }
                                    if model.expandedCommitHash == commit.hash {
                                        Task {
                                            await store.loadCommitStatsIfNeeded(rootPath: repo.rootPath, commitHash: commit.hash)
                                        }
                                    }
                                },
                                shortAuthorName: shortAuthorName(commit.authorName),
                                refBadgeBuilder: { ref in
                                    refBadgePill(ref)
                                }
                            )
                        }
                    }
                }
            }

            focusedProvenanceFooter(repo: repo)
        }
    }

    private func branchesAndWorktreesSection(_ repo: GitRepositorySnapshot, effectiveBranchName: String?) -> some View {
        let visibleBranches = model.showAllBranches ? repo.branches : Array(repo.branches.prefix(8))
        let linkedWorktrees = repo.worktrees.filter { !$0.isMain }

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Branches")
                    .font(DS.Typography.sectionLabel)
                    .foregroundStyle(.secondary)

                Spacer()

                if effectiveBranchName != nil {
                    Button("All branches") {
                        withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                            model.selectedBranchName = nil
                        }
                    }
                    .appleGlassButtonStyle(prominent: false)
                } else if repo.branches.count > 8 {
                    AppleQuietPillButton(
                        title: model.showAllBranches ? "Show less" : "+\(repo.branches.count - 8) more",
                        systemName: model.showAllBranches ? "chevron.up" : "chevron.down"
                    ) {
                        withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                            model.showAllBranches.toggle()
                        }
                    }
                }
            }

            WrappingFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                ForEach(visibleBranches) { branch in
                    let isSelected = effectiveBranchName == branch.name
                    BranchFilterChipView(
                        branch: branch,
                        isSelected: isSelected,
                        tooltip: branchTooltip(branch)
                    ) {
                        withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                            model.toggleBranch(branch.name)
                        }
                    }
                }
            }

            if !linkedWorktrees.isEmpty {
                WrappingFlowLayout(horizontalSpacing: 4, verticalSpacing: 4) {
                    Text("Worktrees")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)

                    ForEach(linkedWorktrees) { wt in
                        HStack(spacing: 3.5) {
                            Image(systemName: "square.stack")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.secondary)
                            Text(wt.displayName)
                                .font(.system(size: 9.5, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if let branch = wt.branchName {
                                Text("(\(branch))")
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(DS.Colors.controlFill(for: colorScheme))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5)
                        )
                        .help(wt.path)
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    private func refBadgePill(_ ref: GitRefLabel) -> some View {
        let baseColor: Color = {
            switch ref.kind {
            case .head: return SourceControlCardView.accentColor
            case .localBranch: return .green
            case .remoteBranch: return .blue
            case .tag: return .orange
            case .worktree: return .purple
            }
        }()
        let textColor: Color = {
            switch ref.kind {
            case .head:
                return DS.Colors.cyanText(for: colorScheme)
            case .localBranch:
                return DS.Colors.severityText(.healthy, for: colorScheme)
            case .remoteBranch:
                return DS.Colors.serviceStateText(.maintenance, for: colorScheme)
            case .tag:
                return DS.Colors.severityText(.warning, for: colorScheme)
            case .worktree:
                return colorScheme == .dark ? Color(red: 0.78, green: 0.56, blue: 0.98) : Color(red: 0.45, green: 0.22, blue: 0.76)
            }
        }()

        return HStack(spacing: 2.5) {
            if ref.kind == .worktree {
                Image(systemName: "square.stack")
                    .font(.system(size: 7.5))
            } else if ref.kind == .tag {
                Image(systemName: "tag")
                    .font(.system(size: 7.5))
            }
            Text(ref.name)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .lineLimit(1)
        }
        .foregroundStyle(textColor)
        .padding(.horizontal, 5.5)
        .padding(.vertical, 1.5)
        .background(baseColor.opacity(colorScheme == .dark ? 0.16 : 0.11))
        .overlay(
            Capsule()
                .strokeBorder(baseColor.opacity(0.30), lineWidth: 0.6)
        )
        .clipShape(Capsule())
    }

    private func kpiTile(title: String, primary: String, secondary: String) -> some View {
        AppleMetricTile(title: title, primary: primary, secondary: secondary)
    }

    private var allProvenanceFooter: some View {
        HStack(spacing: 4) {
            Image(systemName: "info.circle")
                .font(.system(size: 9.5))
            Text("Local git · trailers & AI session attribution")
        }
        .font(DS.Typography.micro)
        .foregroundStyle(.secondary)
    }

    private func focusedProvenanceFooter(repo: GitRepositorySnapshot) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "info.circle")
                    .font(.system(size: 9.5))
                Text("Local git · AI session logs")
                    .lineLimit(1)
            }
            .font(DS.Typography.micro)
            .foregroundStyle(.secondary)
            .help("Local git · trailers & AI session logs")

            Spacer(minLength: 4)

            Button("Reveal") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: repo.rootPath)])
            }
            .appleGlassButtonStyle(prominent: false)

            Button("Hide") {
                store.hideRepository(rootPath: repo.rootPath)
                if model.selectedRepoPath == repo.rootPath {
                    model.selectRepo(nil)
                }
            }
            .appleGlassButtonStyle(prominent: false, tint: .red)
        }
    }

    private func topOriginLabel(across commits: [GitCommitNode]) -> String? {
        var counts: [String: Int] = [:]
        for commit in commits where commit.origin.isAI {
            counts[commit.origin.label, default: 0] += 1
        }
        return counts.max { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value < rhs.value }
            return lhs.key > rhs.key
        }?.key
    }

    private func branchTooltip(_ branch: GitBranchInfo) -> String {
        var parts = [branch.name]
        if let upstream = branch.upstreamName {
            parts.append("tracks \(upstream)")
        }
        if branch.aheadCount > 0 || branch.behindCount > 0 {
            parts.append("+\(branch.aheadCount) / -\(branch.behindCount)")
        }
        if let wt = branch.worktreePath {
            parts.append("worktree: \(wt)")
        }
        return parts.joined(separator: " · ")
    }

    private func shortAuthorName(_ fullName: String) -> String {
        let trimmed = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Unknown" }
        return trimmed.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? trimmed
    }

    private static func absoluteDateText(_ date: Date) -> String {
        QuotaFormatter.shortTimestampLabel(from: date)
    }

    private static func filteredCommits(
        for branchName: String?,
        in repo: GitRepositorySnapshot
    ) -> [GitCommitNode] {
        guard let branchName else {
            return Array(repo.commits.prefix(40))
        }
        guard let branch = repo.branches.first(where: { $0.name == branchName }) else {
            return Array(repo.commits.prefix(40))
        }

        let commitByHash = Dictionary(uniqueKeysWithValues: repo.commits.map { ($0.hash, $0) })
        var reachable: Set<String> = []
        var stack = [branch.headHash]

        while let current = stack.popLast() {
            guard reachable.insert(current).inserted,
                  let node = commitByHash[current] else {
                continue
            }
            stack.append(contentsOf: node.parentHashes)
        }

        let filtered = repo.commits.filter { commit in
            reachable.contains(commit.hash)
                || commit.refs.contains(where: { $0.kind == .localBranch && $0.name == branchName })
        }

        if filtered.isEmpty {
            return Array(repo.commits.prefix(40))
        }
        return Array(filtered.prefix(40))
    }
}

/// Hover-aware overview commit row across all tracked repositories.
private struct AllRepoCommitRowView<BadgeView: View>: View {
    let repo: GitRepositorySnapshot
    let commit: GitCommitNode
    let now: Date
    let onSelect: () -> Void
    @ViewBuilder let refBadgeBuilder: (GitRefLabel) -> BadgeView

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 3.5) {
                HStack(spacing: 5) {
                    Text(repo.name)
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(DS.Colors.controlFill(for: colorScheme))
                        .overlay(Capsule().strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5))
                        .clipShape(Capsule())

                    Text(commit.subject)
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 4)

                    if let firstRef = commit.refs.first(where: { $0.kind == .localBranch || $0.kind == .head }) {
                        refBadgeBuilder(firstRef)
                    }
                }

                HStack(spacing: 5) {
                    Text(commit.shortHash)
                        .font(DS.Typography.mono(9.5))
                        .foregroundStyle(.secondary)
                    Text("·")
                        .foregroundStyle(.secondary.opacity(0.65))
                    Text(GitHistoryAgeFormatter.relativeAgeText(from: commit.committedAt, now: now))
                        .font(DS.Typography.micro)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 4)

                    CommitOriginBadgeView(origin: commit.origin)
                }
            }
            .appleInsetSurface(isHighlighted: isHovered, cornerRadius: DS.Radius.inset, padding: 8)
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

/// Hover-aware branch selector chip with readable contrast in both Light and Dark Mode.
private struct BranchFilterChipView: View {
    let branch: GitBranchInfo
    let isSelected: Bool
    let tooltip: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if branch.isCurrent {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 5, height: 5)
                }
                Text(branch.name)
                    .font(DS.Typography.mono(10, weight: (isSelected || branch.isCurrent) ? .semibold : .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)

                if branch.aheadCount > 0 {
                    Text("↑\(branch.aheadCount)")
                        .font(DS.Typography.metric(9.5))
                        .foregroundStyle(.secondary)
                }
                if branch.behindCount > 0 {
                    Text("↓\(branch.behindCount)")
                        .font(DS.Typography.metric(9.5))
                        .foregroundStyle(DS.Colors.severityText(.warning, for: colorScheme))
                }
                if branch.worktreePath != nil {
                    Image(systemName: "square.stack")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                Capsule()
                    .fill(fillColor)
            )
            .overlay(
                Capsule()
                    .strokeBorder(borderColor, lineWidth: 0.75)
            )
            .foregroundStyle(.primary)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
        .help(tooltip)
    }

    private var fillColor: Color {
        if isSelected {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.16)
        }
        if isHovered {
            return DS.Colors.controlHoverFill(for: colorScheme)
        }
        return branch.isCurrent ? DS.Colors.insetHoverFill(for: colorScheme) : DS.Colors.controlFill(for: colorScheme)
    }

    private var borderColor: Color {
        if isSelected {
            return Color.accentColor.opacity(0.45)
        }
        return isHovered ? DS.Colors.highlightedBorder(for: colorScheme) : DS.Colors.hairlineBorder(for: colorScheme)
    }
}

/// Commit graph row separating the header expand toggle from the inner diff drawer
/// so nested interactive buttons (Copy hash) work reliably without collapsing the drawer.
private struct CommitGraphRowView<BadgeView: View>: View {
    let repo: GitRepositorySnapshot
    let commit: GitCommitNode
    let graphRow: GitGraphRowLayout
    let graphColumnWidth: CGFloat
    let laneSpacing: CGFloat
    let isLastRow: Bool
    let palette: [Color]
    let laneColor: Color
    let now: Date
    let isExpanded: Bool
    let stats: GitCommitStats?
    let onToggleExpand: () -> Void
    let shortAuthorName: String
    @ViewBuilder let refBadgeBuilder: (GitRefLabel) -> BadgeView

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var didCopyHash = false
    @State private var copyResetTask: Task<Void, Never>?

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            BranchGraphRowCanvas(
                row: graphRow,
                isHEAD: commit.isHEAD,
                isMerge: commit.isMerge,
                laneSpacing: laneSpacing,
                isLastRow: isLastRow,
                palette: palette
            )
            .frame(width: graphColumnWidth)
            .frame(maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 5) {
                Button(action: onToggleExpand) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(commit.subject)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .lineLimit(isExpanded ? 4 : 1)
                                .truncationMode(.tail)

                            Spacer(minLength: 2)
                        }

                        if !commit.refs.isEmpty {
                            let visibleRefs = isExpanded ? commit.refs : Array(commit.refs.prefix(2))
                            WrappingFlowLayout(horizontalSpacing: 4, verticalSpacing: 3) {
                                ForEach(visibleRefs) { ref in
                                    refBadgeBuilder(ref)
                                }
                                if !isExpanded && commit.refs.count > 2 {
                                    Text("+\(commit.refs.count - 2)")
                                        .font(.system(size: 9, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        HStack(spacing: 4) {
                            Text(commit.shortHash)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Text("·")
                                .foregroundStyle(.secondary.opacity(0.65))
                            Text(GitHistoryAgeFormatter.relativeAgeText(from: commit.committedAt, now: now))
                                .monospacedDigit()
                            Text("·")
                                .foregroundStyle(.secondary.opacity(0.65))
                            Text(shortAuthorName)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            CommitOriginBadgeView(origin: commit.origin)
                        }
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isHovered = hovering
                }

                if isExpanded {
                    expandedDrawer
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .fill(isExpanded || isHovered ? DS.Colors.insetHoverFill(for: colorScheme) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .strokeBorder(
                        isExpanded ? DS.Colors.hairlineBorder(for: colorScheme) : Color.clear,
                        lineWidth: 0.6
                    )
            )
            .animation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion), value: isHovered)
        }
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
    }

    private var expandedDrawer: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 9.5))
                    .foregroundStyle(laneColor)

                if let stats {
                    HStack(spacing: 4) {
                        Text("\(stats.filesChanged) \(stats.filesChanged == 1 ? "file" : "files")")
                            .foregroundStyle(.primary)
                        Text("·")
                            .foregroundStyle(.secondary.opacity(0.65))
                        Text("+\(stats.insertions)")
                            .foregroundStyle(DS.Colors.severityText(.healthy, for: colorScheme))
                        Text("-\(stats.deletions)")
                            .foregroundStyle(DS.Colors.severityText(.critical, for: colorScheme))
                    }
                    .font(.system(size: 9.5, weight: .semibold))
                    .monospacedDigit()
                } else {
                    Text("Loading diff stats…")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(commit.hash, forType: .string)
                    didCopyHash = true
                    copyResetTask?.cancel()
                    copyResetTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        guard !Task.isCancelled else { return }
                        didCopyHash = false
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: didCopyHash ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text(didCopyHash ? "Copied" : "Copy \(commit.shortHash)")
                            .font(.system(size: 9, weight: .medium))
                    }
                    .foregroundStyle(didCopyHash ? DS.Colors.severityText(.healthy, for: colorScheme) : .primary)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(
                        Capsule()
                            .fill(didCopyHash ? Color.green.opacity(colorScheme == .dark ? 0.16 : 0.11) : DS.Colors.controlFill(for: colorScheme))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                didCopyHash ? Color.green.opacity(0.32) : DS.Colors.hairlineBorder(for: colorScheme),
                                lineWidth: 0.6
                            )
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            if let detail = commit.origin.detail, !detail.isEmpty {
                Text("Source: \(detail)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }

            Text("\(commit.authorName) · \(QuotaFormatter.shortTimestampLabel(from: commit.committedAt))")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
        }
        .appleInsetSurface(cornerRadius: DS.Radius.compact, padding: 8, recessed: true)
    }
}

/// Per-row SwiftUI Canvas drawing continuous swimlanes, fork/merge cubic Bezier curves, and commit nodes.
private struct BranchGraphRowCanvas: View {
    let row: GitGraphRowLayout
    let isHEAD: Bool
    let isMerge: Bool
    let laneSpacing: CGFloat
    let isLastRow: Bool
    let palette: [Color]

    var body: some View {
        Canvas { context, size in
            let nodeY: CGFloat = min(13, size.height * 0.5)

            func laneX(_ lane: Int) -> CGFloat {
                4 + CGFloat(lane) * laneSpacing + laneSpacing * 0.5
            }

            func color(at index: Int) -> Color {
                palette[index % palette.count]
            }

            let nodeX = laneX(row.nodeLane)
            let nodeColor = color(at: row.nodeColorIndex)

            context.drawLayer { layer in
                // 1. Incoming segments from top edge (y = 0) down to nodeY
                for (lane, colorIndex) in row.incomingLanes {
                    let x = laneX(lane)
                    let strokeColor = color(at: colorIndex)
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: 0))

                    if row.convergingIncomingLanes[lane] != nil {
                        path.addCurve(
                            to: CGPoint(x: nodeX, y: nodeY),
                            control1: CGPoint(x: x, y: nodeY * 0.55),
                            control2: CGPoint(x: nodeX, y: nodeY * 0.45)
                        )
                    } else {
                        path.addLine(to: CGPoint(x: x, y: nodeY))
                    }

                    layer.stroke(
                        path,
                        with: .color(strokeColor.opacity(0.84)),
                        style: StrokeStyle(lineWidth: 1.75, lineCap: .butt)
                    )
                }

                // 2. Outgoing connections from nodeY down to bottom edge
                let bottomY = isLastRow ? min(size.height, nodeY + 9) : size.height
                let bottomOpacity: Double = isLastRow ? 0.42 : 0.84

                for edge in row.connectionsToNextRow {
                    let x1 = laneX(edge.fromLane)
                    let x2 = laneX(edge.toLane)
                    let strokeColor = color(at: edge.colorIndex)
                    var path = Path()
                    path.move(to: CGPoint(x: x1, y: nodeY))

                    if edge.fromLane == edge.toLane {
                        path.addLine(to: CGPoint(x: x2, y: bottomY))
                    } else {
                        let midY = nodeY + (bottomY - nodeY) * 0.52
                        path.addCurve(
                            to: CGPoint(x: x2, y: bottomY),
                            control1: CGPoint(x: x1, y: midY),
                            control2: CGPoint(x: x2, y: midY)
                        )
                    }

                    layer.stroke(
                        path,
                        with: .color(strokeColor.opacity(bottomOpacity)),
                        style: StrokeStyle(lineWidth: 1.75, lineCap: isLastRow ? .round : .butt)
                    )
                }

                // 3. Commit node marker punched cleanly without opaque windowBackgroundColor
                if isHEAD {
                    let haloRect = CGRect(x: nodeX - 6.5, y: nodeY - 6.5, width: 13, height: 13)
                    layer.fill(Path(ellipseIn: haloRect), with: .color(nodeColor.opacity(0.24)))

                    let outerRect = CGRect(x: nodeX - 4.2, y: nodeY - 4.2, width: 8.4, height: 8.4)
                    layer.fill(Path(ellipseIn: outerRect), with: .color(nodeColor))

                    let centerRect = CGRect(x: nodeX - 1.6, y: nodeY - 1.6, width: 3.2, height: 3.2)
                    layer.fill(Path(ellipseIn: centerRect), with: .color(.white))
                } else if isMerge {
                    let outerRect = CGRect(x: nodeX - 4.0, y: nodeY - 4.0, width: 8.0, height: 8.0)
                    layer.fill(Path(ellipseIn: outerRect), with: .color(nodeColor))

                    layer.blendMode = .destinationOut
                    let innerRect = CGRect(x: nodeX - 1.8, y: nodeY - 1.8, width: 3.6, height: 3.6)
                    layer.fill(Path(ellipseIn: innerRect), with: .color(.black))
                    layer.blendMode = .normal
                } else {
                    layer.blendMode = .destinationOut
                    let borderRect = CGRect(x: nodeX - 4.2, y: nodeY - 4.2, width: 8.4, height: 8.4)
                    layer.fill(Path(ellipseIn: borderRect), with: .color(.black))
                    layer.blendMode = .normal

                    let dotRect = CGRect(x: nodeX - 3.3, y: nodeY - 3.3, width: 6.6, height: 6.6)
                    layer.fill(Path(ellipseIn: dotRect), with: .color(nodeColor))
                }
            }
        }
    }
}
