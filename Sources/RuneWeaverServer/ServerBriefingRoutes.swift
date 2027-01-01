// Rune Weaver Server — REST routes for Dashboard Briefings & Alerts (`/briefings`).

import Foundation
import RuneWeaverCore
import Vapor

/// Response envelope for `GET /briefings`.
public struct BriefingsListResponse: Content, Sendable, Equatable {
    public let briefings: [BriefingItem]
    public let unreadCount: Int
    public let totalCount: Int

    public init(briefings: [BriefingItem], unreadCount: Int, totalCount: Int) {
        self.briefings = briefings
        self.unreadCount = unreadCount
        self.totalCount = totalCount
    }
}

/// Response envelope for `POST /briefings/:id/dismiss`.
public struct BriefingDismissResponse: Content, Sendable, Equatable {
    public let dismissed: Bool
    public let id: UUID

    public init(dismissed: Bool, id: UUID) {
        self.dismissed = dismissed
        self.id = id
    }
}

/// Response envelope for `POST /briefings/dismiss-all`.
public struct BriefingDismissAllResponse: Content, Sendable, Equatable {
    public let dismissedCount: Int

    public init(dismissedCount: Int) {
        self.dismissedCount = dismissedCount
    }
}

/// Registers `/briefings` routes (list, dismiss, dismiss-all).
func registerBriefingRoutes(_ app: Application) {
    let group = app.grouped(PathComponent.constant(ServerPaths.briefings))

    group.get { req async throws -> BriefingsListResponse in
        let rawStatus = (req.query[String.self, at: "status"] ?? "unread")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let status = BriefingStatusFilter(rawValue: rawStatus) ?? .unread
        let spaceID: UUID?
        if let rawSpace = req.query[String.self, at: "spaceId"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawSpace.isEmpty
        {
            guard let parsed = UUID(uuidString: rawSpace) else {
                throw Abort(.badRequest, reason: "spaceId must be a UUID")
            }
            spaceID = parsed
        } else {
            spaceID = nil
        }
        let limit = req.query[Int.self, at: "limit"] ?? BriefingBounds.defaultListLimit
        let store = req.application.runeWeaver.briefings
        let items = await store.list(status: status, spaceID: spaceID, limit: limit)
        let unread = await store.unreadCount()
        let total = await store.totalCount()
        return BriefingsListResponse(briefings: items, unreadCount: unread, totalCount: total)
    }

    group.post(PathComponent.constant(ServerPaths.dismissAll)) { req async -> BriefingDismissAllResponse in
        let context = req.application.runeWeaver
        let count = await context.briefings.dismissAll()
        await context.hub.broadcastBriefingsChanged()
        return BriefingDismissAllResponse(dismissedCount: count)
    }

    group.post(PathComponent.parameter("id"), PathComponent.constant(ServerPaths.dismiss)) { req async throws -> BriefingDismissResponse in
        guard let rawID = req.parameters.get("id"), let id = UUID(uuidString: rawID) else {
            throw Abort(.badRequest, reason: "id must be a UUID")
        }
        let context = req.application.runeWeaver
        let ok = await context.briefings.dismiss(id: id)
        guard ok else {
            throw Abort(.notFound, reason: "Unknown briefing \(rawID)")
        }
        await context.hub.broadcastBriefingsChanged(briefingID: id)
        return BriefingDismissResponse(dismissed: true, id: id)
    }
}
