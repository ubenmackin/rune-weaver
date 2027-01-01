// Rune Weaver Server — Project Spaces REST surface (`/spaces`).

import Foundation
import RuneWeaverCore
import Vapor

// MARK: - DTOs

public struct SpaceSummaryDTO: Content, Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let summary: String
    public let brief: String
    public let status: String
    public let colorToken: String
    public let checklistDone: Int
    public let checklistTotal: Int
    public let sessionCount: Int
    public let goalCount: Int
    public let jobCount: Int
    public let monitorCount: Int
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        space: Space,
        checklistDone: Int = 0,
        checklistTotal: Int = 0,
        sessionCount: Int = 0,
        goalCount: Int = 0,
        jobCount: Int = 0,
        monitorCount: Int = 0
    ) {
        self.id = space.id
        self.name = space.name
        self.summary = space.summary
        self.brief = space.brief
        self.status = space.status.rawValue
        self.colorToken = space.colorToken ?? SpaceBounds.defaultColorToken
        self.checklistDone = checklistDone
        self.checklistTotal = checklistTotal
        self.sessionCount = sessionCount
        self.goalCount = goalCount
        self.jobCount = jobCount
        self.monitorCount = monitorCount
        self.createdAt = space.createdAt
        self.updatedAt = space.updatedAt
    }
}

public struct SpaceItemDTO: Content, Sendable, Equatable {
    public let id: UUID
    public let spaceId: UUID
    public let kind: String
    public let title: String
    public let body: String
    public let isDone: Bool
    public let sortOrder: Int
    public let createdAt: Date
    public let updatedAt: Date

    public init(_ item: SpaceItem) {
        self.id = item.id
        self.spaceId = item.spaceID
        self.kind = item.kind.rawValue
        self.title = item.title
        self.body = item.body
        self.isDone = item.isDone
        self.sortOrder = item.sortOrder
        self.createdAt = item.createdAt
        self.updatedAt = item.updatedAt
    }
}

public struct SpacesListResponse: Content, Sendable, Equatable {
    public let spaces: [SpaceSummaryDTO]
    public let count: Int

    public init(spaces: [SpaceSummaryDTO]) {
        self.spaces = spaces
        self.count = spaces.count
    }
}

public struct SpaceLinkedJobDTO: Content, Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let schedule: String
    public let runAt: Date?
    public let firedAt: Date?
    public let enabled: Bool
    public let createdBy: String
    public let isMonitor: Bool
    public let monitorState: MonitorStateSummary?

    public init(_ job: SchedulerJob, monitorState: MonitorStateSummary? = nil) {
        self.id = job.id
        self.name = job.name
        self.schedule = job.schedule
        self.runAt = job.runAt
        self.firedAt = job.firedAt
        self.enabled = job.enabled
        self.createdBy = job.createdBy.rawValue
        self.isMonitor = job.isMonitor
        self.monitorState = monitorState
    }
}

public struct SpaceDetailDTO: Content, Sendable, Equatable {
    public let space: SpaceSummaryDTO
    public let items: [SpaceItemDTO]
    public let sessions: [SessionSummary]
    public let goals: [GoalDTO]
    public let jobs: [SpaceLinkedJobDTO]
}

public struct CreateSpaceRequest: Content, Equatable {
    public let name: String
    public let summary: String?
    public let brief: String?
    public let colorToken: String?
}

public struct UpdateSpaceRequest: Content, Equatable {
    public let name: String?
    public let summary: String?
    public let brief: String?
    public let status: String?
    public let colorToken: String?
}

public struct CreateSpaceItemRequest: Content, Equatable {
    public let kind: String
    public let title: String
    public let body: String?
    public let isDone: Bool?
}

public struct UpdateSpaceItemRequest: Content, Equatable {
    public let title: String?
    public let body: String?
    public let isDone: Bool?
    public let sortOrder: Int?
}

// MARK: - Error Mapping & Hydration

private func mapSpaceError(_ error: SpaceStoreError) -> Abort {
    switch error {
    case let .notFound(message):
        Abort(.notFound, reason: message)
    case let .invalidField(message), let .limitExceeded(message):
        Abort(.badRequest, reason: message)
    case let .databaseError(message):
        Abort(.internalServerError, reason: message)
    }
}

private func buildSpaceDetail(space: Space, context: ServerContext) async throws -> SpaceDetailDTO {
    let items = try await context.spaces.listItems(spaceID: space.id)
    let checklistItems = items.filter { $0.kind == .checklist }
    let checklistDone = checklistItems.filter(\.isDone).count
    let sessions = await context.conversations.listSessions().filter { $0.spaceID == space.id && !$0.isArchived }
    let allGoals = await (try? context.goals.list(status: nil)) ?? []
    let linkedGoals = allGoals.filter { $0.spaceID == space.id }
    var goalDTOs: [GoalDTO] = []
    goalDTOs.reserveCapacity(linkedGoals.count)
    for goal in linkedGoals {
        let steps = await (try? context.goals.steps(goalID: goal.id)) ?? []
        let isPlanning = await context.goalEngine.isPlanning(goalID: goal.id)
        goalDTOs.append(GoalDTO(goal: goal, steps: steps, isPlanning: isPlanning))
    }
    let monitorMap = await context.monitorStates.allStates()
    let linkedJobs = await context.scheduler.list().filter { $0.spaceID == space.id }
    let jobs = linkedJobs.map { job in
        SpaceLinkedJobDTO(job, monitorState: job.isMonitor ? monitorMap[job.id]?.summary : nil)
    }
    let monitorCount = linkedJobs.filter(\.isMonitor).count
    let summary = SpaceSummaryDTO(
        space: space,
        checklistDone: checklistDone,
        checklistTotal: checklistItems.count,
        sessionCount: sessions.count,
        goalCount: goalDTOs.count,
        jobCount: jobs.count,
        monitorCount: monitorCount
    )
    return SpaceDetailDTO(
        space: summary,
        items: items.map(SpaceItemDTO.init),
        sessions: sessions,
        goals: goalDTOs,
        jobs: jobs
    )
}

private func notifySpacesMutated(context: ServerContext, spaceID: UUID? = nil) async {
    await context.memoryEngine.answerCache.invalidateOnMemoryWrite()
    await context.hub.broadcastSpacesChanged(spaceID: spaceID)
}

// MARK: - Routes

func registerSpaceRoutes(_ app: Application) {
    let spaces = app.grouped(PathComponent.constant(ServerPaths.spaces))
    registerSpaceCRUDRoutes(on: spaces)
    registerSpaceItemRoutes(on: spaces)
}

private func registerSpaceCRUDRoutes(on spaces: RoutesBuilder) {
    registerSpaceListRoute(on: spaces)

    spaces.post { req async throws -> Response in
        let body = try req.content.decode(CreateSpaceRequest.self)
        let context = req.application.runeWeaver
        let created: Space
        do {
            created = try await context.spaces.create(
                name: body.name,
                summary: body.summary ?? "",
                brief: body.brief ?? "",
                colorToken: body.colorToken
            )
        } catch let error as SpaceStoreError {
            throw mapSpaceError(error)
        }
        await notifySpacesMutated(context: context, spaceID: created.id)
        let detail = try await buildSpaceDetail(space: created, context: context)
        let response = try await detail.encodeResponse(for: req)
        response.status = .created
        return response
    }

    spaces.get(PathComponent.parameter("id")) { req async throws -> SpaceDetailDTO in
        guard let raw = req.parameters.get("id"), let id = UUID(uuidString: raw) else {
            throw Abort(.badRequest, reason: "id must be a UUID")
        }
        let context = req.application.runeWeaver
        guard let space = try await context.spaces.get(id: id) else {
            throw Abort(.notFound, reason: "Unknown space \(raw)")
        }
        return try await buildSpaceDetail(space: space, context: context)
    }

    spaces.patch(PathComponent.parameter("id")) { req async throws -> SpaceDetailDTO in
        guard let raw = req.parameters.get("id"), let id = UUID(uuidString: raw) else {
            throw Abort(.badRequest, reason: "id must be a UUID")
        }
        let body = try req.content.decode(UpdateSpaceRequest.self)
        let parsedStatus: SpaceStatus?
        if let rawStatus = body.status?.trimmingCharacters(in: .whitespacesAndNewlines), !rawStatus.isEmpty {
            guard let status = SpaceStatus(rawValue: rawStatus.lowercased()) else {
                throw Abort(.badRequest, reason: "status must be 'active' or 'archived'")
            }
            parsedStatus = status
        } else {
            parsedStatus = nil
        }
        let context = req.application.runeWeaver
        let updated: Space
        do {
            updated = try await context.spaces.update(
                id: id,
                name: body.name,
                summary: body.summary,
                brief: body.brief,
                status: parsedStatus,
                colorToken: body.colorToken
            )
        } catch let error as SpaceStoreError {
            throw mapSpaceError(error)
        }
        await notifySpacesMutated(context: context, spaceID: id)
        return try await buildSpaceDetail(space: updated, context: context)
    }

    spaces.delete(PathComponent.parameter("id")) { req async throws -> HTTPStatus in
        guard let raw = req.parameters.get("id"), let id = UUID(uuidString: raw) else {
            throw Abort(.badRequest, reason: "id must be a UUID")
        }
        let context = req.application.runeWeaver
        let deleted = try await context.spaces.delete(id: id)
        guard deleted else {
            throw Abort(.notFound, reason: "Unknown space \(raw)")
        }
        await context.conversations.unlinkSpace(id)
        try? await context.goals.unlinkSpace(id)
        await context.scheduler.unlinkSpace(id)
        let unlinkedBriefings = await context.briefings.unlinkSpace(id)
        if unlinkedBriefings > 0 {
            await context.hub.broadcastBriefingsChanged()
        }
        await notifySpacesMutated(context: context, spaceID: id)
        return .noContent
    }
}

private func registerSpaceListRoute(on spaces: RoutesBuilder) {
    spaces.get { req async throws -> SpacesListResponse in
        let includeArchived = req.query[Bool.self, at: "includeArchived"] ?? false
        let context = req.application.runeWeaver
        let rows = try await context.spaces.list(includeArchived: includeArchived)
        let sessions = await context.conversations.listSessions().filter { !$0.isArchived }
        let goals = await (try? context.goals.list(status: nil)) ?? []
        let jobs = await context.scheduler.list()

        var summaries: [SpaceSummaryDTO] = []
        summaries.reserveCapacity(rows.count)
        for space in rows {
            let counts = try await context.spaces.checklistCounts(spaceID: space.id)
            let sessionCount = sessions.filter { $0.spaceID == space.id }.count
            let goalCount = goals.filter { $0.spaceID == space.id }.count
            let spaceJobs = jobs.filter { $0.spaceID == space.id }
            let jobCount = spaceJobs.count
            let monitorCount = spaceJobs.filter(\.isMonitor).count
            summaries.append(SpaceSummaryDTO(
                space: space,
                checklistDone: counts.done,
                checklistTotal: counts.total,
                sessionCount: sessionCount,
                goalCount: goalCount,
                jobCount: jobCount,
                monitorCount: monitorCount
            ))
        }
        return SpacesListResponse(spaces: summaries)
    }
}

private func registerSpaceItemRoutes(on spaces: RoutesBuilder) {
    spaces.post(PathComponent.parameter("id"), PathComponent.constant(ServerPaths.items)) { req async throws -> Response in
        guard let raw = req.parameters.get("id"), let spaceID = UUID(uuidString: raw) else {
            throw Abort(.badRequest, reason: "id must be a UUID")
        }
        let body = try req.content.decode(CreateSpaceItemRequest.self)
        guard let kind = SpaceItemKind(rawValue: body.kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) else {
            throw Abort(.badRequest, reason: "kind must be 'note', 'checklist', or 'link'")
        }
        let context = req.application.runeWeaver
        let item: SpaceItem
        do {
            item = try await context.spaces.addItem(
                spaceID: spaceID,
                kind: kind,
                title: body.title,
                body: body.body ?? "",
                isDone: body.isDone ?? false
            )
        } catch let error as SpaceStoreError {
            throw mapSpaceError(error)
        }
        await notifySpacesMutated(context: context, spaceID: spaceID)
        let response = try await SpaceItemDTO(item).encodeResponse(for: req)
        response.status = .created
        return response
    }

    spaces.patch(
        PathComponent.parameter("id"),
        PathComponent.constant(ServerPaths.items),
        PathComponent.parameter("itemId")
    ) { req async throws -> SpaceItemDTO in
        guard let rawSpace = req.parameters.get("id"), let spaceID = UUID(uuidString: rawSpace),
              let rawItem = req.parameters.get("itemId"), let itemID = UUID(uuidString: rawItem)
        else {
            throw Abort(.badRequest, reason: "id and itemId must be UUIDs")
        }
        let body = try req.content.decode(UpdateSpaceItemRequest.self)
        let context = req.application.runeWeaver
        let updated: SpaceItem
        do {
            updated = try await context.spaces.updateItem(
                spaceID: spaceID,
                itemID: itemID,
                title: body.title,
                body: body.body,
                isDone: body.isDone,
                sortOrder: body.sortOrder
            )
        } catch let error as SpaceStoreError {
            throw mapSpaceError(error)
        }
        await notifySpacesMutated(context: context, spaceID: spaceID)
        return SpaceItemDTO(updated)
    }

    spaces.delete(
        PathComponent.parameter("id"),
        PathComponent.constant(ServerPaths.items),
        PathComponent.parameter("itemId")
    ) { req async throws -> HTTPStatus in
        guard let rawSpace = req.parameters.get("id"), let spaceID = UUID(uuidString: rawSpace),
              let rawItem = req.parameters.get("itemId"), let itemID = UUID(uuidString: rawItem)
        else {
            throw Abort(.badRequest, reason: "id and itemId must be UUIDs")
        }
        let context = req.application.runeWeaver
        let deleted = try await context.spaces.deleteItem(spaceID: spaceID, itemID: itemID)
        guard deleted else {
            throw Abort(.notFound, reason: "Unknown space item \(rawItem)")
        }
        await notifySpacesMutated(context: context, spaceID: spaceID)
        return .noContent
    }
}
