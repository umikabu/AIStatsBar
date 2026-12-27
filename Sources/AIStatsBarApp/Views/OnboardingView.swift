import AppKit
import SwiftUI
import AIStatsBarCore

/// Hosts the first-launch steps, and the permissions page alone when it is reopened later.
@MainActor
enum OnboardingWindow {
    private final class CloseObserver: NSObject, NSWindowDelegate {
        var onClose: () -> Void = {}
        func windowWillClose(_ notification: Notification) { onClose() }
    }

    static let size = NSSize(width: 520, height: 540)
    private static let observer = CloseObserver()
    private static var window: NSWindow?

    static func showIfNeeded(store: UsageStore) async {
        let permissions = store.permissions
        if permissions.isFirstLaunch {
            show(store: store, steps: OnboardingStep.allCases)
        }
        await permissions.refresh()
        if permissions.shouldShowReview {
            show(store: store, steps: [.permissions])
        }
    }

    static func show(store: UsageStore, steps: [OnboardingStep]) {
        if let window, window.isVisible {
            front()
            return
        }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "AIStatsBar"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        let hosting = NSHostingController(
            rootView: OnboardingView(store: store, steps: steps, close: { window.close() })
        )
        // Otherwise the hidden title bar's height is added to the window.
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(size)
        window.center()
        // Closing the window early counts as "not now": the app runs without what wasn't allowed.
        observer.onClose = {
            store.permissions.finish()
            Self.window = nil
        }
        window.delegate = observer
        Self.window = window
        store.permissions.markShown()
        front()
    }

    /// System dialogs and System Settings leave this window behind other apps.
    static func front() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

enum OnboardingStep: CaseIterable {
    case welcome
    case permissions
    case done
}

struct OnboardingView: View {
    @Bindable var store: UsageStore
    let steps: [OnboardingStep]
    let close: () -> Void
    @State private var index: Int
    @State private var goesForward = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: UsageStore, steps: [OnboardingStep], index: Int = 0, close: @escaping () -> Void) {
        self.store = store
        self.steps = steps
        self.close = close
        _index = State(initialValue: index)
    }

    private var isLastStep: Bool { index == steps.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            page
                .id(index)
                .transition(pageTransition)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipped()
            footer
        }
        .frame(width: OnboardingWindow.size.width, height: OnboardingWindow.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
    }

    private var pageTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .move(edge: goesForward ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: goesForward ? .leading : .trailing).combined(with: .opacity)
        )
    }

    // MARK: - Pages

    @ViewBuilder
    private var page: some View {
        switch steps[index] {
        case .welcome:
            VStack(spacing: 14) {
                appIcon(size: 136)
                    .padding(.top, 84)
                    .padding(.bottom, 14)
                title("Welcome to AIStatsBar")
                subtitle("Your AI usage limits, always in the menu bar.")
            }
        case .permissions:
            VStack(spacing: 10) {
                title("Permissions")
                    .padding(.top, 52)
                subtitle("macOS asks you to confirm each one. You can change this later in Settings.")
                PermissionListView(permissions: store.permissions)
                    .padding(.top, 14)
            }
            .padding(.horizontal, 32)
        case .done:
            VStack(spacing: 14) {
                appIcon(size: 104)
                    .padding(.top, 84)
                    .padding(.bottom, 14)
                title("You're all set")
                subtitle("Click AIStatsBar in the menu bar to see your limits.")
                Toggle("Launch at login", isOn: $store.launchAtLoginEnabled)
                    .toggleStyle(.switch)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(
                        DS.Colors.insetFill(for: colorScheme),
                        in: .rect(cornerRadius: DS.Radius.card)
                    )
                    .padding(.top, 10)
                if store.launchAtLoginStatus == .requiresApproval {
                    Button("Approve in System Settings") { store.openLoginItemsSettings() }
                        .buttonStyle(.link)
                }
            }
        }
    }

    private func appIcon(size: CGFloat) -> some View {
        // Straight from the bundle: macOS may keep showing the previous version's icon after an update.
        Image(nsImage: Bundle.main.image(forResource: "AppIcon") ?? NSApp.applicationIconImage)
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 26, weight: .bold))
            .accessibilityAddTraits(.isHeader)
    }

    private func subtitle(_ text: String) -> some View {
        Text(text)
            .font(.title3)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 400)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            Button("Back") { move(-1) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .opacity(index == 0 ? 0 : 1)
                .disabled(index == 0)
                .accessibilityHidden(index == 0)
                .frame(width: 110, alignment: .leading)
            Spacer()
            if steps.count > 1 {
                HStack(spacing: 6) {
                    ForEach(steps.indices, id: \.self) { item in
                        Capsule()
                            .fill(item == index ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary))
                            .frame(width: item == index ? 20 : 6, height: 6)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Step \(index + 1) of \(steps.count)")
            }
            Spacer()
            Button {
                isLastStep ? close() : move(1)
            } label: {
                Text(isLastStep ? "Done" : "Next").frame(minWidth: 70)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .frame(width: 110, alignment: .trailing)
        }
        .padding(.horizontal, 28)
        .padding(.top, 12)
        .padding(.bottom, 24)
    }

    private func move(_ delta: Int) {
        guard steps.indices.contains(index + delta) else { return }
        goesForward = delta > 0
        withAnimation(DS.Motion.resolved(DS.Motion.smooth, reduceMotion: reduceMotion)) { index += delta }
    }
}

/// One row per permission. The button triggers the system dialog and the row turns green once it's allowed.
struct PermissionListView: View {
    let permissions: PermissionCenter
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 10) {
            ScrollView {
                VStack(spacing: 10) {
                    if permissions.keychain != .notNeeded {
                        row(
                            title: "Saved API keys",
                            detail: permissions.keychainNeedsAlwaysAllow
                                ? "macOS allowed it only once. Press Allow again and choose Always Allow."
                                : "Your keys are in the macOS Keychain. Choose Always Allow so macOS doesn't ask again.",
                            symbol: "key.fill",
                            isAllowed: permissions.keychain == .allowed,
                            action: "Allow"
                        ) { await permissions.allowKeychain() }
                    }
                    ForEach(permissions.folders) { item in
                        row(
                            title: item.folder.title,
                            detail: item.state == .denied
                                ? "Turn on this folder for AIStatsBar in System Settings, then come back."
                                : "You have AI projects here. AIStatsBar reads their branches and commits.",
                            symbol: item.folder.id.hasPrefix("volume:") ? "externaldrive.fill" : "folder.fill",
                            isAllowed: item.state == .granted,
                            action: item.state == .denied ? "Open Settings" : "Allow"
                        ) { await permissions.allow(item.folder) }
                    }
                    if !permissions.hasLookedForProjects {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Looking for your projects…").foregroundStyle(.secondary)
                        }
                        .padding(.top, 8)
                    } else if permissions.keychain == .notNeeded && permissions.folders.isEmpty {
                        Label("Nothing to allow right now.", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(DS.Colors.severityText(.healthy, for: colorScheme))
                            .padding(.top, 24)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .task {
            await permissions.refresh()
            await permissions.lookForProjects()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await permissions.refresh() }
        }
    }

    private func row(
        title: String,
        detail: String,
        symbol: String,
        isAllowed: Bool,
        action: String,
        perform: @escaping () async -> Void
    ) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 38, height: 38)
                .background(Color.accentColor.opacity(0.14), in: .rect(cornerRadius: DS.Radius.inset))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if isAllowed {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(DS.Colors.severityText(.healthy, for: colorScheme))
                    .accessibilityLabel("Allowed")
            } else {
                Button(action) {
                    Task {
                        await perform()
                        if action == "Allow" { OnboardingWindow.front() }
                    }
                }
                .disabled(permissions.isAsking)
                .fixedSize()
                .accessibilityLabel("\(action): \(title)")
            }
        }
        .padding(14)
        .background(DS.Colors.insetFill(for: colorScheme), in: .rect(cornerRadius: DS.Radius.card))
        .animation(DS.Motion.smooth, value: isAllowed)
    }
}
