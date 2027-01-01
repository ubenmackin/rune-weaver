// Rune Weaver iOS — Tests for shared Keychain access group fallback and legacy migration.

import Foundation
@testable import RuneWeaveriOS
import Security
import Synchronization
import Testing

private final class FakeKeychainAccess: KeychainItemAccessing, Sendable {
    private let items: Mutex<[String: Data]>
    private let missingEntitlementForGroup: Bool

    init(initial: [String: Data] = [:], missingEntitlementForGroup: Bool = false) {
        self.items = Mutex(initial)
        self.missingEntitlementForGroup = missingEntitlementForGroup
    }

    private func key(service: String, account: String, accessGroup: String?) -> String {
        "\(accessGroup ?? "LEGACY")|\(service)|\(account)"
    }

    func read(service: String, account: String, accessGroup: String?) -> (status: OSStatus, data: Data?) {
        if accessGroup != nil, missingEntitlementForGroup {
            return (errSecMissingEntitlement, nil)
        }
        let found = items.withLock { $0[key(service: service, account: account, accessGroup: accessGroup)] }
        return found.map { (errSecSuccess, $0) } ?? (errSecItemNotFound, nil)
    }

    func write(service: String, account: String, accessGroup: String?, data: Data) -> OSStatus {
        if accessGroup != nil, missingEntitlementForGroup {
            return errSecMissingEntitlement
        }
        items.withLock { $0[key(service: service, account: account, accessGroup: accessGroup)] = data }
        return errSecSuccess
    }

    func delete(service: String, account: String, accessGroup: String?) {
        items.withLock { _ = $0.removeValue(forKey: key(service: service, account: account, accessGroup: accessGroup)) }
    }

    func rawItems() -> [String: Data] {
        items.withLock { $0 }
    }
}

struct KeychainMigrationTests {
    @Test
    func `Silently migrates legacy ungrouped owner token into shared access group`() throws {
        let suiteName = "rw-kc-mig-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.set("http://10.0.0.2:8080", forKey: KeychainTokenStore.serverURLKey)

        let legacyKey = "LEGACY|\(KeychainTokenStore.keychainService)|\(KeychainTokenStore.keychainAccount)"
        let sharedKey = "\(KeychainTokenStore.sharedAccessGroup)|\(KeychainTokenStore.keychainService)|\(KeychainTokenStore.keychainAccount)"
        let fake = FakeKeychainAccess(initial: [legacyKey: Data("legacy-token".utf8)])
        let store = KeychainTokenStore(
            accessGroup: KeychainTokenStore.sharedAccessGroup,
            keychain: fake,
            defaultsSuiteName: suiteName
        )

        let loaded = store.load()
        #expect(loaded?.token == "legacy-token")
        #expect(fake.rawItems()[legacyKey] == nil)
        #expect(fake.rawItems()[sharedKey] == Data("legacy-token".utf8))
    }

    @Test
    func `Falls back cleanly to ungrouped Keychain when access group lacks entitlement`() throws {
        let suiteName = "rw-kc-fb-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let fake = FakeKeychainAccess(missingEntitlementForGroup: true)
        let store = KeychainTokenStore(
            accessGroup: KeychainTokenStore.sharedAccessGroup,
            keychain: fake,
            defaultsSuiteName: suiteName
        )
        let serverURL = try #require(URL(string: "http://10.0.0.2:8080"))
        let payload = PairingPayload(serverURL: serverURL, token: "sim-token")
        try store.save(payload)
        #expect(store.load()?.token == "sim-token")
        store.clear()
        #expect(store.load() == nil)
    }
}
