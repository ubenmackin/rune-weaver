// Rune Weaver Tests — One-off check-in persistence, firing, expiry, validation, and surfacing.

import Foundation
@testable import RuneWeaverCore
@testable import RuneWeaverServer
import Testing
import Vapor

private final class OneOffStubLLM: LLMProvider, Sendable {
    let modelInfo = ModelInfo(name: "stub", provider: "stub", contextLength: 4096)

    func chat(messages _: [Message], tools _: [any Tool]) -> AsyncStream<LLMResponse> {
        AsyncStream { continuation in
            continuation.yield(LLMResponse(delta: "Check-in reminder delivered."))
            continuation.yield(LLMResponse(delta: "", isFinished: true, totalTokens: 5))
            continuation.finish()
        }
    }

    func embeddings(text: [String]) async throws -> [[Float]] {
        Array(repeating: [Float](), count: text.count)
    }
}

private struct CapturingNotifier: SchedulerNotifier, Sendable {
    let counter: CallCounter

    func notify(title: String, body: String) async {
        await counter.record("\(title): \(body)")
    }

    func notify(title: String, body: String, identifier _: String?) async {
        await counter.record("\(title): \(body)")
    }
}

private actor CallCounter {
    var items: [String] = []

    func record(_ value: String) {
        items.append(value)
    }

    func count() -> Int {
        items.count
    }
}

private func makeTempDBPath() -> String {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("rw-oneoff-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("episodes.db").path
}

private func makeWorker(
    store: SchedulerStore,
    dbPath: String,
    mode: ProactiveMode = .milestones,
    notifier: any SchedulerNotifier? = nil
) -> ServerSchedulerWorker {
    let conversations = ConversationManager()
    let toolBus = ToolBus()
    let orchestrator = Orchestrator(
        conversations: conversations,
        toolBus: toolBus,
        llm: OneOffStubLLM()
    )
    let runs = RunLogStore(dbPath: dbPath)
    let hub = WSHub()
    let lock = SchedulerRunLock()
    return ServerSchedulerWorker(
        scheduler: store,
        runs: runs,
        hub: hub,
        runLock: lock,
        orchestrator: orchestrator,
        conversations: conversations,
        toolBus: toolBus,
        notifier: notifier,
        proactiveConfig: ProactiveConfig(mode: mode)
    )
}

/// Builds a context sharing one store, run log, and lock across the manual
/// route and the tick worker, so a manual fire is visible to the next tick.
private func makeManualOneOffContext(
    store: SchedulerStore,
    dbPath: String,
    counter: CallCounter
) -> ServerContext {
    let base = URL(fileURLWithPath: dbPath).deletingLastPathComponent()
    let conversations = ConversationManager()
    let gate = PermissionGate()
    let approvals = ApprovalQueue(permissionGate: gate)
    let bus = ToolBus(permissionGate: gate)
    let memory = MemoryEngine(
        episodesDBPath: dbPath,
        vectorDBPath: base.appendingPathComponent("vectors").path,
        profilePath: base.appendingPathComponent("profile.json").path
    )
    let orchestrator = Orchestrator(
        conversations: conversations,
        toolBus: bus,
        llm: OneOffStubLLM(),
        memoryEngine: memory
    )
    let runs = RunLogStore(dbPath: dbPath)
    let hub = WSHub()
    let lock = SchedulerRunLock()
    let worker = ServerSchedulerWorker(
        scheduler: store,
        runs: runs,
        hub: hub,
        runLock: lock,
        orchestrator: orchestrator,
        conversations: conversations,
        toolBus: bus,
        notifier: CapturingNotifier(counter: counter),
        proactiveConfig: ProactiveConfig(mode: .milestones)
    )
    return ServerContext(
        conversations: conversations,
        toolBus: bus,
        orchestrator: orchestrator,
        memoryEngine: memory,
        permissionGate: gate,
        approvals: approvals,
        scheduler: store,
        runs: runs,
        hub: hub,
        runLock: lock,
        schedulerWorker: worker
    )
}

@Suite("One-Off Check-Ins & Auto-Expiry")
struct SchedulerOneOffTests {
    @Test
    func `One-off job persists round-trip in SQLite with provenance and defaults to catch_up`() async throws {
        let dbPath = makeTempDBPath()
        let store = await SchedulerStore.load(dbPath: dbPath)
        let targetDate = Date().addingTimeInterval(3600 * 24 * 7)
        let originSession = UUID()
        let spaceID = UUID()

        let created = try await store.create(NewSchedulerJob(
            name: "Disney Lightning Lanes",
            schedule: "",
            prompt: "Remind Ben to book Lightning Lanes.",
            runAt: targetDate,
            createdBy: .agent,
            originSessionID: originSession,
            spaceID: spaceID
        ))

        #expect(created.misfirePolicy == .catchUp)
        #expect(created.createdBy == .agent)
        #expect(created.originSessionID == originSession)
        #expect(created.spaceID == spaceID)
        #expect(created.isOneOff)

        let reloaded = await SchedulerStore.load(dbPath: dbPath)
        let fetched = await reloaded.job(id: created.id)
        #expect(fetched != nil)
        #expect(fetched?.name == "Disney Lightning Lanes")
        #expect(fetched?.misfirePolicy == .catchUp)
        #expect(fetched?.createdBy == .agent)
        #expect(fetched?.originSessionID == originSession)
        #expect(fetched?.spaceID == spaceID)
        if let fetchedRunAt = fetched?.runAt {
            #expect(abs(fetchedRunAt.timeIntervalSince(targetDate)) < 1.0)
        } else {
            Issue.record("Expected persisted runAt")
        }
    }

    @Test
    func `Validation rejects invalid runAt combinations and past dates`() async {
        let store = SchedulerStore()
        let future = Date().addingTimeInterval(3600)
        let past = Date().addingTimeInterval(-3600)

        await #expect(throws: SchedulerStoreError.self) {
            try await store.create(NewSchedulerJob(
                name: "Past check-in",
                schedule: "",
                prompt: "Too late",
                runAt: past
            ))
        }
        await #expect(throws: SchedulerStoreError.self) {
            try await store.create(NewSchedulerJob(
                name: "Both triggers",
                schedule: "0 8 * * *",
                prompt: "Conflict",
                runAt: future
            ))
        }
        await #expect(throws: SchedulerStoreError.self) {
            try await store.create(NewSchedulerJob(
                name: "One-off with expiry",
                schedule: "",
                prompt: "Conflict",
                runAt: future,
                expiresAt: future.addingTimeInterval(3600)
            ))
        }
        await #expect(throws: SchedulerStoreError.invalidField(
            "isMonitor is only valid for recurring or watcher jobs, not one-off runAt jobs"
        )) {
            try await store.create(NewSchedulerJob(
                name: "Monitor check-in",
                schedule: "",
                prompt: "Watch price",
                runAt: future,
                isMonitor: true
            ))
        }
    }

    @Test
    func `One-off lead-time boundaries reject 59s and beyond 730d and accept 60s and 730d`() async throws {
        let now = Date()
        let horizonSeconds: TimeInterval = 730 * 24 * 60 * 60

        // Exact edges use the injected-now seam; offsets from a live clock would
        // drift below the 60s minimum before validation runs.
        #expect(throws: SchedulerJobManagementError.invalidField("runAt must be at least 60 seconds in the future")) {
            try OneOffScheduleTimeValidation.validateRunAt(now.addingTimeInterval(59), now: now)
        }
        try OneOffScheduleTimeValidation.validateRunAt(now.addingTimeInterval(60), now: now)
        try OneOffScheduleTimeValidation.validateRunAt(now.addingTimeInterval(horizonSeconds), now: now)
        #expect(throws: SchedulerJobManagementError.invalidField("runAt must be at most 730 days in the future")) {
            try OneOffScheduleTimeValidation.validateRunAt(now.addingTimeInterval(horizonSeconds + 1), now: now)
        }

        let store = SchedulerStore()
        await #expect(throws: SchedulerStoreError.invalidField("runAt must be at least 60 seconds in the future")) {
            try await store.create(NewSchedulerJob(
                name: "59s lead",
                schedule: "",
                prompt: "Too soon",
                runAt: Date().addingTimeInterval(59)
            ))
        }
        await #expect(throws: SchedulerStoreError.invalidField("runAt must be at most 730 days in the future")) {
            try await store.create(NewSchedulerJob(
                name: "Beyond horizon",
                schedule: "",
                prompt: "Too far",
                runAt: Date().addingTimeInterval(horizonSeconds + 3600)
            ))
        }
        let horizonJob = try await store.create(NewSchedulerJob(
            name: "730d horizon",
            schedule: "",
            prompt: "Far future",
            runAt: Date().addingTimeInterval(horizonSeconds)
        ))
        #expect(horizonJob.isOneOff)
    }

    @Test
    func `One-off job fires exactly once with catch_up and disables itself`() async throws {
        let dbPath = makeTempDBPath()
        let store = await SchedulerStore.load(dbPath: dbPath)
        let runAt = Date().addingTimeInterval(120)
        let counter = CallCounter()
        let worker = makeWorker(store: store, dbPath: dbPath, mode: .milestones, notifier: CapturingNotifier(counter: counter))

        let job = try await store.create(NewSchedulerJob(
            name: "Book Lightning Lanes",
            schedule: "",
            prompt: "Time to book Lightning Lanes!",
            runAt: runAt,
            createdBy: .agent
        ))

        let next = await worker.nextFireDate(after: Date())
        #expect(next?.jobName == "Book Lightning Lanes")

        // Simulate waking up 2 hours late (catch-up).
        let wakeTime = runAt.addingTimeInterval(7200)
        let firstTick = await worker.tick(now: wakeTime)
        #expect(firstTick.count == 1)
        #expect(firstTick.first?.fired == true)
        #expect(firstTick.first?.fireReason == .oneOff)

        let afterFirst = await store.job(id: job.id)
        #expect(afterFirst?.enabled == false)
        #expect(afterFirst?.firedAt != nil)
        #expect(await counter.count() == 1)

        // Second tick must never double-fire.
        let secondTick = await worker.tick(now: wakeTime.addingTimeInterval(60))
        #expect(secondTick.isEmpty)
        #expect(await counter.count() == 1)
    }

    @Test
    func `Run session inherits job space from the first turn`() async throws {
        let dbPath = makeTempDBPath()
        let store = await SchedulerStore.load(dbPath: dbPath)
        let spaceID = UUID()
        let worker = makeWorker(store: store, dbPath: dbPath)

        let job = try await store.create(NewSchedulerJob(
            name: "Spaced check-in",
            schedule: "",
            prompt: "Remind Ben inside the Space.",
            runAt: Date().addingTimeInterval(120),
            createdBy: .agent,
            spaceID: spaceID
        ))
        #expect(job.spaceID == spaceID)

        let results = await worker.tick(now: Date().addingTimeInterval(7200))
        let fired = try #require(results.first)
        #expect(fired.fired == true)
        #expect(fired.fireReason == .oneOff)

        // The per-run session carries the job's Space link from creation so
        // Space footing and filters stay joinable from turn one.
        let session = await worker.conversations.session(id: fired.sessionID)
        #expect(session?.spaceID == spaceID)
    }

    @Test
    func `Scheduler store unlink clears job link on reload`() async throws {
        let dbPath = makeTempDBPath()
        let store = await SchedulerStore.load(dbPath: dbPath)
        let spaceID = UUID()

        let linked = try await store.create(NewSchedulerJob(
            name: "Linked check-in",
            schedule: "",
            prompt: "Keeps its Space until unlink.",
            runAt: Date().addingTimeInterval(3600),
            spaceID: spaceID
        ))
        let unrelated = try await store.create(NewSchedulerJob(
            name: "Unlinked check-in",
            schedule: "0 8 * * *",
            prompt: "Never pointed at the deleted Space."
        ))

        await store.unlinkSpace(spaceID)

        let inMemoryLinked = await store.job(id: linked.id)
        #expect(inMemoryLinked?.spaceID == nil)
        let inMemoryUnrelated = await store.job(id: unrelated.id)
        #expect(inMemoryUnrelated?.spaceID == nil)

        // The unlink persists: a fresh store over the same database stays unlinked too.
        let reloaded = await SchedulerStore.load(dbPath: dbPath)
        let reloadedLinked = await reloaded.job(id: linked.id)
        #expect(reloadedLinked?.spaceID == nil)
        #expect(reloadedLinked != nil)
        let reloadedUnrelated = await reloaded.job(id: unrelated.id)
        #expect(reloadedUnrelated?.spaceID == nil)
    }

    @Test
    func `Strict one-off past grace skips firing and marks fired`() async throws {
        let dbPath = makeTempDBPath()
        let store = await SchedulerStore.load(dbPath: dbPath)
        let runAt = Date().addingTimeInterval(120)
        let worker = makeWorker(store: store, dbPath: dbPath)

        let job = try await store.create(NewSchedulerJob(
            name: "Strict check-in",
            schedule: "",
            prompt: "Only fire on time",
            misfirePolicy: "strict",
            runAt: runAt
        ))

        let results = await worker.tick(now: runAt.addingTimeInterval(600))
        #expect(results.isEmpty)
        let updated = await store.job(id: job.id)
        #expect(updated?.enabled == false)
        #expect(updated?.firedAt != nil)
    }

    @Test
    func `Recurring job auto-disables when expiresAt is reached`() async throws {
        let dbPath = makeTempDBPath()
        let store = await SchedulerStore.load(dbPath: dbPath)
        let expiresAt = Date().addingTimeInterval(3600)
        let worker = makeWorker(store: store, dbPath: dbPath)

        let job = try await store.create(NewSchedulerJob(
            name: "Vacation Watch",
            schedule: "0 8 * * *",
            prompt: "Check flights",
            expiresAt: expiresAt
        ))

        let results = await worker.tick(now: expiresAt.addingTimeInterval(10))
        #expect(results.isEmpty)
        let updated = await store.job(id: job.id)
        #expect(updated?.enabled == false)
    }

    @Test
    func `Manual run consumes one-off so a later tick does not double-fire`() async throws {
        let dbPath = makeTempDBPath()
        let store = await SchedulerStore.load(dbPath: dbPath)
        let counter = CallCounter()
        let context = makeManualOneOffContext(store: store, dbPath: dbPath, counter: counter)
        let runAt = Date().addingTimeInterval(3600)
        let job = try await store.create(NewSchedulerJob(
            name: "Manual check-in",
            schedule: "",
            prompt: "Remind Ben about the manual check-in!",
            runAt: runAt
        ))

        // Run Now before runAt, through the real manual route.
        let app = try await Application.make(.testing)
        app.runeWeaver = context
        registerSchedulerRunRoute(app)
        let response: Response
        do {
            let request = Request(
                application: app,
                method: .POST,
                url: URI(string: "/scheduler/jobs/\(job.id.uuidString)/run"),
                on: app.eventLoopGroup.next()
            )
            response = try await app.responder.respond(to: request).get()
            try await app.asyncShutdown()
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        #expect(response.status == .ok)

        let afterManual = await store.job(id: job.id)
        #expect(afterManual?.enabled == false)
        #expect(afterManual?.firedAt != nil)
        let manualRuns = await context.runs.list(jobID: job.id)
        #expect(manualRuns.count == 1)
        #expect(manualRuns.first?.status == "ok")

        // The tick at runAt must not execute the consumed check-in again.
        let tickResults = await context.schedulerWorker.tick(now: runAt.addingTimeInterval(60))
        #expect(tickResults.isEmpty)
        let runsAfterTick = await context.runs.list(jobID: job.id)
        #expect(runsAfterTick.count == 1)
        #expect(await counter.count() == 0)
    }

    @Test
    func `OutcomeGate treats oneOffCheckIn as milestone`() async {
        let gate = OutcomeGate(mode: .milestones)
        let decision = await gate.decide(event: ProactiveEvent(
            kind: .oneOffCheckIn,
            title: "Book Disney Lightning Lanes",
            outcome: "Reminder ready."
        ))
        #expect(decision.surface == true)

        let guardedGate = OutcomeGate(mode: .guarded)
        let guardedDecision = await guardedGate.decide(event: ProactiveEvent(
            kind: .oneOffCheckIn,
            title: "Book Disney Lightning Lanes",
            outcome: "Reminder ready."
        ))
        #expect(guardedDecision.surface == true)
    }
}
