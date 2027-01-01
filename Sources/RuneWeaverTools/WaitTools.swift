// Rune Weaver Tools — Async wait-for-reply coordination tools.

import Foundation
import RuneWeaverCore

/// Factory producing `workflow.*` async wait-for-reply tools.
public enum WaitTools {
    public static let waitForReplyToolName = "workflow.wait_for_reply"
    public static let listWaitsToolName = "workflow.list_waits"
    public static let cancelWaitToolName = "workflow.cancel_wait"

    public static func makeTools(
        manager: any WaitConditionManaging,
        sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)? = nil
    ) -> [any Tool] {
        [
            WorkflowWaitForReplyTool(manager: manager, sessionSpaceResolver: sessionSpaceResolver),
            WorkflowListWaitsTool(manager: manager),
            WorkflowCancelWaitTool(manager: manager)
        ]
    }
}

/// Arms a durable wait-for-reply condition monitoring Email and/or Apple Messages.
public struct WorkflowWaitForReplyTool: Tool, Sendable {
    public let name = WaitTools.waitForReplyToolName
    public let description = "Arm an async wait-for-reply workflow that monitors inbound Email and/or Messages "
        + "for a matching reply and resumes automatically with context when the reply lands or the deadline expires. "
        + "Always requires owner approval."
    public let inputSchema = JSONSchema(rawValue: #"""
    {
      "type": "object",
      "properties": {
        "title": { "type": "string", "description": "Short label describing what we are waiting on." },
        "channel": { "type": "string", "enum": ["email", "messages", "any"], "description": "Channel to monitor." },
        "expectedSender": { "type": "string", "description": "Optional sender name, email address, or handle substring." },
        "subjectOrKeyword": { "type": "string", "description": "Optional subject or body keyword substring." },
        "emailAccount": { "type": "string", "description": "Optional email account name (defaults to 'default')." },
        "chatId": { "type": "string", "description": "Optional Messages chat ID filter." },
        "resumePrompt": { "type": "string", "description": "Instructions to execute when a matching reply arrives." },
        "timeoutPrompt": { "type": "string", "description": "Optional instructions if the deadline expires with no reply." },
        "expiresAt": { "type": "string", "description": "Optional ISO-8601 deadline timestamp (5 minutes to 30 days ahead)." },
        "timeoutHours": { "type": "number", "description": "Alternative relative deadline in hours (clamped 5m-30d)." },
        "goalId": { "type": "string", "description": "Optional linked Goal UUID." },
        "spaceId": { "type": "string", "description": "Optional linked Space UUID (auto-inherited from chat if omitted)." }
      },
      "required": ["title", "channel", "resumePrompt"]
    }
    """#)
    public let permissionLevel: PermissionLevel = .requiresApproval
    private let manager: any WaitConditionManaging
    private let sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)?

    public init(
        manager: any WaitConditionManaging,
        sessionSpaceResolver: (@Sendable (UUID) async -> UUID?)? = nil
    ) {
        self.manager = manager
        self.sessionSpaceResolver = sessionSpaceResolver
    }

    private struct Args: Decodable {
        let title: String
        let channel: String
        let expectedSender: String?
        let subjectOrKeyword: String?
        let emailAccount: String?
        let chatId: String?
        let resumePrompt: String
        let timeoutPrompt: String?
        let expiresAt: String?
        let timeoutHours: Double?
        let goalId: String?
        let spaceId: String?
    }

    private func resolveInput(
        from argumentsJSON: String,
        context: ToolContext,
        now: Date = Date()
    ) async throws -> WaitCreateInput {
        guard let args = try? JSONDecoder().decode(Args.self, from: Data(argumentsJSON.utf8)) else {
            throw WaitValidationError.invalidTimeoutWindow("Invalid arguments for workflow.wait_for_reply.")
        }
        guard let channel = WaitChannel(rawValue: args.channel.lowercased()) else {
            throw WaitValidationError.invalidTimeoutWindow("Invalid channel '\(args.channel)'. Use email, messages, or any.")
        }
        guard let expiresAt = parseDeadline(expiresAt: args.expiresAt, timeoutHours: args.timeoutHours, now: now) else {
            throw WaitValidationError.invalidTimeoutWindow(
                "Provide a valid ISO-8601 'expiresAt' or numeric 'timeoutHours' (5 minutes to 30 days ahead)."
            )
        }
        let explicitSpace = args.spaceId.flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let inheritedSpace: UUID? = if explicitSpace == nil {
            await sessionSpaceResolver?(context.conversationID)
        } else {
            nil
        }
        let goalID = args.goalId.flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let draft = WaitCreateInput(
            title: args.title.trimmingCharacters(in: .whitespacesAndNewlines),
            channel: channel,
            expectedSender: WaitValidation.normalizedOptional(args.expectedSender),
            subjectOrKeyword: WaitValidation.normalizedOptional(args.subjectOrKeyword),
            emailAccount: WaitValidation.normalizedOptional(args.emailAccount),
            chatID: WaitValidation.normalizedOptional(args.chatId),
            resumePrompt: args.resumePrompt.trimmingCharacters(in: .whitespacesAndNewlines),
            timeoutPrompt: WaitValidation.normalizedOptional(args.timeoutPrompt),
            expiresAt: expiresAt,
            originSessionID: context.conversationID,
            spaceID: explicitSpace ?? inheritedSpace,
            goalID: goalID
        )
        try WaitValidation.validateCreate(draft, now: now)
        return draft
    }

    private func parseDeadline(expiresAt: String?, timeoutHours: Double?, now: Date) -> Date? {
        if let raw = expiresAt?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let isoFrac = ISO8601DateFormatter()
            isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let isoBasic = ISO8601DateFormatter()
            return isoFrac.date(from: raw) ?? isoBasic.date(from: raw)
        }
        if let hours = timeoutHours, hours.isFinite, hours > 0 {
            return now.addingTimeInterval(hours * 3600)
        }
        return nil
    }

    private func formatDeadline(_ date: Date) -> String {
        let local = DateFormatter()
        local.dateStyle = .medium
        local.timeStyle = .short
        let utc = ISO8601DateFormatter()
        return "\(local.string(from: date)) (UTC: \(utc.string(from: date)))"
    }

    public func execute(input: ToolInput, context: ToolContext) async throws -> ToolOutput {
        let draft: WaitCreateInput
        do {
            draft = try await resolveInput(from: input.argumentsJSON, context: context)
        } catch {
            return .failure(error.localizedDescription, callID: input.callID)
        }
        if context.dryRun {
            var matchers: [String] = []
            if let sender = draft.expectedSender { matchers.append("sender contains '\(sender)'") }
            if let keyword = draft.subjectOrKeyword { matchers.append("subject/body contains '\(keyword)'") }
            if let chat = draft.chatID { matchers.append("chatId contains '\(chat)'") }
            return .success(
                "Wait for reply: '\(draft.title)'\n"
                    + "Channel: \(draft.channel.rawValue)\n"
                    + "Match: \(matchers.joined(separator: ", "))\n"
                    + "Deadline: \(formatDeadline(draft.expiresAt))\n"
                    + "On reply: \(String(draft.resumePrompt.prefix(240)))\n"
                    + "On timeout: \(draft.timeoutPrompt.map { String($0.prefix(240)) } ?? "Notify owner that no reply arrived.")",
                callID: input.callID
            )
        }
        do {
            let created = try await manager.createWait(draft)
            return .success(
                "Armed wait '\(created.title)' (id: \(created.id.uuidString)) on \(created.channel.rawValue) "
                    + "until \(formatDeadline(created.expiresAt)).",
                callID: input.callID
            )
        } catch {
            return .failure("Failed to arm wait: \(error.localizedDescription)", callID: input.callID)
        }
    }
}

/// Lists active (or all) async wait-for-reply conditions.
public struct WorkflowListWaitsTool: Tool, Sendable {
    public let name = WaitTools.listWaitsToolName
    public let description = "List active or resolved async wait-for-reply workflows."
    public let inputSchema = JSONSchema(rawValue: #"""
    {
      "type": "object",
      "properties": {
        "includeResolved": { "type": "boolean", "description": "Include replied, timed-out, and cancelled waits (default false)." }
      }
    }
    """#)
    public let permissionLevel: PermissionLevel = .readOnly
    private let manager: any WaitConditionManaging

    public init(manager: any WaitConditionManaging) {
        self.manager = manager
    }

    public func execute(input: ToolInput, context _: ToolContext) async throws -> ToolOutput {
        struct Args: Decodable { let includeResolved: Bool? }
        let args = (try? JSONDecoder().decode(Args.self, from: Data(input.argumentsJSON.utf8))) ?? Args(includeResolved: nil)
        do {
            let waits = try await manager.listWaits(includeResolved: args.includeResolved ?? false)
            guard !waits.isEmpty else {
                return .success("No wait-for-reply workflows found.", callID: input.callID)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(waits)
            return .success(String(data: data, encoding: .utf8) ?? "[]", callID: input.callID)
        } catch {
            return .failure("Failed to list waits: \(error.localizedDescription)", callID: input.callID)
        }
    }
}

/// Approval-gated tool cancelling an active wait-for-reply condition.
public struct WorkflowCancelWaitTool: Tool, Sendable {
    public let name = WaitTools.cancelWaitToolName
    public let description = "Cancel an active async wait-for-reply workflow by UUID. Always requires owner approval."
    public let inputSchema = JSONSchema(rawValue: #"""
    {
      "type": "object",
      "properties": {
        "id": { "type": "string", "description": "UUID of the wait condition to cancel." }
      },
      "required": ["id"]
    }
    """#)
    public let permissionLevel: PermissionLevel = .requiresApproval
    private let manager: any WaitConditionManaging

    public init(manager: any WaitConditionManaging) {
        self.manager = manager
    }

    public func execute(input: ToolInput, context: ToolContext) async throws -> ToolOutput {
        struct Args: Decodable { let id: String }
        guard let args = try? JSONDecoder().decode(Args.self, from: Data(input.argumentsJSON.utf8)),
              let id = UUID(uuidString: args.id.trimmingCharacters(in: .whitespacesAndNewlines))
        else {
            return .failure("Invalid arguments: expected {\"id\": \"<UUID>\"}.", callID: input.callID)
        }
        if context.dryRun {
            return .success("Cancel wait-for-reply workflow \(id.uuidString).", callID: input.callID)
        }
        do {
            let cancelled = try await manager.cancelWait(id: id)
            return .success("Cancelled wait '\(cancelled.title)' (\(cancelled.id.uuidString)).", callID: input.callID)
        } catch {
            return .failure("Failed to cancel wait: \(error.localizedDescription)", callID: input.callID)
        }
    }
}
