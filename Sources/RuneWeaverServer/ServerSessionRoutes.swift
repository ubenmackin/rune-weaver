// Rune Weaver Server — Conversation session routes.

import Foundation
import RuneWeaverCore
import Vapor

/// Validates a session title once for the rename route.
func validatedSessionTitle(_ raw: String) throws -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
        throw Abort(.badRequest, reason: "title must not be empty")
    }
    guard trimmed.count <= UpdateSessionRequest.maxTitleLength else {
        throw Abort(.payloadTooLarge, reason: "title exceeds \(UpdateSessionRequest.maxTitleLength) characters")
    }
    return trimmed
}

/// Registers session listing, retrieval, renaming, and deletion routes.
/// - Parameter app: Application receiving the routes.
func registerSessionRoutes(_ app: Application) {
    let sessions = app.grouped(PathComponent.constant(ServerPaths.sessions))
    registerSessionReadRoutes(on: sessions)
    registerSessionPatchRoute(on: sessions)
    registerSessionLifecycleRoutes(on: sessions)
}

/// Registers the read-only session routes: list with filters, fetch, tool actions, and live turn.
private func registerSessionReadRoutes(on sessions: RoutesBuilder) {
    sessions.get { req async throws -> SessionsResponse in
        let includeArchived = req.query[Bool.self, at: "include_archived"] ?? false
        let rawSpaceFilter = req.query[String.self, at: "spaceId"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = await req.application.runeWeaver.conversations.listSessions()
        var filtered = includeArchived ? list : list.filter { !$0.isArchived }
        if let rawSpaceFilter, !rawSpaceFilter.isEmpty {
            if rawSpaceFilter.lowercased() == "unassigned" {
                filtered = filtered.filter { $0.spaceID == nil }
            } else if let spaceID = UUID(uuidString: rawSpaceFilter) {
                filtered = filtered.filter { $0.spaceID == spaceID }
            } else {
                throw Abort(.badRequest, reason: "spaceId must be a UUID or 'unassigned'")
            }
        }
        return SessionsResponse(sessions: filtered)
    }
    sessions.get(PathComponent.parameter("id")) { req async throws -> ConversationSession in
        guard let raw = req.parameters.get("id"), let id = UUID(uuidString: raw) else {
            throw Abort(.badRequest, reason: "id must be a UUID")
        }
        guard let session = await req.application.runeWeaver.conversations.session(id: id) else {
            throw Abort(.notFound, reason: "Unknown session \(raw)")
        }
        return session
    }
    sessions.get(PathComponent.parameter("id"), PathComponent.constant(ServerPaths.toolActions)) { req async throws -> SessionToolActionsResponse in
        guard let raw = req.parameters.get("id"), let id = UUID(uuidString: raw) else {
            throw Abort(.badRequest, reason: "id must be a UUID")
        }
        let context = req.application.runeWeaver
        guard let session = await context.conversations.session(id: id) else {
            throw Abort(.notFound, reason: "Unknown session \(raw)")
        }
        // Authoritative per-message records derived server-side with the
        // shared placeholder parser, ordered oldest message first so
        // clients never regex-parse placeholder lines themselves.
        let grouped = await context.conversations.toolActionsByMessage(for: id)
        let actions = session.messages.compactMap { message -> SessionMessageToolActions? in
            guard let list = grouped[message.id] else { return nil }
            // Carry the parent note's persisted creation time so reloads reconcile
            // to the same server instant that live done frames advertise.
            return SessionMessageToolActions(messageID: message.id, actions: list, completedAt: message.createdAt.timeIntervalSince1970)
        }
        return SessionToolActionsResponse(sessionID: id, actions: actions)
    }
    sessions.get(PathComponent.parameter("id"), PathComponent.constant(ServerPaths.liveTurn)) { req async throws -> LiveTurnResponse in
        guard let raw = req.parameters.get("id"), let id = UUID(uuidString: raw) else {
            throw Abort(.badRequest, reason: "id must be a UUID")
        }
        let context = req.application.runeWeaver
        if let snap = await context.activeTurns.liveSnapshot(for: id) {
            return LiveTurnResponse(
                active: true,
                sessionID: id,
                text: snap.text,
                reasoning: snap.reasoning,
                toolActions: snap.toolActions,
                totalTokens: snap.totalTokens,
                warnings: [],
                startedAt: nil
            )
        }
        return LiveTurnResponse(
            active: false,
            sessionID: id,
            text: "",
            reasoning: "",
            toolActions: [],
            totalTokens: nil,
            warnings: [],
            startedAt: nil
        )
    }
}

/// Registers the session rename and Space link/clear route with fail-closed validation.
private func registerSessionPatchRoute(on sessions: RoutesBuilder) {
    sessions.patch(PathComponent.parameter("id")) { req async throws -> Response in
        guard let raw = req.parameters.get("id"), let id = UUID(uuidString: raw) else {
            throw Abort(.badRequest, reason: "id must be a UUID")
        }
        let body = try req.content.decode(UpdateSessionRequest.self)
        let context = req.application.runeWeaver
        let wantsClearSpace = body.clearSpace == true
        guard body.title != nil || body.spaceId != nil || wantsClearSpace else {
            throw Abort(.badRequest, reason: "Provide at least one of title, spaceId, or clearSpace")
        }
        let validatedTitle: String? = try body.title.map { try validatedSessionTitle($0) }
        guard await context.conversations.session(id: id) != nil else {
            throw Abort(.notFound, reason: "Unknown session \(raw)")
        }
        // Validate every present field before any write so a bad Space patch
        // never half-applies a rename before failing with 404. `clearSpace`
        // wins over `spaceId`, so an ignored `spaceId` must not validate here.
        if !wantsClearSpace, let targetSpaceID = body.spaceId {
            guard try await context.spaces.get(id: targetSpaceID) != nil else {
                throw Abort(.notFound, reason: "Unknown space \(targetSpaceID)")
            }
        }
        if let validatedTitle {
            await context.conversations.updateTitle(id: id, title: validatedTitle)
        }
        if wantsClearSpace {
            await context.conversations.linkSession(id, toSpace: nil)
            await context.memoryEngine.answerCache.invalidateOnMemoryWrite()
            await context.hub.broadcastSpacesChanged()
        } else if let targetSpaceID = body.spaceId {
            await context.conversations.linkSession(id, toSpace: targetSpaceID)
            await context.memoryEngine.answerCache.invalidateOnMemoryWrite()
            await context.hub.broadcastSpacesChanged(spaceID: targetSpaceID)
        }
        return Response(status: .noContent)
    }
}

/// Registers the archive, unarchive, and delete session routes.
private func registerSessionLifecycleRoutes(on sessions: RoutesBuilder) {
    sessions.post(PathComponent.parameter("id"), PathComponent.constant(ServerPaths.archive)) { req async throws -> Response in
        guard let raw = req.parameters.get("id"), let id = UUID(uuidString: raw) else {
            throw Abort(.badRequest, reason: "id must be a UUID")
        }
        guard await req.application.runeWeaver.conversations.session(id: id) != nil else {
            throw Abort(.notFound, reason: "Unknown session \(raw)")
        }
        await req.application.runeWeaver.conversations.setSessionArchived(id: id, isArchived: true)
        return Response(status: .noContent)
    }
    sessions.post(PathComponent.parameter("id"), PathComponent.constant(ServerPaths.unarchive)) { req async throws -> Response in
        guard let raw = req.parameters.get("id"), let id = UUID(uuidString: raw) else {
            throw Abort(.badRequest, reason: "id must be a UUID")
        }
        guard await req.application.runeWeaver.conversations.session(id: id) != nil else {
            throw Abort(.notFound, reason: "Unknown session \(raw)")
        }
        await req.application.runeWeaver.conversations.setSessionArchived(id: id, isArchived: false)
        return Response(status: .noContent)
    }
    sessions.delete(PathComponent.parameter("id")) { req async throws -> Response in
        guard let raw = req.parameters.get("id"), let id = UUID(uuidString: raw) else {
            throw Abort(.badRequest, reason: "id must be a UUID")
        }
        // Single orchestrator entry point drops working memory and the
        // billed total together so deletes never leak token totals.
        await req.application.runeWeaver.orchestrator.removeSession(id: id)
        return Response(status: .noContent)
    }
}
