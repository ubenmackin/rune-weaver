// Rune Weaver Core Tests — SpaceStore CRUD, items, safe unlinking, and prefix-cache-safe context injection.

import Foundation
@testable import RuneWeaverCore
import Testing

@Suite("SpaceStoreTests")
struct SpaceStoreTests {
    private func makeTempDBPath(_ label: String) -> String {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-space-tests-\(label)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("episodes.db").path
    }

    @Test
    func `CRUD lifecycle, validation bounds, and checklist counts`() async throws {
        let dbPath = makeTempDBPath("crud")
        defer { try? FileManager.default.removeItem(atPath: URL(fileURLWithPath: dbPath).deletingLastPathComponent().path) }

        let store = SpaceStore(dbPath: dbPath)
        let created = try await store.create(
            name: "June Disney Trip",
            summary: "Family trip June 9-16",
            brief: "Parents arrive June 14. Lightning Lanes open 7 days prior.",
            colorToken: "teal"
        )
        #expect(created.status == .active)
        #expect(created.colorToken == "teal")

        let fetched = try await store.get(id: created.id)
        #expect(fetched?.name == "June Disney Trip")

        let note = try await store.addItem(spaceID: created.id, kind: .note, title: "Hotel confirmation", body: "ABC-123")
        let link = try await store.addItem(spaceID: created.id, kind: .link, title: "Disney Dining", body: "https://disneyworld.disney.go.com")
        _ = try await store.addItem(spaceID: created.id, kind: .checklist, title: "Legacy checklist item")

        let counts = try await store.checklistCounts(spaceID: created.id)
        #expect(counts.done == 0)
        #expect(counts.total == 1)

        let updatedNote = try await store.updateItem(spaceID: created.id, itemID: note.id, body: "XYZ-789")
        #expect(updatedNote.body == "XYZ-789")

        let footing = try await store.promptFooting(for: created.id)
        #expect(footing?.contains("June Disney Trip") == true)
        #expect(footing?.contains("Pinned Space Notes & Links:") == true)
        #expect(footing?.contains("- [note] Hotel confirmation: XYZ-789") == true)
        #expect(footing?.contains("- [link] Disney Dining: https://disneyworld.disney.go.com") == true)
        #expect(footing?.contains("Legacy checklist item") == false)

        let archived = try await store.update(id: created.id, status: .archived)
        #expect(archived.status == .archived)
        #expect(try await store.list(includeArchived: false).isEmpty)
        #expect(try await store.list(includeArchived: true).count == 1)
        #expect(try await store.promptFooting(for: created.id) == nil)

        let deletedItem = try await store.deleteItem(spaceID: created.id, itemID: link.id)
        #expect(deletedItem == true)
    }

    @Test
    func `rejects empty names null bytes and invalid colors`() async {
        let dbPath = makeTempDBPath("validation")
        defer { try? FileManager.default.removeItem(atPath: URL(fileURLWithPath: dbPath).deletingLastPathComponent().path) }

        let store = SpaceStore(dbPath: dbPath)
        await #expect(throws: SpaceStoreError.self) {
            try await store.create(name: "   ")
        }
        await #expect(throws: SpaceStoreError.self) {
            try await store.create(name: "Bad\0Name")
        }
        await #expect(throws: SpaceStoreError.self) {
            try await store.create(name: "Valid", colorToken: "magenta")
        }
    }

    @Test
    func `deleting space unlinks sessions and goals`() async throws {
        let dbPath = makeTempDBPath("unlink")
        defer { try? FileManager.default.removeItem(atPath: URL(fileURLWithPath: dbPath).deletingLastPathComponent().path) }

        let spaces = SpaceStore(dbPath: dbPath)
        let conversations = ConversationManager(episodesDBPath: dbPath)
        let goals = GoalStore(dbPath: dbPath)

        let space = try await spaces.create(name: "Kitchen Remodel")
        let session = await conversations.createSession(spaceID: space.id)
        let goal = Goal(title: "Get cabinet quotes", statement: "Compare 3 vendors", stepIntervalMinutes: 60, spaceID: space.id)
        try await goals.create(goal: goal, steps: [])

        #expect(await conversations.session(id: session.id)?.spaceID == space.id)
        #expect(try await goals.goal(id: goal.id)?.spaceID == space.id)

        let deleted = try await spaces.delete(id: space.id)
        #expect(deleted == true)
        await conversations.unlinkSpace(space.id)
        try await goals.unlinkSpace(space.id)

        let reloadedSession = await conversations.session(id: session.id)
        #expect(reloadedSession != nil)
        #expect(reloadedSession?.spaceID == nil)

        let reloadedGoal = try await goals.goal(id: goal.id)
        #expect(reloadedGoal != nil)
        #expect(reloadedGoal?.spaceID == nil)
    }

    @Test
    func `orchestrator places space footing after lead system message`() {
        let lead = Message(role: .system, content: "You are Rune Weaver.")
        let user = Message(role: .user, content: "Plan Lightning Lanes")
        let starter = Message(role: .system, content: "Profile: Ben")
        let space = Message(role: .system, content: "Active Space: June Disney Trip")

        let merged = Orchestrator.mergeStarterAndSpace(starterPack: starter, spaceContext: space)
        let history = Orchestrator.stableHistoryWithRecallAndStarter([lead, user], recall: nil, starterPack: merged)

        #expect(history.first?.content == "You are Rune Weaver.")
        #expect(history.last?.role == .user)
        #expect(history.count == 3)
        #expect(history[1].content.contains("Profile: Ben"))
        #expect(history[1].content.contains("Active Space: June Disney Trip"))
    }

    @Test
    func `item cap rejects 201st item`() async throws {
        let dbPath = makeTempDBPath("cap")
        defer { try? FileManager.default.removeItem(atPath: URL(fileURLWithPath: dbPath).deletingLastPathComponent().path) }

        let store = SpaceStore(dbPath: dbPath)
        let space = try await store.create(name: "At Capacity")
        for index in 0 ..< SpaceBounds.maxItemsPerSpace {
            _ = try await store.addItem(spaceID: space.id, kind: .note, title: "Item \(index)")
        }

        await #expect(throws: SpaceStoreError.self) {
            try await store.addItem(spaceID: space.id, kind: .note, title: "One too many")
        }
        #expect(try await store.listItems(spaceID: space.id).count == SpaceBounds.maxItemsPerSpace)
    }

    @Test
    func `over-limit item title and body rejected`() async throws {
        let dbPath = makeTempDBPath("item-bounds")
        defer { try? FileManager.default.removeItem(atPath: URL(fileURLWithPath: dbPath).deletingLastPathComponent().path) }

        let store = SpaceStore(dbPath: dbPath)
        let space = try await store.create(name: "Bounds")

        await #expect(throws: SpaceStoreError.self) {
            try await store.addItem(spaceID: space.id, kind: .note, title: String(repeating: "t", count: SpaceBounds.maxItemTitleChars + 1))
        }
        await #expect(throws: SpaceStoreError.self) {
            try await store.addItem(spaceID: space.id, kind: .note, title: "Fine", body: String(repeating: "b", count: SpaceBounds.maxItemBodyChars + 1))
        }
        #expect(try await store.listItems(spaceID: space.id).isEmpty)
    }

    @Test
    func `delete cascades items`() async throws {
        let dbPath = makeTempDBPath("cascade")
        defer { try? FileManager.default.removeItem(atPath: URL(fileURLWithPath: dbPath).deletingLastPathComponent().path) }

        let store = SpaceStore(dbPath: dbPath)
        let space = try await store.create(name: "Condemned")
        _ = try await store.addItem(spaceID: space.id, kind: .note, title: "Note")
        _ = try await store.addItem(spaceID: space.id, kind: .checklist, title: "Checklist")
        _ = try await store.addItem(spaceID: space.id, kind: .link, title: "Link")
        #expect(try await store.listItems(spaceID: space.id).count == 3)

        #expect(try await store.delete(id: space.id) == true)
        #expect(try await store.get(id: space.id) == nil)
        #expect(try await store.listItems(spaceID: space.id).isEmpty)
    }

    @Test
    func `prompt footing respects caps`() async throws {
        let dbPath = makeTempDBPath("footing")
        defer { try? FileManager.default.removeItem(atPath: URL(fileURLWithPath: dbPath).deletingLastPathComponent().path) }

        let store = SpaceStore(dbPath: dbPath)
        // Brief far over the 700-char prompt cap but under the 8000-char stored cap.
        let space = try await store.create(
            name: "Overflowing",
            brief: String(repeating: "brief ", count: 300)
        )
        for index in 0 ..< SpaceBounds.maxPromptPinnedItems + 4 {
            _ = try await store.addItem(spaceID: space.id, kind: .note, title: "Pinned note \(index)", body: "Detail \(index)")
        }

        let footing = try await store.promptFooting(for: space.id)
        let footingText = try #require(footing)
        // The stored brief is truncated into a bounded footing chunk, never injected whole.
        let briefStart = try #require(footingText.range(of: "Space Brief:\n"))
        let briefEnd = try #require(footingText.range(of: "\nPinned Space Notes & Links:"))
        let briefChunk = footingText.distance(from: briefStart.upperBound, to: briefEnd.lowerBound)
        #expect(briefChunk <= SpaceBounds.maxPromptBriefChars)
        #expect(briefChunk < space.brief.count)
        // Pinned note/link lines are capped, with the remainder summarized rather than injected.
        #expect(footingText.components(separatedBy: "- [note]").count - 1 == SpaceBounds.maxPromptPinnedItems)
        #expect(footingText.contains("more pinned item"))
    }

    @Test
    func `archived space yields nil footing`() async throws {
        let dbPath = makeTempDBPath("archived")
        defer { try? FileManager.default.removeItem(atPath: URL(fileURLWithPath: dbPath).deletingLastPathComponent().path) }

        let store = SpaceStore(dbPath: dbPath)
        let space = try await store.create(name: "Shelved", brief: "Still readable")
        _ = try await store.addItem(spaceID: space.id, kind: .checklist, title: "Pending task")
        #expect(try await store.promptFooting(for: space.id) != nil)

        _ = try await store.update(id: space.id, status: .archived)
        #expect(try await store.promptFooting(for: space.id) == nil)
    }
}
