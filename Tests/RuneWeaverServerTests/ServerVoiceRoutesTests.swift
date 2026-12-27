// Rune Weaver Server Tests — Voice REST endpoints and WS streaming coordinator tests.

import Foundation
import RuneWeaverCore
@testable import RuneWeaverServer
@testable import RuneWeaverVoice
import Testing
import Vapor

private actor FakeSTT: STTBackend {
    nonisolated let providerID = "apple"
    func isAvailable() async -> Bool { true }
    func transcribe(wavURL _: URL, model _: String, language _: String) async throws -> String {
        "hello from voice test"
    }
}

private actor FakeTTS: TTSBackend {
    nonisolated let providerID = "system"
    func isAvailable() async -> Bool { true }
    func listVoices() async -> [VoiceDescriptor] {
        [VoiceDescriptor(id: "Samantha", name: "Samantha (en-US)", language: "en-US", provider: "system", quality: "enhanced")]
    }

    func synthesize(text _: String, voice _: String, speed _: Double) async throws -> Data {
        makeTestWAV()
    }
}

private actor FailingSTT: STTBackend {
    nonisolated let providerID = "apple"
    func isAvailable() async -> Bool { true }
    func transcribe(wavURL _: URL, model _: String, language _: String) async throws -> String {
        throw VoiceEngineError.transcriptionFailed("backend failed at /private/tmp/SECRETSTDERR/staged.wav")
    }
}

private actor FailingTTS: TTSBackend {
    nonisolated let providerID = "system"
    func isAvailable() async -> Bool { true }
    func listVoices() async -> [VoiceDescriptor] { [] }

    func synthesize(text _: String, voice _: String, speed _: Double) async throws -> Data {
        throw VoiceEngineError.synthesisFailed("say failed at /private/tmp/SECRETSTDERR/output.wav")
    }
}

private struct EchoLLM: LLMProvider {
    let modelInfo = ModelInfo(name: "echo", provider: "test", contextLength: 2048)
    func chat(messages _: [Message], tools _: [any Tool]) -> AsyncStream<LLMResponse> {
        AsyncStream { continuation in
            continuation.yield(LLMResponse(delta: "Hello from streaming voice. "))
            continuation.yield(LLMResponse(delta: "", isFinished: true, totalTokens: 5))
            continuation.finish()
        }
    }

    func embeddings(text _: [String]) async throws -> [[Float]] { [] }
}

private func makeTestWAV() -> Data {
    var data = Data()
    func ascii(_ string: String) { data.append(Data(string.utf8)) }
    func u32(_ value: UInt32) {
        var little = value.littleEndian
        data.append(Data(bytes: &little, count: 4))
    }
    func u16(_ value: UInt16) {
        var little = value.littleEndian
        data.append(Data(bytes: &little, count: 2))
    }
    let bytes = UInt32(3200)
    ascii("RIFF"); u32(36 + bytes); ascii("WAVE")
    ascii("fmt "); u32(16); u16(1); u16(1); u32(16000); u32(32000); u16(2); u16(16)
    ascii("data"); u32(bytes); data.append(Data(count: Int(bytes)))
    return data
}

private func makeTestVoiceService() -> VoiceService {
    let provisioner = VoiceRuntimeProvisioner(
        provisionHook: { _, _ in },
        probeHook: { (false, false) }
    )
    return VoiceService(
        config: VoiceConfig(sttProvider: "apple", ttsProvider: "system", autoBootstrap: false),
        provisioner: provisioner,
        appleSTT: FakeSTT(),
        systemTTS: FakeTTS(),
        permissionStatusProvider: { "granted" }
    )
}

private func makeVoiceTestApp(voiceService: VoiceService? = nil) async throws -> Application {
    let gate = PermissionGate(ruleStore: InMemoryAccessRuleStore())
    let bus = ToolBus(permissionGate: gate)
    let conv = ConversationManager()
    let mem = MemoryEngine(config: MemoryConfig())
    let approvals = ApprovalQueue(permissionGate: gate)
    let orch = Orchestrator(conversations: conv, toolBus: bus, llm: EchoLLM(), memoryEngine: mem)
    let context = ServerContext(
        conversations: conv,
        toolBus: bus,
        orchestrator: orch,
        memoryEngine: mem,
        permissionGate: gate,
        approvals: approvals,
        servingLLM: EchoLLM()
    )
    context.voiceService = voiceService ?? makeTestVoiceService()
    let app = try await Application.make(.testing)
    try configureRuneWeaver(app, context: context)
    return app
}

private func sendRequest(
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

@Suite("Server Voice Routes")
struct ServerVoiceRoutesTests {
    @Test
    func `GET status and POST provision return expected snapshots`() async throws {
        let app = try await makeVoiceTestApp()
        defer { Task { try? await app.asyncShutdown() } }

        let statusRes = try await sendRequest(app, method: .GET, path: "/voice/status")
        #expect(statusRes.status == .ok)
        let statusData = statusRes.body.data ?? Data()
        let status = try JSONDecoder().decode(VoiceStatusSnapshot.self, from: statusData)
        #expect(status.activeSTTProvider == "apple")
        #expect(status.activeTTSProvider == "system")
        #expect(!status.availableVoices.isEmpty)

        var headers = HTTPHeaders()
        headers.replaceOrAdd(name: .contentType, value: "application/json")
        let provBody = try JSONEncoder().encode(VoiceProvisionRequest(target: "all"))
        let provRes = try await sendRequest(app, method: .POST, path: "/voice/provision", headers: headers, body: provBody)
        #expect(provRes.status == .accepted)
    }

    @Test
    func `POST transcribe handles valid WAV empty and invalid payloads`() async throws {
        let app = try await makeVoiceTestApp()
        defer { Task { try? await app.asyncShutdown() } }

        var wavHeaders = HTTPHeaders()
        wavHeaders.replaceOrAdd(name: .contentType, value: "audio/wav")
        let okRes = try await sendRequest(app, method: .POST, path: "/voice/transcribe", headers: wavHeaders, body: makeTestWAV())
        #expect(okRes.status == .ok)
        let decoded = try JSONDecoder().decode(STTResult.self, from: okRes.body.data ?? Data())
        #expect(decoded.text == "hello from voice test")
        #expect(decoded.provider == "apple")

        let emptyRes = try await sendRequest(app, method: .POST, path: "/voice/transcribe", headers: wavHeaders, body: Data())
        #expect(emptyRes.status == .badRequest)

        var badHeaders = HTTPHeaders()
        badHeaders.replaceOrAdd(name: .contentType, value: "text/plain")
        let badRes = try await sendRequest(app, method: .POST, path: "/voice/transcribe", headers: badHeaders, body: Data("not audio".utf8))
        #expect(badRes.status == .badRequest)
    }

    @Test
    func `POST synthesize returns WAV bytes with provider headers`() async throws {
        let app = try await makeVoiceTestApp()
        defer { Task { try? await app.asyncShutdown() } }

        var headers = HTTPHeaders()
        headers.replaceOrAdd(name: .contentType, value: "application/json")
        let body = try JSONEncoder().encode(VoiceSynthesizeRequest(text: "Hello **world**!"))
        let res = try await sendRequest(app, method: .POST, path: "/voice/synthesize", headers: headers, body: body)
        #expect(res.status == .ok)
        #expect(res.headers.first(name: .contentType) == "audio/wav")
        #expect(res.headers.first(name: "X-Voice-Provider") == "system")
        #expect((res.body.data?.count ?? 0) > 44)

        let emptyBody = try JSONEncoder().encode(VoiceSynthesizeRequest(text: "   "))
        let emptyRes = try await sendRequest(app, method: .POST, path: "/voice/synthesize", headers: headers, body: emptyBody)
        #expect(emptyRes.status == .badRequest)
    }

    @Test
    func `POST transcribe rejects invalid language overrides`() async throws {
        let app = try await makeVoiceTestApp()
        defer { Task { try? await app.asyncShutdown() } }

        var wavHeaders = HTTPHeaders()
        wavHeaders.replaceOrAdd(name: .contentType, value: "audio/wav")
        for language in ["-x", String(repeating: "a", count: 17), "en%2FUS"] {
            let res = try await sendRequest(
                app,
                method: .POST,
                path: "/voice/transcribe?language=\(language)",
                headers: wavHeaders,
                body: makeTestWAV()
            )
            #expect(res.status == .badRequest)
        }
        let validRes = try await sendRequest(
            app,
            method: .POST,
            path: "/voice/transcribe?language=en-US",
            headers: wavHeaders,
            body: makeTestWAV()
        )
        #expect(validRes.status == .ok)
    }

    @Test
    func `POST synthesize rejects invalid voice overrides`() async throws {
        let app = try await makeVoiceTestApp()
        defer { Task { try? await app.asyncShutdown() } }

        var headers = HTTPHeaders()
        headers.replaceOrAdd(name: .contentType, value: "application/json")
        for voice in [String(repeating: "v", count: 129), "-rf"] {
            let body = try JSONEncoder().encode(VoiceSynthesizeRequest(text: "Hello", voice: voice))
            let res = try await sendRequest(app, method: .POST, path: "/voice/synthesize", headers: headers, body: body)
            #expect(res.status == .badRequest)
        }
    }

    @Test
    func `Backend failure reasons never leak path or stderr detail`() async throws {
        let provisioner = VoiceRuntimeProvisioner(
            provisionHook: { _, _ in },
            probeHook: { (false, false) }
        )
        let failingService = VoiceService(
            config: VoiceConfig(sttProvider: "apple", ttsProvider: "system", autoBootstrap: false),
            provisioner: provisioner,
            appleSTT: FailingSTT(),
            systemTTS: FailingTTS(),
            permissionStatusProvider: { "granted" }
        )
        let app = try await makeVoiceTestApp(voiceService: failingService)
        defer { Task { try? await app.asyncShutdown() } }

        var wavHeaders = HTTPHeaders()
        wavHeaders.replaceOrAdd(name: .contentType, value: "audio/wav")
        let transcribeRes = try await sendRequest(app, method: .POST, path: "/voice/transcribe", headers: wavHeaders, body: makeTestWAV())
        #expect(transcribeRes.status == .internalServerError)
        let transcribeBody = String(data: transcribeRes.body.data ?? Data(), encoding: .utf8) ?? ""
        #expect(!transcribeBody.contains("SECRETSTDERR"))
        #expect(!transcribeBody.contains("/private/tmp"))

        var jsonHeaders = HTTPHeaders()
        jsonHeaders.replaceOrAdd(name: .contentType, value: "application/json")
        let synthBody = try JSONEncoder().encode(VoiceSynthesizeRequest(text: "Hello"))
        let synthRes = try await sendRequest(app, method: .POST, path: "/voice/synthesize", headers: jsonHeaders, body: synthBody)
        #expect(synthRes.status == .internalServerError)
        let synthText = String(data: synthRes.body.data ?? Data(), encoding: .utf8) ?? ""
        #expect(!synthText.contains("SECRETSTDERR"))
        #expect(!synthText.contains("/private/tmp"))
    }

    @Test
    func `WS inbound classifies voice_stop and speakResponse`() {
        let sid = UUID()
        let stopKind = WSInboundKind.classify(#"{"type":"voice_stop","sessionID":"\#(sid.uuidString)"}"#)
        #expect(stopKind == .voiceStop(WSVoiceStopMessage(sessionID: sid)))

        let chatKind = WSInboundKind.classify(#"{"text":"hi","sessionID":"\#(sid.uuidString)","source":"voice","speakResponse":true}"#)
        guard case let .chat(chat) = chatKind else {
            Issue.record("Expected chat frame classification")
            return
        }
        #expect(chat.source == "voice")
        #expect(chat.speakResponse == true)
    }

    @Test
    func `VoiceTurnStreamCoordinator synthesizes non-streamed fallback text and parked cue`() async {
        let service = makeTestVoiceService()
        let hub = WSHub()
        let coordinator = VoiceTurnStreamCoordinator(sessionID: UUID(), voiceService: service, hub: hub)
        await coordinator.finish(isParked: true, fallbackText: "Working on your request.")
        await coordinator.cancel()
    }
}
