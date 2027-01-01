// Rune Weaver iOS — Wire DTOs matching RuneWeaverServer JSON contracts.

import Foundation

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

    var questionOptions: [String] {
        guard isQuestion,
              let raw = input?.argumentsJSON,
              let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let options = obj["options"] as? [String]
        else { return [] }
        return options
    }

    var questionPrompt: String {
        guard isQuestion,
              let raw = input?.argumentsJSON,
              let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = obj["question"] as? String
        else { return description }
        return text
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
    let runAt: String?
    let firedAt: String?
    let enabled: Bool
    let isMonitor: Bool?
    let createdBy: String?
    let spaceId: UUID?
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
    let resumePrompt: String
    let status: String
    let expiresAt: String
    let originSessionId: String?
    let matchedSummary: String?
}

struct WaitListResponseDTO: Sendable, Codable, Equatable {
    let waits: [WaitConditionDTO]
}

struct SpaceSummaryDTO: Sendable, Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let summary: String
    let status: String
    let colorToken: String
    let sessionCount: Int
    let goalCount: Int
    let jobCount: Int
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

/// Real-time refresh signal emitted by `RuneWeaverWebSocketClient`.
enum WSIncomingEvent: Sendable, Equatable {
    case approvalsChanged
    case runsChanged
    case briefingsChanged
    case schedulerJobsChanged
    case waitsChanged
    case spacesChanged
    case healthUpdated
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
        case "health_updated":
            return .healthUpdated
        default:
            return nil
        }
    }
}
