// Rune Weaver iOS — Typed REST client connecting directly over WireGuard VPN.

import Foundation

enum RWAPIError: Error, LocalizedError, Sendable {
    case notPaired
    case invalidURL
    case unauthorized
    case httpStatus(Int, String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .notPaired:
            "Not paired with a Rune Weaver Mac yet."
        case .invalidURL:
            "Invalid server endpoint URL."
        case .unauthorized:
            "Owner token was rejected (401). Re-pair your device."
        case let .httpStatus(code, body):
            "Server error (\(code)): \(body.isEmpty ? "Unexpected response" : body)"
        case let .decoding(detail):
            "Could not decode server response: \(detail)"
        }
    }
}

/// Actor-isolated REST client with injectable `URLSession` for unit testing.
actor RuneWeaverAPIClient {
    var payload: PairingPayload?
    let session: URLSession
    let decoder: JSONDecoder
    let encoder: JSONEncoder

    /// Media/voice bytes fetched with the Bearer token must never persist to disk.
    private static let memoryOnlySession: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 0, directory: nil)
        return URLSession(configuration: config)
    }()

    init(payload: PairingPayload? = nil, session: URLSession = RuneWeaverAPIClient.memoryOnlySession) {
        self.payload = payload
        self.session = session
        self.decoder = FlexibleDateDecoder.makeJSONDecoder()
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc
    }

    func updateCredentials(_ payload: PairingPayload?) {
        self.payload = payload
    }

    // MARK: - Endpoints

    func fetchHealth() async throws -> HealthDTO {
        try await get("health")
    }

    func fetchApprovals() async throws -> [PermissionRequestDTO] {
        let res: ApprovalsResponseDTO = try await get("approvals")
        return res.approvals
    }

    func decideApproval(id: UUID, approved: Bool, duration: String, surface: String = "inbox") async throws {
        let body = ApprovalDecisionPayloadDTO(approved: approved, duration: duration, surface: surface)
        let encoded = try encoder.encode(body)
        _ = try await send(method: "POST", path: "approvals/\(id.uuidString)/decide", body: encoded)
    }

    func respondToQuestion(id: UUID, answer: String) async throws {
        let encoded = try encoder.encode(["answer": answer])
        _ = try await send(method: "POST", path: "approvals/\(id.uuidString)/respond", body: encoded)
    }

    func fetchApprovalHistory() async throws -> [ApprovalHistoryEntryDTO] {
        let res: ApprovalHistoryResponseDTO = try await get("approvals/history")
        return res.entries
    }

    func fetchBriefings() async throws -> [BriefingItemDTO] {
        let res: BriefingsListResponseDTO = try await get("briefings", queryItems: [
            URLQueryItem(name: "status", value: "unread"),
            URLQueryItem(name: "limit", value: "10")
        ])
        return res.briefings
    }

    func dismissBriefing(id: UUID) async throws {
        _ = try await send(method: "POST", path: "briefings/\(id.uuidString)/dismiss", body: Data("{}".utf8))
    }

    func fetchRuns(limit: Int = 20) async throws -> [RunLogDTO] {
        let res: RunsListResponseDTO = try await get("runs", queryItems: [
            URLQueryItem(name: "limit", value: String(limit))
        ])
        return res.runs
    }

    func fetchJobs() async throws -> [SchedulerJobDTO] {
        let res: SchedulerJobsResponseDTO = try await get("scheduler/jobs")
        return res.jobs
    }

    func fetchWaits(includeResolved: Bool = false) async throws -> [WaitConditionDTO] {
        let res: WaitListResponseDTO = try await get("waits", queryItems: [
            URLQueryItem(name: "includeResolved", value: includeResolved ? "true" : "false")
        ])
        return res.waits
    }

    func cancelWait(id: String) async throws {
        _ = try await send(method: "POST", path: "waits/\(id)/cancel", body: Data("{}".utf8))
    }

    func fetchSpaces(includeArchived: Bool = false) async throws -> [SpaceSummaryDTO] {
        let res: SpacesListResponseDTO = try await get("spaces", queryItems: [
            URLQueryItem(name: "includeArchived", value: includeArchived ? "true" : "false")
        ])
        return res.spaces
    }

    func fetchStagedFiles() async throws -> [StagedFileDTO] {
        let res: StagedFilesResponseDTO = try await get("files/staged")
        return res.files
    }

    // MARK: - Transport

    func get<T: Decodable>(_ path: String, queryItems: [URLQueryItem] = []) async throws -> T {
        let data = try await send(method: "GET", path: path, queryItems: queryItems, body: nil)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw RWAPIError.decoding(error.localizedDescription)
        }
    }

    func send(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data?,
        contentType: String = "application/json",
        timeoutInterval: TimeInterval = 15
    ) async throws -> Data {
        guard let payload else { throw RWAPIError.notPaired }
        guard var components = URLComponents(url: payload.serverURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw RWAPIError.invalidURL
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else { throw RWAPIError.invalidURL }
        var request = URLRequest(url: url, timeoutInterval: timeoutInterval)
        request.httpMethod = method
        request.setValue("Bearer \(payload.token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw RWAPIError.invalidURL
        }
        if http.statusCode == 401 {
            throw RWAPIError.unauthorized
        }
        guard (200 ... 299).contains(http.statusCode) else {
            let text = String(data: data.prefix(240), encoding: .utf8) ?? ""
            throw RWAPIError.httpStatus(http.statusCode, text)
        }
        return data
    }
}
