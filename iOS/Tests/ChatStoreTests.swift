// Rune Weaver iOS — Tests for ChatStore streaming, Option 4 buckets, media limits, voice prefs, and cache.

import Foundation
@testable import RuneWeaveriOS
import SwiftData
import Synchronization
import Testing

private final class ChatStoreMockURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    static let handler = Mutex<Handler?>(nil)

    override static func canInit(with _: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler.withLock({ $0 }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (resp, data) = try handler(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@MainActor
private final class FakeSpeechRecognizer: VoiceDictationControlling {
    private(set) var startCallCount = 0
    private(set) var stopCallCount = 0

    func start(
        onTranscript _: @escaping @MainActor (String) -> Void,
        onLevel _: @escaping @MainActor (CGFloat) -> Void,
        onError _: @escaping @MainActor (String) -> Void
    ) async -> VoiceDictationStartResult {
        startCallCount += 1
        return .started
    }

    @discardableResult
    func stop() -> String {
        stopCallCount += 1
        return ""
    }
}

@MainActor
private final class FakeAudioRecorder: VoiceAudioRecordingControlling {
    private(set) var startCallCount = 0
    private(set) var stopAndDiscardCallCount = 0
    private(set) var stopAndReadDataCallCount = 0
    private(set) var readStarted = false
    var gatesRead = true
    private var readContinuation: AsyncStream<Data>.Continuation?

    func start(onLevel _: @escaping @MainActor (CGFloat) -> Void) async -> VoiceDictationStartResult {
        startCallCount += 1
        return .started
    }

    func stopAndReadData() async throws -> Data {
        stopAndReadDataCallCount += 1
        guard gatesRead else {
            readStarted = true
            return Data([1, 2, 3])
        }
        let (stream, continuation) = AsyncStream<Data>.makeStream()
        readContinuation = continuation
        readStarted = true
        for await data in stream {
            return data
        }
        throw VoiceAudioRecorderError.noRecording
    }

    func stopAndDiscard() {
        stopAndDiscardCallCount += 1
    }

    func releaseRead(data: Data = Data([1, 2, 3])) {
        readContinuation?.yield(data)
        readContinuation?.finish()
        readContinuation = nil
    }
}

@MainActor
struct ChatStoreTests {
    private func makeStore(inMemory: Bool = true) throws -> (ChatStore, ModelContainer) {
        let container = try RWModelContainer.make(inMemory: inMemory)
        let suiteName = "rw-voice-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        let store = ChatStore(
            apiClient: RuneWeaverAPIClient(),
            wsClient: RuneWeaverWebSocketClient(),
            modelContext: container.mainContext,
            voicePreferences: VoicePreferencesStore(defaults: defaults)
        )
        return (store, container)
    }

    private func makeMockAPIStore() throws -> (ChatStore, ModelContainer) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ChatStoreMockURLProtocol.self]
        let serverURL = try #require(URL(string: "http://10.0.0.2:8080"))
        let payload = PairingPayload(serverURL: serverURL, token: "tok")
        let apiClient = RuneWeaverAPIClient(payload: payload, session: URLSession(configuration: config))
        let container = try RWModelContainer.make(inMemory: true)
        let store = ChatStore(
            apiClient: apiClient,
            wsClient: RuneWeaverWebSocketClient(),
            modelContext: container.mainContext
        )
        return (store, container)
    }

    @Test
    func `Streaming deltas reconcile into final assistant message on done`() throws {
        let (store, container) = try makeStore()
        defer { _ = container }
        let sid = UUID()
        store.activeSessionID = sid

        store.handle(event: .delta(sessionID: sid, text: "Hello "))
        store.handle(event: .delta(sessionID: sid, text: "Ben!"))
        store.handle(event: .reasoningDelta(sessionID: sid, text: "Thinking"))
        store.handle(event: .toolStart(
            sessionID: sid,
            action: ToolActionDTO(toolName: "files.read", callID: "t1", argumentsJSON: "{}", result: nil, roundIndex: 0)
        ))
        #expect(store.isStreaming)
        #expect(store.streamingText == "Hello Ben!")
        #expect(store.liveToolActions.count == 1)

        store.handle(event: .done(WSStreamDoneDTO(
            text: "Hello Ben!",
            sessionID: sid,
            toolActions: [
                ToolActionDTO(toolName: "files.read", callID: "t1", argumentsJSON: "{}", result: ToolResultDTO(output: "ok"), roundIndex: 0)
            ],
            isParked: false,
            warnings: nil,
            completedAt: 1_798_711_200,
            media: nil
        )))
        #expect(!store.isStreaming)
        #expect(store.streamingText.isEmpty)
        #expect(store.messages.count == 1)
        #expect(store.messages.first?.content == "Hello Ben!")
        #expect(store.messages.first?.reasoning == "Thinking")
        let firstID = try #require(store.messages.first?.id)
        #expect(store.toolActionsByMessage[firstID]?.count == 1)
    }

    @Test
    func `Option 4 recentBuckets groups Today, Yesterday, Previous 7 Days, and Older`() throws {
        let (store, container) = try makeStore()
        defer { _ = container }
        let calendar = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_798_750_000)
        let startOfToday = calendar.startOfDay(for: now)

        func makeSession(title: String, daysAgo: Int) -> SessionSummaryDTO {
            let date = calendar.date(byAdding: .day, value: -daysAgo, to: startOfToday)?.addingTimeInterval(3600) ?? now
            return SessionSummaryDTO(
                id: UUID(),
                title: title,
                messageCount: 2,
                summary: nil,
                createdAt: date,
                updatedAt: date,
                source: "ios",
                goalId: nil,
                spaceId: nil,
                parentSessionID: nil,
                isArchived: false
            )
        }

        store.sessions = [
            makeSession(title: "Today Chat", daysAgo: 0),
            makeSession(title: "Yesterday Chat", daysAgo: 1),
            makeSession(title: "Week Chat", daysAgo: 4),
            makeSession(title: "Old Chat", daysAgo: 14)
        ]

        let buckets = store.recentBuckets(now: now, calendar: calendar)
        #expect(buckets.map(\.title) == ["Today", "Yesterday", "Previous 7 Days", "Older"])
    }

    @Test
    func `stageAttachment enforces count and image byte caps`() throws {
        let (store, container) = try makeStore()
        defer { _ = container }
        let oversize = Data(count: ClientMediaLimits.maxImageBytes + 1)
        let err = store.stageAttachment(StagedAttachment(fileName: "big.jpg", data: oversize, isImage: true, isPDF: false))
        #expect(err != nil)
        #expect(store.stagedAttachments.isEmpty)

        for idx in 0 ..< 4 {
            let ok = store.stageAttachment(StagedAttachment(fileName: "p\(idx).jpg", data: Data("img".utf8), isImage: true, isPDF: false))
            #expect(ok == nil)
        }
        let fifth = store.stageAttachment(StagedAttachment(fileName: "p4.jpg", data: Data("img".utf8), isImage: true, isPDF: false))
        #expect(fifth != nil)
        #expect(store.stagedAttachments.count == 4)
    }

    @Test
    func `VoicePreferencesStore defaults to on-device STT and Mac Kokoro TTS`() throws {
        let suiteName = "rw-voice-pref-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let prefs = VoicePreferencesStore(defaults: defaults)
        #expect(prefs.sttPreference == .onDevice)
        #expect(prefs.ttsPreference == .macKokoro)

        prefs.sttPreference = .macWhisper
        prefs.ttsPreference = .onDevice
        let reloaded = VoicePreferencesStore(defaults: defaults)
        #expect(reloaded.sttPreference == .macWhisper)
        #expect(reloaded.ttsPreference == .onDevice)
    }

    @Test
    func `SwiftData caches and hydrates recent sessions and messages offline`() throws {
        let (store, container) = try makeStore()
        let sid = UUID()
        let mid = UUID()
        let now = Date()
        store.sessions = [
            SessionSummaryDTO(
                id: sid,
                title: "Cached Thread",
                messageCount: 1,
                summary: nil,
                createdAt: now,
                updatedAt: now,
                source: "ios",
                goalId: nil,
                spaceId: nil,
                parentSessionID: nil,
                isArchived: false
            )
        ]
        store.syncSessionsToCache()
        store.syncMessagesToCache(sessionID: sid, items: [
            MessageDTO(
                id: mid,
                role: "assistant",
                content: "Saved offline reply",
                media: nil,
                toolCallID: nil,
                isError: nil,
                errorKind: nil,
                reasoning: nil,
                exitCode: nil,
                createdAt: now
            )
        ])

        let hydrated = ChatStore(
            apiClient: RuneWeaverAPIClient(),
            wsClient: RuneWeaverWebSocketClient(),
            modelContext: container.mainContext
        )
        #expect(hydrated.sessions.first?.title == "Cached Thread")
        hydrated.hydrateMessagesFromCache(sessionID: sid)
        #expect(hydrated.messages.first?.id == mid)
        #expect(hydrated.messages.first?.content == "Saved offline reply")
    }

    @Test
    func `Filters automations and active Space sessions out of Recents`() throws {
        let (store, container) = try makeStore()
        defer { _ = container }
        let now = Date()
        let activeSpaceID = UUID()
        let orphanSpaceID = UUID()

        func makeSession(title: String, source: String?, spaceId: UUID? = nil, goalId: UUID? = nil) -> SessionSummaryDTO {
            SessionSummaryDTO(
                id: UUID(),
                title: title,
                messageCount: 1,
                summary: nil,
                createdAt: now,
                updatedAt: now,
                source: source,
                goalId: goalId,
                spaceId: spaceId,
                parentSessionID: nil,
                isArchived: false
            )
        }

        store.sessions = [
            makeSession(title: "Regular Chat", source: "ios"),
            makeSession(title: "Space Chat", source: "chat", spaceId: activeSpaceID),
            makeSession(title: "Orphan Space Chat", source: "chat", spaceId: orphanSpaceID),
            makeSession(title: "Heartbeat Run", source: "heartbeat"),
            makeSession(title: "Scheduled Job", source: "scheduler"),
            makeSession(title: "Webhook Run", source: "webhook"),
            makeSession(title: "Goal Run", source: "goal", goalId: UUID())
        ]

        let recents = store.recentBuckets(excludingSpaceIDs: [activeSpaceID], now: now)
        let recentTitles = Set(recents.flatMap(\.sessions).map(\.title))
        #expect(recentTitles == ["Regular Chat", "Orphan Space Chat"])
        #expect(store.sessions(inSpace: activeSpaceID).map(\.title) == ["Space Chat"])

        let groups = store.automationGroups()
        #expect(groups.heartbeats.map(\.title) == ["Heartbeat Run"])
        #expect(groups.scheduled.map(\.title) == ["Scheduled Job"])
        #expect(groups.webhooks.map(\.title) == ["Webhook Run"])
        #expect(groups.goals.map(\.title) == ["Goal Run"])
    }

    @Test
    func `ChatSidebarPreferencesStore persists filter and disclosure states`() throws {
        let suiteName = "rw-sidebar-prefs-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let spaceKey = "space:\(UUID().uuidString)"

        let prefs = ChatSidebarPreferencesStore(defaults: defaults)
        #expect(prefs.selectedFilter == .chats)
        #expect(prefs.isExpanded("section:spaces"))
        #expect(!prefs.isExpanded("section:auto_heartbeats"))

        prefs.selectedFilter = .automations
        prefs.setExpanded("section:spaces", false)
        prefs.setExpanded("section:today", false)
        prefs.setExpanded("section:auto_heartbeats", true)
        prefs.setExpanded(spaceKey, true)

        let reloaded = ChatSidebarPreferencesStore(defaults: defaults)
        #expect(reloaded.selectedFilter == .automations)
        #expect(!reloaded.isExpanded("section:spaces"))
        #expect(!reloaded.isExpanded("section:today"))
        #expect(reloaded.isExpanded("section:auto_heartbeats"))
        #expect(reloaded.isExpanded(spaceKey))
    }

    @Test
    func `Silent session refresh failures do not surface in thread or session list`() async throws {
        let (store, container) = try makeStore()
        defer { _ = container }
        let sid = UUID()
        store.activeSessionID = sid

        await store.loadSessions(silent: true)
        #expect(store.sessionsError == nil)
        #expect(store.threadError == nil)

        await store.loadSessions(silent: false)
        #expect(store.sessionsError != nil)
        #expect(store.threadError == nil)

        store.threadError = "Transient stream error"
        store.handle(event: .delta(sessionID: sid, text: "Hi"))
        #expect(store.threadError == nil)
    }

    @Test
    func `archiveSession and deleteSession roll back and preserve cache on failure`() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ChatStoreMockURLProtocol.self]
        let serverURL = try #require(URL(string: "http://10.0.0.2:8080"))
        let payload = PairingPayload(serverURL: serverURL, token: "tok")
        let apiClient = RuneWeaverAPIClient(payload: payload, session: URLSession(configuration: config))
        let container = try RWModelContainer.make(inMemory: true)
        let store = ChatStore(
            apiClient: apiClient,
            wsClient: RuneWeaverWebSocketClient(),
            modelContext: container.mainContext
        )

        let sid = UUID()
        let now = Date()
        store.sessions = [
            SessionSummaryDTO(
                id: sid,
                title: "Keep Me",
                messageCount: 2,
                summary: nil,
                createdAt: now,
                updatedAt: now,
                source: "ios",
                goalId: nil,
                spaceId: nil,
                parentSessionID: nil,
                isArchived: false
            )
        ]
        store.syncSessionsToCache()

        defer { ChatStoreMockURLProtocol.handler.withLock { $0 = nil } }
        ChatStoreMockURLProtocol.handler.withLock {
            $0 = { req in
                guard let url = req.url,
                      let resp = HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil)
                else {
                    throw URLError(.badServerResponse)
                }
                return (resp, Data("server error".utf8))
            }
        }

        await store.archiveSession(id: sid)
        #expect(store.sessions.map(\.id) == [sid])
        #expect(store.sessionsError != nil)

        store.sessionsError = nil
        await store.deleteSession(id: sid)
        #expect(store.sessions.map(\.id) == [sid])
        #expect(store.sessionsError != nil)

        let cachedRows = try container.mainContext.fetch(FetchDescriptor<CachedSession>())
        #expect(cachedRows.map(\.id) == [sid])
    }

    @Test
    func `VoiceDictationHelpers validates audio input format bounds`() {
        #expect(!VoiceDictationHelpers.isValidInputFormat(sampleRate: 0, channelCount: 1))
        #expect(!VoiceDictationHelpers.isValidInputFormat(sampleRate: 48000, channelCount: 0))
        #expect(!VoiceDictationHelpers.isValidInputFormat(sampleRate: -16000, channelCount: 1))
        #expect(VoiceDictationHelpers.isValidInputFormat(sampleRate: 48000, channelCount: 1))
        #expect(VoiceDictationHelpers.isValidInputFormat(sampleRate: 16000, channelCount: 2))
    }

    @Test
    func `toggleVoiceListening does not block on slow voice status request`() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ChatStoreMockURLProtocol.self]
        let serverURL = try #require(URL(string: "http://10.0.0.2:8080"))
        let payload = PairingPayload(serverURL: serverURL, token: "tok")
        let apiClient = RuneWeaverAPIClient(payload: payload, session: URLSession(configuration: config))
        let container = try RWModelContainer.make(inMemory: true)
        let store = ChatStore(
            apiClient: apiClient,
            wsClient: RuneWeaverWebSocketClient(),
            modelContext: container.mainContext
        )

        defer {
            store.voiceStatusTask?.cancel()
            store.voiceStatusTask = nil
            ChatStoreMockURLProtocol.handler.withLock { $0 = nil }
        }
        ChatStoreMockURLProtocol.handler.withLock {
            $0 = { req in
                Thread.sleep(forTimeInterval: 1.5)
                guard let url = req.url,
                      let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
                else {
                    throw URLError(.badServerResponse)
                }
                return (resp, Data("{}".utf8))
            }
        }

        let start = ContinuousClock.now
        await store.toggleVoiceListening()
        let elapsed = ContinuousClock.now - start
        #expect(elapsed < .seconds(1))
        #expect(store.voicePhase != .starting)
        #expect(store.voiceStatusTask != nil)
    }

    @Test
    func `stopVoiceImmediately advances generation and resets starting phase`() throws {
        let (store, container) = try makeStore()
        defer { _ = container }
        let initialGeneration = store.voiceStartGeneration
        store.voicePhase = .starting
        store.isVoiceTurnActive = true

        store.stopVoiceImmediately()

        #expect(store.voiceStartGeneration == initialGeneration &+ 1)
        #expect(store.voicePhase == .idle)
        #expect(!store.isVoiceTurnActive)
    }

    @Test
    func `stopAndSendVoice does not send when generation advances during recorder read`() async throws {
        let (store, container) = try makeMockAPIStore()
        defer {
            _ = container
            ChatStoreMockURLProtocol.handler.withLock { $0 = nil }
        }
        let transcribeEntries = Mutex<Int>(0)
        ChatStoreMockURLProtocol.handler.withLock {
            $0 = { req in
                transcribeEntries.withLock { $0 += 1 }
                guard let url = req.url,
                      let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
                else {
                    throw URLError(.badServerResponse)
                }
                return (resp, Data(#"{"text":"hello from transcribe"}"#.utf8))
            }
        }

        let recognizerFake = FakeSpeechRecognizer()
        let recorderFake = FakeAudioRecorder()
        store.speechRecognizer = recognizerFake
        store.audioRecorder = recorderFake
        store.activeDictationUsesMac = true

        let task = Task { await store.stopAndSendVoice() }
        for _ in 0 ..< 200 where !recorderFake.readStarted {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(recorderFake.readStarted)

        store.stopVoiceImmediately()
        recorderFake.releaseRead()
        await task.value

        #expect(transcribeEntries.withLock { $0 } == 0)
        #expect(store.messages.isEmpty)
        #expect(store.voicePhase == .idle)
    }

    @Test
    func `stopAndSendVoice does not send when generation advances during transcribe`() async throws {
        let (store, container) = try makeMockAPIStore()
        defer {
            _ = container
            ChatStoreMockURLProtocol.handler.withLock { $0 = nil }
        }
        let transcribeEntries = Mutex<Int>(0)
        ChatStoreMockURLProtocol.handler.withLock {
            $0 = { req in
                transcribeEntries.withLock { $0 += 1 }
                Thread.sleep(forTimeInterval: 0.5)
                guard let url = req.url,
                      let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
                else {
                    throw URLError(.badServerResponse)
                }
                return (resp, Data(#"{"text":"hello from transcribe"}"#.utf8))
            }
        }

        let recognizerFake = FakeSpeechRecognizer()
        let recorderFake = FakeAudioRecorder()
        recorderFake.gatesRead = false
        store.speechRecognizer = recognizerFake
        store.audioRecorder = recorderFake
        store.activeDictationUsesMac = true

        let task = Task { await store.stopAndSendVoice() }
        for _ in 0 ..< 200 where transcribeEntries.withLock({ $0 }) == 0 {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(transcribeEntries.withLock { $0 } == 1)

        store.stopVoiceImmediately()
        await task.value

        #expect(store.messages.isEmpty)
        #expect(store.voicePhase == .idle)
    }

    @Test
    func `Nonisolated callback resumed from background queue does not trap on MainActor`() async {
        let value = await Self.bridgeBackgroundCallback()
        #expect(value == 42)
    }

    private nonisolated static func bridgeBackgroundCallback() async -> Int {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: 42)
            }
        }
    }
}
