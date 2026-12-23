import SwiftUI
import AIStatsBarCore

struct ProviderCardView: View {
    let snapshot: ProviderQuotaSnapshot
    let now: Date
    var accounts: [ProviderQuotaSnapshot] = []
    var activeManagedProfile: ManagedAccountProfile? = nil
    var isActiveCLIDefault: Bool = false
    var activeAccountCustomTag: String? = nil
    var hasCodexBarApp: Bool = false
    var sessionContexts: [SessionContextSnapshot] = []
    var collapseAdditionalSessions: Bool = false
    var costSnapshot: ProviderCostSnapshot? = nil
    var mcpSummary: ProviderMCPSummary? = nil
    var showBuiltInTools: Bool = true
    var gitRepositories: [GitRepositorySnapshot] = []
    var recentProjects: [GitRepositorySnapshot] = []
    var embeddedSectionOrder: [AllTabHubCard] = AllTabHubCard.defaultOrder
    var isDetailHighlighted: Bool = false
    var isMCPDetailHighlighted: Bool = false
    var isSourceControlDetailHighlighted: Bool = false
    var highlightedRepoPath: String? = nil
    var onSelectAccount: (ProviderQuotaSnapshot) -> Void = { _ in }
    var onLaunchTerminal: (ManagedAccountProfile?, String?) -> Void = { _, _ in }
    var onLaunchTerminalInPickedFolder: (ManagedAccountProfile?) -> Void = { _ in }
    var onSignInProfile: (ManagedAccountProfile) -> Void = { _ in }
    var onSetCLIDefault: (ManagedAccountProfile?) -> Void = { _ in }
    var onCopyExport: (ManagedAccountProfile?) -> Void = { _ in }
    var onOpenCodexBar: () -> Void = {}
    var onAddAccount: () -> Void = {}
    var onSetAccountTag: (ProviderQuotaSnapshot, String?) -> Void = { _, _ in }
    var onRemoveAccount: (ProviderQuotaSnapshot) -> Void = { _ in }
    var onHoverProvider: (Bool) -> Void = { _ in }
    var onHoverMCP: (Bool) -> Void = { _ in }
    var onHoverSourceControl: (Bool) -> Void = { _ in }
    var onHoverSourceControlRepo: (String?) -> Void = { _ in }

    @State private var isExpanded = false
    @State private var isAdditionalSessionsExpanded = false
    @State private var isHoveringCard = false
    @State private var isHoveringInlineMCP = false
    @State private var isHoveringInlineSC = false
    @State private var hoveredInlineRepoPath: String?
    @State private var isHeaderPlusHovered = false
    @State private var isStripPlusHovered = false
    @State private var isEasySwitchHovered = false
    @State private var hoveredAccountKey: String?
    @State private var isAdditionalSessionsHovered = false
    @State private var isShowDetailsHovered = false
    @Namespace private var accountLensNamespace
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasExtraMetadata: Bool {
        !snapshot.details.isEmpty || snapshot.paceSummary != nil || (snapshot.resetCreditsCount ?? 0) > 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow

            if accounts.count > 1 || activeManagedProfile != nil {
                accountSwitcherStrip
            }

            if let notice = snapshot.status.noticeMessage {
                AppleNoticeBanner(
                    text: notice,
                    tone: snapshot.status.isError ? .error : .warning
                )
            }

            let groups = snapshot.poolGroups
            if !groups.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                        if index > 0 {
                            AppleDivider()
                        }
                        poolSection(group)
                    }
                }
            }

            ForEach(embeddedSectionOrder) { section in
                switch section {
                case .activeSessions:
                    if let primarySession = sessionContexts.first {
                        AppleDivider()

                        let totalSubagents = sessionContexts.reduce(0) { $0 + $1.totalRunningSubagentCount }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(sessionContexts.count > 1 ? "Active Sessions (\(sessionContexts.count))" : "Active Session")
                                    .font(DS.Typography.sectionLabel)
                                    .foregroundStyle(.secondary)

                                Spacer(minLength: 4)

                                if totalSubagents > 0 {
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(Color.green)
                                            .frame(width: 5, height: 5)
                                        Text("\(totalSubagents) subagent\(totalSubagents == 1 ? "" : "s")")
                                            .font(DS.Typography.micro)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }

                            SessionContextRowView(session: primarySession, now: now, showProviderHeader: false)

                            if sessionContexts.count > 1 {
                                let extraSessions = Array(sessionContexts.dropFirst())
                                if !collapseAdditionalSessions || isAdditionalSessionsExpanded {
                                    ForEach(extraSessions) { extra in
                                        AppleDivider()
                                        SessionContextRowView(session: extra, now: now, showProviderHeader: false)
                                    }
                                }

                                if collapseAdditionalSessions {
                                    Button {
                                        withAnimation(DS.Motion.resolved(DS.Motion.smooth, reduceMotion: reduceMotion)) {
                                            isAdditionalSessionsExpanded.toggle()
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "chevron.down")
                                                .font(.system(size: 8.5, weight: .semibold))
                                                .rotationEffect(.degrees(isAdditionalSessionsExpanded ? 180 : 0))
                                            Text(
                                                isAdditionalSessionsExpanded
                                                    ? "Show fewer sessions"
                                                    : "+\(extraSessions.count) more active \(extraSessions.count == 1 ? "session" : "sessions")"
                                            )
                                            .font(DS.Typography.micro)
                                        }
                                        .foregroundStyle(isAdditionalSessionsHovered ? .primary : .secondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(
                                            Capsule()
                                                .fill(isAdditionalSessionsHovered ? DS.Colors.controlHoverFill(for: colorScheme) : Color.clear)
                                        )
                                        .contentShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .onHover { hovering in
                                        withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                                            isAdditionalSessionsHovered = hovering
                                        }
                                    }
                                }
                            }
                        }
                    }

                case .toolsAndMCP:
                    if let mcpSummary {
                        AppleDivider()
                        inlineMCPSection(mcpSummary)
                    }

                case .sourceControl:
                    if !gitRepositories.isEmpty {
                        AppleDivider()
                        inlineSourceControlSection(gitRepositories)
                    }
                }
            }

            if hasExtraMetadata {
                extraMetadataSection
            }
        }
        .appleCardSurface(isHighlighted: isDetailHighlighted)
        .onHover { hovering in
            isHoveringCard = hovering
            if hovering {
                if !isHoveringInlineMCP && !isHoveringInlineSC {
                    onHoverProvider(true)
                }
            } else {
                if isHoveringInlineMCP {
                    isHoveringInlineMCP = false
                    onHoverMCP(false)
                }
                if isHoveringInlineSC {
                    isHoveringInlineSC = false
                    onHoverSourceControlRepo(nil)
                    onHoverSourceControl(false)
                }
                onHoverProvider(false)
            }
        }
        .contextMenu {
            cliEasySwitchSection(includeSignInAction: false)

            tagAccountSubmenu(for: snapshot)

            Button("Add \(snapshot.providerID.displayName) Account…") {
                onAddAccount()
            }

            if canRemoveAccount(snapshot) {
                Divider()
                Button("Remove Account", role: .destructive) {
                    onRemoveAccount(snapshot)
                }
            }
        }
    }

    @ViewBuilder
    private func inlineMCPSection(_ summary: ProviderMCPSummary) -> some View {
        let used = summary.usedServers
        let configuredOnly = summary.configuredOnlyServers
        let builtInCategories = showBuiltInTools ? summary.builtInCategories : []
        let mcpCalls = summary.totalCalls
        let builtInCalls = showBuiltInTools ? summary.totalBuiltInCalls : 0
        let sectionTitle = showBuiltInTools ? "Tools & MCP" : "MCP"

        let summaryBadge: String = {
            if mcpCalls > 0 && builtInCalls > 0 {
                return "\(used.count) MCP · \(QuotaFormatter.compactTokenText(builtInCalls)) built-in"
            }
            if mcpCalls > 0 {
                return "\(used.count) MCP · \(QuotaFormatter.compactTokenText(mcpCalls))"
            }
            if builtInCalls > 0 {
                return "\(QuotaFormatter.compactTokenText(builtInCalls)) built-in"
            }
            return "\(configuredOnly.count) ready"
        }()

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)

                Text(sectionTitle)
                    .font(DS.Typography.sectionLabel)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                Text(summaryBadge)
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                Image(systemName: "chevron.left")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(DS.Colors.disclosureChevron(highlighted: isMCPDetailHighlighted || isHoveringInlineMCP))
                    .padding(.leading, 2)
            }

            if !used.isEmpty || !configuredOnly.isEmpty {
                WrappingFlowLayout(horizontalSpacing: 4, verticalSpacing: 4) {
                    if !used.isEmpty {
                        ForEach(used.prefix(4)) { server in
                            MCPServerChipView(server: server, now: now, compact: true)
                        }
                        if used.count > 4 {
                            Text("+\(used.count - 4)")
                                .font(DS.Typography.micro)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(Capsule().fill(DS.Colors.controlFill(for: colorScheme)))
                                .overlay(Capsule().strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5))
                        }
                    } else {
                        ForEach(configuredOnly.prefix(3)) { server in
                            MCPServerChipView(server: server, now: now, compact: true)
                        }
                        if configuredOnly.count > 3 {
                            Text("+\(configuredOnly.count - 3) ready")
                                .font(DS.Typography.micro)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(Capsule().fill(DS.Colors.controlFill(for: colorScheme)))
                                .overlay(Capsule().strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5))
                        }
                    }
                }
            }

            if !builtInCategories.isEmpty {
                WrappingFlowLayout(horizontalSpacing: 4, verticalSpacing: 4) {
                    ForEach(builtInCategories.prefix(4)) { usage in
                        BuiltInToolCategoryChipView(usage: usage, now: now)
                    }
                    if builtInCategories.count > 4 {
                        Text("+\(builtInCategories.count - 4)")
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(DS.Colors.controlFill(for: colorScheme)))
                            .overlay(Capsule().strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5))
                    }
                }
            }
        }
        .appleInsetSurface(isHighlighted: isMCPDetailHighlighted || isHoveringInlineMCP, cornerRadius: DS.Radius.inset, padding: 8)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHoveringInlineMCP = hovering
            if hovering {
                onHoverMCP(true)
            } else {
                onHoverMCP(false)
                if isHoveringCard && !isHoveringInlineSC {
                    onHoverProvider(true)
                }
            }
        }
    }

    @ViewBuilder
    private func inlineSourceControlSection(_ repositories: [GitRepositorySnapshot]) -> some View {
        let visibleRepos = Array(repositories.prefix(2))

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)

                Text("Source Control")
                    .font(DS.Typography.sectionLabel)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                Text("\(repositories.count) \(repositories.count == 1 ? "repo" : "repos")")
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                Image(systemName: "chevron.left")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(DS.Colors.disclosureChevron(highlighted: isSourceControlDetailHighlighted || isHoveringInlineSC))
                    .padding(.leading, 2)
            }

            VStack(alignment: .leading, spacing: 3) {
                ForEach(visibleRepos) { repo in
                    let isRowHighlighted = (isSourceControlDetailHighlighted && highlightedRepoPath == repo.rootPath)
                        || hoveredInlineRepoPath == repo.rootPath
                    HStack(spacing: 5) {
                        Text(repo.name)
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Text(repo.currentBranch)
                            .font(DS.Typography.mono(9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 105)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(DS.Colors.controlFill(for: colorScheme))
                            .overlay(Capsule().strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5))
                            .clipShape(Capsule())

                        if repo.dirtyFileCount > 0 {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 5, height: 5)
                        }

                        if repo.aheadCount > 0 {
                            Text("↑\(repo.aheadCount)")
                                .font(DS.Typography.metric(9.5))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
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
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.compact, style: .continuous)
                            .fill(isRowHighlighted ? DS.Colors.insetHoverFill(for: colorScheme) : Color.clear)
                    )
                    .contentShape(Rectangle())
                    .animation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion), value: isRowHighlighted)
                    .onHover { hovering in
                        hoveredInlineRepoPath = hovering ? repo.rootPath : (hoveredInlineRepoPath == repo.rootPath ? nil : hoveredInlineRepoPath)
                        onHoverSourceControlRepo(hovering ? repo.rootPath : nil)
                    }
                }

                if repositories.count > 2 {
                    Text("+\(repositories.count - 2) more repositories")
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                }
            }
        }
        .appleInsetSurface(isHighlighted: isSourceControlDetailHighlighted || isHoveringInlineSC, cornerRadius: DS.Radius.inset, padding: 8)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHoveringInlineSC = hovering
            if hovering {
                onHoverSourceControl(true)
            } else {
                onHoverSourceControlRepo(nil)
                onHoverSourceControl(false)
                if isHoveringCard && !isHoveringInlineMCP {
                    onHoverProvider(true)
                }
            }
        }
    }

    private var headerRow: some View {
        let headerTitle = accounts.count > 1 ? snapshot.providerID.displayName : snapshot.displayName
        let accountIdentity: String? = {
            if let email = snapshot.accountEmail, !email.isEmpty {
                return email
            }
            if let accountLabel = snapshot.accountLabel, !accountLabel.isEmpty, accountLabel != headerTitle {
                return accountLabel
            }
            return nil
        }()
        let subtitleParts = [accountIdentity, snapshot.planName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let subtitleLine = subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · ")

        return HStack(alignment: .center, spacing: 10) {
            ProviderIconWell(
                providerID: snapshot.providerID,
                iconSize: 18,
                containerSize: 30,
                cornerRadius: DS.Radius.control
            )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(headerTitle)
                        .font(DS.Typography.cardTitle)
                        .lineLimit(1)

                    if isActiveCLIDefault {
                        HStack(spacing: 3.5) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 5, height: 5)
                            Text("CLI")
                                .font(DS.Typography.micro)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(DS.Colors.controlFill(for: colorScheme))
                        .overlay(Capsule().strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5))
                        .clipShape(Capsule())
                        .help("Active CLI default account")
                    }

                    if accounts.count <= 1,
                       let tag = activeAccountCustomTag,
                       !tag.isEmpty {
                        tagBadge(tag)
                    }
                }

                if let subtitleLine {
                    Text(subtitleLine)
                        .font(DS.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 4)

            if accounts.count <= 1 && activeManagedProfile == nil {
                Button {
                    onAddAccount()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isHeaderPlusHovered ? Color.primary : (isHoveringCard ? Color.secondary : Color.primary.opacity(0.45)))
                        .frame(width: 22, height: 22)
                        .background(
                            Circle()
                                .fill(isHeaderPlusHovered ? DS.Colors.controlHoverFill(for: colorScheme) : (isHoveringCard ? DS.Colors.controlFill(for: colorScheme) : Color.clear))
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(isHeaderPlusHovered ? DS.Colors.hairlineBorder(for: colorScheme) : Color.clear, lineWidth: 0.5)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                        isHeaderPlusHovered = hovering
                    }
                }
                .help("Add another \(snapshot.providerID.displayName) account")
            }

            Image(systemName: "chevron.left")
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(DS.Colors.disclosureChevron(highlighted: isDetailHighlighted || isHoveringCard))
                .padding(.leading, 2)
                .help("Hover to inspect models & costs · Source: \(snapshot.source)")
        }
        .help("Source: \(snapshot.source)")
    }

    @ViewBuilder
    private var accountSwitcherStrip: some View {
        let displayAccounts = accounts.isEmpty ? [snapshot] : accounts

        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(displayAccounts) { account in
                        let isSelected = account.snapshotKey == snapshot.snapshotKey
                        accountPillButton(account: account, isSelected: isSelected)
                    }

                    Button {
                        onAddAccount()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(isStripPlusHovered ? .primary : .secondary)
                            .frame(width: 24, height: 22)
                            .background(
                                Capsule()
                                    .fill(isStripPlusHovered ? DS.Colors.controlHoverFill(for: colorScheme) : DS.Colors.controlFill(for: colorScheme))
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                            isStripPlusHovered = hovering
                        }
                    }
                    .help("Add \(snapshot.providerID.displayName) account")
                }
                .padding(2.5)
                .background(
                    Capsule()
                        .fill(DS.Colors.segmentedTrack(for: colorScheme))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(DS.Colors.segmentedTrackBorder(for: colorScheme), lineWidth: 0.5)
                )
                .padding(.vertical, 3)
            }
            .scrollIndicators(.never)

            Menu {
                cliEasySwitchSection(includeSignInAction: true)

                tagAccountSubmenu(for: snapshot)

                Button("Add \(snapshot.providerID.displayName) Account…") {
                    onAddAccount()
                }

                if canRemoveAccount(snapshot) {
                    Divider()
                    Button("Remove Account", role: .destructive) {
                        onRemoveAccount(snapshot)
                    }
                }
            } label: {
                Image(systemName: "arrow.left.arrow.right.circle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isEasySwitchHovered ? .primary : .secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        Circle()
                            .fill(isEasySwitchHovered ? DS.Colors.controlHoverFill(for: colorScheme) : DS.Colors.controlFill(for: colorScheme))
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.6)
                    )
                    .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .onHover { hovering in
                withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                    isEasySwitchHovered = hovering
                }
            }
            .help("Easy Switch & account actions")
        }
    }

    @ViewBuilder
    private func cliEasySwitchSection(includeSignInAction: Bool) -> some View {
        if let profile = activeManagedProfile {
            let label = profile.resolvedDisplayLabel(emailOverride: snapshot.accountEmail)
            openTerminalSubmenu(profile: profile, displayLabel: label)

            if isActiveCLIDefault {
                Label("Active CLI Default", systemImage: "checkmark")
                Button("Reset CLI to System Default") {
                    onSetCLIDefault(nil)
                }
            } else {
                Button("Set as Active CLI Default") {
                    onSetCLIDefault(profile)
                }
            }
            Button("Copy Shell Export") {
                onCopyExport(profile)
            }
            if includeSignInAction {
                Button("Sign In in Terminal") {
                    onSignInProfile(profile)
                }
            }
            Divider()
        } else if snapshot.accountSourceKind == .primary && AccountSwitchService.supportsCLIEasySwitch(for: snapshot.providerID) {
            let primaryLabel = activeAccountCustomTag ?? snapshot.accountEmail ?? "System Default"
            openTerminalSubmenu(profile: nil, displayLabel: primaryLabel)

            if isActiveCLIDefault {
                Label("Active CLI Default", systemImage: "checkmark")
            } else {
                Button("Use System Default in CLI") {
                    onSetCLIDefault(nil)
                }
            }
            Button("Copy Shell Reset") {
                onCopyExport(nil)
            }
            Divider()
        } else if includeSignInAction && snapshot.accountSourceKind == .codexBarTokenAccount && hasCodexBarApp {
            Button("Manage Accounts in CodexBar") {
                onOpenCodexBar()
            }
            Divider()
        }
    }

    @ViewBuilder
    private func openTerminalSubmenu(
        profile: ManagedAccountProfile?,
        displayLabel: String
    ) -> some View {
        Menu("Open Terminal as \(displayLabel)") {
            Button("Choose Project Folder…") {
                onLaunchTerminalInPickedFolder(profile)
            }

            if !recentProjects.isEmpty {
                Divider()
                ForEach(recentProjects) { repo in
                    Button(repo.name) {
                        onLaunchTerminal(profile, repo.rootPath)
                    }
                }
            }

            Divider()
            Button("Home Folder (~)") {
                onLaunchTerminal(profile, nil)
            }
        }
    }

    private func accountPillButton(
        account: ProviderQuotaSnapshot,
        isSelected: Bool
    ) -> some View {
        let isHovered = hoveredAccountKey == account.snapshotKey
        let dotColor: Color = {
            if account.status.isError { return .red }
            guard let lowest = account.lowestRemainingPercent else { return .secondary }
            return DS.Colors.severity(QuotaFormatter.severity(remainingPercent: lowest))
        }()
        let percentTextColor: Color = {
            if account.status.isError {
                return DS.Colors.severityText(.critical, for: colorScheme)
            }
            guard let lowest = account.lowestRemainingPercent else { return .secondary }
            return DS.Colors.severityText(QuotaFormatter.severity(remainingPercent: lowest), for: colorScheme)
        }()

        return Button {
            withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                onSelectAccount(account)
            }
        } label: {
            HStack(spacing: 4.5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5, height: 5)

                Text(account.compactAccountLabel)
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected || isHovered ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let lowest = account.lowestRemainingPercent {
                    Text(QuotaFormatter.remainingPercentText(lowest))
                        .font(DS.Typography.metric(10))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? percentTextColor : (isHovered ? .primary.opacity(0.8) : .secondary))
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background {
                if isSelected {
                    AppleSelectionLens()
                        .matchedGeometryEffect(id: "accountLens", in: accountLensNamespace)
                } else if isHovered {
                    Capsule()
                        .fill(DS.Colors.controlHoverFill(for: colorScheme))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                hoveredAccountKey = hovering ? account.snapshotKey : (hoveredAccountKey == account.snapshotKey ? nil : hoveredAccountKey)
            }
        }
        .help(account.accountEmail ?? account.compactAccountLabel)
        .contextMenu {
            tagAccountSubmenu(for: account)
            if canRemoveAccount(account) {
                Divider()
                Button("Remove Account", role: .destructive) {
                    onRemoveAccount(account)
                }
            }
        }
    }

    private func canRemoveAccount(_ account: ProviderQuotaSnapshot) -> Bool {
        account.accountSourceKind == .managedCLIProfile || account.accountSourceKind == .customKeychain
    }

    @ViewBuilder
    private func tagAccountSubmenu(for account: ProviderQuotaSnapshot) -> some View {
        let currentTag = account.accountLabel
        Menu("Tag Account") {
            ForEach(UsageStore.quickAccountTags, id: \.self) { tag in
                let isSelected = currentTag?.caseInsensitiveCompare(tag) == .orderedSame
                Button {
                    onSetAccountTag(account, tag)
                } label: {
                    if isSelected {
                        Label(tag, systemImage: "checkmark")
                    } else {
                        Text(tag)
                    }
                }
            }

            Divider()

            if currentTag != nil || activeAccountCustomTag != nil {
                Button("Clear Tag") {
                    onSetAccountTag(account, nil)
                }
            }

            Button("Custom Tag…") {
                onAddAccount()
            }
        }
    }

    private func tagBadge(_ text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "tag.fill")
                .font(.system(size: 8))
            Text(text)
                .font(DS.Typography.micro)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(DS.Colors.controlFill(for: colorScheme))
        .overlay(Capsule().strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.5))
        .clipShape(Capsule())
    }

    private func poolSection(_ group: QuotaPoolGroup) -> some View {
        let groupHasTitle = group.title != nil
        let costLine = compactPoolCostLine(for: group)

        return VStack(alignment: .leading, spacing: 8) {
            if let title = group.title {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if let iconHint = group.iconHint {
                            ProviderIconView(providerID: iconHint, size: 12)
                        }
                        Text(title)
                            .font(DS.Typography.sectionLabel)
                            .foregroundStyle(.primary)
                    }

                    if let costLine {
                        Text(costLine)
                            .font(DS.Typography.micro)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else if let subtitle = group.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            } else if let costLine {
                Text(costLine)
                    .font(DS.Typography.micro)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            HStack(alignment: .center, spacing: 16) {
                ConcentricQuotaRingView(
                    shortTermWindow: group.shortTermWindow,
                    longTermWindow: group.longTermWindow,
                    size: 66
                )

                VStack(alignment: .leading, spacing: 8) {
                    // Detail rows ordered 5h / Session first, then Weekly / Long-term.
                    if let shortTerm = group.shortTermWindow {
                        let severity = QuotaFormatter.severity(remainingPercent: shortTerm.remainingPercent)
                        windowBreakdownRow(
                            shortTerm,
                            title: compactWindowTitle(shortTerm.title, groupHasTitle: groupHasTitle),
                            barColor: ConcentricQuotaRingView.shortTermColor(for: shortTerm.remainingPercent),
                            textColor: DS.Colors.severityText(severity, for: colorScheme),
                            isOuterRing: false
                        )
                    }

                    if let longTerm = group.longTermWindow {
                        let severity = QuotaFormatter.severity(remainingPercent: longTerm.remainingPercent)
                        let longTermTextColor = severity == .healthy
                            ? DS.Colors.cyanText(for: colorScheme)
                            : DS.Colors.severityText(severity, for: colorScheme)
                        windowBreakdownRow(
                            longTerm,
                            title: compactWindowTitle(longTerm.title, groupHasTitle: groupHasTitle),
                            barColor: ConcentricQuotaRingView.longTermColor(for: longTerm.remainingPercent, colorScheme: colorScheme),
                            textColor: longTermTextColor,
                            isOuterRing: true
                        )
                    }

                    ForEach(group.extraWindows) { extra in
                        let severity = QuotaFormatter.severity(remainingPercent: extra.remainingPercent)
                        let extraTextColor = severity == .healthy
                            ? DS.Colors.cyanText(for: colorScheme)
                            : DS.Colors.severityText(severity, for: colorScheme)
                        windowBreakdownRow(
                            extra,
                            title: compactWindowTitle(extra.title, groupHasTitle: groupHasTitle),
                            barColor: ConcentricQuotaRingView.longTermColor(for: extra.remainingPercent, colorScheme: colorScheme),
                            textColor: extraTextColor,
                            isOuterRing: true
                        )
                    }
                }
            }
        }
    }

    private func compactPoolCostLine(for group: QuotaPoolGroup) -> String? {
        let todayKey = QuotaFormatter.isoDateString(from: now)

        guard let summary = costSnapshot?.poolCostSummary(for: group.id, todayDateString: todayKey) else {
            return nil
        }

        if summary.totalTokens == 0 && (summary.totalCostUSD ?? 0) == 0 {
            return "\(QuotaFormatter.currencyText(0, currencyCode: summary.currencyCode)) (30d)"
        }

        var parts: [String] = []
        if let today = summary.todayCostUSD, today > 0 {
            parts.append("Today \(QuotaFormatter.currencyText(today, currencyCode: summary.currencyCode))")
        }
        if let total = summary.totalCostUSD {
            parts.append("30d \(QuotaFormatter.currencyText(total, currencyCode: summary.currencyCode))")
        }
        if summary.todayCostUSD == nil || (summary.todayCostUSD ?? 0) <= 0,
           let avgDay = summary.averageDailyCostUSD,
           avgDay > 0 {
            parts.append("Avg \(QuotaFormatter.currencyText(avgDay, currencyCode: summary.currencyCode))/d")
        }
        if summary.totalTokens > 0 {
            parts.append("\(QuotaFormatter.compactTokenText(summary.totalTokens)) tok")
        }

        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func compactWindowTitle(_ rawTitle: String, groupHasTitle: Bool) -> String {
        guard groupHasTitle else { return rawTitle }
        for prefix in ["Gemini ", "Claude/GPT ", "Claude & GPT "] {
            if rawTitle.hasPrefix(prefix) {
                let trimmed = String(rawTitle.dropFirst(prefix.count))
                return trimmed.isEmpty ? rawTitle : trimmed
            }
        }
        return rawTitle
    }

    private func windowBreakdownRow(
        _ window: RateWindow,
        title: String,
        barColor: Color,
        textColor: Color,
        isOuterRing: Bool
    ) -> some View {
        let resetLabel: String = {
            if let resetsAt = window.resetsAt {
                return "Resets \(QuotaFormatter.countdownText(until: resetsAt, now: now))"
            }
            if let desc = window.resetDescription, !desc.isEmpty {
                return desc
            }
            return ""
        }()
        let pace = window.paceProjection(now: now)

        return VStack(alignment: .leading, spacing: 3.5) {
            HStack(spacing: 8) {
                ringIndicator(color: barColor, isOuterRing: isOuterRing)

                Text(title)
                    .font(DS.Typography.bodyMedium)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if !resetLabel.isEmpty {
                    Text(resetLabel)
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Text("\(QuotaFormatter.remainingPercentText(window.remainingPercent)) left")
                    .font(DS.Typography.metric(11))
                    .monospacedDigit()
                    .foregroundStyle(textColor)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                    .layoutPriority(1)
            }

            GeometryReader { geometry in
                let fraction = max(0, min(1, window.remainingPercent / 100.0))
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(DS.Colors.track(for: colorScheme))
                        .frame(height: 5)
                    Capsule()
                        .fill(barColor)
                        .frame(
                            width: max(fraction > 0 ? 4 : 0, geometry.size.width * fraction),
                            height: 5
                        )
                        .animation(DS.Motion.resolved(DS.Motion.gentle, reduceMotion: reduceMotion), value: fraction)
                    if let pace, pace.showsMarker {
                        let markerX = min(
                            max(1, geometry.size.width * pace.expectedRemainingFraction),
                            max(1, geometry.size.width - 1.5)
                        )
                        RoundedRectangle(cornerRadius: 0.75)
                            .fill(Color.primary.opacity(0.85))
                            .frame(width: 1.5, height: 8)
                            .shadow(
                                color: colorScheme == .dark ? Color.black.opacity(0.55) : Color.white.opacity(0.65),
                                radius: 0.5
                            )
                            .offset(x: markerX - 0.75)
                    }
                }
            }
            .frame(height: 8)

            if let pace {
                Text(pace.summaryText)
                    .font(DS.Typography.micro)
                    .monospacedDigit()
                    .foregroundStyle(paceStatusColor(pace))
                    .lineLimit(1)
            }
        }
        .help(pace?.tooltipText ?? "")
    }

    private func paceStatusColor(_ pace: RateWindowPaceProjection) -> Color {
        switch pace.status {
        case .depleted:
            return DS.Colors.severityText(.critical, for: colorScheme)
        case .deficit:
            if abs(pace.deltaPercent) >= 25 || (pace.projectedDepletionSeconds ?? .infinity) < 3600 {
                return DS.Colors.severityText(.critical, for: colorScheme)
            }
            return DS.Colors.severityText(.warning, for: colorScheme)
        case .reserve, .onPace:
            return .secondary
        }
    }

    @ViewBuilder
    private func ringIndicator(color: Color, isOuterRing: Bool) -> some View {
        if isOuterRing {
            Circle()
                .stroke(color, lineWidth: 2)
                .frame(width: 8, height: 8)
        } else {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .padding(0.5)
        }
    }

    private var extraMetadataSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(DS.Motion.resolved(DS.Motion.smooth, reduceMotion: reduceMotion)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Text(isExpanded ? "Hide details" : "Show details")
                        .font(DS.Typography.captionMedium)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .foregroundStyle(isShowDetailsHovered ? .primary : .secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    Capsule()
                        .fill(isShowDetailsHovered ? DS.Colors.controlHoverFill(for: colorScheme) : Color.clear)
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(DS.Motion.resolved(.easeOut(duration: 0.14), reduceMotion: reduceMotion)) {
                    isShowDetailsHovered = hovering
                }
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 5) {
                    if !snapshot.source.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            Text("Source")
                                .font(DS.Typography.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(snapshot.source)
                                .font(DS.Typography.captionMedium)
                                .multilineTextAlignment(.trailing)
                        }
                    }

                    if let pace = snapshot.paceSummary {
                        Text(pace)
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let credits = snapshot.resetCreditsCount, credits > 0 {
                        let expiryText = snapshot.resetCreditsExpiresAt.map {
                            " (expires \(QuotaFormatter.countdownText(until: $0, now: now)))"
                        } ?? ""
                        Text("Reset credits: \(credits) available\(expiryText)")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                    }

                    ForEach(snapshot.details) { row in
                        HStack(alignment: .top, spacing: 8) {
                            Text(row.label)
                                .font(DS.Typography.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(row.value)
                                .font(DS.Typography.captionMedium)
                                .multilineTextAlignment(.trailing)
                            if let secondary = row.secondaryValue {
                                Text("(\(secondary))")
                                    .font(DS.Typography.micro)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(.top, 2)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}
