import Foundation
import Security

public protocol SecretStore: Sendable {
    func saveSecret(_ value: String, account: String) throws
    func loadSecret(account: String) -> String?
    func deleteSecret(account: String) throws
    func readExternalGenericPassword(service: String) -> String?
}

public enum KeychainError: Error, LocalizedError, Sendable {
    case unexpectedStatus(OSStatus)
    case encodingError

    public var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error (\(status)): \(message)"
            }
            return "Keychain error (\(status))"
        case .encodingError:
            return "Unable to encode secret as UTF-8"
        }
    }
}

public struct KeychainStore: SecretStore {
    public let service: String

    public init(service: String = "com.cotaken.app.secrets") {
        self.service = service
    }

    public func saveSecret(_ value: String, account: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw KeychainError.encodingError
        }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw KeychainError.unexpectedStatus(updateStatus)
        }

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unexpectedStatus(addStatus)
        }
    }

    public func loadSecret(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func deleteSecret(account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    public func readExternalGenericPassword(service: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }
}

public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var secrets: [String: String] = [:]
    private var externalPasswords: [String: String] = [:]

    public init(secrets: [String: String] = [:], externalPasswords: [String: String] = [:]) {
        self.secrets = secrets
        self.externalPasswords = externalPasswords
    }

    public func saveSecret(_ value: String, account: String) throws {
        lock.withLock {
            secrets[account] = value
        }
    }

    public func loadSecret(account: String) -> String? {
        lock.withLock {
            guard let val = secrets[account]?.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty else {
                return nil
            }
            return val
        }
    }

    public func deleteSecret(account: String) throws {
        lock.withLock {
            _ = secrets.removeValue(forKey: account)
        }
    }

    public func readExternalGenericPassword(service: String) -> String? {
        lock.withLock {
            externalPasswords[service]
        }
    }

    public func setExternalGenericPassword(_ value: String?, service: String) {
        lock.withLock {
            if let value {
                externalPasswords[service] = value
            } else {
                externalPasswords.removeValue(forKey: service)
            }
        }
    }
}
