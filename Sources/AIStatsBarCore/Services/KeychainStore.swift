import Foundation
import os
import Security

public enum KeychainStoreError: Error, LocalizedError, Equatable, Sendable {
    case unexpectedStatus(OSStatus)
    case invalidUTF8Data
    case accessNotAllowed

    public var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error (\(status)): \(message)"
            }
            return "Keychain error (\(status))"
        case .invalidUTF8Data:
            return "Stored Keychain item could not be decoded as UTF-8."
        case .accessNotAllowed:
            return "Keychain access needed. Open Settings → Permissions to allow it."
        }
    }
}

/// Secure credential persistence contract.
public protocol SecretStoring: Sendable {
    func save(secret: String, forKey key: String) throws
    /// Never shows a system dialog, so it is safe to call in the background.
    func load(forKey key: String) throws -> String?
    /// May show the Keychain dialog and wait for the answer. Call only in response to a click.
    func loadAskingUser(forKey key: String) throws -> String?
    func delete(forKey key: String) throws
}

extension SecretStoring {
    public func loadAskingUser(forKey key: String) throws -> String? {
        try load(forKey: key)
    }
}

/// macOS Keychain-backed secret store (`kSecClassGenericPassword`).
public final class KeychainStore: SecretStoring {
    /// The dialog switch below is process-wide, so Keychain calls take turns.
    private static let accessLock = NSLock()

    private let service: String

    public init(service: String = "com.umikabu.aistatsbar.providers") {
        self.service = service
    }

    public func save(secret: String, forKey key: String) throws {
        Self.accessLock.lock()
        defer { Self.accessLock.unlock() }

        let data = Data(secret.utf8)
        let matchQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key
        ]

        let attributesToUpdate: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        // Atomically update existing item first so credentials are never lost on failure.
        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainStoreError.unexpectedStatus(updateStatus)
        }

        var addQuery = matchQuery
        addQuery[kSecValueData] = data
        addQuery[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainStoreError.unexpectedStatus(addStatus)
        }
    }

    public func load(forKey key: String) throws -> String? {
        try load(forKey: key, allowsDialog: false)
    }

    public func loadAskingUser(forKey key: String) throws -> String? {
        try load(forKey: key, allowsDialog: true)
    }

    private func load(forKey key: String, allowsDialog: Bool) throws -> String? {
        Self.accessLock.lock()
        defer { Self.accessLock.unlock() }

        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]

        var result: CFTypeRef?
        // The login keychain ignores kSecUseAuthenticationUI and LAContext; only this switch stops its dialog.
        if !allowsDialog { SecKeychainSetUserInteractionAllowed(false) }
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if !allowsDialog { SecKeychainSetUserInteractionAllowed(true) }
        if status == errSecItemNotFound {
            return nil
        }
        if [errSecAuthFailed, errSecInteractionNotAllowed, errSecUserCanceled].contains(status) {
            throw KeychainStoreError.accessNotAllowed
        }
        guard status == errSecSuccess else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
        guard let data = result as? Data, let decoded = String(data: data, encoding: .utf8) else {
            throw KeychainStoreError.invalidUTF8Data
        }
        return decoded
    }

    public func delete(forKey key: String) throws {
        Self.accessLock.lock()
        defer { Self.accessLock.unlock() }

        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
    }
}

/// Thread-safe in-memory secret store for unit tests.
public final class InMemorySecretStore: SecretStoring {
    private let lock = OSAllocatedUnfairLock(initialState: [String: String]())

    public init() {}

    public func save(secret: String, forKey key: String) throws {
        lock.withLock { $0[key] = secret }
    }

    public func load(forKey key: String) throws -> String? {
        lock.withLock { $0[key] }
    }

    public func delete(forKey key: String) throws {
        _ = lock.withLock { $0.removeValue(forKey: key) }
    }
}
