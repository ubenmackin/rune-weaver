// Rune Weaver Server Tests — ServerSchedulerWorker async wait-for-reply evaluation & untrusted wrapping.

import Foundation
@testable import RuneWeaverCore
@testable import RuneWeaverServer
import Testing

private actor WaitCaptureLLM: LLMProvider {
    nonisolated let modelInfo = ModelInfo(name: "wait-stub", provider: "test", contextLength: 4096)
    var capturedPrompts: [String] = []

    nonisolated func chat(messages: [Message], tools _: [any Tool]) -> AsyncStream<LLMResponse> {
        let joined = messages.map(\.content).joined(separator: "\n")
        let (stream, continuation) = AsyncStream.makeStream(of: LLMResponse.self)
        Task {
            await self.record(joined)
            continuation.yield(LLMResponse(delta: "Resumed turn complete.", isFinished: true))
            continuation.finish()
        }
        return stream
    }

    private func record(_ text: String) {
        capturedPrompts.append(text)
    }

    nonisolated func embeddings(text _: [String]) async throws -> [[Float]] { [] }
}

private struct FakeEmailSearchTool: Tool, Sendable {
    let name = "email.search"
    let description = "Fake email search for wait tests."
    let inputSchema = JSONSchema(rawValue: #"{"type":"object"}"#)
    let permissionLevel: PermissionLevel = .readOnly
    let payloadJSON: String

    func execute(input: ToolInput, context _: ToolContext) async throws -> ToolOutput {
        .success(payloadJSON, callID: input.callID)
    }
}

private struct WaitWorkerHarness {
    let worker: ServerSchedulerWorker
    let waits: WaitStore
    let llm: WaitCaptureLLM
    let runs: RunLogStore
    let dir: URL
}

struct ServerSchedulerWorkerWaitsTests {
    private func makeHarness(emailPayload: String) async throws -> WaitWorkerHarness {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-wait-worker-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbPath = dir.appendingPathComponent("episodes.db").path
        let vecPath = dir.appendingPathComponent("vectors.db").path

        let gate = PermissionGate()
        let bus = ToolBus(permissionGate: gate)
        await bus.register(tool: FakeEmailSearchTool(payloadJSON: emailPayload), isEnabled: true)
        let conversations = ConversationManager(episodesDBPath: dbPath)
        let llm = WaitCaptureLLM()
        let orchestrator = Orchestrator(
            conversations: conversations,
            toolBus: bus,
            llm: llm,
            memoryEngine: MemoryEngine(episodesDBPath: dbPath, vectorDBPath: vecPath),
            permissionGate: gate
        )
        let waits = WaitStore(dbPath: dbPath)
        let runs = RunLogStore(dbPath: dbPath)
        let worker = ServerSchedulerWorker(
            scheduler: SchedulerStore(dbPath: dbPath),
            runs: runs,
            hub: WSHub(),
            runLock: SchedulerRunLock(),
            orchestrator: orchestrator,
            conversations: conversations,
            toolBus: bus,
            waitStore: waits
        )
        return WaitWorkerHarness(worker: worker, waits: waits, llm: llm, runs: runs, dir: dir)
    }

    @Test func `matching inbound email skips baseline wraps untrusted and resumes once`() async throws {
        let payload = """
        {"messages":[
          {"id":"old-1","from":"alice@example.com","subject":"Re: Quote","snippet":"Old message","date":"2026-01-01T00:00:00Z"},
          {"id":"new-2","from":"alice@example.com","subject":"Re: Quote","snippet":"Price is $500","date":"2026-12-31T23:59:59Z"}
        ]}
        """
        let harness = try await makeHarness(emailPayload: payload)
        let (worker, waits, llm, runs, dir) = (harness.worker, harness.waits, harness.llm, harness.runs, harness.dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = Date(timeIntervalSince1970: 1_798_700_000)
        let wait = WaitCondition(
            title: "Alice Quote",
            channel: .email,
            expectedSender: "alice@example.com",
            subjectOrKeyword: "Quote",
            resumePrompt: "Compare with budget.",
            expiresAt: now.addingTimeInterval(3600),
            baselineIDs: ["email:old-1"],
            createdAt: now.addingTimeInterval(-60)
        )
        _ = try await waits.create(wait)

        let changed = await worker.evaluateActiveWaits(now: now)
        #expect(changed)
        let updated = try await waits.get(id: wait.id)
        #expect(updated?.status == .replied)
        #expect(updated?.matchedSummary?.contains("alice@example.com") == true)

        let prompts = await llm.capturedPrompts
        #expect(prompts.count == 1)
        #expect(prompts.first?.contains(ContentTrustLabeler.beginPrefix) == true)
        #expect(prompts.first?.contains("Price is $500") == true)
        #expect(prompts.first?.contains("Compare with budget.") == true)

        let secondChanged = await worker.evaluateActiveWaits(now: now.addingTimeInterval(120))
        #expect(!secondChanged)
        #expect(await llm.capturedPrompts.count == 1)

        let logged = await runs.list(limit: 10)
        #expect(logged.contains { $0.kind == "wait_resume" && $0.status == "ok" })
    }

    @Test func `expired wait transitions to timed out and resumes timeout prompt`() async throws {
        let harness = try await makeHarness(emailPayload: #"{"messages":[]}"#)
        let (worker, waits, llm, runs, dir) = (harness.worker, harness.waits, harness.llm, harness.runs, harness.dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = Date()
        let wait = WaitCondition(
            title: "Mom RSVP",
            channel: .email,
            expectedSender: "mom@example.com",
            resumePrompt: "Book table.",
            timeoutPrompt: "Follow up politely.",
            expiresAt: now.addingTimeInterval(-10),
            createdAt: now.addingTimeInterval(-3600)
        )
        _ = try await waits.create(wait)

        let changed = await worker.evaluateActiveWaits(now: now)
        #expect(changed)
        let updated = try await waits.get(id: wait.id)
        #expect(updated?.status == .timedOut)

        let prompts = await llm.capturedPrompts
        #expect(prompts.count == 1)
        #expect(prompts.first?.contains("Follow up politely.") == true)
        #expect(await runs.list(limit: 10).contains { $0.kind == "wait_resume" })
    }
}
