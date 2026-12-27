// Rune Weaver Server — WebSocket wire typealiases, inbound classification, and stream chunking.

import Foundation
import RuneWeaverCore
import Vapor

/// WebSocket wire shapes, single-sourced from `RuneWeaverCore`.
public typealias WSChatMessage = RuneWeaverCore.WSChatMessage
/// Approval decision frame, single-sourced from core.
public typealias WSDecisionMessage = RuneWeaverCore.WSDecisionMessage
/// Streamed chat delta, single-sourced from core.
public typealias WSStreamDelta = RuneWeaverCore.WSStreamDelta
/// Terminal chat frame, single-sourced from core.
public typealias WSStreamDone = RuneWeaverCore.WSStreamDone
/// Live approval prompt, single-sourced from core.
public typealias WSApprovalPrompt = RuneWeaverCore.WSApprovalPrompt
/// Error frame, single-sourced from core.
public typealias WSErrorFrame = RuneWeaverCore.WSErrorFrame
/// Tool start frame, single-sourced from core.
public typealias WSToolStartFrame = RuneWeaverCore.WSToolStartFrame
/// Tool end frame, single-sourced from core.
public typealias WSToolEndFrame = RuneWeaverCore.WSToolEndFrame
/// Cancel message, single-sourced from core.
public typealias WSCancelMessage = RuneWeaverCore.WSCancelMessage
/// Per-tool cancel message, single-sourced from core.
public typealias WSToolCancelMessage = RuneWeaverCore.WSToolCancelMessage
/// Voice playback stop message (barge-in), single-sourced from core.
public typealias WSVoiceStopMessage = RuneWeaverCore.WSVoiceStopMessage
/// Cancelled confirmation frame, single-sourced from core.
public typealias WSCancelledFrame = RuneWeaverCore.WSCancelledFrame
/// Mid-turn degraded-tool notice, single-sourced from core.
public typealias WSWarningFrame = RuneWeaverCore.WSWarningFrame
/// Generic indeterminate tool progress, single-sourced from core.
public typealias WSToolProgressFrame = RuneWeaverCore.WSToolProgressFrame

/// Classifies one inbound WebSocket text frame.
public enum WSInboundKind: Sendable, Equatable {
    /// A chat message with user text.
    case chat(WSChatMessage)
    /// An approval decision for a pending request.
    case decision(WSDecisionMessage)
    /// A request to cancel the active turn.
    case cancel(WSCancelMessage)
    /// A request to cancel one running tool call, leaving its turn alive.
    case toolCancel(WSToolCancelMessage)
    /// A request to stop queued or active TTS playback for a session.
    case voiceStop(WSVoiceStopMessage)
    /// A frame that is neither chat, decision, cancel, tool cancel, nor voice stop.
    case unknown
}

private struct WSCancelFramePeek: Codable, Sendable {
    let type: String?
    let sessionID: UUID?
    let text: String?
    let id: UUID?
}

extension WSInboundKind {
    /// Classifies raw socket text into a chat, decision, cancel, tool-cancel, or unknown kind.
    /// - Parameter text: Raw socket text frame.
    /// - Returns: The inbound kind, or `unknown` when no shape decodes.
    public static func classify(_ text: String) -> WSInboundKind {
        guard let data = text.data(using: .utf8) else { return .unknown }
        let peek: WSCancelFramePeek? = {
            do {
                return try JSONDecoder().decode(WSCancelFramePeek.self, from: data)
            } catch {
                return nil
            }
        }()
        let hasText = !(peek?.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        // A decision is identified by its required `id` plus `approved` pair and is classified
        // before chat content sniffing: a payload can carry both a stray text field and an approval
        // decision, and preferring chat would drop the decision so the request stays pending.
        do {
            let decision = try JSONDecoder().decode(WSDecisionMessage.self, from: data)
            return .decision(decision)
        } catch {
            RuneWeaverLog.server.debug("WSInboundKind.classify: not a decision message: \(error.localizedDescription)")
        }
        // A per-tool cancel carries an explicit discriminator plus a call identifier, so it is
        // matched before chat sniffing: its optional `reason` never masquerades as chat text, and a
        // malformed frame falls through to unknown instead of aborting a whole turn.
        if peek?.type == "tool_cancel" {
            do {
                let toolCancel = try JSONDecoder().decode(WSToolCancelMessage.self, from: data)
                return .toolCancel(toolCancel)
            } catch {
                RuneWeaverLog.server.warning("WSInboundKind.classify: failed to decode WSToolCancelMessage: \(error.localizedDescription)")
                return .unknown
            }
        }
        if peek?.type == "voice_stop" {
            return .voiceStop(WSVoiceStopMessage(sessionID: peek?.sessionID))
        }
        do {
            let chat = try JSONDecoder().decode(WSChatMessage.self, from: data)
            if !chat.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .chat(chat)
            }
        } catch {
            RuneWeaverLog.server.debug("WSInboundKind.classify: not a chat message: \(error.localizedDescription)")
        }
        // Cancel frames are only honored without text: text reaching here indicates ambiguity,
        // and canceling on ambiguity could abort an active turn the user never asked to stop.
        if peek?.type == "cancel" {
            return hasText ? .unknown : .cancel(WSCancelMessage(sessionID: peek?.sessionID))
        }
        return .unknown
    }
}

/// Splits final assistant text into streamed delta chunks.
public enum WSStreaming {
    /// Default characters per delta frame.
    public static let defaultChunkSize = 200

    /// Splits text into non-empty delta chunks.
    public static func deltas(for text: String, chunkSize: Int = defaultChunkSize) -> [String] {
        guard !text.isEmpty else { return [] }
        guard chunkSize > 0 else { return [text] }
        var chunks: [String] = []
        var start = text.startIndex
        while start < text.endIndex {
            let end = text.index(start, offsetBy: chunkSize, limitedBy: text.endIndex) ?? text.endIndex
            chunks.append(String(text[start ..< end]))
            start = end
        }
        return chunks
    }
}
