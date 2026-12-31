// Rune Weaver Tools Tests — `monitor.report` turn-scoping and `scheduler.*` `isMonitor` flag validation.

import Foundation
@testable import RuneWeaverCore
@testable import RuneWeaverTools
import Testing

private actor MonitorFakeSchedulerManager: SchedulerJobManaging {
    var createdDrafts: [SchedulerJobCreateDraft] = []

    func listJobs(includeDisabled _: Bool, spaceID _: UUID?) async -> [SchedulerJobSummary] { [] }

    func createJob(_ draft: SchedulerJobCreateDraft) async throws -> SchedulerJobSummary {
        createdDrafts.append(draft)
        return SchedulerJobSummary(
            id: UUID(),
            name: draft.name,
            schedule: draft.schedule ?? "",
            runAt: draft.runAt,
            expiresAt: draft.expiresAt,
            firedAt: nil,
            prompt: draft.prompt,
            enabled: true,
            misfirePolicy: draft.misfirePolicy ?? .strict,
            createdBy: draft.createdBy,
            originSessionID: draft.originSessionID,
            spaceID: draft.spaceID,
            isMonitor: draft.isMonitor,
            nextFireAt: draft.runAt,
            createdAt: Date(),
            updatedAt: Date()
        )
    }

    func updateJob(id _: UUID, _: SchedulerJobUpdateDraft) async throws -> SchedulerJobSummary {
        throw SchedulerJobManagementError.notFound("unused")
    }

    func deleteJob(id _: UUID) async throws -> Bool { false }
}

struct MonitorToolsTests {
    @Test func `monitor report fails closed outside active turn`() async throws {
        let inbox = MonitorReportInbox()
        let tool = MonitorReportTool(inbox: inbox)
        let sessionID = UUID()
        let output = try await tool.execute(
            input: ToolInput(
                toolName: "monitor.report",
                argumentsJSON: #"{"status":"unchanged","summary":"No changes"}"#,
                callID: "c1"
            ),
            context: ToolContext(conversationID: sessionID)
        )
        #expect(output.isError)
        #expect(output.content.contains("monitor or heartbeat"))
    }

    @Test func `monitor report records valid state inside active turn`() async throws {
        let inbox = MonitorReportInbox()
        let tool = MonitorReportTool(inbox: inbox)
        let sessionID = UUID()
        await inbox.beginTurn(sessionID: sessionID)

        let output = try await tool.execute(
            input: ToolInput(
                toolName: "monitor.report",
                argumentsJSON: #"{"status":"changed","summary":"New release v2.0","state":{"tag":"v2.0"}}"#,
                callID: "c2"
            ),
            context: ToolContext(conversationID: sessionID)
        )
        #expect(!output.isError)
        let report = await inbox.finishTurn(sessionID: sessionID)
        #expect(report?.status == .changed)
        #expect(report?.summary == "New release v2.0")
        #expect(report?.stateJSON == #"{"tag":"v2.0"}"#)
    }

    @Test func `scheduler create accepts is monitor on cron and rejects on one off`() async throws {
        let manager = MonitorFakeSchedulerManager()
        let tool = SchedulerCreateTool(manager: manager)
        let sessionID = UUID()

        let cronOut = try await tool.execute(
            input: ToolInput(
                toolName: "scheduler.create",
                argumentsJSON: #"{"name":"Watch price","prompt":"Check price","schedule":"0 * * * *","isMonitor":true}"#,
                callID: "c3"
            ),
            context: ToolContext(conversationID: sessionID)
        )
        #expect(!cronOut.isError)
        let created = await manager.createdDrafts
        #expect(created.count == 1)
        #expect(created[0].isMonitor == true)

        let oneOffRunAt = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let oneOffOut = try await tool.execute(
            input: ToolInput(
                toolName: "scheduler.create",
                argumentsJSON: #"{"name":"Bad monitor","prompt":"Check","runAt":"\#(oneOffRunAt)","isMonitor":true}"#,
                callID: "c4"
            ),
            context: ToolContext(conversationID: sessionID)
        )
        #expect(oneOffOut.isError)
        #expect(oneOffOut.content.contains("isMonitor"))
    }
}
