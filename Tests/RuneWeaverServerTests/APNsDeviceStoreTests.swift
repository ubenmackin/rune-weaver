// Rune Weaver Server Tests — SQLite device and Live Activity token registry.

import Foundation
@testable import RuneWeaverServer
import Testing

struct APNsDeviceStoreTests {
    private func makeDBPath() -> String {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-apns-store-\(UUID().uuidString).sqlite")
            .path
    }

    @Test
    func `Registers, upserts, and removes APNs device tokens`() async throws {
        let path = makeDBPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let store = APNsDeviceStore(dbPath: path)

        let token = String(repeating: "A1", count: 32)
        try await store.registerDevice(token: token, bundleID: "com.volcrypt.RuneWeaver", environment: "sandbox", deviceName: "iPhone")
        try await store.registerDevice(token: token, bundleID: "com.volcrypt.RuneWeaver", environment: "production", deviceName: "iPhone Pro")

        let devices = await store.allDevices()
        #expect(devices.count == 1)
        #expect(devices.first?.deviceToken == token.lowercased())
        #expect(devices.first?.environment == "production")
        #expect(devices.first?.deviceName == "iPhone Pro")

        #expect(await store.removeDevice(token: token))
        #expect(await store.allDevices().isEmpty)
    }

    @Test
    func `Rejects malformed tokens and invalid environments`() async {
        let path = makeDBPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let store = APNsDeviceStore(dbPath: path)

        await #expect(throws: APNsDeviceStoreError.self) {
            try await store.registerDevice(token: "not-hex", bundleID: "com.volcrypt.RuneWeaver", environment: "sandbox")
        }
        await #expect(throws: APNsDeviceStoreError.self) {
            try await store.registerDevice(token: String(repeating: "f", count: 64), bundleID: "com.volcrypt.RuneWeaver", environment: "staging")
        }
    }

    @Test
    func `Tracks and filters Live Activity push tokens by run and session`() async throws {
        let path = makeDBPath()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let store = APNsDeviceStore(dbPath: path)
        let runA = UUID()
        let sessionB = UUID()

        try await store.registerLiveActivity(
            activityID: "a1",
            pushToken: String(repeating: "c", count: 64),
            runID: runA,
            sessionID: nil,
            environment: "sandbox"
        )
        try await store.registerLiveActivity(
            activityID: "a2",
            pushToken: String(repeating: "d", count: 64),
            runID: nil,
            sessionID: sessionB,
            environment: "sandbox"
        )

        #expect(await store.liveActivities(matchingRunID: runA, sessionID: nil).map(\.activityID) == ["a1"])
        #expect(await store.liveActivities(matchingRunID: nil, sessionID: sessionB).map(\.activityID) == ["a2"])
        #expect(await store.removeLiveActivity(id: "a1"))
        #expect(await store.allLiveActivities().count == 1)
    }
}
