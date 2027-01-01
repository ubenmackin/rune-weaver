// Rune Weaver Server — Direct-to-APNs ES256 JWT sender using CryptoKit + URLSession HTTP/2.

import CryptoKit
import Foundation
import RuneWeaverCore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Injectable HTTP transport so APNs tests remain hermetic.
public protocol APNsTransport: Sendable {
    func send(request: URLRequest) async throws -> (data: Data, httpStatus: Int)
}

public struct URLSessionAPNsTransport: APNsTransport {
    public init() {}

    public func send(request: URLRequest) async throws -> (data: Data, httpStatus: Int) {
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (data, status)
    }
}

public struct NoOpAPNsTransport: APNsTransport {
    public init() {}

    public func send(request _: URLRequest) async throws -> (data: Data, httpStatus: Int) {
        (Data(), 200)
    }
}

public struct APNsAlertPayload: Sendable, Equatable {
    public let title: String
    public let body: String
    public let category: String
    public let approvalID: UUID?
    public let sessionID: UUID?
    public let toolName: String?
    public let displayTarget: String?
    public let severity: String?
    public let url: String?
    public let collapseID: String?
    public let threadID: String?

    public init(
        title: String,
        body: String,
        category: String = "RW_BRIEFING",
        approvalID: UUID? = nil,
        sessionID: UUID? = nil,
        toolName: String? = nil,
        displayTarget: String? = nil,
        severity: String? = nil,
        url: String? = nil,
        collapseID: String? = nil,
        threadID: String? = nil
    ) {
        self.title = title
        self.body = body
        self.category = category
        self.approvalID = approvalID
        self.sessionID = sessionID
        self.toolName = toolName
        self.displayTarget = displayTarget
        self.severity = severity
        self.url = url
        self.collapseID = collapseID
        self.threadID = threadID
    }
}

public struct APNsLiveActivityContentState: Sendable, Codable, Equatable {
    public let status: String
    public let phaseLabel: String
    public let toolName: String?
    public let needsApproval: Bool
    public let wispMood: String
    public let updatedAt: Double

    public init(
        status: String,
        phaseLabel: String,
        toolName: String? = nil,
        needsApproval: Bool = false,
        wispMood: String = "working",
        updatedAt: Double = Date().timeIntervalSince1970
    ) {
        self.status = status
        self.phaseLabel = phaseLabel
        self.toolName = toolName
        self.needsApproval = needsApproval
        self.wispMood = wispMood
        self.updatedAt = updatedAt
    }
}

public struct APNsDeliveryResult: Sendable, Codable, Equatable {
    public let delivered: Int
    public let totalTargets: Int
    public let errors: [String]

    public init(delivered: Int, totalTargets: Int, errors: [String] = []) {
        self.delivered = delivered
        self.totalTargets = totalTargets
        self.errors = errors
    }
}

/// Direct-to-APNs sender signing ES256 provider JWTs via CryptoKit (zero external deps).
public actor APNsSender {
    public let keyStore: any APNsKeyStoring
    public let deviceStore: APNsDeviceStore
    public let transport: any APNsTransport
    public let notificationsBox: NotificationsConfigBox

    private var cachedJWT: String?
    private var cachedJWTKeyID: String?
    private var cachedJWTTeamID: String?
    private var cachedJWTIssuedAt: Date?

    private static let tokenReuseWindowSeconds: TimeInterval = 50 * 60

    public init(
        keyStore: any APNsKeyStoring,
        deviceStore: APNsDeviceStore,
        transport: any APNsTransport = URLSessionAPNsTransport(),
        notificationsBox: NotificationsConfigBox = NotificationsConfigBox()
    ) {
        self.keyStore = keyStore
        self.deviceStore = deviceStore
        self.transport = transport
        self.notificationsBox = notificationsBox
    }

    public func invalidateCachedToken() {
        cachedJWT = nil
        cachedJWTKeyID = nil
        cachedJWTTeamID = nil
        cachedJWTIssuedAt = nil
    }

    public func isConfigured() -> Bool {
        let config = notificationsBox.current
        guard config.apnsEnabled,
              !config.apnsTeamId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !config.apnsKeyId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              keyStore.hasKey()
        else { return false }
        return true
    }

    /// Mints or returns a cached ES256 provider JWT for APNs HTTP/2 requests.
    public func providerJWT(now: Date = Date()) throws -> String {
        let config = notificationsBox.current
        let teamID = config.apnsTeamId.trimmingCharacters(in: .whitespacesAndNewlines)
        let keyID = config.apnsKeyId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !teamID.isEmpty, !keyID.isEmpty, let pem = keyStore.loadKeyPEM() else {
            throw APNsKeyError.invalidPEM
        }
        if let jwt = cachedJWT,
           cachedJWTKeyID == keyID,
           cachedJWTTeamID == teamID,
           let issuedAt = cachedJWTIssuedAt,
           now.timeIntervalSince(issuedAt) < Self.tokenReuseWindowSeconds
        {
            return jwt
        }
        let jwt = try Self.mintES256JWT(pem: pem, teamID: teamID, keyID: keyID, issuedAt: now)
        cachedJWT = jwt
        cachedJWTKeyID = keyID
        cachedJWTTeamID = teamID
        cachedJWTIssuedAt = now
        return jwt
    }

    public static func mintES256JWT(pem: String, teamID: String, keyID: String, issuedAt: Date = Date()) throws -> String {
        let privateKey = try P256.Signing.PrivateKey(pemRepresentation: pem)
        let headerJSON = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": keyID], options: [.sortedKeys])
        let claimsJSON = try JSONSerialization.data(
            withJSONObject: ["iss": teamID, "iat": Int(issuedAt.timeIntervalSince1970)],
            options: [.sortedKeys]
        )
        let signingInput = "\(base64URL(headerJSON)).\(base64URL(claimsJSON))"
        let signature = try privateKey.signature(for: Data(signingInput.utf8))
        return "\(signingInput).\(base64URL(signature.rawRepresentation))"
    }

    public static func buildAlertBody(payload: APNsAlertPayload, privacyMode: String) throws -> Data {
        let isMinimal = privacyMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "rich"
        let alertTitle = isMinimal ? "Rune Weaver" : payload.title
        let alertBody: String = if isMinimal {
            payload.category == "RW_APPROVAL" ? "Action needs your approval." : "New update from Weaver."
        } else {
            payload.body
        }
        var aps: [String: Any] = [
            "alert": ["title": alertTitle, "body": alertBody],
            "sound": "default",
            "category": payload.category,
            "mutable-content": 1
        ]
        if let threadID = payload.threadID, !threadID.isEmpty {
            aps["thread-id"] = threadID
        }
        var root: [String: Any] = [
            "aps": aps,
            "privacy": isMinimal ? "minimal" : "rich"
        ]
        if let approvalID = payload.approvalID { root["approvalId"] = approvalID.uuidString }
        if let sessionID = payload.sessionID { root["sessionId"] = sessionID.uuidString }
        if let url = payload.url, !url.isEmpty { root["url"] = url }
        if !isMinimal {
            if let toolName = payload.toolName { root["toolName"] = toolName }
            if let target = payload.displayTarget { root["displayTarget"] = target }
            if let severity = payload.severity { root["severity"] = severity }
        }
        return try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }

    public func broadcastAlert(_ payload: APNsAlertPayload) async -> APNsDeliveryResult {
        let config = notificationsBox.current
        guard isConfigured() else {
            return APNsDeliveryResult(delivered: 0, totalTargets: 0, errors: [])
        }
        let devices = await deviceStore.allDevices()
        guard !devices.isEmpty else {
            return APNsDeliveryResult(delivered: 0, totalTargets: 0, errors: [])
        }
        let jwt: String
        let body: Data
        do {
            jwt = try providerJWT()
            body = try Self.buildAlertBody(payload: payload, privacyMode: config.apnsPrivacyMode)
        } catch {
            return APNsDeliveryResult(delivered: 0, totalTargets: devices.count, errors: [error.localizedDescription])
        }

        var delivered = 0
        var errors: [String] = []
        for device in devices {
            let host = device.environment == "production" ? "api.push.apple.com" : "api.sandbox.push.apple.com"
            guard let url = URL(string: "https://\(host)/3/device/\(device.deviceToken)") else { continue }
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.httpMethod = "POST"
            request.setValue("bearer \(jwt)", forHTTPHeaderField: "authorization")
            request.setValue(device.bundleID, forHTTPHeaderField: "apns-topic")
            request.setValue("alert", forHTTPHeaderField: "apns-push-type")
            request.setValue("10", forHTTPHeaderField: "apns-priority")
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            if let collapseID = payload.collapseID, !collapseID.isEmpty {
                request.setValue(String(collapseID.prefix(64)), forHTTPHeaderField: "apns-collapse-id")
            }
            request.httpBody = body

            do {
                let (data, status) = try await transport.send(request: request)
                if (200 ... 299).contains(status) {
                    delivered += 1
                } else {
                    let reason = String(data: data, encoding: .utf8) ?? "HTTP \(status)"
                    if status == 410 || (status == 400 && reason.contains("BadDeviceToken")) {
                        await deviceStore.removeDevice(token: device.deviceToken)
                    }
                    errors.append("APNs \(status): \(reason)")
                }
            } catch {
                errors.append(error.localizedDescription)
            }
        }
        return APNsDeliveryResult(delivered: delivered, totalTargets: devices.count, errors: errors)
    }

    public func broadcastLiveActivityUpdate(
        runID: UUID?,
        sessionID: UUID?,
        event: String,
        state: APNsLiveActivityContentState,
        now: Date = Date()
    ) async -> APNsDeliveryResult {
        let config = notificationsBox.current
        guard isConfigured() else {
            return APNsDeliveryResult(delivered: 0, totalTargets: 0, errors: [])
        }
        let targets = await deviceStore.liveActivities(matchingRunID: runID, sessionID: sessionID)
        guard !targets.isEmpty else {
            return APNsDeliveryResult(delivered: 0, totalTargets: 0, errors: [])
        }
        let jwt: String
        let body: Data
        do {
            jwt = try providerJWT(now: now)
            body = try Self.buildLiveActivityBody(event: event, state: state, now: now)
        } catch {
            return APNsDeliveryResult(delivered: 0, totalTargets: targets.count, errors: [error.localizedDescription])
        }
        let bundleID = config.apnsBundleId.trimmingCharacters(in: .whitespacesAndNewlines)
        let topic = "\(bundleID.isEmpty ? "com.volcrypt.RuneWeaver" : bundleID).push-type.liveactivity"

        var delivered = 0
        var errors: [String] = []
        for target in targets {
            let host = target.environment == "production" ? "api.push.apple.com" : "api.sandbox.push.apple.com"
            guard let url = URL(string: "https://\(host)/3/device/\(target.pushToken)") else { continue }
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.httpMethod = "POST"
            request.setValue("bearer \(jwt)", forHTTPHeaderField: "authorization")
            request.setValue(topic, forHTTPHeaderField: "apns-topic")
            request.setValue("liveactivity", forHTTPHeaderField: "apns-push-type")
            request.setValue("10", forHTTPHeaderField: "apns-priority")
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.httpBody = body

            do {
                let (data, status) = try await transport.send(request: request)
                if (200 ... 299).contains(status) {
                    delivered += 1
                    if event == "end" {
                        await deviceStore.removeLiveActivity(id: target.activityID)
                    }
                } else {
                    let reason = String(data: data, encoding: .utf8) ?? "HTTP \(status)"
                    if status == 410 || (status == 400 && reason.contains("BadDeviceToken")) {
                        await deviceStore.removeLiveActivity(id: target.activityID)
                    }
                    errors.append("APNs LA \(status): \(reason)")
                }
            } catch {
                errors.append(error.localizedDescription)
            }
        }
        return APNsDeliveryResult(delivered: delivered, totalTargets: targets.count, errors: errors)
    }

    public static func buildLiveActivityBody(event: String, state: APNsLiveActivityContentState, now: Date = Date()) throws -> Data {
        let encodedState = try JSONEncoder().encode(state)
        let stateObject = try JSONSerialization.jsonObject(with: encodedState)
        var aps: [String: Any] = [
            "timestamp": Int(now.timeIntervalSince1970),
            "event": event,
            "content-state": stateObject
        ]
        if event == "end" {
            aps["dismissal-date"] = Int(now.addingTimeInterval(60).timeIntervalSince1970)
        }
        return try JSONSerialization.data(withJSONObject: ["aps": aps], options: [.sortedKeys])
    }

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
