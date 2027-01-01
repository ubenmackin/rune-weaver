// Rune Weaver Core Tests — BriefingStore CRUD, bounds, eviction, dismissal, and space unlinking.

import Foundation
@testable import RuneWeaverCore
import Testing

struct BriefingStoreTests {
    private func makeTempDB() throws -> (String, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-briefings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (dir.appendingPathComponent("episodes.db").path, dir)
    }

    @Test
    func `create, list, dismiss, dismissAll, and unlinkSpace persist cleanly`() async throws {
        let (dbPath, dir) = try makeTempDB()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = BriefingStore(dbPath: dbPath)
        let spaceID = UUID()
        let first = BriefingItem(
            kind: .alert,
            severity: .notable,
            title: "Price dropped",
            summary: "Monitor hit target $499",
            metrics: [BriefingMetric(label: "Now", value: "$499", tone: .positive)],
            highlights: [BriefingHighlight(badge: "ALERT", tone: .positive, title: "INNOCN 49\"")],
            actionUrl: "https://example.com/item",
            actionLabel: "Open Listing",
            sourceKind: .monitor,
            sourceName: "Price watch",
            spaceId: spaceID,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let second = BriefingItem(
            kind: .digest,
            severity: .info,
            title: "Morning Digest",
            summary: "2 urgent, 18 filed",
            sourceKind: .scheduler,
            sourceName: "Morning Inbox Summary",
            createdAt: Date(timeIntervalSince1970: 1_700_000_100)
        )

        await store.create(first)
        await store.create(second)

        #expect(await store.unreadCount() == 2)
        #expect(await store.totalCount() == 2)

        let unread = await store.list(status: .unread)
        #expect(unread.map(\.id) == [second.id, first.id])
        #expect(unread[1].metrics.first?.value == "$499")
        #expect(unread[1].actionUrl == "https://example.com/item")

        let spaceFiltered = await store.list(status: .unread, spaceID: spaceID)
        #expect(spaceFiltered.map(\.id) == [first.id])

        #expect(await store.dismiss(id: first.id))
        #expect(await store.unreadCount() == 1)
        #expect(await store.list(status: .dismissed).map(\.id) == [first.id])

        await store.unlinkSpace(spaceID)
        let afterUnlink = await store.list(status: .all)
        #expect(afterUnlink.first(where: { $0.id == first.id })?.spaceId == nil)

        #expect(await store.dismissAll() == 1)
        #expect(await store.unreadCount() == 0)
        #expect(await store.totalCount() == 2)
    }

    @Test
    func `finishTurn removes the active turn so a subsequent record fails closed`() async {
        let gate = BriefingPublishGate()
        let sessionID = UUID()
        await gate.beginTurn(
            sessionID: sessionID,
            scope: BriefingPublishGate.TurnScope(sourceKind: .scheduler, sourceName: "Publish Gate Test")
        )
        _ = await gate.finishTurn(sessionID: sessionID)

        let result = await gate.record(
            sessionID: sessionID,
            draft: BriefingDraft(title: "Card", summary: "Summary")
        )
        #expect(!result.accepted)
        #expect(
            result.reason
                == "briefing.publish is only available during an active scheduled, monitor, heartbeat, or goal run."
        )
    }

    @Test
    func `finishTurn twice returns empty on the second call`() async {
        let gate = BriefingPublishGate()
        let sessionID = UUID()
        await gate.beginTurn(
            sessionID: sessionID,
            scope: BriefingPublishGate.TurnScope(sourceKind: .scheduler, sourceName: "Publish Gate Test")
        )
        let recorded = await gate.record(
            sessionID: sessionID,
            draft: BriefingDraft(title: "Card", summary: "Summary")
        )
        #expect(recorded.accepted)

        let first = await gate.finishTurn(sessionID: sessionID)
        #expect(first.count == 1)
        #expect(first.first?.id == recorded.item?.id)
        let second = await gate.finishTurn(sessionID: sessionID)
        #expect(second.isEmpty)
    }

    @Test
    func `record after an unknown session fails closed`() async {
        let gate = BriefingPublishGate()

        let result = await gate.record(
            sessionID: UUID(),
            draft: BriefingDraft(title: "Card", summary: "Summary")
        )
        #expect(!result.accepted)
        #expect(
            result.reason
                == "briefing.publish is only available during an active scheduled, monitor, heartbeat, or goal run."
        )
    }

    @Test
    func `sanitizes unsafe action URLs and enforces bounds`() {
        #expect(BriefingBounds.sanitizedActionURL("javascript:alert(1)") == nil)
        #expect(BriefingBounds.sanitizedActionURL("data:text/html,hi") == nil)
        #expect(BriefingBounds.sanitizedActionURL("file:///etc/passwd") == nil)
        #expect(BriefingBounds.sanitizedActionURL("https://example.com/deal") == "https://example.com/deal")

        let item = BriefingItem(
            title: String(repeating: "T", count: BriefingBounds.maxTitleChars + 50),
            summary: String(repeating: "S", count: BriefingBounds.maxSummaryChars + 50),
            markdownBody: String(repeating: "B", count: BriefingBounds.maxBodyChars + 50),
            metrics: (0 ..< 10).map { BriefingMetric(label: "M\($0)", value: "V\($0)") },
            highlights: (0 ..< 10).map { BriefingHighlight(badge: "B", title: "H\($0)") },
            actionUrl: "javascript:evil()",
            sourceKind: .scheduler,
            sourceName: "Test"
        )
        #expect(item.title.count == BriefingBounds.maxTitleChars)
        #expect(item.summary.count == BriefingBounds.maxSummaryChars)
        #expect((item.markdownBody?.count ?? 0) == BriefingBounds.maxBodyChars)
        #expect(item.metrics.count == BriefingBounds.maxMetrics)
        #expect(item.highlights.count == BriefingBounds.maxHighlights)
        #expect(item.actionUrl == nil)
    }
}
