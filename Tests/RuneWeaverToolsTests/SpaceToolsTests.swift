// Rune Weaver Tools Tests — Space tools, routing disambiguation, and Space auto-inheritance.

import Foundation
@testable import RuneWeaverCore
@testable import RuneWeaverTools
import Testing

private actor FakeSchedulerManager: SchedulerJobManaging {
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
            misfirePolicy: draft.misfirePolicy ?? .catchUp,
            createdBy: draft.createdBy,
            originSessionID: draft.originSessionID,
            spaceID: draft.spaceID,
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

private struct DummyRemindersGateway: RemindersGateway {
    func search(
        query _: String?,
        listNames _: [String]?,
        includeCompleted _: Bool,
        since _: Date?,
        until _: Date?,
        limit _: Int
    ) async throws -> [ReminderItem] { [] }

    func create(title: String, notes: String?, due _: Date?, listName: String?, priority: Int?) async throws -> ReminderItem {
        ReminderItem(
            id: "r1",
            listName: listName ?? "Reminders",
            sourceTitle: "Local",
            title: title,
            notes: notes,
            dueDateISO: nil,
            isCompleted: false,
            priority: priority ?? 0
        )
    }

    func update(reminderID _: String, patch _: ReminderUpdatePatch) async throws -> ReminderItem {
        throw SchedulerJobManagementError.notFound("unused")
    }

    func delete(reminderID _: String) async throws {}
}

private struct DummyLLM: LLMProvider {
    let modelInfo = ModelInfo(name: "stub", provider: "test", contextLength: 4096)

    func chat(messages _: [Message], tools _: [any Tool]) -> AsyncStream<LLMResponse> {
        AsyncStream { $0.finish() }
    }

    func embeddings(text _: [String]) async throws -> [[Float]] { [] }
}

struct SpaceToolsTests {
    private func makeTempDBPath(_ label: String) -> String {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-space-tools-\(label)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("episodes.db").path
    }

    @Test func `tool routing descriptions disambiguate agent check ins`() {
        let schedulerTool = SchedulerCreateTool(manager: FakeSchedulerManager())
        let remindersTool = RemindersCreateTool(gateway: DummyRemindersGateway())

        #expect(schedulerTool.description.contains("check in"))
        #expect(schedulerTool.description.contains("reminders.create"))
        #expect(schedulerTool.description.contains("Apple Reminders"))

        #expect(remindersTool.description.contains("Apple Reminders"))
        #expect(remindersTool.description.contains("scheduler.create"))
        #expect(remindersTool.description.contains("Do NOT use"))
    }

    @Test func `space tools lifecycle create read item list and detach`() async throws {
        let dbPath = makeTempDBPath("lifecycle")
        defer { try? FileManager.default.removeItem(atPath: URL(fileURLWithPath: dbPath).deletingLastPathComponent().path) }

        let store = SpaceStore(dbPath: dbPath)
        let conversations = ConversationManager(episodesDBPath: dbPath)
        let session = await conversations.createSession()
        actor Counter {
            var value = 0
            func inc() { value += 1 }
        }
        let mutations = Counter()
        let tools = Dictionary(uniqueKeysWithValues: SpaceTools.makeTools(
            store: store,
            conversations: conversations,
            onMutated: { await mutations.inc() }
        ).map { ($0.name, $0) })

        let ctx = ToolContext(conversationID: session.id, dryRun: false)
        let dryCtx = ToolContext(conversationID: session.id, dryRun: true)

        let createTool = try #require(tools["space.create"])
        let itemTool = try #require(tools["space.item"])
        let readTool = try #require(tools["space.read"])
        let listTool = try #require(tools["space.list"])
        let linkTool = try #require(tools["space.link"])

        let dryOut = try await createTool.execute(
            input: ToolInput(toolName: "space.create", argumentsJSON: #"{"name":"Disney Trip"}"#, callID: "c0"),
            context: dryCtx
        )
        #expect(dryOut.isError == false)
        #expect(dryOut.content.contains("Dry run"))
        #expect(try await store.list().isEmpty)

        let createOut = try await createTool.execute(
            input: ToolInput(toolName: "space.create", argumentsJSON: #"{"name":"Disney Trip","summary":"June 9"}"#, callID: "c1"),
            context: ctx
        )
        #expect(createOut.isError == false)
        let linkedSpaceID = await conversations.session(id: session.id)?.spaceID
        #expect(linkedSpaceID != nil)

        let itemOut = try await itemTool.execute(
            input: ToolInput(toolName: "space.item", argumentsJSON: #"{"action":"add","kind":"note","title":"Book Lightning Lanes","body":"Opens 7 days prior"}"#, callID: "c2"),
            context: ctx
        )
        #expect(itemOut.isError == false)

        let readOut = try await readTool.execute(
            input: ToolInput(toolName: "space.read", argumentsJSON: "{}", callID: "c3"),
            context: ctx
        )
        #expect(readOut.isError == false)
        #expect(readOut.content.contains("Book Lightning Lanes"))

        let listOut = try await listTool.execute(
            input: ToolInput(toolName: "space.list", argumentsJSON: "{}", callID: "c4"),
            context: ctx
        )
        #expect(listOut.content.contains("Disney Trip"))

        let detachOut = try await linkTool.execute(
            input: ToolInput(toolName: "space.link", argumentsJSON: #"{"clear":true}"#, callID: "c5"),
            context: ctx
        )
        #expect(detachOut.isError == false)
        #expect(await conversations.session(id: session.id)?.spaceID == nil)
        #expect(await mutations.value == 3)
    }

    @Test func `permission matrix matches contract`() {
        let dbPath = makeTempDBPath("matrix")
        defer { try? FileManager.default.removeItem(atPath: URL(fileURLWithPath: dbPath).deletingLastPathComponent().path) }

        let store = SpaceStore(dbPath: dbPath)
        let conversations = ConversationManager(episodesDBPath: dbPath)
        let levels = Dictionary(uniqueKeysWithValues: SpaceTools.makeTools(
            store: store,
            conversations: conversations
        ).map { ($0.name, $0.permissionLevel) })

        #expect(levels["space.list"] == .readOnly)
        #expect(levels["space.read"] == .readOnly)
        #expect(levels["space.create"] == .requiresApproval)
        #expect(levels["space.update"] == .requiresApproval)
        #expect(levels["space.item"] == .requiresApproval)
        #expect(levels["space.link"] == .requiresApproval)
    }

    @Test func `dryRun persists nothing`() async throws {
        let dbPath = makeTempDBPath("dryrun")
        defer { try? FileManager.default.removeItem(atPath: URL(fileURLWithPath: dbPath).deletingLastPathComponent().path) }

        let store = SpaceStore(dbPath: dbPath)
        let conversations = ConversationManager(episodesDBPath: dbPath)
        let seeded = try await store.create(name: "Seeded Trip")
        let session = await conversations.createSession(spaceID: seeded.id)
        let dryCtx = ToolContext(conversationID: session.id, dryRun: true)
        let tools = Dictionary(uniqueKeysWithValues: SpaceTools.makeTools(
            store: store,
            conversations: conversations
        ).map { ($0.name, $0) })
        let createTool = try #require(tools["space.create"])
        let itemTool = try #require(tools["space.item"])
        let linkTool = try #require(tools["space.link"])

        let createOut = try await createTool.execute(
            input: ToolInput(toolName: "space.create", argumentsJSON: #"{"name":"Dry Trip"}"#, callID: "d1"),
            context: dryCtx
        )
        #expect(createOut.isError == false)
        #expect(createOut.content.contains("Dry run"))

        let itemOut = try await itemTool.execute(
            input: ToolInput(toolName: "space.item", argumentsJSON: #"{"action":"add","kind":"note","title":"Ghost note"}"#, callID: "d2"),
            context: dryCtx
        )
        #expect(itemOut.isError == false)

        let linkOut = try await linkTool.execute(
            input: ToolInput(toolName: "space.link", argumentsJSON: #"{"clear":true}"#, callID: "d3"),
            context: dryCtx
        )
        #expect(linkOut.isError == false)

        // Every mutating call stayed virtual: no second Space, no items, and the session link is intact.
        let spaces = try await store.list()
        #expect(spaces.count == 1)
        #expect(spaces.first?.id == seeded.id)
        #expect(try await store.listItems(spaceID: seeded.id).isEmpty)
        #expect(await conversations.session(id: session.id)?.spaceID == seeded.id)
    }

    @Test func `scheduler create and goal create auto inherit session space ID`() async throws {
        let dbPath = makeTempDBPath("inherit")
        defer { try? FileManager.default.removeItem(atPath: URL(fileURLWithPath: dbPath).deletingLastPathComponent().path) }

        let spaces = SpaceStore(dbPath: dbPath)
        let conversations = ConversationManager(episodesDBPath: dbPath)
        let goalStore = GoalStore(dbPath: dbPath)
        let goalEngine = GoalEngine(store: goalStore, llm: DummyLLM(), config: GoalsConfig(enabled: true))
        let space = try await spaces.create(name: "Disney")
        let session = await conversations.createSession(spaceID: space.id)

        let manager = FakeSchedulerManager()
        let schedulerCreate = SchedulerCreateTool(
            manager: manager,
            sessionSpaceResolver: { sid in await conversations.session(id: sid)?.spaceID }
        )
        let future = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600 * 48))
        let schedOut = try await schedulerCreate.execute(
            input: ToolInput(
                toolName: "scheduler.create",
                argumentsJSON: #"{"name":"LL Check-In","prompt":"Remind Ben","runAt":"\#(future)"}"#,
                callID: "s1"
            ),
            context: ToolContext(conversationID: session.id)
        )
        #expect(schedOut.isError == false)
        #expect(await manager.createdDrafts.first?.spaceID == space.id)

        let goalCreate = GoalCreateTool(engine: goalEngine, conversations: conversations, goalsEnabled: true)
        let goalOut = try await goalCreate.execute(
            input: ToolInput(
                toolName: "goal.create",
                argumentsJSON: #"{"title":"Plan Park Days","statement":"Finalize itinerary"}"#,
                callID: "g1"
            ),
            context: ToolContext(conversationID: session.id)
        )
        #expect(goalOut.isError == false)
        let allGoals = try await goalStore.list()
        #expect(allGoals.first?.spaceID == space.id)
    }
}
