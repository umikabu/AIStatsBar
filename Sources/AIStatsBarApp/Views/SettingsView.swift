import AppKit
import SwiftUI
import AIStatsBarCore

struct SettingsView: View {
    @Bindable var store: UsageStore

    @State private var shellHookError: String?
    @State private var editingTagItemID: String?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let refreshOptions = [1, 2, 5, 10]
    private let controlWidth: CGFloat = 192

    private struct PlacementSegment<Value: Hashable>: Hashable {
        let title: String
        let value: Value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionCard(title: "General & Menu Bar") {
                VStack(alignment: .leading, spacing: 10) {
                    launchAtLoginRow

                    AppleDivider()

                    HStack {
                        Text("Auto-refresh")
                            .font(DS.Typography.body)
                        Spacer()
                        UniformMenuPicker(
                            selection: $store.refreshIntervalMinutes,
                            options: refreshOptions.map { PickerOption(value: $0, title: "Every \($0)m") },
                            width: controlWidth
                        )
                    }

                    HStack {
                        Text("Refresh when menu opens")
                            .font(DS.Typography.body)
                        Spacer()
                        Toggle("Refresh when menu opens", isOn: $store.refreshOnPopoverOpen)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }

                    HStack {
                        Text("Menu bar source")
                            .font(DS.Typography.body)
                        Spacer()
                        UniformMenuPicker(
                            selection: $store.menuBarSourceMode,
                            options: MenuBarSourceMode.allCases,
                            width: controlWidth,
                            optionValue: { $0 },
                            optionTitle: \.title
                        )
                    }

                    if store.menuBarSourceMode == .lastClicked {
                        HStack {
                            Text("Active selection")
                                .font(DS.Typography.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            HStack(spacing: 5) {
                                ProviderIconView(providerID: store.lastSelectedProviderID, size: 12)
                                let accountSuffix = store.menuBarPresentation.accountLabel.map { " (\($0))" } ?? ""
                                Text("\(store.lastSelectedProviderID.displayName)\(accountSuffix)")
                                    .font(DS.Typography.captionMedium)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .frame(width: controlWidth, alignment: .trailing)
                        }
                    }

                    if store.menuBarSourceMode == .pinnedProvider {
                        HStack {
                            Text("Pinned provider")
                                .font(DS.Typography.body)
                            Spacer()
                            let pinOptions: [PickerOption<ProviderID>] = {
                                let candidates = store.availablePinCandidates
                                if candidates.isEmpty {
                                    return [PickerOption(value: store.pinnedProviderID, title: store.pinnedProviderID.displayName)]
                                }
                                return candidates.map { PickerOption(value: $0.providerID, title: $0.displayName) }
                            }()
                            UniformMenuPicker(
                                selection: $store.pinnedProviderID,
                                options: pinOptions,
                                width: controlWidth,
                                fallbackTitle: store.pinnedProviderID.displayName
                            )
                        }
                    }

                    if store.menuBarSourceMode == .multipleProviders {
                        multiProviderPickerSection
                    }

                    HStack {
                        Text("Menu bar icon")
                            .font(DS.Typography.body)
                        Spacer()
                        UniformMenuPicker(
                            selection: $store.menuBarIconStyle,
                            options: MenuBarIconStyle.allCases,
                            width: controlWidth,
                            optionValue: { $0 },
                            optionTitle: \.title
                        )
                    }

                    if store.menuBarSourceMode == .multipleProviders {
                        HStack {
                            Text("Show 5h percentages")
                                .font(DS.Typography.body)
                            Spacer()
                            Toggle("Show 5h percentages", isOn: showMultiProviderPercentagesBinding)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                        }
                    } else {
                        HStack {
                            Text("Percentages")
                                .font(DS.Typography.body)
                            Spacer()
                            UniformMenuPicker(
                                selection: $store.menuBarPercentStyle,
                                options: MenuBarPercentStyle.allCases,
                                width: controlWidth,
                                optionValue: { $0 },
                                optionTitle: \.title
                            )
                        }
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Show reset times in menu bar")
                                .font(DS.Typography.body)
                            Text(
                                store.menuBarSourceMode == .multipleProviders
                                    ? "e.g. (3h42m) per provider"
                                    : "e.g. (3h42m - 6d8h)"
                            )
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("Show reset times in menu bar", isOn: $store.showResetCountdownsInMenuBar)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }

                    HStack {
                        Text("Show context % in menu bar")
                            .font(DS.Typography.body)
                        Spacer()
                        Toggle("Show context percentage in menu bar", isOn: $store.showContextPercentInMenuBar)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }

                    HStack {
                        Text("Preview")
                            .font(DS.Typography.body)
                        Spacer(minLength: 8)
                        ScrollView(.horizontal, showsIndicators: false) {
                            MenuBarLabelContent(
                                presentation: store.menuBarPresentation,
                                iconStyle: store.menuBarIconStyle
                            )
                            .font(DS.Typography.bodyMedium)
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                        }
                        .fixedSize(horizontal: !store.menuBarPresentation.isMultiProvider, vertical: true)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                                .fill(DS.Colors.controlFill(for: colorScheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                                .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.75)
                        )
                    }
                }
            }

            sectionCard(title: "All Tab Layout") {
                allTabLayoutSection
            }

            sectionCard(title: "Providers") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Hide unavailable / errored providers")
                            .font(DS.Typography.body)
                        Spacer()
                        Toggle("Hide unavailable or errored providers", isOn: $store.hideErroredProviders)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }

                    AppleDivider()

                    let activeCount = Set(
                        store.snapshots
                            .filter { store.isProviderEnabled($0.providerID) }
                            .map(\.providerID)
                        + store.customProviders.map(\.providerID)
                        + store.managedAccountProfiles.map(\.providerID)
                    ).count
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Built-in & Connected Providers")
                                .font(DS.Typography.body)
                            let profileNote = store.managedAccountProfiles.isEmpty
                                ? ""
                                : " · \(store.managedAccountProfiles.count) profiles"
                            Text("\(activeCount) active\(profileNote) · \(BuiltInProviderCatalog.all.count) supported")
                                .font(DS.Typography.micro)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Manage") {
                            store.openProviderManager(tab: .providers)
                        }
                        .appleGlassButtonStyle(prominent: false)
                    }

                    AppleDivider()

                    let connected = store.connectedAccounts(for: nil)

                    HStack {
                        Text("Connected Accounts")
                            .font(DS.Typography.micro.weight(.semibold))
                            .textCase(.uppercase)
                            .tracking(0.35)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(connected.count)")
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }

                    if connected.isEmpty {
                        Text("No accounts connected yet.")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(connected.enumerated()), id: \.element.id) { index, item in
                                if index > 0 {
                                    AppleDivider()
                                }
                                ConnectedAccountRowView(
                                    item: item,
                                    showProviderName: true,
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
                                        try? store.selectCLIDefault(for: item)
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
                        }
                    }

                    Button {
                        store.openAddAccount(for: nil)
                    } label: {
                        Label("Add Account", systemImage: "plus.circle")
                            .font(DS.Typography.captionMedium)
                    }
                    .appleGlassButtonStyle(prominent: false)

                    if !store.managedAccountProfiles.isEmpty || store.isShellHookInstalled {
                        AppleDivider()

                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Terminal Auto-Switch (~/.zshrc)")
                                        .font(DS.Typography.bodyMedium)
                                    Text("New terminal tabs automatically inherit your active CLI Default account.")
                                        .font(DS.Typography.micro)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }

                                Spacer()

                                if store.isShellHookInstalled {
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(DS.Colors.severityText(.healthy, for: colorScheme))
                                            .frame(width: 5, height: 5)
                                        Text("Enabled")
                                            .font(DS.Typography.micro)
                                            .foregroundStyle(.secondary)
                                    }

                                    Button("Disable") {
                                        do {
                                            shellHookError = nil
                                            try store.uninstallShellHook()
                                        } catch {
                                            shellHookError = error.localizedDescription
                                        }
                                    }
                                    .appleGlassButtonStyle(prominent: false)
                                } else {
                                    Button("Enable") {
                                        do {
                                            shellHookError = nil
                                            try store.installShellHook()
                                        } catch {
                                            shellHookError = error.localizedDescription
                                        }
                                    }
                                    .appleGlassButtonStyle(prominent: false)
                                }
                            }

                            if let error = shellHookError {
                                AppleNoticeBanner(
                                    text: error,
                                    tone: .error,
                                    onDismiss: { shellHookError = nil }
                                )
                            }
                        }
                    }
                }
            }

            sectionCard(title: "Sources & Imports") {
                VStack(alignment: .leading, spacing: 10) {
                    codexBarImportSourceRow

                    AppleDivider()

                    cliStatusRow(
                        name: "Antigravity CLI (agy)",
                        path: store.antigravityExecutablePath,
                        runtimeStatus: store.adapterStatuses["Antigravity CLI (agy)"]
                    )

                    if store.antigravityExecutablePath == nil {
                        Text("Install the official Antigravity CLI (agy) to track the Gemini pool.")
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    AppleDivider()

                    localTranscriptsSummaryRow
                }
            }

            sectionCard(title: "Source Control") {
                sourceControlManagementSection
            }

            sectionCard(title: "Updates & Catalog") {
                updatesAndCatalogSection
            }

            sectionCard(title: "About") {
                aboutSection
            }
        }
        .padding(14)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            store.refreshLaunchAtLoginStatus()
            store.refreshShellHookStatus()
        }
    }

    private var showMultiProviderPercentagesBinding: Binding<Bool> {
        Binding(
            get: { store.menuBarPercentStyle != .hidden },
            set: { show in
                if show {
                    if store.menuBarPercentStyle == .hidden {
                        store.menuBarPercentStyle = .singleLowest
                    }
                } else {
                    store.menuBarPercentStyle = .hidden
                }
            }
        )
    }

    private var multiProviderPickerSection: some View {
        let selectedIDs = store.effectiveMultiProviderIDs
        let candidates = store.availableMultiProviderCandidates
        let isAtLimit = selectedIDs.count >= UsageStore.maxMultiBarProviders
        let isAtMinimum = selectedIDs.count <= 1

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Providers in menu bar (5h)")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(selectedIDs.count)/\(UsageStore.maxMultiBarProviders)")
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            WrappingFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(candidates, id: \.self) { providerID in
                    let isSelected = selectedIDs.contains(providerID)
                    let isDisabled = (!isSelected && isAtLimit) || (isSelected && isAtMinimum)
                    MultiBarProviderChip(
                        providerID: providerID,
                        isSelected: isSelected,
                        isDisabled: isDisabled
                    ) {
                        withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                            store.toggleMultiProvider(providerID)
                        }
                    }
                }
            }

            if selectedIDs.count > 1 {
                AppleDivider()

                VStack(alignment: .leading, spacing: 5) {
                    Text("Order")
                        .font(DS.Typography.micro.weight(.semibold))
                        .foregroundStyle(.secondary)

                    WrappingFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                        ForEach(Array(selectedIDs.enumerated()), id: \.element) { index, providerID in
                            MultiBarOrderPill(
                                providerID: providerID,
                                canMoveLeft: index > 0,
                                canMoveRight: index < selectedIDs.count - 1,
                                onMoveLeft: {
                                    withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                                        store.moveMultiProvider(providerID, direction: -1)
                                    }
                                },
                                onMoveRight: {
                                    withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                                        store.moveMultiProvider(providerID, direction: 1)
                                    }
                                }
                            )
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous)
                .fill(DS.Colors.insetFill(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.inset, style: .continuous)
                .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.75)
        )
    }

    private var allTabLayoutSection: some View {
        let orderedCards = store.allTabHubCardOrder
        return VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(orderedCards.enumerated()), id: \.element.id) { index, card in
                if index > 0 {
                    AppleDivider()
                }
                allTabLayoutRow(
                    card: card,
                    canMoveUp: index > 0,
                    canMoveDown: index < orderedCards.count - 1
                )
            }
        }
    }

    private func allTabLayoutRow(
        card: AllTabHubCard,
        canMoveUp: Bool,
        canMoveDown: Bool
    ) -> some View {
        let rowTitle = card == .toolsAndMCP ? "Tools & MCP" : card.title

        let mainRow = HStack(spacing: 8) {
            VStack(spacing: 1) {
                ReorderChevronButton(
                    systemName: "chevron.up",
                    helpText: "Move \(rowTitle) up",
                    isEnabled: canMoveUp
                ) {
                    withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                        store.moveAllTabHubCard(card, direction: -1)
                    }
                }

                ReorderChevronButton(
                    systemName: "chevron.down",
                    helpText: "Move \(rowTitle) down",
                    isEnabled: canMoveDown
                ) {
                    withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                        store.moveAllTabHubCard(card, direction: 1)
                    }
                }
            }

            Image(systemName: card.symbolName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.compact, style: .continuous)
                        .fill(DS.Colors.controlFill(for: colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.compact, style: .continuous)
                        .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.75)
                )

            Text(rowTitle)
                .font(DS.Typography.bodyMedium)
                .lineLimit(1)

            Spacer(minLength: 4)

            switch card {
            case .activeSessions:
                let options: [PlacementSegment<AllTabContextPlacement>] = [
                    PlacementSegment(title: "Top", value: .topSummary),
                    PlacementSegment(title: "Cards", value: .insideProviderCards),
                    PlacementSegment(title: "Bottom", value: .bottomSummary),
                    PlacementSegment(title: "Off", value: .hidden)
                ]
                let selected = options.first(where: { $0.value == store.allTabContextPlacement }) ?? options[0]
                GlassSegmentedControl(
                    options: options,
                    selection: selected,
                    size: .compact,
                    label: \.title
                ) { next in
                    store.allTabContextPlacement = next.value
                }
                .fixedSize()

            case .toolsAndMCP:
                let activeMode: Int = {
                    guard store.showMCPActivity else { return 3 }
                    switch store.mcpCardPlacement {
                    case .belowActiveSessions: return 0
                    case .insideProviderCards: return 1
                    case .bottomSummary: return 2
                    case .hidden: return 3
                    }
                }()
                let options = [
                    PlacementSegment(title: "Top", value: 0),
                    PlacementSegment(title: "Cards", value: 1),
                    PlacementSegment(title: "Bottom", value: 2),
                    PlacementSegment(title: "Off", value: 3)
                ]
                let selected = options.first(where: { $0.value == activeMode }) ?? options[0]
                GlassSegmentedControl(
                    options: options,
                    selection: selected,
                    size: .compact,
                    label: \.title
                ) { next in
                    switch next.value {
                    case 0:
                        store.setMCPAllTabMode(show: true, placement: .belowActiveSessions)
                    case 1:
                        store.setMCPAllTabMode(show: true, placement: .insideProviderCards)
                    case 2:
                        store.setMCPAllTabMode(show: true, placement: .bottomSummary)
                    default:
                        store.setMCPAllTabMode(show: false, placement: store.mcpCardPlacement)
                    }
                }
                .fixedSize()

            case .sourceControl:
                let activeMode: Int = {
                    guard store.showSourceControl else { return 3 }
                    switch store.sourceControlCardPlacement {
                    case .belowMCP: return 0
                    case .insideProviderCards: return 1
                    case .bottomSummary: return 2
                    case .hidden: return 3
                    }
                }()
                let options = [
                    PlacementSegment(title: "Top", value: 0),
                    PlacementSegment(title: "Cards", value: 1),
                    PlacementSegment(title: "Bottom", value: 2),
                    PlacementSegment(title: "Off", value: 3)
                ]
                let selected = options.first(where: { $0.value == activeMode }) ?? options[0]
                GlassSegmentedControl(
                    options: options,
                    selection: selected,
                    size: .compact,
                    label: \.title
                ) { next in
                    switch next.value {
                    case 0:
                        store.setSourceControlAllTabMode(show: true, placement: .belowMCP)
                    case 1:
                        store.setSourceControlAllTabMode(show: true, placement: .insideProviderCards)
                    case 2:
                        store.setSourceControlAllTabMode(show: true, placement: .bottomSummary)
                    default:
                        store.setSourceControlAllTabMode(show: false, placement: store.sourceControlCardPlacement)
                    }
                }
                .fixedSize()
            }
        }

        return VStack(alignment: .leading, spacing: 6) {
            mainRow

            if card == .toolsAndMCP && store.showMCPActivity {
                HStack(spacing: 6) {
                    Text("Include built-in tools")
                        .font(DS.Typography.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Toggle("Include built-in tools", isOn: $store.showBuiltInTools)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }
                .padding(.leading, 52)
            }
        }
    }

    private var launchAtLoginRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("Launch at login")
                    .font(DS.Typography.body)
                Spacer()
                if store.launchAtLoginStatus == .requiresApproval && store.launchAtLoginError == nil {
                    Button("Open Settings") {
                        store.openLoginItemsSettings()
                    }
                    .appleGlassButtonStyle(prominent: false)
                }
                Toggle("Launch at login", isOn: $store.launchAtLoginEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            if let error = store.launchAtLoginError, !error.isEmpty {
                AppleNoticeBanner(text: error, tone: .error)
            } else if store.launchAtLoginStatus == .requiresApproval {
                HStack(spacing: 5) {
                    Circle()
                        .fill(DS.Colors.severityText(.warning, for: colorScheme))
                        .frame(width: 5.5, height: 5.5)
                    Text("Approval needed in System Settings → Login Items")
                        .font(DS.Typography.micro)
                        .foregroundStyle(DS.Colors.severityText(.warning, for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if store.launchAtLoginStatus == .unavailable && store.launchAtLoginEnabled {
                Text("Applies when launched from AIStatsBar.app")
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var codexBarImportSourceRow: some View {
        let isInstalled = store.codexBarExecutablePath != nil
        let statusText: String = {
            if !isInstalled { return "Not Installed" }
            return store.importFromCodexBarEnabled ? "Detected" : "Off (Standalone)"
        }()
        let statusColor: Color? = {
            if !isInstalled { return DS.Colors.severityText(.warning, for: colorScheme) }
            return store.importFromCodexBarEnabled ? DS.Colors.severityText(.healthy, for: colorScheme) : nil
        }()

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Import from CodexBar")
                        .font(DS.Typography.bodyMedium)
                    statusIndicator(text: statusText, dotColor: statusColor)
                }

                Spacer()

                if isInstalled && store.importFromCodexBarEnabled {
                    Button("Import Catalog") {
                        store.openProviderManager(tab: .codexBarImport)
                    }
                    .appleGlassButtonStyle(prominent: false)
                }

                Toggle("Import from CodexBar", isOn: $store.importFromCodexBarEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(!isInstalled)
            }

            if store.importFromCodexBarEnabled {
                if let path = store.codexBarExecutablePath {
                    Text(path)
                        .font(DS.Typography.mono(10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if let runtimeStatus = store.adapterStatuses["CodexBar CLI"], !runtimeStatus.isEmpty {
                    Text(runtimeStatus)
                        .font(DS.Typography.micro)
                        .foregroundStyle(
                            runtimeStatus.hasPrefix("Error")
                                ? DS.Colors.severityText(.critical, for: colorScheme)
                                : Color.secondary
                        )
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Optional: enable to import quotas, 30d cost history, and 115+ providers from CodexBar CLI.")
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var localTranscriptsSummaryRow: some View {
        let tracked: [(ProviderID, String)] = [
            (.antigravity, "Antigravity"),
            (.claude, "Claude"),
            (.codex, "Codex")
        ]
        let detectedNames = tracked.compactMap { id, name in
            store.localProviderDetections[id]?.hasLocalData == true ? name : nil
        }

        return HStack {
            VStack(alignment: .leading, spacing: 1.5) {
                Text("Local Transcripts")
                    .font(DS.Typography.bodyMedium)
                Text(detectedNames.isEmpty ? "No local session logs found" : detectedNames.joined(separator: " · "))
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            statusIndicator(
                text: detectedNames.isEmpty ? "Idle" : "Active",
                dotColor: detectedNames.isEmpty ? nil : DS.Colors.severityText(.healthy, for: colorScheme)
            )
        }
    }

    private func sectionCard<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(DS.Typography.sectionLabel)
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            content()
                .appleCardSurface(padding: 12)
        }
    }

    private func cliStatusRow(name: String, path: String?, runtimeStatus: String?) -> some View {
        VStack(alignment: .leading, spacing: 2.5) {
            HStack {
                Text(name)
                    .font(DS.Typography.bodyMedium)
                Spacer()
                statusIndicator(
                    text: path != nil ? "Detected" : "Not Installed",
                    dotColor: DS.Colors.severityText(path != nil ? .healthy : .warning, for: colorScheme)
                )
            }

            if let path {
                Text(path)
                    .font(DS.Typography.mono(10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            if let runtimeStatus, !runtimeStatus.isEmpty {
                Text(runtimeStatus)
                    .font(DS.Typography.micro)
                    .foregroundStyle(
                        runtimeStatus.hasPrefix("Error")
                            ? DS.Colors.severityText(.critical, for: colorScheme)
                            : Color.secondary
                    )
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func statusIndicator(text: String, dotColor: Color?) -> some View {
        HStack(spacing: 4.5) {
            if let dotColor {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5.5, height: 5.5)
            }
            Text(text)
                .font(DS.Typography.captionMedium)
                .foregroundStyle(dotColor ?? .secondary)
        }
    }

    private var sourceControlManagementSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text("Tracked Git Repositories")
                        .font(DS.Typography.bodyMedium)
                    Text("\(store.gitRepositories.count) tracked · Auto-discovered from AI sessions + manual pins")
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Add Repository…") {
                    chooseManualRepositoryFolder()
                }
                .appleGlassButtonStyle(prominent: false)
            }

            if !store.manualRepositoryPaths.isEmpty {
                AppleDivider()
                Text("Pinned Repositories")
                    .font(DS.Typography.micro.weight(.semibold))
                    .textCase(.uppercase)
                    .tracking(0.35)
                    .foregroundStyle(.secondary)

                ForEach(store.manualRepositoryPaths, id: \.self) { path in
                    HStack(spacing: 7) {
                        Image(systemName: "folder.badge.gearshape")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(URL(fileURLWithPath: path).lastPathComponent)
                                .font(DS.Typography.captionMedium)
                                .lineLimit(1)
                            Text(path)
                                .font(DS.Typography.mono(9.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        AppleCircleIconButton(
                            systemName: "trash",
                            size: 22,
                            iconSize: 10,
                            isDestructive: true,
                            helpText: "Remove pinned repository"
                        ) {
                            store.removeManualRepository(path: path)
                        }
                    }
                    .help(path)
                }
            }

            if !store.hiddenRepositoryPaths.isEmpty {
                AppleDivider()
                Text("Hidden Repositories")
                    .font(DS.Typography.micro.weight(.semibold))
                    .textCase(.uppercase)
                    .tracking(0.35)
                    .foregroundStyle(.secondary)

                ForEach(store.hiddenRepositoryPaths, id: \.self) { path in
                    HStack(spacing: 7) {
                        Image(systemName: "eye.slash")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Text(URL(fileURLWithPath: path).lastPathComponent)
                            .font(DS.Typography.captionMedium)
                            .lineLimit(1)
                        Spacer()
                        Button("Restore") {
                            store.unhideRepository(rootPath: path)
                        }
                        .appleGlassButtonStyle(prominent: false)
                    }
                    .help(path)
                }
            }
        }
    }

    private func chooseManualRepositoryFolder() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Select Local Git Repository"
        panel.prompt = "Add Repository"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.level = .floating
        panel.begin { response in
            if response == .OK, let url = panel.url {
                Task { @MainActor in
                    store.addManualRepository(path: url.path)
                }
            }
        }
    }

    private var updatesAndCatalogSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("AIStatsBar v\(store.appVersionDisplay)")
                        .font(DS.Typography.bodyMedium)
                    appUpdateStatusLine
                }

                Spacer()

                switch store.appUpdateStatus {
                case .updateAvailable(let info):
                    Button("Download v\(info.latestVersion)") {
                        store.openUpdateDownloadURL(info.releaseURL)
                    }
                    .appleGlassButtonStyle(prominent: true)
                case .checking:
                    Button("Checking…") {}
                        .appleGlassButtonStyle(prominent: false)
                        .disabled(true)
                default:
                    Button("Check") {
                        Task { await store.checkForAppUpdatesNow() }
                    }
                    .appleGlassButtonStyle(prominent: false)
                }
            }

            AppleDivider()

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Model & Pricing Catalog")
                                .font(DS.Typography.bodyMedium)

                            Text(store.catalogSource.badgeTitle)
                                .font(DS.Typography.micro.weight(.semibold))
                                .foregroundStyle(
                                    store.catalogSource == .cachedRemote
                                        ? DS.Colors.severityText(.healthy, for: colorScheme)
                                        : Color.secondary
                                )
                                .padding(.horizontal, 6)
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

                        Text("v\(store.catalogVersion) · \(store.catalogModelCount) models · \(store.catalogStatusFeedCount) status feeds · 15d auto-sync")
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer()

                    Button(store.isRefreshingCatalog ? "Syncing…" : "Refresh") {
                        Task { await store.refreshCatalogNow() }
                    }
                    .appleGlassButtonStyle(prominent: false)
                    .disabled(store.isRefreshingCatalog)
                }

                if let syncMessage = store.catalogSyncMessage, !syncMessage.isEmpty {
                    Text(syncMessage)
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private var appUpdateStatusLine: some View {
        switch store.appUpdateStatus {
        case .idle:
            Text("Checks GitHub Releases every 15 days")
                .font(DS.Typography.micro)
                .foregroundStyle(.secondary)
        case .checking:
            Text("Checking GitHub Releases…")
                .font(DS.Typography.micro)
                .foregroundStyle(.secondary)
        case .upToDate(let checkedAt):
            Text("Up to date · checked \(QuotaFormatter.relativeUpdatedText(from: checkedAt, now: store.now))")
                .font(DS.Typography.micro)
                .foregroundStyle(DS.Colors.severityText(.healthy, for: colorScheme))
        case .updateAvailable(let info):
            Text("v\(info.latestVersion) available · or run `brew upgrade --cask aistatsbar`")
                .font(DS.Typography.micro)
                .foregroundStyle(DS.Colors.severityText(.warning, for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)
        case .failed(let message):
            Text(message)
                .font(DS.Typography.micro)
                .foregroundStyle(DS.Colors.severityText(.critical, for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var appAboutIconImage: NSImage {
        if Bundle.main.bundleURL.pathExtension.lowercased() == "app",
           let icon = NSApp.applicationIconImage {
            return icon
        }
        return MenuBarIconRenderer.concentricGaugeImage(
            outerWeeklyRemaining: store.menuBarPresentation.outerWeeklyRemainingPercent,
            innerShortTermRemaining: store.menuBarPresentation.innerShortTermRemainingPercent,
            size: 32,
            colorScheme: colorScheme
        )
    }

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(nsImage: appAboutIconImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 38, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.75)
                    )

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 6) {
                        Text("AIStatsBar")
                            .font(DS.Typography.cardTitle)

                        let buildSuffix = store.appBuildNumber.map { " (\($0))" } ?? ""
                        Text("v\(store.appVersionDisplay)\(buildSuffix)")
                            .font(DS.Typography.mono(9.5))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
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

                    Text("Native macOS menu bar monitor for AI quotas, costs, context & MCP tools.")
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            AppleDivider()

            HStack(spacing: 6) {
                Button {
                    store.openUpdateDownloadURL(store.githubRepositoryURL)
                } label: {
                    Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                        .font(DS.Typography.captionMedium)
                }
                .appleGlassButtonStyle(prominent: false)

                Button {
                    store.openUpdateDownloadURL(store.githubRepositoryURL.appendingPathComponent("releases"))
                } label: {
                    Label("Releases", systemImage: "shippingbox")
                        .font(DS.Typography.captionMedium)
                }
                .appleGlassButtonStyle(prominent: false)

                Button {
                    store.openUpdateDownloadURL(store.githubRepositoryURL.appendingPathComponent("issues"))
                } label: {
                    Label("Report Issue", systemImage: "ladybug")
                        .font(DS.Typography.captionMedium)
                }
                .appleGlassButtonStyle(prominent: false)

                Spacer(minLength: 0)
            }

            AppleDivider()

            HStack(spacing: 6) {
                Text("© 2026 \(store.developerName) · MIT License")
                    .font(DS.Typography.micro)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 9.5, weight: .medium))
                    Text("Local-first · No telemetry")
                        .font(DS.Typography.micro)
                }
                .foregroundStyle(.secondary)
            }
        }
    }
}

private struct MultiBarProviderChip: View {
    let providerID: ProviderID
    let isSelected: Bool
    let isDisabled: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let fillColor: Color = isSelected
            ? Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14)
            : DS.Colors.controlFill(for: colorScheme)
        let borderColor: Color = isSelected
            ? Color.accentColor.opacity(0.45)
            : DS.Colors.hairlineBorder(for: colorScheme)

        return Button(action: action) {
            HStack(spacing: 5) {
                ProviderIconView(providerID: providerID, size: 12)
                Text(providerID.displayName)
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(fillColor)
            )
            .overlay(
                Capsule()
                    .strokeBorder(borderColor, lineWidth: 0.75)
            )
            .opacity(isDisabled && !isSelected ? 0.45 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }
}

private struct MultiBarOrderPill: View {
    let providerID: ProviderID
    let canMoveLeft: Bool
    let canMoveRight: Bool
    let onMoveLeft: () -> Void
    let onMoveRight: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ReorderChevronButton(
                systemName: "chevron.left",
                helpText: "Move \(providerID.displayName) left",
                isEnabled: canMoveLeft,
                action: onMoveLeft
            )
            HStack(spacing: 4) {
                ProviderIconView(providerID: providerID, size: 11)
                Text(MenuBarPresentationResolver.shortMenuBarCode(for: providerID))
                    .font(DS.Typography.micro.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)
            ReorderChevronButton(
                systemName: "chevron.right",
                helpText: "Move \(providerID.displayName) right",
                isEnabled: canMoveRight,
                action: onMoveRight
            )
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.compact, style: .continuous)
                .fill(DS.Colors.controlFill(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.compact, style: .continuous)
                .strokeBorder(DS.Colors.hairlineBorder(for: colorScheme), lineWidth: 0.75)
        )
    }
}

private struct ReorderChevronButton: View {
    let systemName: String
    let helpText: String
    let isEnabled: Bool
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(
                    isEnabled
                        ? (isHovered ? Color.primary : Color.secondary)
                        : Color.primary.opacity(0.35)
                )
                .frame(width: 18, height: 14)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(
                            isEnabled && isHovered
                                ? DS.Colors.controlHoverFill(for: colorScheme)
                                : Color.clear
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(DS.Motion.hover, reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
        .help(helpText)
    }
}
