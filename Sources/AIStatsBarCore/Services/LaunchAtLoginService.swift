import Foundation
import ServiceManagement

/// Normalized macOS Login Items status for AIStatsBar.
public enum LaunchAtLoginSystemStatus: Equatable, Sendable {
    case enabled
    case requiresApproval
    case notRegistered
    case unavailable
}

/// Outcome returned after syncing or toggling launch-at-login state.
public struct LaunchAtLoginSyncResult: Equatable, Sendable {
    public let isEnabled: Bool
    public let systemStatus: LaunchAtLoginSystemStatus
    public let errorMessage: String?

    public init(
        isEnabled: Bool,
        systemStatus: LaunchAtLoginSystemStatus,
        errorMessage: String?
    ) {
        self.isEnabled = isEnabled
        self.systemStatus = systemStatus
        self.errorMessage = errorMessage
    }
}

/// Abstraction over macOS ServiceManagement Login Items for testability.
public protocol LaunchAtLoginBackend: Sendable {
    var isRunningFromAppBundle: Bool { get }
    var status: LaunchAtLoginSystemStatus { get }
    func register() throws
    func unregister() throws
    func openSystemSettingsLoginItems()
}

/// Production backend backed by `SMAppService.mainApp`.
public struct SystemLaunchAtLoginBackend: LaunchAtLoginBackend {
    public init() {}

    public var isRunningFromAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    public var status: LaunchAtLoginSystemStatus {
        guard isRunningFromAppBundle else {
            return .unavailable
        }
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notRegistered:
            return .notRegistered
        case .notFound:
            return .unavailable
        @unknown default:
            return .notRegistered
        }
    }

    public func register() throws {
        guard isRunningFromAppBundle else {
            throw NSError(
                domain: "com.umikabu.aistatsbar.launchAtLogin",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey: "Launch at login requires running from AIStatsBar.app."
                ]
            )
        }
        try SMAppService.mainApp.register()
    }

    public func unregister() throws {
        try SMAppService.mainApp.unregister()
    }

    public func openSystemSettingsLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// Manages persisted user preference (default OFF, opt-in) and synchronization with macOS Login Items.
@MainActor
public final class LaunchAtLoginService {
    private let defaultsKey = "aistatsbar.launchAtLoginEnabled"
    private let defaults: UserDefaults
    private let backend: any LaunchAtLoginBackend

    public init(
        defaults: UserDefaults = .standard,
        backend: any LaunchAtLoginBackend = SystemLaunchAtLoginBackend()
    ) {
        self.defaults = defaults
        self.backend = backend
    }

    /// Stored preference, defaulting to `false` (strict user opt-in) when never explicitly configured.
    public var storedPreference: Bool {
        if defaults.object(forKey: defaultsKey) != nil {
            return defaults.bool(forKey: defaultsKey)
        }
        return false
    }

    /// Synchronizes Login Items registration at app startup according to `storedPreference`.
    public func syncAtLaunch() -> LaunchAtLoginSyncResult {
        let desired = storedPreference
        if defaults.object(forKey: defaultsKey) == nil {
            defaults.set(desired, forKey: defaultsKey)
        }

        guard backend.isRunningFromAppBundle else {
            return LaunchAtLoginSyncResult(
                isEnabled: desired,
                systemStatus: .unavailable,
                errorMessage: nil
            )
        }

        if desired {
            let current = backend.status
            if current == .enabled || current == .requiresApproval {
                return LaunchAtLoginSyncResult(
                    isEnabled: true,
                    systemStatus: current,
                    errorMessage: nil
                )
            }
            do {
                try backend.register()
                let updated = backend.status
                return LaunchAtLoginSyncResult(
                    isEnabled: isSystemActive(updated),
                    systemStatus: updated,
                    errorMessage: nil
                )
            } catch {
                let updated = backend.status
                return LaunchAtLoginSyncResult(
                    isEnabled: isSystemActive(updated),
                    systemStatus: updated,
                    errorMessage: error.localizedDescription
                )
            }
        } else {
            let current = backend.status
            if current == .enabled || current == .requiresApproval {
                do {
                    try backend.unregister()
                } catch {
                    let updated = backend.status
                    return LaunchAtLoginSyncResult(
                        isEnabled: isSystemActive(updated),
                        systemStatus: updated,
                        errorMessage: error.localizedDescription
                    )
                }
            }
            return LaunchAtLoginSyncResult(
                isEnabled: false,
                systemStatus: backend.status,
                errorMessage: nil
            )
        }
    }

    /// Updates preference and registers or unregisters the app as a macOS Login Item.
    public func setEnabled(_ enabled: Bool) -> LaunchAtLoginSyncResult {
        defaults.set(enabled, forKey: defaultsKey)

        guard backend.isRunningFromAppBundle else {
            return LaunchAtLoginSyncResult(
                isEnabled: enabled,
                systemStatus: .unavailable,
                errorMessage: nil
            )
        }

        if enabled {
            if backend.status != .enabled {
                do {
                    try backend.register()
                } catch {
                    let updated = backend.status
                    let active = isSystemActive(updated)
                    defaults.set(active, forKey: defaultsKey)
                    return LaunchAtLoginSyncResult(
                        isEnabled: active,
                        systemStatus: updated,
                        errorMessage: error.localizedDescription
                    )
                }
            }
            let updated = backend.status
            let active = isSystemActive(updated)
            return LaunchAtLoginSyncResult(
                isEnabled: active,
                systemStatus: updated,
                errorMessage: nil
            )
        } else {
            let current = backend.status
            if current == .enabled || current == .requiresApproval {
                do {
                    try backend.unregister()
                } catch {
                    let updated = backend.status
                    let active = isSystemActive(updated)
                    defaults.set(active, forKey: defaultsKey)
                    return LaunchAtLoginSyncResult(
                        isEnabled: active,
                        systemStatus: updated,
                        errorMessage: error.localizedDescription
                    )
                }
            }
            return LaunchAtLoginSyncResult(
                isEnabled: false,
                systemStatus: backend.status,
                errorMessage: nil
            )
        }
    }

    public func refreshSystemStatus() -> LaunchAtLoginSystemStatus {
        backend.status
    }

    public func openSystemSettingsLoginItems() {
        backend.openSystemSettingsLoginItems()
    }

    private func isSystemActive(_ status: LaunchAtLoginSystemStatus) -> Bool {
        status == .enabled || status == .requiresApproval
    }
}
