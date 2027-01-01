// Rune Weaver iOS — Wire DTOs and WebSocket payloads for Chat, Media, and Voice.

import Foundation

/// Decodes server dates emitted as ISO-8601 (with or without fractions) or Unix epoch seconds.
enum FlexibleDateDecoder {
    static func decodeDate(from decoder: any Decoder) throws -> Date {
        let container = try decoder.singleValueContainer()
        if let seconds = try? container.decode(Double.self) {
            return Date(timeIntervalSince1970: seconds)
        }
        let raw = try container.decode(String.self)
        if let parsed = parseISO8601(raw) {
            return parsed
        }
        throw DecodingError.dataCorruptedError(
            in: container,
            debugDescription: "Unrecognized date format: \(raw)"
        )
    }

    static func parseISO8601(_ raw: String) -> Date? {
        let withFractions = ISO8601DateFormatter()
        withFractions.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractions.date(from: raw) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: raw)
    }

    static func makeJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(decodeDate(from:))
        return decoder
    }
}

/// Fixed client-side bounds mirroring `MediaLimits` on RuneWeaverCore.
enum ClientMediaLimits {
    static let maxAttachmentsPerMessage = 4
    static let maxImageBytes = 10 * 1024 * 1024
    static let maxPDFBytes = 25 * 1024 * 1024
    static let maxTextBytes = 1 * 1024 * 1024
    static let maxTotalChatBytes = 32 * 1024 * 1024

    static func validate(existingBytes: Int, existingCount: Int, newByteCount: Int, isPDF: Bool, isImage: Bool) -> String? {
        if existingCount >= maxAttachmentsPerMessage {
            return "At most \(maxAttachmentsPerMessage) attachments per message."
        }
        if isImage, newByteCount > maxImageBytes {
            return "Image exceeds the 10 MB attachment limit."
        }
        if isPDF, newByteCount > maxPDFBytes {
            return "PDF exceeds the 25 MB attachment limit."
        }
        if !isImage, !isPDF, newByteCount > maxTextBytes {
            return "Text file exceeds the 1 MB attachment limit."
        }
        if existingBytes + newByteCount > maxTotalChatBytes {
            return "Total attachments exceed the 32 MB message limit."
        }
        return nil
    }
}

// MARK: - Sessions & Messages

struct SessionSummaryDTO: Sendable, Codable, Equatable, Identifiable {
    let id: UUID
    let title: String
    let messageCount: Int
    let summary: String?
    let createdAt: Date
    let updatedAt: Date
    let source: String?
    let goalId: UUID?
    let spaceId: UUID?
    let parentSessionID: UUID?
    let isArchived: Bool

    init(
        id: UUID,
        title: String,
        messageCount: Int,
        summary: String?,
        createdAt: Date,
        updatedAt: Date,
        source: String?,
        goalId: UUID?,
        spaceId: UUID?,
        parentSessionID: UUID?,
        isArchived: Bool
    ) {
        self.id = id
        self.title = title
        self.messageCount = messageCount
        self.summary = summary
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.source = source
        self.goalId = goalId
        self.spaceId = spaceId
        self.parentSessionID = parentSessionID
        self.isArchived = isArchived
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        messageCount = try container.decodeIfPresent(Int.self, forKey: .messageCount) ?? 0
        summary = try container.decodeIfPresent(String.self, forKey: .summary)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        source = try container.decodeIfPresent(String.self, forKey: .source)
        goalId = try container.decodeIfPresent(UUID.self, forKey: .goalId)
        spaceId = try container.decodeIfPresent(UUID.self, forKey: .spaceId)
        parentSessionID = try container.decodeIfPresent(UUID.self, forKey: .parentSessionID)
        isArchived = try container.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
    }

    private var normalizedSource: String {
        source?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    }

    var isScheduledSession: Bool { normalizedSource == "scheduler" }
    var isHeartbeatSession: Bool { normalizedSource == "heartbeat" }
    var isWebhookSession: Bool { normalizedSource == "webhook" }
    var isGoalSession: Bool { normalizedSource == "goal" || goalId != nil }

    var isAutomationSession: Bool {
        isScheduledSession || isHeartbeatSession || isWebhookSession || isGoalSession
    }
}

struct SessionsResponseDTO: Sendable, Codable, Equatable {
    let sessions: [SessionSummaryDTO]
    let count: Int
}

struct MediaReferenceDTO: Sendable, Codable, Equatable, Identifiable {
    let id: UUID
    let kind: String
    let fileName: String
    let mimeType: String
    let byteCount: Int
    let source: String?

    var isImage: Bool {
        kind.lowercased() == "image" || mimeType.lowercased().hasPrefix("image/")
    }
}

struct MediaUploadRequestDTO: Sendable, Codable, Equatable {
    let fileName: String
    let dataBase64: String
}

struct MediaUploadResponseDTO: Sendable, Codable, Equatable {
    let mediaID: UUID
    let kind: String
    let fileName: String
    let mimeType: String
    let byteCount: Int
}

struct ToolResultDTO: Sendable, Codable, Equatable {
    let output: String?
    let isError: Bool?
    let errorKind: String?
    let exitCode: Int32?

    init(output: String? = nil, isError: Bool? = nil, errorKind: String? = nil, exitCode: Int32? = nil) {
        self.output = output
        self.isError = isError
        self.errorKind = errorKind
        self.exitCode = exitCode
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        output = try container.decodeIfPresent(String.self, forKey: .output)
        isError = try container.decodeIfPresent(Bool.self, forKey: .isError)
        errorKind = try container.decodeIfPresent(String.self, forKey: .errorKind)
        exitCode = try container.decodeIfPresent(Int32.self, forKey: .exitCode)
    }

    private enum CodingKeys: String, CodingKey {
        case output
        case isError
        case errorKind
        case exitCode
    }
}

struct ToolActionDTO: Sendable, Codable, Equatable, Identifiable {
    var id: String { callID }
    let toolName: String
    let callID: String
    let argumentsJSON: String?
    let result: ToolResultDTO?
    let roundIndex: Int?
}

struct SessionMessageToolActionsDTO: Sendable, Codable, Equatable {
    let messageID: UUID
    let actions: [ToolActionDTO]
    let completedAt: Double?
}

struct SessionToolActionsResponseDTO: Sendable, Codable, Equatable {
    let sessionID: UUID
    let actions: [SessionMessageToolActionsDTO]
}

struct MessageDTO: Sendable, Codable, Equatable, Identifiable {
    let id: UUID
    let role: String
    let content: String
    let media: [MediaReferenceDTO]?
    let toolCallID: String?
    let isError: Bool?
    let errorKind: String?
    let reasoning: String?
    let exitCode: Int32?
    let createdAt: Date
}

struct ConversationSessionDTO: Sendable, Codable, Equatable, Identifiable {
    let id: UUID
    let title: String?
    let messages: [MessageDTO]
    let summary: String?
    let createdAt: Date
    let updatedAt: Date
    let source: String?
    let goalId: UUID?
    let spaceId: UUID?
    let parentSessionID: UUID?
    let isArchived: Bool

    init(
        id: UUID,
        title: String?,
        messages: [MessageDTO],
        summary: String?,
        createdAt: Date,
        updatedAt: Date,
        source: String?,
        goalId: UUID?,
        spaceId: UUID?,
        parentSessionID: UUID?,
        isArchived: Bool
    ) {
        self.id = id
        self.title = title
        self.messages = messages
        self.summary = summary
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.source = source
        self.goalId = goalId
        self.spaceId = spaceId
        self.parentSessionID = parentSessionID
        self.isArchived = isArchived
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        messages = try container.decodeIfPresent([MessageDTO].self, forKey: .messages) ?? []
        summary = try container.decodeIfPresent(String.self, forKey: .summary)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        source = try container.decodeIfPresent(String.self, forKey: .source)
        goalId = try container.decodeIfPresent(UUID.self, forKey: .goalId)
        spaceId = try container.decodeIfPresent(UUID.self, forKey: .spaceId)
        parentSessionID = try container.decodeIfPresent(UUID.self, forKey: .parentSessionID)
        isArchived = try container.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
    }
}

struct LiveTurnResponseDTO: Sendable, Codable, Equatable {
    let active: Bool
    let sessionID: UUID
    let text: String
    let reasoning: String
    let toolActions: [ToolActionDTO]
    let totalTokens: Int?
    let warnings: [String]

    init(
        active: Bool,
        sessionID: UUID,
        text: String,
        reasoning: String,
        toolActions: [ToolActionDTO],
        totalTokens: Int?,
        warnings: [String]
    ) {
        self.active = active
        self.sessionID = sessionID
        self.text = text
        self.reasoning = reasoning
        self.toolActions = toolActions
        self.totalTokens = totalTokens
        self.warnings = warnings
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        active = try container.decodeIfPresent(Bool.self, forKey: .active) ?? false
        sessionID = try container.decode(UUID.self, forKey: .sessionID)
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        reasoning = try container.decodeIfPresent(String.self, forKey: .reasoning) ?? ""
        toolActions = try container.decodeIfPresent([ToolActionDTO].self, forKey: .toolActions) ?? []
        totalTokens = try container.decodeIfPresent(Int.self, forKey: .totalTokens)
        warnings = try container.decodeIfPresent([String].self, forKey: .warnings) ?? []
    }
}

struct UpdateSessionRequestDTO: Sendable, Codable, Equatable {
    var title: String?
    var spaceId: UUID?
    var clearSpace: Bool?
}

// MARK: - Voice DTOs

struct VoiceDescriptorDTO: Sendable, Codable, Equatable, Identifiable {
    let id: String
    let name: String
    let language: String
    let provider: String
    let quality: String?
}

struct VoiceStatusDTO: Sendable, Codable, Equatable {
    let sttAvailable: Bool?
    let ttsAvailable: Bool?
    let sttProvider: String?
    let ttsProvider: String?
    let voices: [VoiceDescriptorDTO]?
}

struct STTResultDTO: Sendable, Codable, Equatable {
    let text: String
    let language: String?
    let durationMs: Int?
    let provider: String?
    let usedFallback: Bool?
    let fallbackReason: String?
}

// MARK: - WebSocket Outbound & Inbound Chat/Voice Frames

struct WSChatOutboundDTO: Sendable, Codable, Equatable {
    let text: String
    var sessionID: UUID?
    var source: String? = "ios"
    var steer: Bool?
    var speakResponse: Bool?
    var mediaIDs: [UUID]?
    var spaceId: UUID?
}

struct WSCancelOutboundDTO: Sendable, Encodable, Equatable {
    let type = "cancel"
    let sessionID: UUID?
}

struct WSVoiceStopOutboundDTO: Sendable, Encodable, Equatable {
    let type = "voice_stop"
    let sessionID: UUID?
}

struct WSVoiceAudioChunkDTO: Sendable, Codable, Equatable {
    let sessionID: UUID
    let turnID: UUID
    let sequence: Int
    let mimeType: String?
    let audioBase64: String
    let textPreview: String?
    let isFinal: Bool
    let provider: String?
    let usedFallback: Bool?
}

struct WSStreamDoneDTO: Sendable, Codable, Equatable {
    let text: String
    let sessionID: UUID
    let toolActions: [ToolActionDTO]?
    let isParked: Bool?
    let warnings: [String]?
    let completedAt: Double?
    let media: [MediaReferenceDTO]?
}

enum WSChatStreamEvent: Sendable, Equatable {
    case delta(sessionID: UUID?, text: String)
    case reasoningDelta(sessionID: UUID?, text: String)
    case toolStart(sessionID: UUID?, action: ToolActionDTO)
    case toolEnd(sessionID: UUID?, action: ToolActionDTO)
    case warning(sessionID: UUID?, message: String)
    case done(WSStreamDoneDTO)
    case error(sessionID: UUID?, message: String)
    case cancelled(sessionID: UUID?)
    case voiceAudioChunk(WSVoiceAudioChunkDTO)
    case voiceStatusUpdated
}

extension WSChatStreamEvent {
    static func parse(type: String, data: Data, decoder: JSONDecoder = FlexibleDateDecoder.makeJSONDecoder()) -> WSChatStreamEvent? {
        switch type {
        case "delta":
            struct Frame: Decodable { let delta: String; let sessionID: UUID? }
            guard let frame = try? decoder.decode(Frame.self, from: data) else { return nil }
            return .delta(sessionID: frame.sessionID, text: frame.delta)
        case "reasoning_delta":
            struct Frame: Decodable { let delta: String; let sessionID: UUID? }
            guard let frame = try? decoder.decode(Frame.self, from: data) else { return nil }
            return .reasoningDelta(sessionID: frame.sessionID, text: frame.delta)
        case "tool_start":
            struct Frame: Decodable {
                let toolName: String
                let callID: String
                let argumentsJSON: String?
                let sessionID: UUID?
                let roundIndex: Int?
            }
            guard let frame = try? decoder.decode(Frame.self, from: data) else { return nil }
            let action = ToolActionDTO(
                toolName: frame.toolName,
                callID: frame.callID,
                argumentsJSON: frame.argumentsJSON,
                result: nil,
                roundIndex: frame.roundIndex
            )
            return .toolStart(sessionID: frame.sessionID, action: action)
        case "tool_end":
            struct Frame: Decodable {
                let toolName: String
                let callID: String
                let result: ToolResultDTO?
                let sessionID: UUID?
                let roundIndex: Int?
            }
            guard let frame = try? decoder.decode(Frame.self, from: data) else { return nil }
            let action = ToolActionDTO(
                toolName: frame.toolName,
                callID: frame.callID,
                argumentsJSON: nil,
                result: frame.result,
                roundIndex: frame.roundIndex
            )
            return .toolEnd(sessionID: frame.sessionID, action: action)
        case "warning":
            struct Frame: Decodable { let message: String; let sessionID: UUID? }
            guard let frame = try? decoder.decode(Frame.self, from: data) else { return nil }
            return .warning(sessionID: frame.sessionID, message: frame.message)
        case "done":
            guard let frame = try? decoder.decode(WSStreamDoneDTO.self, from: data) else { return nil }
            return .done(frame)
        case "error":
            struct Frame: Decodable { let message: String?; let error: String?; let sessionID: UUID? }
            guard let frame = try? decoder.decode(Frame.self, from: data) else { return nil }
            return .error(sessionID: frame.sessionID, message: frame.message ?? frame.error ?? "Chat error")
        case "cancelled":
            struct Frame: Decodable { let sessionID: UUID? }
            let frame = try? decoder.decode(Frame.self, from: data)
            return .cancelled(sessionID: frame?.sessionID)
        case "voice_audio_chunk":
            guard let frame = try? decoder.decode(WSVoiceAudioChunkDTO.self, from: data) else { return nil }
            return .voiceAudioChunk(frame)
        case "voice_status_updated":
            return .voiceStatusUpdated
        default:
            return nil
        }
    }
}
