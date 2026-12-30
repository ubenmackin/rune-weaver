// Rune Weaver Server Tests — `/spaces` CRUD, items, and session `spaceId` PATCH/filter routes.

import Foundation
import NIOWebSocket
@testable import RuneWeaverCore
@testable import RuneWeaverServer
import Testing
import Vapor

private struct SpaceRouteStubLLM: LLMProvider {
    let modelInfo = ModelInfo(name: "stub", provider: "test", contextLength: 4096)

    func chat(messages _: [Message], tools _: [any Tool]) -> AsyncStream<LLMResponse> {
        AsyncStream { $0.finish() }
    }

    func embeddings(text _: [String]) async throws -> [[Float]] { [] }
}

/// Recording socket capturing `spaces_changed` broadcasts without a live handshake.
private actor SpaceRouteRecordingSocket: WSConnectionSocket {
    /// Frames delivered to this connection, in delivery order.
    private(set) var sent: [String] = []

    /// Records one frame.
    func send(_ text: String) async throws {
        sent.append(text)
    }

    /// Ignored; these tests never close the connection.
    func close(code _: WebSocketErrorCode) async throws {}
}

struct ServerSpaceRoutesTests {
    private func makeTestApp() async throws -> (Application, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-space-routes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbPath = dir.appendingPathComponent("episodes.db").path
        let vectorPath = dir.appendingPathComponent("vectors.db").path

        let app = try await Application.make(.testing)
        let conversations = ConversationManager(episodesDBPath: dbPath)
        let gate = PermissionGate()
        let bus = ToolBus(permissionGate: gate)
        let memory = MemoryEngine(episodesDBPath: dbPath, vectorDBPath: vectorPath)
        let approvals = ApprovalQueue(permissionGate: gate)
        let spaces = SpaceStore(dbPath: dbPath)
        let goals = GoalStore(dbPath: dbPath)
        let orchestrator = Orchestrator(
            conversations: conversations,
            toolBus: bus,
            llm: SpaceRouteStubLLM(),
            memoryEngine: memory,
            approvalQueue: approvals,
            permissionGate: gate,
            spaceContextProvider: SpaceContextBridge(spaces: spaces, conversations: conversations)
        )
        let context = ServerContext(
            conversations: conversations,
            toolBus: bus,
            orchestrator: orchestrator,
            memoryEngine: memory,
            permissionGate: gate,
            approvals: approvals,
            goals: goals,
            spaces: spaces,
            goalsConfig: GoalsConfig(enabled: true)
        )
        app.runeWeaver = context
        registerSpaceRoutes(app)
        registerSessionRoutes(app)
        registerGoalRoutes(app)
        return (app, dir)
    }

    private func send(
        _ app: Application,
        method: HTTPMethod,
        path: String,
        body: some Encodable? = nil as String?
    ) async throws -> Response {
        var headers = HTTPHeaders()
        var buffer: ByteBuffer?
        if let body {
            headers.add(name: .contentType, value: "application/json")
            let data = try JSONEncoder().encode(body)
            buffer = ByteBuffer(bytes: data)
        }
        let req = Request(
            application: app,
            method: method,
            url: URI(string: path),
            headers: headers,
            collectedBody: buffer,
            on: app.eventLoopGroup.next()
        )
        return try await app.responder.respond(to: req).get()
    }

    @Test func `spaces and sessions REST lifecycle`() async throws {
        let (app, dir) = try await makeTestApp()
        defer { try? FileManager.default.removeItem(at: dir) }

        let createRes = try await send(
            app,
            method: .POST,
            path: "/spaces",
            body: CreateSpaceRequest(name: "Disney Trip", summary: "June 9", brief: "Lightning Lanes", colorToken: "teal")
        )
        #expect(createRes.status == .created)
        let detail = try createRes.content.decode(SpaceDetailDTO.self)
        #expect(detail.space.name == "Disney Trip")
        #expect(detail.space.colorToken == "teal")
        let spaceID = detail.space.id

        let itemRes = try await send(
            app,
            method: .POST,
            path: "/spaces/\(spaceID.uuidString)/items",
            body: CreateSpaceItemRequest(kind: "checklist", title: "Book park tickets", body: nil, isDone: false)
        )
        #expect(itemRes.status == .created)
        let item = try itemRes.content.decode(SpaceItemDTO.self)
        #expect(item.title == "Book park tickets")

        let toggleRes = try await send(
            app,
            method: .PATCH,
            path: "/spaces/\(spaceID.uuidString)/items/\(item.id.uuidString)",
            body: UpdateSpaceItemRequest(title: nil, body: nil, isDone: true, sortOrder: nil)
        )
        #expect(toggleRes.status == .ok)
        let toggledItem = try toggleRes.content.decode(SpaceItemDTO.self)
        #expect(toggledItem.isDone == true)

        let session = await app.runeWeaver.conversations.createSession()
        let linkRes = try await send(
            app,
            method: .PATCH,
            path: "/sessions/\(session.id.uuidString)",
            body: UpdateSessionRequest(spaceId: spaceID)
        )
        #expect(linkRes.status == .noContent)

        let filteredRes = try await send(app, method: .GET, path: "/sessions?spaceId=\(spaceID.uuidString)")
        #expect(filteredRes.status == .ok)
        let filtered = try filteredRes.content.decode(SessionsResponse.self)
        #expect(filtered.sessions.count == 1)
        #expect(filtered.sessions.first?.spaceID == spaceID)

        let listRes = try await send(app, method: .GET, path: "/spaces")
        #expect(listRes.status == .ok)
        let list = try listRes.content.decode(SpacesListResponse.self)
        #expect(list.count == 1)
        #expect(list.spaces.first?.checklistDone == 1)
        #expect(list.spaces.first?.sessionCount == 1)

        let deleteRes = try await send(app, method: .DELETE, path: "/spaces/\(spaceID.uuidString)")
        #expect(deleteRes.status == .noContent)

        let sessionAfterDelete = await app.runeWeaver.conversations.session(id: session.id)
        #expect(sessionAfterDelete?.spaceID == nil)

        try await app.asyncShutdown()
    }

    @Test func `unknown space id returns 404`() async throws {
        let (app, dir) = try await makeTestApp()
        defer { try? FileManager.default.removeItem(at: dir) }
        let unknown = UUID()

        let getRes = try await send(app, method: .GET, path: "/spaces/\(unknown.uuidString)")
        #expect(getRes.status == .notFound)

        let patchRes = try await send(
            app,
            method: .PATCH,
            path: "/spaces/\(unknown.uuidString)",
            body: UpdateSpaceRequest(name: "Renamed", summary: nil, brief: nil, status: nil, colorToken: nil)
        )
        #expect(patchRes.status == .notFound)

        let deleteRes = try await send(app, method: .DELETE, path: "/spaces/\(unknown.uuidString)")
        #expect(deleteRes.status == .notFound)

        let itemRes = try await send(
            app,
            method: .POST,
            path: "/spaces/\(unknown.uuidString)/items",
            body: CreateSpaceItemRequest(kind: "note", title: "Orphan", body: nil, isDone: nil)
        )
        #expect(itemRes.status == .notFound)

        let listRes = try await send(app, method: .GET, path: "/spaces")
        let list = try listRes.content.decode(SpacesListResponse.self)
        #expect(list.count == 0)

        try await app.asyncShutdown()
    }

    @Test func `invalid space fields return 400 without partial write`() async throws {
        let (app, dir) = try await makeTestApp()
        defer { try? FileManager.default.removeItem(at: dir) }

        let badColorRes = try await send(
            app,
            method: .POST,
            path: "/spaces",
            body: CreateSpaceRequest(name: "Bad Color", summary: nil, brief: nil, colorToken: "chartreuse")
        )
        #expect(badColorRes.status == .badRequest)

        let emptyNameRes = try await send(
            app,
            method: .POST,
            path: "/spaces",
            body: CreateSpaceRequest(name: "   ", summary: nil, brief: nil, colorToken: nil)
        )
        #expect(emptyNameRes.status == .badRequest)

        let created = try await send(
            app,
            method: .POST,
            path: "/spaces",
            body: CreateSpaceRequest(name: "Disney Trip", summary: nil, brief: nil, colorToken: nil)
        )
        #expect(created.status == .created)
        let space = try created.content.decode(SpaceDetailDTO.self)

        let badItemKindRes = try await send(
            app,
            method: .POST,
            path: "/spaces/\(space.space.id.uuidString)/items",
            body: CreateSpaceItemRequest(kind: "ticket", title: "Magic Key", body: nil, isDone: nil)
        )
        #expect(badItemKindRes.status == .badRequest)

        // The refused writes must leave nothing behind: only the one valid Space exists.
        let listRes = try await send(app, method: .GET, path: "/spaces")
        let list = try listRes.content.decode(SpacesListResponse.self)
        #expect(list.count == 1)
        #expect(list.spaces.first?.name == "Disney Trip")

        let detailRes = try await send(app, method: .GET, path: "/spaces/\(space.space.id.uuidString)")
        let detail = try detailRes.content.decode(SpaceDetailDTO.self)
        #expect(detail.items.isEmpty)

        try await app.asyncShutdown()
    }

    @Test func `session patch unknown space fails closed`() async throws {
        let (app, dir) = try await makeTestApp()
        defer { try? FileManager.default.removeItem(at: dir) }
        let session = await app.runeWeaver.conversations.createSession()

        let patchRes = try await send(
            app,
            method: .PATCH,
            path: "/sessions/\(session.id.uuidString)",
            body: UpdateSessionRequest(spaceId: UUID())
        )
        #expect(patchRes.status == .notFound)

        let reloaded = await app.runeWeaver.conversations.session(id: session.id)
        #expect(reloaded?.spaceID == nil)

        try await app.asyncShutdown()
    }

    @Test func `combined title and unknown space patch fails closed without rename`() async throws {
        let (app, dir) = try await makeTestApp()
        defer { try? FileManager.default.removeItem(at: dir) }
        let session = await app.runeWeaver.conversations.createSession()

        let patchRes = try await send(
            app,
            method: .PATCH,
            path: "/sessions/\(session.id.uuidString)",
            body: UpdateSessionRequest(title: "X", spaceId: UUID())
        )
        #expect(patchRes.status == .notFound)

        let getRes = try await send(app, method: .GET, path: "/sessions/\(session.id.uuidString)")
        #expect(getRes.status == .ok)
        let reloaded = try getRes.content.decode(ConversationSession.self)
        #expect(reloaded.title == nil)

        try await app.asyncShutdown()
    }

    @Test func `combined title and unknown space goal patch fails closed without rename`() async throws {
        let (app, dir) = try await makeTestApp()
        defer { try? FileManager.default.removeItem(at: dir) }

        let createRes = try await send(
            app,
            method: .POST,
            path: "/goals",
            body: GoalCreateRequest(title: "Original Title", statement: "Ship the thing")
        )
        #expect(createRes.status == .ok)
        let created = try createRes.content.decode(GoalDetailResponse.self)
        let goalID = created.goal.id

        let patchRes = try await send(
            app,
            method: .PATCH,
            path: "/goals/\(goalID.uuidString)",
            body: GoalPatchRequest(title: "X", spaceId: UUID())
        )
        #expect(patchRes.status == .notFound)

        let getRes = try await send(app, method: .GET, path: "/goals/\(goalID.uuidString)")
        #expect(getRes.status == .ok)
        let reloaded = try getRes.content.decode(GoalDetailResponse.self)
        #expect(reloaded.goal.title == "Original Title")

        try await app.asyncShutdown()
    }

    @Test func `clearSpace detaches session`() async throws {
        let (app, dir) = try await makeTestApp()
        defer { try? FileManager.default.removeItem(at: dir) }

        let createRes = try await send(
            app,
            method: .POST,
            path: "/spaces",
            body: CreateSpaceRequest(name: "Detach Me", summary: nil, brief: nil, colorToken: nil)
        )
        #expect(createRes.status == .created)
        let detail = try createRes.content.decode(SpaceDetailDTO.self)
        let spaceID = detail.space.id

        let session = await app.runeWeaver.conversations.createSession()
        let linkRes = try await send(
            app,
            method: .PATCH,
            path: "/sessions/\(session.id.uuidString)",
            body: UpdateSessionRequest(spaceId: spaceID)
        )
        #expect(linkRes.status == .noContent)

        let clearRes = try await send(
            app,
            method: .PATCH,
            path: "/sessions/\(session.id.uuidString)",
            body: UpdateSessionRequest(spaceId: nil, clearSpace: true)
        )
        #expect(clearRes.status == .noContent)

        let reloaded = await app.runeWeaver.conversations.session(id: session.id)
        #expect(reloaded?.spaceID == nil)

        let filteredRes = try await send(app, method: .GET, path: "/sessions?spaceId=\(spaceID.uuidString)")
        let filtered = try filteredRes.content.decode(SessionsResponse.self)
        #expect(filtered.count == 0)

        try await app.asyncShutdown()
    }

    @Test func `space mutation reflects in subsequent list`() async throws {
        let (app, dir) = try await makeTestApp()
        defer { try? FileManager.default.removeItem(at: dir) }

        let createRes = try await send(
            app,
            method: .POST,
            path: "/spaces",
            body: CreateSpaceRequest(name: "Before Rename", summary: nil, brief: nil, colorToken: nil)
        )
        #expect(createRes.status == .created)
        let detail = try createRes.content.decode(SpaceDetailDTO.self)
        let spaceID = detail.space.id

        let patchRes = try await send(
            app,
            method: .PATCH,
            path: "/spaces/\(spaceID.uuidString)",
            body: UpdateSpaceRequest(name: "After Rename", summary: "June 9", brief: nil, status: nil, colorToken: "amber")
        )
        #expect(patchRes.status == .ok)

        let listRes = try await send(app, method: .GET, path: "/spaces")
        #expect(listRes.status == .ok)
        let list = try listRes.content.decode(SpacesListResponse.self)
        #expect(list.count == 1)
        let summary = try #require(list.spaces.first)
        #expect(summary.name == "After Rename")
        #expect(summary.summary == "June 9")
        #expect(summary.colorToken == "amber")

        try await app.asyncShutdown()
    }

    @Test func `space mutations broadcast spaces_changed to connected sockets`() async throws {
        let (app, dir) = try await makeTestApp()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socket = SpaceRouteRecordingSocket()
        _ = await app.runeWeaver.hub.add(id: UUID(), box: socket)

        let createRes = try await send(
            app,
            method: .POST,
            path: "/spaces",
            body: CreateSpaceRequest(name: "Broadcast Trip", summary: nil, brief: nil, colorToken: nil)
        )
        #expect(createRes.status == .created)
        let detail = try createRes.content.decode(SpaceDetailDTO.self)
        let spaceID = detail.space.id

        let patchRes = try await send(
            app,
            method: .PATCH,
            path: "/spaces/\(spaceID.uuidString)",
            body: UpdateSpaceRequest(name: nil, summary: "June 9", brief: nil, status: nil, colorToken: nil)
        )
        #expect(patchRes.status == .ok)

        let itemRes = try await send(
            app,
            method: .POST,
            path: "/spaces/\(spaceID.uuidString)/items",
            body: CreateSpaceItemRequest(kind: "checklist", title: "Book park tickets", body: nil, isDone: nil)
        )
        #expect(itemRes.status == .created)

        let deleteRes = try await send(app, method: .DELETE, path: "/spaces/\(spaceID.uuidString)")
        #expect(deleteRes.status == .noContent)

        let frames = await socket.sent
        let frameTypes = frames.compactMap { raw in
            (try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
                .flatMap { $0["type"] as? String }
        }
        // Create, PATCH, item add, and delete each wake dashboards; nothing else rides this channel.
        #expect(frameTypes == ["spaces_changed", "spaces_changed", "spaces_changed", "spaces_changed"])
        let raw = try #require(frames.first)
        let decoded = try JSONDecoder().decode(WSSpacesChangedFrame.self, from: Data(raw.utf8))
        #expect(decoded.type == "spaces_changed")
        #expect(decoded.spaceId == spaceID)

        try await app.asyncShutdown()
    }
}
