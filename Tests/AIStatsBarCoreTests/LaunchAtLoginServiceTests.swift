import Foundation
import os
import XCTest
@testable import AIStatsBarCore

private final class MockLaunchAtLoginBackend: LaunchAtLoginBackend {
    struct State: Sendable {
        var isRunningFromAppBundle: Bool
        var status: LaunchAtLoginSystemStatus
        var registerError: Error?
        var unregisterError: Error?
        var registerCallCount: Int = 0
        var unregisterCallCount: Int = 0
        var openSettingsCallCount: Int = 0
        var nextStatusAfterRegister: LaunchAtLoginSystemStatus?
    }

    private let state: OSAllocatedUnfairLock<State>

    init(
        isRunningFromAppBundle: Bool = true,
        status: LaunchAtLoginSystemStatus = .notRegistered,
        registerError: Error? = nil,
        unregisterError: Error? = nil,
        nextStatusAfterRegister: LaunchAtLoginSystemStatus? = .enabled
    ) {
        self.state = OSAllocatedUnfairLock(
            initialState: State(
                isRunningFromAppBundle: isRunningFromAppBundle,
                status: status,
                registerError: registerError,
                unregisterError: unregisterError,
                nextStatusAfterRegister: nextStatusAfterRegister
            )
        )
    }

    var isRunningFromAppBundle: Bool {
        state.withLock { $0.isRunningFromAppBundle }
    }

    var status: LaunchAtLoginSystemStatus {
        state.withLock { $0.status }
    }

    var registerCallCount: Int {
        state.withLock { $0.registerCallCount }
    }

    var unregisterCallCount: Int {
        state.withLock { $0.unregisterCallCount }
    }

    func register() throws {
        try state.withLock { s in
            s.registerCallCount += 1
            if let error = s.registerError {
                throw error
            }
            if let nextStatus = s.nextStatusAfterRegister {
                s.status = nextStatus
            } else {
                s.status = .enabled
            }
        }
    }

    func unregister() throws {
        try state.withLock { s in
            s.unregisterCallCount += 1
            if let error = s.unregisterError {
                throw error
            }
            s.status = .notRegistered
        }
    }

    func openSystemSettingsLoginItems() {
        state.withLock { $0.openSettingsCallCount += 1 }
    }
}

final class LaunchAtLoginServiceTests: XCTestCase {
    private func makeDefaults(suiteName: String) throws -> UserDefaults {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    @MainActor
    func testDefaultsToDisabledAndDoesNotRegisterOnFirstLaunch() async throws {
        let suite = "LaunchAtLoginTests-\(UUID().uuidString)"
        let defaults = try makeDefaults(suiteName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let backend = MockLaunchAtLoginBackend(isRunningFromAppBundle: true, status: .notRegistered)
        let service = LaunchAtLoginService(defaults: defaults, backend: backend)

        XCTAssertFalse(service.storedPreference)

        let result = service.syncAtLaunch()
        XCTAssertEqual(result.isEnabled, false)
        XCTAssertEqual(result.systemStatus, .notRegistered)
        XCTAssertNil(result.errorMessage)
        XCTAssertEqual(backend.registerCallCount, 0)
    }

    @MainActor
    func testEnablingRegistersPersistsTrueAndStaysEnabledOnRelaunch() async throws {
        let suite = "LaunchAtLoginTests-\(UUID().uuidString)"
        let defaults = try makeDefaults(suiteName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let backend = MockLaunchAtLoginBackend(isRunningFromAppBundle: true, status: .notRegistered)
        let service = LaunchAtLoginService(defaults: defaults, backend: backend)

        let enabled = service.setEnabled(true)
        XCTAssertEqual(enabled.isEnabled, true)
        XCTAssertEqual(enabled.systemStatus, .enabled)
        XCTAssertNil(enabled.errorMessage)
        XCTAssertEqual(backend.registerCallCount, 1)
        XCTAssertTrue(service.storedPreference)

        let relaunchService = LaunchAtLoginService(defaults: defaults, backend: backend)
        let relaunchResult = relaunchService.syncAtLaunch()
        XCTAssertEqual(relaunchResult.isEnabled, true)
        XCTAssertEqual(relaunchResult.systemStatus, .enabled)
        XCTAssertEqual(backend.registerCallCount, 1)
    }

    @MainActor
    func testDisablingPersistsFalseUnregistersAndStaysOffOnNextLaunch() async throws {
        let suite = "LaunchAtLoginTests-\(UUID().uuidString)"
        let defaults = try makeDefaults(suiteName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let backend = MockLaunchAtLoginBackend(isRunningFromAppBundle: true, status: .enabled)
        let service = LaunchAtLoginService(defaults: defaults, backend: backend)

        let disabled = service.setEnabled(false)
        XCTAssertEqual(disabled.isEnabled, false)
        XCTAssertEqual(disabled.systemStatus, .notRegistered)
        XCTAssertNil(disabled.errorMessage)
        XCTAssertEqual(backend.unregisterCallCount, 1)
        XCTAssertFalse(service.storedPreference)

        let relaunchService = LaunchAtLoginService(defaults: defaults, backend: backend)
        let relaunchResult = relaunchService.syncAtLaunch()
        XCTAssertEqual(relaunchResult.isEnabled, false)
        XCTAssertEqual(relaunchResult.systemStatus, .notRegistered)
        XCTAssertEqual(backend.registerCallCount, 0)
    }

    @MainActor
    func testUnbundledRunPreservesDefaultOptInPreferenceAsUnavailable() async throws {
        let suite = "LaunchAtLoginTests-\(UUID().uuidString)"
        let defaults = try makeDefaults(suiteName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let backend = MockLaunchAtLoginBackend(isRunningFromAppBundle: false, status: .unavailable)
        let service = LaunchAtLoginService(defaults: defaults, backend: backend)

        let result = service.syncAtLaunch()
        XCTAssertEqual(result.isEnabled, false)
        XCTAssertEqual(result.systemStatus, .unavailable)
        XCTAssertNil(result.errorMessage)
        XCTAssertEqual(backend.registerCallCount, 0)
    }

    @MainActor
    func testRequiresApprovalStatusKeepsToggleEnabledWithoutError() async throws {
        let suite = "LaunchAtLoginTests-\(UUID().uuidString)"
        let defaults = try makeDefaults(suiteName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let backend = MockLaunchAtLoginBackend(
            isRunningFromAppBundle: true,
            status: .notRegistered,
            nextStatusAfterRegister: .requiresApproval
        )
        let service = LaunchAtLoginService(defaults: defaults, backend: backend)

        let result = service.setEnabled(true)
        XCTAssertEqual(result.isEnabled, true)
        XCTAssertEqual(result.systemStatus, .requiresApproval)
        XCTAssertNil(result.errorMessage)
    }

    @MainActor
    func testRegistrationFailureSurfacesErrorAndReflectsSystemStatus() async throws {
        let suite = "LaunchAtLoginTests-\(UUID().uuidString)"
        let defaults = try makeDefaults(suiteName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let failure = NSError(
            domain: "TestError",
            code: 42,
            userInfo: [NSLocalizedDescriptionKey: "Operation not permitted"]
        )
        let backend = MockLaunchAtLoginBackend(
            isRunningFromAppBundle: true,
            status: .notRegistered,
            registerError: failure
        )
        let service = LaunchAtLoginService(defaults: defaults, backend: backend)

        let result = service.setEnabled(true)
        XCTAssertEqual(result.isEnabled, false)
        XCTAssertEqual(result.systemStatus, .notRegistered)
        XCTAssertEqual(result.errorMessage, "Operation not permitted")
        XCTAssertFalse(service.storedPreference)
    }
}
