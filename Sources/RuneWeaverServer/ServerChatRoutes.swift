// Rune Weaver Server — REST chat routes.

import Foundation
import RuneWeaverCore
import Vapor

/// Registers the REST chat execution, cancel, and tool-cancel routes.
/// - Parameter app: Application receiving the routes.
func registerChatRoute(_ app: Application) {
    app.post(PathComponent.constant(ServerPaths.chat)) { req async throws -> OrchestratorResponse in
        try await handleRESTChatTurn(req: req)
    }

    registerChatCancelRoute(app)
    registerChatToolCancelRoute(app)
}

/// Bound runtime state prepared for one REST chat turn.
private struct InitializedRESTTurn {
    let registration: TurnRegistration
    let initialEntry: RunLogEntry
    let auditProgress: ChatTurnAuditProgress
}

/// Acquires concurrency slots, records the initial run entry, and sets up live audit snapshots.
private func initializeRESTChatTurn(
    context: ServerContext,
    sessionID: UUID,
    text: String,
    onCancel: @escaping @Sendable () -> Void
) async throws -> InitializedRESTTurn {
    guard let registration = await context.activeTurns.tryAcquire(sessionID: sessionID, onCancel: onCancel) else {
        throw Abort(
            .tooManyRequests,
            reason: "Already running \(ActiveTurnTracker.maxConcurrentTurns) chat turns. Wait for one to finish or cancel it, then retry."
        )
    }
    let initialEntry = await context.runs.append(
        kind: "chat",
        status: "running",
        message: text,
        sessionID: sessionID,
        durationMs: 0
    )
    await context.hub.broadcastRun(initialEntry)
    let auditProgress = ChatTurnAuditProgress()
    await context.activeTurns.registerSnapshotProvider(sessionID: sessionID) {
        let snap = auditProgress.snapshot()
        return LiveTurnSnapshot(
            sessionID: sessionID,
            text: snap.partialText,
            reasoning: snap.partialReasoning,
            toolActions: snap.toolActions,
            totalTokens: snap.totalTokens
        )
    }
    return InitializedRESTTurn(registration: registration, initialEntry: initialEntry, auditProgress: auditProgress)
}

/// Request-derived state resolved before a REST chat turn acquires its slot.
private struct PreparedRESTChatTurn: Sendable {
    let text: String
    let sessionID: UUID
    let media: [MediaReference]
    let source: String
}

/// Decodes the request and resolves the pre-turn phase: attachment lookup, text validation, and
/// the optional Space bind, all before turn acquisition so unknown ids reject without a slot.
private func prepareRESTChatTurn(req: Request, context: ServerContext) async throws -> PreparedRESTChatTurn {
    let body = try req.content.decode(ChatRequest.self)
    // Attachments resolve before turn acquisition so an unknown id rejects without taking a slot.
    let resolvedMedia = try await ChatAttachmentResolver.resolve(mediaIDs: body.mediaIDs, store: context.mediaStore)
    let text = try validatedChatText(body.text, hasMedia: !resolvedMedia.isEmpty)
    let sessionID = body.resolvedSessionID
    if let spaceID = body.spaceId {
        guard try await context.spaces.get(id: spaceID) != nil else {
            throw Abort(.notFound, reason: "Unknown space \(spaceID)")
        }
        await context.conversations.ensureSession(id: sessionID, source: body.resolvedSource, spaceID: spaceID)
        await context.conversations.linkSession(sessionID, toSpace: spaceID)
    }
    return PreparedRESTChatTurn(text: text, sessionID: sessionID, media: resolvedMedia, source: body.resolvedSource)
}

/// Executes one REST chat turn, coordinating acquisition, streaming, cancellation, and settlement.
private func handleRESTChatTurn(req: Request) async throws -> OrchestratorResponse {
    let context = req.application.runeWeaver
    let prepared = try await prepareRESTChatTurn(req: req, context: context)
    let text = prepared.text
    let sessionID = prepared.sessionID
    let resolvedMedia = prepared.media
    let startTime = Date()

    let taskBox = TurnTaskBox()
    let initialized = try await initializeRESTChatTurn(
        context: context,
        sessionID: sessionID,
        text: chatRunLogMessage(text: text, attachmentCount: resolvedMedia.count),
        onCancel: { taskBox.cancel() }
    )
    let registration = initialized.registration
    let initialEntry = initialized.initialEntry
    let auditProgress = initialized.auditProgress
    let chatTask: Task<OrchestratorResponse, Error> = Task {
        try await context.orchestrator.process(
            input: UserInput(
                text: text,
                sessionID: sessionID,
                source: prepared.source,
                media: resolvedMedia.isEmpty ? nil : resolvedMedia
            ),
            onEvent: { event in
                auditProgress.record(event)
                await forwardRESTChatEvent(event, sessionID: sessionID, context: context)
            }
        )
    }
    taskBox.set(chatTask)
    // REST keeps one broadcast heartbeat per turn so multi-viewer dashboards
    // stay live while prompt evaluation is silent; the helper owns the why.
    let heartbeat = startRESTChatHeartbeat(context: context, sessionID: sessionID)
    defer { heartbeat.cancel() }

    do {
        // Tie the inner turn to the request lifetime so a disconnect cancels the model and
        // tools instead of leaving them running with no client, matching the WebSocket close
        // path.
        let response = try await withTaskCancellationHandler {
            try await chatTask.value
        } onCancel: {
            chatTask.cancel()
        }
        // A late cancel between process return and settle takes the cancellation path so no done is emitted.
        guard !Task.isCancelled else {
            await settleTurnCancelled(
                context: context,
                sessionID: sessionID,
                token: registration.token,
                entry: initialEntry,
                startTime: startTime,
                audit: auditProgress.snapshot()
            )
            throw Abort(.gone, reason: "Turn was cancelled by user")
        }
        await context.activeTurns.unregister(sessionID: sessionID, token: registration.token)
        // Parked approval-gated turns persist as awaiting_approval instead of ok so the inbox
        // decision can transition the same session entry. The per-turn parked flag keeps a
        // stale prior park in this session from mis-marking a fresh normal turn.
        await broadcastParkedApprovals(for: response, context: context)
        // The terminal response carries the content-free recall summary verbatim
        // so REST turns surface per-tier counts plus the skip flag with no extra lookup.
        let parkedStatus = if response.isParked {
            "awaiting_approval"
        } else {
            "ok"
        }
        await updateRESTChatRunAndBroadcast(
            context: context,
            initialEntry: initialEntry,
            startTime: startTime,
            status: parkedStatus,
            response: response
        )
        return response
    } catch is CancellationError {
        await settleTurnCancelled(
            context: context,
            sessionID: sessionID,
            token: registration.token,
            entry: initialEntry,
            startTime: startTime,
            audit: auditProgress.snapshot()
        )
        throw Abort(.gone, reason: "Turn was cancelled by user")
    } catch {
        // A failure racing a cancel still settles as cancelled so no error overwrites it.
        if Task.isCancelled {
            await settleTurnCancelled(
                context: context,
                sessionID: sessionID,
                token: registration.token,
                entry: initialEntry,
                startTime: startTime,
                audit: auditProgress.snapshot()
            )
            throw Abort(.gone, reason: "Turn was cancelled by user")
        }
        try await handleRESTChatError(
            error,
            context: context,
            turn: RESTChatErrorTurn(
                sessionID: sessionID,
                registrationToken: registration.token,
                initialEntry: initialEntry,
                startTime: startTime,
                audit: auditProgress.snapshot()
            )
        )
    }
}

/// Run-log message for a chat turn: the text plus a content-free attachment tally.
func chatRunLogMessage(text: String, attachmentCount: Int) -> String {
    guard attachmentCount > 0 else {
        return text
    }
    return "\(text) [+\(attachmentCount) attachment(s)]"
}

/// Inputs for handling a failed REST chat turn without growing the handler signature.
struct RESTChatErrorTurn: Sendable {
    /// Owning session the failed turn belongs to.
    let sessionID: UUID
    /// Tracker token for the failed turn's slot.
    let registrationToken: UUID
    /// Running row published before inference started.
    let initialEntry: RunLogEntry
    /// Turn start for duration accounting.
    let startTime: Date
    /// Partial text, tool actions, and billed total accumulated before the failure.
    let audit: ChatTurnAuditSnapshot
}

/// Handles errors raised during a REST chat turn, persisting an error message and updating run
/// status.
private func handleRESTChatError(
    _ error: Error,
    context: ServerContext,
    turn: RESTChatErrorTurn
) async throws -> Never {
    await context.activeTurns.unregister(sessionID: turn.sessionID, token: turn.registrationToken)
    let errorReasoning: String? = turn.audit.partialReasoning.isEmpty ? nil : turn.audit.partialReasoning
    let errorMessage = Message(
        role: .assistant,
        content: "Error: \(error.localizedDescription)",
        isError: true,
        reasoning: errorReasoning
    )
    await context.conversations.append(errorMessage, to: turn.sessionID)
    await updateRESTChatRunAndBroadcast(
        context: context,
        initialEntry: turn.initialEntry,
        startTime: turn.startTime,
        status: "error",
        fallback: ChatTurnAuditSnapshot(
            partialText: turn.audit.partialText.isEmpty ? error.localizedDescription : turn.audit.partialText,
            partialReasoning: turn.audit.partialReasoning,
            toolActions: turn.audit.toolActions,
            totalTokens: turn.audit.totalTokens
        )
    )
    if let orchErr = error as? OrchestratorError {
        switch orchErr {
        case .emptyInput:
            throw Abort(.badRequest, reason: "text must not be empty")
        case let .toolLoopExceeded(iterations):
            throw Abort(.unprocessableEntity, reason: "Tool loop exceeded \(iterations) rounds")
        case let .llmFailed(detail):
            throw Abort(.badGateway, reason: detail)
        }
    }
    throw error
}

/// Forwards a REST turn's mid-turn progress to dashboard WebSocket clients.
private func forwardRESTChatEvent(_ event: OrchestratorEvent, sessionID: UUID, context: ServerContext) async {
    switch event {
    case .warning, .turnTokens, .toolProgress:
        await broadcastWSEventFrame(event, sessionID: sessionID, context: context)
    default:
        break
    }
}

/// Moves one REST turn's running audit row to its terminal state and broadcasts it.
private func updateRESTChatRunAndBroadcast(
    context: ServerContext,
    initialEntry: RunLogEntry,
    startTime: Date,
    status: String,
    response: OrchestratorResponse? = nil,
    fallback: ChatTurnAuditSnapshot? = nil
) async {
    let durationMs = Int(Date().timeIntervalSince(startTime) * 1000)
    let entry = await context.runs.update(
        id: initialEntry.id,
        status: status,
        response: response?.text ?? fallback?.partialText,
        toolActions: response?.toolActions ?? fallback?.toolActions,
        totalTokens: response?.totalTokens ?? fallback?.totalTokens,
        durationMs: durationMs
    ) ?? initialEntry
    await context.hub.broadcastRun(entry)
    if status == "error" || status == "failed" || status == "budget_exceeded" {
        let label = status == "budget_exceeded" ? "Tool Budget Exceeded" : "Chat Run Failed"
        let detail = entry.response ?? entry.message
        await notifyKindAware(
            context.notifier,
            kind: .chatFailed,
            config: notificationsConfig(for: context.notifier),
            title: "Rune Weaver: \(label)",
            body: detail.isEmpty ? "Chat turn failed to complete." : detail,
            identifier: "chat-run-\(entry.id.uuidString)"
        )
    }
}

/// Registers the REST cancellation endpoint sharing the same turn tracker.
/// - Parameter app: Application receiving the route.
private func registerChatCancelRoute(_ app: Application) {
    app.post(PathComponent.constant(ServerPaths.chat), PathComponent.constant("cancel")) { req async throws -> CancelChatResponse in
        let body = try req.content.decode(CancelChatRequest.self)
        let cancelled = await requestTurnCancellation(context: req.application.runeWeaver, sessionID: body.sessionID)
        return CancelChatResponse(sessionID: body.sessionID, cancelled: cancelled)
    }
}

/// Registers the REST per-tool cancellation endpoint.
private func registerChatToolCancelRoute(_ app: Application) {
    app.post(
        PathComponent.constant(ServerPaths.chat),
        PathComponent.constant(ServerPaths.toolCancel)
    ) { req async throws -> ToolCancelResponse in
        let body = try req.content.decode(ToolCancelRequest.self)
        let cancelled = try await cancelInFlightToolCall(
            callID: body.callID,
            sessionID: body.sessionID,
            reason: body.resolvedReason,
            context: req.application.runeWeaver
        )
        return ToolCancelResponse(
            sessionID: body.sessionID,
            callID: body.resolvedCallID ?? body.callID,
            cancelled: cancelled
        )
    }
}

/// Spawns the REST liveness heartbeat broadcast for one in-flight turn. context:
/// Server context owning the WebSocket hub.
private func startRESTChatHeartbeat(context: ServerContext, sessionID: UUID) -> Task<Void, Never> {
    Task { [context, sessionID] in
        // REST has no owning socket for multi-viewer turns so it broadcasts the session-tagged
        // heartbeat while the WebSocket path targets one socket.
        while !Task.isCancelled {
            do {
                try await Task.sleep(nanoseconds: WSTurnAlive.intervalNanoseconds)
            } catch {
                break
            }
            if Task.isCancelled {
                break
            }
            if let alive = WSTurnAlive.frameText(sessionID: sessionID) {
                await context.hub.broadcast(text: alive)
            }
        }
    }
}
