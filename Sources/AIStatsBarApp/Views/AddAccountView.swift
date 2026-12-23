import AppKit
import SwiftUI
import AIStatsBarCore

struct AddAccountView: View {
    @Bindable var store: UsageStore

    enum Target: Equatable, Identifiable {
        case claude
        case codex
        case antigravity
        case gemini
        case apiPreset(CustomProviderPreset)

        var id: String {
            switch self {
            case .claude: return "claude"
            case .codex: return "codex"
            case .antigravity: return "antigravity"
            case .gemini: return "gemini"
            case .apiPreset(let preset): return "api:\(preset.rawValue)"
            }
        }

        var providerID: ProviderID {
            switch self {
            case .claude: return .claude
            case .codex: return .codex
            case .antigravity: return .antigravity
            case .gemini: return .gemini
            case .apiPreset(let preset): return preset.defaultProviderID
            }
        }
    }

    private static let apiQuickPresets: [CustomProviderPreset] = [
        .zai, .moonshot, .openRouter, .deepSeek, .openAI, .anthropic
    ]

    private static let accountLabelChips: [String] = UsageStore.quickAccountTags
    private static let apiLabelChips: [String] = UsageStore.quickAccountTags

    @State private var selectedTarget: Target?
    @State private var customProviderIDOverride: String?
    @State private var customDisplayNameOverride: String?
    @State private var editingTagItemID: String?

    @State private var labelInput: String = ""
    @State private var customFolderInput: String = ""
    @State private var claudeTokenInput: String = ""

    @State private var apiKeyInput: String = ""
    @State private var endpointURLInput: String = ""
    @State private var authHeaderInput: String = "Authorization"
    @State private var authPrefixInput: String = "Bearer "

    @State private var showAdvanced: Bool = false
    @State private var isConnecting: Bool = false
    @State private var statusError: String?
    @State private var statusInfo: String?
    @State private var hoveredTileID: String?
    @State private var isAdvancedHovered: Bool = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let target = resolvedActiveTarget {
                stepTwoView(for: target)
            } else {
                stepOneGridView
            }

            if let statusError {
                feedbackBanner(statusError, isError: true)
            } else if let statusInfo {
                feedbackBanner(statusInfo, isError: false)
            }
        }
        .padding(DS.Spacing.lg)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            syncInitialSelection()
            store.refreshLocalProviderDetections()
        }
        .onChange(of: store.preselectedAddAccountProviderID) { _, _ in
            syncInitialSelection()
        }
        .onChange(of: store.pendingSignIn?.id) { _, _ in
            if let pending = store.pendingSignIn {
                selectedTarget = Self.target(for: pending.providerID)
            }
        }
    }

    private var resolvedActiveTarget: Target? {
        if let pending = store.pendingSignIn {
            return Self.target(for: pending.providerID)
        }
        return selectedTarget
    }

    // MARK: - Step 1: Minimal Provider Grid

    private var stepOneGridView: some View {
        let existingAccounts = store.connectedAccounts(for: nil)

        return VStack(alignment: .leading, spacing: 12) {
            if !existingAccounts.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("Connected Accounts")
                            .font(DS.Typography.sectionLabel)
                            .foregroundStyle(.secondary)
                        countBadge(existingAccounts.count)
                        Spacer()
                    }

                    cardContainer {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(existingAccounts.enumerated()), id: \.element.id) { index, item in
                                if index > 0 {
                                    AppleDivider()
                                }
                                connectedAccountRow(item, showProviderName: true)
                            }
                        }
                    }
                }
            } else {
                Text("Choose a service to connect")
                    .font(DS.Typography.bodyMedium)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Sign in with Account")
                    .font(DS.Typography.sectionLabel)
                    .foregroundStyle(.secondary)

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                    spacing: 8
                ) {
                    accountGridTile(
                        target: .claude,
                        title: "Claude",
                        subtitle: "Browser / CLI"
                    )
                    accountGridTile(
                        target: .codex,
                        title: "Codex",
                        subtitle: "Browser OAuth"
                    )
                    accountGridTile(
                        target: .antigravity,
                        title: "Antigravity",
                        subtitle: "Google / agy"
                    )
                    accountGridTile(
                        target: .gemini,
                        title: "Gemini",
                        subtitle: "Google OAuth"
                    )
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Connect with API Key")
                    .font(DS.Typography.sectionLabel)
                    .foregroundStyle(.secondary)

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 126), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(Self.apiQuickPresets) { preset in
                        apiGridTile(preset: preset)
                    }
                }
            }

            AppleDivider()

            HStack {
                Button {
                    withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                        selectTarget(.apiPreset(.custom))
                    }
                } label: {
                    Label("Custom API", systemImage: "slider.horizontal.3")
                        .font(DS.Typography.captionMedium)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)

                Spacer()

                Button {
                    store.openProviderManager(tab: .providers)
                } label: {
                    HStack(spacing: 3) {
                        Text("Manage All Providers")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(DS.Typography.captionMedium)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Color.accentColor)
            }
        }
    }

    private func accountGridTile(target: Target, title: String, subtitle: String) -> some View {
        let pid = target.providerID
        let count = connectedCount(for: pid)
        let tileID = "acct:\(target.id)"

        return Button {
            withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                selectTarget(target)
            }
        } label: {
            HStack(spacing: 10) {
                ProviderIconWell(
                    providerID: pid,
                    iconSize: 17,
                    containerSize: 28,
                    cornerRadius: DS.Radius.control
                )

                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 5) {
                        Text(title)
                            .font(DS.Typography.bodyMedium)
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if count > 0 {
                            countBadge(count)
                        }
                    }

                    Text(subtitle)
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .appleCardSurface(
                isHighlighted: hoveredTileID == tileID,
                cornerRadius: DS.Radius.card,
                padding: 10
            )
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredTileID = hovering ? tileID : (hoveredTileID == tileID ? nil : hoveredTileID)
        }
    }

    private func apiGridTile(preset: CustomProviderPreset) -> some View {
        let pid = preset.defaultProviderID
        let count = connectedCount(for: pid)
        let tileID = "api:\(preset.rawValue)"

        return Button {
            withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                selectTarget(.apiPreset(preset))
            }
        } label: {
            HStack(spacing: 6) {
                ProviderIconWell(
                    providerID: pid,
                    iconSize: 14,
                    containerSize: 22,
                    cornerRadius: DS.Radius.compact
                )

                Text(preset.shortDisplayName)
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 2)

                if count > 0 {
                    countBadge(count)
                }
            }
            .appleCardSurface(
                isHighlighted: hoveredTileID == tileID,
                cornerRadius: DS.Radius.inset,
                padding: 8
            )
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredTileID = hovering ? tileID : (hoveredTileID == tileID ? nil : hoveredTileID)
        }
    }

    // MARK: - Step 2 Router

    @ViewBuilder
    private func stepTwoView(for target: Target) -> some View {
        switch target {
        case .claude:
            managedAccountStepView(kind: .claudeConfigDir)
        case .codex:
            managedAccountStepView(kind: .codexHome)
        case .antigravity:
            antigravityStepView
        case .gemini:
            geminiStepView
        case .apiPreset(let preset):
            apiKeyStepView(preset: preset)
        }
    }

    // MARK: - Step 2A: Claude & Codex Account Setup

    @ViewBuilder
    private func managedAccountStepView(kind: ManagedAccountKind) -> some View {
        let pid = kind.providerID
        let providerName = kind.shortProviderName
        let isCLIInstalled = (kind == .claudeConfigDir) ? store.isClaudeCLIInstalled : store.isCodexCLIInstalled

        VStack(alignment: .leading, spacing: 10) {
            if let pending = store.pendingSignIn, pending.providerID == pid {
                liveSignInCard(pending: pending)
            } else {
                stepHeaderRow(showBack: true, trailingURL: nil)

                cardContainer {
                    HStack(spacing: 10) {
                        ProviderIconWell(
                            providerID: pid,
                            iconSize: 20,
                            containerSize: 32,
                            cornerRadius: DS.Radius.control
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Add \(providerName) Account")
                                .font(DS.Typography.cardTitle)
                            Text("Sign in with another \(providerName) account to view its quotas and switch anytime.")
                                .font(DS.Typography.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                existingProviderAccountsSection(for: pid)

                cardContainer {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Account Name (optional)")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 6) {
                            ForEach(Self.accountLabelChips, id: \.self) { chip in
                                labelChip(chip, currentText: $labelInput)
                            }
                            Spacer()
                        }

                        TextField(
                            "Optional (defaults to account email)",
                            text: $labelInput
                        )
                        .font(DS.Typography.body)
                        .appleTextFieldStyle()
                    }
                }

                if !isCLIInstalled {
                    cliMissingBanner(
                        cliName: providerName,
                        fallbackPreset: kind == .claudeConfigDir ? .anthropic : .openAI
                    )
                }

                Button {
                    startManagedSignIn(kind: kind)
                } label: {
                    Text(primarySignInButtonTitle(kind: kind, isCLIInstalled: isCLIInstalled))
                        .font(DS.Typography.bodyMedium)
                        .frame(maxWidth: .infinity)
                }
                .appleGlassButtonStyle(prominent: true, controlSize: .regular)

                advancedDisclosure {
                    VStack(alignment: .leading, spacing: 8) {
                        if kind == .claudeConfigDir {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("OAuth Token / API Key (optional)")
                                        .font(DS.Typography.captionMedium)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("Get token via CLI") {
                                        _ = store.launchTerminalSignIn(command: "claude setup-token")
                                        statusInfo = "Opened Terminal with `claude setup-token`. Paste the generated token below."
                                    }
                                    .buttonStyle(.borderless)
                                    .font(DS.Typography.micro)
                                    .foregroundStyle(Color.accentColor)
                                }

                                HStack(spacing: 6) {
                                    SecureField("Optional sk-ant-... for quota bars", text: $claudeTokenInput)
                                        .font(DS.Typography.mono(11, weight: .regular))
                                        .appleTextFieldStyle()
                                    Button("Paste") {
                                        if let clip = clipboardString() {
                                            claudeTokenInput = clip
                                        }
                                    }
                                    .appleGlassButtonStyle(prominent: false)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Profile Folder (optional)")
                                .font(DS.Typography.captionMedium)
                                .foregroundStyle(.secondary)

                            HStack(spacing: 6) {
                                TextField("Auto-managed isolated folder", text: $customFolderInput)
                                    .font(DS.Typography.mono(11, weight: .regular))
                                    .appleTextFieldStyle()
                                Button("Choose…") {
                                    chooseManagedFolder()
                                }
                                .appleGlassButtonStyle(prominent: false)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Live Sign-In Waiting / Result Card

    private func liveSignInCard(pending: PendingAccountSignIn) -> some View {
        let pid = pending.providerID

        return cardContainer {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 10) {
                    ProviderIconWell(
                        providerID: pid,
                        iconSize: 20,
                        containerSize: 32,
                        cornerRadius: DS.Radius.control
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        switch pending.status {
                        case .waiting:
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Waiting for \(pid.displayName) sign-in…")
                                    .font(DS.Typography.cardTitle)
                            }
                        case .connected(let email):
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(DS.Colors.severityText(.healthy, for: colorScheme))
                                Text("Connected!")
                                    .font(DS.Typography.cardTitle)
                            }
                            if let email, !email.isEmpty {
                                Text(email)
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(.secondary)
                            }
                        case .failed(let message):
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(DS.Colors.severityText(.warning, for: colorScheme))
                                Text(message)
                                    .font(DS.Typography.sectionLabel)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }

                    Spacer()
                }

                if case .waiting = pending.status {
                    Text(
                        "Terminal opened to start browser sign-in. Complete login in your browser and AIStatsBar will detect your account automatically."
                    )
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            if pending.terminalCommand != nil {
                                Button {
                                    store.reopenPendingSignInTerminal()
                                } label: {
                                    Label("Re-open Terminal", systemImage: "terminal")
                                        .font(DS.Typography.captionMedium)
                                }
                                .appleGlassButtonStyle(prominent: false)
                            }

                            if pending.copyableCommand != nil || pending.terminalCommand != nil {
                                Button {
                                    store.copyPendingSignInCommand()
                                    statusInfo = "Copied sign-in command to clipboard."
                                } label: {
                                    Label("Copy Command", systemImage: "doc.on.doc")
                                        .font(DS.Typography.captionMedium)
                                }
                                .appleGlassButtonStyle(prominent: false)
                            }
                        }

                        if let loginURL = pending.discoveredLoginURL {
                            Button {
                                NSWorkspace.shared.open(loginURL)
                            } label: {
                                Label("Open Login Page", systemImage: "arrow.up.right.square")
                                    .font(DS.Typography.captionMedium)
                            }
                            .appleGlassButtonStyle(prominent: false)
                        }
                    }
                } else if case .failed = pending.status {
                    HStack(spacing: 8) {
                        if pending.terminalCommand != nil {
                            Button {
                                store.reopenPendingSignInTerminal()
                            } label: {
                                Label("Re-open Terminal", systemImage: "terminal")
                                    .font(DS.Typography.captionMedium)
                            }
                            .appleGlassButtonStyle(prominent: false)
                        }

                        if pending.copyableCommand != nil || pending.terminalCommand != nil {
                            Button {
                                store.copyPendingSignInCommand()
                                statusInfo = "Copied sign-in command to clipboard."
                            } label: {
                                Label("Copy Command", systemImage: "doc.on.doc")
                                    .font(DS.Typography.captionMedium)
                            }
                            .appleGlassButtonStyle(prominent: false)
                        }
                    }
                }

                if case .connected = pending.status {
                    AppleDivider()

                    HStack {
                        Spacer()
                        Button("Done") {
                            store.cancelPendingSignIn()
                        }
                        .appleGlassButtonStyle(prominent: true)
                    }
                } else {
                    AppleDivider()

                    HStack(spacing: 8) {
                        Button("Cancel") {
                            store.cancelPendingSignIn()
                        }
                        .appleGlassButtonStyle(prominent: false)

                        Spacer()

                        Button("I've Signed In") {
                            store.confirmPendingSignInManually()
                        }
                        .appleGlassButtonStyle(prominent: true)
                    }
                }
            }
        }
    }

    // MARK: - Step 2B: API Key Setup

    private func apiKeyStepView(preset: CustomProviderPreset) -> some View {
        let resolvedProviderID = customProviderIDOverride.map { ProviderID($0) } ?? preset.defaultProviderID
        let baseName = customDisplayNameOverride ?? preset.shortDisplayName
        let existingCount = connectedCount(for: resolvedProviderID)
        let defaultSuggested = store.suggestedNextLabel(for: resolvedProviderID)
        let defaultPlaceholder = existingCount == 0 ? "Optional (defaults to \(baseName))" : "Optional (defaults to \(defaultSuggested))"

        return VStack(alignment: .leading, spacing: 10) {
            stepHeaderRow(showBack: true, trailingURL: preset.apiKeyConsoleURL)

            cardContainer {
                HStack(spacing: 10) {
                    ProviderIconWell(
                        providerID: resolvedProviderID,
                        iconSize: 20,
                        containerSize: 32,
                        cornerRadius: DS.Radius.control
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(existingCount > 0 ? "Add" : "Connect") \(baseName)")
                            .font(DS.Typography.cardTitle)
                        Text(preset.helpSummary)
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if customProviderIDOverride != nil {
                HStack {
                    Spacer()
                    Button {
                        store.openProviderManager(tab: .providers)
                    } label: {
                        HStack(spacing: 3) {
                            Text("Manage all options in Providers")
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .font(DS.Typography.captionMedium)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.accentColor)
                }
            }

            existingProviderAccountsSection(for: resolvedProviderID)

            cardContainer {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Account Label (optional)")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 6) {
                            ForEach(Self.apiLabelChips, id: \.self) { chip in
                                labelChip(chip, currentText: $labelInput)
                            }
                            Spacer()
                        }

                        TextField(defaultPlaceholder, text: $labelInput)
                            .font(DS.Typography.body)
                            .appleTextFieldStyle()
                    }

                    AppleDivider()

                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("API Key")
                                .font(DS.Typography.captionMedium)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Label("Keychain", systemImage: "lock.shield")
                                .font(DS.Typography.micro)
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: 6) {
                            SecureField(preset.defaultKeyPlaceholder, text: $apiKeyInput)
                                .font(DS.Typography.mono(11.5, weight: .regular))
                                .appleTextFieldStyle()

                            Button("Paste") {
                                if let clip = clipboardString() {
                                    apiKeyInput = clip
                                }
                            }
                            .appleGlassButtonStyle(prominent: false)
                        }
                    }

                    if preset == .custom {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Endpoint URL")
                                .font(DS.Typography.captionMedium)
                                .foregroundStyle(.secondary)
                            TextField("https://api.example.com/v1/usage", text: $endpointURLInput)
                                .font(DS.Typography.mono(11.5, weight: .regular))
                                .appleTextFieldStyle()
                        }
                    }
                }
            }

            Button {
                Task { await connectAPIKey(preset: preset, resolvedProviderID: resolvedProviderID, baseName: baseName, existingCount: existingCount) }
            } label: {
                HStack(spacing: 6) {
                    if isConnecting {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                            .colorScheme(.dark)
                    }
                    Text(isConnecting ? "Connecting…" : "Connect")
                        .font(DS.Typography.bodyMedium)
                }
                .frame(maxWidth: .infinity)
            }
            .appleGlassButtonStyle(prominent: true, controlSize: .regular)
            .disabled(isConnectButtonDisabled(preset: preset))

            advancedDisclosure {
                VStack(alignment: .leading, spacing: 8) {
                    if preset != .custom {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Endpoint URL")
                                .font(DS.Typography.captionMedium)
                                .foregroundStyle(.secondary)
                            TextField("https://...", text: $endpointURLInput)
                                .font(DS.Typography.mono(11, weight: .regular))
                                .appleTextFieldStyle()
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Auth Header")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(.secondary)
                        TextField("Authorization", text: $authHeaderInput)
                            .font(DS.Typography.mono(11, weight: .regular))
                            .appleTextFieldStyle()
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Auth Prefix")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(.secondary)
                        TextField("Bearer ", text: $authPrefixInput)
                            .font(DS.Typography.mono(11, weight: .regular))
                            .appleTextFieldStyle()
                    }
                }
            }
        }
    }

    // MARK: - Step 2C: Antigravity & Gemini

    private var antigravityStepView: some View {
        let isInstalled = store.antigravityExecutablePath != nil
        let existing = store.snapshots.filter { $0.providerID == .antigravity }
        let hasHealthyConnection = existing.contains { !$0.status.isError }
        let docsURL = BuiltInProviderCatalog.descriptor(for: .antigravity)?.cliInstallDocsURL
            ?? URL(string: "https://antigravity.google")!

        return VStack(alignment: .leading, spacing: 10) {
            stepHeaderRow(showBack: true, trailingURL: nil)

            cardContainer {
                HStack(spacing: 10) {
                    ProviderIconWell(
                        providerID: .antigravity,
                        iconSize: 20,
                        containerSize: 32,
                        cornerRadius: DS.Radius.control
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Antigravity")
                                .font(DS.Typography.cardTitle)
                            if hasHealthyConnection {
                                Text("\(existing.count) connected")
                                    .font(DS.Typography.micro)
                                    .foregroundStyle(DS.Colors.severityText(.healthy, for: colorScheme))
                            }
                        }
                        Text(
                            hasHealthyConnection
                                ? (store.isCodexBarAppInstalled
                                    ? "Antigravity CLI tracks one active session. Add extra Google accounts in CodexBar to monitor multiple accounts side by side."
                                    : "Antigravity CLI tracks one active Google account at a time.")
                                : "Sign in with Google via the official `agy` CLI to track Gemini and Claude/GPT pools."
                        )
                        .font(DS.Typography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            existingProviderAccountsSection(for: .antigravity)

            if !hasHealthyConnection {
                Button {
                    if isInstalled {
                        triggerAntigravitySignIn(command: "agy")
                    } else {
                        NSWorkspace.shared.open(docsURL)
                    }
                } label: {
                    Text(isInstalled ? "Sign in with Antigravity" : "Get Antigravity CLI")
                        .font(DS.Typography.bodyMedium)
                        .frame(maxWidth: .infinity)
                }
                .appleGlassButtonStyle(prominent: true, controlSize: .regular)
            } else if store.isCodexBarAppInstalled {
                Button {
                    if !store.openCodexBarApp() {
                        statusError = "Could not open CodexBar.app."
                    }
                } label: {
                    Text("Add Extra Account in CodexBar")
                        .font(DS.Typography.bodyMedium)
                        .frame(maxWidth: .infinity)
                }
                .appleGlassButtonStyle(prominent: true, controlSize: .regular)

                Button {
                    if isInstalled {
                        triggerAntigravitySignIn(command: "agy")
                    } else {
                        NSWorkspace.shared.open(docsURL)
                    }
                } label: {
                    Text(isInstalled ? "Switch Active agy Session" : "Get Antigravity CLI")
                        .font(DS.Typography.bodyMedium)
                        .frame(maxWidth: .infinity)
                }
                .appleGlassButtonStyle(prominent: false, controlSize: .regular)
            } else {
                Button {
                    if isInstalled {
                        triggerAntigravitySignIn(command: "agy")
                    } else {
                        NSWorkspace.shared.open(docsURL)
                    }
                } label: {
                    Text(isInstalled ? "Switch / Re-sign In" : "Get Antigravity CLI")
                        .font(DS.Typography.bodyMedium)
                        .frame(maxWidth: .infinity)
                }
                .appleGlassButtonStyle(prominent: true, controlSize: .regular)
            }
        }
    }

    @ViewBuilder
    private var geminiStepView: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let pending = store.pendingSignIn, pending.providerID == .gemini {
                liveSignInCard(pending: pending)
            } else {
                stepHeaderRow(showBack: true, trailingURL: nil)

                cardContainer {
                    HStack(spacing: 10) {
                        ProviderIconWell(
                            providerID: .gemini,
                            iconSize: 20,
                            containerSize: 32,
                            cornerRadius: DS.Radius.control
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Gemini")
                                .font(DS.Typography.cardTitle)
                            Text("Sign in with your Google account via Gemini CLI to track usage.")
                                .font(DS.Typography.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                existingProviderAccountsSection(for: .gemini)

                Button {
                    statusError = nil
                    statusInfo = nil
                    store.beginGeminiSignIn()
                } label: {
                    Text("Sign in with Gemini")
                        .font(DS.Typography.bodyMedium)
                        .frame(maxWidth: .infinity)
                }
                .appleGlassButtonStyle(prominent: true, controlSize: .regular)
            }
        }
    }

    // MARK: - Actions

    private func startManagedSignIn(kind: ManagedAccountKind) {
        statusError = nil
        statusInfo = nil
        do {
            try store.beginManagedProfileSignIn(
                kind: kind,
                label: labelInput,
                customDirectoryPath: customFolderInput.isEmpty ? nil : customFolderInput,
                credentialSecret: (kind == .claudeConfigDir && !claudeTokenInput.isEmpty) ? claudeTokenInput : nil
            )
            labelInput = ""
            customFolderInput = ""
            claudeTokenInput = ""
        } catch {
            statusError = error.localizedDescription
        }
    }

    private func connectAPIKey(
        preset: CustomProviderPreset,
        resolvedProviderID: ProviderID,
        baseName: String,
        existingCount: Int
    ) async {
        isConnecting = true
        statusError = nil
        statusInfo = nil
        defer { isConnecting = false }

        let trimmedLabel = labelInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedDisplayName: String
        if !trimmedLabel.isEmpty {
            resolvedDisplayName = "\(baseName) (\(trimmedLabel))"
        } else if existingCount == 0 {
            resolvedDisplayName = baseName
        } else {
            resolvedDisplayName = "\(baseName) (\(store.suggestedNextLabel(for: resolvedProviderID)))"
        }

        let trimmedSecret = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = CustomProviderConfig(
            preset: preset,
            providerIDRaw: customProviderIDOverride ?? preset.defaultProviderID.rawValue,
            displayName: resolvedDisplayName,
            authMethod: .apiKey,
            endpointURL: endpointURLInput,
            authHeaderName: authHeaderInput,
            authPrefix: authPrefixInput,
            additionalHeaders: preset.defaultAdditionalHeaders
        )

        do {
            _ = try await store.testCustomProvider(config: config, secret: trimmedSecret)
            try store.saveCustomProvider(config: config, secret: trimmedSecret)
            apiKeyInput = ""
        } catch {
            statusError = error.localizedDescription
        }
    }

    private func triggerAntigravitySignIn(command: String) {
        statusError = nil
        if store.launchTerminalSignIn(command: command) {
            statusInfo = "Opened Terminal with `\(command)` — finish signing in, then refresh."
        } else {
            statusInfo = "Copied `\(command)` to clipboard — paste it into Terminal."
        }
    }

    // MARK: - Selection & State Helpers

    private func syncInitialSelection() {
        if let pending = store.pendingSignIn {
            selectedTarget = Self.target(for: pending.providerID)
            return
        }
        guard let providerID = store.preselectedAddAccountProviderID else { return }
        store.preselectedAddAccountProviderID = nil

        let mapped = Self.target(for: providerID)
        let isDirectCustomFallback = (mapped == .apiPreset(.custom))
        let descriptor = BuiltInProviderCatalog.descriptor(for: providerID)
        selectTarget(
            mapped,
            providerIDOverride: isDirectCustomFallback ? providerID.rawValue : nil,
            displayNameOverride: isDirectCustomFallback ? (descriptor?.displayName ?? providerID.displayName) : nil
        )
    }

    private func selectTarget(
        _ target: Target,
        providerIDOverride: String? = nil,
        displayNameOverride: String? = nil
    ) {
        selectedTarget = target
        customProviderIDOverride = providerIDOverride
        customDisplayNameOverride = displayNameOverride
        editingTagItemID = nil
        labelInput = ""
        customFolderInput = ""
        claudeTokenInput = ""
        apiKeyInput = ""
        showAdvanced = false
        statusError = nil
        statusInfo = nil

        if case .apiPreset(let preset) = target {
            endpointURLInput = preset.defaultEndpointURL
            authHeaderInput = preset.defaultAuthHeaderName
            authPrefixInput = preset.defaultAuthPrefix
        }
    }

    static func target(for providerID: ProviderID) -> Target {
        switch providerID {
        case .claude:
            return .claude
        case .codex:
            return .codex
        case .antigravity:
            return .antigravity
        case .gemini:
            return .gemini
        case .zai:
            return .apiPreset(.zai)
        case .moonshot:
            return .apiPreset(.moonshot)
        default:
            switch providerID.rawValue {
            case "openrouter":
                return .apiPreset(.openRouter)
            case "deepseek":
                return .apiPreset(.deepSeek)
            case "openai":
                return .apiPreset(.openAI)
            case "anthropic":
                return .apiPreset(.anthropic)
            default:
                return .apiPreset(.custom)
            }
        }
    }

    private func connectedCount(for providerID: ProviderID) -> Int {
        store.connectedAccounts(for: providerID).count
    }

    @ViewBuilder
    private func existingProviderAccountsSection(for providerID: ProviderID) -> some View {
        let existing = store.connectedAccounts(for: providerID)
        if !existing.isEmpty {
            cardContainer {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Text("Connected \(providerID.displayName) Accounts")
                            .font(DS.Typography.sectionLabel)
                            .foregroundStyle(.secondary)
                        countBadge(existing.count)
                        Spacer()
                    }

                    ForEach(Array(existing.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            AppleDivider()
                        }
                        connectedAccountRow(item, showProviderName: false)
                    }
                }
            }
        }
    }

    private func connectedAccountRow(_ item: ConnectedAccountItem, showProviderName: Bool) -> some View {
        ConnectedAccountRowView(
            item: item,
            showProviderName: showProviderName,
            isEditingTag: editingTagItemID == item.id,
            onToggleEditTag: {
                withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                    editingTagItemID = (editingTagItemID == item.id) ? nil : item.id
                }
            },
            onSaveTag: { newTag in
                store.setAccountTag(
                    newTag,
                    snapshotKey: item.snapshotKey,
                    providerID: item.providerID,
                    accountEmail: item.accountEmail,
                    sourceKind: item.sourceKind,
                    managedProfileID: item.managedProfile?.id
                )
                editingTagItemID = nil
            },
            recentProjects: store.recentProjectRepositories(for: item.providerID),
            onOpenTerminal: { workingDirectory in
                _ = store.launchAccountTerminal(
                    providerID: item.providerID,
                    profile: item.managedProfile,
                    displayLabel: item.displayTitle,
                    workingDirectory: workingDirectory
                )
            },
            onOpenTerminalInPickedFolder: {
                store.chooseProjectFolderAndLaunchTerminal(
                    providerID: item.providerID,
                    profile: item.managedProfile,
                    displayLabel: item.displayTitle
                )
            },
            onSelectCLIDefault: {
                do {
                    statusError = nil
                    try store.selectCLIDefault(for: item)
                } catch {
                    statusError = error.localizedDescription
                }
            },
            onRemove: (item.managedProfile != nil || item.customProvider != nil) ? {
                if let profile = item.managedProfile {
                    store.removeManagedAccountProfile(id: profile.id)
                } else if let custom = item.customProvider {
                    store.removeCustomProvider(id: custom.id)
                }
            } : nil
        )
    }

    private func primarySignInButtonTitle(kind: ManagedAccountKind, isCLIInstalled: Bool) -> String {
        switch kind {
        case .codexHome:
            return "Sign in with Codex"
        case .claudeConfigDir:
            return "Sign in with Claude"
        }
    }

    private func isConnectButtonDisabled(preset: CustomProviderPreset) -> Bool {
        if isConnecting { return true }
        if apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        if preset == .custom && endpointURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return false
    }

    private func isFailedStatus(_ status: PendingSignInStatus) -> Bool {
        if case .failed = status { return true }
        return false
    }

    private func clipboardString() -> String? {
        let value = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty == false) ? value : nil
    }

    private func chooseManagedFolder() {
        let panel = NSOpenPanel()
        panel.title = "Select Profile Config Directory"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.showsHiddenFiles = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            customFolderInput = url.path
        }
    }

    // MARK: - Reusable Subviews

    private func stepHeaderRow(showBack: Bool, trailingURL: URL?) -> some View {
        HStack {
            if showBack {
                AppleQuietPillButton(title: "All Services", systemName: "chevron.left") {
                    withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                        selectedTarget = nil
                        customProviderIDOverride = nil
                        customDisplayNameOverride = nil
                        editingTagItemID = nil
                        statusError = nil
                        statusInfo = nil
                    }
                }
            }

            Spacer()

            if let trailingURL {
                Button {
                    NSWorkspace.shared.open(trailingURL)
                } label: {
                    HStack(spacing: 3) {
                        Text("Get API Key")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .font(DS.Typography.captionMedium)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Color.accentColor)
            }
        }
    }

    private func labelChip(_ title: String, currentText: Binding<String>) -> some View {
        let isSelected = currentText.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(title) == .orderedSame
        return AppleTagChipButton(
            title: title,
            isSelected: isSelected,
            paddingHorizontal: 10,
            paddingVertical: 4
        ) {
            withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                currentText.wrappedValue = isSelected ? "" : title
            }
        }
    }

    private func cliMissingBanner(cliName: String, fallbackPreset: CustomProviderPreset) -> some View {
        AppleNoticeBanner(
            text: "\(cliName) CLI isn't detected on this Mac yet.",
            tone: .warning,
            actionTitle: "Use \(fallbackPreset.shortDisplayName)",
            onAction: {
                withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                    selectTarget(.apiPreset(fallbackPreset))
                }
            }
        )
    }

    private func advancedDisclosure<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(DS.Motion.resolved(DS.Motion.smooth, reduceMotion: reduceMotion)) {
                    showAdvanced.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .rotationEffect(.degrees(showAdvanced ? 90 : 0))
                    Text("Advanced")
                        .font(DS.Typography.captionMedium)
                    Spacer()
                }
                .foregroundStyle(isAdvancedHovered ? Color.primary : Color.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(DS.Motion.resolved(DS.Motion.hover, reduceMotion: reduceMotion)) {
                    isAdvancedHovered = hovering
                }
            }

            if showAdvanced {
                cardContainer {
                    content()
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func countBadge(_ count: Int) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(DS.Colors.severityText(.healthy, for: colorScheme))
                .frame(width: 5, height: 5)
            Text("\(count)")
                .font(DS.Typography.metric(9.5))
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(DS.Colors.controlFill(for: colorScheme))
        )
        .overlay(
            Capsule()
                .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.75)
        )
    }

    private func cardContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .appleCardSurface(padding: 12)
    }

    private func feedbackBanner(_ text: String, isError: Bool) -> some View {
        let isInformational = !isError && (text.hasPrefix("Opened") || text.hasPrefix("Copied"))
        let tone: AppleNoticeBanner.Tone = isError ? .error : (isInformational ? .info : .success)
        return AppleNoticeBanner(text: text, tone: tone)
    }
}
