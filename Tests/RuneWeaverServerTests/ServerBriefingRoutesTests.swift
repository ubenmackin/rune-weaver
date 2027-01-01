// Rune Weaver Server Tests — `/briefings` routes, WS wake-ups, and push URL routing.

import CryptoKit
import Foundation
import NIOWebSocket
@testable import RuneWeaverCore
@testable import RuneWeaverServer
import Testing
import Vapor

private struct BriefingStubLLM: LLMProvider {
    let modelInfo = ModelInfo(name: "stub", provider: "test", contextLength: 4096)

    func chat(messages _: [Message], tools _: [any Tool]) -> AsyncStream<LLMResponse> {
        AsyncStream { $0.finish() }
    }

    func embeddings(text _: [String]) async throws -> [[Float]] { [] }
}

private actor BriefingRecordingSocket: WSConnectionSocket {
    private(set) var sent: [String] = []

    func send(_ text: String) async throws {
        sent.append(text)
    }

    func close(code _: WebSocketErrorCode) async throws {}
}

struct ServerBriefingRoutesTests {
    private func makeTestApp() async throws -> (Application, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-briefing-routes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbPath = dir.appendingPathComponent("episodes.db").path
        let vectorPath = dir.appendingPathComponent("vectors.db").path

        let app = try await Application.make(.testing)
        let conversations = ConversationManager(episodesDBPath: dbPath)
        let gate = PermissionGate()
        let bus = ToolBus(permissionGate: gate)
        let memory = MemoryEngine(episodesDBPath: dbPath, vectorDBPath: vectorPath)
        let approvals = ApprovalQueue(permissionGate: gate)
        let briefings = BriefingStore(dbPath: dbPath)
        let spaces = SpaceStore(dbPath: dbPath)
        let orchestrator = Orchestrator(
            conversations: conversations,
            toolBus: bus,
            llm: BriefingStubLLM(),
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
            spaces: spaces,
            briefings: briefings
        )
        app.runeWeaver = context
        registerBriefingRoutes(app)
        registerSpaceRoutes(app)
        return (app, dir)
    }

    private func send(
        _ app: Application,
        method: HTTPMethod,
        path: String
    ) async throws -> Response {
        let req = Request(
            application: app,
            method: method,
            url: URI(string: path),
            on: app.eventLoopGroup.next()
        )
        return try await app.responder.respond(to: req).get()
    }

    @Test
    func `list, dismiss, dismiss-all, and broadcasts work end to end`() async throws {
        let (app, dir) = try await makeTestApp()
        defer { try? FileManager.default.removeItem(at: dir) }

        let socket = BriefingRecordingSocket()
        _ = await app.runeWeaver.hub.add(id: UUID(), box: socket)

        let item1 = await app.runeWeaver.briefings.create(BriefingItem(
            kind: .alert,
            title: "Alert 1",
            summary: "Summary 1",
            sourceKind: .monitor,
            sourceName: "Price Watch"
        ))
        _ = await app.runeWeaver.briefings.create(BriefingItem(
            kind: .digest,
            title: "Digest 1",
            summary: "Summary 2",
            sourceKind: .scheduler,
            sourceName: "Morning Digest"
        ))

        let listRes = try await send(app, method: .GET, path: "/briefings?status=unread")
        #expect(listRes.status == .ok)
        let listResponse = try listRes.content.decode(BriefingsListResponse.self)
        #expect(listResponse.unreadCount == 2)
        #expect(listResponse.briefings.count == 2)

        let dismissRes = try await send(app, method: .POST, path: "/briefings/\(item1.id.uuidString)/dismiss")
        #expect(dismissRes.status == .ok)
        let dismissBody = try dismissRes.content.decode(BriefingDismissResponse.self)
        #expect(dismissBody.dismissed)
        #expect(dismissBody.id == item1.id)

        let dismissAllRes = try await send(app, method: .POST, path: "/briefings/dismiss-all")
        #expect(dismissAllRes.status == .ok)
        let dismissAllBody = try dismissAllRes.content.decode(BriefingDismissAllResponse.self)
        #expect(dismissAllBody.dismissedCount == 1)

        let afterRes = try await send(app, method: .GET, path: "/briefings?status=unread")
        #expect(afterRes.status == .ok)
        let afterBody = try afterRes.content.decode(BriefingsListResponse.self)
        #expect(afterBody.unreadCount == 0)
        #expect(afterBody.totalCount == 2)
        #expect(afterBody.briefings.isEmpty)

        let frames = await socket.sent
        #expect(frames.contains { $0.contains("briefings_changed") })

        try await app.asyncShutdown()
    }

    @Test
    func `space detail enriches linked monitors with monitorState`() async throws {
        let (app, dir) = try await makeTestApp()
        defer { try? FileManager.default.removeItem(at: dir) }

        let space = try await app.runeWeaver.spaces.create(name: "Shopping", summary: "Price watches")
        let job = try await app.runeWeaver.scheduler.create(NewSchedulerJob(
            name: "Monitor Price",
            schedule: "0 10 * * *",
            prompt: "Check price",
            spaceID: space.id,
            isMonitor: true
        ))
        await app.runeWeaver.monitorStates.recordChanged(
            jobID: job.id,
            summary: "Dropped to $499",
            stateJSON: #"{"price":499}"#
        )
        let briefing = await app.runeWeaver.briefings.create(BriefingItem(
            title: "Drop",
            summary: "Dropped to $499",
            sourceKind: .monitor,
            sourceName: job.name,
            spaceId: space.id
        ))

        let detailRes = try await send(app, method: .GET, path: "/spaces/\(space.id.uuidString)")
        #expect(detailRes.status == .ok)
        let detail = try detailRes.content.decode(SpaceDetailDTO.self)
        #expect(detail.space.monitorCount == 1)
        #expect(detail.jobs.count == 1)
        #expect(detail.jobs[0].isMonitor)
        #expect(detail.jobs[0].monitorState?.lastSummary == "Dropped to $499")

        let deleteRes = try await send(app, method: .DELETE, path: "/spaces/\(space.id.uuidString)")
        #expect(deleteRes.status == .noContent)

        let allBriefings = await app.runeWeaver.briefings.list(status: .all)
        #expect(allBriefings.first(where: { $0.id == briefing.id })?.spaceId == nil)

        try await app.asyncShutdown()
    }

    @Test
    func `composite notifier routes approval pushes to approvals and monitor pushes to dashboard`() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-push-routing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let keys = WebPushKeys(privateKey: P256.Signing.PrivateKey())
        let subs = PushSubscriptionStore(dbPath: dir.appendingPathComponent("push.db").path)
        let sender = WebPushSender(vapidKeys: keys, subscriptions: subs, transport: NoOpWebPushTransport())
        let notifier = CompositeSchedulerNotifier(primary: nil, pushSender: sender)

        await notifyKindAware(
            notifier,
            kind: .approvalRequested,
            config: NotificationsConfig(),
            title: "Approval",
            body: "Action waiting",
            identifier: "approval-1"
        )
        await notifyKindAware(
            notifier,
            kind: .schedulerRun,
            config: NotificationsConfig(),
            title: "Monitor",
            body: "Price dropped",
            identifier: "monitor-1"
        )
        #expect(CompositeSchedulerNotifier.targetURL(for: .approvalRequested) == "/#approvals")
        #expect(CompositeSchedulerNotifier.targetURL(for: .schedulerRun) == "/#dashboard")
        #expect(CompositeSchedulerNotifier.targetURL(for: .goalAdvance) == "/#dashboard")
        #expect(notifier.currentNotifications.schedulerRun)
    }
}
