// Rune Weaver iOS — Tests for Bearer auth headers and DTO decoding via mocked URLProtocol.

import Foundation
@testable import RuneWeaveriOS
import Synchronization
import Testing

private final class MockURLProtocol: URLProtocol {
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
        let capturedAuth = Mutex<String?>(nil)
        defer { MockURLProtocol.handler.withLock { $0 = nil } }
        MockURLProtocol.handler.withLock {
            $0 = { req in
                let header = req.value(forHTTPHeaderField: "Authorization")
                capturedAuth.withLock { $0 = header }
                let body = #"{"status":"green","model":"Qwen3.5-35B","provider":"llamacpp","version":"0.1.0","resilience":{"mode":"crash_guarded","uptimeSeconds":120,"serverRestarts":0}}"#
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data(body.utf8))
            }
        }

        let health = try await makeClient().fetchHealth()
        #expect(capturedAuth.withLock { $0 } == "Bearer test-owner-token")
        #expect(health.isOperational)
        #expect(health.resilience?.mode == "crash_guarded")
    }

    @Test
    func `Decodes /approvals and posts /approvals/:id/decide`() async throws {
        let approvalID = UUID()
        let postedMethod = Mutex<String?>(nil)
        let postedPath = Mutex<String?>(nil)
        defer { MockURLProtocol.handler.withLock { $0 = nil } }

        MockURLProtocol.handler.withLock {
            $0 = { req in
                let path = req.url?.path ?? ""
                if req.httpMethod == "GET", path == "/approvals" {
                    let body = """
                    {"approvals":[{"id":"\(approvalID.uuidString)","toolName":"email.send","description":"Send email","displayTarget":"bob@build.test"}],"count":1}
                    """
                    return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
                }
                let method = req.httpMethod
                postedMethod.withLock { $0 = method }
                postedPath.withLock { $0 = path }
                return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("{}".utf8))
            }
        }

        let client = makeClient()
        let items = try await client.fetchApprovals()
        #expect(items.count == 1)
        #expect(items.first?.id == approvalID)

        try await client.decideApproval(id: approvalID, approved: true, duration: "thisTime", surface: "inbox")
        #expect(postedMethod.withLock { $0 } == "POST")
        #expect(postedPath.withLock { $0 } == "/approvals/\(approvalID.uuidString)/decide")
    }

    @Test
    func `Decodes /briefings and /waits DTOs`() async throws {
        let briefingID = UUID()
        defer { MockURLProtocol.handler.withLock { $0 = nil } }
        MockURLProtocol.handler.withLock {
            $0 = { req in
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
        }

        let client = makeClient()
        let briefings = try await client.fetchBriefings()
        let waits = try await client.fetchWaits()
        #expect(briefings.first?.id == briefingID)
        #expect(waits.first?.id == "w-1")
    }

    @Test
    func `Uploads media and transcribes voice with Bearer header`() async throws {
        let mediaID = UUID()
        let capturedContentTypes = Mutex<[String: String]>([:])
        defer { MockURLProtocol.handler.withLock { $0 = nil } }

        MockURLProtocol.handler.withLock {
            $0 = { req in
                let path = req.url?.path ?? ""
                if let ct = req.value(forHTTPHeaderField: "Content-Type") {
                    capturedContentTypes.withLock { $0[path] = ct }
                }
                if path == "/media/uploads" {
                    let body = """
                    {"mediaID":"\(mediaID.uuidString)","kind":"image","fileName":"pic.jpg","mimeType":"image/jpeg","byteCount":3}
                    """
                    return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
                }
                let sttBody = #"{"text":"hello weaver","language":"en","durationMs":420,"provider":"whisper"}"#
                return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(sttBody.utf8))
            }
        }

        let client = makeClient()
        let uploaded = try await client.uploadMedia(fileName: "pic.jpg", data: Data([1, 2, 3]))
        #expect(uploaded.mediaID == mediaID)
        #expect(capturedContentTypes.withLock { $0["/media/uploads"] } == "application/json")

        let stt = try await client.transcribeAudio(data: Data([9, 8, 7]), contentType: "audio/mp4")
        #expect(stt.text == "hello weaver")
        #expect(capturedContentTypes.withLock { $0["/voice/transcribe"] } == "audio/mp4")
    }

    @Test
    func `Encodes ISO-8601 runAt on POST /scheduler/jobs and calls Work mutations`() async throws {
        let spaceID = UUID()
        let goalID = UUID()
        let jobID = UUID()
        let runDate = Date(timeIntervalSince1970: 1_800_000_000)
        let capturedPaths = Mutex<[String]>([])
        let capturedJobBody = Mutex<String>("")
        defer { MockURLProtocol.handler.withLock { $0 = nil } }

        MockURLProtocol.handler.withLock {
            $0 = { req in
                let path = req.url?.path ?? ""
                capturedPaths.withLock { $0.append("\(req.httpMethod ?? "") \(path)") }
                if path == "/scheduler/jobs", req.httpMethod == "POST" {
                    let bodyData = req.httpBody ?? Self.readStream(req.httpBodyStream)
                    let text = String(data: bodyData, encoding: .utf8) ?? ""
                    capturedJobBody.withLock { $0 = text }
                    let respBody = """
                    {"id":"\(jobID.uuidString)","name":"Check-in","schedule":"","prompt":"Wake up","enabled":true,"runAt":"2027-01-15T08:00:00Z","spaceID":"\(spaceID.uuidString)","isMonitor":false}
                    """
                    return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(respBody.utf8))
                }
                if path == "/spaces", req.httpMethod == "POST" {
                    let body = """
                    {"space":{"id":"\(spaceID.uuidString)","name":"Trip","summary":"","status":"active","colorToken":"purple","sessionCount":0,"goalCount":0,"jobCount":0},"items":[],"sessions":[],"goals":[],"jobs":[]}
                    """
                    return (HTTPURLResponse(url: req.url!, statusCode: 201, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
                }
                if path == "/goals/\(goalID.uuidString)/advance" {
                    let body = """
                    {"runID":"\(UUID().uuidString)","sessionID":"\(UUID().uuidString)","goalId":"\(goalID.uuidString)"}
                    """
                    return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
                }
                if path == "/skills/my-skill", req.httpMethod == "PUT" {
                    let body = """
                    {"slug":"my-skill","name":"My Skill","description":"desc","enabled":false,"source":"owner","updatedAt":"2027-01-01T00:00:00Z","body":"# Skill"}
                    """
                    return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
                }
                return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("{}".utf8))
            }
        }

        let client = makeClient()
        let space = try await client.createSpace(CreateSpaceRequestDTO(name: "Trip", summary: "", brief: "", colorToken: "purple"))
        #expect(space.space.id == spaceID)

        let advance = try await client.advanceGoal(id: goalID)
        #expect(advance.goalId == goalID)

        let created = try await client.createJob(NewSchedulerJobDTO(
            name: "Check-in",
            schedule: "",
            prompt: "Wake up",
            enabled: true,
            runAt: runDate,
            spaceID: spaceID,
            isMonitor: false
        ))
        #expect(created.id == jobID)
        let jobBody = capturedJobBody.withLock { $0 }
        #expect(jobBody.contains("2027-01-15T08:00:00Z"))
        #expect(jobBody.contains(spaceID.uuidString))

        try await client.cancelWait(id: "wait-1")
        let skill = try await client.updateSkill(slug: "my-skill", UpdateSkillRequestDTO(enabled: false))
        #expect(!skill.enabled)
        #expect(capturedPaths.withLock { $0 }.contains("POST /waits/wait-1/cancel"))
    }

    private static func readStream(_ stream: InputStream?) -> Data {
        guard let stream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: bufferSize)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
