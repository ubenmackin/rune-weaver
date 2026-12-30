// Rune Weaver Tests — Agent-facing scheduler.* tool suite tests.

import Foundation
@testable import RuneWeaverCore
@testable import RuneWeaverTools
import Testing

private actor InMemorySchedulerManager: SchedulerJobManaging {
    var jobs: [UUID: SchedulerJobSummary] = [:]

    func listJobs(includeDisabled: Bool, spaceID: UUID?) async -> [SchedulerJobSummary] {
        jobs.values.filter { job in
            if !includeDisabled, !job.enabled { return false }
            if let spaceID, job.spaceID != spaceID { return false }
            return true
        }.sorted { $0.createdAt < $1.createdAt }
    }

    func createJob(_ draft: SchedulerJobCreateDraft) async throws -> SchedulerJobSummary {
        let now = Date()
        let summary = SchedulerJobSummary(
            id: UUID(),
            name: draft.name,
            schedule: draft.schedule ?? "",
            runAt: draft.runAt,
            expiresAt: draft.expiresAt,
            prompt: draft.prompt,
            enabled: true,
            misfirePolicy: draft.misfirePolicy ?? (draft.runAt != nil ? .catchUp : .strict),
            createdBy: draft.createdBy,
            originSessionID: draft.originSessionID,
            spaceID: draft.spaceID,
            nextFireAt: draft.runAt,
            createdAt: now,
            updatedAt: now
        )
        jobs[summary.id] = summary
        return summary
    }

    func updateJob(id: UUID, _ draft: SchedulerJobUpdateDraft) async throws -> SchedulerJobSummary {
        guard let existing = jobs[id] else {
            throw SchedulerJobManagementError.notFound(id.uuidString)
        }
        let updated = SchedulerJobSummary(
            id: id,
            name: draft.name ?? existing.name,
            schedule: draft.schedule ?? existing.schedule,
            runAt: draft.clearRunAt ? nil : (draft.runAt ?? existing.runAt),
            expiresAt: draft.clearExpiresAt ? nil : (draft.expiresAt ?? existing.expiresAt),
            prompt: draft.prompt ?? existing.prompt,
            enabled: draft.enabled ?? existing.enabled,
            misfirePolicy: draft.misfirePolicy ?? existing.misfirePolicy,
            createdBy: existing.createdBy,
            originSessionID: existing.originSessionID,
            spaceID: draft.spaceID ?? existing.spaceID,
            nextFireAt: draft.runAt ?? existing.nextFireAt,
            createdAt: existing.createdAt,
            updatedAt: Date()
        )
        jobs[id] = updated
        return updated
    }

    func deleteJob(id: UUID) async throws -> Bool {
        jobs.removeValue(forKey: id) != nil
    }
}

@Suite("SchedulerTools")
struct SchedulerToolsTests {
    @Test
    func `BuiltinToolPlugins.allToolNames includes SchedulerTools.toolNames`() {
        let allNames = Set(BuiltinToolPlugins.allToolNames)
        #expect(Set(SchedulerTools.toolNames).isSubset(of: allNames))
    }

    @Test
    func `scheduler.create requires approval, previews dry run, and records agent provenance`() async throws {
        let manager = InMemorySchedulerManager()
        let createTool = SchedulerCreateTool(manager: manager)
        #expect(createTool.permissionLevel == .requiresApproval)

        let sessionID = UUID()
        let fireISO = SharedDateFormatters.isoInternetTimeUTCString(
            from: Date().addingTimeInterval(3600 * 24 * 10)
        )
        let args = """
        {"name":"Book Disney Lightning Lanes","prompt":"Remind Ben to book Lightning Lanes.","runAt":"\(fireISO)"}
        """
        let input = ToolInput(toolName: "scheduler.create", argumentsJSON: args, callID: "call-1")

        let dry = try await createTool.execute(
            input: input,
            context: ToolContext(conversationID: sessionID, dryRun: true, approved: false)
        )
        #expect(!dry.isError)
        #expect(dry.content.contains("one-off check-in"))
        #expect(await manager.listJobs(includeDisabled: true, spaceID: nil).isEmpty)

        let live = try await createTool.execute(
            input: input,
            context: ToolContext(conversationID: sessionID, dryRun: false, approved: true)
        )
        #expect(!live.isError)
        let stored = await manager.listJobs(includeDisabled: false, spaceID: nil)
        #expect(stored.count == 1)
        #expect(stored.first?.createdBy == .agent)
        #expect(stored.first?.originSessionID == sessionID)
        #expect(stored.first?.misfirePolicy == .catchUp)
    }

    @Test
    func `scheduler.create rejects ambiguous or past arguments`() async throws {
        let manager = InMemorySchedulerManager()
        let createTool = SchedulerCreateTool(manager: manager)
        let pastISO = SharedDateFormatters.isoInternetTimeUTCString(from: Date().addingTimeInterval(-3600))
        let badPast = try await createTool.execute(
            input: ToolInput(
                toolName: "scheduler.create",
                argumentsJSON: "{\"name\":\"Past\",\"prompt\":\"Nope\",\"runAt\":\"\(pastISO)\"}",
                callID: "c1"
            ),
            context: ToolContext(conversationID: UUID(), dryRun: false, approved: true)
        )
        #expect(badPast.isError)

        let futureISO = SharedDateFormatters.isoInternetTimeUTCString(from: Date().addingTimeInterval(7200))
        let both = try await createTool.execute(
            input: ToolInput(
                toolName: "scheduler.create",
                argumentsJSON: "{\"name\":\"Both\",\"prompt\":\"Nope\",\"runAt\":\"\(futureISO)\",\"schedule\":\"0 8 * * *\"}",
                callID: "c2"
            ),
            context: ToolContext(conversationID: UUID(), dryRun: false, approved: true)
        )
        #expect(both.isError)
    }

    @Test
    func `scheduler.create enforces 60s minimum and 730d maximum lead boundaries`() async throws {
        let manager = InMemorySchedulerManager()
        let createTool = SchedulerCreateTool(manager: manager)
        let context = ToolContext(conversationID: UUID(), dryRun: false, approved: true)
        let horizonSeconds: TimeInterval = 730 * 24 * 60 * 60

        func attempt(_ name: String, fireDate: Date) async throws -> ToolOutput {
            let fireISO = SharedDateFormatters.isoInternetTimeUTCString(from: fireDate)
            return try await createTool.execute(
                input: ToolInput(
                    toolName: "scheduler.create",
                    argumentsJSON: "{\"name\":\"\(name)\",\"prompt\":\"Boundary check\",\"runAt\":\"\(fireISO)\"}",
                    callID: name
                ),
                context: context
            )
        }

        let tooSoon = try await attempt("59s lead", fireDate: Date().addingTimeInterval(59))
        #expect(tooSoon.isError)
        #expect(tooSoon.content.contains("runAt must be at least 60 seconds in the future"))

        // Anchor ahead of the live clock so the 60s minimum still holds when the
        // tool validates after ISO formatting drops fractional seconds.
        let minimumAnchor = Date().addingTimeInterval(2)
        let minimumLead = try await attempt("60s lead", fireDate: minimumAnchor.addingTimeInterval(60))
        #expect(!minimumLead.isError)

        let horizon = try await attempt("730d horizon", fireDate: Date().addingTimeInterval(horizonSeconds))
        #expect(!horizon.isError)

        let tooFar = try await attempt(
            "Beyond horizon",
            fireDate: Date().addingTimeInterval(horizonSeconds + 3600)
        )
        #expect(tooFar.isError)
        #expect(tooFar.content.contains("runAt must be at most 730 days in the future"))

        let stored = await manager.listJobs(includeDisabled: true, spaceID: nil)
        #expect(stored.count == 2)
        #expect(Set(stored.map(\.name)) == ["60s lead", "730d horizon"])
    }

    @Test
    func `scheduler.list, update, and delete round-trip cleanly`() async throws {
        let manager = InMemorySchedulerManager()
        let listTool = SchedulerListTool(manager: manager)
        let updateTool = SchedulerUpdateTool(manager: manager)
        let deleteTool = SchedulerDeleteTool(manager: manager)
        #expect(listTool.permissionLevel == .readOnly)
        #expect(updateTool.permissionLevel == .requiresApproval)
        #expect(deleteTool.permissionLevel == .requiresApproval)

        let created = try await manager.createJob(SchedulerJobCreateDraft(
            name: "Daily Digest",
            prompt: "Summarize mail",
            schedule: "0 8 * * *",
            createdBy: .agent
        ))

        let listed = try await listTool.execute(
            input: ToolInput(toolName: "scheduler.list", argumentsJSON: "{}", callID: "l1"),
            context: ToolContext(conversationID: UUID(), dryRun: false, approved: true)
        )
        #expect(!listed.isError)
        #expect(listed.content.contains("Daily Digest"))

        let updated = try await updateTool.execute(
            input: ToolInput(
                toolName: "scheduler.update",
                argumentsJSON: "{\"jobId\":\"\(created.id.uuidString)\",\"enabled\":false}",
                callID: "u1"
            ),
            context: ToolContext(conversationID: UUID(), dryRun: false, approved: true)
        )
        #expect(!updated.isError)
        #expect(await manager.listJobs(includeDisabled: false, spaceID: nil).isEmpty)

        let deleted = try await deleteTool.execute(
            input: ToolInput(
                toolName: "scheduler.delete",
                argumentsJSON: "{\"jobId\":\"\(created.id.uuidString)\"}",
                callID: "d1"
            ),
            context: ToolContext(conversationID: UUID(), dryRun: false, approved: true)
        )
        #expect(!deleted.isError)
        #expect(await manager.listJobs(includeDisabled: true, spaceID: nil).isEmpty)
    }

    @Test
    func `omitted space id inherits the session Space`() async throws {
        let manager = InMemorySchedulerManager()
        let sessionSpace = UUID()
        let createTool = SchedulerCreateTool(manager: manager, sessionSpaceResolver: { _ in sessionSpace })
        let fireISO = SharedDateFormatters.isoInternetTimeUTCString(from: Date().addingTimeInterval(7200))

        let result = try await createTool.execute(
            input: ToolInput(
                toolName: "scheduler.create",
                argumentsJSON: "{\"name\":\"Inherited\",\"prompt\":\"Check the greenhouse\",\"runAt\":\"\(fireISO)\"}",
                callID: "space-inherit"
            ),
            context: ToolContext(conversationID: UUID(), dryRun: false, approved: true)
        )
        #expect(!result.isError)
        let stored = await manager.listJobs(includeDisabled: true, spaceID: nil)
        #expect(stored.count == 1)
        #expect(stored.first?.spaceID == sessionSpace)
    }

    @Test
    func `explicit space id wins over inherited`() async throws {
        let manager = InMemorySchedulerManager()
        let inherited = UUID()
        let explicit = UUID()
        let createTool = SchedulerCreateTool(manager: manager, sessionSpaceResolver: { _ in inherited })
        let fireISO = SharedDateFormatters.isoInternetTimeUTCString(from: Date().addingTimeInterval(7200))

        let result = try await createTool.execute(
            input: ToolInput(
                toolName: "scheduler.create",
                argumentsJSON: "{\"name\":\"Explicit\",\"prompt\":\"Water the plants\",\"runAt\":\"\(fireISO)\",\"spaceId\":\"\(explicit.uuidString)\"}",
                callID: "space-explicit"
            ),
            context: ToolContext(conversationID: UUID(), dryRun: false, approved: true)
        )
        #expect(!result.isError)
        let stored = await manager.listJobs(includeDisabled: true, spaceID: nil)
        #expect(stored.count == 1)
        #expect(stored.first?.spaceID == explicit)
        #expect(stored.first?.spaceID != inherited)
    }

    @Test
    func `unknown explicit space id fails closed`() async throws {
        let manager = InMemorySchedulerManager()
        let inherited = UUID()
        let unknown = UUID()
        let createTool = SchedulerCreateTool(manager: manager, sessionSpaceResolver: { _ in inherited })
        let fireISO = SharedDateFormatters.isoInternetTimeUTCString(from: Date().addingTimeInterval(7200))
        let context = ToolContext(conversationID: UUID(), dryRun: false, approved: true)

        // Unparseable id: rejected outright, never silently replaced by inheritance.
        let unparseable = try await createTool.execute(
            input: ToolInput(
                toolName: "scheduler.create",
                argumentsJSON: "{\"name\":\"Garbage\",\"prompt\":\"Never lands\",\"runAt\":\"\(fireISO)\",\"spaceId\":\"not-a-uuid\"}",
                callID: "space-garbage"
            ),
            context: context
        )
        #expect(unparseable.isError)
        #expect(await manager.listJobs(includeDisabled: true, spaceID: nil).isEmpty)

        // Valid but unknown id: honored as-is, never swapped for the inherited Space.
        let unknownExplicit = try await createTool.execute(
            input: ToolInput(
                toolName: "scheduler.create",
                argumentsJSON: "{\"name\":\"Unknown\",\"prompt\":\"Passes through\",\"runAt\":\"\(fireISO)\",\"spaceId\":\"\(unknown.uuidString)\"}",
                callID: "space-unknown"
            ),
            context: context
        )
        #expect(!unknownExplicit.isError)
        let stored = await manager.listJobs(includeDisabled: true, spaceID: nil)
        #expect(stored.count == 1)
        #expect(stored.first?.spaceID == unknown)
        #expect(stored.first?.spaceID != inherited)
    }
}
