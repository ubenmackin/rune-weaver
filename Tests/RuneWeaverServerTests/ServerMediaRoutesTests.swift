// Rune Weaver Server Tests — Media upload, serving, attachment resolution, and chat media wiring.

import Foundation
import NIOWebSocket
@testable import RuneWeaverCore
@testable import RuneWeaverServer
import Testing
import Vapor

/// Minimal one-pixel PNG used as valid image bytes across the media route tests.
private func minimalPNGData() -> Data {
    Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==") ?? Data()
}

/// Stub provider answering immediately so REST chat turns settle without a model.
private struct MediaChatStubProvider: LLMProvider, Sendable {
    /// Canned model metadata.
    let modelInfo = ModelInfo(name: "media-stub", provider: "stub", contextLength: 2048)

    /// Serves one canned answer.
    func chat(messages _: [Message], tools _: [any Tool]) -> AsyncStream<LLMResponse> {
        AsyncStream { continuation in
            continuation.yield(LLMResponse(delta: "got it"))
            continuation.yield(LLMResponse(delta: "", isFinished: true, totalTokens: 3))
            continuation.finish()
        }
    }

    /// Unused embeddings stub.
    func embeddings(text _: [String]) async throws -> [[Float]] {
        []
    }
}

/// Recording socket capturing frames for WebSocket chat media tests.
private actor MediaRecordingSocket: WSConnectionSocket {
    /// Frames delivered to this connection.
    private(set) var sent: [String] = []

    /// Records one frame.
    func send(_ text: String) async throws {
        sent.append(text)
    }

    /// Ignored; these tests never close the connection.
    func close(code _: WebSocketErrorCode) async throws {}
}

/// Builds an isolated media test app with a scratch artifact root and shared context.
private func makeMediaTestApp(
    root: URL,
    mediaStore: MediaStore? = nil
) async throws -> (app: Application, context: ServerContext) {
    let dbPath = root.appendingPathComponent("episodes.db").path
    let conversations = ConversationManager()
    let gate = PermissionGate()
    let approvals = ApprovalQueue(permissionGate: gate)
    let memory = MemoryEngine(
        episodesDBPath: dbPath,
        vectorDBPath: root.appendingPathComponent("vectors").path,
        profilePath: root.appendingPathComponent("profile.json").path
    )
    let bus = ToolBus(permissionGate: gate)
    let orchestrator = Orchestrator(
        conversations: conversations,
        toolBus: bus,
        llm: MediaChatStubProvider(),
        memoryEngine: memory
    )
    let context = ServerContext(
        conversations: conversations,
        toolBus: bus,
        orchestrator: orchestrator,
        memoryEngine: memory,
        permissionGate: gate,
        approvals: approvals,
        pluginStore: ToolRegistryStore(dbPath: dbPath),
        toolStates: ToolStateStore(dbPath: dbPath),
        mediaStore: mediaStore ?? MediaStore(rootURL: root.appendingPathComponent("media", isDirectory: true))
    )
    let app = try await Application.make(.testing)
    try configureRuneWeaver(app, context: context)
    return (app, context)
}

/// Issues one request through the registered surface with a loopback Host header.
private func mediaSendRequest(
    _ app: Application,
    method: HTTPMethod,
    path: String,
    headers: HTTPHeaders = HTTPHeaders(),
    body: Data? = nil
) async throws -> Response {
    var reqHeaders = headers
    reqHeaders.replaceOrAdd(name: .host, value: "127.0.0.1:\(app.runeWeaver.config.port)")
    let buffer = body.map { ByteBuffer(data: $0) }
    let request = Request(
        application: app,
        method: method,
        url: URI(path: path),
        headers: reqHeaders,
        collectedBody: buffer,
        on: app.eventLoopGroup.next()
    )
    return try await app.responder.respond(to: request).get()
}

/// POSTs one media upload payload and returns the response.
private func postUpload(
    _ app: Application,
    fileName: String,
    dataBase64: String
) async throws -> Response {
    var headers = HTTPHeaders()
    headers.replaceOrAdd(name: .contentType, value: "application/json")
    let body = try JSONEncoder().encode(MediaUploadRequest(fileName: fileName, dataBase64: dataBase64))
    return try await mediaSendRequest(app, method: .POST, path: "/media/uploads", headers: headers, body: body)
}

/// Polls until a condition holds or the budget expires.
private func mediaWaitUntil(_ condition: @Sendable @escaping () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline {
        if await condition() {
            return true
        }
        try? await Task.sleep(nanoseconds: 25_000_000)
    }
    return await condition()
}

@Suite("Server Media Routes")
struct ServerMediaRoutesTests {
    @Test
    func `upload then serve round-trips PNG bytes with all four headers`() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("runeweaver-media-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (app, _) = try await makeMediaTestApp(root: root)
        defer { Task { try? await app.asyncShutdown() } }

        let png = minimalPNGData()
        let uploadRes = try await postUpload(app, fileName: "pixel.png", dataBase64: png.base64EncodedString())
        #expect(uploadRes.status == .ok)
        let uploaded = try JSONDecoder().decode(MediaUploadResponse.self, from: uploadRes.body.data ?? Data())
        #expect(uploaded.kind == MediaKind.image.rawValue)
        #expect(uploaded.fileName == "pixel.png")
        #expect(uploaded.mimeType == "image/png")
        #expect(uploaded.byteCount == png.count)

        let serveRes = try await mediaSendRequest(app, method: .GET, path: "/media/\(uploaded.mediaID.uuidString)")
        #expect(serveRes.status == .ok)
        #expect(serveRes.body.data == png)
        #expect(serveRes.headers.first(name: .contentType) == "image/png")
        #expect(serveRes.headers.first(name: "X-Content-Type-Options") == "nosniff")
        #expect(serveRes.headers.first(name: "Content-Security-Policy") == "sandbox")
        #expect(serveRes.headers.first(name: "Cache-Control") == "private, max-age=31536000, immutable")
    }

    @Test
    func `upload rejects garbage base64 and unsupported bytes`() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("runeweaver-media-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (app, _) = try await makeMediaTestApp(root: root)
        defer { Task { try? await app.asyncShutdown() } }

        let badBase64Res = try await postUpload(app, fileName: "pixel.png", dataBase64: "not base64!!")
        #expect(badBase64Res.status == .badRequest)
        let badBase64Body = String(data: badBase64Res.body.data ?? Data(), encoding: .utf8) ?? ""
        #expect(badBase64Body.contains("dataBase64 is not valid base64"))

        let garbageBytes = Data("this is not an image".utf8).base64EncodedString()
        let unsupportedRes = try await postUpload(app, fileName: "pixel.png", dataBase64: garbageBytes)
        #expect(unsupportedRes.status == .badRequest)
        let unsupportedBody = String(data: unsupportedRes.body.data ?? Data(), encoding: .utf8) ?? ""
        #expect(unsupportedBody.contains("image bytes could not be decoded as an image"))
    }

    @Test
    func `upload rejects oversize payload with the cap reason`() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("runeweaver-media-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (app, _) = try await makeMediaTestApp(root: root)
        defer { Task { try? await app.asyncShutdown() } }

        // One char past the base64 ceiling of the largest supported kind (25 MiB PDF). The
        // payload stays in the valid base64 alphabet, so a 413 with the cap reason proves the
        // guard ran before any decode: a decode-first path would answer 400 "not valid base64".
        let overCap = ((MediaLimits.maxPDFBytes + 2) / 3) * 4 + 1
        let oversizeRes = try await postUpload(
            app,
            fileName: "pixel.png",
            dataBase64: String(repeating: "A", count: overCap)
        )
        #expect(oversizeRes.status == .payloadTooLarge)
        let body = String(data: oversizeRes.body.data ?? Data(), encoding: .utf8) ?? ""
        #expect(body.contains("attachment exceeds the 25 MiB upload cap"))
    }

    @Test
    func `upload bursts past the fixed window rate are rejected with 429`() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("runeweaver-media-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (app, _) = try await makeMediaTestApp(root: root)
        defer { Task { try? await app.asyncShutdown() } }

        let pngBase64 = minimalPNGData().base64EncodedString()
        for _ in 0 ..< MediaUploadRateLimiter.maxRequestsPerWindow {
            let admitted = try await postUpload(app, fileName: "pixel.png", dataBase64: pngBase64)
            #expect(admitted.status == .ok)
        }
        let throttled = try await postUpload(app, fileName: "pixel.png", dataBase64: pngBase64)
        #expect(throttled.status == .tooManyRequests)
        #expect(throttled.headers.first(name: "Retry-After") != nil)
        let body = String(data: throttled.body.data ?? Data(), encoding: .utf8) ?? ""
        #expect(body.contains("too many media uploads"))
    }

    @Test
    func `serve rejects malformed id and unknown id`() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("runeweaver-media-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (app, _) = try await makeMediaTestApp(root: root)
        defer { Task { try? await app.asyncShutdown() } }

        let traversalRes = try await mediaSendRequest(app, method: .GET, path: "/media/..%2F..%2Findex.json")
        #expect(traversalRes.status == .badRequest)
        let traversalBody = String(data: traversalRes.body.data ?? Data(), encoding: .utf8) ?? ""
        #expect(traversalBody.contains("id must be a UUID"))

        let unknownID = UUID()
        let unknownRes = try await mediaSendRequest(app, method: .GET, path: "/media/\(unknownID.uuidString)")
        #expect(unknownRes.status == .notFound)
        let unknownBody = String(data: unknownRes.body.data ?? Data(), encoding: .utf8) ?? ""
        #expect(unknownBody.contains("Unknown media \(unknownID.uuidString)"))
    }

    @Test
    func `REST chat with mediaIDs persists the user message refs`() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("runeweaver-media-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (app, context) = try await makeMediaTestApp(root: root)
        defer { Task { try? await app.asyncShutdown() } }

        let uploadRes = try await postUpload(
            app,
            fileName: "pixel.png",
            dataBase64: minimalPNGData().base64EncodedString()
        )
        let uploaded = try JSONDecoder().decode(MediaUploadResponse.self, from: uploadRes.body.data ?? Data())

        var headers = HTTPHeaders()
        headers.replaceOrAdd(name: .contentType, value: "application/json")
        let sessionID = UUID()
        let chatRequest = ChatRequest(text: "", sessionID: sessionID, source: "api", mediaIDs: [uploaded.mediaID])
        let chatBody = try JSONEncoder().encode(chatRequest)
        let chatRes = try await mediaSendRequest(
            app,
            method: .POST,
            path: "/chat",
            headers: headers,
            body: chatBody
        )
        #expect(chatRes.status == .ok)

        let history = await context.conversations.history(for: sessionID)
        let userMessage = try #require(history.first { $0.role == .user })
        #expect(userMessage.media?.map(\.id) == [uploaded.mediaID])
        #expect(userMessage.content == "")
    }

    @Test
    func `REST chat with unknown mediaID rejects before any provider call`() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("runeweaver-media-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (app, context) = try await makeMediaTestApp(root: root)
        defer { Task { try? await app.asyncShutdown() } }

        var headers = HTTPHeaders()
        headers.replaceOrAdd(name: .contentType, value: "application/json")
        let sessionID = UUID()
        let unknownID = UUID()
        let chatRequest = ChatRequest(text: "hi", sessionID: sessionID, source: "api", mediaIDs: [unknownID])
        let chatBody = try JSONEncoder().encode(chatRequest)
        let chatRes = try await mediaSendRequest(
            app,
            method: .POST,
            path: "/chat",
            headers: headers,
            body: chatBody
        )
        #expect(chatRes.status == .badRequest)
        let chatBodyText = String(data: chatRes.body.data ?? Data(), encoding: .utf8) ?? ""
        #expect(chatBodyText.contains("Unknown attachment mediaID \(unknownID.uuidString)"))
        #expect(await context.conversations.history(for: sessionID).isEmpty)
        #expect(await context.runs.list(limit: 10, sessionID: sessionID).isEmpty)
    }

    @Test
    func `REST chat over the total attachment cap rejects and at the cap proceeds`() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("runeweaver-media-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (app, context) = try await makeMediaTestApp(root: root)
        defer { Task { try? await app.asyncShutdown() } }

        var mediaIDs: [UUID] = []
        for (index, sizeInMiB) in [11, 11, 10, 10].enumerated() {
            var data = Data("%PDF-1.7\n\(index)-\(UUID().uuidString)\n".utf8)
            data.append(Data(repeating: UInt8(ascii: "a"), count: sizeInMiB * 1024 * 1024 - data.count))
            let reference = try await context.mediaStore.store(
                data: data,
                fileName: "doc\(index).pdf",
                source: .chatAttachment
            )
            mediaIDs.append(reference.id)
        }

        var headers = HTTPHeaders()
        headers.replaceOrAdd(name: .contentType, value: "application/json")
        let overSessionID = UUID()
        let overRequest = ChatRequest(text: "hi", sessionID: overSessionID, source: "api", mediaIDs: mediaIDs)
        let overBody = try JSONEncoder().encode(overRequest)
        let overRes = try await mediaSendRequest(
            app,
            method: .POST,
            path: "/chat",
            headers: headers,
            body: overBody
        )
        #expect(overRes.status == .badRequest)
        let overBodyText = String(data: overRes.body.data ?? Data(), encoding: .utf8) ?? ""
        #expect(overBodyText.contains("Attachments exceed the 32 MiB total limit."))
        #expect(await context.conversations.history(for: overSessionID).isEmpty)
        #expect(await context.runs.list(limit: 10, sessionID: overSessionID).isEmpty)

        let atSessionID = UUID()
        let atRequest = ChatRequest(
            text: "hi",
            sessionID: atSessionID,
            source: "api",
            mediaIDs: Array(mediaIDs.prefix(3))
        )
        let atBody = try JSONEncoder().encode(atRequest)
        let atRes = try await mediaSendRequest(
            app,
            method: .POST,
            path: "/chat",
            headers: headers,
            body: atBody
        )
        #expect(atRes.status == .ok)
        let history = await context.conversations.history(for: atSessionID)
        let userMessage = try #require(history.first { $0.role == .user })
        #expect(userMessage.media?.map(\.id) == Array(mediaIDs.prefix(3)))
    }

    @Test
    func `WebSocket chat with mediaIDs persists refs and steering rejects attachments`() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("runeweaver-media-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (app, context) = try await makeMediaTestApp(root: root)
        defer { Task { try? await app.asyncShutdown() } }

        let uploadRes = try await postUpload(
            app,
            fileName: "pixel.png",
            dataBase64: minimalPNGData().base64EncodedString()
        )
        let uploaded = try JSONDecoder().decode(MediaUploadResponse.self, from: uploadRes.body.data ?? Data())

        let connectionID = UUID()
        let socket = MediaRecordingSocket()
        _ = await context.hub.add(id: connectionID, box: socket)
        let sessionID = UUID()
        await handleWebSocketChat(
            WSChatMessage(text: "see attachment", sessionID: sessionID, mediaIDs: [uploaded.mediaID]),
            connectionID: connectionID,
            context: context
        )
        let settled = await mediaWaitUntil {
            await context.runs.list(limit: 10, sessionID: sessionID).first?.status == "ok"
        }
        #expect(settled)
        let history = await context.conversations.history(for: sessionID)
        let userMessage = try #require(history.first { $0.role == .user })
        #expect(userMessage.media?.map(\.id) == [uploaded.mediaID])

        let steerConnection = UUID()
        let steerSocket = MediaRecordingSocket()
        _ = await context.hub.add(id: steerConnection, box: steerSocket)
        let steerSession = UUID()
        await handleWebSocketChat(
            WSChatMessage(text: "steer with media", sessionID: steerSession, steer: true, mediaIDs: [uploaded.mediaID]),
            connectionID: steerConnection,
            context: context
        )
        let frames = await steerSocket.sent
        #expect(frames.count == 1)
        let raw = try #require(frames.first)
        let errorFrame = try JSONDecoder().decode(WSErrorFrame.self, from: Data(raw.utf8))
        #expect(errorFrame.message == "Attachments cannot be sent as steering. Send them as a new message.")
        #expect(await context.steeringQueue.pendingCount(for: steerSession) == 0)
        #expect(await context.activeTurns.isActive(sessionID: steerSession) == false)
    }

    @Test
    func `ServerContext exposes injected mediaStore and defaults to a non-nil store`() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("runeweaver-media-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let injected = MediaStore(rootURL: root.appendingPathComponent("media", isDirectory: true))
        let (app, context) = try await makeMediaTestApp(root: root, mediaStore: injected)
        defer { Task { try? await app.asyncShutdown() } }
        #expect(context.mediaStore === injected)

        let gate = PermissionGate(ruleStore: InMemoryAccessRuleStore())
        let bus = ToolBus(permissionGate: gate)
        let conversations = ConversationManager()
        let memory = MemoryEngine(config: MemoryConfig())
        let approvals = ApprovalQueue(permissionGate: gate)
        let orchestrator = Orchestrator(
            conversations: conversations,
            toolBus: bus,
            llm: MediaChatStubProvider(),
            memoryEngine: memory
        )
        let defaultContext = ServerContext(
            conversations: conversations,
            toolBus: bus,
            orchestrator: orchestrator,
            memoryEngine: memory,
            permissionGate: gate,
            approvals: approvals
        )
        #expect(await defaultContext.mediaStore.rootURL == MediaStore.defaultRootURL())
        #expect(await ServerContext.fallbackUnconfigured.mediaStore.rootURL == MediaStore.defaultRootURL())
    }
}
