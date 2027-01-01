// Rune Weaver iOS — Shared Keychain token storage with automatic legacy migration.

import Foundation
import Security
import Synchronization

protocol CredentialsStoring: Sendable {
    func load() -> PairingPayload?
    func save(_ payload: PairingPayload) throws
    func clear()
}

/// Low-level Keychain operations abstracted so migration and fallback logic are unit-testable.
protocol KeychainItemAccessing: Sendable {
    func read(service: String, account: String, accessGroup: String?) -> (status: OSStatus, data: Data?)
    func write(service: String, account: String, accessGroup: String?, data: Data) -> OSStatus
    func delete(service: String, account: String, accessGroup: String?)
}

struct SystemKeychainAccess: KeychainItemAccessing, Sendable {
    func read(service: String, account: String, accessGroup: String?) -> (status: OSStatus, data: Data?) {
        var query = baseQuery(service: service, account: account, accessGroup: accessGroup)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return (status, nil)
        }
        return (status, data)
    }

    func write(service: String, account: String, accessGroup: String?, data: Data) -> OSStatus {
        delete(service: service, account: account, accessGroup: accessGroup)
        var query = baseQuery(service: service, account: account, accessGroup: accessGroup)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(query as CFDictionary, nil)
    }

    func delete(service: String, account: String, accessGroup: String?) {
        SecItemDelete(baseQuery(service: service, account: account, accessGroup: accessGroup) as CFDictionary)
    }

    private func baseQuery(service: String, account: String, accessGroup: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if let accessGroup, !accessGroup.isEmpty {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        return query
    }
}

/// Production credentials store: server URL in App Group defaults, owner token in shared Keychain.
/// Seamlessly migrates legacy ungrouped Slice 1–3 items into the shared access group on first read.
struct KeychainTokenStore: CredentialsStoring, Sendable {
    static let appGroup = "group.com.volcrypt.RuneWeaver"
    static let sharedAccessGroup = "LYYD96F2J8.com.volcrypt.RuneWeaver"
    static let serverURLKey = "runeweaver.serverURL"
    static let keychainService = "com.volcrypt.RuneWeaver.ownerToken"
    static let keychainAccount = "owner"

    private let accessGroup: String?
    private let keychain: any KeychainItemAccessing
    private let defaultsSuiteName: String?

    init(
        accessGroup: String? = KeychainTokenStore.sharedAccessGroup,
        keychain: any KeychainItemAccessing = SystemKeychainAccess(),
        defaultsSuiteName: String? = KeychainTokenStore.appGroup
    ) {
        self.accessGroup = accessGroup
        self.keychain = keychain
        self.defaultsSuiteName = defaultsSuiteName
    }

    private var defaults: UserDefaults {
        if let defaultsSuiteName, let suite = UserDefaults(suiteName: defaultsSuiteName) {
            return suite
        }
        return .standard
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
        if let accessGroup {
            keychain.delete(service: Self.keychainService, account: Self.keychainAccount, accessGroup: accessGroup)
        }
        keychain.delete(service: Self.keychainService, account: Self.keychainAccount, accessGroup: nil)
    }

    private func readKeychainToken() -> String? {
        if let accessGroup {
            let shared = keychain.read(service: Self.keychainService, account: Self.keychainAccount, accessGroup: accessGroup)
            if shared.status == errSecSuccess, let data = shared.data,
               let token = String(data: data, encoding: .utf8), !token.isEmpty
            {
                return token
            }
            // Fallback to legacy ungrouped item and silently migrate into shared group when entitled.
            let legacy = keychain.read(service: Self.keychainService, account: Self.keychainAccount, accessGroup: nil)
            if legacy.status == errSecSuccess, let data = legacy.data,
               let token = String(data: data, encoding: .utf8), !token.isEmpty
            {
                if shared.status != errSecMissingEntitlement {
                    let migrated = keychain.write(service: Self.keychainService, account: Self.keychainAccount, accessGroup: accessGroup, data: data)
                    if migrated == errSecSuccess {
                        keychain.delete(service: Self.keychainService, account: Self.keychainAccount, accessGroup: nil)
                    }
                }
                return token
            }
            return nil
        }

        let res = keychain.read(service: Self.keychainService, account: Self.keychainAccount, accessGroup: nil)
        guard res.status == errSecSuccess, let data = res.data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func writeKeychainToken(_ token: String) throws {
        let data = Data(token.utf8)
        if let accessGroup {
            let status = keychain.write(service: Self.keychainService, account: Self.keychainAccount, accessGroup: accessGroup, data: data)
            if status == errSecSuccess {
                keychain.delete(service: Self.keychainService, account: Self.keychainAccount, accessGroup: nil)
                return
            }
            if status != errSecMissingEntitlement {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [
                    NSLocalizedDescriptionKey: "Keychain save failed (status \(status))."
                ])
            }
        }
        let fallback = keychain.write(service: Self.keychainService, account: Self.keychainAccount, accessGroup: nil, data: data)
        guard fallback == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(fallback), userInfo: [
                NSLocalizedDescriptionKey: "Keychain save failed (status \(fallback))."
            ])
        }
    }
}

/// Thread-safe in-memory credentials store used in unit tests and SwiftUI previews.
final class InMemoryCredentialsStore: CredentialsStoring, Sendable {
    private let stored: Mutex<PairingPayload?>

    init(initial: PairingPayload? = nil) {
        self.stored = Mutex(initial)
    }

    func load() -> PairingPayload? {
        stored.withLock { $0 }
    }

    func save(_ payload: PairingPayload) throws {
        stored.withLock { $0 = payload }
    }

    func clear() {
        stored.withLock { $0 = nil }
    }
}
