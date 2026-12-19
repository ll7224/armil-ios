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

    func loadCredentials(account: String) throws -> StoredCredentials?
    func saveCredentials(_ credentials: StoredCredentials, account: String) throws
    func clearCredentials(account: String) throws
}

public extension KeychainStoreProtocol {
    func loadCredentials(account: String) throws -> StoredCredentials? {
        try loadCredentials()
    }

    func saveCredentials(_ credentials: StoredCredentials, account: String) throws {
        try saveCredentials(credentials)
    }

    func clearCredentials(account: String) throws {
        try clearCredentials()
    }
}

/// Hardware-backed Keychain store using `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`.
/// Never persists bearer tokens (`aos_dev_*`) into UserDefaults, plists, or logs.
public final class KeychainStore: KeychainStoreProtocol, @unchecked Sendable {
    public static let legacyPrimaryAccount = "primary-device"

    private let service: String
    private let defaultAccount: String

    public init(service: String = "dev.armil.credentials", account: String = KeychainStore.legacyPrimaryAccount) {
        self.service = service
        self.defaultAccount = account
    }

    public func loadCredentials() throws -> StoredCredentials? {
        try loadCredentials(account: defaultAccount)
    }

    public func saveCredentials(_ credentials: StoredCredentials) throws {
        try saveCredentials(credentials, account: defaultAccount)
    }

    public func clearCredentials() throws {
        try clearCredentials(account: defaultAccount)
    }

    public func loadCredentials(account: String) throws -> StoredCredentials? {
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

    public func saveCredentials(_ credentials: StoredCredentials, account: String) throws {
        guard let data = try? JSONEncoder().encode(credentials) else {
            throw KeychainError.encodingFailed
        }

        // Update atomically via `SecItemUpdate` first so a write failure never deletes an existing token.
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributesToUpdate: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data,
        ]

        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(updateStatus)
        }

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data,
        ]

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unexpectedStatus(addStatus)
        }
    }

    public func clearCredentials(account: String) throws {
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

/// Thread-safe multi-account in-memory KeychainStore for unit tests & previews.
public final class InMemoryKeychainStore: KeychainStoreProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private let defaultAccount: String
    private var credentialsByAccount: [String: StoredCredentials] = [:]
    public private(set) var clearCount: Int = 0
    public private(set) var clearCountByAccount: [String: Int] = [:]

    public init(
        initial: StoredCredentials? = nil,
        defaultAccount: String = KeychainStore.legacyPrimaryAccount
    ) {
        self.defaultAccount = defaultAccount
        if let initial {
            self.credentialsByAccount[defaultAccount] = initial
        }
    }

    public func loadCredentials() throws -> StoredCredentials? {
        try loadCredentials(account: defaultAccount)
    }

    public func saveCredentials(_ credentials: StoredCredentials) throws {
        try saveCredentials(credentials, account: defaultAccount)
    }

    public func clearCredentials() throws {
        try clearCredentials(account: defaultAccount)
    }

    public func loadCredentials(account: String) throws -> StoredCredentials? {
        lock.lock()
        defer { lock.unlock() }
        return credentialsByAccount[account]
    }

    public func saveCredentials(_ credentials: StoredCredentials, account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        credentialsByAccount[account] = credentials
    }

    public func clearCredentials(account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        credentialsByAccount.removeValue(forKey: account)
        clearCount += 1
        clearCountByAccount[account, default: 0] += 1
    }

    public func allAccounts() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return Set(credentialsByAccount.keys)
    }
}
