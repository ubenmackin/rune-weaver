// Rune Weaver Core — Bridge providing prefix-cache-safe Space footing to Orchestrator.

import Foundation

/// Connects ``SpaceStore`` and ``ConversationManager`` through the narrow ``SpaceContextProviding`` seam.
public struct SpaceContextBridge: SpaceContextProviding, Sendable {
    public let spaces: SpaceStore
    public let conversations: ConversationManager

    public init(spaces: SpaceStore, conversations: ConversationManager) {
        self.spaces = spaces
        self.conversations = conversations
    }

    public func sessionSpaceID(forSessionID sessionID: UUID) async -> UUID? {
        await conversations.session(id: sessionID)?.spaceID
    }

    public func spaceContextMessage(forSessionID sessionID: UUID) async -> Message? {
        guard let spaceID = await sessionSpaceID(forSessionID: sessionID) else {
            return nil
        }
        do {
            guard let footing = try await spaces.promptFooting(for: spaceID) else {
                return nil
            }
            return Message(role: .system, content: footing)
        } catch {
            RuneWeaverLog.stores.warning("SpaceContextBridge: failed reading footing for space \(spaceID): \(error.localizedDescription)")
            return nil
        }
    }
}
