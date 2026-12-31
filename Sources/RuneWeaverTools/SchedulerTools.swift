// Rune Weaver Tools — Agent-facing scheduler tools for one-off check-ins and bounded cron jobs.

import Foundation
import RuneWeaverCore

/// Suite constructor for `scheduler.list`, `scheduler.create`, `scheduler.update`, and `scheduler.delete`.
public enum SchedulerTools {
    /// Tool names in canonical registration order.
    public static let toolNames: [String] = [
        "scheduler.list",
        "scheduler.create",
        "scheduler.update",
        "scheduler.delete"
    ]

    /// Builds all scheduler tools wired to the provided manager seam.
    public static func makeTools(
        manager: any SchedulerJobManaging,
        sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)? = nil
    ) -> [any Tool] {
        [
            SchedulerListTool(manager: manager),
            SchedulerCreateTool(manager: manager, sessionSpaceResolver: sessionSpaceResolver),
            SchedulerUpdateTool(manager: manager),
            SchedulerDeleteTool(manager: manager)
        ]
    }
}

// MARK: - Shared Formatting & Encoding

private enum SchedulerToolEncoding {
    static func encode(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    static func parseOptionalUUID(_ raw: String?, field: String) throws -> UUID? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let uuid = UUID(uuidString: trimmed) else {
            throw SchedulerJobManagementError.invalidField("\(field) must be a valid UUID")
        }
        return uuid
    }

    static func parseRequiredUUID(_ raw: String, field: String) throws -> UUID {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let uuid = UUID(uuidString: trimmed) else {
            throw SchedulerJobManagementError.invalidField("\(field) must be a valid UUID")
        }
        return uuid
    }

    static func parseOptionalDate(_ raw: String?, field: String) throws -> Date? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let parsed = OneOffScheduleTimeValidation.parseISO8601Date(trimmed) else {
            throw SchedulerJobManagementError.invalidField(
                "\(field) must be an ISO-8601 datetime (e.g. 2027-06-02T06:45:00-07:00 or 2027-06-02T06:45)"
            )
        }
        return parsed
    }

    static func parseOptionalPolicy(_ raw: String?) throws -> SchedulerMisfirePolicy? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let policy = SchedulerMisfirePolicy.parseStrict(trimmed) else {
            throw SchedulerJobManagementError.invalidField("misfirePolicy must be 'catch_up' or 'strict'")
        }
        return policy
    }

    static func snippet(_ text: String, maxChars: Int = 120) -> String {
        let collapsed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.count > maxChars ? String(collapsed.prefix(maxChars)) + "…" : collapsed
    }
}

private struct SchedulerListEnvelope: Encodable {
    let count: Int
    let jobs: [SchedulerJobSummary]
}

// MARK: - scheduler.list

/// Lists scheduled jobs and upcoming one-off check-ins.
public struct SchedulerListTool: Tool, Sendable {
    public let name = "scheduler.list"
    public let description =
        "Lists scheduled recurring jobs and one-off check-ins with their fire times, status, and creator. "
            + "Use to check what future reminders or routines are already planned before creating duplicates."
    public let inputSchema = JSONSchema(
        rawValue: #"{"type":"object","properties":{"#
            + #""includeDisabled":{"type":"boolean","description":"Include disabled or already-fired jobs (default false)"},"#
            + #""spaceId":{"type":"string","description":"Optional Space UUID to filter jobs"}},"#
            + #""required":[],"additionalProperties":false}"#
    )
    public let permissionLevel = PermissionLevel.readOnly

    private let manager: any SchedulerJobManaging
    private let sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)?

    public init(
        manager: any SchedulerJobManaging,
        sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)? = nil
    ) {
        self.manager = manager
        self.sessionSpaceResolver = sessionSpaceResolver
    }

    private struct Args: Decodable {
        let includeDisabled: Bool?
        let spaceId: String?
    }

    public func execute(input: ToolInput, context _: ToolContext) async throws -> ToolOutput {
        let args: Args
        do {
            let data = input.argumentsJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? Data("{}".utf8)
                : Data(input.argumentsJSON.utf8)
            args = try JSONDecoder().decode(Args.self, from: data)
        } catch {
            return .failure("Invalid scheduler.list arguments: expected optional includeDisabled and spaceId.", callID: input.callID)
        }
        let spaceID: UUID?
        do {
            spaceID = try SchedulerToolEncoding.parseOptionalUUID(args.spaceId, field: "spaceId")
        } catch {
            return .failure(error.localizedDescription, callID: input.callID)
        }
        let jobs = await manager.listJobs(includeDisabled: args.includeDisabled ?? false, spaceID: spaceID)
        let encoded = try SchedulerToolEncoding.encode(SchedulerListEnvelope(count: jobs.count, jobs: jobs))
        return .success(encoded, callID: input.callID)
    }
}

// MARK: - scheduler.create

/// Creates an approval-gated one-off check-in (`runAt`) or bounded recurring cron job (`schedule`).
public struct SchedulerCreateTool: Tool, Sendable {
    public let name = "scheduler.create"
    public let description =
        "Proposes a scheduled job that wakes the agent up for a full turn later. "
            + "ALWAYS use this tool (with runAt ISO-8601 datetime) whenever the user asks YOU/the agent to "
            + "remind them, check in, wake up, follow up, poke them, or take action on a future date/time "
            + "(e.g. 'remind me 7 days before June 9 to book Lightning Lanes'). "
            + "Pass schedule (5-field cron) with optional expiresAt for recurring jobs. "
            + "Do NOT use reminders.create for agent-driven reminders or check-ins — reminders.create only adds a passive item to Apple Reminders. "
            + "One-off check-ins auto-disable after firing and default misfirePolicy to catch_up so sleep never drops a check-in. "
            + "Set isMonitor: true on recurring schedules to make a stateful monitor that stays silent when unchanged and notifies only on change. "
            + "If spaceId is omitted while chatting inside a Space, the job automatically inherits that Space."
    public let inputSchema = JSONSchema(
        rawValue: #"{"type":"object","properties":{"#
            + #""name":{"type":"string","description":"Concise human-readable title (e.g. 'Book Disney Lightning Lanes')"},"#
            + #""prompt":{"type":"string","description":"Actionable instructions the agent executes when woken up"},"#
            + #""runAt":{"type":"string","description":"ISO-8601 datetime for a one-off check-in (mutually exclusive with schedule)"},"#
            + #""schedule":{"type":"string","description":"5-field cron expression for recurring runs (mutually exclusive with runAt)"},"#
            + #""expiresAt":{"type":"string","description":"Optional ISO-8601 end date for recurring jobs"},"#
            + #""misfirePolicy":{"type":"string","enum":["catch_up","strict"],"description":"Behavior if Mac slept past fire time"},"#
            + #""isMonitor":{"type":"boolean","description":"Make recurring schedule a stateful monitor (silent when unchanged, notifies on change)"},"#
            + #""spaceId":{"type":"string","description":"Optional Space UUID to associate with this check-in"}},"#
            + #""required":["name","prompt"],"additionalProperties":false}"#
    )
    public let permissionLevel = PermissionLevel.requiresApproval

    private let manager: any SchedulerJobManaging
    private let sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)?

    public init(
        manager: any SchedulerJobManaging,
        sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)? = nil
    ) {
        self.manager = manager
        self.sessionSpaceResolver = sessionSpaceResolver
    }

    private struct Args: Decodable {
        let name: String
        let prompt: String
        let runAt: String?
        let schedule: String?
        let expiresAt: String?
        let misfirePolicy: String?
        let isMonitor: Bool?
        let spaceId: String?
    }

    public func execute(input: ToolInput, context: ToolContext) async throws -> ToolOutput {
        let args: Args
        do {
            args = try JSONDecoder().decode(Args.self, from: Data(input.argumentsJSON.utf8))
        } catch {
            return .failure("Invalid scheduler.create arguments: expected name, prompt, and runAt or schedule.", callID: input.callID)
        }
        let draft: SchedulerJobCreateDraft
        do {
            let inheritedSpaceID: UUID? = if args.spaceId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                await sessionSpaceResolver?(context.conversationID)
            } else {
                nil
            }
            draft = try Self.validateDraft(args, originSessionID: context.conversationID, inheritedSpaceID: inheritedSpaceID)
        } catch {
            return .failure(error.localizedDescription, callID: input.callID)
        }
        if context.dryRun {
            return .success(Self.dryRunPreview(for: draft), callID: input.callID)
        }
        do {
            let created = try await manager.createJob(draft)
            let encoded = try SchedulerToolEncoding.encode(created)
            return .success(encoded, callID: input.callID)
        } catch {
            return .failure("Could not create scheduled job: \(error.localizedDescription)", callID: input.callID)
        }
    }

    private static func validateDraft(_ args: Args, originSessionID: UUID, inheritedSpaceID: UUID? = nil) throws -> SchedulerJobCreateDraft {
        let name = args.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = args.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !prompt.isEmpty else {
            throw SchedulerJobManagementError.invalidField("name and prompt must not be empty")
        }
        let runAt = try SchedulerToolEncoding.parseOptionalDate(args.runAt, field: "runAt")
        let expiresAt = try SchedulerToolEncoding.parseOptionalDate(args.expiresAt, field: "expiresAt")
        let scheduleTrimmed = args.schedule?.trimmingCharacters(in: .whitespacesAndNewlines)
        let schedule = (scheduleTrimmed?.isEmpty == false) ? scheduleTrimmed : nil
        let policy = try SchedulerToolEncoding.parseOptionalPolicy(args.misfirePolicy)
        let isMonitor = args.isMonitor ?? false
        let spaceID = try SchedulerToolEncoding.parseOptionalUUID(args.spaceId, field: "spaceId") ?? inheritedSpaceID

        guard (runAt != nil) != (schedule != nil) else {
            throw SchedulerJobManagementError.invalidField("Provide exactly one of runAt (one-off) or schedule (cron).")
        }
        if let runAt {
            guard expiresAt == nil else {
                throw SchedulerJobManagementError.invalidField("expiresAt is only valid for recurring cron schedules.")
            }
            guard !isMonitor else {
                throw SchedulerJobManagementError.invalidField("isMonitor is only valid for recurring schedules.")
            }
            try OneOffScheduleTimeValidation.validateRunAt(runAt)
        } else if let schedule {
            _ = try CronSchedule.parse(schedule)
            if let expiresAt {
                try OneOffScheduleTimeValidation.validateExpiresAt(expiresAt)
            }
        }
        return SchedulerJobCreateDraft(
            name: name,
            prompt: prompt,
            schedule: schedule,
            runAt: runAt,
            expiresAt: expiresAt,
            misfirePolicy: policy ?? (runAt != nil ? .catchUp : .strict),
            originSessionID: originSessionID,
            spaceID: spaceID,
            isMonitor: isMonitor,
            createdBy: .agent
        )
    }

    private static func dryRunPreview(for draft: SchedulerJobCreateDraft) -> String {
        let triggerText = if let runAt = draft.runAt {
            "one-off check-in at \(ScheduledSendFireTimeText.describe(runAt))"
        } else if let schedule = draft.schedule {
            if let expiresAt = draft.expiresAt {
                "recurring cron '\(schedule)' ending \(ScheduledSendFireTimeText.describe(expiresAt))"
            } else {
                "recurring cron '\(schedule)'"
            }
        } else {
            "unscheduled"
        }
        return "Dry run: would create '\(draft.name)' (\(triggerText)). "
            + "Action: \(SchedulerToolEncoding.snippet(draft.prompt))"
    }
}

// MARK: - scheduler.update

/// Updates, reschedules, enables, or disables an existing scheduled job.
public struct SchedulerUpdateTool: Tool, Sendable {
    public let name = "scheduler.update"
    public let description =
        "Updates an existing scheduled job or one-off check-in (reschedule, edit prompt, or enable/disable)."
    public let inputSchema = JSONSchema(
        rawValue: #"{"type":"object","properties":{"#
            + #""jobId":{"type":"string","description":"UUID of the job to update"},"#
            + #""name":{"type":"string","description":"New job name"},"#
            + #""prompt":{"type":"string","description":"New prompt instructions"},"#
            + #""runAt":{"type":"string","description":"New ISO-8601 one-off fire time"},"#
            + #""schedule":{"type":"string","description":"New 5-field cron expression"},"#
            + #""expiresAt":{"type":"string","description":"New ISO-8601 end date for recurring jobs"},"#
            + #""enabled":{"type":"boolean","description":"Enable or disable the job"},"#
            + #""isMonitor":{"type":"boolean","description":"Toggle stateful monitor mode on recurring schedules"},"#
            + #""misfirePolicy":{"type":"string","enum":["catch_up","strict"],"description":"Behavior if Mac slept past fire time"}},"#
            + #""required":["jobId"],"additionalProperties":false}"#
    )
    public let permissionLevel = PermissionLevel.requiresApproval

    private let manager: any SchedulerJobManaging
    private let sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)?

    public init(
        manager: any SchedulerJobManaging,
        sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)? = nil
    ) {
        self.manager = manager
        self.sessionSpaceResolver = sessionSpaceResolver
    }

    private struct Args: Decodable {
        let jobId: String
        let name: String?
        let prompt: String?
        let runAt: String?
        let schedule: String?
        let expiresAt: String?
        let enabled: Bool?
        let isMonitor: Bool?
        let misfirePolicy: String?
    }

    public func execute(input: ToolInput, context: ToolContext) async throws -> ToolOutput {
        let args: Args
        do {
            args = try JSONDecoder().decode(Args.self, from: Data(input.argumentsJSON.utf8))
        } catch {
            return .failure("Invalid scheduler.update arguments: expected jobId and at least one field to update.", callID: input.callID)
        }
        let jobID: UUID
        let draft: SchedulerJobUpdateDraft
        do {
            jobID = try SchedulerToolEncoding.parseRequiredUUID(args.jobId, field: "jobId")
            let runAt = try SchedulerToolEncoding.parseOptionalDate(args.runAt, field: "runAt")
            if let runAt {
                try OneOffScheduleTimeValidation.validateRunAt(runAt)
            }
            let expiresAt = try SchedulerToolEncoding.parseOptionalDate(args.expiresAt, field: "expiresAt")
            if let expiresAt {
                try OneOffScheduleTimeValidation.validateExpiresAt(expiresAt)
            }
            let scheduleTrimmed = args.schedule?.trimmingCharacters(in: .whitespacesAndNewlines)
            let schedule = (scheduleTrimmed?.isEmpty == false) ? scheduleTrimmed : nil
            if let schedule {
                _ = try CronSchedule.parse(schedule)
            }
            if args.isMonitor == true, runAt != nil {
                throw SchedulerJobManagementError.invalidField("isMonitor is only valid for recurring schedules.")
            }
            let policy = try SchedulerToolEncoding.parseOptionalPolicy(args.misfirePolicy)
            draft = SchedulerJobUpdateDraft(
                name: args.name?.trimmingCharacters(in: .whitespacesAndNewlines),
                prompt: args.prompt?.trimmingCharacters(in: .whitespacesAndNewlines),
                schedule: schedule,
                runAt: runAt,
                expiresAt: expiresAt,
                enabled: args.enabled,
                misfirePolicy: policy,
                isMonitor: args.isMonitor
            )
        } catch {
            return .failure(error.localizedDescription, callID: input.callID)
        }
        if context.dryRun {
            return .success("Dry run: would update scheduled job \(jobID.uuidString).", callID: input.callID)
        }
        do {
            let updated = try await manager.updateJob(id: jobID, draft)
            let encoded = try SchedulerToolEncoding.encode(updated)
            return .success(encoded, callID: input.callID)
        } catch {
            return .failure("Could not update scheduled job: \(error.localizedDescription)", callID: input.callID)
        }
    }
}

// MARK: - scheduler.delete

/// Deletes a scheduled job or cancels a one-off check-in by UUID.
public struct SchedulerDeleteTool: Tool, Sendable {
    public let name = "scheduler.delete"
    public let description = "Deletes a scheduled job or cancels an upcoming one-off check-in by UUID."
    public let inputSchema = JSONSchema(
        rawValue: #"{"type":"object","properties":{"#
            + #""jobId":{"type":"string","description":"UUID of the job to delete"}},"#
            + #""required":["jobId"],"additionalProperties":false}"#
    )
    public let permissionLevel = PermissionLevel.requiresApproval

    private let manager: any SchedulerJobManaging
    private let sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)?

    public init(
        manager: any SchedulerJobManaging,
        sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)? = nil
    ) {
        self.manager = manager
        self.sessionSpaceResolver = sessionSpaceResolver
    }

    private struct Args: Decodable {
        let jobId: String
    }

    public func execute(input: ToolInput, context: ToolContext) async throws -> ToolOutput {
        let args: Args
        do {
            args = try JSONDecoder().decode(Args.self, from: Data(input.argumentsJSON.utf8))
        } catch {
            return .failure("Invalid scheduler.delete arguments: expected jobId.", callID: input.callID)
        }
        let jobID: UUID
        do {
            jobID = try SchedulerToolEncoding.parseRequiredUUID(args.jobId, field: "jobId")
        } catch {
            return .failure(error.localizedDescription, callID: input.callID)
        }
        if context.dryRun {
            return .success("Dry run: would delete scheduled job \(jobID.uuidString).", callID: input.callID)
        }
        do {
            let removed = try await manager.deleteJob(id: jobID)
            guard removed else {
                return .failure("Unknown scheduled job '\(jobID.uuidString)'.", callID: input.callID)
            }
            return .success("Deleted scheduled job \(jobID.uuidString).", callID: input.callID)
        } catch {
            return .failure("Could not delete scheduled job: \(error.localizedDescription)", callID: input.callID)
        }
    }
}
