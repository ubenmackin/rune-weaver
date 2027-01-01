// Rune Weaver iOS — Wire DTOs for Work Hub (Spaces, Goals, Schedules/Monitors, Playbooks).

import Foundation

// MARK: - Monitor Summary

struct MonitorStateSummaryDTO: Sendable, Codable, Equatable {
    let lastCheckedAt: Date?
    let lastChangedAt: Date?
    let lastSummary: String?
    let consecutiveUnchanged: Int
    let consecutiveErrors: Int

    init(
        lastCheckedAt: Date? = nil,
        lastChangedAt: Date? = nil,
        lastSummary: String? = nil,
        consecutiveUnchanged: Int = 0,
        consecutiveErrors: Int = 0
    ) {
        self.lastCheckedAt = lastCheckedAt
        self.lastChangedAt = lastChangedAt
        self.lastSummary = lastSummary
        self.consecutiveUnchanged = consecutiveUnchanged
        self.consecutiveErrors = consecutiveErrors
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lastCheckedAt = try container.decodeIfPresent(Date.self, forKey: .lastCheckedAt)
        lastChangedAt = try container.decodeIfPresent(Date.self, forKey: .lastChangedAt)
        lastSummary = try container.decodeIfPresent(String.self, forKey: .lastSummary)
        consecutiveUnchanged = try container.decodeIfPresent(Int.self, forKey: .consecutiveUnchanged) ?? 0
        consecutiveErrors = try container.decodeIfPresent(Int.self, forKey: .consecutiveErrors) ?? 0
    }
}

// MARK: - Spaces

struct SpaceItemDTO: Sendable, Codable, Equatable, Identifiable {
    let id: UUID
    let spaceId: UUID
    let kind: String
    let title: String
    let body: String
    let isDone: Bool
    let sortOrder: Int
    let createdAt: Date?
    let updatedAt: Date?

    init(
        id: UUID,
        spaceId: UUID,
        kind: String,
        title: String,
        body: String = "",
        isDone: Bool = false,
        sortOrder: Int = 0,
        createdAt: Date? = nil,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.spaceId = spaceId
        self.kind = kind
        self.title = title
        self.body = body
        self.isDone = isDone
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        spaceId = try container.decode(UUID.self, forKey: .spaceId)
        kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? "note"
        title = try container.decode(String.self, forKey: .title)
        body = try container.decodeIfPresent(String.self, forKey: .body) ?? ""
        isDone = try container.decodeIfPresent(Bool.self, forKey: .isDone) ?? false
        sortOrder = try container.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
    }

    var isLink: Bool { kind.lowercased() == "link" }
    var isChecklist: Bool { kind.lowercased() == "checklist" }
}

struct SpaceLinkedJobDTO: Sendable, Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let schedule: String
    let runAt: Date?
    let firedAt: Date?
    let enabled: Bool
    let createdBy: String
    let isMonitor: Bool
    let monitorState: MonitorStateSummaryDTO?

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        schedule = try container.decodeIfPresent(String.self, forKey: .schedule) ?? ""
        runAt = try container.decodeIfPresent(Date.self, forKey: .runAt)
        firedAt = try container.decodeIfPresent(Date.self, forKey: .firedAt)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        createdBy = try container.decodeIfPresent(String.self, forKey: .createdBy) ?? "owner"
        isMonitor = try container.decodeIfPresent(Bool.self, forKey: .isMonitor) ?? false
        monitorState = try container.decodeIfPresent(MonitorStateSummaryDTO.self, forKey: .monitorState)
    }
}

struct SpaceDetailDTO: Sendable, Codable, Equatable {
    let space: SpaceSummaryDTO
    let items: [SpaceItemDTO]
    let sessions: [SessionSummaryDTO]
    let goals: [GoalDTO]
    let jobs: [SpaceLinkedJobDTO]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        space = try container.decode(SpaceSummaryDTO.self, forKey: .space)
        items = try container.decodeIfPresent([SpaceItemDTO].self, forKey: .items) ?? []
        sessions = try container.decodeIfPresent([SessionSummaryDTO].self, forKey: .sessions) ?? []
        goals = try container.decodeIfPresent([GoalDTO].self, forKey: .goals) ?? []
        jobs = try container.decodeIfPresent([SpaceLinkedJobDTO].self, forKey: .jobs) ?? []
    }
}

struct CreateSpaceRequestDTO: Sendable, Encodable, Equatable {
    let name: String
    let summary: String?
    let brief: String?
    let colorToken: String?
}

struct UpdateSpaceRequestDTO: Sendable, Encodable, Equatable {
    var name: String?
    var summary: String?
    var brief: String?
    var status: String?
    var colorToken: String?
}

struct CreateSpaceItemRequestDTO: Sendable, Encodable, Equatable {
    let kind: String
    let title: String
    let body: String?
    let isDone: Bool?
}

// MARK: - Goals

struct GoalProgressDTO: Sendable, Codable, Equatable {
    let done: Int
    let total: Int

    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(done) / Double(total)))
    }
}

struct GoalDTO: Sendable, Codable, Equatable, Identifiable {
    let id: UUID
    let title: String
    let statement: String
    let status: String
    let progress: GoalProgressDTO
    let stepIntervalMinutes: Int
    let nextDueAt: Date?
    let originSessionId: UUID?
    let spaceId: UUID?
    let createdAt: Date?
    let updatedAt: Date?
    let isPlanning: Bool

    init(
        id: UUID,
        title: String,
        statement: String,
        status: String,
        progress: GoalProgressDTO = GoalProgressDTO(done: 0, total: 0),
        stepIntervalMinutes: Int = 60,
        nextDueAt: Date? = nil,
        originSessionId: UUID? = nil,
        spaceId: UUID? = nil,
        createdAt: Date? = nil,
        updatedAt: Date? = nil,
        isPlanning: Bool = false
    ) {
        self.id = id
        self.title = title
        self.statement = statement
        self.status = status
        self.progress = progress
        self.stepIntervalMinutes = stepIntervalMinutes
        self.nextDueAt = nextDueAt
        self.originSessionId = originSessionId
        self.spaceId = spaceId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isPlanning = isPlanning
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        statement = try container.decodeIfPresent(String.self, forKey: .statement) ?? ""
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? "active"
        progress = try container.decodeIfPresent(GoalProgressDTO.self, forKey: .progress) ?? GoalProgressDTO(done: 0, total: 0)
        stepIntervalMinutes = try container.decodeIfPresent(Int.self, forKey: .stepIntervalMinutes) ?? 60
        nextDueAt = try container.decodeIfPresent(Date.self, forKey: .nextDueAt)
        originSessionId = try container.decodeIfPresent(UUID.self, forKey: .originSessionId)
        spaceId = try container.decodeIfPresent(UUID.self, forKey: .spaceId)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        isPlanning = try container.decodeIfPresent(Bool.self, forKey: .isPlanning) ?? false
    }

    var normalizedStatus: String { status.lowercased() }
}

struct GoalStepDTO: Sendable, Codable, Equatable, Identifiable {
    let id: UUID
    let goalId: UUID
    let ordinal: Int
    let title: String
    let status: String
    let notes: String?
    let lastRunId: UUID?
    let createdAt: Date?
    let updatedAt: Date?
}

struct GoalTriggerDTO: Sendable, Codable, Equatable, Identifiable {
    let id: UUID
    let goalId: UUID
    let eventKind: String
    let pattern: String?
    let cooldownMinutes: Int
    let lastFiredAt: Date?
    let createdAt: Date?
}

struct GoalEventDTO: Sendable, Codable, Equatable, Identifiable {
    let id: Int64
    let goalId: UUID
    let kind: String
    let message: String
    let createdAt: Date?
}

struct GoalDetailDTO: Sendable, Codable, Equatable {
    let goal: GoalDTO
    let steps: [GoalStepDTO]
    let triggers: [GoalTriggerDTO]
    let events: [GoalEventDTO]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        goal = try container.decode(GoalDTO.self, forKey: .goal)
        steps = try container.decodeIfPresent([GoalStepDTO].self, forKey: .steps) ?? []
        triggers = try container.decodeIfPresent([GoalTriggerDTO].self, forKey: .triggers) ?? []
        events = try container.decodeIfPresent([GoalEventDTO].self, forKey: .events) ?? []
    }
}

struct GoalsListResponseDTO: Sendable, Codable, Equatable {
    let goals: [GoalDTO]
    let count: Int
}

struct GoalCreateRequestDTO: Sendable, Encodable, Equatable {
    let title: String
    let statement: String
    let stepIntervalMinutes: Int?
    let spaceId: UUID?
}

struct GoalPatchRequestDTO: Sendable, Encodable, Equatable {
    var status: String?
    var title: String?
    var statement: String?
    var stepIntervalMinutes: Int?
    var spaceId: UUID?
    var clearSpace: Bool?
}

struct GoalStepPatchRequestDTO: Sendable, Encodable, Equatable {
    let status: String
    let note: String?
}

struct GoalAdvanceResponseDTO: Sendable, Codable, Equatable {
    let runID: UUID
    let sessionID: UUID
    let goalId: UUID
}

// MARK: - Schedules Create / Update

struct NewSchedulerJobDTO: Sendable, Encodable, Equatable {
    let name: String
    let schedule: String
    let prompt: String
    var enabled: Bool?
    var runAt: Date?
    var spaceID: UUID?
    var isMonitor: Bool?
}

struct UpdateSchedulerJobDTO: Sendable, Encodable, Equatable {
    var name: String?
    var schedule: String?
    var prompt: String?
    var enabled: Bool?
    var runAt: Date?
    var clearRunAt: Bool?
    var spaceID: UUID?
    var isMonitor: Bool?
}

// MARK: - Playbooks (SKILL.md)

struct SkillSummaryDTO: Sendable, Codable, Equatable, Identifiable {
    var id: String { slug }
    let slug: String
    let name: String
    let description: String
    let enabled: Bool
    let source: String
    let updatedAt: String
}

struct SkillDocumentDTO: Sendable, Codable, Equatable, Identifiable {
    var id: String { slug }
    let slug: String
    let name: String
    let description: String
    let enabled: Bool
    let source: String
    let updatedAt: String
    let body: String
}

struct SkillListResponseDTO: Sendable, Codable, Equatable {
    let skills: [SkillSummaryDTO]
}

struct CreateSkillRequestDTO: Sendable, Encodable, Equatable {
    var slug: String?
    let name: String
    var description: String?
    let body: String
    var enabled: Bool?
}

struct UpdateSkillRequestDTO: Sendable, Encodable, Equatable {
    var name: String?
    var description: String?
    var body: String?
    var enabled: Bool?
}
