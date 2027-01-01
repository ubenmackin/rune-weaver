// Rune Weaver Server Tests — Stateful monitor lifecycle, proactive heartbeat, and live settings/routes.

import Foundation
@testable import RuneWeaverCore
@testable import RuneWeaverServer
@testable import RuneWeaverTools
import Testing
import Vapor

private actor ScriptedMonitorLLM: LLMProvider {
    nonisolated let modelInfo = ModelInfo(name: "scripted-monitor", provider: "test", contextLength: 4096)
    private var replies: [String]
    private var callCount = 0

    init(replies: [String] = []) {
        self.replies = replies
    }

    func totalCalls() -> Int {
        callCount
    }

    nonisolated func chat(messages _: [Message], tools _: [any Tool]) -> AsyncStream<LLMResponse> {
        let (stream, continuation) = AsyncStream.makeStream(of: LLMResponse.self)
        Task {
            let text = await self.nextReply()
            continuation.yield(LLMResponse(delta: text, isFinished: true))
            continuation.finish()
        }
        return stream
    }

    private func nextReply() -> String {
        callCount += 1
        if replies.isEmpty {
            return "All clear."
        }
        return replies.removeFirst()
    }

    nonisolated func embeddings(text _: [String]) async throws -> [[Float]] { [] }
}

private struct MonitorEchoTool: Tool, Sendable {
    let name = "echo_tool"
    let description = "Echo tool"
    let permissionLevel = PermissionLevel.readOnly
    var inputSchema: JSONSchema {
        JSONSchema(rawValue: #"{"type":"object"}"#)
    }

    func execute(input: ToolInput, context _: ToolContext) async throws -> ToolOutput {
        .success("ok", callID: input.callID)
    }
}

private final class BudgetExceededMonitorLLM: LLMProvider, Sendable {
    let modelInfo = ModelInfo(name: "stub", provider: "stub", contextLength: 8192)

    func chat(messages _: [Message], tools: [any Tool]) -> AsyncStream<LLMResponse> {
        AsyncStream { continuation in
            if tools.isEmpty {
                continuation.yield(LLMResponse(delta: "Partial draft: email composed but not sent due to iteration limit."))
                continuation.yield(LLMResponse(delta: "", isFinished: true, totalTokens: 15))
            } else {
                continuation.yield(LLMResponse(
                    delta: "Executing tool step...",
                    toolCalls: [ToolInput(toolName: "echo_tool", argumentsJSON: "{}")]
                ))
                continuation.yield(LLMResponse(delta: "", isFinished: true, totalTokens: 12))
            }
            continuation.finish()
        }
    }

    func embeddings(text: [String]) async throws -> [[Float]] {
        Array(repeating: [Float](), count: text.count)
    }
}

private struct MonitorWorkerHarness {
    let worker: ServerSchedulerWorker
    let scheduler: SchedulerStore
    let monitorStates: MonitorStateStore
    let inbox: MonitorReportInbox
    let runs: RunLogStore
    let conversations: ConversationManager
    let directory: URL
}

struct ServerMonitorAndHeartbeatTests {
    private func makeHarness(
        heartbeat: HeartbeatConfig = HeartbeatConfig(),
        llm: any LLMProvider = ScriptedMonitorLLM()
    ) async throws -> MonitorWorkerHarness {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-monitor-worker-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbPath = dir.appendingPathComponent("episodes.db").path
        let scheduler = SchedulerStore(dbPath: dbPath)
        let runs = RunLogStore(dbPath: dbPath)
        let hub = WSHub()
        let conversations = ConversationManager(episodesDBPath: dbPath)
        let gate = PermissionGate()
        let bus = ToolBus(permissionGate: gate)
        let monitorStates = MonitorStateStore(dbPath: dbPath)
        let inbox = MonitorReportInbox()
        await bus.register(tool: MonitorReportTool(inbox: inbox), isEnabled: true)
        await bus.register(tool: MonitorEchoTool(), isEnabled: true)
        let orchestrator = Orchestrator(
            conversations: conversations,
            toolBus: bus,
            llm: llm,
            permissionGate: gate
        )
        let worker = ServerSchedulerWorker(
            scheduler: scheduler,
            runs: runs,
            hub: hub,
            runLock: SchedulerRunLock(),
            orchestrator: orchestrator,
            conversations: conversations,
            toolBus: bus,
            outcomeGate: OutcomeGate(mode: .milestones),
            monitorStateStore: monitorStates,
            monitorReportInbox: inbox,
            heartbeatConfig: heartbeat
        )
        return MonitorWorkerHarness(
            worker: worker,
            scheduler: scheduler,
            monitorStates: monitorStates,
            inbox: inbox,
            runs: runs,
            conversations: conversations,
            directory: dir
        )
    }

    @Test
    func `heartbeat stays disabled by default and skips LLM when quiet`() async throws {
        let llm = ScriptedMonitorLLM()
        let harness = try await makeHarness(heartbeat: HeartbeatConfig(enabled: false), llm: llm)
        defer { try? FileManager.default.removeItem(at: harness.directory) }

        await harness.worker.evaluateHeartbeatIfDue(now: Date())
        #expect(await llm.totalCalls() == 0)
        #expect(await harness.monitorStates.heartbeatState() == nil)

        await harness.worker.updateHeartbeat(
            HeartbeatConfig(enabled: true, intervalMinutes: 30, quietHoursStart: "00:00", quietHoursEnd: "00:00", checklist: "")
        )
        await harness.worker.evaluateHeartbeatIfDue(now: Date())
        #expect(await llm.totalCalls() == 0)
        let state = await harness.monitorStates.heartbeatState()
        #expect(state?.lastOutcome == .quietNoSignals)
    }

    @Test
    func `heartbeat skips during quiet hours and runs when checklist is active`() async throws {
        let llm = ScriptedMonitorLLM(replies: ["Checklist looks fine."])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let quietInstant = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 10, hour: 23, minute: 30)))
        let activeInstant = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 11, hour: 10, minute: 0)))

        let harness = try await makeHarness(
            heartbeat: HeartbeatConfig(
                enabled: true,
                intervalMinutes: 30,
                quietHoursStart: "22:00",
                quietHoursEnd: "07:00",
                checklist: "Check flight alerts"
            ),
            llm: llm
        )
        defer { try? FileManager.default.removeItem(at: harness.directory) }

        await harness.worker.evaluateHeartbeatIfDue(now: quietInstant, calendar: calendar)
        #expect(await llm.totalCalls() == 0)

        await harness.worker.evaluateHeartbeatIfDue(now: activeInstant, calendar: calendar)
        #expect(await llm.totalCalls() == 1)
        let state = await harness.monitorStates.heartbeatState()
        #expect(state?.lastOutcome == .alerted)
        let logged = await harness.runs.list(limit: 10)
        #expect(logged.contains { $0.kind == "heartbeat" && $0.status == "ok" })
    }

    @Test
    func `heartbeat prunes unarchived heartbeat sessions older than 24 hours`() async throws {
        let harness = try await makeHarness(llm: ScriptedMonitorLLM())
        defer { try? FileManager.default.removeItem(at: harness.directory) }

        let oldHeartbeatID = UUID()
        let oldChatID = UUID()
        await harness.conversations.ensureSession(id: oldHeartbeatID, title: "Old heartbeat", source: "heartbeat", overwrite: true)
        await harness.conversations.ensureSession(id: oldChatID, title: "Regular chat", source: "chat", overwrite: true)

        let futureNow = Date().addingTimeInterval(25 * 60 * 60)
        await harness.worker.pruneExpiredHeartbeatSessions(
            now: futureNow,
            retentionSeconds: ServerSchedulerWorker.heartbeatRetentionWindowSeconds
        )

        let archivedHeartbeat = await harness.conversations.session(id: oldHeartbeatID)
        #expect(archivedHeartbeat != nil)
        #expect(archivedHeartbeat?.isArchived == true)
        #expect(await harness.conversations.session(id: oldChatID)?.isArchived == false)

        let freshHeartbeatID = UUID()
        await harness.conversations.ensureSession(id: freshHeartbeatID, title: "Fresh heartbeat", source: "heartbeat", overwrite: true)
        await harness.worker.pruneExpiredHeartbeatSessions(
            now: Date(),
            retentionSeconds: ServerSchedulerWorker.heartbeatRetentionWindowSeconds
        )
        #expect(await harness.conversations.session(id: freshHeartbeatID)?.isArchived == false)

        let preservedHeartbeatID = UUID()
        await harness.conversations.ensureSession(id: preservedHeartbeatID, title: "Just finished heartbeat", source: "heartbeat", overwrite: true)
        await harness.worker.pruneExpiredHeartbeatSessions(
            now: Date().addingTimeInterval(25 * 60 * 60),
            retentionSeconds: ServerSchedulerWorker.heartbeatRetentionWindowSeconds,
            preservingSessionID: preservedHeartbeatID
        )
        #expect(await harness.conversations.session(id: preservedHeartbeatID)?.isArchived == false)
    }

    @Test
    func `monitor unchanged archives quietly and changed surfaces`() async throws {
        let llm = ScriptedMonitorLLM(replies: ["Checked, no diff."])
        let harness = try await makeHarness(llm: llm)
        defer { try? FileManager.default.removeItem(at: harness.directory) }

        let job = try await harness.scheduler.create(NewSchedulerJob(
            name: "Price Watch",
            schedule: "0 * * * *",
            prompt: "Check price",
            enabled: true,
            isMonitor: true
        ))
        let changedResult = await harness.worker.executeJob(job, reason: .cron)
        #expect(changedResult.fired)
        let afterChanged = await harness.monitorStates.state(for: job.id)
        #expect(afterChanged?.consecutiveUnchanged == 0)
        #expect(afterChanged?.lastChangedAt != nil)
        let allRuns = await harness.runs.list(limit: 10)
        #expect(allRuns.contains { $0.kind == "monitor" && $0.jobID == job.id })

        let quietSessionID = UUID()
        await harness.conversations.ensureSession(id: quietSessionID, title: "Quiet run", source: "scheduler", overwrite: true)
        await harness.inbox.beginTurn(sessionID: quietSessionID)
        _ = await harness.inbox.record(
            sessionID: quietSessionID,
            report: MonitorReport(status: .unchanged, summary: "Still $199")
        )
        let quietRun = await harness.runs.append(
            kind: "monitor",
            status: "running",
            message: "Check price",
            jobID: job.id,
            sessionID: quietSessionID,
            durationMs: 0
        )
        _ = await harness.worker.settleMonitorSuccess(
            job: job,
            sessionID: quietSessionID,
            runID: quietRun.id,
            response: OrchestratorResponse(text: "Still $199", sessionID: quietSessionID),
            timing: (startedAt: Date(), finishedAt: Date()),
            reason: .cron
        )
        let updatedRuns = await harness.runs.list(limit: 10)
        #expect(updatedRuns.contains { $0.id == quietRun.id && $0.kind == "monitor_unchanged" })
        let archived = await harness.conversations.session(id: quietSessionID)?.isArchived
        #expect(archived == true)
        let afterQuiet = await harness.monitorStates.state(for: job.id)
        #expect(afterQuiet?.consecutiveUnchanged == 1)
    }

    @Test
    func `budget-exceeded monitor run closes the inbox turn`() async throws {
        let harness = try await makeHarness(llm: BudgetExceededMonitorLLM())
        defer { try? FileManager.default.removeItem(at: harness.directory) }

        let job = try await harness.scheduler.create(NewSchedulerJob(
            name: "Budget Watch",
            schedule: "0 * * * *",
            prompt: "Check price",
            enabled: true,
            maxToolIterations: 1,
            isMonitor: true
        ))
        let result = await harness.worker.executeJob(job, reason: .cron)
        #expect(result.fired)
        let allRuns = await harness.runs.list(limit: 10)
        #expect(allRuns.contains { $0.kind == "monitor" && $0.status == "budget_exceeded" && $0.jobID == job.id })
        #expect(await harness.inbox.isActive(sessionID: result.sessionID) == false)
        #expect(await harness.inbox.record(
            sessionID: result.sessionID,
            report: MonitorReport(status: .changed, summary: "late")
        ) == false)
    }

    @Test
    func `heartbeat settings patch applies live without requiring restart`() async throws {
        let harness = try await makeHarness()
        defer { try? FileManager.default.removeItem(at: harness.directory) }

        var config = RuneWeaverConfig.default
        // The restart set at ServerSettingsRoutes: a heartbeat-only patch leaves
        // every section in it untouched, so the route computes requiresRestart == false.
        let serverBefore = config.server
        let goalsBefore = config.goals
        let proactiveBefore = config.proactive
        let ideasBefore = config.ideas
        let personaBefore = config.persona
        let patch = UpdateSettingsRequest(
            heartbeat: HeartbeatSettingsUpdate(
                enabled: true,
                intervalMinutes: 15,
                quietHoursStart: "21:30",
                quietHoursEnd: "06:45",
                checklist: "Check PR checks"
            )
        )
        try patch.apply(to: &config)
        #expect(patch.carriesHeartbeatPatch == true)
        #expect(config.heartbeat.enabled == true)
        #expect(config.heartbeat.intervalMinutes == 15)
        #expect(config.heartbeat.quietHoursStart == "21:30")
        #expect(config.heartbeat.quietHoursEnd == "06:45")
        #expect(config.heartbeat.checklist == "Check PR checks")
        #expect(config.server == serverBefore)
        #expect(config.goals == goalsBefore)
        #expect(config.proactive == proactiveBefore)
        #expect(config.ideas == ideasBefore)
        #expect(config.persona == personaBefore)

        await harness.worker.updateHeartbeat(config.heartbeat)
        #expect(await harness.worker.currentHeartbeat == config.heartbeat)
        let live = await harness.worker.currentHeartbeat
        #expect(live.enabled == true)
        #expect(live.intervalMinutes == 15)
    }

    @Test
    func `scheduler jobs route enriches monitorState and heartbeat route responds`() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-monitor-routes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbPath = dir.appendingPathComponent("episodes.db").path
        let vectorPath = dir.appendingPathComponent("vectors.db").path

        let app = try await Application.make(.testing)
        let conversations = ConversationManager(episodesDBPath: dbPath)
        let gate = PermissionGate()
        let bus = ToolBus(permissionGate: gate)
        let memory = MemoryEngine(episodesDBPath: dbPath, vectorDBPath: vectorPath)
        let approvals = ApprovalQueue(permissionGate: gate)
        let monitorStates = MonitorStateStore(dbPath: dbPath)
        let orchestrator = Orchestrator(
            conversations: conversations,
            toolBus: bus,
            llm: ScriptedMonitorLLM(),
            memoryEngine: memory,
            approvalQueue: approvals,
            permissionGate: gate
        )
        let context = ServerContext(
            conversations: conversations,
            toolBus: bus,
            orchestrator: orchestrator,
            memoryEngine: memory,
            permissionGate: gate,
            approvals: approvals,
            scheduler: SchedulerStore(dbPath: dbPath),
            monitorStates: monitorStates
        )
        try configureRuneWeaver(app, context: context)
        defer { Task { try? await app.asyncShutdown() } }

        let job = try await context.scheduler.create(NewSchedulerJob(
            name: "Site Watch",
            schedule: "0 * * * *",
            prompt: "Watch site",
            enabled: true,
            isMonitor: true
        ))
        await monitorStates.recordUnchanged(jobID: job.id, summary: "All stable", at: Date())

        let plainJob = try await context.scheduler.create(NewSchedulerJob(
            name: "Morning Digest",
            schedule: "0 7 * * *",
            prompt: "Digest",
            enabled: true
        ))

        let listReq = Request(application: app, method: .GET, url: URI(path: "/scheduler/jobs"), on: app.eventLoopGroup.next())
        let listRes = try await app.responder.respond(to: listReq).get()
        #expect(listRes.status == .ok)
        let decoded = try listRes.content.decode(SchedulerJobsResponse.self)
        let found = decoded.jobs.first { $0.id == job.id }
        #expect(found?.isMonitor == true)
        #expect(found?.monitorState?.consecutiveUnchanged == 1)
        #expect(found?.monitorState?.lastSummary == "All stable")
        let plain = decoded.jobs.first { $0.id == plainJob.id }
        #expect(plain?.isMonitor != true)
        #expect(plain?.monitorState == nil)

        let heartbeatReq = Request(application: app, method: .GET, url: URI(path: "/scheduler/heartbeat"), on: app.eventLoopGroup.next())
        let heartbeatRes = try await app.responder.respond(to: heartbeatReq).get()
        #expect(heartbeatRes.status == .ok)
        let heartbeatSnapshot = try heartbeatRes.content.decode(HeartbeatStatusSnapshot.self)
        #expect(heartbeatSnapshot.enabled == false)
        #expect(heartbeatSnapshot.intervalMinutes == 30)

        let manualRunReq = Request(
            application: app,
            method: .POST,
            url: URI(path: "/scheduler/jobs/\(job.id.uuidString)/run"),
            on: app.eventLoopGroup.next()
        )
        let manualRunRes = try await app.responder.respond(to: manualRunReq).get()
        #expect(manualRunRes.status == .ok)
        let manualRuns = await context.runs.list(limit: 10)
        let manualRun = manualRuns.first { $0.kind == "monitor" && $0.jobID == job.id }
        #expect(manualRun != nil)
        #expect(await monitorStates.state(for: job.id)?.lastChangedAt != nil)
        if let manualSessionID = manualRun?.sessionID {
            #expect(await context.monitorReportInbox.isActive(sessionID: manualSessionID) == false)
        }
    }
}
