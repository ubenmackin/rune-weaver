// Rune Weaver Core Tests — Presented-media stamping across message, response, and done frame.

import Foundation
import os
@testable import RuneWeaverCore
import Testing

/// Creates an isolated media root under a fresh temporary base directory.
private func makePresentedMediaRoot() throws -> (root: URL, base: URL) {
    let base = FileManager.default.temporaryDirectory
        .appendingPathComponent("runeweaver-presented-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    return (base.appendingPathComponent("media", isDirectory: true), base)
}

/// Read-only fixture that presents one stored media id per call, mirroring the real media tools.
private struct PresentingMediaTool: Tool, Sendable {
    /// Registered tool name.
    let name: String
    /// Stored artifact id returned as this tool's presented media.
    let mediaID: UUID
    /// Human-readable description.
    var description: String {
        "Fixture stub that presents stored media for \(name)."
    }

    /// Empty-object schema.
    let inputSchema = JSONSchema(rawValue: #"{"type":"object"}"#)
    /// Always allowed at the gate level.
    let permissionLevel = PermissionLevel.readOnly

    /// Returns a success output carrying the fixed presented id.
    func execute(input: ToolInput, context _: ToolContext) async throws -> ToolOutput {
        .success("presented", callID: input.callID, mediaIDs: [mediaID])
    }
}

/// Scripted provider replaying canned response rounds in call order.
private final class PresentedScriptedLLM: LLMProvider, Sendable {
    let modelInfo = ModelInfo(name: "fixture", provider: "test", contextLength: 8192)

    private struct State: Sendable {
        var rounds: [[LLMResponse]]
        var index: Int
    }

    /// Guards script state below.
    private let state: OSAllocatedUnfairLock<State>

    /// Creates a scripted provider.
    /// - Parameter rounds: Canned response chunks per LLM round.
    init(rounds: [[LLMResponse]]) {
        self.state = OSAllocatedUnfairLock(initialState: State(rounds: rounds, index: 0))
    }

    /// Replays the next round as a streamed sequence.
    func chat(messages _: [Message], tools _: [any Tool]) -> AsyncStream<LLMResponse> {
        let chunks: [LLMResponse] = state.withLock { s in
            guard s.index < s.rounds.count else { return [] }
            let round = s.rounds[s.index]
            s.index += 1
            return round
        }
        return AsyncStream { continuation in
            for chunk in chunks {
                continuation.yield(chunk)
            }
            continuation.finish()
        }
    }

    /// Unused embeddings stub.
    /// - Parameter text: Ignored texts.
    /// - Returns: No vectors.
    func embeddings(text _: [String]) async throws -> [[Float]] {
        []
    }
}

@Suite("Orchestrator Presented Media")
struct OrchestratorPresentedMediaTests {
    /// Stores distinct bytes so each ref has a distinct SHA-256 id.
    private func storeRef(_ store: MediaStore, body: String) async throws -> MediaReference {
        try await store.store(data: Data(body.utf8), fileName: "\(body).txt", source: .presentedImage)
    }

    @Test
    func `Presented media stamps the message, response, and done frame once`() async throws {
        let (root, base) = try makePresentedMediaRoot()
        defer { try? FileManager.default.removeItem(at: base) }
        let store = MediaStore(rootURL: root)
        let ref = try await storeRef(store, body: "presented-flow")
        let bus = ToolBus()
        await bus.register(tool: PresentingMediaTool(name: "fixture.present", mediaID: ref.id))
        let round1 = [LLMResponse(
            delta: "",
            toolCalls: [ToolInput(toolName: "fixture.present", argumentsJSON: "{}", callID: "call_present")]
        )]
        let round2 = [LLMResponse(delta: "Here it is.", isFinished: true)]
        let conversations = ConversationManager()
        let orchestrator = Orchestrator(
            conversations: conversations,
            toolBus: bus,
            llm: PresentedScriptedLLM(rounds: [round1, round2]),
            mediaStore: store
        )
        let sessionID = UUID()

        let response = try await orchestrator.process(input: UserInput(text: "show me", sessionID: sessionID))

        #expect(response.media == [ref])
        let session = try #require(await conversations.session(id: sessionID))
        let persisted = try #require(session.messages.last { $0.role == .assistant })
        #expect(persisted.media == [ref])
        let done = WSStreamDone(from: response)
        #expect(done.media == [ref])
    }

    @Test
    func `Duplicate present of one id stamps exactly once in order`() async throws {
        let (root, base) = try makePresentedMediaRoot()
        defer { try? FileManager.default.removeItem(at: base) }
        let store = MediaStore(rootURL: root)
        let ref = try await storeRef(store, body: "duplicate-present")
        let bus = ToolBus()
        await bus.register(tool: PresentingMediaTool(name: "fixture.present", mediaID: ref.id))
        // Two present calls of the same stored id in the same round must collapse to one ref.
        let round1 = [LLMResponse(
            delta: "",
            toolCalls: [
                ToolInput(toolName: "fixture.present", argumentsJSON: "{}", callID: "call_a"),
                ToolInput(toolName: "fixture.present", argumentsJSON: "{}", callID: "call_b")
            ]
        )]
        let round2 = [LLMResponse(delta: "Twice.", isFinished: true)]
        let conversations = ConversationManager()
        let orchestrator = Orchestrator(
            conversations: conversations,
            toolBus: bus,
            llm: PresentedScriptedLLM(rounds: [round1, round2]),
            mediaStore: store
        )
        let sessionID = UUID()

        let response = try await orchestrator.process(input: UserInput(text: "show twice", sessionID: sessionID))

        #expect(response.media == [ref])
        let session = try #require(await conversations.session(id: sessionID))
        let persisted = try #require(session.messages.last { $0.role == .assistant })
        #expect(persisted.media == [ref])
        let done = WSStreamDone(from: response)
        #expect(done.media == [ref])
    }

    @Test
    func `Done frame media survives an encode decode round trip`() throws {
        let ref = MediaReference(
            id: UUID(),
            kind: .image,
            fileName: "photo.png",
            mimeType: "image/png",
            byteCount: 42,
            source: .presentedImage
        )
        let frame = WSStreamDone(text: "done", sessionID: UUID(), media: [ref])

        let data = try JSONEncoder().encode(frame)
        let decoded = try JSONDecoder().decode(WSStreamDone.self, from: data)

        #expect(decoded.media == [ref])
    }

    @Test
    func `Empty text with media still persists an assistant note carrying the refs`() async throws {
        let (root, base) = try makePresentedMediaRoot()
        defer { try? FileManager.default.removeItem(at: base) }
        let store = MediaStore(rootURL: root)
        let ref = try await storeRef(store, body: "empty-text-media")
        let conversations = ConversationManager()
        let orchestrator = Orchestrator(
            conversations: conversations,
            toolBus: ToolBus(),
            llm: PresentedScriptedLLM(rounds: []),
            mediaStore: store
        )
        let sessionID = UUID()
        await conversations.ensureSession(id: sessionID)

        var pending: [(content: String, role: Message.Role)] = []
        let note = await orchestrator.storeFinalAssistantText(
            "",
            media: [ref],
            sessionID: sessionID,
            pendingEpisodic: &pending
        )

        #expect(note?.media == [ref])
        let session = try #require(await conversations.session(id: sessionID))
        let persisted = try #require(session.messages.last { $0.role == .assistant })
        #expect(persisted.media == [ref])
        #expect(persisted.content == "")
    }

    @Test
    func `Plain text turn stamps no media anywhere`() async throws {
        let conversations = ConversationManager()
        let orchestrator = Orchestrator(
            conversations: conversations,
            toolBus: ToolBus(),
            llm: PresentedScriptedLLM(rounds: [[LLMResponse(delta: "Just words.", isFinished: true)]])
        )
        let sessionID = UUID()

        let response = try await orchestrator.process(input: UserInput(text: "hello", sessionID: sessionID))

        #expect(response.media == nil)
        let session = try #require(await conversations.session(id: sessionID))
        let persisted = try #require(session.messages.last { $0.role == .assistant })
        #expect(persisted.media == nil)
        let done = WSStreamDone(from: response)
        #expect(done.media == nil)
    }
}
