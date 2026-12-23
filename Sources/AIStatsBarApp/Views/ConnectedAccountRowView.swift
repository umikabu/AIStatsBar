import SwiftUI
import AIStatsBarCore

struct ConnectedAccountRowView: View {
    let item: ConnectedAccountItem
    var showProviderName: Bool = true
    let isEditingTag: Bool
    let onToggleEditTag: () -> Void
    let onSaveTag: (String?) -> Void
    var recentProjects: [GitRepositorySnapshot] = []
    var onOpenTerminal: ((String?) -> Void)? = nil
    var onOpenTerminalInPickedFolder: (() -> Void)? = nil
    var onSelectCLIDefault: (() -> Void)? = nil
    var onRemove: (() -> Void)? = nil

    @State private var draftTag: String = ""
    @State private var isTagButtonHovered = false
    @State private var isMenuHovered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                if showProviderName {
                    ProviderIconWell(
                        providerID: item.providerID,
                        iconSize: 15,
                        containerSize: 26,
                        cornerRadius: DS.Radius.control
                    )
                } else {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 7, height: 7)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    titleRow
                    subtitleRow
                }

                Spacer(minLength: 4)

                trailingActions
            }

            if isEditingTag {
                inlineTagEditor
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .onAppear {
            draftTag = item.customTag ?? ""
        }
        .onChange(of: isEditingTag) { _, editing in
            if editing {
                draftTag = item.customTag ?? ""
            }
        }
    }

    @ViewBuilder
    private var titleRow: some View {
        HStack(spacing: 5) {
            if showProviderName {
                Text(item.providerID.displayName)
                    .font(DS.Typography.sectionLabel)
                    .lineLimit(1)

                if let tag = item.customTag, !tag.isEmpty {
                    tagCapsule(tag)
                } else if !item.displayTitle.isEmpty,
                          item.displayTitle != item.providerID.displayName,
                          item.displayTitle != item.accountEmail,
                          item.displayTitle != "Default" {
                    Text(item.displayTitle)
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } else {
                if let tag = item.customTag, !tag.isEmpty {
                    tagCapsule(tag)
                } else {
                    Text(item.displayTitle)
                        .font(DS.Typography.sectionLabel)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            if item.isCLIDefault {
                HStack(spacing: 3) {
                    Circle()
                        .fill(DS.Colors.severityText(.healthy, for: colorScheme))
                        .frame(width: 5, height: 5)
                    Text("CLI")
                        .font(DS.Typography.micro)
                        .foregroundStyle(.primary.opacity(0.85))
                }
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
    }

    @ViewBuilder
    private var subtitleRow: some View {
        let emailPart: String? = {
            guard let email = item.accountEmail, !email.isEmpty else { return nil }
            if !showProviderName && item.customTag == nil && item.displayTitle == email {
                return nil
            }
            return email
        }()

        let metaParts: [String] = [emailPart, item.planName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let metricText: (text: String, color: Color)? = {
            if item.isError {
                return ("Needs attention", DS.Colors.severityText(.warning, for: colorScheme))
            }
            if let lowest = item.lowestRemainingPercent {
                return ("\(QuotaFormatter.remainingPercentText(lowest)) left", severityColor(for: lowest))
            }
            let src = item.source.trimmingCharacters(in: .whitespacesAndNewlines)
            return src.isEmpty ? nil : (src, .secondary)
        }()

        if !metaParts.isEmpty || metricText != nil {
            HStack(spacing: 4) {
                if !metaParts.isEmpty {
                    Text(metaParts.joined(separator: " · "))
                        .font(DS.Typography.micro)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if let metricText {
                    if !metaParts.isEmpty {
                        Text("·")
                            .font(DS.Typography.micro)
                            .foregroundStyle(.secondary)
                    }
                    Text(metricText.text)
                        .font(DS.Typography.micro.weight(item.lowestRemainingPercent != nil ? .medium : .regular))
                        .monospacedDigit()
                        .foregroundStyle(metricText.color)
                        .lineLimit(1)
                }
            }
        }
    }

    private var trailingActions: some View {
        HStack(spacing: 5) {
            Button {
                onToggleEditTag()
            } label: {
                let isEmphasized = isEditingTag || isTagButtonHovered
                Group {
                    if item.customTag != nil {
                        HStack(spacing: 3) {
                            Image(systemName: "tag.fill")
                                .font(.system(size: 8.5))
                            Text("Edit")
                                .font(DS.Typography.micro)
                        }
                    } else {
                        Text("+ Tag")
                            .font(DS.Typography.micro)
                    }
                }
                .foregroundStyle(
                    isEditingTag
                        ? Color.accentColor
                        : (isTagButtonHovered ? Color.primary : Color.secondary)
                )
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(
                    Capsule()
                        .fill(
                            isEditingTag
                                ? Color.accentColor.opacity(0.16)
                                : (isTagButtonHovered
                                    ? DS.Colors.controlHoverFill(for: colorScheme)
                                    : DS.Colors.controlFill(for: colorScheme))
                        )
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isEmphasized
                                ? (isEditingTag ? Color.accentColor.opacity(0.45) : DS.Colors.highlightedBorder(for: colorScheme))
                                : DS.Colors.hairlineBorder(for: colorScheme),
                            lineWidth: 0.75
                        )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(DS.Motion.resolved(DS.Motion.hover, reduceMotion: reduceMotion)) {
                    isTagButtonHovered = hovering
                }
            }
            .help(item.customTag != nil ? "Edit or remove tag" : "Add a tag like Personal or Work")

            if item.supportsCLITerminal, (onOpenTerminal != nil || onOpenTerminalInPickedFolder != nil) {
                Menu {
                    if let onOpenTerminalInPickedFolder {
                        Button("Choose Project Folder…") {
                            onOpenTerminalInPickedFolder()
                        }
                    }

                    if !recentProjects.isEmpty, let onOpenTerminal {
                        Divider()
                        ForEach(recentProjects) { repo in
                            Button(repo.name) {
                                onOpenTerminal(repo.rootPath)
                            }
                        }
                    }

                    if let onOpenTerminal {
                        Divider()
                        Button("Home Folder (~)") {
                            onOpenTerminal(nil)
                        }
                    }
                } label: {
                    Image(systemName: "terminal")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(isMenuHovered ? Color.primary : Color.secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            Circle()
                                .fill(
                                    isMenuHovered
                                        ? DS.Colors.controlHoverFill(for: colorScheme)
                                        : DS.Colors.controlFill(for: colorScheme)
                                )
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    isMenuHovered
                                        ? DS.Colors.highlightedBorder(for: colorScheme)
                                        : DS.Colors.hairlineBorder(for: colorScheme),
                                    lineWidth: 0.75
                                )
                        )
                        .contentShape(Circle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .onHover { hovering in
                    withAnimation(DS.Motion.resolved(DS.Motion.hover, reduceMotion: reduceMotion)) {
                        isMenuHovered = hovering
                    }
                }
                .help("Open Terminal as \(terminalDisplayLabel)")
            }

            if item.canSwitchCLIDefault, let onSelectCLIDefault {
                AppleCircleIconButton(
                    systemName: item.isCLIDefault ? "checkmark.circle.fill" : "arrow.left.arrow.right.circle",
                    size: 24,
                    iconSize: 11,
                    isActive: item.isCLIDefault,
                    helpText: cliDefaultHelpText
                ) {
                    onSelectCLIDefault()
                }
            }

            if let onRemove, (item.managedProfile != nil || item.customProvider != nil) {
                AppleCircleIconButton(
                    systemName: "trash",
                    size: 24,
                    iconSize: 10.5,
                    isDestructive: true,
                    helpText: "Remove \(item.displayTitle)"
                ) {
                    onRemove()
                }
            }
        }
    }

    private var terminalDisplayLabel: String {
        if let tag = item.customTag, !tag.isEmpty {
            return tag
        }
        if let profile = item.managedProfile {
            return profile.resolvedDisplayLabel(emailOverride: item.accountEmail)
        }
        if item.displayTitle == "Default" {
            return "System Default"
        }
        return item.displayTitle
    }

    private var cliDefaultHelpText: String {
        if item.isCLIDefault {
            return item.managedProfile != nil
                ? "Active CLI Default — click to reset to System Default"
                : "Active CLI Default (System Default)"
        }
        return item.managedProfile != nil
            ? "Set as Active CLI Default"
            : "Use System Default in CLI"
    }

    private var inlineTagEditor: some View {
        let trimmedDraft = draftTag.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                ForEach(UsageStore.quickAccountTags, id: \.self) { presetTag in
                    let isActive = item.customTag?.caseInsensitiveCompare(presetTag) == .orderedSame
                    AppleTagChipButton(title: presetTag, isSelected: isActive) {
                        withAnimation(DS.Motion.resolved(DS.Motion.snappy, reduceMotion: reduceMotion)) {
                            onSaveTag(presetTag)
                        }
                    }
                }
                Spacer()
            }

            HStack(spacing: 6) {
                TextField("Custom tag…", text: $draftTag)
                    .font(DS.Typography.caption)
                    .appleTextFieldStyle()
                    .onSubmit {
                        submitCustomTag()
                    }

                Button("Save") {
                    submitCustomTag()
                }
                .appleGlassButtonStyle(prominent: true)
                .disabled(trimmedDraft.isEmpty || trimmedDraft == (item.customTag ?? ""))

                if item.customTag != nil {
                    Button("Clear") {
                        onSaveTag(nil)
                    }
                    .appleGlassButtonStyle(prominent: false, tint: .red)
                }
            }
        }
        .appleInsetSurface(cornerRadius: DS.Radius.inset, padding: 9, recessed: true)
    }

    private func submitCustomTag() {
        let trimmed = draftTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSaveTag(trimmed)
    }

    private func tagCapsule(_ tag: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "tag.fill")
                .font(.system(size: 8))
                .foregroundStyle(.secondary)
            Text(tag)
                .font(DS.Typography.micro)
                .foregroundStyle(.primary.opacity(0.85))
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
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

    private var statusDotColor: Color {
        if item.isError { return DS.Colors.severityText(.warning, for: colorScheme) }
        guard let lowest = item.lowestRemainingPercent else { return .secondary }
        return severityColor(for: lowest)
    }

    private func severityColor(for remaining: Double) -> Color {
        DS.Colors.severityText(
            QuotaFormatter.severity(remainingPercent: remaining),
            for: colorScheme
        )
    }
}
