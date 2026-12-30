import AppKit
import SwiftUI
import AIStatsBarCore

/// Non-activating borderless floating panel so hovering or interacting with the left detail view
/// never steals key status from SwiftUI's MenuBarExtra popover window.
final class NonActivatingSidePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var resolveFrameOrigin: ((NSSize) -> NSPoint?)?
    var onDidResize: ((NSSize) -> Void)?
    private var isAdjustingFrame = false

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = true
        self.hidesOnDeactivate = false
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = true
        self.acceptsMouseMovedEvents = true
        self.collectionBehavior = [
            .transient,
            .ignoresCycle,
            .fullScreenAuxiliary,
            .moveToActiveSpace
        ]
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        guard !isAdjustingFrame else {
            super.setFrame(frameRect, display: flag)
            return
        }
        isAdjustingFrame = true
        defer { isAdjustingFrame = false }

        var adjusted = frameRect
        if let resolvedOrigin = resolveFrameOrigin?(frameRect.size) {
            adjusted.origin = resolvedOrigin
        }
        let sizeChanged = abs(frame.size.width - adjusted.size.width) > 0.5 ||
            abs(frame.size.height - adjusted.size.height) > 0.5
        super.setFrame(adjusted, display: flag)
        if sizeChanged {
            let newSize = adjusted.size
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.invalidateShadow()
                self.onDidResize?(newSize)
            }
        }
    }

    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool) {
        guard !isAdjustingFrame else {
            super.setFrame(frameRect, display: displayFlag, animate: animateFlag)
            return
        }
        isAdjustingFrame = true
        defer { isAdjustingFrame = false }

        var adjusted = frameRect
        if let resolvedOrigin = resolveFrameOrigin?(frameRect.size) {
            adjusted.origin = resolvedOrigin
        }
        super.setFrame(adjusted, display: displayFlag, animate: animateFlag)
    }
}

struct VisualEffectBlurView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

struct WindowAccessorView: NSViewRepresentable {
    var anchorsTopEdgeOnResize: Bool = false
    let onWindowChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> WindowReportingView {
        let view = WindowReportingView()
        view.anchorsTopEdgeOnResize = anchorsTopEdgeOnResize
        view.onWindowChange = onWindowChange
        return view
    }

    func updateNSView(_ nsView: WindowReportingView, context: Context) {
        nsView.anchorsTopEdgeOnResize = anchorsTopEdgeOnResize
        nsView.onWindowChange = onWindowChange
        nsView.refreshTopAnchorBehavior()
        nsView.scheduleTopAnchorSyncIfNeeded()
        let targetWindow = nsView.window
        if nsView.lastReportedWindow !== targetWindow {
            nsView.lastReportedWindow = targetWindow
            Task { @MainActor in
                onWindowChange(targetWindow)
            }
        }
    }

    final class WindowReportingView: NSView {
        var anchorsTopEdgeOnResize = false
        var onWindowChange: ((NSWindow?) -> Void)?
        weak var lastReportedWindow: NSWindow?
        private let windowObserverBag = ObserverBag()
        private weak var observedTopAnchorWindow: NSWindow?
        private var isTopAnchorSyncScheduled = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if lastReportedWindow !== window {
                lastReportedWindow = window
                let targetWindow = window
                Task { @MainActor [onWindowChange] in
                    onWindowChange?(targetWindow)
                }
            }
            refreshTopAnchorBehavior()
            scheduleTopAnchorSyncIfNeeded()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            scheduleTopAnchorSyncIfNeeded()
        }

        override func layout() {
            super.layout()
            scheduleTopAnchorSyncIfNeeded()
        }

        func refreshTopAnchorBehavior() {
            guard anchorsTopEdgeOnResize, let window else {
                observedTopAnchorWindow = nil
                windowObserverBag.replace([])
                return
            }

            if observedTopAnchorWindow !== window {
                observedTopAnchorWindow = window
                let center = NotificationCenter.default
                let tokens = [
                    NSWindow.didBecomeKeyNotification,
                    NSWindow.didChangeScreenNotification
                ].map { name in
                    center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                        Task { @MainActor [weak self] in
                            self?.scheduleTopAnchorSyncIfNeeded()
                        }
                    }
                }
                windowObserverBag.replace(tokens)
            }
        }

        func scheduleTopAnchorSyncIfNeeded() {
            guard anchorsTopEdgeOnResize, !isTopAnchorSyncScheduled else { return }
            isTopAnchorSyncScheduled = true
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isTopAnchorSyncScheduled = false
                    guard self.anchorsTopEdgeOnResize,
                          let window = self.window,
                          window.isVisible else {
                        return
                    }

                    let rootRectInWindow = self.convert(self.bounds, to: nil)
                    guard let targetFrame = PopoverWindowFrameLayout.topAnchoredFrame(
                        currentFrame: window.frame,
                        contentLayoutRect: window.contentLayoutRect,
                        rootViewRectInWindow: rootRectInWindow,
                        visibleScreenFrame: window.screen?.visibleFrame
                    ) else {
                        return
                    }

                    window.setFrame(targetFrame, display: true, animate: false)
                    window.invalidateShadow()
                }
            }
        }
    }
}

private final class ObserverBag: @unchecked Sendable {
    private let lock = NSLock()
    private var observers: [NSObjectProtocol] = []

    func replace(_ newObservers: [NSObjectProtocol]) {
        lock.lock()
        let old = observers
        observers = newObservers
        lock.unlock()

        for observer in old {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    deinit {
        lock.lock()
        let remaining = observers
        observers = []
        lock.unlock()

        for observer in remaining {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

enum SidePanelTarget: Equatable {
    case provider(ProviderID)
    case mcpActivity(providerFilter: ProviderID?)
    case sourceControl(providerFilter: ProviderID?)
    case serviceStatus(ProviderID)

    var idString: String {
        switch self {
        case .provider(let providerID):
            return "provider:\(providerID.rawValue)"
        case .mcpActivity(let providerFilter):
            return "mcp:\(providerFilter?.rawValue ?? "all")"
        case .sourceControl(let providerFilter):
            return "source-control:\(providerFilter?.rawValue ?? "all")"
        case .serviceStatus(let providerID):
            return "service-status:\(providerID.rawValue)"
        }
    }
}

struct SidePanelRootView: View {
    let target: SidePanelTarget
    let store: UsageStore
    @Bindable var providerModel: ProviderDetailPanelModel
    @Bindable var mcpModel: MCPDetailPanelModel
    @Bindable var sourceControlModel: SourceControlDetailPanelModel
    let selectedConversationModel: String?
    let isConversationsPanelOpen: Bool
    let onHoverChanged: (Bool) -> Void
    let onHeightChanged: (CGFloat) -> Void
    let onSelectModelForConversations: (ProviderID, String) -> Void
    let onOpenAllConversations: (ProviderID) -> Void

    var body: some View {
        Group {
            switch target {
            case .provider(let providerID):
                ProviderDetailPanelView(
                    store: store,
                    model: providerModel,
                    selectedConversationModel: selectedConversationModel,
                    isConversationsPanelOpen: isConversationsPanelOpen,
                    onHoverChanged: onHoverChanged,
                    onHeightChanged: onHeightChanged,
                    onSelectModelForConversations: { modelName in
                        onSelectModelForConversations(providerID, modelName)
                    },
                    onOpenAllConversations: {
                        onOpenAllConversations(providerID)
                    }
                )
                .id(target.idString)

            case .mcpActivity:
                MCPDetailPanelView(
                    store: store,
                    model: mcpModel,
                    onHoverChanged: onHoverChanged,
                    onHeightChanged: onHeightChanged
                )
                .id(target.idString)

            case .sourceControl:
                SourceControlDetailPanelView(
                    store: store,
                    model: sourceControlModel,
                    onHoverChanged: onHoverChanged,
                    onHeightChanged: onHeightChanged
                )
                .id(target.idString)

            case .serviceStatus(let providerID):
                ServiceStatusDetailPanelView(
                    providerID: providerID,
                    store: store,
                    onHoverChanged: onHoverChanged,
                    onHeightChanged: onHeightChanged
                )
                .id(target.idString)
            }
        }
        .environment(\.isInsideGlassPanel, true)
    }
}

/// Manages hover-intent timing, screen-clamped left positioning, and lifecycle cleanup
/// for the floating detail side panel (provider cost breakdown, Tools & MCP, Source Control, or Service Status).
@MainActor
@Observable
final class ProviderDetailPanelController {
    public private(set) var activeTarget: SidePanelTarget?
    public private(set) var isSecondaryPanelOpen = false
    public private(set) var selectedConversationModel: String?
    public private(set) var hoveredSourceControlRepoPath: String?

    public var activeProviderID: ProviderID? {
        if case .provider(let providerID) = activeTarget {
            return providerID
        }
        return nil
    }

    public var isMCPDetailActive: Bool {
        if case .mcpActivity = activeTarget {
            return true
        }
        return false
    }

    public var isSourceControlDetailActive: Bool {
        if case .sourceControl = activeTarget {
            return true
        }
        return false
    }

    public var activeServiceStatusProviderID: ProviderID? {
        if case .serviceStatus(let providerID) = activeTarget {
            return providerID
        }
        return nil
    }

    private let panelModel = ProviderDetailPanelModel()
    private let mcpPanelModel = MCPDetailPanelModel()
    private let sourceControlPanelModel = SourceControlDetailPanelModel()
    private let conversationsModel = ConversationsPanelModel()
    private let observerBag = ObserverBag()
    private weak var parentWindow: NSWindow?
    private weak var boundStore: UsageStore?
    private var panel: NonActivatingSidePanel?
    private var hostingView: NSHostingView<SidePanelRootView>?
    private var secondaryPanel: NonActivatingSidePanel?
    private var secondaryHostingView: NSHostingView<ProviderConversationsPanelView>?
    private var cardFramesInPopover: [ProviderID: CGRect] = [:]
    private var mcpCardFrameInPopover: CGRect?
    private var sourceControlCardFrameInPopover: CGRect?
    private var serviceStatusCardFrameInPopover: CGRect?
    private var panelHeight: CGFloat = 320
    private var secondaryPanelHeight: CGFloat = 320
    private var heightCache: [String: CGFloat] = [:]
    private var hoveredTarget: SidePanelTarget?
    private var isHoveringPanel = false
    private var isHoveringSecondaryPanel = false
    private var hoverOpenTask: Task<Void, Never>?
    private var dismissTask: Task<Void, Never>?
    private var isPrimaryRepositionScheduled = false
    private var isSecondaryRepositionScheduled = false

    func attach(parentWindow: NSWindow?) {
        guard self.parentWindow !== parentWindow else { return }
        self.parentWindow = parentWindow

        guard let parentWindow else {
            observerBag.replace([])
            dismissImmediately()
            return
        }

        let center = NotificationCenter.default
        let namesAndObjects: [(Notification.Name, AnyObject?)] = [
            (NSWindow.willCloseNotification, parentWindow),
            (NSWindow.didResignKeyNotification, parentWindow),
            (NSApplication.didHideNotification, nil),
            (NSApplication.didResignActiveNotification, nil)
        ]

        var tokens = namesAndObjects.map { name, object in
            center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.dismissImmediately()
                }
            }
        }

        let occlusionToken = center.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: parentWindow,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let win = self.parentWindow, !win.isVisible else { return }
                self.dismissImmediately()
            }
        }
        tokens.append(occlusionToken)
        observerBag.replace(tokens)
    }

    func updateCardFrames(_ frames: [ProviderID: CGRect]) {
        cardFramesInPopover = frames
        if activeProviderID != nil, panel?.isVisible == true {
            scheduleRepositionPanel()
        }
    }

    func updateMCPCardFrame(_ frame: CGRect?) {
        mcpCardFrameInPopover = frame
        if isMCPDetailActive, panel?.isVisible == true {
            scheduleRepositionPanel()
        }
    }

    func updateSourceControlCardFrame(_ frame: CGRect?) {
        sourceControlCardFrameInPopover = frame
        if isSourceControlDetailActive, panel?.isVisible == true {
            scheduleRepositionPanel()
        }
    }

    func updateServiceStatusCardFrame(_ frame: CGRect?) {
        serviceStatusCardFrameInPopover = frame
        if activeServiceStatusProviderID != nil, panel?.isVisible == true {
            scheduleRepositionPanel()
        }
    }

    func pruneIfHidden(
        visibleIDs: [ProviderID],
        showsMCPCard: Bool,
        showsSourceControlCard: Bool = false,
        activeServiceStatusFilterID: ProviderID? = nil
    ) {
        switch activeTarget {
        case .provider(let providerID):
            if !visibleIDs.contains(providerID) {
                dismissImmediately()
            }
        case .mcpActivity:
            if !showsMCPCard {
                dismissImmediately()
            }
        case .sourceControl:
            if !showsSourceControlCard {
                dismissImmediately()
            }
        case .serviceStatus(let providerID):
            if activeServiceStatusFilterID != providerID {
                dismissImmediately()
            }
        case .none:
            break
        }
    }

    func cardHoverChanged(providerID: ProviderID, isHovering: Bool, store: UsageStore) {
        targetHoverChanged(.provider(providerID), isHovering: isHovering, store: store)
    }

    func mcpHoverChanged(isHovering: Bool, providerFilter: ProviderID?, store: UsageStore) {
        targetHoverChanged(.mcpActivity(providerFilter: providerFilter), isHovering: isHovering, store: store)
    }

    func sourceControlHoverChanged(isHovering: Bool, providerFilter: ProviderID?, store: UsageStore) {
        if !isHovering {
            hoveredSourceControlRepoPath = nil
        }
        targetHoverChanged(.sourceControl(providerFilter: providerFilter), isHovering: isHovering, store: store)
    }

    func sourceControlRepoHoverChanged(repoPath: String?, providerFilter: ProviderID?, store: UsageStore) {
        if let repoPath {
            hoveredSourceControlRepoPath = repoPath
            sourceControlPanelModel.configure(repoPath: repoPath, providerFilter: providerFilter)
            targetHoverChanged(.sourceControl(providerFilter: providerFilter), isHovering: true, store: store)
        } else {
            hoveredSourceControlRepoPath = nil
        }
    }

    func serviceStatusHoverChanged(providerID: ProviderID, isHovering: Bool, store: UsageStore) {
        targetHoverChanged(.serviceStatus(providerID), isHovering: isHovering, store: store)
    }

    private func targetHoverChanged(_ target: SidePanelTarget, isHovering: Bool, store: UsageStore) {
        boundStore = store

        if isHovering {
            dismissTask?.cancel()
            dismissTask = nil
            hoveredTarget = target

            if activeTarget == target, panel?.isVisible == true {
                repositionPanel()
                return
            }

            hoverOpenTask?.cancel()
            let delayNanoseconds: UInt64 = (activeTarget == nil) ? 110_000_000 : 60_000_000
            hoverOpenTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: delayNanoseconds)
                guard !Task.isCancelled, let self else { return }
                guard self.hoveredTarget == target else { return }
                self.showPanel(for: target, store: store)
            }
        } else if hoveredTarget == target {
            hoveredTarget = nil
            hoverOpenTask?.cancel()
            hoverOpenTask = nil
            scheduleDismissIfNeeded()
        }
    }

    func panelHoverChanged(_ isHovering: Bool) {
        isHoveringPanel = isHovering
        if isHovering {
            dismissTask?.cancel()
            dismissTask = nil
        } else {
            scheduleDismissIfNeeded()
        }
    }

    func secondaryPanelHoverChanged(_ isHovering: Bool) {
        isHoveringSecondaryPanel = isHovering
        if isHovering {
            dismissTask?.cancel()
            dismissTask = nil
        } else {
            scheduleDismissIfNeeded()
        }
    }

    func updatePanelHeight(_ height: CGFloat, for target: SidePanelTarget) {
        guard height > 1 else { return }
        let clamped = min(maxPanelHeight(for: target), max(120, height))
        heightCache[target.idString] = clamped
        guard activeTarget == target else { return }
        let heightChanged = abs(panelHeight - clamped) > 0.5
        panelHeight = clamped
        if let panel,
           (heightChanged || abs(panel.frame.height - clamped) > 0.5) {
            scheduleRepositionPanel()
        }
    }

    func updateSecondaryPanelHeight(_ height: CGFloat) {
        guard height > 1 else { return }
        let clamped = min(ProviderConversationsPanelView.maxPanelHeight, max(150, height))
        let heightChanged = abs(secondaryPanelHeight - clamped) > 0.5
        secondaryPanelHeight = clamped
        if isSecondaryPanelOpen,
           let secondaryPanel,
           (heightChanged || abs(secondaryPanel.frame.height - clamped) > 0.5) {
            scheduleRepositionSecondaryPanel()
        }
    }

    func dismissSecondaryPanel() {
        isSecondaryRepositionScheduled = false
        isHoveringSecondaryPanel = false
        isSecondaryPanelOpen = false
        selectedConversationModel = nil
        conversationsModel.configure(providerID: nil, modelFilter: nil)
        detachPanel(secondaryPanel)
        secondaryPanel = nil
        secondaryHostingView = nil
        refreshPrimaryRootView()
    }

    func dismissImmediately() {
        isPrimaryRepositionScheduled = false
        isSecondaryRepositionScheduled = false
        hoverOpenTask?.cancel()
        hoverOpenTask = nil
        dismissTask?.cancel()
        dismissTask = nil
        hoveredTarget = nil
        isHoveringPanel = false
        isHoveringSecondaryPanel = false
        isSecondaryPanelOpen = false
        selectedConversationModel = nil
        hoveredSourceControlRepoPath = nil
        activeTarget = nil
        panelModel.setProvider(nil)
        mcpPanelModel.resetTransientState()
        sourceControlPanelModel.reset()
        conversationsModel.configure(providerID: nil, modelFilter: nil)

        detachPanel(secondaryPanel)
        secondaryPanel = nil
        secondaryHostingView = nil

        detachPanel(panel)
        panel = nil
        hostingView = nil
    }

    private func scheduleDismissIfNeeded() {
        guard hoveredTarget == nil && !isHoveringPanel && !isHoveringSecondaryPanel else { return }
        dismissTask?.cancel()
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled, let self else { return }
            guard self.hoveredTarget == nil && !self.isHoveringPanel && !self.isHoveringSecondaryPanel else {
                return
            }

            let mouseLocation = NSEvent.mouseLocation
            let insidePrimary = self.panel.map {
                $0.isVisible && $0.frame.insetBy(dx: -12, dy: -4).contains(mouseLocation)
            } ?? false
            let insideSecondary = self.secondaryPanel.map {
                $0.isVisible && $0.frame.insetBy(dx: -12, dy: -4).contains(mouseLocation)
            } ?? false

            if insidePrimary || insideSecondary {
                // Re-arm once so a missed hover-exit callback during a layout resize cannot leave panels stuck open.
                self.scheduleDismissIfNeeded()
                return
            }

            self.dismissImmediately()
        }
    }

    func openConversations(for providerID: ProviderID, modelFilter: String?, store: UsageStore) {
        guard let parentWindow, parentWindow.isVisible else { return }
        boundStore = store

        let normalizedFilter = modelFilter?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedFilter = (normalizedFilter?.isEmpty == false) ? normalizedFilter : nil

        let sameFilterAlreadyOpen = isSecondaryPanelOpen
            && conversationsModel.providerID == providerID
            && conversationsModel.selectedModelFilter?.lowercased() == resolvedFilter?.lowercased()
            && (conversationsModel.selectedModelFilter == nil) == (resolvedFilter == nil)

        if sameFilterAlreadyOpen {
            dismissSecondaryPanel()
            return
        }

        conversationsModel.configure(providerID: providerID, modelFilter: resolvedFilter)
        selectedConversationModel = resolvedFilter
        isSecondaryPanelOpen = true
        refreshPrimaryRootView()

        Task { @MainActor in
            await store.loadConversationsIfNeeded(for: providerID)
        }

        let secondaryRoot = ProviderConversationsPanelView(
            store: store,
            model: conversationsModel,
            onHoverChanged: { [weak self] hovering in
                self?.secondaryPanelHoverChanged(hovering)
            },
            onHeightChanged: { [weak self] height in
                self?.updateSecondaryPanelHeight(height)
            },
            onClose: { [weak self] in
                self?.dismissSecondaryPanel()
            },
            onFilterChanged: { [weak self] nextFilter in
                guard let self else { return }
                self.selectedConversationModel = nextFilter
                self.refreshPrimaryRootView()
            }
        )

        let targetPanel: NonActivatingSidePanel
        if let existingPanel = secondaryPanel, let existingHosting = secondaryHostingView {
            existingHosting.rootView = secondaryRoot
            targetPanel = existingPanel
        } else {
            let initialRect = NSRect(
                x: 0,
                y: 0,
                width: ProviderConversationsPanelView.panelWidth,
                height: secondaryPanelHeight
            )
            let createdPanel = NonActivatingSidePanel(contentRect: initialRect)
            createdPanel.resolveFrameOrigin = { [weak self] size in
                self?.resolvedSecondaryPanelOrigin(for: size)
            }
            let createdHosting = NSHostingView(rootView: secondaryRoot)
            installHostingView(createdHosting, into: createdPanel, initialRect: initialRect)
            self.secondaryPanel = createdPanel
            self.secondaryHostingView = createdHosting
            targetPanel = createdPanel
        }

        repositionSecondaryPanel()
        presentPanel(targetPanel, relativeTo: parentWindow)
    }

    private func showPanel(for target: SidePanelTarget, store: UsageStore) {
        guard let parentWindow, parentWindow.isVisible else { return }
        boundStore = store

        let switchedTarget = activeTarget != target
        if switchedTarget {
            dismissSecondaryPanel()
        }

        switch target {
        case .provider(let providerID):
            mcpPanelModel.configure(providerFilter: nil)
            sourceControlPanelModel.configure(repoPath: nil, providerFilter: nil)
            if switchedTarget || panelModel.providerID != providerID {
                panelModel.setProvider(providerID)
                if let cost = store.costSnapshot(for: providerID),
                   cost.resolvedTotalCostUSD == nil,
                   cost.resolvedTotalTokens > 0 {
                    panelModel.metricMode = .tokens
                }
                Task { @MainActor in
                    await store.loadConversationsIfNeeded(for: providerID)
                }
            }

        case .mcpActivity(let providerFilter):
            panelModel.setProvider(nil)
            sourceControlPanelModel.configure(repoPath: nil, providerFilter: nil)
            mcpPanelModel.configure(providerFilter: providerFilter)

        case .sourceControl(let providerFilter):
            panelModel.setProvider(nil)
            mcpPanelModel.configure(providerFilter: nil)
            sourceControlPanelModel.configure(repoPath: hoveredSourceControlRepoPath, providerFilter: providerFilter)

        case .serviceStatus:
            panelModel.setProvider(nil)
            mcpPanelModel.configure(providerFilter: nil)
            sourceControlPanelModel.configure(repoPath: nil, providerFilter: nil)
        }

        activeTarget = target
        if switchedTarget || panel == nil {
            panelHeight = heightCache[target.idString] ?? defaultHeight(for: target)
        }

        let rootView = makePrimaryRootView(for: target, store: store)
        let targetWidth = panelWidth(for: target)

        let sidePanel: NonActivatingSidePanel
        if let existingPanel = panel, let existingHosting = hostingView {
            existingHosting.rootView = rootView
            sidePanel = existingPanel
        } else {
            let initialRect = NSRect(
                x: 0,
                y: 0,
                width: targetWidth,
                height: panelHeight
            )
            let createdPanel = NonActivatingSidePanel(contentRect: initialRect)
            createdPanel.resolveFrameOrigin = { [weak self] size in
                self?.resolvedPrimaryPanelOrigin(for: size)
            }
            createdPanel.onDidResize = { [weak self] _ in
                guard let self, self.isSecondaryPanelOpen, self.secondaryPanel?.isVisible == true else { return }
                self.repositionSecondaryPanel()
            }
            let createdHosting = NSHostingView(rootView: rootView)
            installHostingView(createdHosting, into: createdPanel, initialRect: initialRect)
            self.panel = createdPanel
            self.hostingView = createdHosting
            sidePanel = createdPanel
        }

        repositionPanel()
        presentPanel(sidePanel, relativeTo: parentWindow)
    }

    private func installHostingView<V: View>(
        _ hostingView: NSHostingView<V>,
        into sidePanel: NonActivatingSidePanel,
        initialRect: NSRect
    ) {
        // Prevent AppKit/SwiftUI from resizing the panel via Auto Layout constraints on macOS 26 NSGlassEffectView.
        hostingView.sizingOptions = []
        hostingView.frame = NSRect(origin: .zero, size: initialRect.size)
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        if #available(macOS 26.0, *) {
            let glassView = NSGlassEffectView(frame: NSRect(origin: .zero, size: initialRect.size))
            glassView.style = .regular
            glassView.cornerRadius = DS.Radius.panel
            glassView.autoresizingMask = [.width, .height]
            glassView.contentView = hostingView
            sidePanel.contentView = glassView
        } else {
            sidePanel.contentView = hostingView
        }
    }

    private func presentPanel(_ targetPanel: NonActivatingSidePanel, relativeTo parentWindow: NSWindow) {
        let wasVisible = targetPanel.isVisible
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !wasVisible {
            targetPanel.alphaValue = reduceMotion ? 1 : 0
        }

        if targetPanel.parent !== parentWindow {
            targetPanel.parent?.removeChildWindow(targetPanel)
            parentWindow.addChildWindow(targetPanel, ordered: .above)
        }
        targetPanel.level = parentWindow.level
        targetPanel.orderFrontRegardless()
        targetPanel.invalidateShadow()

        if !wasVisible && !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                targetPanel.animator().alphaValue = 1
            }
        }
    }

    private func detachPanel(_ targetPanel: NonActivatingSidePanel?) {
        guard let targetPanel else { return }
        targetPanel.resolveFrameOrigin = nil
        targetPanel.onDidResize = nil
        targetPanel.parent?.removeChildWindow(targetPanel)
        targetPanel.orderOut(nil)
        if #available(macOS 26.0, *),
           let glassView = targetPanel.contentView as? NSGlassEffectView {
            glassView.contentView = nil
        }
        targetPanel.contentView = nil
    }

    private func panelWidth(for target: SidePanelTarget?) -> CGFloat {
        switch target {
        case .sourceControl:
            return SourceControlDetailPanelView.panelWidth
        case .mcpActivity:
            return MCPDetailPanelView.panelWidth
        case .serviceStatus:
            return ServiceStatusDetailPanelView.panelWidth
        case .provider, .none:
            return ProviderDetailPanelView.panelWidth
        }
    }

    private func maxPanelHeight(for target: SidePanelTarget?) -> CGFloat {
        switch target {
        case .serviceStatus:
            return ServiceStatusDetailPanelView.maxPanelHeight
        case .mcpActivity:
            return MCPDetailPanelView.maxPanelHeight
        case .sourceControl:
            return SourceControlDetailPanelView.maxPanelHeight
        case .provider, .none:
            return ProviderDetailPanelView.maxPanelHeight
        }
    }

    private func defaultHeight(for target: SidePanelTarget) -> CGFloat {
        switch target {
        case .serviceStatus:
            return 200
        case .provider:
            return 240
        case .mcpActivity:
            return 260
        case .sourceControl:
            return 280
        }
    }

    private func makePrimaryRootView(for target: SidePanelTarget, store: UsageStore) -> SidePanelRootView {
        SidePanelRootView(
            target: target,
            store: store,
            providerModel: panelModel,
            mcpModel: mcpPanelModel,
            sourceControlModel: sourceControlPanelModel,
            selectedConversationModel: selectedConversationModel,
            isConversationsPanelOpen: isSecondaryPanelOpen,
            onHoverChanged: { [weak self] hovering in
                self?.panelHoverChanged(hovering)
            },
            onHeightChanged: { [weak self] height in
                self?.updatePanelHeight(height, for: target)
            },
            onSelectModelForConversations: { [weak self] providerID, modelName in
                self?.openConversations(for: providerID, modelFilter: modelName, store: store)
            },
            onOpenAllConversations: { [weak self] providerID in
                self?.openConversations(for: providerID, modelFilter: nil, store: store)
            }
        )
    }

    private func refreshPrimaryRootView() {
        guard let activeTarget, let boundStore, let hostingView else { return }
        hostingView.rootView = makePrimaryRootView(for: activeTarget, store: boundStore)
    }

    var currentScreenVisibleHeight: CGFloat? {
        parentWindow?.screen?.visibleFrame.height
    }

    private func resolvedPrimaryPanelOrigin(for size: NSSize) -> NSPoint? {
        guard let parentWindow else { return nil }

        let panelWidth = size.width
        let resolvedHeight = size.height
        let gap: CGFloat = 10
        let margin: CGFloat = 12

        let screen = parentWindow.screen ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let parentFrame = parentWindow.frame

        let leftCandidateX = parentFrame.minX - gap - panelWidth
        let panelX: CGFloat
        if leftCandidateX >= visibleFrame.minX + margin {
            panelX = leftCandidateX
        } else {
            let rightCandidateX = parentFrame.maxX + gap
            panelX = min(rightCandidateX, visibleFrame.maxX - panelWidth - margin)
        }

        let contentTopScreenY: CGFloat
        let contentHeight: CGFloat
        if let contentView = parentWindow.contentView {
            let contentInWindow = contentView.convert(contentView.bounds, to: nil)
            let contentScreenRect = parentWindow.convertToScreen(contentInWindow)
            contentTopScreenY = contentScreenRect.maxY
            contentHeight = contentScreenRect.height
        } else {
            let contentScreenRect = parentWindow.convertToScreen(parentWindow.contentLayoutRect)
            contentTopScreenY = contentScreenRect.maxY
            contentHeight = contentScreenRect.height
        }

        let rawCardMinY: CGFloat?
        switch activeTarget {
        case .provider(let id):
            rawCardMinY = cardFramesInPopover[id]?.minY
        case .mcpActivity(let providerFilter):
            rawCardMinY = mcpCardFrameInPopover?.minY ?? providerFilter.flatMap { cardFramesInPopover[$0]?.minY }
        case .sourceControl(let providerFilter):
            rawCardMinY = sourceControlCardFrameInPopover?.minY ?? providerFilter.flatMap { cardFramesInPopover[$0]?.minY }
        case .serviceStatus:
            rawCardMinY = serviceStatusCardFrameInPopover?.minY
        case .none:
            rawCardMinY = nil
        }

        let defaultCardMinY: CGFloat = {
            if case .serviceStatus = activeTarget {
                return max(48, contentHeight - 56)
            }
            return 48
        }()
        let cardMinY = min(max(0, contentHeight - 32), max(0, rawCardMinY ?? defaultCardMinY))
        let cardTopScreenY = contentTopScreenY - cardMinY
        let desiredY = cardTopScreenY - resolvedHeight

        let minY = visibleFrame.minY + margin
        let maxY = max(minY, visibleFrame.maxY - resolvedHeight - margin)
        let clampedY = min(maxY, max(minY, desiredY))

        return NSPoint(x: round(panelX), y: round(clampedY))
    }

    private func resolvedSecondaryPanelOrigin(for size: NSSize) -> NSPoint? {
        guard let parentWindow, let primaryPanel = panel else { return nil }

        let panelWidth = size.width
        let resolvedHeight = size.height
        let gap: CGFloat = 10
        let margin: CGFloat = 12

        let screen = parentWindow.screen ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let primaryFrame = primaryPanel.frame
        let parentFrame = parentWindow.frame

        let leftOfPrimaryX = primaryFrame.minX - gap - panelWidth
        let panelX: CGFloat
        if primaryFrame.minX < parentFrame.minX, leftOfPrimaryX >= visibleFrame.minX + margin {
            panelX = leftOfPrimaryX
        } else if primaryFrame.maxX > parentFrame.maxX,
                  primaryFrame.maxX + gap + panelWidth <= visibleFrame.maxX - margin {
            panelX = primaryFrame.maxX + gap
        } else if parentFrame.maxX + gap + panelWidth <= visibleFrame.maxX - margin {
            panelX = parentFrame.maxX + gap
        } else {
            panelX = max(visibleFrame.minX + margin, leftOfPrimaryX)
        }

        let desiredY = primaryFrame.maxY - resolvedHeight
        let minY = visibleFrame.minY + margin
        let maxY = max(minY, visibleFrame.maxY - resolvedHeight - margin)
        let clampedY = min(maxY, max(minY, desiredY))

        return NSPoint(x: round(panelX), y: round(clampedY))
    }

    private func scheduleRepositionPanel() {
        guard !isPrimaryRepositionScheduled else { return }
        isPrimaryRepositionScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isPrimaryRepositionScheduled = false
            guard self.activeTarget != nil, self.panel != nil else { return }
            self.repositionPanel()
        }
    }

    private func scheduleRepositionSecondaryPanel() {
        guard !isSecondaryRepositionScheduled else { return }
        isSecondaryRepositionScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isSecondaryRepositionScheduled = false
            guard self.isSecondaryPanelOpen, self.secondaryPanel != nil else { return }
            self.repositionSecondaryPanel()
        }
    }

    private func repositionPanel() {
        guard let panel else { return }

        let panelWidth = panelWidth(for: activeTarget)
        let resolvedHeight = min(maxPanelHeight(for: activeTarget), max(120, panelHeight))
        let targetSize = NSSize(width: panelWidth, height: round(resolvedHeight))
        guard let origin = resolvedPrimaryPanelOrigin(for: targetSize) else { return }

        applyFrameIfChanged(NSRect(origin: origin, size: targetSize), to: panel)

        if isSecondaryPanelOpen, secondaryPanel?.isVisible == true {
            repositionSecondaryPanel()
        }
    }

    private func repositionSecondaryPanel() {
        guard let secondaryPanel else { return }

        let panelWidth = ProviderConversationsPanelView.panelWidth
        let resolvedHeight = min(ProviderConversationsPanelView.maxPanelHeight, max(150, secondaryPanelHeight))
        let targetSize = NSSize(width: panelWidth, height: round(resolvedHeight))
        guard let origin = resolvedSecondaryPanelOrigin(for: targetSize) else { return }

        applyFrameIfChanged(NSRect(origin: origin, size: targetSize), to: secondaryPanel)
    }

    private func applyFrameIfChanged(_ targetFrame: NSRect, to targetPanel: NSPanel) {
        let current = targetPanel.frame
        let sizeChanged = abs(current.size.width - targetFrame.size.width) > 0.5 ||
            abs(current.size.height - targetFrame.size.height) > 0.5
        if abs(current.origin.x - targetFrame.origin.x) > 0.5 ||
            abs(current.origin.y - targetFrame.origin.y) > 0.5 ||
            sizeChanged {
            targetPanel.setFrame(targetFrame, display: true)
            if sizeChanged {
                targetPanel.invalidateShadow()
            }
        }
    }
}
