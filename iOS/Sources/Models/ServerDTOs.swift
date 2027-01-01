// Rune Weaver iOS — Wire DTOs matching RuneWeaverServer JSON contracts.

import Foundation
import OSLog

private let dtoLogger = Logger(subsystem: "com.volcrypt.RuneWeaver", category: "ServerDTOs")

private struct QuestionArgumentsDTO: Decodable {
    let question: String?
    let options: [String]?
}

struct HeartbeatSnapshotDTO: Sendable, Codable, Equatable {
    let enabled: Bool
    let intervalMinutes: Int?
    let inQuietHours: Bool?
    let quietHoursEnd: String?
    let lastBeatAt: String?
}

struct ResilienceSnapshotDTO: Sendable, Codable, Equatable {
    let mode: String
    let uptimeSeconds: Int
    let serverRestarts: Int
    let needsLoginItemApproval: Bool?
    let lastRecoveryAt: Double?
}

struct HealthDTO: Sendable, Codable, Equatable {
    let status: String
    let engine: String?
    let version: String?
    let model: String?
    let provider: String?
    let degradedReasons: [String]?
    let heartbeat: HeartbeatSnapshotDTO?
    let resilience: ResilienceSnapshotDTO?

    var isOperational: Bool {
        let lower = status.lowercased()
        return lower == "green" || lower == "ok"
    }
}

struct ToolInputDTO: Sendable, Codable, Equatable {
    let callID: String?
    let toolName: String?
    let argumentsJSON: String?
}

struct ImpactAssessmentDTO: Sendable, Codable, Equatable {
    let severity: String?
    let reason: String?
    let category: String?
}

struct PermissionRequestDTO: Sendable, Codable, Equatable, Identifiable {
    let id: UUID
    let toolName: String
    let description: String
    let input: ToolInputDTO?
    let suggestedDurations: [String]?
    let sessionID: UUID?
    let intent: String?
    let assessment: ImpactAssessmentDTO?
    let egressHost: String?
    let displayTarget: String?
    let sandboxSummary: String?

    var isQuestion: Bool { toolName == "question.ask" }

    var summaryTitle: String {
        if let intent, !intent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return intent
        }
        if let target = displayTarget, !target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return target
        }
        if !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return description
        }
        return toolName
    }

    private var decodedQuestionArguments: QuestionArgumentsDTO? {
        guard isQuestion,
              let raw = input?.argumentsJSON,
              let data = raw.data(using: .utf8)
        else { return nil }
        do {
            return try JSONDecoder().decode(QuestionArgumentsDTO.self, from: data)
        } catch {
            dtoLogger.warning("Failed to decode question.ask argumentsJSON: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    var questionOptions: [String] {
        decodedQuestionArguments?.options ?? []
    }

    var questionPrompt: String {
        decodedQuestionArguments?.question ?? description
    }
}

struct ApprovalsResponseDTO: Sendable, Codable, Equatable {
    let approvals: [PermissionRequestDTO]
    let count: Int
}

struct ApprovalDecisionPayloadDTO: Sendable, Codable, Equatable {
    let approved: Bool
    let duration: String
    let surface: String
}

struct ApprovalHistoryEntryDTO: Sendable, Codable, Equatable, Identifiable {
    var id: String { "\(toolName)-\(decidedAt)-\(displayTarget ?? "")" }
    let toolName: String
    let allowed: Bool
    let duration: String
    let surface: String
    let displayTarget: String?
    let decidedAt: String
}

struct ApprovalHistoryResponseDTO: Sendable, Codable, Equatable {
    let entries: [ApprovalHistoryEntryDTO]
}

struct BriefingItemDTO: Sendable, Codable, Equatable, Identifiable {
    let id: UUID
    let kind: String?
    let severity: String?
    let sourceName: String?
    let title: String
    let summary: String
    let body: String?
    let createdAt: String?
    let dismissedAt: String?
}

struct BriefingsListResponseDTO: Sendable, Codable, Equatable {
    let briefings: [BriefingItemDTO]
    let unreadCount: Int
    let totalCount: Int
}

struct RunLogDTO: Sendable, Codable, Equatable, Identifiable {
    let id: UUID
    let jobID: UUID?
    let sessionID: UUID?
    let goalId: UUID?
    let kind: String
    let status: String
    let message: String
    let timestamp: String?
    let response: String?
    let totalTokens: Int?
    let durationMs: Int?

    var isActive: Bool {
        let lower = status.lowercased()
        return lower == "running" || lower == "pending" || lower == "streaming"
    }
}

struct RunsListResponseDTO: Sendable, Codable, Equatable {
    let runs: [RunLogDTO]
}

struct SchedulerJobDTO: Sendable, Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let schedule: String
    let prompt: String
    let enabled: Bool
    let runAt: Date?
    let expiresAt: Date?
    let firedAt: Date?
    let isMonitor: Bool
    let createdBy: String?
    let spaceID: UUID?
    let originSessionID: UUID?
    let watcherSource: String?
    let misfirePolicy: String?
    let pollAccount: String?
    let pollQuery: String?
    let lastSuccessfulRunEndedAt: Date?
    let monitorState: MonitorStateSummaryDTO?
    let createdAt: Date?
    let updatedAt: Date?

    var isOneOff: Bool { runAt != nil }
    var hasFiredOneOff: Bool { firedAt != nil }
    var hasCronTrigger: Bool { !schedule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var isWatcher: Bool { watcherSource != nil || pollAccount != nil || pollQuery != nil }

    private enum CodingKeys: String, CodingKey {
        case id, name, schedule, prompt, enabled, runAt, expiresAt, firedAt
        case isMonitor, createdBy, spaceID, originSessionID, watcherSource
        case misfirePolicy, pollAccount, pollQuery, lastSuccessfulRunEndedAt
        case monitorState, createdAt, updatedAt
        case spaceId, originSessionId
        case spaceIDSnake = "space_id"
        case originSessionIDSnake = "origin_session_id"
        case runAtSnake = "run_at"
        case expiresAtSnake = "expires_at"
        case firedAtSnake = "fired_at"
        case isMonitorSnake = "is_monitor"
        case createdBySnake = "created_by"
        case misfirePolicySnake = "misfire_policy"
    }

    init(
        id: UUID,
        name: String,
        schedule: String,
        prompt: String = "",
        enabled: Bool = true,
        runAt: Date? = nil,
        expiresAt: Date? = nil,
        firedAt: Date? = nil,
        isMonitor: Bool = false,
        createdBy: String? = "owner",
        spaceID: UUID? = nil,
        originSessionID: UUID? = nil,
        watcherSource: String? = nil,
        misfirePolicy: String? = nil,
        pollAccount: String? = nil,
        pollQuery: String? = nil,
        lastSuccessfulRunEndedAt: Date? = nil,
        monitorState: MonitorStateSummaryDTO? = nil,
        createdAt: Date? = nil,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.schedule = schedule
        self.prompt = prompt
        self.enabled = enabled
        self.runAt = runAt
        self.expiresAt = expiresAt
        self.firedAt = firedAt
        self.isMonitor = isMonitor
        self.createdBy = createdBy
        self.spaceID = spaceID
        self.originSessionID = originSessionID
        self.watcherSource = watcherSource
        self.misfirePolicy = misfirePolicy
        self.pollAccount = pollAccount
        self.pollQuery = pollQuery
        self.lastSuccessfulRunEndedAt = lastSuccessfulRunEndedAt
        self.monitorState = monitorState
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        schedule = try container.decodeIfPresent(String.self, forKey: .schedule) ?? ""
        prompt = try container.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        runAt = try container.decodeIfPresent(Date.self, forKey: .runAt)
            ?? container.decodeIfPresent(Date.self, forKey: .runAtSnake)
        expiresAt = try container.decodeIfPresent(Date.self, forKey: .expiresAt)
            ?? container.decodeIfPresent(Date.self, forKey: .expiresAtSnake)
        firedAt = try container.decodeIfPresent(Date.self, forKey: .firedAt)
            ?? container.decodeIfPresent(Date.self, forKey: .firedAtSnake)
        isMonitor = try container.decodeIfPresent(Bool.self, forKey: .isMonitor)
            ?? container.decodeIfPresent(Bool.self, forKey: .isMonitorSnake)
            ?? false
        createdBy = try container.decodeIfPresent(String.self, forKey: .createdBy)
            ?? container.decodeIfPresent(String.self, forKey: .createdBySnake)
        spaceID = try container.decodeIfPresent(UUID.self, forKey: .spaceID)
            ?? container.decodeIfPresent(UUID.self, forKey: .spaceId)
            ?? container.decodeIfPresent(UUID.self, forKey: .spaceIDSnake)
        originSessionID = try container.decodeIfPresent(UUID.self, forKey: .originSessionID)
            ?? container.decodeIfPresent(UUID.self, forKey: .originSessionId)
            ?? container.decodeIfPresent(UUID.self, forKey: .originSessionIDSnake)
        watcherSource = try container.decodeIfPresent(String.self, forKey: .watcherSource)
        misfirePolicy = try container.decodeIfPresent(String.self, forKey: .misfirePolicy)
            ?? container.decodeIfPresent(String.self, forKey: .misfirePolicySnake)
        pollAccount = try container.decodeIfPresent(String.self, forKey: .pollAccount)
        pollQuery = try container.decodeIfPresent(String.self, forKey: .pollQuery)
        lastSuccessfulRunEndedAt = try container.decodeIfPresent(Date.self, forKey: .lastSuccessfulRunEndedAt)
        monitorState = try container.decodeIfPresent(MonitorStateSummaryDTO.self, forKey: .monitorState)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(schedule, forKey: .schedule)
        try container.encode(prompt, forKey: .prompt)
        try container.encode(enabled, forKey: .enabled)
        try container.encodeIfPresent(runAt, forKey: .runAt)
        try container.encodeIfPresent(expiresAt, forKey: .expiresAt)
        try container.encodeIfPresent(firedAt, forKey: .firedAt)
        try container.encode(isMonitor, forKey: .isMonitor)
        try container.encodeIfPresent(createdBy, forKey: .createdBy)
        try container.encodeIfPresent(spaceID, forKey: .spaceID)
        try container.encodeIfPresent(originSessionID, forKey: .originSessionID)
        try container.encodeIfPresent(watcherSource, forKey: .watcherSource)
        try container.encodeIfPresent(misfirePolicy, forKey: .misfirePolicy)
        try container.encodeIfPresent(pollAccount, forKey: .pollAccount)
        try container.encodeIfPresent(pollQuery, forKey: .pollQuery)
        try container.encodeIfPresent(lastSuccessfulRunEndedAt, forKey: .lastSuccessfulRunEndedAt)
        try container.encodeIfPresent(monitorState, forKey: .monitorState)
        try container.encodeIfPresent(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(updatedAt, forKey: .updatedAt)
    }
}

struct SchedulerJobsResponseDTO: Sendable, Codable, Equatable {
    let jobs: [SchedulerJobDTO]
}

struct WaitConditionDTO: Sendable, Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let channel: String
    let expectedSender: String?
    let subjectOrKeyword: String?
    let emailAccount: String?
    let resumePrompt: String
    let timeoutPrompt: String?
    let status: String
    let expiresAt: String
    let originSessionId: String?
    let spaceId: String?
    let goalId: String?
    let matchedSummary: String?
    let resolvedAt: String?

    init(
        id: String,
        title: String,
        channel: String,
        expectedSender: String? = nil,
        subjectOrKeyword: String? = nil,
        emailAccount: String? = nil,
        resumePrompt: String,
        timeoutPrompt: String? = nil,
        status: String,
        expiresAt: String,
        originSessionId: String? = nil,
        spaceId: String? = nil,
        goalId: String? = nil,
        matchedSummary: String? = nil,
        resolvedAt: String? = nil
    ) {
        self.id = id
        self.title = title
        self.channel = channel
        self.expectedSender = expectedSender
        self.subjectOrKeyword = subjectOrKeyword
        self.emailAccount = emailAccount
        self.resumePrompt = resumePrompt
        self.timeoutPrompt = timeoutPrompt
        self.status = status
        self.expiresAt = expiresAt
        self.originSessionId = originSessionId
        self.spaceId = spaceId
        self.goalId = goalId
        self.matchedSummary = matchedSummary
        self.resolvedAt = resolvedAt
    }

    var isWaiting: Bool { status.lowercased() == "waiting" }
}

struct WaitListResponseDTO: Sendable, Codable, Equatable {
    let waits: [WaitConditionDTO]
}

struct SpaceSummaryDTO: Sendable, Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let summary: String
    let brief: String
    let status: String
    let colorToken: String
    let checklistDone: Int
    let checklistTotal: Int
    let sessionCount: Int
    let goalCount: Int
    let jobCount: Int
    let monitorCount: Int
    let createdAt: Date?
    let updatedAt: Date?

    init(
        id: UUID,
        name: String,
        summary: String,
        brief: String = "",
        status: String,
        colorToken: String,
        checklistDone: Int = 0,
        checklistTotal: Int = 0,
        sessionCount: Int,
        goalCount: Int,
        jobCount: Int,
        monitorCount: Int = 0,
        createdAt: Date? = nil,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.brief = brief
        self.status = status
        self.colorToken = colorToken
        self.checklistDone = checklistDone
        self.checklistTotal = checklistTotal
        self.sessionCount = sessionCount
        self.goalCount = goalCount
        self.jobCount = jobCount
        self.monitorCount = monitorCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
        brief = try container.decodeIfPresent(String.self, forKey: .brief) ?? ""
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? "active"
        colorToken = try container.decodeIfPresent(String.self, forKey: .colorToken) ?? "purple"
        checklistDone = try container.decodeIfPresent(Int.self, forKey: .checklistDone) ?? 0
        checklistTotal = try container.decodeIfPresent(Int.self, forKey: .checklistTotal) ?? 0
        sessionCount = try container.decodeIfPresent(Int.self, forKey: .sessionCount) ?? 0
        goalCount = try container.decodeIfPresent(Int.self, forKey: .goalCount) ?? 0
        jobCount = try container.decodeIfPresent(Int.self, forKey: .jobCount) ?? 0
        monitorCount = try container.decodeIfPresent(Int.self, forKey: .monitorCount) ?? 0
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
    }

    var isArchived: Bool { status.lowercased() == "archived" }
}

struct SpacesListResponseDTO: Sendable, Codable, Equatable {
    let spaces: [SpaceSummaryDTO]
    let count: Int
}

struct StagedFileDTO: Sendable, Codable, Equatable, Identifiable {
    var id: String { path }
    let path: String
    let originalPath: String?
    let modifiedAt: String?
    let summary: String?
}

struct StagedFilesResponseDTO: Sendable, Codable, Equatable {
    let files: [StagedFileDTO]
}

/// Real-time event emitted by `RuneWeaverWebSocketClient`.
enum WSIncomingEvent: Sendable, Equatable {
    case approvalsChanged
    case runsChanged
    case briefingsChanged
    case schedulerJobsChanged
    case waitsChanged
    case spacesChanged
    case goalsChanged
    case skillsChanged
    case healthUpdated
    case chat(WSChatStreamEvent)
    case connected
    case disconnected
}

extension WSIncomingEvent {
    static func parse(frameText: String) -> WSIncomingEvent? {
        struct Peek: Decodable { let type: String }
        guard let data = frameText.data(using: .utf8),
              let peek = try? JSONDecoder().decode(Peek.self, from: data)
        else { return nil }
        switch peek.type {
        case "approval", "approvals_changed", "approval_resolved":
            return .approvalsChanged
        case "run_started", "run_completed", "run_updated":
            return .runsChanged
        case "briefings_changed":
            return .briefingsChanged
        case "scheduler_jobs_changed":
            return .schedulerJobsChanged
        case "waits_changed":
            return .waitsChanged
        case "spaces_changed":
            return .spacesChanged
        case "goal_updated":
            return .goalsChanged
        case "skills_changed":
            return .skillsChanged
        case "health_updated":
            return .healthUpdated
        default:
            if let chatEvent = WSChatStreamEvent.parse(type: peek.type, data: data) {
                return .chat(chatEvent)
            }
            return nil
        }
    }
}
