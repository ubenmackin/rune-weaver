// Rune Weaver iOS — Direct-to-APNs device & Live Activity registration REST calls.

import Foundation

struct APNsTestPushResponseDTO: Sendable, Codable, Equatable {
    let delivered: Int
    let totalTargets: Int
    let errors: [String]
}

extension RuneWeaverAPIClient {
    func registerAPNsDevice(token: String, environment: String, deviceName: String?) async throws {
        struct Payload: Encodable {
            let deviceToken: String
            let environment: String
            let deviceName: String?
        }
        let encoded = try encoder.encode(Payload(deviceToken: token, environment: environment, deviceName: deviceName))
        _ = try await send(method: "POST", path: "push/apns/devices", body: encoded)
    }

    func unregisterAPNsDevice(token: String) async throws {
        _ = try await send(method: "DELETE", path: "push/apns/devices/\(token)", body: nil)
    }

    func registerLiveActivityToken(
        activityID: String,
        pushToken: String,
        runID: UUID?,
        sessionID: UUID?,
        environment: String
    ) async throws {
        struct Payload: Encodable {
            let activityID: String
            let pushToken: String
            let runID: UUID?
            let sessionID: UUID?
            let environment: String
        }
        let encoded = try encoder.encode(Payload(
            activityID: activityID,
            pushToken: pushToken,
            runID: runID,
            sessionID: sessionID,
            environment: environment
        ))
        _ = try await send(method: "POST", path: "push/apns/live-activities", body: encoded)
    }

    func unregisterLiveActivityToken(activityID: String) async throws {
        _ = try await send(method: "DELETE", path: "push/apns/live-activities/\(activityID)", body: nil)
    }

    func sendAPNsTestPush() async throws -> APNsTestPushResponseDTO {
        let data = try await send(method: "POST", path: "push/apns/test", body: Data("{}".utf8))
        do {
            return try decoder.decode(APNsTestPushResponseDTO.self, from: data)
        } catch {
            throw RWAPIError.decoding(error.localizedDescription)
        }
    }
}
