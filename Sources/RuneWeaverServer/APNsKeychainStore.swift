// Rune Weaver Server — macOS Keychain storage for Apple APNs .p8 Auth Keys.

import CryptoKit
import Foundation
import RuneWeaverCore
import Security
import Synchronization

/// Abstraction over APNs `.p8` PEM private key storage so tests remain hermetic.
public protocol APNsKeyStoring: Sendable {
    func loadKeyPEM() -> String?
    func saveKeyPEM(_ pem: String) throws
    func deleteKeyPEM() throws
    func hasKey() -> Bool
}

public enum APNsKeyError: LocalizedError, Sendable, Equatable {
    case invalidPEM
    case keychainFailure(Int32)

    public var errorDescription: String? {
        switch self {
        case .invalidPEM:
            "APNs .p8 key must be a valid P-256 PKCS#8 PEM private key."
        case let .keychainFailure(status):
            "Keychain operation for APNs key failed (OSStatus \(status))."
        }
    }
}

/// Validates that a raw PEM string parses as a P-256 signing private key.
public func validateAPNsKeyPEM(_ rawPEM: String) throws -> String {
    let trimmed = rawPEM.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
          (try? P256.Signing.PrivateKey(pemRepresentation: trimmed)) != nil
    else {
        throw APNsKeyError.invalidPEM
    }
    return trimmed
}

/// Production macOS Keychain store for the APNs `.p8` private key.
/// Never writes key material to `config.toml`, SQLite, or logs.
public struct KeychainAPNsKeyStore: APNsKeyStoring, Sendable {
    public static let service = "com.volcrypt.RuneWeaver.apnsAuthKey"
    public static let account = "apns-auth-key"

    public init() {}

    public func loadKeyPEM() -> String? {
        if let keychainValue = readFromKeychain(), !keychainValue.isEmpty {
            return keychainValue
        }
        let env = ProcessInfo.processInfo.environment
        if let rawPEM = env["RUNEWEAVER_APNS_KEY_PEM"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawPEM.isEmpty
        {
            return rawPEM
        }
        if let keyPath = env["RUNEWEAVER_APNS_KEY_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !keyPath.isEmpty,
           let content = try? String(contentsOfFile: keyPath, encoding: .utf8)
        {
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    public func saveKeyPEM(_ pem: String) throws {
        let validated = try validateAPNsKeyPEM(pem)
        let data = Data(validated.utf8)
        SecItemDelete(baseQuery() as CFDictionary)
        var query = baseQuery()
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw APNsKeyError.keychainFailure(status)
        }
    }

    public func deleteKeyPEM() throws {
        let status = SecItemDelete(baseQuery() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw APNsKeyError.keychainFailure(status)
        }
    }

    public func hasKey() -> Bool {
        loadKeyPEM() != nil
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account
        ]
    }

    private func readFromKeychain() -> String? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Thread-safe in-memory key store for hermetic tests.
public final class InMemoryAPNsKeyStore: APNsKeyStoring, Sendable {
    private let stored: Mutex<String?>

    public init(initialPEM: String? = nil) {
        self.stored = Mutex(initialPEM)
    }

    public func loadKeyPEM() -> String? {
        stored.withLock { $0 }
    }

    public func saveKeyPEM(_ pem: String) throws {
        let validated = try validateAPNsKeyPEM(pem)
        stored.withLock { $0 = validated }
    }

    public func deleteKeyPEM() throws {
        stored.withLock { $0 = nil }
    }

    public func hasKey() -> Bool {
        stored.withLock { $0 != nil }
    }
}
