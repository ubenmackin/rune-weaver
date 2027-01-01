// Rune Weaver iOS — Chat, Session, Media, and Voice REST extensions.

import Foundation

extension RuneWeaverAPIClient {
    // MARK: - Sessions

    func fetchSessions(includeArchived: Bool = false, spaceId: String? = nil) async throws -> [SessionSummaryDTO] {
        var items = [URLQueryItem(name: "include_archived", value: includeArchived ? "true" : "false")]
        if let spaceId, !spaceId.isEmpty {
            items.append(URLQueryItem(name: "spaceId", value: spaceId))
        }
        let response: SessionsResponseDTO = try await get("sessions", queryItems: items)
        return response.sessions
    }

    func fetchSession(id: UUID) async throws -> ConversationSessionDTO {
        try await get("sessions/\(id.uuidString)")
    }

    func fetchSessionToolActions(id: UUID) async throws -> [SessionMessageToolActionsDTO] {
        let response: SessionToolActionsResponseDTO = try await get("sessions/\(id.uuidString)/tool-actions")
        return response.actions
    }

    func fetchLiveTurn(id: UUID) async throws -> LiveTurnResponseDTO {
        try await get("sessions/\(id.uuidString)/live-turn")
    }

    func patchSession(id: UUID, title: String? = nil, spaceId: UUID? = nil, clearSpace: Bool = false) async throws {
        let body = UpdateSessionRequestDTO(title: title, spaceId: clearSpace ? nil : spaceId, clearSpace: clearSpace ? true : nil)
        let encoded = try encoder.encode(body)
        _ = try await send(method: "PATCH", path: "sessions/\(id.uuidString)", body: encoded)
    }

    func archiveSession(id: UUID) async throws {
        _ = try await send(method: "POST", path: "sessions/\(id.uuidString)/archive", body: Data("{}".utf8))
    }

    func deleteSession(id: UUID) async throws {
        _ = try await send(method: "DELETE", path: "sessions/\(id.uuidString)", body: nil)
    }

    // MARK: - Media

    func uploadMedia(fileName: String, data: Data) async throws -> MediaUploadResponseDTO {
        let request = MediaUploadRequestDTO(fileName: fileName, dataBase64: data.base64EncodedString())
        let encoded = try encoder.encode(request)
        let responseData = try await send(
            method: "POST",
            path: "media/uploads",
            body: encoded,
            timeoutInterval: 45
        )
        do {
            return try decoder.decode(MediaUploadResponseDTO.self, from: responseData)
        } catch {
            throw RWAPIError.decoding(error.localizedDescription)
        }
    }

    func fetchMediaData(id: UUID) async throws -> Data {
        try await send(method: "GET", path: "media/\(id.uuidString)", body: nil, timeoutInterval: 30)
    }

    // MARK: - Voice

    func fetchVoiceStatus() async throws -> VoiceStatusDTO {
        try await get("voice/status")
    }

    func transcribeAudio(data: Data, contentType: String = "audio/mp4", language: String? = nil) async throws -> STTResultDTO {
        var items: [URLQueryItem] = []
        if let language, !language.isEmpty {
            items.append(URLQueryItem(name: "language", value: language))
        }
        let responseData = try await send(
            method: "POST",
            path: "voice/transcribe",
            queryItems: items,
            body: data,
            contentType: contentType,
            timeoutInterval: 45
        )
        do {
            return try decoder.decode(STTResultDTO.self, from: responseData)
        } catch {
            throw RWAPIError.decoding(error.localizedDescription)
        }
    }
}
