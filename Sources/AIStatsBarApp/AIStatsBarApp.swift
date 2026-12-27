import AppKit
import SwiftUI
import AIStatsBarCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
#if DEBUG
        if let flagIndex = CommandLine.arguments.firstIndex(of: "--render-showcase"),
           flagIndex + 1 < CommandLine.arguments.count {
            let outputDir = CommandLine.arguments[flagIndex + 1]
            NSApp.setActivationPolicy(.prohibited)
            Task { @MainActor in
                do {
                    try ShowcaseRenderer.renderAll(to: URL(fileURLWithPath: outputDir, isDirectory: true))
                    Foundation.exit(0)
                } catch {
                    fputs("Showcase render failed: \(error)\n", stderr)
                    Foundation.exit(1)
                }
            }
            return
        }
#endif
        NSApp.setActivationPolicy(.accessory)
        URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0)
    }
}

@main
struct AIStatsBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store: UsageStore = {
#if DEBUG
        if CommandLine.arguments.contains("--render-showcase") {
            let suite = "com.umikabu.aistatsbar.showcase.boot"
            let defaults = UserDefaults(suiteName: suite) ?? .standard
            defaults.removePersistentDomain(forName: suite)
            let demoStore = UsageStore(adapters: [], defaults: defaults)
            demoStore.isShowcaseMode = true
            return demoStore
        }
#endif
        return UsageStore()
    }()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(store: store)
        } label: {
            MenuBarLabelContent(
                presentation: store.menuBarPresentation,
                iconStyle: store.menuBarIconStyle
            )
            .task {
                store.start()
#if DEBUG
                if store.isShowcaseMode { return }
#endif
                await OnboardingWindow.showIfNeeded(store: store)
            }
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarLabelContent: View {
    let presentation: MenuBarPresentation
    let iconStyle: MenuBarIconStyle

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if presentation.isMultiProvider {
            Image(nsImage: MenuBarIconRenderer.multiProviderStripImage(
                items: presentation.multiProviderItems,
                iconStyle: iconStyle,
                contextLabelText: presentation.contextLabelText,
                colorScheme: colorScheme
            ))
            .accessibilityLabel(presentation.labelText ?? "AIStatsBar")
        } else {
            HStack(spacing: 4) {
                Image(nsImage: renderedImage)
                if let labelText = presentation.labelText {
                    Text(labelText)
                        .monospacedDigit()
                }
            }
        }
    }

    private var renderedImage: NSImage {
        switch iconStyle {
        case .concentricRing:
            return concentricRingImage
        case .providerLogo:
            guard let providerID = presentation.providerID else {
                return concentricRingImage
            }
            return MenuBarIconRenderer.brandTemplateImage(for: providerID, size: 16)
        case .logoAndRing:
            guard let providerID = presentation.providerID else {
                return concentricRingImage
            }
            return MenuBarIconRenderer.combinedLogoAndRingImage(
                providerID: providerID,
                outerWeeklyRemaining: presentation.outerWeeklyRemainingPercent,
                innerShortTermRemaining: presentation.innerShortTermRemainingPercent,
                colorScheme: colorScheme
            )
        }
    }

    private var concentricRingImage: NSImage {
        MenuBarIconRenderer.concentricGaugeImage(
            outerWeeklyRemaining: presentation.outerWeeklyRemainingPercent,
            innerShortTermRemaining: presentation.innerShortTermRemainingPercent,
            size: 18,
            colorScheme: colorScheme
        )
    }
}
