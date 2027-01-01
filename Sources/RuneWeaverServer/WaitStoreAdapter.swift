// Rune Weaver Server — Adapter bridging WaitStore, baseline snapshotter, Goal notes, and WSHub.

import Foundation
import RuneWeaverCore

private struct BaselineIDEnvelope: Decodable {
    struct Item: Decodable { let id: String }
    let messages: [Item]
}

/// Connects ``WaitStore`` to ``WaitConditionManaging`` with best-effort baseline message capture
/// (so pre-existing messages never false-trigger) and live WebSocket refresh broadcasts.
public struct WaitStoreAdapter: WaitConditionManaging, Sendable {
    public let store: WaitStore
    public let hub: WSHub
    public let toolBus: ToolBus?
    public let goalStore: GoalStore?

    public init(
        store: WaitStore,
        hub: WSHub,
        toolBus: ToolBus? = nil,
        goalStore: GoalStore? = nil
    ) {
        self.store = store
        self.hub = hub
        self.toolBus = toolBus
        self.goalStore = goalStore
    }

    public func createWait(_ input: WaitCreateInput) async throws -> WaitCondition {
        let now = Date()
        try WaitValidation.validateCreate(input, now: now)
        let baseline = await captureBaselineIDs(for: input)
        let condition = WaitCondition(
            title: String(input.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(WaitValidation.maxTitleChars)),
            channel: input.channel,
            expectedSender: WaitValidation.normalizedOptional(input.expectedSender),
            subjectOrKeyword: WaitValidation.normalizedOptional(input.subjectOrKeyword),
            emailAccount: WaitValidation.normalizedOptional(input.emailAccount),
            chatID: WaitValidation.normalizedOptional(input.chatID),
            resumePrompt: String(input.resumePrompt.trimmingCharacters(in: .whitespacesAndNewlines).prefix(WaitValidation.maxPromptChars)),
            timeoutPrompt: WaitValidation.normalizedOptional(input.timeoutPrompt).map {
                String($0.prefix(WaitValidation.maxPromptChars))
            },
            status: .waiting,
            expiresAt: input.expiresAt,
            originSessionID: input.originSessionID,
            spaceID: input.spaceID,
            goalID: input.goalID,
            baselineIDs: baseline,
            createdAt: now,
            updatedAt: now
        )
        let saved = try await store.create(condition)
        if let goalID = saved.goalID, let goalStore {
            let note = "Waiting for reply on '\(saved.title)' (\(saved.channel.rawValue))."
            _ = try? await goalStore.appendEvent(goalID: goalID, kind: .note, message: note)
        }
        await hub.broadcastWaitsChanged(waitID: saved.id)
        return saved
    }

    public func listWaits(includeResolved: Bool) async throws -> [WaitCondition] {
        try await store.list(includeResolved: includeResolved)
    }

    public func cancelWait(id: UUID) async throws -> WaitCondition {
        guard let cancelled = try await store.cancel(id: id) else {
            throw WaitValidationError.notFound(id)
        }
        await hub.broadcastWaitsChanged(waitID: cancelled.id)
        return cancelled
    }

    // MARK: - Baseline Snapshotting

    private func captureBaselineIDs(for input: WaitCreateInput) async -> [String] {
        guard let toolBus else { return [] }
        var ids = Set<String>()
        if input.channel == .email || input.channel == .any {
            await ids.formUnion(fetchEmailIDs(input: input, toolBus: toolBus))
        }
        if input.channel == .messages || input.channel == .any {
            await ids.formUnion(fetchMessageIDs(toolBus: toolBus))
        }
        return Array(ids).sorted()
    }

    private func fetchEmailIDs(input: WaitCreateInput, toolBus: ToolBus) async -> [String] {
        var args: [String: Any] = [
            "account": WaitValidation.normalizedOptional(input.emailAccount) ?? "default",
            "limit": 30
        ]
        if let sender = WaitValidation.normalizedOptional(input.expectedSender) {
            args["from"] = sender
        }
        if let keyword = WaitValidation.normalizedOptional(input.subjectOrKeyword) {
            args["query"] = keyword
        }
        guard let data = try? JSONSerialization.data(withJSONObject: args),
              let json = String(data: data, encoding: .utf8)
        else { return [] }
        let result = await toolBus.execute(
            toolCall: ToolInput(toolName: "email.search", argumentsJSON: json),
            context: ToolContext(conversationID: UUID())
        )
        guard !result.isError,
              let payload = result.content.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(BaselineIDEnvelope.self, from: payload)
        else { return [] }
        return decoded.messages.map { "email:\($0.id)" }
    }

    private func fetchMessageIDs(toolBus: ToolBus) async -> [String] {
        let result = await toolBus.execute(
            toolCall: ToolInput(toolName: "messages.search", argumentsJSON: #"{"limit":30}"#),
            context: ToolContext(conversationID: UUID())
        )
        guard !result.isError,
              let payload = result.content.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(BaselineIDEnvelope.self, from: payload)
        else { return [] }
        return decoded.messages.map { "messages:\($0.id)" }
    }
}
