// Rune Weaver Core — Conversation persistence helpers for durable history.

import Foundation

/// One `ensureSession` fill bundle: title/source/goal/Space/parent plus the overwrite
/// flag. Grouping them keeps the shared merge helper inside its parameter budget and
/// preserves fill-never-overwrites semantics at every call site.
struct SessionFillFields: Sendable {
    let title: String?
    let source: String?
    let goalID: UUID?
    let spaceID: UUID?
    let parentSessionID: UUID?
    let overwrite: Bool
}

extension ConversationManager {
    /// Single merge point for title/source/goal/parent fills so the memory, disk-hit, and disk-miss
    /// paths converge instead of drifting when one path gains a fix.
    func mergeTitleSource(
        into session: ConversationSession,
        fills: SessionFillFields
    ) -> (session: ConversationSession, changed: Bool) {
        var merged = session
        var changed = false
        if let title = fills.title, fills.overwrite ? merged.title != title : merged.title == nil {
            merged.title = title
            changed = true
        }
        if let source = fills.source, fills.overwrite ? merged.source != source : merged.source == nil {
            merged.source = source
            changed = true
        }
        if let goalID = fills.goalID, fills.overwrite ? merged.goalID != goalID : merged.goalID == nil {
            merged.goalID = goalID
            changed = true
        }
        if let spaceID = fills.spaceID, fills.overwrite ? merged.spaceID != spaceID : merged.spaceID == nil {
            merged.spaceID = spaceID
            changed = true
        }
        if let parentSessionID = fills.parentSessionID, fills.overwrite ? merged.parentSessionID != parentSessionID : merged.parentSessionID == nil {
            merged.parentSessionID = parentSessionID
            changed = true
        }
        return (merged, changed)
    }

    /// Quantizes a timestamp to whole-millisecond precision.
    static func persistedInstant(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded(.down) / 1000)
    }

    /// Copy safe for durable history with transient screenshot pixels removed.
    /// Media references ride along verbatim; only inline pixels are replaced,
    /// keeping surrounding text and the hash so audit can correlate the capture.
    static func redactedForPersistence(_ session: ConversationSession) -> ConversationSession {
        var copy = session
        copy.messages = session.messages.map { message in
            let redacted = VisionGate.strippedContent(message.content)
            guard redacted != message.content else { return message }
            return message.withContent(redacted)
        }
        return copy
    }

    /// Deletes one persisted session without observing cancellation.
    func deletePersistedSessionUncancellable(id: UUID) async {
        guard let path = episodesDBPath else { return }
        await SQLiteSerialIO.runUncancellable {
            do {
                try SessionStoreIO.delete(sessionID: id, dbPath: path)
            } catch {
                RuneWeaverLog.stores.error("ConversationManager: Failed to uncancellably delete session \(id): \(error)")
            }
        }
    }
}
