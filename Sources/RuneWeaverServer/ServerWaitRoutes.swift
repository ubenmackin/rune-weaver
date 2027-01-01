// Rune Weaver Server — REST routes for async wait-for-reply workflows (`/waits`).

import Foundation
import RuneWeaverCore
import Vapor

public struct WaitConditionDTO: Content, Sendable, Equatable {
    public let id: String
    public let title: String
    public let channel: String
    public let expectedSender: String?
    public let subjectOrKeyword: String?
    public let emailAccount: String?
    public let chatId: String?
    public let resumePrompt: String
    public let timeoutPrompt: String?
    public let status: String
    public let expiresAt: String
    public let originSessionId: String?
    public let spaceId: String?
    public let goalId: String?
    public let matchedSummary: String?
    public let createdAt: String
    public let updatedAt: String
    public let resolvedAt: String?

    init(from wait: WaitCondition) {
        let iso = ISO8601DateFormatter()
        self.id = wait.id.uuidString
        self.title = wait.title
        self.channel = wait.channel.rawValue
        self.expectedSender = wait.expectedSender
        self.subjectOrKeyword = wait.subjectOrKeyword
        self.emailAccount = wait.emailAccount
        self.chatId = wait.chatID
        self.resumePrompt = wait.resumePrompt
        self.timeoutPrompt = wait.timeoutPrompt
        self.status = wait.status.rawValue
        self.expiresAt = iso.string(from: wait.expiresAt)
        self.originSessionId = wait.originSessionID?.uuidString
        self.spaceId = wait.spaceID?.uuidString
        self.goalId = wait.goalID?.uuidString
        self.matchedSummary = wait.matchedSummary
        self.createdAt = iso.string(from: wait.createdAt)
        self.updatedAt = iso.string(from: wait.updatedAt)
        self.resolvedAt = wait.resolvedAt.map { iso.string(from: $0) }
    }
}

public struct WaitListResponseDTO: Content, Sendable, Equatable {
    public let waits: [WaitConditionDTO]
}

/// Registers owner-protected `/waits` routes.
public func registerWaitRoutes(_ app: Application) {
    let group = app.grouped("waits")

    group.get { req async throws -> WaitListResponseDTO in
        let includeResolved = (try? req.query.get(Bool.self, at: "includeResolved")) ?? true
        let waits = try await req.application.runeWeaver.waits.list(includeResolved: includeResolved)
        return WaitListResponseDTO(waits: waits.map(WaitConditionDTO.init(from:)))
    }

    group.post(":id", "cancel") { req async throws -> WaitConditionDTO in
        guard let raw = req.parameters.get("id"), let id = UUID(uuidString: raw) else {
            throw Abort(.badRequest, reason: "Invalid wait UUID.")
        }
        let ctx = req.application.runeWeaver
        guard let cancelled = try await ctx.waits.cancel(id: id) else {
            throw Abort(.notFound, reason: "Active wait condition not found.")
        }
        await ctx.hub.broadcastWaitsChanged(waitID: cancelled.id)
        return WaitConditionDTO(from: cancelled)
    }

    group.delete(":id") { req async throws -> HTTPStatus in
        guard let raw = req.parameters.get("id"), let id = UUID(uuidString: raw) else {
            throw Abort(.badRequest, reason: "Invalid wait UUID.")
        }
        let ctx = req.application.runeWeaver
        let deleted = try await ctx.waits.delete(id: id)
        guard deleted else {
            throw Abort(.notFound, reason: "Wait condition not found.")
        }
        await ctx.hub.broadcastWaitsChanged(waitID: id)
        return .noContent
    }
}
