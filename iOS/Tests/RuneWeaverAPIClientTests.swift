// Rune Weaver iOS — Tests for Bearer auth headers and DTO decoding via mocked URLProtocol.

import Foundation
@testable import RuneWeaveriOS
import Testing

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override static func canInit(with _: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@Suite(.serialized)
struct RuneWeaverAPIClientTests {
    private func makeClient() -> RuneWeaverAPIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: config)
        let payload = PairingPayload(
            serverURL: URL(string: "http://10.0.0.2:8080")!,
            token: "test-owner-token"
        )
        return RuneWeaverAPIClient(payload: payload, session: session)
    }

    @Test
    func `Decodes /health and sends Bearer authorization header`() async throws {
        var capturedAuth: String?
        MockURLProtocol.handler = { req in
            capturedAuth = req.value(forHTTPHeaderField: "Authorization")
            let body = #"{"status":"green","model":"Qwen3.5-35B","provider":"llamacpp","version":"0.1.0","resilience":{"mode":"crash_guarded","uptimeSeconds":120,"serverRestarts":0}}"#
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(body.utf8))
        }

        let health = try await makeClient().fetchHealth()
        #expect(capturedAuth == "Bearer test-owner-token")
        #expect(health.isOperational)
        #expect(health.resilience?.mode == "crash_guarded")
    }

    @Test
    func `Decodes /approvals and posts /approvals/:id/decide`() async throws {
        let approvalID = UUID()
        var postedMethod: String?
        var postedPath: String?

        MockURLProtocol.handler = { req in
            let path = req.url?.path ?? ""
            if req.httpMethod == "GET", path == "/approvals" {
                let body = """
                {"approvals":[{"id":"\(approvalID.uuidString)","toolName":"email.send","description":"Send email","displayTarget":"bob@build.test"}],"count":1}
                """
                return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            postedMethod = req.httpMethod
            postedPath = path
            return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("{}".utf8))
        }

        let client = makeClient()
        let items = try await client.fetchApprovals()
        #expect(items.count == 1)
        #expect(items.first?.id == approvalID)

        try await client.decideApproval(id: approvalID, approved: true, duration: "thisTime", surface: "inbox")
        #expect(postedMethod == "POST")
        #expect(postedPath == "/approvals/\(approvalID.uuidString)/decide")
    }

    @Test
    func `Decodes /briefings and /waits DTOs`() async throws {
        let briefingID = UUID()
        MockURLProtocol.handler = { req in
            let path = req.url?.path ?? ""
            if path == "/briefings" {
                let body = """
                {"briefings":[{"id":"\(briefingID.uuidString)","title":"Morning Digest","summary":"All clear"}],"unreadCount":1,"totalCount":1}
                """
                return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            let waitsBody = """
            {"waits":[{"id":"w-1","title":"Bob reply","channel":"email","resumePrompt":"Check","status":"waiting","expiresAt":"2027-01-05T00:00:00Z"}]}
            """
            return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(waitsBody.utf8))
        }

        let client = makeClient()
        let briefings = try await client.fetchBriefings()
        let waits = try await client.fetchWaits()
        #expect(briefings.first?.id == briefingID)
        #expect(waits.first?.id == "w-1")
    }
}
