// Rune Weaver Core — Media artifact value types and fixed size limits.

import Foundation

/// Content-validated family of a stored media artifact.
public enum MediaKind: String, Sendable, Codable, Equatable {
    case image
    case pdf
    case textFile
}

/// Origin that produced a stored media artifact.
public enum MediaSource: String, Sendable, Codable, Equatable {
    case chatAttachment
    case generatedImage
    case presentedImage
    case fileView
}

/// Persisted pointer to stored media bytes; messages carry this, never the bytes.
public struct MediaReference: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let kind: MediaKind
    public let fileName: String
    public let mimeType: String
    public let byteCount: Int
    public let source: MediaSource

    /// Creates a media reference. id: Stable artifact identifier.
    public init(id: UUID, kind: MediaKind, fileName: String, mimeType: String, byteCount: Int, source: MediaSource) {
        self.id = id
        self.kind = kind
        self.fileName = fileName
        self.mimeType = mimeType
        self.byteCount = byteCount
        self.source = source
    }
}

/// Fixed bounds for media intake and model-facing copies, not configurable.
public enum MediaLimits {
    public static let maxAttachmentsPerMessage = 4
    public static let maxImageBytes = 10 * 1024 * 1024
    public static let maxPDFBytes = 25 * 1024 * 1024
    public static let maxTextBytes = 1 * 1024 * 1024
    public static let maxTotalChatBytes = 32 * 1024 * 1024
    public static let maxModelTextChars = 50000
    public static let maxImageGenerationPromptChars = 4000
}
