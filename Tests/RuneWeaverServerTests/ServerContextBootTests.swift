// Rune Weaver Server Tests — Boot media wiring, shared store identity, boot sweep, and the live approval handler wait bound.

import Foundation
import RuneWeaverCore
@testable import RuneWeaverServer
@testable import RuneWeaverTools
import Testing

/// Canned model metadata for the boot stub serving no turns.
private let mediaBootModelInfo = ModelInfo(name: "media-boot-stub", provider: "stub", contextLength: 2048)

/// Minimal resolve-only provider so one boot context builds without a model.
private struct MediaBootStubProvider: LLMProvider, Sendable {
    /// Canned model metadata.
    let modelInfo = mediaBootModelInfo

    /// Serves nothing; boot tests never run a turn.
    func chat(messages _: [Message], tools _: [any Tool]) -> AsyncStream<LLMResponse> {
        AsyncStream { $0.finish() }
    }

    /// Unused embeddings stub.
    func embeddings(text _: [String]) async throws -> [[Float]] {
        []
    }
}

/// Stub image generator so boot tests can assert the client reached the media tool.
private struct MediaBootStubImageGenerator: ImageGenerating {
    /// Returns the fixed one-pixel PNG without dialing a provider.
    func generateImage(prompt _: String, size _: String) async throws -> Data {
        mediaBootPNG()
    }
}

/// Fixed-size one-pixel PNG used to seed real image artifacts.
private func mediaBootPNG() -> Data {
    Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==") ?? Data()
}

/// Fails fast unless the home media directory the default store writes to can be created.
private func requireHomeMediaDirectory() throws {
    let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".runeweaver/media", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
}

/// Creates one isolated scratch root per test and removes it afterwards.
private func makeScratchRoot(_ label: String) throws -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("rw-\(label)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

/// Builds one fully wired context over a scratch root with a boot generator.
private func makeBootContext(
    root: URL,
    conversations: ConversationManager,
    dbPath: String
) async throws -> ServerContext {
    let memoryEngine = MemoryEngine(
        episodesDBPath: dbPath,
        vectorDBPath: root.appendingPathComponent("vectors", isDirectory: true).path
    )
    // Each boot roots its media store inside the scratch directory so parallel
    // boots never sweep artifacts another in-flight boot expects to survive.
    return try await ServerContext.make(
        conversations: conversations,
        memoryEngine: memoryEngine,
        permissionGate: PermissionGate(),
        llm: MediaBootStubProvider(),
        episodesDBPath: dbPath,
        pluginConfig: PluginConfig(autoRescan: false),
        // Boot requires SecretsManager-backed VAPID persistence; in-memory suffices here.
        secrets: SecretsManager(inMemory: true),
        workspaceStore: WorkspaceStore(
            rootURL: root.appendingPathComponent("workspace", isDirectory: true)
        ),
        imageGenerator: MediaBootStubImageGenerator(),
        mediaStore: MediaStore(rootURL: root.appendingPathComponent("media", isDirectory: true))
    )
}

@Suite("Boot Media Wiring")
struct ServerContextBootMediaTests {
    @Test
    func `make exposes the one shared store to chat, files, and both media tools`() async throws {
        try requireHomeMediaDirectory()
        let root = try makeScratchRoot("boot-media")
        defer { try? FileManager.default.removeItem(at: root) }
        let dbPath = root.appendingPathComponent("episodes.db").path
        let conversations = ConversationManager(episodesDBPath: dbPath)
        let context = try await makeBootContext(root: root, conversations: conversations, dbPath: dbPath)

        let store = context.mediaStore
        #expect(store === context.mediaStore)

        let present = try #require(await context.registeredTool(named: "media.present_image") as? MediaPresentImageTool)
        #expect(present.sharesMediaStore(store))
        let generate = try #require(await context.registeredTool(named: "media.generate_image") as? MediaGenerateImageTool)
        #expect(generate.sharesMediaStore(store))
        #expect(generate.hasImageGenerator)
        let filesRead = try #require(await context.registeredTool(named: "files.read") as? FilesReadTool)
        #expect(filesRead.sharesMediaStore(store))
    }

    @Test
    func `generate tool ships disabled even when a generator is wired`() async throws {
        try requireHomeMediaDirectory()
        let root = try makeScratchRoot("boot-media-disabled")
        defer { try? FileManager.default.removeItem(at: root) }
        let dbPath = root.appendingPathComponent("episodes.db").path
        let conversations = ConversationManager(episodesDBPath: dbPath)
        let context = try await makeBootContext(root: root, conversations: conversations, dbPath: dbPath)

        #expect(await context.toolBus.tool(named: "media.generate_image") != nil)
        #expect(await context.toolBus.isToolEnabled(named: "media.generate_image") == false)
        #expect(await context.toolBus.isToolEnabled(named: "media.present_image"))
    }

    @Test
    func `boot sweep purges orphan blobs and keeps a persisted attachment`() async throws {
        try requireHomeMediaDirectory()
        let root = try makeScratchRoot("boot-sweep")
        defer { try? FileManager.default.removeItem(at: root) }
        let dbPath = root.appendingPathComponent("episodes.db").path

        // Seed the scratch store the way a prior process left it before this boot.
        let seeded = MediaStore(rootURL: root.appendingPathComponent("media", isDirectory: true))
        let live = try await seeded.store(data: mediaBootPNG(), fileName: "kept.png", source: .chatAttachment)
        // Distinct text bytes so dedupe hands back a second artifact instead of the kept one.
        let orphan = try await seeded.store(
            data: Data("orphan text artifact".utf8),
            fileName: "dropped.txt",
            source: .chatAttachment
        )
        #expect(orphan.id != live.id)
        // A persisted message keeps only the first attachment referenced.
        let conversations = ConversationManager(episodesDBPath: dbPath)
        let session = await conversations.createSession()
        await conversations.append(
            Message(role: .user, content: "see image", media: [live]),
            to: session.id
        )
        #expect(await conversations.liveMediaIDs().contains(live.id))

        _ = try await makeBootContext(root: root, conversations: conversations, dbPath: dbPath)

        let after = MediaStore(rootURL: root.appendingPathComponent("media", isDirectory: true))
        #expect(await after.reference(id: live.id)?.id == live.id)
        #expect(await after.data(for: live.id) != nil)
        #expect(await after.reference(id: orphan.id) == nil)
    }
}

/// Registered name for the stub tool, kept off every real tool's namespace.
private let gatedStubToolName = "stub.gatedAction"

/// Requires-approval stub so a direct bus execution parks in the live approval handler.
private struct GatedStubTool: Tool, Sendable {
    let name = gatedStubToolName
    var description: String {
        "Stub capability that parks for approval."
    }

    let permissionLevel = PermissionLevel.requiresApproval
    let inputSchema = JSONSchema.emptyObject

    func execute(input: ToolInput, context _: ToolContext) async throws -> ToolOutput {
        .success("ran", callID: input.callID)
    }
}

/// Wires a gate, queue, and bus through the live approval handler with a short timeout.
private func makeGatedBus(decisionTimeoutSeconds: Double) async -> (bus: ToolBus, approvals: ApprovalQueue) {
    let gate = PermissionGate(ruleStore: InMemoryAccessRuleStore())
    let approvals = ApprovalQueue(permissionGate: gate)
    let bus = ToolBus(permissionGate: gate)
    let workspace = WorkspaceStore(
        rootURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-boot-approval-\(UUID().uuidString)")
    )
    await installLiveApprovalHandler(
        bus: bus,
        approvals: approvals,
        hub: WSHub(),
        workspaceStore: workspace,
        onApprovalRequested: nil,
        decisionTimeoutSeconds: decisionTimeoutSeconds
    )
    await bus.register(tool: GatedStubTool())
    return (bus, approvals)
}

/// Polls until the handler files its request, bounded so a wiring failure fails
/// the test instead of hanging it.
private func firstFiledRequest(in approvals: ApprovalQueue) async throws -> PermissionRequest {
    for _ in 0 ..< 500 {
        if let request = await approvals.list().first {
            return request
        }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    return try #require(await approvals.list().first)
}

@Suite("Live Approval Handler Wait Bound")
struct ServerContextBootLiveApprovalTests {
    @Test
    func `an unanswered approval denies at the timeout and keeps the inbox entry`() async throws {
        let (bus, approvals) = await makeGatedBus(decisionTimeoutSeconds: 0.2)
        let startedAt = Date()
        let execution = Task {
            await bus.execute(
                toolCall: ToolInput(toolName: gatedStubToolName, argumentsJSON: "{}"),
                context: ToolContext(conversationID: UUID())
            )
        }
        defer { execution.cancel() }

        let request = try await firstFiledRequest(in: approvals)
        let result = await execution.value
        let elapsed = Date().timeIntervalSince(startedAt)

        #expect(result.isError)
        #expect(result.content.contains("denied by the approval gate"))
        // The 0.2s timeout must drive the deny, not the 300s default; the ceiling
        // tolerates timer-delivery lag when parallel suites saturate the machine.
        #expect(elapsed < 10.0)
        // Deny-on-timeout stays fail-closed: the request stays filed for triage.
        let retained = try #require(await approvals.request(id: request.id))
        #expect(retained.toolName == gatedStubToolName)
    }

    @Test
    func `a decided request still resolves approved before the timeout`() async throws {
        let (bus, approvals) = await makeGatedBus(decisionTimeoutSeconds: 0.2)
        let execution = Task {
            await bus.execute(
                toolCall: ToolInput(toolName: gatedStubToolName, argumentsJSON: "{}"),
                context: ToolContext(conversationID: UUID())
            )
        }
        defer { execution.cancel() }

        let request = try await firstFiledRequest(in: approvals)
        #expect(await approvals.decide(id: request.id, approved: true, duration: .thisTime))

        let result = await execution.value
        #expect(!result.isError)
        #expect(result.content == "ran")
        let pending = await approvals.list()
        #expect(!pending.contains { $0.id == request.id })
    }
}
