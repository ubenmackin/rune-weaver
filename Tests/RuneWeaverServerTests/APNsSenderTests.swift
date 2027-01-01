// Rune Weaver Server Tests — Direct-to-APNs ES256 JWT, privacy modes, pruning, and Live Activities.

import CryptoKit
import Foundation
import RuneWeaverCore
@testable import RuneWeaverServer
import Synchronization
import Testing

private final class RecordingAPNsTransport: APNsTransport, Sendable {
    private let statusCode: Int
    private let responseBody: String
    private let recordedRequests = Mutex<[URLRequest]>([])

    init(statusCode: Int = 200, responseBody: String = "") {
        self.statusCode = statusCode
        self.responseBody = responseBody
    }

    func send(request: URLRequest) async throws -> (data: Data, httpStatus: Int) {
        recordedRequests.withLock { $0.append(request) }
        return (Data(responseBody.utf8), statusCode)
    }

    func requests() -> [URLRequest] {
        recordedRequests.withLock { $0 }
    }
}

struct APNsSenderTests {
    private func makeTempDBPath() -> String {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-apns-sender-\(UUID().uuidString).sqlite")
            .path
    }

    @Test
    func `Mints verifiable ES256 provider JWT with CryptoKit`() throws {
        let key = P256.Signing.PrivateKey()
        let jwt = try APNsSender.mintES256JWT(
            pem: key.pemRepresentation,
            teamID: "LYYD96F2J8",
            keyID: "ABC1234567",
            issuedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let parts = jwt.split(separator: ".").map(String.init)
        #expect(parts.count == 3)

        let signingInput = Data("\(parts[0]).\(parts[1])".utf8)
        let sigBase64 = parts[2]
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let paddedSig = sigBase64 + String(repeating: "=", count: (4 - sigBase64.count % 4) % 4)
        let sigData = try #require(Data(base64Encoded: paddedSig))
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: sigData)
        #expect(key.publicKey.isValidSignature(signature, for: signingInput))
    }

    @Test
    func `Builds minimal privacy payload by default and rich payload when enabled`() throws {
        let approvalID = UUID()
        let alert = APNsAlertPayload(
            title: "Send Email",
            body: "Send reply to bob@build.test",
            category: "RW_APPROVAL",
            approvalID: approvalID,
            toolName: "email.send",
            displayTarget: "bob@build.test",
            severity: "high",
            url: "runeweaver://approval/\(approvalID.uuidString)"
        )

        let minimalData = try APNsSender.buildAlertBody(payload: alert, privacyMode: "minimal")
        let minimalObj = try #require(JSONSerialization.jsonObject(with: minimalData) as? [String: Any])
        let minimalAPS = try #require(minimalObj["aps"] as? [String: Any])
        let minimalAlert = try #require(minimalAPS["alert"] as? [String: Any])
        #expect(minimalObj["privacy"] as? String == "minimal")
        #expect(minimalObj["approvalId"] as? String == approvalID.uuidString)
        #expect(minimalObj["toolName"] == nil)
        #expect(minimalAlert["body"] as? String == "Action needs your approval.")
        #expect(minimalAPS["mutable-content"] as? Int == 1)

        let richData = try APNsSender.buildAlertBody(payload: alert, privacyMode: "rich")
        let richObj = try #require(JSONSerialization.jsonObject(with: richData) as? [String: Any])
        #expect(richObj["privacy"] as? String == "rich")
        #expect(richObj["toolName"] as? String == "email.send")
        #expect(richObj["displayTarget"] as? String == "bob@build.test")
    }

    @Test
    func `Auto-prunes device token on HTTP 410 Unregistered`() async throws {
        let dbPath = makeTempDBPath()
        defer { try? FileManager.default.removeItem(atPath: dbPath) }

        let key = P256.Signing.PrivateKey()
        let keyStore = InMemoryAPNsKeyStore(initialPEM: key.pemRepresentation)
        let deviceStore = APNsDeviceStore(dbPath: dbPath)
        let token = String(repeating: "a", count: 64)
        try await deviceStore.registerDevice(token: token, bundleID: "com.volcrypt.RuneWeaver", environment: "sandbox")

        let box = NotificationsConfigBox(NotificationsConfig(
            apnsEnabled: true,
            apnsTeamId: "LYYD96F2J8",
            apnsKeyId: "KEYID12345",
            apnsBundleId: "com.volcrypt.RuneWeaver",
            apnsEnvironment: "sandbox",
            apnsPrivacyMode: "minimal"
        ))
        let transport = RecordingAPNsTransport(statusCode: 410, responseBody: #"{"reason":"Unregistered"}"#)
        let sender = APNsSender(keyStore: keyStore, deviceStore: deviceStore, transport: transport, notificationsBox: box)

        let result = await sender.broadcastAlert(APNsAlertPayload(title: "Test", body: "Hello"))
        #expect(result.delivered == 0)
        #expect(result.totalTargets == 1)
        #expect(await deviceStore.allDevices().isEmpty)
        let req = try #require(transport.requests().first)
        #expect(req.value(forHTTPHeaderField: "apns-push-type") == "alert")
        #expect(req.value(forHTTPHeaderField: "apns-topic") == "com.volcrypt.RuneWeaver")
    }

    @Test
    func `Sends Live Activity end push with liveactivity topic and removes record`() async throws {
        let dbPath = makeTempDBPath()
        defer { try? FileManager.default.removeItem(atPath: dbPath) }

        let key = P256.Signing.PrivateKey()
        let keyStore = InMemoryAPNsKeyStore(initialPEM: key.pemRepresentation)
        let deviceStore = APNsDeviceStore(dbPath: dbPath)
        let runID = UUID()
        let laToken = String(repeating: "b", count: 64)
        try await deviceStore.registerLiveActivity(
            activityID: "act-1",
            pushToken: laToken,
            runID: runID,
            sessionID: nil,
            environment: "sandbox"
        )

        let box = NotificationsConfigBox(NotificationsConfig(
            apnsEnabled: true,
            apnsTeamId: "LYYD96F2J8",
            apnsKeyId: "KEYID12345",
            apnsBundleId: "com.volcrypt.RuneWeaver"
        ))
        let transport = RecordingAPNsTransport(statusCode: 200)
        let sender = APNsSender(keyStore: keyStore, deviceStore: deviceStore, transport: transport, notificationsBox: box)

        let result = await sender.broadcastLiveActivityUpdate(
            runID: runID,
            sessionID: nil,
            event: "end",
            state: APNsLiveActivityContentState(status: "ok", phaseLabel: "Completed", wispMood: "idle")
        )
        #expect(result.delivered == 1)
        #expect(await deviceStore.allLiveActivities().isEmpty)
        let req = try #require(transport.requests().first)
        #expect(req.value(forHTTPHeaderField: "apns-push-type") == "liveactivity")
        #expect(req.value(forHTTPHeaderField: "apns-topic") == "com.volcrypt.RuneWeaver.push-type.liveactivity")
    }
}
