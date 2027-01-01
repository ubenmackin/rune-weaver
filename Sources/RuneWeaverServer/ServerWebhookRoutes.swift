// Rune Weaver Server — Owner CRUD `/webhooks` and inbound trigger `POST /hooks/:slug` routes.

import Foundation
import os
import RuneWeaverCore
import Vapor

extension Webhook: Content {}

/// List envelope for `GET /webhooks`.
public struct WebhooksListResponse: Content, Sendable, Equatable {
    public let webhooks: [Webhook]
    public let count: Int

    public init(webhooks: [Webhook]) {
        self.webhooks = webhooks
        self.count = webhooks.count
    }
}

/// One-time secret reveal envelope returned strictly by `POST /webhooks` and `POST /webhooks/:id/rotate-secret`.
public struct WebhookSecretResponse: Content, Sendable, Equatable {
    public let webhook: Webhook
    public let secret: String

    public init(webhook: Webhook, secret: String) {
        self.webhook = webhook
        self.secret = secret
    }
}

/// Payload for `POST /webhooks`.
public struct CreateWebhookRequest: Content, Sendable, Equatable {
    public let name: String
    public let slug: String
    public let promptTemplate: String
    public let enabled: Bool?
    public let spaceId: UUID?
    public let maxToolIterations: Int?
    public let rateLimitPerMinute: Int?
}

/// Partial update payload for `PUT /webhooks/:id`.
public struct UpdateWebhookRequest: Content, Sendable, Equatable {
    public let name: String?
    public let slug: String?
    public let promptTemplate: String?
    public let enabled: Bool?
    public let spaceId: UUID?
    public let clearSpace: Bool?
    public let maxToolIterations: Int?
    public let clearMaxToolIterations: Bool?
    public let rateLimitPerMinute: Int?
}

/// Header carrying the per-webhook secret on `POST /hooks/:slug`.
public let webhookSecretHeaderName = "X-RuneWeaver-Hook-Secret"

/// Registers owner-only `/webhooks` CRUD routes and the inbound `POST /hooks/:slug` trigger route.
public func registerWebhookRoutes(_ app: Application) {
    registerWebhookCRUDRoutes(app)
    registerInboundHookTriggerRoute(app)
}

private func registerWebhookCRUDRoutes(_ app: Application) {
    let group = app.grouped(PathComponent.constant(ServerPaths.webhooks))

    group.get { req async throws -> WebhooksListResponse in
        let list = try await req.application.runeWeaver.webhooks.list()
        return WebhooksListResponse(webhooks: list)
    }

    group.post { req async throws -> Response in
        let body = try req.content.decode(CreateWebhookRequest.self)
        let context = req.application.runeWeaver
        do {
            let created = try await context.webhooks.create(WebhookCreateFields(
                name: body.name,
                slug: body.slug,
                promptTemplate: body.promptTemplate,
                enabled: body.enabled ?? true,
                spaceID: body.spaceId,
                maxToolIterations: body.maxToolIterations,
                rateLimitPerMinute: body.rateLimitPerMinute ?? WebhookStore.defaultRateLimitPerMinute
            ))
            await context.hub.broadcastWebhooksChanged(webhookID: created.webhook.id)
            let response = try await WebhookSecretResponse(webhook: created.webhook, secret: created.secret).encodeResponse(for: req)
            response.status = .created
            response.headers.replaceOrAdd(name: "Cache-Control", value: "no-store, private")
            return response
        } catch let error as WebhookStoreError {
            throw mapWebhookError(error)
        }
    }

    group.put(PathComponent.parameter("id")) { req async throws -> Webhook in
        let id = try parseWebhookID(req)
        let body = try req.content.decode(UpdateWebhookRequest.self)
        let context = req.application.runeWeaver
        do {
            let updated = try await context.webhooks.update(id: id, WebhookUpdateFields(
                name: body.name,
                slug: body.slug,
                promptTemplate: body.promptTemplate,
                enabled: body.enabled,
                spaceID: body.spaceId,
                clearSpace: body.clearSpace ?? false,
                maxToolIterations: body.maxToolIterations,
                clearMaxToolIterations: body.clearMaxToolIterations ?? false,
                rateLimitPerMinute: body.rateLimitPerMinute
            ))
            await context.hub.broadcastWebhooksChanged(webhookID: updated.id)
            return updated
        } catch let error as WebhookStoreError {
            throw mapWebhookError(error)
        }
    }

    group.post(PathComponent.parameter("id"), PathComponent.constant(ServerPaths.rotateSecret)) { req async throws -> Response in
        let id = try parseWebhookID(req)
        let context = req.application.runeWeaver
        do {
            let rotated = try await context.webhooks.rotateSecret(id: id)
            await context.hub.broadcastWebhooksChanged(webhookID: rotated.webhook.id)
            let response = try await WebhookSecretResponse(webhook: rotated.webhook, secret: rotated.secret).encodeResponse(for: req)
            response.headers.replaceOrAdd(name: "Cache-Control", value: "no-store, private")
            return response
        } catch let error as WebhookStoreError {
            throw mapWebhookError(error)
        }
    }

    group.delete(PathComponent.parameter("id")) { req async throws -> HTTPStatus in
        let id = try parseWebhookID(req)
        let context = req.application.runeWeaver
        let removed = try await context.webhooks.delete(id: id)
        guard removed else {
            throw Abort(.notFound, reason: "Unknown webhook \(id.uuidString)")
        }
        await context.hub.broadcastWebhooksChanged(webhookID: id)
        return .noContent
    }
}

private func registerInboundHookTriggerRoute(_ app: Application) {
    let hooks = app.grouped(PathComponent.constant(ServerPaths.hooks))
    let maxCollectSize = ByteCount(value: WebhookStore.maxBodyBytes + 1)
    hooks.on(.POST, PathComponent.parameter("slug"), body: .collect(maxSize: maxCollectSize)) { req async throws -> Response in
        try await handleInboundHookTrigger(req: req)
    }
}

private func handleInboundHookTrigger(req: Request) async throws -> Response {
    let context = req.application.runeWeaver
    let rawSlug = req.parameters.get("slug")?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""

    // Enforce 64 KB body cap before auth/LLM work.
    let bodyBytes = req.body.data?.readableBytes ?? 0
    if bodyBytes > WebhookStore.maxBodyBytes {
        return jsonErrorResponse(status: .payloadTooLarge, error: "payload_too_large")
    }
    let rawPayload: String = if let buffer = req.body.data {
        buffer.getString(at: buffer.readerIndex, length: buffer.readableBytes) ?? ""
    } else {
        ""
    }

    // Authenticate caller: owner bearer token OR valid X-RuneWeaver-Hook-Secret header.
    let record = try await context.webhooks.record(slug: rawSlug)
    let authorizedHook: Webhook
    if req.runeWeaverAuthenticated {
        guard let record, record.webhook.enabled else {
            throw Abort(.notFound, reason: "Unknown or disabled webhook '\(rawSlug)'.")
        }
        authorizedHook = record.webhook
    } else if let verified = authorizeSecretHeader(req: req, record: record) {
        authorizedHook = verified
    } else {
        if let auth = req.application.runeWeaverAuth {
            let throttle = ServerAuthRequest.throttleIdentities(for: req)
            if let retryAfter = await auth.recordFailure(
                for: throttle.identity,
                isLoopback: throttle.isLoopback,
                peerIdentity: throttle.peerIdentity,
                peerIsLoopback: throttle.peerIsLoopback
            ) {
                return ServerAuthMiddleware.throttledResponse(retryAfter: retryAfter)
            }
        }
        return ServerAuthMiddleware.unauthorizedResponse()
    }

    // Per-webhook sliding-window rate limit.
    if let retryAfter = await context.webhookRateLimiter.checkAndRecord(
        webhookID: authorizedHook.id,
        limitPerMinute: authorizedHook.rateLimitPerMinute
    ) {
        let response = jsonErrorResponse(status: .tooManyRequests, error: "rate_limited")
        response.headers.replaceOrAdd(name: "Retry-After", value: "\(retryAfter)")
        return response
    }

    let startedAt = Date()
    try? await context.webhooks.recordTrigger(id: authorizedHook.id, at: startedAt)
    await context.hub.broadcastWebhooksChanged(webhookID: authorizedHook.id)

    let (sessionID, runEntry) = await beginWebhookRun(hook: authorizedHook, context: context, startedAt: startedAt)
    let inlineFlag = WebhookInlineFlag()
    let waitParam = (try? req.query.get(String.self, at: "wait"))?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let shouldWait = waitParam == "true" || waitParam == "1"

    let turnTask = Task<WebhookTurnOutcome, Never> {
        await executeWebhookTurn(WebhookTurnParams(
            hook: authorizedHook,
            rawPayload: rawPayload,
            sessionID: sessionID,
            runID: runEntry.id,
            startedAt: startedAt,
            inlineFlag: inlineFlag,
            context: context
        ))
    }

    guard shouldWait else {
        let accepted = WebhookTriggerResponse(runId: runEntry.id, sessionId: sessionID, webhookId: authorizedHook.id, status: "accepted")
        let response = try await accepted.encodeResponse(for: req)
        response.status = .accepted
        return response
    }

    let requestedTimeout = (try? req.query.get(Int.self, at: "timeoutSeconds")) ?? 30
    let timeoutSeconds = min(max(requestedTimeout, 1), 30)
    if let outcome = await waitForWebhookOutcome(task: turnTask, timeoutSeconds: timeoutSeconds) {
        inlineFlag.markInlineReturned()
        let payload = WebhookTriggerResponse(
            runId: runEntry.id,
            sessionId: sessionID,
            webhookId: authorizedHook.id,
            status: outcome.status,
            response: outcome.responseText,
            parked: outcome.parked
        )
        let response = try await payload.encodeResponse(for: req)
        response.status = .ok
        return response
    }

    let stillRunning = WebhookTriggerResponse(
        runId: runEntry.id,
        sessionId: sessionID,
        webhookId: authorizedHook.id,
        status: "running",
        message: "Still running in background; inspect in Rune Weaver."
    )
    let response = try await stillRunning.encodeResponse(for: req)
    response.status = .accepted
    return response
}

private func authorizeSecretHeader(req: Request, record: WebhookRecord?) -> Webhook? {
    guard let candidate = req.headers.first(name: webhookSecretHeaderName),
          let record,
          record.webhook.enabled,
          WebhookSecret.verify(candidate: candidate, againstHash: record.secretHash)
    else {
        return nil
    }
    return record.webhook
}

/// Exactly-once resume state bridging one webhook turn task's completion to the inline waiter.
/// The waiter must return at the deadline even while the turn task keeps running in background,
/// so the timeout and cancellation may settle the continuation with `nil` while the turn runs on.
private final class WebhookOutcomeWaitState: Sendable {
    private struct State {
        var continuation: CheckedContinuation<WebhookTurnOutcome?, Never>?
        var didResume = false
        var outcome: WebhookTurnOutcome?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Stores the continuation awaiting the turn; a racer that settled first delivers its stored outcome.
    func set(_ continuation: CheckedContinuation<WebhookTurnOutcome?, Never>) {
        let settled: WebhookTurnOutcome?? = state.withLock { lockState -> WebhookTurnOutcome?? in
            if lockState.didResume {
                return .some(lockState.outcome)
            }
            lockState.continuation = continuation
            return nil
        }
        if let outcome = settled {
            continuation.resume(returning: outcome)
        }
    }

    /// Resumes exactly once with the turn outcome, ignoring late racers after a timeout.
    func resume(returning outcome: WebhookTurnOutcome?) {
        let pending = state.withLock { lockState -> CheckedContinuation<WebhookTurnOutcome?, Never>? in
            guard !lockState.didResume else { return nil }
            lockState.didResume = true
            lockState.outcome = outcome
            let continuation = lockState.continuation
            lockState.continuation = nil
            return continuation
        }
        pending?.resume(returning: outcome)
    }
}

/// Waits up to `timeoutSeconds` for the webhook turn; returns `nil` at the deadline without cancelling
/// the turn, which keeps settling its run row in background. The deadline fires on a GCD queue (not the
/// cooperative pool) so executor load cannot delay the 202; the one-shot state ignores late racers.
private func waitForWebhookOutcome(task: Task<WebhookTurnOutcome, Never>, timeoutSeconds: Int) async -> WebhookTurnOutcome? {
    let state = WebhookOutcomeWaitState()
    return await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
            state.set(continuation)
            // Unstructured observer: when the turn finishes it settles the wait with the outcome.
            Task<Void, Never> {
                let outcome = await task.value
                state.resume(returning: outcome)
            }
            // Dispatch owns the deadline so a saturated cooperative pool cannot push the 202 past the timeout.
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + Double(timeoutSeconds)) {
                state.resume(returning: nil)
            }
        }
    } onCancel: {
        state.resume(returning: nil)
    }
}

private func parseWebhookID(_ req: Request) throws -> UUID {
    guard let raw = req.parameters.get("id"), let id = UUID(uuidString: raw) else {
        throw Abort(.badRequest, reason: "Webhook id must be a valid UUID.")
    }
    return id
}

private func mapWebhookError(_ error: WebhookStoreError) -> Abort {
    switch error {
    case let .invalidField(detail):
        Abort(.badRequest, reason: detail)
    case let .duplicateSlug(slug):
        Abort(.conflict, reason: "A webhook with slug '\(slug)' already exists.")
    case let .notFound(detail):
        Abort(.notFound, reason: detail)
    case let .databaseError(detail):
        Abort(.internalServerError, reason: detail)
    }
}

private func jsonErrorResponse(status: HTTPStatus, error: String) -> Response {
    Response(
        status: status,
        headers: HTTPHeaders([
            ("Content-Type", "application/json; charset=utf-8"),
            ("Cache-Control", "no-store")
        ]),
        body: .init(string: "{\"error\":\"\(error)\"}")
    )
}
