// Rune Weaver Server — Owner-authenticated direct-to-APNs routes (`/push/apns`).

import Foundation
import RuneWeaverCore
import Vapor

public struct APNsRegisterDeviceRequest: Content, Sendable {
    public let deviceToken: String
    public let environment: String
    public let deviceName: String?
    public let bundleID: String?

    public init(deviceToken: String, environment: String, deviceName: String? = nil, bundleID: String? = nil) {
        self.deviceToken = deviceToken
        self.environment = environment
        self.deviceName = deviceName
        self.bundleID = bundleID
    }
}

public struct APNsRegisterLiveActivityRequest: Content, Sendable {
    public let activityID: String
    public let pushToken: String
    public let runID: UUID?
    public let sessionID: UUID?
    public let environment: String

    public init(activityID: String, pushToken: String, runID: UUID? = nil, sessionID: UUID? = nil, environment: String) {
        self.activityID = activityID
        self.pushToken = pushToken
        self.runID = runID
        self.sessionID = sessionID
        self.environment = environment
    }
}

public struct APNsKeyUploadRequest: Content, Sendable {
    public let keyPEM: String
    public init(keyPEM: String) { self.keyPEM = keyPEM }
}

public struct APNsStatusResponse: Content, Sendable, Equatable {
    public let enabled: Bool
    public let configured: Bool
    public let hasKey: Bool
    public let teamId: String
    public let keyId: String
    public let bundleId: String
    public let environment: String
    public let privacyMode: String
    public let deviceCount: Int
    public let liveActivityCount: Int
}

public struct APNsOKResponse: Content, Sendable, Equatable {
    public let status: String
    public init(status: String = "ok") { self.status = status }
}

extension APNsDeliveryResult: Content {}

private func requireOwner(_ req: Request) throws {
    if req.application.runeWeaverAuth != nil, !req.runeWeaverAuthenticated {
        throw Abort(.unauthorized, reason: "Owner authentication required.")
    }
}

/// Registers owner-authenticated APNs routes under `/push/apns`.
public func registerAPNsRoutes(_ app: Application) {
    let apns = app.grouped(PathComponent.constant(ServerPaths.push), "apns")
    registerAPNsStatusAndKeyRoutes(on: apns)
    registerAPNsTokenRoutes(on: apns)
}

private func registerAPNsStatusAndKeyRoutes(on apns: RoutesBuilder) {
    apns.get("status") { req async throws -> APNsStatusResponse in
        try requireOwner(req)
        let ctx = req.application.runeWeaver
        guard let sender = ctx.apnsSender else {
            return APNsStatusResponse(
                enabled: false, configured: false, hasKey: false, teamId: "", keyId: "",
                bundleId: "com.volcrypt.RuneWeaver", environment: "sandbox", privacyMode: "minimal",
                deviceCount: 0, liveActivityCount: 0
            )
        }
        let config = sender.notificationsBox.current
        let hasKey = sender.keyStore.hasKey()
        let configured = await sender.isConfigured()
        let devices = await sender.deviceStore.allDevices()
        let activities = await sender.deviceStore.allLiveActivities()
        return APNsStatusResponse(
            enabled: config.apnsEnabled,
            configured: configured,
            hasKey: hasKey,
            teamId: config.apnsTeamId,
            keyId: config.apnsKeyId,
            bundleId: config.apnsBundleId,
            environment: config.apnsEnvironment,
            privacyMode: config.apnsPrivacyMode,
            deviceCount: devices.count,
            liveActivityCount: activities.count
        )
    }

    apns.post("key") { req async throws -> APNsOKResponse in
        try requireOwner(req)
        let body = try req.content.decode(APNsKeyUploadRequest.self)
        guard let sender = req.application.runeWeaver.apnsSender else {
            throw Abort(.serviceUnavailable, reason: "APNs is not initialized.")
        }
        do {
            try sender.keyStore.saveKeyPEM(body.keyPEM)
            await sender.invalidateCachedToken()
            return APNsOKResponse()
        } catch let error as APNsKeyError {
            throw Abort(.badRequest, reason: error.localizedDescription)
        }
    }

    apns.delete("key") { req async throws -> APNsOKResponse in
        try requireOwner(req)
        guard let sender = req.application.runeWeaver.apnsSender else {
            throw Abort(.serviceUnavailable, reason: "APNs is not initialized.")
        }
        try sender.keyStore.deleteKeyPEM()
        await sender.invalidateCachedToken()
        return APNsOKResponse()
    }

    apns.post("test") { req async throws -> APNsDeliveryResult in
        try requireOwner(req)
        guard let sender = req.application.runeWeaver.apnsSender else {
            throw Abort(.serviceUnavailable, reason: "APNs is not initialized.")
        }
        return await sender.broadcastAlert(APNsAlertPayload(
            title: "Rune Weaver",
            body: "Direct-to-APNs test notification from your Mac.",
            category: "RW_BRIEFING",
            url: "runeweaver://tab/home",
            collapseID: "rw-apns-test"
        ))
    }
}

private func registerAPNsTokenRoutes(on apns: RoutesBuilder) {
    apns.post("devices") { req async throws -> APNsOKResponse in
        try requireOwner(req)
        let body = try req.content.decode(APNsRegisterDeviceRequest.self)
        guard let sender = req.application.runeWeaver.apnsSender else {
            throw Abort(.serviceUnavailable, reason: "APNs is not initialized.")
        }
        let defaultBundle = sender.notificationsBox.current.apnsBundleId
        do {
            try await sender.deviceStore.registerDevice(
                token: body.deviceToken,
                bundleID: body.bundleID ?? defaultBundle,
                environment: body.environment,
                deviceName: body.deviceName
            )
            return APNsOKResponse()
        } catch let error as APNsDeviceStoreError {
            throw Abort(.badRequest, reason: error.localizedDescription)
        }
    }

    apns.delete("devices", ":token") { req async throws -> APNsOKResponse in
        try requireOwner(req)
        guard let token = req.parameters.get("token"),
              let sender = req.application.runeWeaver.apnsSender
        else { throw Abort(.badRequest, reason: "Missing device token.") }
        _ = await sender.deviceStore.removeDevice(token: token)
        return APNsOKResponse()
    }

    apns.post("live-activities") { req async throws -> APNsOKResponse in
        try requireOwner(req)
        let body = try req.content.decode(APNsRegisterLiveActivityRequest.self)
        guard let sender = req.application.runeWeaver.apnsSender else {
            throw Abort(.serviceUnavailable, reason: "APNs is not initialized.")
        }
        do {
            try await sender.deviceStore.registerLiveActivity(
                activityID: body.activityID,
                pushToken: body.pushToken,
                runID: body.runID,
                sessionID: body.sessionID,
                environment: body.environment
            )
            return APNsOKResponse()
        } catch let error as APNsDeviceStoreError {
            throw Abort(.badRequest, reason: error.localizedDescription)
        }
    }

    apns.delete("live-activities", ":id") { req async throws -> APNsOKResponse in
        try requireOwner(req)
        guard let id = req.parameters.get("id"),
              let sender = req.application.runeWeaver.apnsSender
        else { throw Abort(.badRequest, reason: "Missing activity id.") }
        _ = await sender.deviceStore.removeLiveActivity(id: id)
        return APNsOKResponse()
    }
}
