// Rune Weaver Core — Agent-facing scheduler management seam and one-off date validation.

import Foundation

/// Errors raised by ``OneOffScheduleTimeValidation`` and ``SchedulerJobManaging``.
public enum SchedulerJobManagementError: Error, Sendable, Equatable, LocalizedError {
    /// A date, cron expression, or field failed validation.
    case invalidField(String)
    /// No job exists for the supplied identifier.
    case notFound(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidField(detail):
            detail
        case let .notFound(detail):
            "Unknown scheduled job '\(detail)'."
        }
    }
}

/// Fail-closed validation for one-off `runAt` and recurring `expiresAt` instants.
public enum OneOffScheduleTimeValidation: Sendable {
    /// Minimum lead time for a one-off check-in (60 seconds).
    public static let minimumLeadSeconds: TimeInterval = 60
    /// Maximum horizon for a one-off check-in (730 days / ~2 years).
    public static let maximumHorizonSeconds: TimeInterval = 730 * 24 * 60 * 60

    /// Validates a one-off `runAt` timestamp against `[now + 60s, now + 730d]`.
    public static func validateRunAt(_ date: Date, now: Date = Date()) throws {
        guard date.timeIntervalSince(now) >= minimumLeadSeconds else {
            throw SchedulerJobManagementError.invalidField(
                "runAt must be at least 60 seconds in the future"
            )
        }
        guard date.timeIntervalSince(now) <= maximumHorizonSeconds else {
            throw SchedulerJobManagementError.invalidField(
                "runAt must be at most 730 days in the future"
            )
        }
    }

    /// Validates an optional recurring `expiresAt` timestamp (must be in the future).
    public static func validateExpiresAt(_ date: Date, now: Date = Date()) throws {
        guard date > now else {
            throw SchedulerJobManagementError.invalidField(
                "expiresAt must be in the future"
            )
        }
    }

    /// Parses an ISO-8601 string (UTC/offset or local `YYYY-MM-DDTHH:MM[:SS]`).
    public static func parseISO8601Date(_ raw: String, timeZone: TimeZone = .current) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let parsed = SharedDateFormatters.isoWithFractionalSecondsDate(from: trimmed)
            ?? SharedDateFormatters.isoInternetTimeDate(from: trimmed)
        {
            return parsed
        }
        if let localSeconds = SharedDateFormatters.posixDate(
            from: trimmed,
            format: "yyyy-MM-dd'T'HH:mm:ss",
            timeZone: timeZone
        ) {
            return localSeconds
        }
        if let localMinutes = SharedDateFormatters.posixDate(
            from: trimmed,
            format: "yyyy-MM-dd'T'HH:mm",
            timeZone: timeZone
        ) {
            return localMinutes
        }
        return nil
    }
}

/// Read-only snapshot of one scheduled job or one-off check-in for tool output.
public struct SchedulerJobSummary: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let name: String
    public let schedule: String
    public let runAt: Date?
    public let expiresAt: Date?
    public let firedAt: Date?
    public let prompt: String
    public let enabled: Bool
    public let misfirePolicy: SchedulerMisfirePolicy
    public let createdBy: SchedulerJobCreator
    public let originSessionID: UUID?
    public let spaceID: UUID?
    public let isMonitor: Bool
    public let nextFireAt: Date?
    public let lastSuccessfulRunEndedAt: Date?
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: UUID,
        name: String,
        schedule: String,
        runAt: Date? = nil,
        expiresAt: Date? = nil,
        firedAt: Date? = nil,
        prompt: String,
        enabled: Bool,
        misfirePolicy: SchedulerMisfirePolicy,
        createdBy: SchedulerJobCreator = .owner,
        originSessionID: UUID? = nil,
        spaceID: UUID? = nil,
        isMonitor: Bool = false,
        nextFireAt: Date? = nil,
        lastSuccessfulRunEndedAt: Date? = nil,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.name = name
        self.schedule = schedule
        self.runAt = runAt
        self.expiresAt = expiresAt
        self.firedAt = firedAt
        self.prompt = prompt
        self.enabled = enabled
        self.misfirePolicy = misfirePolicy
        self.createdBy = createdBy
        self.originSessionID = originSessionID
        self.spaceID = spaceID
        self.isMonitor = isMonitor
        self.nextFireAt = nextFireAt
        self.lastSuccessfulRunEndedAt = lastSuccessfulRunEndedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Draft payload creating a recurring job or one-off check-in through ``SchedulerJobManaging``.
public struct SchedulerJobCreateDraft: Sendable, Equatable {
    public let name: String
    public let prompt: String
    public let schedule: String?
    public let runAt: Date?
    public let expiresAt: Date?
    public let misfirePolicy: SchedulerMisfirePolicy?
    public let originSessionID: UUID?
    public let spaceID: UUID?
    public let isMonitor: Bool
    public let createdBy: SchedulerJobCreator

    public init(
        name: String,
        prompt: String,
        schedule: String? = nil,
        runAt: Date? = nil,
        expiresAt: Date? = nil,
        misfirePolicy: SchedulerMisfirePolicy? = nil,
        originSessionID: UUID? = nil,
        spaceID: UUID? = nil,
        isMonitor: Bool = false,
        createdBy: SchedulerJobCreator = .agent
    ) {
        self.name = name
        self.prompt = prompt
        self.schedule = schedule
        self.runAt = runAt
        self.expiresAt = expiresAt
        self.misfirePolicy = misfirePolicy
        self.originSessionID = originSessionID
        self.spaceID = spaceID
        self.isMonitor = isMonitor
        self.createdBy = createdBy
    }
}

/// Partial update payload mutating an existing job through ``SchedulerJobManaging``.
public struct SchedulerJobUpdateDraft: Sendable, Equatable {
    public let name: String?
    public let prompt: String?
    public let schedule: String?
    public let runAt: Date?
    public let clearRunAt: Bool
    public let expiresAt: Date?
    public let clearExpiresAt: Bool
    public let enabled: Bool?
    public let misfirePolicy: SchedulerMisfirePolicy?
    public let spaceID: UUID?
    public let isMonitor: Bool?

    public init(
        name: String? = nil,
        prompt: String? = nil,
        schedule: String? = nil,
        runAt: Date? = nil,
        clearRunAt: Bool = false,
        expiresAt: Date? = nil,
        clearExpiresAt: Bool = false,
        enabled: Bool? = nil,
        misfirePolicy: SchedulerMisfirePolicy? = nil,
        spaceID: UUID? = nil,
        isMonitor: Bool? = nil
    ) {
        self.name = name
        self.prompt = prompt
        self.schedule = schedule
        self.runAt = runAt
        self.clearRunAt = clearRunAt
        self.expiresAt = expiresAt
        self.clearExpiresAt = clearExpiresAt
        self.enabled = enabled
        self.misfirePolicy = misfirePolicy
        self.spaceID = spaceID
        self.isMonitor = isMonitor
    }
}

/// Narrow seam allowing `RuneWeaverTools` to manage scheduler jobs without depending on `RuneWeaverServer`.
public protocol SchedulerJobManaging: Sendable {
    func listJobs(includeDisabled: Bool, spaceID: UUID?) async -> [SchedulerJobSummary]
    func createJob(_ draft: SchedulerJobCreateDraft) async throws -> SchedulerJobSummary
    func updateJob(id: UUID, _ draft: SchedulerJobUpdateDraft) async throws -> SchedulerJobSummary
    func deleteJob(id: UUID) async throws -> Bool
}
