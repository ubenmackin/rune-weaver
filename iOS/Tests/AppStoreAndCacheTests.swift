// Rune Weaver iOS — Tests for SwiftData offline cache sync & optimistic approval updates.

import Foundation
@testable import RuneWeaveriOS
import SwiftData
import Synchronization
import Testing

private final class StoreMockURLProtocol: URLProtocol {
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
@Suite(.serialized)
struct AppStoreAndCacheTests {
    @Test
    func `syncCache persists briefings & spaces and hydrates a fresh AppStore`() throws {
        let container = try RWModelContainer.make(inMemory: true)
        let briefingID = UUID()
        let spaceID = UUID()

        let store = AppStore(
            credentialsStore: InMemoryCredentialsStore(),
            modelContext: container.mainContext
        )
        store.briefings = [
            BriefingItemDTO(
                id: briefingID,
                kind: "digest",
                severity: "info",
                sourceName: "Morning Digest",
                title: "3 emails need review",
                summary: "Flight confirmed.",
                body: nil,
                createdAt: "7:00 AM",
                dismissedAt: nil
            )
        ]
        store.spaces = [
            SpaceSummaryDTO(
                id: spaceID,
                name: "Disney Trip",
                summary: "June trip",
                status: "active",
                colorToken: "emerald",
                sessionCount: 3,
                goalCount: 0,
                jobCount: 1
            )
        ]
        store.syncCache()

        let hydrated = AppStore(
            credentialsStore: InMemoryCredentialsStore(),
            modelContext: container.mainContext
        )
        #expect(hydrated.briefings.first?.id == briefingID)
        #expect(hydrated.spaces.first?.name == "Disney Trip")
    }

    @Test
    func `decideApproval removes item optimistically and restores on failure`() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StoreMockURLProtocol.self]
        let payload = try PairingPayload(serverURL: #require(URL(string: "http://10.0.0.2:8080")), token: "tok")
        let apiClient = RuneWeaverAPIClient(payload: payload, session: URLSession(configuration: config))
        let container = try RWModelContainer.make(inMemory: true)
        let store = AppStore(
            credentialsStore: InMemoryCredentialsStore(initial: payload),
            apiClient: apiClient,
            modelContext: container.mainContext
        )
        let approvalID = UUID()
        let item = PermissionRequestDTO(
            id: approvalID,
            toolName: "email.send",
            description: "Send reply",
            input: nil,
            suggestedDurations: ["thisTime"],
            sessionID: nil,
            intent: "Reply to Bob",
            assessment: nil,
            egressHost: nil,
            displayTarget: "bob@build.test",
            sandboxSummary: nil
        )
        store.approvals = [item]

        defer { StoreMockURLProtocol.handler.withLock { $0 = nil } }

        StoreMockURLProtocol.handler.withLock {
            $0 = { req in
                (HTTPURLResponse(url: req.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!, Data("fail".utf8))
            }
        }
        await store.decideApproval(id: approvalID, approved: true)
        #expect(store.approvals.count == 1)
        #expect(store.approvals.first?.id == approvalID)

        StoreMockURLProtocol.handler.withLock {
            $0 = { req in
                if req.httpMethod == "GET" {
                    return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(#"{"entries":[]}"#.utf8))
                }
                return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("{}".utf8))
            }
        }
        await store.decideApproval(id: approvalID, approved: true)
        #expect(store.approvals.isEmpty)
    }
}
