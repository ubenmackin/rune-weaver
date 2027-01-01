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
}
