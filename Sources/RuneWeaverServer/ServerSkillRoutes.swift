// Rune Weaver Server — REST routes for curated SKILL.md playbooks (`/skills`).

import Foundation
import RuneWeaverCore
import Vapor

public struct SkillSummaryDTO: Content, Sendable, Equatable {
    public let slug: String
    public let name: String
    public let description: String
    public let enabled: Bool
    public let source: String
    public let updatedAt: String

    init(from summary: SkillSummary) {
        self.slug = summary.slug
        self.name = summary.name
        self.description = summary.description
        self.enabled = summary.enabled
        self.source = summary.source.rawValue
        self.updatedAt = ISO8601DateFormatter().string(from: summary.updatedAt)
    }
}

public struct SkillDocumentDTO: Content, Sendable, Equatable {
    public let slug: String
    public let name: String
    public let description: String
    public let enabled: Bool
    public let source: String
    public let updatedAt: String
    public let body: String

    init(from doc: SkillDocument) {
        self.slug = doc.slug
        self.name = doc.name
        self.description = doc.description
        self.enabled = doc.enabled
        self.source = doc.source.rawValue
        self.updatedAt = ISO8601DateFormatter().string(from: doc.updatedAt)
        self.body = doc.body
    }
}

public struct SkillListResponseDTO: Content, Sendable, Equatable {
    public let skills: [SkillSummaryDTO]
}

struct CreateSkillRequestDTO: Content, Sendable {
    let slug: String?
    let name: String
    let description: String?
    let body: String
    let enabled: Bool?
}

struct UpdateSkillRequestDTO: Content, Sendable {
    let name: String?
    let description: String?
    let body: String?
    let enabled: Bool?
}

/// Registers owner-protected `/skills` CRUD routes.
public func registerSkillRoutes(_ app: Application) {
    let group = app.grouped("skills")

    group.get { req async throws -> SkillListResponseDTO in
        let includeDisabled = (try? req.query.get(Bool.self, at: "includeDisabled")) ?? true
        let list = try await req.application.runeWeaver.skills.listSkills(includeDisabled: includeDisabled)
        return SkillListResponseDTO(skills: list.map(SkillSummaryDTO.init(from:)))
    }

    group.get(":slug") { req async throws -> SkillDocumentDTO in
        let slug = req.parameters.get("slug") ?? ""
        do {
            let doc = try await req.application.runeWeaver.skills.readSkill(slug: slug)
            return SkillDocumentDTO(from: doc)
        } catch let error as SkillValidationError {
            throw abortForSkillError(error)
        }
    }

    group.post { req async throws -> Response in
        let body = try req.content.decode(CreateSkillRequestDTO.self)
        let name = body.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawSlug = body.slug?.trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = (rawSlug?.isEmpty == false ? rawSlug : nil) ?? SkillFrontmatter.slugify(name)
        let ctx = req.application.runeWeaver
        if await (try? ctx.skills.readSkill(slug: slug)) != nil {
            throw Abort(.conflict, reason: SkillValidationError.alreadyExists(slug).localizedDescription)
        }
        do {
            let created = try await ctx.skills.saveSkill(SkillSaveInput(
                slug: slug,
                name: name,
                description: body.description ?? "",
                body: body.body,
                enabled: body.enabled ?? true,
                source: .owner
            ))
            await invalidateAfterSkillMutation(ctx: ctx, slug: created.slug)
            return try await SkillDocumentDTO(from: created).encodeResponse(status: .created, for: req)
        } catch let error as SkillValidationError {
            throw abortForSkillError(error)
        }
    }

    group.put(":slug") { req async throws -> SkillDocumentDTO in
        let slug = req.parameters.get("slug") ?? ""
        let patch = try req.content.decode(UpdateSkillRequestDTO.self)
        let ctx = req.application.runeWeaver
        do {
            let existing = try await ctx.skills.readSkill(slug: slug)
            let updated = try await ctx.skills.saveSkill(SkillSaveInput(
                slug: slug,
                name: patch.name ?? existing.name,
                description: patch.description ?? existing.description,
                body: patch.body ?? existing.body,
                enabled: patch.enabled ?? existing.enabled,
                source: existing.source
            ))
            await invalidateAfterSkillMutation(ctx: ctx, slug: updated.slug)
            return SkillDocumentDTO(from: updated)
        } catch let error as SkillValidationError {
            throw abortForSkillError(error)
        }
    }

    group.delete(":slug") { req async throws -> HTTPStatus in
        let slug = req.parameters.get("slug") ?? ""
        let ctx = req.application.runeWeaver
        do {
            let deleted = try await ctx.skills.deleteSkill(slug: slug)
            guard deleted else {
                throw Abort(.notFound, reason: SkillValidationError.notFound(slug).localizedDescription)
            }
            await invalidateAfterSkillMutation(ctx: ctx, slug: slug)
            return .noContent
        } catch let error as SkillValidationError {
            throw abortForSkillError(error)
        }
    }
}

private func invalidateAfterSkillMutation(ctx: ServerContext, slug: String) async {
    let cache = await ctx.memoryEngine.answerCache
    await cache.invalidateOnMemoryWrite()
    await ctx.hub.broadcastSkillsChanged(slug: slug)
}

private func abortForSkillError(_ error: SkillValidationError) -> Abort {
    switch error {
    case .notFound:
        Abort(.notFound, reason: error.localizedDescription)
    case .alreadyExists:
        Abort(.conflict, reason: error.localizedDescription)
    case .bodyTooLarge:
        Abort(.payloadTooLarge, reason: error.localizedDescription)
    case .invalidSlug, .invalidFrontmatter, .tooManySkills, .pathTraversal, .emptyName, .emptyBody:
        Abort(.badRequest, reason: error.localizedDescription)
    }
}
