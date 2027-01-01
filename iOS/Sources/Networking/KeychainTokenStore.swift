// Rune Weaver iOS — Secure Keychain token storage (never stored in SwiftData).

import Foundation
import Security

protocol CredentialsStoring: Sendable {
    func load() -> PairingPayload?
    func save(_ payload: PairingPayload) throws
    func clear()
}

/// Production credentials store: server URL in App Group defaults, owner token in Keychain.
struct KeychainTokenStore: CredentialsStoring, Sendable {
    static let appGroup = "group.com.volcrypt.RuneWeaver"
    static let serverURLKey = "runeweaver.serverURL"
    static let keychainService = "com.volcrypt.RuneWeaver.ownerToken"
    static let keychainAccount = "owner"

    private var defaults: UserDefaults {
        UserDefaults(suiteName: Self.appGroup) ?? .standard
    }

    func load() -> PairingPayload? {
        guard let rawURL = defaults.string(forKey: Self.serverURLKey),
              let url = PairingPayload.validateServerURL(rawURL),
              let token = readKeychainToken(),
              !token.isEmpty
        else { return nil }
        return PairingPayload(serverURL: url, token: token)
    }

    func save(_ payload: PairingPayload) throws {
        defaults.set(payload.serverURL.absoluteString, forKey: Self.serverURLKey)
        try writeKeychainToken(payload.token)
    }

    func clear() {
        defaults.removeObject(forKey: Self.serverURLKey)
        deleteKeychainToken()
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount
        ]
    }

    private func readKeychainToken() -> String? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private func writeKeychainToken(_ token: String) throws {
        let data = Data(token.utf8)
        deleteKeychainToken()
        var query = baseQuery()
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: "Keychain save failed (status \(status))."
            ])
        }
    }

    private func deleteKeychainToken() {
        SecItemDelete(baseQuery() as CFDictionary)
    }
}

/// Thread-safe in-memory credentials store used in unit tests and SwiftUI previews.
final class InMemoryCredentialsStore: CredentialsStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: PairingPayload?

    init(initial: PairingPayload? = nil) {
        self.stored = initial
    }

    func load() -> PairingPayload? {
        lock.withLock { stored }
    }

    func save(_ payload: PairingPayload) throws {
        lock.withLock { stored = payload }
    }

    func clear() {
        lock.withLock { stored = nil }
    }
}
