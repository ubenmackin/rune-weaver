// Rune Weaver Core — Conversation turns, message roles, and context helpers.

import Foundation

/// A single turn in a conversation history.
public struct Message: Sendable, Codable, Equatable, Identifiable {
    /// Prefix marking the rolling summary of truncated turns.
    public static let rollingSummaryPrefix = "Earlier in this conversation:"

    /// Conversation role for this message.
    public enum Role: String, Sendable, Codable, Equatable {
        /// Developer- or system-provided instructions.
        case system
        /// Human input (text or voice transcription).
        case user
        /// Model output, possibly including tool calls.
        case assistant
        /// Result returned from a tool execution.
        case tool
    }

    /// Unique identifier for this message.
    public let id: UUID
    /// Who produced this message.
    public let role: Role
    /// Text content of the message.
    public let content: String
    /// Media references attached to this message, if any.
    /// Persisted as references only; bytes live in the media store.
    public let media: [MediaReference]?
    /// Tool-call identifier this message answers, if `role == .tool`.
    public let toolCallID: String?
    /// Whether a `tool`-role message represents a failure.
    public let isError: Bool?
    /// Category of a `tool`-role failure, mirroring the bus taxonomy so history reloads
    /// render the same status badge as the live turn. Nil for successes and for rows
    /// written before the category was persisted, which degrade to the generic error badge.
    public let errorKind: ToolErrorKind?
    /// Model reasoning or Chain-of-Thought text, if produced during this turn.
    public let reasoning: String?
    /// Process exit status of a `tool`-role result, recorded directly by the tool. Persisted as
    /// typed metadata so history reloads render the same exit badge as the live turn without parsing
    /// untrusted content.
    public let exitCode: Int32?
    /// Creation timestamp. The conversation store quantizes this to whole milliseconds on append so
    /// the live stamp and the reloaded history share one instant across persistence round-trips.
    public private(set) var createdAt: Date

    /// Creates a new message.
    public init(
        id: UUID = UUID(),
        role: Role,
        content: String,
        media: [MediaReference]? = nil,
        toolCallID: String? = nil,
        isError: Bool? = nil,
        errorKind: ToolErrorKind? = nil,
        createdAt: Date = Date(),
        reasoning: String? = nil,
        exitCode: Int32? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.media = media
        self.toolCallID = toolCallID
        self.isError = isError
        self.errorKind = errorKind
        self.createdAt = createdAt
        self.reasoning = reasoning
        self.exitCode = exitCode
    }

    /// Returns a copy stamped with the given creation instant.
    public func withCreatedAt(_ createdAt: Date) -> Message {
        var copy = self
        copy.createdAt = createdAt
        return copy
    }

    /// Returns a copy with updated content, preserving other properties.
    public func withContent(_ content: String) -> Message {
        Message(
            id: id,
            role: role,
            content: content,
            media: media,
            toolCallID: toolCallID,
            isError: isError,
            errorKind: errorKind,
            createdAt: createdAt,
            reasoning: reasoning,
            exitCode: exitCode
        )
    }

    /// Returns a copy with updated media, preserving other properties.
    public func withMedia(_ media: [MediaReference]?) -> Message {
        Message(
            id: id,
            role: role,
            content: content,
            media: media,
            toolCallID: toolCallID,
            isError: isError,
            errorKind: errorKind,
            createdAt: createdAt,
            reasoning: reasoning,
            exitCode: exitCode
        )
    }

    /// Returns a copy with updated reasoning, preserving other properties.
    public func withReasoning(_ reasoning: String?) -> Message {
        Message(
            id: id,
            role: role,
            content: content,
            media: media,
            toolCallID: toolCallID,
            isError: isError,
            errorKind: errorKind,
            createdAt: createdAt,
            reasoning: reasoning,
            exitCode: exitCode
        )
    }
}

extension [Message] {
    /// Returns the history with the system prompt first, without duplication.
    public func withSystemPrompt(_ prompt: String?) -> [Message] {
        guard let prompt, !prompt.isEmpty else {
            return self
        }
        let promptMessage = Message(role: .system, content: prompt)
        guard let first, first.role == .system else {
            return [promptMessage] + self
        }
        if first.content == prompt {
            return self
        }
        if first.content.hasPrefix(Message.rollingSummaryPrefix) {
            var rest = self
            if rest.count > 1, rest[1].role == .system, !rest[1].content.hasPrefix(Message.rollingSummaryPrefix) {
                rest.remove(at: 1)
            }
            return [promptMessage] + rest
        }
        return [promptMessage] + Array(dropFirst())
    }
}
