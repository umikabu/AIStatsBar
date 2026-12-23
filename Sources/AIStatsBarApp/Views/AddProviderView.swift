import AppKit
import SwiftUI
import AIStatsBarCore

struct AddProviderView: View {
    @Bindable var store: UsageStore

    private enum StandaloneFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case active = "Active"
        case detected = "Detected"
        case apiKey = "API Key"
        case oauthCLI = "OAuth / CLI"

        var id: String { rawValue }
    }

    private enum CatalogFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case enabled = "Enabled"
        case apiKey = "API Key"
        case oauthCLI = "OAuth / CLI"
        case cookie = "Cookie"

        var id: String { rawValue }
    }

    private static let featuredProviderSlugs: [String] = [
        "antigravity", "claude", "codex", "zai", "kimi", "moonshot",
        "cursor", "copilot", "gemini", "minimax", "openrouter", "deepseek",
        "windsurf", "perplexity", "grok", "groq", "mistral", "ollama",
        "xai", "vertexai", "bedrock", "vercel", "v0"
    ]

    private let controlWidth: CGFloat = 192

    @State private var selectedTab: ProviderManagerTab

    // Standalone "Providers" tab state
    @State private var standaloneSearchQuery: String = ""
    @State private var standaloneFilter: StandaloneFilter = .all
    @State private var selectedStandaloneDescriptor: BuiltInProviderDescriptor?

    // Optional CodexBar "Import" tab state
    @State private var searchQuery: String = ""
    @State private var catalogFilter: CatalogFilter = .all
    @State private var selectedCatalogSlug: String?
    @State private var selectedSourceMode: String = "auto"
    @State private var catalogAPIKeyInput: String = ""
    @State private var catalogCookieInput: String = ""
    @State private var zaiTeamScopeEnabled = false
    @State private var zaiLabelInput: String = ""
    @State private var zaiOrgIDInput: String = ""
    @State private var zaiWorkspaceIDInput: String = ""
    @State private var busyProviderSlugs: Set<String> = []
    @State private var isSavingCatalogConfig = false

    // Direct API state (standalone Keychain)
    @State private var preset: CustomProviderPreset = .zai
    @State private var customProviderIDOverride: String?
    @State private var displayName: String = CustomProviderPreset.zai.displayName
    @State private var endpointURL: String = CustomProviderPreset.zai.defaultEndpointURL
    @State private var authHeaderName: String = CustomProviderPreset.zai.defaultAuthHeaderName
    @State private var authPrefix: String = CustomProviderPreset.zai.defaultAuthPrefix
    @State private var apiKeyInput: String = ""

    @State private var isTesting = false
    @State private var testedPreview: ProviderQuotaSnapshot?
    @State private var statusError: String?
    @State private var statusInfo: String?

    // Standalone Multi-Account Profiles (CLAUDE_CONFIG_DIR / CODEX_HOME)
    @State private var managedAccountKind: ManagedAccountKind = .claudeConfigDir
    @State private var managedAccountLabel: String = ""
    @State private var managedAccountDirInput: String = ""
    @State private var managedAccountSecretInput: String = ""

    // Custom OAuth 2.0 PKCE state (standalone Keychain)
    @State private var showCustomOAuthForm = false
    @State private var isCustomOAuthHovered = false
    @State private var oauthDisplayName: String = ""
    @State private var oauthClientID: String = ""
    @State private var oauthAuthorizeURL: String = ""
    @State private var oauthTokenURL: String = ""
    @State private var oauthScopes: String = ""
    @State private var oauthUsageURL: String = ""
    @State private var isAuthenticatingOAuth = false
    @Namespace private var standaloneFilterNamespace
    @Namespace private var catalogFilterNamespace
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: UsageStore) {
        self.store = store
        self._selectedTab = State(initialValue: store.initialProviderManagerTab)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GlassSegmentedControl(
                options: ProviderManagerTab.allCases,
                selection: $selectedTab,
                size: .regular,
                equalWidth: false
            ) { $0.rawValue }
            .onChange(of: selectedTab) { _, _ in
                statusError = nil
                statusInfo = nil
            }
            .onChange(of: store.initialProviderManagerTab) { _, newTab in
                selectedTab = newTab
            }

            switch selectedTab {
            case .providers:
                standaloneProvidersSection
            case .apiKey:
                directAPISection
            case .oauthCLI:
                oauthCLISection
            case .codexBarImport:
                codexBarImportSection
            }

            if let statusError {
                feedbackBanner(statusError, isError: true)
            } else if let statusInfo {
                feedbackBanner(statusInfo, isError: false)
            }
        }
        .padding(DS.Spacing.lg)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            applyPreselectedProviderIfNeeded()
            store.refreshLocalProviderDetections()
            store.refreshShellHookStatus()
            if store.importFromCodexBarEnabled,
               store.codexBarExecutablePath != nil,
               store.codexBarProviders.isEmpty {
                await store.loadCodexBarProviders()
            }
        }
        .onChange(of: store.preselectedAddAccountProviderID) { _, _ in
            applyPreselectedProviderIfNeeded()
        }
    }

    // MARK: - Tab 1: Standalone Providers

    private var standaloneProvidersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let descriptor = selectedStandaloneDescriptor {
                standaloneDetailSection(for: descriptor)
            } else {
                standaloneCatalogBrowser
            }
        }
    }

    private var standaloneCatalogBrowser: some View {
        let filtered = filteredStandaloneProviders
        let activeCount = standaloneProvidersWithStatus.filter(\.isActive).count

        return VStack(alignment: .leading, spacing: 9) {
            AppleSearchField(
                prompt: "Search providers (Antigravity, Claude, Z.AI, Kimi...)",
                text: $standaloneSearchQuery
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(StandaloneFilter.allCases) { filter in
                        GlassFilterPill(
                            title: filter.rawValue,
                            isSelected: standaloneFilter == filter,
                            namespace: standaloneFilterNamespace,
                            lensID: "standaloneFilterLens"
                        ) {
                            standaloneFilter = filter
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.never)

            Group {
                if filtered.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                        Text("No providers match current search/filter.")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(filtered) { item in
                                standaloneProviderRow(item)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .appleSoftScrollEdges()
                }
            }
            .frame(height: 255)

            HStack {
                Text("\(filtered.count) shown · \(activeCount) active")
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()

                Button {
                    store.refreshLocalProviderDetections()
                    statusInfo = "Rescanned local CLI tools and session directories."
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                }
                .appleGlassButtonStyle(prominent: false)
                .help("Rescan local CLIs & session logs")
            }
        }
    }

    private struct StandaloneProviderItem: Identifiable {
        let descriptor: BuiltInProviderDescriptor
        let detection: BuiltInProviderDetection
        let isEnabled: Bool
        let isKeychainSaved: Bool
        let isStandaloneLive: Bool
        let isImportedLive: Bool

        var id: String { descriptor.id }
        var isActive: Bool { isEnabled && (isStandaloneLive || isKeychainSaved || isImportedLive) }
        var isDetected: Bool { detection.isDetectedLocally }
    }

    private var standaloneProvidersWithStatus: [StandaloneProviderItem] {
        var items: [StandaloneProviderItem] = BuiltInProviderCatalog.all.map { descriptor in
            let pid = descriptor.providerID
            let detection = store.localProviderDetections[pid] ?? BuiltInProviderDetection()
            let matchingSnapshot = store.snapshots.first(where: { $0.providerID == pid && !$0.status.isError })
            let hasManagedProfile = store.managedAccountProfiles.contains(where: { $0.providerID == pid })
            let isKeychainSaved = store.customProviders.contains(where: { $0.providerID == pid }) || hasManagedProfile
            let isStandaloneLive = matchingSnapshot.map {
                $0.source == "agy-cli" || $0.source.hasPrefix("custom") || $0.source.hasPrefix("oauth")
            } ?? false
            let isImportedLive = matchingSnapshot != nil && !isStandaloneLive && !isKeychainSaved

            return StandaloneProviderItem(
                descriptor: descriptor,
                detection: detection,
                isEnabled: store.isProviderEnabled(pid),
                isKeychainSaved: isKeychainSaved,
                isStandaloneLive: isStandaloneLive,
                isImportedLive: isImportedLive
            )
        }

        // Also surface any user-defined custom providers that don't match a built-in descriptor ID.
        let builtInIDs = Set(BuiltInProviderCatalog.all.map(\.providerID))
        for custom in store.customProviders where !builtInIDs.contains(custom.providerID) {
            let pid = custom.providerID
            let descriptor = BuiltInProviderDescriptor(
                id: "custom-\(custom.id.uuidString)",
                providerID: pid,
                displayName: custom.displayName,
                summary: custom.endpointURL,
                capabilities: [custom.authMethod == .oauthPKCE ? .oauth : .apiKey],
                directAPIPreset: custom.preset
            )
            items.append(
                StandaloneProviderItem(
                    descriptor: descriptor,
                    detection: BuiltInProviderDetection(),
                    isEnabled: store.isProviderEnabled(pid),
                    isKeychainSaved: true,
                    isStandaloneLive: true,
                    isImportedLive: false
                )
            )
        }

        return items
    }

    private var filteredStandaloneProviders: [StandaloneProviderItem] {
        let query = standaloneSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = standaloneProvidersWithStatus.filter { item in
            switch standaloneFilter {
            case .all:
                break
            case .active:
                guard item.isActive else { return false }
            case .detected:
                guard item.isDetected else { return false }
            case .apiKey:
                guard item.descriptor.capabilities.contains(.apiKey) else { return false }
            case .oauthCLI:
                guard item.descriptor.capabilities.contains(.oauth) || item.descriptor.capabilities.contains(.cli) else {
                    return false
                }
            }

            guard !query.isEmpty else { return true }
            return item.descriptor.displayName.lowercased().contains(query) ||
                item.descriptor.providerID.rawValue.lowercased().contains(query)
        }

        return filtered.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive {
                return lhs.isActive && !rhs.isActive
            }
            if lhs.isDetected != rhs.isDetected {
                return lhs.isDetected && !rhs.isDetected
            }
            return false
        }
    }

    private func standaloneProviderRow(_ item: StandaloneProviderItem) -> some View {
        let pid = item.descriptor.providerID
        return StandaloneProviderRowView(
            descriptor: item.descriptor,
            isActive: item.isActive,
            isDetected: item.isDetected,
            isKeychainSaved: item.isKeychainSaved,
            isImportedLive: item.isImportedLive,
            isEnabled: Binding(
                get: { store.isProviderEnabled(pid) },
                set: { enabled in
                    store.setProviderEnabled(pid, enabled: enabled)
                }
            )
        ) {
            withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                openStandaloneSetup(for: item.descriptor)
            }
        }
    }

    private func standaloneDetailSection(for descriptor: BuiltInProviderDescriptor) -> some View {
        let pid = descriptor.providerID
        let detection = store.localProviderDetections[pid] ?? BuiltInProviderDetection()

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                AppleQuietPillButton(title: "Providers", systemName: "chevron.left") {
                    withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                        selectedStandaloneDescriptor = nil
                        statusError = nil
                        statusInfo = nil
                    }
                }
                Spacer()
            }

            cardContainer {
                HStack(spacing: 10) {
                    ProviderIconWell(
                        providerID: pid,
                        iconSize: 20,
                        containerSize: 32,
                        cornerRadius: DS.Radius.control
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(descriptor.displayName)
                            .font(DS.Typography.cardTitle)
                        Text(descriptor.summary)
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer()

                    Toggle(
                        "Enable \(descriptor.displayName)",
                        isOn: Binding(
                            get: { store.isProviderEnabled(pid) },
                            set: { enabled in
                                store.setProviderEnabled(pid, enabled: enabled)
                            }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }

            if descriptor.cliBinaryName != nil || descriptor.localDataRelativePath != nil {
                cardContainer {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Local Environment")
                            .font(DS.Typography.sectionLabel)

                        if let binary = descriptor.cliBinaryName {
                            HStack {
                                Text("CLI (`\(binary)`)")
                                    .font(DS.Typography.caption)
                                Spacer()
                                Text(detection.isCLIInstalled ? "Installed" : "Not Installed")
                                    .font(DS.Typography.captionMedium)
                                    .foregroundStyle(
                                        DS.Colors.severityText(
                                            detection.isCLIInstalled ? .healthy : .warning,
                                            for: colorScheme
                                        )
                                    )
                            }
                        }

                        if let relPath = descriptor.localDataRelativePath {
                            HStack {
                                Text("Local data (`~/\(relPath)`)")
                                    .font(DS.Typography.caption)
                                Spacer()
                                Text(detection.hasLocalData ? "Detected" : "Not Found")
                                    .font(DS.Typography.captionMedium)
                                    .foregroundStyle(
                                        detection.hasLocalData
                                            ? DS.Colors.severityText(.healthy, for: colorScheme)
                                            : Color.secondary
                                    )
                            }
                        }
                    }
                }
            }

            if let loginCommand = descriptor.cliLoginCommand {
                let needsDocsInstall = !detection.isCLIInstalled && descriptor.cliInstallDocsURL != nil

                cardContainer {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Native CLI / OAuth Sign-In")
                            .font(DS.Typography.sectionLabel)

                        HStack(spacing: 8) {
                            Text(needsDocsInstall ? "Install official `\(descriptor.cliBinaryName ?? loginCommand)` CLI to sign in" : loginCommand)
                                .font(needsDocsInstall ? DS.Typography.caption : DS.Typography.mono(10.5, weight: .regular))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            if needsDocsInstall, let docsURL = descriptor.cliInstallDocsURL {
                                Button("Get \(descriptor.displayName) CLI") {
                                    NSWorkspace.shared.open(docsURL)
                                }
                                .appleGlassButtonStyle(prominent: true)
                            } else {
                                Button("Terminal Sign-In") {
                                    triggerTerminalLogin(command: loginCommand)
                                }
                                .appleGlassButtonStyle(prominent: true)
                            }
                        }
                    }
                }
            }

            connectedAccountsCard(for: descriptor)

            cardContainer {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Direct Keychain Connection")
                        .font(DS.Typography.sectionLabel)
                    Text("Connect via Keychain-stored API key or RFC 8252 Browser OAuth 2.0 PKCE without relying on CodexBar.")
                        .font(DS.Typography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button("Configure API Key") {
                            selectedStandaloneDescriptor = nil
                            prefillDirectAPIFromDescriptor(descriptor)
                        }
                        .appleGlassButtonStyle(prominent: false)

                        Button("Browser OAuth 2.0 PKCE") {
                            selectedStandaloneDescriptor = nil
                            oauthDisplayName = descriptor.displayName
                            showCustomOAuthForm = true
                            selectedTab = .oauthCLI
                        }
                        .appleGlassButtonStyle(prominent: false)

                        Spacer()
                    }
                }
            }
        }
    }

    private func openStandaloneSetup(for descriptor: BuiltInProviderDescriptor) {
        statusError = nil
        statusInfo = nil

        if let directPreset = descriptor.directAPIPreset {
            applyAPIPreset(directPreset, customID: nil, customName: nil)
            selectedTab = .apiKey
            return
        }

        if descriptor.cliBinaryName != nil || descriptor.capabilities.contains(.oauth) {
            selectedStandaloneDescriptor = descriptor
            return
        }

        prefillDirectAPIFromDescriptor(descriptor)
    }

    private func prefillDirectAPIFromDescriptor(_ descriptor: BuiltInProviderDescriptor) {
        applyAPIPreset(
            descriptor.directAPIPreset ?? .custom,
            customID: descriptor.directAPIPreset == nil ? descriptor.providerID.rawValue : nil,
            customName: descriptor.directAPIPreset == nil ? descriptor.displayName : nil
        )
        selectedTab = .apiKey
    }

    private func applyAPIPreset(
        _ targetPreset: CustomProviderPreset,
        customID: String?,
        customName: String?
    ) {
        preset = targetPreset
        customProviderIDOverride = customID
        displayName = customName ?? targetPreset.displayName
        endpointURL = targetPreset.defaultEndpointURL
        authHeaderName = targetPreset.defaultAuthHeaderName
        authPrefix = targetPreset.defaultAuthPrefix
        testedPreview = nil
        statusError = nil
        statusInfo = nil
    }

    // MARK: - Tab 2: Direct API (Keychain)

    private var directAPISection: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardContainer {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("Provider")
                            .font(DS.Typography.body)
                        Spacer()
                        UniformMenuPicker(
                            selection: $preset,
                            options: CustomProviderPreset.allCases,
                            width: controlWidth,
                            optionValue: { $0 },
                            optionTitle: \.displayName
                        )
                        .onChange(of: preset) { _, newValue in
                            customProviderIDOverride = nil
                            displayName = newValue.displayName
                            endpointURL = newValue.defaultEndpointURL
                            authHeaderName = newValue.defaultAuthHeaderName
                            authPrefix = newValue.defaultAuthPrefix
                            testedPreview = nil
                            statusError = nil
                            statusInfo = nil
                        }
                    }

                    Text(preset.helpSummary)
                        .font(DS.Typography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Tip: You can save multiple keys for the same provider (e.g. Personal & Work) — they appear as switchable pills inside one card.")
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    AppleDivider()

                    labeledTextField("Display Name", text: $displayName, prompt: "e.g. Z.AI")
                    labeledTextField("Endpoint URL", text: $endpointURL, prompt: "https://...")

                    if preset == .custom {
                        labeledTextField("Auth Header", text: $authHeaderName, prompt: "Authorization")
                        labeledTextField("Auth Prefix", text: $authPrefix, prompt: "Bearer ")
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("API Key")
                                .font(DS.Typography.captionMedium)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Label("Stored in macOS Keychain", systemImage: "lock.shield")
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
                }
            }

            if let preview = testedPreview {
                cardContainer {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            ProviderIconView(providerID: preview.providerID, size: 15)
                            Text("Verified: \(preview.displayName)")
                                .font(DS.Typography.sectionLabel)
                            if let plan = preview.planName {
                                Text(plan)
                                    .font(DS.Typography.micro)
                                    .foregroundStyle(DS.Colors.severityText(.healthy, for: colorScheme))
                            }
                        }
                        ForEach(preview.details.prefix(3)) { row in
                            HStack {
                                Text(row.label)
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(row.value)
                                    .font(DS.Typography.captionMedium)
                            }
                        }
                    }
                }
            }

            HStack {
                Spacer()

                Button("Test") {
                    Task { await runConnectionTest(saveOnSuccess: false) }
                }
                .appleGlassButtonStyle(prominent: false)
                .disabled(isTesting || apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button {
                    Task { await runConnectionTest(saveOnSuccess: true) }
                } label: {
                    HStack(spacing: 5) {
                        if isTesting {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                                .colorScheme(.dark)
                        }
                        Text(isTesting ? "Testing…" : "Test & Add")
                    }
                }
                .appleGlassButtonStyle(prominent: true)
                .disabled(isTesting || apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - Tab 3: Standalone OAuth / CLI

    private var oauthCLISection: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardContainer {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Native CLI & OAuth Sign-In")
                        .font(DS.Typography.sectionLabel)

                    VStack(alignment: .leading, spacing: 8) {
                        quickOAuthRow(
                            providerID: .antigravity,
                            title: "Antigravity (agy CLI)",
                            subtitle: store.antigravityExecutablePath != nil ? "CLI installed" : "Install official agy CLI",
                            buttonTitle: store.antigravityExecutablePath != nil ? "Sign In" : "Get CLI"
                        ) {
                            if store.antigravityExecutablePath != nil {
                                triggerTerminalLogin(command: "agy")
                            } else if let docsURL = BuiltInProviderCatalog.descriptor(for: .antigravity)?.cliInstallDocsURL {
                                NSWorkspace.shared.open(docsURL)
                            }
                        }

                        AppleDivider()

                        quickOAuthRow(
                            providerID: .claude,
                            title: "Claude (claude CLI)",
                            subtitle: store.isClaudeCLIInstalled ? "CLI installed" : "Requires Claude Code CLI",
                            buttonTitle: "Terminal Login"
                        ) {
                            triggerTerminalLogin(command: "claude")
                        }

                        AppleDivider()

                        quickOAuthRow(
                            providerID: .codex,
                            title: "Codex (codex CLI)",
                            subtitle: store.isCodexCLIInstalled ? "CLI installed" : "Requires Codex CLI",
                            buttonTitle: "Sign In"
                        ) {
                            triggerTerminalLogin(command: "codex login")
                        }

                        AppleDivider()

                        quickOAuthRow(
                            providerID: .gemini,
                            title: "Gemini CLI",
                            subtitle: store.isGeminiCLIInstalled ? "CLI installed" : "Uses Google OAuth session",
                            buttonTitle: "Terminal Login"
                        ) {
                            triggerTerminalLogin(command: "gemini")
                        }

                        AppleDivider()

                        quickOAuthRow(
                            providerID: .vertexai,
                            title: "Vertex AI (gcloud OAuth)",
                            subtitle: "Google Cloud Application Default Credentials",
                            buttonTitle: "Sign In"
                        ) {
                            triggerTerminalLogin(command: "gcloud auth application-default login")
                        }
                    }
                }
            }

            multiAccountProfilesSection

            if store.importFromCodexBarEnabled,
               !store.codexBarTokenAccountsByProvider.isEmpty {
                codexBarTokenAccountsCard
            }

            cardContainer {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        ProviderIconView(providerID: .zai, size: 14)
                        ProviderIconView(providerID: .kimi, size: 14)
                        Text("API-Key Providers (Z.AI & Kimi / Moonshot)")
                            .font(DS.Typography.sectionLabel)
                    }

                    Text("Z.AI / GLM and Kimi / Moonshot authenticate directly via Keychain-stored API keys.")
                        .font(DS.Typography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button("Setup Z.AI") {
                            applyAPIPreset(.zai, customID: nil, customName: nil)
                            selectedTab = .apiKey
                        }
                        .appleGlassButtonStyle(prominent: false)

                        Button("Setup Kimi") {
                            applyAPIPreset(.moonshot, customID: nil, customName: nil)
                            selectedTab = .apiKey
                        }
                        .appleGlassButtonStyle(prominent: false)

                        Spacer()
                    }
                }
            }

            cardContainer {
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        withAnimation(DS.Motion.resolved(DS.Motion.smooth, reduceMotion: reduceMotion)) {
                            showCustomOAuthForm.toggle()
                        }
                    } label: {
                        HStack {
                            Text("Custom OAuth 2.0 (Browser PKCE)")
                                .font(DS.Typography.sectionLabel)
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(showCustomOAuthForm ? 180 : 0))
                        }
                        .foregroundStyle(isCustomOAuthHovered ? Color.primary : Color.primary.opacity(0.92))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(DS.Motion.resolved(DS.Motion.hover, reduceMotion: reduceMotion)) {
                            isCustomOAuthHovered = hovering
                        }
                    }

                    if showCustomOAuthForm {
                        labeledTextField("Display Name", text: $oauthDisplayName, prompt: "My OAuth Provider")
                        labeledTextField("Client ID", text: $oauthClientID, prompt: "client_id")
                        labeledTextField("Authorize URL", text: $oauthAuthorizeURL, prompt: "https://.../oauth/authorize")
                        labeledTextField("Token URL", text: $oauthTokenURL, prompt: "https://.../oauth/token")
                        labeledTextField("Scopes", text: $oauthScopes, prompt: "read:usage offline_access")
                        labeledTextField("Usage API URL", text: $oauthUsageURL, prompt: "https://.../v1/usage")

                        HStack {
                            Spacer()
                            Button {
                                Task { await runOAuthPKCE() }
                            } label: {
                                HStack(spacing: 5) {
                                    if isAuthenticatingOAuth {
                                        ProgressView()
                                            .controlSize(.small)
                                            .tint(.white)
                                            .colorScheme(.dark)
                                    }
                                    Text(isAuthenticatingOAuth ? "Signing in…" : "Sign in with Browser")
                                }
                            }
                            .appleGlassButtonStyle(prominent: true)
                            .disabled(isAuthenticatingOAuth || oauthClientID.isEmpty || oauthAuthorizeURL.isEmpty || oauthTokenURL.isEmpty || oauthUsageURL.isEmpty)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 4: Optional CodexBar Import

    private var codexBarImportSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardContainer {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Import from CodexBar")
                            .font(DS.Typography.bodyMedium)
                        Spacer()
                        Toggle("Import from CodexBar", isOn: $store.importFromCodexBarEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .disabled(store.codexBarExecutablePath == nil)
                    }

                    Text("Optional: AIStatsBar runs standalone with `agy`, local session logs, and Keychain API/OAuth providers. Enable CodexBar import to also sync 115+ web/CLI quotas and 30d cost logs.")
                        .font(DS.Typography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if store.codexBarExecutablePath == nil {
                cardContainer {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("CodexBar CLI not detected")
                            .font(DS.Typography.bodyMedium)
                        Text("CodexBar is completely optional. You can install it (`brew install steipete/tap/codexbar`) to import its 115+ catalog, or manage everything directly in AIStatsBar.")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Back to Providers") {
                            selectedTab = .providers
                        }
                        .appleGlassButtonStyle(prominent: true)
                    }
                }
            } else if !store.importFromCodexBarEnabled {
                cardContainer {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("CodexBar import is turned off")
                            .font(DS.Typography.bodyMedium)
                        Text("AIStatsBar is currently operating in standalone mode. Enable import above if you want to pull quotas and cost history from CodexBar.")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button("Enable Import") {
                                store.importFromCodexBarEnabled = true
                            }
                            .appleGlassButtonStyle(prominent: true)

                            Button("Back to Providers") {
                                selectedTab = .providers
                            }
                            .appleGlassButtonStyle(prominent: false)
                        }
                    }
                }
            } else if let selectedSlug = selectedCatalogSlug,
                      let entry = store.codexBarProviders.first(where: { $0.id == selectedSlug }) {
                providerDetailSection(for: entry)
            } else {
                catalogBrowserSection
            }
        }
    }

    private var catalogBrowserSection: some View {
        let filtered = filteredCatalogProviders
        let enabledCount = store.codexBarProviders.filter(\.enabled).count

        return VStack(alignment: .leading, spacing: 9) {
            AppleSearchField(
                prompt: "Search \(max(store.codexBarProviders.count, 115)) CodexBar providers...",
                text: $searchQuery
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(CatalogFilter.allCases) { filter in
                        GlassFilterPill(
                            title: filter.rawValue,
                            isSelected: catalogFilter == filter,
                            namespace: catalogFilterNamespace,
                            lensID: "catalogFilterLens"
                        ) {
                            catalogFilter = filter
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.never)

            if let catalogError = store.codexBarCatalogError {
                feedbackBanner(catalogError, isError: true)
            }

            Group {
                if store.isLoadingCodexBarProviders && store.codexBarProviders.isEmpty {
                    VStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Loading CodexBar import catalog…")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if filtered.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                        Text("No providers match current search/filter.")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(filtered) { entry in
                                catalogProviderRow(entry)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .appleSoftScrollEdges()
                }
            }
            .frame(height: 210)

            HStack {
                Text("\(filtered.count) shown · \(enabledCount) enabled")
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()

                if store.isCodexBarAppInstalled {
                    Button("Open CodexBar") {
                        if !store.openCodexBarApp() {
                            statusError = "Could not open CodexBar.app."
                        }
                    }
                    .appleGlassButtonStyle(prominent: false)
                }

                Button {
                    Task { await store.loadCodexBarProviders() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                }
                .appleGlassButtonStyle(prominent: false)
                .disabled(store.isLoadingCodexBarProviders)
                .help("Reload CodexBar import catalog")
            }
        }
    }

    private func catalogProviderRow(_ entry: CodexBarProviderEntry) -> some View {
        let isBusy = busyProviderSlugs.contains(entry.id)
        return CatalogProviderRowView(
            entry: entry,
            isBusy: isBusy,
            isEnabled: Binding(
                get: { entry.enabled },
                set: { newValue in
                    Task { await handleCatalogToggle(entry: entry, enabled: newValue) }
                }
            )
        ) {
            withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                openCatalogProvider(entry)
            }
        }
    }

    private func providerDetailSection(for entry: CodexBarProviderEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                AppleQuietPillButton(title: "Import Catalog", systemName: "chevron.left") {
                    withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                        selectedCatalogSlug = nil
                        catalogAPIKeyInput = ""
                        catalogCookieInput = ""
                        statusError = nil
                        statusInfo = nil
                    }
                }

                Spacer()

                if isSavingCatalogConfig || busyProviderSlugs.contains(entry.id) {
                    ProgressView().controlSize(.small)
                }
            }

            cardContainer {
                HStack(spacing: 10) {
                    ProviderIconWell(
                        providerID: entry.providerID,
                        iconSize: 20,
                        containerSize: 32,
                        cornerRadius: DS.Radius.control
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(entry.displayName)
                                .font(DS.Typography.cardTitle)
                            capabilityPill(entry.id)
                        }
                        if let title = entry.authentication.tokenAccountsTitle, !title.isEmpty {
                            Text(title)
                                .font(DS.Typography.micro)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()

                    Toggle(
                        "Enable \(entry.displayName)",
                        isOn: Binding(
                            get: { entry.enabled },
                            set: { newValue in
                                Task { await handleCatalogToggle(entry: entry, enabled: newValue) }
                            }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }

            if entry.authentication.sourceModes.count > 1 || !entry.authentication.environmentVariables.isEmpty {
                cardContainer {
                    VStack(alignment: .leading, spacing: 8) {
                        if entry.authentication.sourceModes.count > 1 {
                            HStack {
                                Text("Source mode")
                                    .font(DS.Typography.body)
                                Spacer()
                                UniformMenuPicker(
                                    selection: Binding(
                                        get: { selectedSourceMode },
                                        set: { newValue in
                                            selectedSourceMode = newValue
                                            Task { await handleSourceChange(entry: entry, source: newValue) }
                                        }
                                    ),
                                    options: entry.authentication.sourceModes.map {
                                        PickerOption(value: $0, title: $0.uppercased())
                                    },
                                    width: controlWidth
                                )
                            }
                        }

                        if !entry.authentication.environmentVariables.isEmpty {
                            HStack(alignment: .top) {
                                Text("Env vars")
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(entry.authentication.environmentVariables.joined(separator: ", "))
                                    .font(DS.Typography.mono(10.5, weight: .regular))
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.trailing)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }

            if entry.authentication.supportsConfigAPIKey {
                cardContainer {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("API Key")
                                .font(DS.Typography.sectionLabel)
                            Spacer()
                            Label("Stored in CodexBar", systemImage: "lock.shield")
                                .font(DS.Typography.micro)
                                .foregroundStyle(.secondary)
                        }

                        SecureField("Paste API key for \(entry.displayName)", text: $catalogAPIKeyInput)
                            .font(DS.Typography.mono(11.5, weight: .regular))
                            .appleTextFieldStyle()

                        if entry.id == "zai" {
                            AppleDivider()
                            HStack {
                                Text("Team usage scope (BigModel org/project)")
                                    .font(DS.Typography.caption)
                                Spacer()
                                Toggle("Team usage scope", isOn: $zaiTeamScopeEnabled)
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                            }

                            if zaiTeamScopeEnabled {
                                labeledTextField("Label (optional)", text: $zaiLabelInput, prompt: "Team")
                                labeledTextField("Organization ID", text: $zaiOrgIDInput, prompt: "org_...")
                                labeledTextField("Project / Workspace ID", text: $zaiWorkspaceIDInput, prompt: "proj_...")
                            }
                        }

                        HStack {
                            Button("Clear Key") {
                                Task { await clearCatalogCredential(entry: entry, apiKey: true, cookie: false) }
                            }
                            .appleGlassButtonStyle(prominent: false, tint: .red)
                            .disabled(isSavingCatalogConfig)

                            Spacer()

                            Button("Save API Key") {
                                Task { await saveCatalogAPIKey(entry: entry) }
                            }
                            .appleGlassButtonStyle(prominent: true)
                            .disabled(
                                isSavingCatalogConfig ||
                                catalogAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            )
                        }
                    }
                }
            }

            if entry.authentication.supportsConfigCookieHeader {
                cardContainer {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Web Cookie Header")
                                .font(DS.Typography.sectionLabel)
                            Spacer()
                            Label("Manual Session", systemImage: "globe")
                                .font(DS.Typography.micro)
                                .foregroundStyle(.secondary)
                        }

                        if let hint = entry.authentication.tokenAccountsHint, !hint.isEmpty {
                            Text(hint)
                                .font(DS.Typography.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        SecureField("Cookie: session=...", text: $catalogCookieInput)
                            .font(DS.Typography.mono(11.5, weight: .regular))
                            .appleTextFieldStyle()

                        HStack {
                            Button("Clear Cookie") {
                                Task { await clearCatalogCredential(entry: entry, apiKey: false, cookie: true) }
                            }
                            .appleGlassButtonStyle(prominent: false, tint: .red)
                            .disabled(isSavingCatalogConfig)

                            Spacer()

                            Button("Save Cookie") {
                                Task { await saveCatalogCookie(entry: entry) }
                            }
                            .appleGlassButtonStyle(prominent: true)
                            .disabled(
                                isSavingCatalogConfig ||
                                catalogCookieInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            )
                        }
                    }
                }
            }

            if entry.supportsOAuth || entry.supportsCLI || entry.suggestedLoginCommand != nil {
                cardContainer {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("CodexBar OAuth / CLI Sign-In")
                            .font(DS.Typography.sectionLabel)

                        if let cmd = entry.suggestedLoginCommand {
                            HStack(spacing: 8) {
                                Text(cmd)
                                    .font(DS.Typography.mono(10.5, weight: .regular))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Button("Terminal Sign-In") {
                                    triggerTerminalLogin(command: cmd)
                                }
                                .appleGlassButtonStyle(prominent: true)
                            }
                        } else {
                            Text(
                                entry.setupRoutes.compactMap(\.hint).first ??
                                "Uses official local CLI or browser OAuth session detected by CodexBar."
                            )
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private var filteredCatalogProviders: [CodexBarProviderEntry] {
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = store.codexBarProviders.filter { entry in
            switch catalogFilter {
            case .all:
                break
            case .enabled:
                guard entry.enabled else { return false }
            case .apiKey:
                guard entry.authentication.supportsConfigAPIKey else { return false }
            case .oauthCLI:
                guard entry.supportsOAuth || entry.supportsCLI else { return false }
            case .cookie:
                guard entry.authentication.supportsConfigCookieHeader else { return false }
            }

            guard !trimmedQuery.isEmpty else { return true }
            return entry.displayName.lowercased().contains(trimmedQuery) ||
                entry.id.lowercased().contains(trimmedQuery)
        }

        let priorityIndex: [String: Int] = Dictionary(
            uniqueKeysWithValues: Self.featuredProviderSlugs.enumerated().map { ($1, $0) }
        )

        return filtered.sorted { lhs, rhs in
            if lhs.enabled != rhs.enabled {
                return lhs.enabled && !rhs.enabled
            }
            let lhsRank = priorityIndex[lhs.id] ?? Int.max
            let rhsRank = priorityIndex[rhs.id] ?? Int.max
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    // MARK: - Helpers & Actions

    private func openCatalogProvider(_ entry: CodexBarProviderEntry) {
        statusError = nil
        statusInfo = nil
        selectedCatalogSlug = entry.id
        selectedSourceMode = entry.authentication.sourceModes.contains("auto")
            ? "auto"
            : (entry.authentication.sourceModes.first ?? "auto")
        catalogAPIKeyInput = ""
        catalogCookieInput = ""
        zaiTeamScopeEnabled = false
        zaiLabelInput = ""
        zaiOrgIDInput = ""
        zaiWorkspaceIDInput = ""
    }

    private func handleCatalogToggle(entry: CodexBarProviderEntry, enabled: Bool) async {
        busyProviderSlugs.insert(entry.id)
        statusError = nil
        statusInfo = nil
        defer { busyProviderSlugs.remove(entry.id) }

        do {
            try await store.toggleCodexBarProvider(slug: entry.id, enabled: enabled)
            statusInfo = "\(entry.displayName) \(enabled ? "enabled" : "disabled")."
        } catch {
            statusError = error.localizedDescription
        }
    }

    private func handleSourceChange(entry: CodexBarProviderEntry, source: String) async {
        isSavingCatalogConfig = true
        statusError = nil
        statusInfo = nil
        defer { isSavingCatalogConfig = false }

        do {
            try await store.setCodexBarProviderSource(slug: entry.id, source: source)
            statusInfo = "\(entry.displayName) source set to \(source.uppercased())."
        } catch {
            statusError = error.localizedDescription
        }
    }

    private func saveCatalogAPIKey(entry: CodexBarProviderEntry) async {
        isSavingCatalogConfig = true
        statusError = nil
        statusInfo = nil
        defer { isSavingCatalogConfig = false }

        do {
            let isTeam = (entry.id == "zai") && zaiTeamScopeEnabled
            try await store.saveCodexBarAPIKey(
                slug: entry.id,
                apiKey: catalogAPIKeyInput,
                label: isTeam ? zaiLabelInput : nil,
                usageScope: isTeam ? "team" : nil,
                organizationID: isTeam ? zaiOrgIDInput : nil,
                workspaceID: isTeam ? zaiWorkspaceIDInput : nil
            )
            catalogAPIKeyInput = ""
            statusInfo = "\(entry.displayName) API key saved to CodexBar and synced."
        } catch {
            statusError = error.localizedDescription
        }
    }

    private func saveCatalogCookie(entry: CodexBarProviderEntry) async {
        isSavingCatalogConfig = true
        statusError = nil
        statusInfo = nil
        defer { isSavingCatalogConfig = false }

        do {
            try await store.saveCodexBarCookie(slug: entry.id, cookieHeader: catalogCookieInput)
            catalogCookieInput = ""
            statusInfo = "\(entry.displayName) cookie saved to CodexBar and synced."
        } catch {
            statusError = error.localizedDescription
        }
    }

    private func clearCatalogCredential(entry: CodexBarProviderEntry, apiKey: Bool, cookie: Bool) async {
        isSavingCatalogConfig = true
        statusError = nil
        statusInfo = nil
        defer { isSavingCatalogConfig = false }

        do {
            try await store.clearCodexBarCredential(slug: entry.id, apiKey: apiKey, cookie: cookie)
            statusInfo = "Cleared stored credential for \(entry.displayName)."
        } catch {
            statusError = error.localizedDescription
        }
    }

    private func statusBadge(_ text: String, tint: Color) -> some View {
        ProviderStatusBadge(text: text, tint: tint)
    }

    private func capabilityPill(_ text: String) -> some View {
        ProviderCapabilityPill(text: text)
    }

    private func quickOAuthRow(
        providerID: ProviderID,
        title: String,
        subtitle: String,
        buttonTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            ProviderIconWell(
                providerID: providerID,
                iconSize: 16,
                containerSize: 26,
                cornerRadius: DS.Radius.control
            )

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(DS.Typography.sectionLabel)
                    .lineLimit(1)
                Text(subtitle)
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button(buttonTitle, action: action)
                .appleGlassButtonStyle(prominent: false)
        }
    }

    private func triggerTerminalLogin(command: String) {
        statusError = nil
        if store.launchTerminalSignIn(command: command) {
            statusInfo = "Opened Terminal with `\(command)`. Refresh AIStatsBar after signing in."
        } else {
            statusInfo = "Copied `\(command)` to clipboard — paste it into Terminal."
        }
    }

    private func makeCurrentAPIConfig() -> CustomProviderConfig {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return CustomProviderConfig(
            preset: preset,
            providerIDRaw: customProviderIDOverride,
            displayName: name.isEmpty ? preset.displayName : name,
            authMethod: .apiKey,
            endpointURL: endpointURL,
            authHeaderName: authHeaderName,
            authPrefix: authPrefix,
            additionalHeaders: preset.defaultAdditionalHeaders
        )
    }

    private func runConnectionTest(saveOnSuccess: Bool) async {
        isTesting = true
        statusError = nil
        statusInfo = nil
        defer { isTesting = false }

        let config = makeCurrentAPIConfig()
        let trimmedSecret = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            let preview = try await store.testCustomProvider(config: config, secret: trimmedSecret)
            testedPreview = preview
            if saveOnSuccess {
                try store.saveCustomProvider(config: config, secret: trimmedSecret)
                apiKeyInput = ""
            } else {
                statusInfo = "Connection verified."
            }
        } catch {
            testedPreview = nil
            statusError = error.localizedDescription
        }
    }

    private func runOAuthPKCE() async {
        isAuthenticatingOAuth = true
        statusError = nil
        statusInfo = nil
        defer { isAuthenticatingOAuth = false }

        let name = oauthDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = CustomProviderConfig(
            preset: .custom,
            providerIDRaw: name.isEmpty ? "oauth" : name.replacingOccurrences(of: " ", with: "-"),
            displayName: name.isEmpty ? "OAuth Provider" : name,
            authMethod: .oauthPKCE,
            endpointURL: oauthUsageURL,
            authHeaderName: "Authorization",
            authPrefix: "Bearer ",
            oauthClientID: oauthClientID,
            oauthAuthorizeURL: oauthAuthorizeURL,
            oauthTokenURL: oauthTokenURL,
            oauthScopes: oauthScopes
        )

        do {
            try await store.startOAuthPKCEFlow(config: config)
        } catch {
            statusError = error.localizedDescription
        }
    }

    // MARK: - Multi-Account Profiles & Connected Accounts

    @ViewBuilder
    private func connectedAccountsCard(for descriptor: BuiltInProviderDescriptor) -> some View {
        let pid = descriptor.providerID
        let liveAccounts = store.snapshots.filter { $0.providerID == pid }
        let savedProfiles = store.managedAccountProfiles.filter { $0.providerID == pid }
        let savedCustom = store.customProviders.filter { $0.providerID == pid }
        let codexBarAccounts = store.codexBarTokenAccountsByProvider[pid] ?? []

        if !liveAccounts.isEmpty || !savedProfiles.isEmpty || !savedCustom.isEmpty || !codexBarAccounts.isEmpty || pid == .claude || pid == .codex || pid == .antigravity {
            cardContainer {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("Connected Accounts")
                            .font(DS.Typography.sectionLabel)
                        Spacer()
                        Text("\(max(liveAccounts.count, savedProfiles.count + savedCustom.count + codexBarAccounts.count))")
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }

                    if !liveAccounts.isEmpty {
                        ForEach(liveAccounts) { account in
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(
                                        DS.Colors.severityText(
                                            account.status.isError ? .critical : .healthy,
                                            for: colorScheme
                                        )
                                    )
                                    .frame(width: 6, height: 6)
                                Text(account.compactAccountLabel)
                                    .font(DS.Typography.captionMedium)
                                    .lineLimit(1)
                                if let email = account.accountEmail,
                                   !email.isEmpty,
                                   email != account.compactAccountLabel {
                                    Text(email)
                                        .font(DS.Typography.micro)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                capabilityPill(account.source)
                            }
                        }
                    } else if !codexBarAccounts.isEmpty {
                        ForEach(codexBarAccounts) { account in
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(
                                        account.isActive
                                            ? DS.Colors.severityText(.healthy, for: colorScheme)
                                            : Color.secondary
                                    )
                                    .frame(width: 6, height: 6)
                                Text(account.label)
                                    .font(DS.Typography.captionMedium)
                                    .lineLimit(1)
                                Spacer()
                                if account.isActive {
                                    statusBadge("Active", tint: DS.Colors.severityText(.healthy, for: colorScheme))
                                }
                            }
                        }
                    } else {
                        Text("No additional accounts added yet.")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 8) {
                        if pid == .claude || pid == .codex {
                            Button("Add \(descriptor.displayName) Profile…") {
                                managedAccountKind = (pid == .codex) ? .codexHome : .claudeConfigDir
                                selectedStandaloneDescriptor = nil
                                selectedTab = .oauthCLI
                            }
                            .appleGlassButtonStyle(prominent: true)
                        } else if pid == .antigravity && store.isCodexBarAppInstalled {
                            Button("Manage Accounts in CodexBar") {
                                if !store.openCodexBarApp() {
                                    statusError = "Could not open CodexBar.app."
                                }
                            }
                            .appleGlassButtonStyle(prominent: false)
                        }
                        Spacer()
                    }
                }
            }
        }
    }

    private var multiAccountProfilesSection: some View {
        cardContainer {
            VStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Multi-Account Profiles & Easy Switch")
                        .font(DS.Typography.sectionLabel)
                    Text("Run a 2nd Claude or Codex account with an isolated config folder.")
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    Text("Provider")
                        .font(DS.Typography.body)
                    Spacer()
                    UniformMenuPicker(
                        selection: $managedAccountKind,
                        options: ManagedAccountKind.allCases,
                        width: controlWidth,
                        optionValue: { $0 },
                        optionTitle: {
                            switch $0 {
                            case .claudeConfigDir:
                                return "Claude (Isolated CLI)"
                            case .codexHome:
                                return "Codex (Isolated CLI)"
                            }
                        }
                    )
                }

                labeledTextField(
                    "Account Label",
                    text: $managedAccountLabel,
                    prompt: "e.g. Work or Personal 2"
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text("Profile Folder (optional)")
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        TextField("Auto-managed isolated folder", text: $managedAccountDirInput)
                            .font(DS.Typography.mono(11, weight: .regular))
                            .appleTextFieldStyle()
                        Button("Choose…") {
                            chooseManagedProfileDirectory()
                        }
                        .appleGlassButtonStyle(prominent: false)
                    }
                }

                if managedAccountKind == .claudeConfigDir {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("OAuth Token / API Key (optional)")
                                .font(DS.Typography.captionMedium)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Label("Stored in macOS Keychain", systemImage: "lock.shield")
                                .font(DS.Typography.micro)
                                .foregroundStyle(.secondary)
                        }
                        SecureField("Optional token for 5h/Weekly quota bars", text: $managedAccountSecretInput)
                            .font(DS.Typography.mono(11, weight: .regular))
                            .appleTextFieldStyle()
                    }
                }

                HStack(spacing: 8) {
                    Button("Add Profile") {
                        createManagedProfile(launchSignIn: false)
                    }
                    .appleGlassButtonStyle(prominent: false)
                    .disabled(managedAccountLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Spacer()

                    Button("Add & Sign In") {
                        createManagedProfile(launchSignIn: true)
                    }
                    .appleGlassButtonStyle(prominent: true)
                    .disabled(managedAccountLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if !store.managedAccountProfiles.isEmpty {
                    AppleDivider()

                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(Array(store.managedAccountProfiles.enumerated()), id: \.element.id) { index, profile in
                            if index > 0 {
                                AppleDivider()
                            }
                            let isCLIDefault = store.activeCLIDefaultProfileIDByProvider[profile.providerID] == profile.id
                            HStack(spacing: 7) {
                                ProviderIconWell(
                                    providerID: profile.providerID,
                                    iconSize: 14,
                                    containerSize: 24,
                                    cornerRadius: DS.Radius.compact
                                )

                                VStack(alignment: .leading, spacing: 1.5) {
                                    HStack(spacing: 4) {
                                        Text(profile.label)
                                            .font(DS.Typography.captionMedium)
                                            .lineLimit(1)
                                        if isCLIDefault {
                                            statusBadge("CLI Default", tint: DS.Colors.severityText(.healthy, for: colorScheme))
                                        }
                                        if profile.hasKeychainCredential {
                                            statusBadge("Keychain", tint: DS.Colors.tealText(for: colorScheme))
                                        }
                                    }

                                    Text(URL(fileURLWithPath: profile.normalizedDirectoryPath).lastPathComponent)
                                        .font(DS.Typography.mono(9.5, weight: .regular))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }

                                Spacer(minLength: 4)

                                AppleCircleIconButton(
                                    systemName: "terminal",
                                    size: 24,
                                    iconSize: 10.5,
                                    helpText: "Open Terminal as \(profile.label)"
                                ) {
                                    store.launchTerminalSignIn(command: profile.terminalLaunchCommand)
                                }

                                AppleCircleIconButton(
                                    systemName: isCLIDefault ? "checkmark.circle.fill" : "arrow.left.arrow.right.circle",
                                    size: 24,
                                    iconSize: 11,
                                    isActive: isCLIDefault,
                                    helpText: isCLIDefault ? "Reset CLI to System Default" : "Set as Active CLI Default"
                                ) {
                                    toggleManagedCLIDefault(profile, currentlyActive: isCLIDefault)
                                }

                                AppleCircleIconButton(
                                    systemName: "doc.on.doc",
                                    size: 24,
                                    iconSize: 10.5,
                                    helpText: "Copy shell export"
                                ) {
                                    store.copyToClipboard(profile.shellExportCommand)
                                    statusInfo = "Copied `\(profile.kind.environmentVariableName)` export command."
                                }

                                AppleCircleIconButton(
                                    systemName: "trash",
                                    size: 24,
                                    iconSize: 10.5,
                                    isDestructive: true,
                                    helpText: "Remove profile '\(profile.label)'"
                                ) {
                                    store.removeManagedAccountProfile(id: profile.id)
                                    statusInfo = "Removed profile '\(profile.label)'."
                                }
                            }
                            .help(profile.normalizedDirectoryPath)
                        }
                    }
                }

                AppleDivider()

                VStack(alignment: .leading, spacing: 7) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Terminal Auto-Switch (~/.zshrc)")
                                .font(DS.Typography.captionMedium)
                            if store.isShellHookInstalled {
                                statusBadge("Enabled", tint: DS.Colors.severityText(.healthy, for: colorScheme))
                            }
                        }
                        Text("Automatically apply CLI Default when opening new Terminal tabs.")
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: 8) {
                        if store.isShellHookInstalled {
                            Button("Disable") {
                                statusError = nil
                                do {
                                    try store.uninstallShellHook()
                                    statusInfo = "Removed Terminal Auto-Switch from ~/.zshrc."
                                } catch {
                                    statusError = error.localizedDescription
                                }
                            }
                            .appleGlassButtonStyle(prominent: false)
                        } else {
                            Button("Enable Auto-Switch") {
                                statusError = nil
                                do {
                                    try store.installShellHook()
                                    statusInfo = "Enabled Terminal Auto-Switch in ~/.zshrc."
                                } catch {
                                    statusError = error.localizedDescription
                                }
                            }
                            .appleGlassButtonStyle(prominent: false)
                        }

                        Button("Copy") {
                            store.copyToClipboard(store.shellHookSnippet)
                            statusInfo = "Copied shell hook line for ~/.zshrc."
                        }
                        .appleGlassButtonStyle(prominent: false)

                        Spacer()
                    }
                }
            }
        }
    }

    private var codexBarTokenAccountsCard: some View {
        let sortedEntries = store.codexBarTokenAccountsByProvider.keys
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }

        return cardContainer {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("CodexBar Token Accounts")
                        .font(DS.Typography.sectionLabel)
                    Spacer()
                    if store.isCodexBarAppInstalled {
                        Button("Open CodexBar") {
                            if !store.openCodexBarApp() {
                                statusError = "Could not open CodexBar.app."
                            }
                        }
                        .appleGlassButtonStyle(prominent: false)
                    }
                }

                ForEach(sortedEntries, id: \.self) { providerID in
                    if let accounts = store.codexBarTokenAccountsByProvider[providerID] {
                        HStack(spacing: 6) {
                            ProviderIconView(providerID: providerID, size: 13)
                            Text(providerID.displayName)
                                .font(DS.Typography.captionMedium)
                            Spacer()
                            Text(accounts.map(\.label).joined(separator: ", "))
                                .font(DS.Typography.micro)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
            }
        }
    }

    private func applyPreselectedProviderIfNeeded() {
        guard let providerID = store.preselectedAddAccountProviderID else { return }
        store.preselectedAddAccountProviderID = nil

        switch providerID {
        case .claude:
            managedAccountKind = .claudeConfigDir
            selectedTab = .oauthCLI
        case .codex:
            managedAccountKind = .codexHome
            selectedTab = .oauthCLI
        case .antigravity, .gemini, .vertexai:
            if let descriptor = BuiltInProviderCatalog.descriptor(for: providerID) {
                selectedStandaloneDescriptor = descriptor
                selectedTab = .providers
            } else {
                selectedTab = .oauthCLI
            }
        case .zai:
            applyAPIPreset(.zai, customID: nil, customName: nil)
            selectedTab = .apiKey
        case .moonshot:
            applyAPIPreset(.moonshot, customID: nil, customName: nil)
            selectedTab = .apiKey
        default:
            if providerID.rawValue == "openrouter" {
                applyAPIPreset(.openRouter, customID: nil, customName: nil)
                selectedTab = .apiKey
            } else if providerID.rawValue == "deepseek" {
                applyAPIPreset(.deepSeek, customID: nil, customName: nil)
                selectedTab = .apiKey
            } else if providerID.rawValue == "openai" {
                applyAPIPreset(.openAI, customID: nil, customName: nil)
                selectedTab = .apiKey
            } else if providerID.rawValue == "anthropic" {
                applyAPIPreset(.anthropic, customID: nil, customName: nil)
                selectedTab = .apiKey
            }
        }
    }

    private func chooseManagedProfileDirectory() {
        let panel = NSOpenPanel()
        panel.title = "Select Profile Config Directory"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.showsHiddenFiles = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            managedAccountDirInput = url.path
        }
    }

    private func createManagedProfile(launchSignIn: Bool) {
        statusError = nil
        statusInfo = nil
        let trimmedLabel = managedAccountLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedLabel.isEmpty else {
            statusError = "Enter an account label (e.g. Work)."
            return
        }

        do {
            let profile = try store.addManagedAccountProfile(
                kind: managedAccountKind,
                label: trimmedLabel,
                customDirectoryPath: managedAccountDirInput.isEmpty ? nil : managedAccountDirInput,
                credentialSecret: (managedAccountKind == .claudeConfigDir && !managedAccountSecretInput.isEmpty)
                    ? managedAccountSecretInput
                    : nil
            )
            managedAccountLabel = ""
            managedAccountDirInput = ""
            managedAccountSecretInput = ""

            if launchSignIn {
                triggerTerminalLogin(command: profile.terminalLoginCommand)
            } else {
                statusInfo = "Added \(profile.kind.providerID.displayName) profile '\(profile.label)'."
            }
        } catch {
            statusError = error.localizedDescription
        }
    }

    private func toggleManagedCLIDefault(_ profile: ManagedAccountProfile, currentlyActive: Bool) {
        statusError = nil
        statusInfo = nil
        do {
            if currentlyActive {
                try store.setActiveCLIDefaultProfile(nil, for: profile.providerID)
                statusInfo = "Reset \(profile.providerID.displayName) CLI default to system configuration."
            } else {
                try store.setActiveCLIDefaultProfile(profile, for: profile.providerID)
                statusInfo = "Set '\(profile.label)' as active \(profile.providerID.displayName) CLI default."
            }
        } catch {
            statusError = error.localizedDescription
        }
    }

    private func clipboardString() -> String? {
        let value = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value?.isEmpty == false ? value : nil
    }

    private func labeledTextField(_ title: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(DS.Typography.captionMedium)
                .foregroundStyle(.secondary)
            TextField(prompt, text: text)
                .font(DS.Typography.body)
                .appleTextFieldStyle()
        }
    }

    private func cardContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .appleCardSurface(padding: 12)
    }

    private func feedbackBanner(_ text: String, isError: Bool) -> some View {
        let isInformational = !isError && (text.hasPrefix("Rescanned") || text.hasPrefix("Opened") || text.hasPrefix("Copied"))
        let tone: AppleNoticeBanner.Tone = isError ? .error : (isInformational ? .info : .success)
        return AppleNoticeBanner(text: text, tone: tone)
    }
}

private struct ProviderStatusBadge: View {
    let text: String
    let tint: Color

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(text)
            .font(DS.Typography.micro)
            .foregroundStyle(tint)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(
                Capsule()
                    .fill(tint.opacity(colorScheme == .dark ? 0.14 : 0.12))
            )
            .overlay(
                Capsule()
                    .strokeBorder(tint.opacity(0.32), lineWidth: 0.75)
            )
    }
}

private struct ProviderCapabilityPill: View {
    let text: String

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(text)
            .font(DS.Typography.micro)
            .foregroundStyle(.primary.opacity(0.82))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1.5)
            .background(
                Capsule()
                    .fill(DS.Colors.controlFill(for: colorScheme))
            )
            .overlay(
                Capsule()
                    .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.75)
            )
    }
}

private struct StandaloneProviderRowView: View {
    let descriptor: BuiltInProviderDescriptor
    let isActive: Bool
    let isDetected: Bool
    let isKeychainSaved: Bool
    let isImportedLive: Bool
    @Binding var isEnabled: Bool
    let onSelect: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 9) {
            Button(action: onSelect) {
                HStack(spacing: 8) {
                    ProviderIconWell(
                        providerID: descriptor.providerID,
                        iconSize: 16,
                        containerSize: 26,
                        cornerRadius: DS.Radius.control
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(descriptor.displayName)
                                .font(DS.Typography.bodyMedium)
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            if isActive {
                                ProviderStatusBadge(
                                    text: "Active",
                                    tint: DS.Colors.severityText(.healthy, for: colorScheme)
                                )
                            } else if isDetected {
                                ProviderStatusBadge(
                                    text: "Detected",
                                    tint: DS.Colors.serviceStateText(.maintenance, for: colorScheme)
                                )
                            }

                            if isKeychainSaved {
                                ProviderStatusBadge(
                                    text: "Keychain",
                                    tint: DS.Colors.tealText(for: colorScheme)
                                )
                            } else if isImportedLive {
                                ProviderStatusBadge(
                                    text: "Imported",
                                    tint: Color.secondary
                                )
                            }
                        }

                        HStack(spacing: 4) {
                            ForEach(descriptor.capabilities, id: \.self) { cap in
                                ProviderCapabilityPill(text: cap.badgeTitle)
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isHovered ? Color.primary.opacity(0.85) : Color.primary.opacity(0.45))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Toggle("Enable \(descriptor.displayName)", isOn: $isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .appleInsetSurface(isHighlighted: isHovered, cornerRadius: DS.Radius.inset, padding: 9)
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(DS.Motion.hover, reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}

private struct CatalogProviderRowView: View {
    let entry: CodexBarProviderEntry
    let isBusy: Bool
    @Binding var isEnabled: Bool
    let onSelect: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 9) {
            Button(action: onSelect) {
                HStack(spacing: 8) {
                    ProviderIconWell(
                        providerID: entry.providerID,
                        iconSize: 16,
                        containerSize: 26,
                        cornerRadius: DS.Radius.control
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.displayName)
                            .font(DS.Typography.bodyMedium)
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        HStack(spacing: 4) {
                            if entry.authentication.supportsConfigAPIKey {
                                ProviderCapabilityPill(text: "API")
                            }
                            if entry.supportsOAuth {
                                ProviderCapabilityPill(text: "OAuth")
                            }
                            if entry.supportsCLI {
                                ProviderCapabilityPill(text: "CLI")
                            }
                            if entry.authentication.supportsConfigCookieHeader {
                                ProviderCapabilityPill(text: "Cookie")
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isHovered ? Color.primary.opacity(0.85) : Color.primary.opacity(0.45))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 34)
            } else {
                Toggle("Enable \(entry.displayName)", isOn: $isEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
        }
        .appleInsetSurface(isHighlighted: isHovered, cornerRadius: DS.Radius.inset, padding: 9)
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(DS.Motion.hover, reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}
