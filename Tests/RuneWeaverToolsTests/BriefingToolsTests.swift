// Rune Weaver Tools Tests — `briefing.publish` turn-scoping, cap, and `monitor.report` card fields.

import Foundation
@testable import RuneWeaverCore
@testable import RuneWeaverTools
import Testing

struct BriefingToolsTests {
    private func makeTempDB() throws -> (String, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-briefing-tools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (dir.appendingPathComponent("episodes.db").path, dir)
    }

    @Test
    func `briefing publish fails closed outside active background turn`() async throws {
        let (dbPath, dir) = try makeTempDB()
        defer { try? FileManager.default.removeItem(at: dir) }

        let gate = BriefingPublishGate()
        let store = BriefingStore(dbPath: dbPath)
        let tool = BriefingPublishTool(gate: gate, store: store)

        let output = try await tool.execute(
            input: ToolInput(
                toolName: "briefing.publish",
                argumentsJSON: #"{"title":"Digest","summary":"Summary"}"#,
                callID: "b1"
            ),
            context: ToolContext(conversationID: UUID())
        )
        #expect(output.isError)
        #expect(await store.totalCount() == 0)
    }

    @Test
    func `briefing publish persists card and enforces per turn cap`() async throws {
        let (dbPath, dir) = try makeTempDB()
        defer { try? FileManager.default.removeItem(at: dir) }

        let gate = BriefingPublishGate()
        let store = BriefingStore(dbPath: dbPath)
        let tool = BriefingPublishTool(gate: gate, store: store)
        let sessionID = UUID()
        let spaceID = UUID()
        await gate.beginTurn(
            sessionID: sessionID,
            scope: BriefingPublishGate.TurnScope(
                sourceKind: .scheduler,
                sourceName: "Morning Digest",
                spaceID: spaceID
            )
        )

        for idx in 1 ... BriefingBounds.maxBriefingsPerTurn {
            let output = try await tool.execute(
                input: ToolInput(
                    toolName: "briefing.publish",
                    argumentsJSON: """
                    {"title":"Card \(idx)","summary":"Summary \(idx)","kind":"digest","severity":"notable","actionUrl":"https://example.com/\(idx)","metrics":[{"label":"Count","value":"\(idx)","tone":"positive"}]}
                    """,
                    callID: "c\(idx)"
                ),
                context: ToolContext(conversationID: sessionID)
            )
            #expect(!output.isError)
        }

        let overflow = try await tool.execute(
            input: ToolInput(
                toolName: "briefing.publish",
                argumentsJSON: #"{"title":"Extra","summary":"Should fail"}"#,
                callID: "c4"
            ),
            context: ToolContext(conversationID: sessionID)
        )
        #expect(overflow.isError)
        #expect(overflow.content.contains("limit"))

        let published = await gate.finishTurn(sessionID: sessionID)
        #expect(published.count == BriefingBounds.maxBriefingsPerTurn)
        #expect(await store.unreadCount(spaceID: spaceID) == BriefingBounds.maxBriefingsPerTurn)
    }

    @Test
    func `monitor report decodes optional briefing card fields backward compatibly`() async throws {
        let inbox = MonitorReportInbox()
        let tool = MonitorReportTool(inbox: inbox)
        let sessionID = UUID()
        await inbox.beginTurn(sessionID: sessionID)

        let output = try await tool.execute(
            input: ToolInput(
                toolName: "monitor.report",
                argumentsJSON: """
                {"status":"changed","summary":"Dropped to $499","title":"INNOCN 49 Dropped","kind":"alert","severity":"urgent","metrics":[{"label":"Now","value":"$499","tone":"positive"}],"actionUrl":"https://example.com/monitor","actionLabel":"Open"}
                """,
                callID: "m1"
            ),
            context: ToolContext(conversationID: sessionID)
        )
        #expect(!output.isError)
        let report = await inbox.finishTurn(sessionID: sessionID)
        #expect(report?.status == .changed)
        #expect(report?.briefing?.title == "INNOCN 49 Dropped")
        #expect(report?.briefing?.kind == .alert)
        #expect(report?.briefing?.severity == .urgent)
        #expect(report?.briefing?.metrics.first?.value == "$499")
        #expect(report?.briefing?.actionUrl == "https://example.com/monitor")
    }
}
