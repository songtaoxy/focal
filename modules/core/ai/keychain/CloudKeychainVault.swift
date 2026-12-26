import Foundation
#if canImport(LocalAuthentication)
import LocalAuthentication
#endif
#if canImport(Security)
import Security
#endif

/// Errors thrown by keychain credential vaults without exposing secret values.
public enum KeychainVaultError: Error, Sendable, Equatable {
    case emptyAccount
    case emptySecret
    case invalidUTF8
    case osStatus(Int32)
}

/// Abstract port for storing and retrieving AI provider credentials securely.
public protocol KeychainVaultPort: Sendable {
    func saveSecret(_ secret: String, for account: String) throws
    func loadSecret(for account: String) throws -> String?
    func deleteSecret(for account: String) throws
}

/// Headless in-memory vault for deterministic unit tests and offline previews.
/// `description` intentionally redacts all stored values.
public final class InMemoryKeychainVault: KeychainVaultPort, CustomStringConvertible, Sendable {
    private let lock = NSLock()
    private nonisolated(unsafe) var storage: [String: String] = [:]

    public init(initialSecrets: [String: String] = [:]) {
        self.storage = initialSecrets
    }

    public var description: String {
        lock.lock()
        let count = storage.count
        lock.unlock()
        return "InMemoryKeychainVault(entries: \(count))"
    }

    public func saveSecret(_ secret: String, for account: String) throws {
        let normalizedAccount = try Self.validate(account: account)
        guard !secret.isEmpty else {
            throw KeychainVaultError.emptySecret
        }
        lock.lock()
        storage[normalizedAccount] = secret
        lock.unlock()
    }

    public func loadSecret(for account: String) throws -> String? {
        let normalizedAccount = try Self.validate(account: account)
        lock.lock()
        let value = storage[normalizedAccount]
        lock.unlock()
        return value
    }

    public func deleteSecret(for account: String) throws {
        let normalizedAccount = try Self.validate(account: account)
        lock.lock()
        storage.removeValue(forKey: normalizedAccount)
        lock.unlock()
    }

    private static func validate(account: String) throws -> String {
        let trimmed = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw KeychainVaultError.emptyAccount
        }
        return trimmed
    }
}

#if canImport(Security)
/// Apple Keychain implementation supporting iCloud Keychain synchronization.
/// Never logs or embeds secret plaintext in thrown errors.
public struct SystemKeychainVault: KeychainVaultPort, Sendable {
    public let service: String
    public let synchronizable: Bool
    public let allowUserInteraction: Bool

    public init(
        service: String = "com.focal.ai.credentials",
        synchronizable: Bool = true,
        allowUserInteraction: Bool = false
    ) {
        self.service = service
        self.synchronizable = synchronizable
        self.allowUserInteraction = allowUserInteraction
    }

    public func saveSecret(_ secret: String, for account: String) throws {
        let normalizedAccount = try validateAccount(account)
        guard !secret.isEmpty else {
            throw KeychainVaultError.emptySecret
        }
        guard let encoded = secret.data(using: .utf8) else {
            throw KeychainVaultError.invalidUTF8
        }

        let query = baseQuery(account: normalizedAccount)
        let updateAttributes: [String: Any] = [
            kSecValueData as String: encoded,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainVaultError.osStatus(updateStatus)
        }

        var addQuery = query
        addQuery[kSecValueData as String] = encoded
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainVaultError.osStatus(addStatus)
        }
    }

    public func loadSecret(for account: String) throws -> String? {
        let normalizedAccount = try validateAccount(account)
        var query = baseQuery(account: normalizedAccount)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainVaultError.osStatus(status)
        }
        guard let data = result as? Data,
              let secret = String(data: data, encoding: .utf8)
        else {
            throw KeychainVaultError.invalidUTF8
        }
        return secret
    }

    public func deleteSecret(for account: String) throws {
        let normalizedAccount = try validateAccount(account)
        let status = SecItemDelete(baseQuery(account: normalizedAccount) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainVaultError.osStatus(status)
        }
    }

    private func baseQuery(account: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!,
        ]
        #if canImport(LocalAuthentication)
        if !allowUserInteraction {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
        }
        #endif
        return query
    }

    private func validateAccount(_ account: String) throws -> String {
        let trimmed = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw KeychainVaultError.emptyAccount
        }
        return trimmed
    }
}
#endif
