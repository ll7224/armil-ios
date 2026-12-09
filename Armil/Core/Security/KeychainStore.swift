import Foundation
import Security

public struct StoredCredentials: Codable, Equatable, Sendable {
    public let endpointOrigin: String
    public let token: String
    public let deviceId: String
    public let deviceName: String
    public let hostName: String?

    public init(
        endpointOrigin: String,
        token: String,
        deviceId: String,
        deviceName: String,
        hostName: String? = nil
    ) {
        self.endpointOrigin = endpointOrigin
        self.token = token
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.hostName = hostName
    }
}

public enum KeychainError: Error, Equatable, LocalizedError, Sendable {
    case encodingFailed
    case unexpectedStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Unable to encode credentials for Keychain storage."
        case .unexpectedStatus(let status):
            return "Keychain operation failed with status \(status)."
        }
    }
}

public protocol KeychainStoreProtocol: Sendable {
    func loadCredentials() throws -> StoredCredentials?
    func saveCredentials(_ credentials: StoredCredentials) throws
    func clearCredentials() throws
}

/// Hardware-backed Keychain store using `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`.
/// Never persists bearer tokens (`aos_dev_*`) into UserDefaults, plists, or logs.
public final class KeychainStore: KeychainStoreProtocol, @unchecked Sendable {
    private let service: String
    private let account: String

    public init(service: String = "dev.armil.credentials", account: String = "primary-device") {
        self.service = service
        self.account = account
    }

    public func loadCredentials() throws -> StoredCredentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = item as? Data else {
            throw KeychainError.unexpectedStatus(status)
        }
        return try JSONDecoder().decode(StoredCredentials.self, from: data)
    }

    public func saveCredentials(_ credentials: StoredCredentials) throws {
        guard let data = try? JSONEncoder().encode(credentials) else {
            throw KeychainError.encodingFailed
        }

        // Remove any prior item first so accessibility attributes update atomically.
        try clearCredentials()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data,
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    public func clearCredentials() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
}

/// Thread-safe in-memory KeychainStore for unit tests & previews.
public final class InMemoryKeychainStore: KeychainStoreProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var credentials: StoredCredentials?
    public private(set) var clearCount: Int = 0

    public init(initial: StoredCredentials? = nil) {
        self.credentials = initial
    }

    public func loadCredentials() throws -> StoredCredentials? {
        lock.lock()
        defer { lock.unlock() }
        return credentials
    }

    public func saveCredentials(_ credentials: StoredCredentials) throws {
        lock.lock()
        defer { lock.unlock() }
        self.credentials = credentials
    }

    public func clearCredentials() throws {
        lock.lock()
        defer { lock.unlock() }
        credentials = nil
        clearCount += 1
    }
}
