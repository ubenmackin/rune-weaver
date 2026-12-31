// Rune Weaver Server — Inbound webhook rate limiting, untrusted prompt wrapping, and turn execution.

import Foundation
import os
import RuneWeaverCore
import Vapor

/// Sliding 60-second per-webhook rate limiter.
public actor WebhookRateLimiter {
    private var hits: [UUID: [Date]] = [:]
    private let windowSeconds: TimeInterval = 60

    public init() {}

    /// Records a trigger attempt when below `limitPerMinute`.
    /// - Returns: `nil` when allowed, or `retryAfterSeconds >= 1` when rate limited.
    public func checkAndRecord(webhookID: UUID, limitPerMinute: Int, now: Date = Date()) -> Int? {
        let cutoff = now.addingTimeInterval(-windowSeconds)
        var recent = (hits[webhookID] ?? []).filter { $0 > cutoff }
        let cap = max(1, limitPerMinute)
        if recent.count >= cap {
            hits[webhookID] = recent
            let oldest = recent.first ?? now
            let wait = Int(ceil(windowSeconds - now.timeIntervalSince(oldest)))
            return max(1, wait)
        }
        // Evict fully-stale windows so deleted or idle webhooks free their memory; the
        // current call re-seeds a fresh window immediately, so limiting never disables.
        if recent.isEmpty {
            hits[webhookID] = nil
        }
        recent.append(now)
        hits[webhookID] = recent
        return nil
    }
}

/// JSON response returned by `POST /hooks/:slug`.
public struct WebhookTriggerResponse: Content, Sendable, Equatable {
    public let runId: UUID
    public let sessionId: UUID
    public let webhookId: UUID
    public let status: String
    public let response: String?
    public let parked: Bool?
    public let message: String?

    public init(
        runId: UUID,
        sessionId: UUID,
        webhookId: UUID,
        status: String,
        response: String? = nil,
        parked: Bool? = nil,
        message: String? = nil
    ) {
        self.runId = runId
        self.sessionId = sessionId
        self.webhookId = webhookId
        self.status = status
        self.response = response
        self.parked = parked
        self.message = message
    }
}

/// Result produced by one completed webhook turn.
struct WebhookTurnOutcome: Sendable {
    let status: String
    let responseText: String
    let parked: Bool
}

/// Tracks whether a `?wait=true` caller already received the turn outcome inline.
final class WebhookInlineFlag: Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: false)

    func markInlineReturned() {
        lock.withLock { $0 = true }
    }

    var returnedInline: Bool {
        lock.withLock { $0 }
    }
}

/// Composes a webhook turn prompt keeping the owner template trusted and wrapping the inbound payload.
func buildWebhookTurnPrompt(hook: Webhook, rawPayload: String) -> String {
    let trimmed = rawPayload.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return hook.promptTemplate }
    let wrapped = ContentTrustLabeler.label(toolName: "webhook:\(hook.slug)", content: trimmed)
    return "\(hook.promptTemplate)\n\n## Inbound Webhook Payload\n\(wrapped)"
}

/// Prepares session + initial running run-log row for a webhook trigger.
func beginWebhookRun(
    hook: Webhook,
    context: ServerContext,
    startedAt: Date
) async -> (sessionID: UUID, runEntry: RunLogEntry) {
    let sessionID = UUID()
    let title = "Webhook: \(hook.name) (\(SharedDateFormatters.runTitleString(from: startedAt)))"
    await context.conversations.ensureSession(
        id: sessionID,
        title: title,
        source: "webhook",
        overwrite: true,
        spaceID: hook.spaceID
    )
    let entry = await context.runs.append(
        kind: "webhook",
        status: "running",
        message: hook.name,
        sessionID: sessionID,
        durationMs: 0
    )
    await context.hub.broadcastRun(entry)
    return (sessionID, entry)
}

/// Bundled parameters for executing and settling one webhook turn.
struct WebhookTurnParams: Sendable {
    let hook: Webhook
    let rawPayload: String
    let sessionID: UUID
    let runID: UUID
    let startedAt: Date
    let inlineFlag: WebhookInlineFlag
    let context: ServerContext
}

/// Executes a webhook turn under `ActiveTurnTracker`, logging audit history and conditional notifications.
func executeWebhookTurn(_ params: WebhookTurnParams) async -> WebhookTurnOutcome {
    let context = params.context
    let hook = params.hook
    let sessionID = params.sessionID
    let prompt = buildWebhookTurnPrompt(hook: hook, rawPayload: params.rawPayload)
    let maxIterations = min(max(hook.maxToolIterations ?? 10, 1), 100)
    let taskBox = TurnTaskBox()
    let registration = await context.activeTurns.register(sessionID: sessionID, onCancel: { taskBox.cancel() })
    let hub = context.hub
    do {
        let turnTask = Task<OrchestratorResponse, Error> {
            try await context.orchestrator.process(
                input: UserInput(
                    text: prompt,
                    sessionID: sessionID,
                    source: "webhook",
                    toolLimitPolicy: .forceSynthesis,
                    maxToolIterations: maxIterations
                ),
                onEvent: { event in
                    await broadcastWSEventFrame(event, sessionID: sessionID, hub: hub)
                }
            )
        }
        taskBox.set(turnTask)
        let response = try await turnTask.value
        await context.activeTurns.unregister(sessionID: sessionID, token: registration.token)
        await broadcastStreamDone(for: response, sessionID: sessionID, hub: hub)
        if response.isParked {
            await broadcastParkedApprovals(for: response, approvals: context.approvals, hub: hub)
        }
        return await settleWebhookSuccess(params, response: response)
    } catch {
        await context.activeTurns.unregister(sessionID: sessionID, token: registration.token)
        return await settleWebhookFailure(
            hook: hook,
            error: error,
            runID: params.runID,
            sessionID: sessionID,
            startedAt: params.startedAt,
            context: context
        )
    }
}

private func settleWebhookSuccess(
    _ params: WebhookTurnParams,
    response: OrchestratorResponse
) async -> WebhookTurnOutcome {
    let context = params.context
    let hook = params.hook
    let runID = params.runID
    let sessionID = params.sessionID
    let durationMs = Int(Date().timeIntervalSince(params.startedAt) * 1000)
    let status = response.isParked ? "awaiting_approval" : (response.isBudgetExceeded ? "budget_exceeded" : "ok")
    if let updated = await context.runs.update(
        id: runID,
        status: status,
        response: response.text,
        toolActions: response.toolActions,
        totalTokens: response.totalTokens,
        durationMs: durationMs
    ) {
        await context.hub.broadcastRun(updated)
    }
    let shouldNotify = !(params.inlineFlag.returnedInline && !response.isParked)
    if shouldNotify {
        let kind: ProactiveEventKind = response.isParked
            ? .runParked
            : (response.isBudgetExceeded ? .runBudgetExceeded : .webhookTriggered)
        let preview = ProactiveEvent.makePreview(response.text)
        let decision = await context.schedulerWorker.outcomeGate.decide(
            event: ProactiveEvent(kind: kind, title: hook.name, outcome: preview.isEmpty ? hook.name : preview)
        )
        if decision.surface, await context.schedulerWorker.shouldSurfaceNotifications(.schedulerRun) {
            let body = preview.isEmpty ? "Webhook '\(hook.name)' completed." : preview
            await notifyKindAware(
                context.notifier,
                kind: .schedulerRun,
                config: context.schedulerWorker.currentNotifications,
                title: "Rune Weaver: \(hook.name)",
                body: body,
                identifier: NotifyID.normalize("webhook-\(runID.uuidString)")
            )
            await context.hub.broadcastProactiveMessage(
                WSProactiveMessageFrame(kind: kind.rawValue, title: hook.name, headline: decision.headline, sessionID: sessionID)
            )
        }
    }
    return WebhookTurnOutcome(status: status, responseText: response.text, parked: response.isParked)
}

private func settleWebhookFailure(
    hook: Webhook,
    error: any Error,
    runID: UUID,
    sessionID: UUID,
    startedAt: Date,
    context: ServerContext
) async -> WebhookTurnOutcome {
    let durationMs = Int(Date().timeIntervalSince(startedAt) * 1000)
    let isCancelled = error is CancellationError
    let status = isCancelled ? "cancelled" : "error"
    let detail = isCancelled ? "cancelled" : error.localizedDescription
    if let updated = await context.runs.update(
        id: runID,
        status: status,
        response: detail,
        durationMs: durationMs
    ) {
        await context.hub.broadcastRun(updated)
    }
    if !isCancelled {
        let decision = await context.schedulerWorker.outcomeGate.decide(
            event: ProactiveEvent(kind: .schedulerError, title: hook.name, outcome: detail)
        )
        if decision.surface, await context.schedulerWorker.shouldSurfaceNotifications(.schedulerRun) {
            await notifyKindAware(
                context.notifier,
                kind: .schedulerRun,
                config: context.schedulerWorker.currentNotifications,
                title: "Rune Weaver: \(hook.name)",
                body: ProactiveEvent.makePreview(detail),
                identifier: NotifyID.normalize("webhook-\(runID.uuidString)")
            )
            await context.hub.broadcastProactiveMessage(
                WSProactiveMessageFrame(kind: ProactiveEventKind.schedulerError.rawValue, title: hook.name, headline: decision.headline, sessionID: sessionID)
            )
        }
    }
    return WebhookTurnOutcome(status: status, responseText: detail, parked: false)
}
