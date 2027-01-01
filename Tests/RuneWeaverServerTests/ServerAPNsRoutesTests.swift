// Rune Weaver Server Tests — Owner-auth and redaction on /push/apns routes.

import CryptoKit
import Foundation
import RuneWeaverCore
@testable import RuneWeaverServer
import Testing
import Vapor

struct ServerAPNsRoutesTests {
    @Test
    func `Enforces owner auth, registers devices, imports key, and redacts status`() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-apns-routes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbPath = dir.appendingPathComponent("apns.sqlite").path
        let tokenFile = dir.appendingPathComponent("owner.token")
        try Data("secret-owner-token".utf8).write(to: tokenFile)

        let key = P256.Signing.PrivateKey()
        let keyStore = InMemoryAPNsKeyStore()
        let deviceStore = APNsDeviceStore(dbPath: dbPath)
        let box = NotificationsConfigBox(NotificationsConfig(
            apnsEnabled: true,
            apnsTeamId: "LYYD96F2J8",
            apnsKeyId: "KEYID99999",
            apnsBundleId: "com.volcrypt.RuneWeaver",
            apnsEnvironment: "sandbox",
            apnsPrivacyMode: "minimal"
        ))
        let apnsSender = APNsSender(
            keyStore: keyStore,
            deviceStore: deviceStore,
            transport: NoOpAPNsTransport(),
            notificationsBox: box
        )
        let base = ServerContext.fallbackUnconfigured
        let testContext = ServerContext(
            conversations: base.conversations,
            toolBus: base.toolBus,
            orchestrator: base.orchestrator,
            memoryEngine: base.memoryEngine,
            permissionGate: base.permissionGate,
            approvals: base.approvals,
            steeringQueue: base.steeringQueue,
            apnsSender: apnsSender
        )
        let tokenStore = ServerAuthTokenStore(
            authConfig: AuthConfig(tokenEnv: "RUNEWEAVER_AUTH_TEST_UNSET", tokenFile: tokenFile.path),
            service: "com.runeweaver.tests.\(UUID().uuidString)",
            inMemory: true
        )
        let auth = ServerAuth(initialToken: "secret-owner-token", store: tokenStore)

        let app = try await Application.make(.testing)
        app.runeWeaverAuth = auth
        app.runeWeaver = testContext
        app.middleware.use(ServerAuthMiddleware(auth: auth))
        registerAPNsRoutes(app)
        do {
            // 401 without Bearer token
            let unauthReq = Request(application: app, method: .GET, url: URI(path: "/push/apns/status"), on: app.eventLoopGroup.next())
            let unauthRes = try await app.responder.respond(to: unauthReq).get()
            #expect(unauthRes.status == .unauthorized)

            let headers = HTTPHeaders([
                ("Authorization", "Bearer secret-owner-token"),
                ("Content-Type", "application/json")
            ])

            // Import .p8 key
            let keyData = try JSONEncoder().encode(APNsKeyUploadRequest(keyPEM: key.pemRepresentation))
            let keyReq = Request(
                application: app,
                method: .POST,
                url: URI(path: "/push/apns/key"),
                headers: headers,
                collectedBody: ByteBuffer(data: keyData),
                on: app.eventLoopGroup.next()
            )
            let keyRes = try await app.responder.respond(to: keyReq).get()
            #expect(keyRes.status == .ok)

            // Register device
            let token = String(repeating: "e", count: 64)
            let regData = try JSONEncoder().encode(APNsRegisterDeviceRequest(
                deviceToken: token,
                environment: "sandbox",
                deviceName: "Test iPhone",
                bundleID: nil
            ))
            let regReq = Request(
                application: app,
                method: .POST,
                url: URI(path: "/push/apns/devices"),
                headers: headers,
                collectedBody: ByteBuffer(data: regData),
                on: app.eventLoopGroup.next()
            )
            let regRes = try await app.responder.respond(to: regReq).get()
            #expect(regRes.status == .ok)

            // Status returns metadata + counts and NEVER contains PEM key material
            let statusReq = Request(
                application: app,
                method: .GET,
                url: URI(path: "/push/apns/status"),
                headers: HTTPHeaders([("Authorization", "Bearer secret-owner-token")]),
                on: app.eventLoopGroup.next()
            )
            let statusRes = try await app.responder.respond(to: statusReq).get()
            #expect(statusRes.status == .ok)
            let bodyString = statusRes.body.string ?? ""
            #expect(!bodyString.contains("PRIVATE KEY"))
            let status = try JSONDecoder().decode(APNsStatusResponse.self, from: Data(bodyString.utf8))
            #expect(status.hasKey == true)
            #expect(status.configured == true)
            #expect(status.deviceCount == 1)
            #expect(status.privacyMode == "minimal")

            // Delete key
            let delReq = Request(
                application: app,
                method: .DELETE,
                url: URI(path: "/push/apns/key"),
                headers: HTTPHeaders([("Authorization", "Bearer secret-owner-token")]),
                on: app.eventLoopGroup.next()
            )
            let delRes = try await app.responder.respond(to: delReq).get()
            #expect(delRes.status == .ok)
            #expect(!keyStore.hasKey())
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try? await app.asyncShutdown()
    }
}
