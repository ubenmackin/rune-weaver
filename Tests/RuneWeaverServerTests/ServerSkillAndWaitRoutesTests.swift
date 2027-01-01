// Rune Weaver Server Tests — /skills CRUD and /waits list/cancel/delete routes.

import Foundation
@testable import RuneWeaverCore
@testable import RuneWeaverServer
import Testing
import Vapor

private struct DummyLLM: LLMProvider, Sendable {
    let modelInfo = ModelInfo(name: "stub", provider: "test", contextLength: 4096)
    func chat(messages _: [Message], tools _: [any Tool]) -> AsyncStream<LLMResponse> {
        AsyncStream {
            $0.yield(LLMResponse(delta: "ok", isFinished: true))
            $0.finish()
        }
    }

    func embeddings(text _: [String]) async throws -> [[Float]] { [] }
}

private struct SkillWaitTestApp {
    let app: Application
    let context: ServerContext
    let dir: URL
}

struct ServerSkillAndWaitRoutesTests {
    private func makeTestApp() async throws -> SkillWaitTestApp {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-skill-wait-routes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbPath = dir.appendingPathComponent("episodes.db").path
        let vecPath = dir.appendingPathComponent("vectors.db").path
        let skillsDir = dir.appendingPathComponent("skills", isDirectory: true)

        let app = try await Application.make(.testing)
        let gate = PermissionGate()
        let bus = ToolBus(permissionGate: gate)
        let conversations = ConversationManager(episodesDBPath: dbPath)
        let memory = MemoryEngine(episodesDBPath: dbPath, vectorDBPath: vecPath)
        let approvals = ApprovalQueue(permissionGate: gate)
        let orchestrator = Orchestrator(
            conversations: conversations,
            toolBus: bus,
            llm: DummyLLM(),
            memoryEngine: memory,
            approvalQueue: approvals,
            permissionGate: gate
        )
        let context = ServerContext(
            config: .default,
            conversations: conversations,
            toolBus: bus,
            orchestrator: orchestrator,
            memoryEngine: memory,
            permissionGate: gate,
            approvals: approvals,
            scheduler: SchedulerStore(dbPath: dbPath),
            skills: SkillStore(directory: skillsDir),
            waits: WaitStore(dbPath: dbPath)
        )
        try configureRuneWeaver(app, context: context)
        return SkillWaitTestApp(app: app, context: context, dir: dir)
    }

    private func respond(
        app: Application,
        method: HTTPMethod,
        path: String,
        body: String? = nil
    ) async throws -> Response {
        var headers = HTTPHeaders()
        var buffer: ByteBuffer?
        if let body {
            headers.contentType = .json
            buffer = ByteBuffer(string: body)
        }
        let req = Request(
            application: app,
            method: method,
            url: URI(path: path),
            headers: headers,
            collectedBody: buffer,
            on: app.eventLoopGroup.next()
        )
        return try await app.responder.respond(to: req).get()
    }

    @Test func `skills crud lifecycle works end to end`() async throws {
        let harness = try await makeTestApp()
        let app = harness.app
        let dir = harness.dir
        defer {
            Task { try? await app.asyncShutdown() }
            try? FileManager.default.removeItem(at: dir)
        }

        let createBody = """
        {"name":"Disney Prep","description":"Park day checklist","body":"1. Book lightning lanes."}
        """
        let createRes = try await respond(app: app, method: .POST, path: "/skills", body: createBody)
        #expect(createRes.status == .created)
        let created = try createRes.content.decode(SkillDocumentDTO.self)
        #expect(created.slug == "disney-prep")
        #expect(created.source == "owner")

        let listRes = try await respond(app: app, method: .GET, path: "/skills")
        #expect(listRes.status == .ok)
        let listed = try listRes.content.decode(SkillListResponseDTO.self)
        #expect(listed.skills.count == 1)

        let updateRes = try await respond(
            app: app,
            method: .PUT,
            path: "/skills/disney-prep",
            body: #"{"enabled":false,"body":"Updated steps."}"#
        )
        #expect(updateRes.status == .ok)
        let updated = try updateRes.content.decode(SkillDocumentDTO.self)
        #expect(!updated.enabled)
        #expect(updated.body == "Updated steps.")

        let deleteRes = try await respond(app: app, method: .DELETE, path: "/skills/disney-prep")
        #expect(deleteRes.status == .noContent)
        let missingRes = try await respond(app: app, method: .GET, path: "/skills/disney-prep")
        #expect(missingRes.status == .notFound)
    }

    @Test func `waits list cancel and delete routes work`() async throws {
        let harness = try await makeTestApp()
        let app = harness.app
        let context = harness.context
        let dir = harness.dir
        defer {
            Task { try? await app.asyncShutdown() }
            try? FileManager.default.removeItem(at: dir)
        }

        let wait = WaitCondition(
            title: "Vendor quote",
            channel: .email,
            expectedSender: "vendor@example.com",
            resumePrompt: "Summarize quote.",
            expiresAt: Date().addingTimeInterval(3600)
        )
        _ = try await context.waits.create(wait)

        let listRes = try await respond(app: app, method: .GET, path: "/waits")
        #expect(listRes.status == .ok)
        let listed = try listRes.content.decode(WaitListResponseDTO.self)
        #expect(listed.waits.count == 1)
        #expect(listed.waits.first?.status == "waiting")

        let cancelRes = try await respond(app: app, method: .POST, path: "/waits/\(wait.id.uuidString)/cancel")
        #expect(cancelRes.status == .ok)
        let cancelled = try cancelRes.content.decode(WaitConditionDTO.self)
        #expect(cancelled.status == "cancelled")

        let deleteRes = try await respond(app: app, method: .DELETE, path: "/waits/\(wait.id.uuidString)")
        #expect(deleteRes.status == .noContent)
    }
}
