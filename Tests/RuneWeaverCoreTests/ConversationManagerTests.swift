// Rune Weaver Tests — ConversationManager eviction invariants across summarize and compaction.

import Foundation
@testable import RuneWeaverCore
import Testing

@Suite("Conversation Manager Eviction")
struct ConversationManagerTests {
    @Test
    func `Summarize strips orphan tool rows when the keep boundary splits a call from its result`() async {
        let manager = ConversationManager()
        let sessionID = UUID()

        await manager.append(Message(role: .system, content: "You are helpful"), to: sessionID)
        await manager.append(Message(role: .user, content: "Inspect the ledger"), to: sessionID)
        await manager.append(Message(role: .assistant, content: "Calling tool"), to: sessionID)
        await manager.append(Message(role: .tool, content: "Result A", toolCallID: "call-1"), to: sessionID)
        await manager.append(Message(role: .user, content: "Latest user prompt"), to: sessionID)
        await manager.append(Message(role: .assistant, content: "Latest reply"), to: sessionID)

        // The keep boundary (4) falls between the assistant tool call and its
        // result, which would otherwise leave the orphan .tool row leading history.
        let summary = await manager.summarize(sessionID: sessionID, keeping: 4)

        // The stranded result is evicted with the call, so it still reaches the rolling summary.
        #expect(summary?.contains("Result A") == true)

        let history = await manager.history(for: sessionID)
        // Rolling summary row, preserved system prompt, then turns: no orphan .tool row.
        #expect(history.map(\.role) == [.system, .system, .user, .assistant])
        #expect(history.first?.content.contains("Result A") == true)
    }

    @Test
    func `Compaction Phase 2 strips orphan tool rows when eviction splits a call from its result`() async {
        let manager = ConversationManager()
        let sessionID = UUID()

        // Estimated 201 tokens against a 100-token budget: evicting the user turn (100)
        // and the assistant call (1) lands exactly on budget, stranding its .tool
        // result at the head of the kept history.
        await manager.append(Message(role: .user, content: String(repeating: "u", count: 400)), to: sessionID)
        await manager.append(Message(role: .assistant, content: "call"), to: sessionID)
        await manager.append(Message(role: .tool, content: "Result A", toolCallID: "call-1"), to: sessionID)
        await manager.append(Message(role: .user, content: String(repeating: "v", count: 300)), to: sessionID)
        await manager.append(Message(role: .assistant, content: String(repeating: "w", count: 92)), to: sessionID)

        let compacted = await manager.compactHistoryIfNeeded(
            for: sessionID,
            contextLength: 400,
            thresholdPercent: 25
        )
        #expect(compacted)

        let history = await manager.history(for: sessionID)
        // The stranded result is summarized with its call, and kept history starts non-tool.
        #expect(history.first?.content.contains("Result A") == true)
        #expect(history.map(\.role) == [.system, .user, .assistant])
    }

    @Test
    func `session space link round-trips on disk`() async {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-session-space-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let dbPath = base.appendingPathComponent("episodes.db").path

        let spaceID = UUID()
        let manager = ConversationManager(episodesDBPath: dbPath)
        let session = await manager.createSession(spaceID: spaceID)

        // A fresh manager over the same database proves the link rides the persisted row.
        let reloaded = ConversationManager(episodesDBPath: dbPath)
        let fromDisk = await reloaded.session(id: session.id)
        #expect(fromDisk?.spaceID == spaceID)
    }

    @Test
    func `unlink clears persisted session link`() async {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-session-space-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let dbPath = base.appendingPathComponent("episodes.db").path

        let spaceID = UUID()
        let manager = ConversationManager(episodesDBPath: dbPath)
        let session = await manager.createSession(spaceID: spaceID)
        #expect(await manager.session(id: session.id)?.spaceID == spaceID)

        await manager.unlinkSpace(spaceID)

        // Reload through the disk read path so the persisted row, not just memory, is proven clear.
        let reloaded = ConversationManager(episodesDBPath: dbPath)
        let fromDisk = await reloaded.session(id: session.id)
        #expect(fromDisk != nil)
        #expect(fromDisk?.spaceID == nil)

        // linkSession(toSpace:) then unlink clears the persisted link the same way.
        let reattached = UUID()
        await manager.linkSession(session.id, toSpace: reattached)
        #expect(await manager.session(id: session.id)?.spaceID == reattached)

        await manager.unlinkSpace(reattached)
        let final = await ConversationManager(episodesDBPath: dbPath).session(id: session.id)
        #expect(final?.spaceID == nil)
    }
}
