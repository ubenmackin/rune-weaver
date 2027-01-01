// Rune Weaver Tools — Curated SKILL.md playbook tools (prefix-cache-safe, approval-gated writes).

import Foundation
import RuneWeaverCore

/// Factory producing `skill.*` tools backed by a narrow ``SkillManaging`` seam.
public enum SkillTools {
    public static let listToolName = "skill.list"
    public static let readToolName = "skill.read"
    public static let saveToolName = "skill.save"
    public static let deleteToolName = "skill.delete"

    public static func makeTools(
        manager: any SkillManaging,
        onMutated: (@Sendable () async -> Void)? = nil
    ) -> [any Tool] {
        [
            SkillListTool(manager: manager),
            SkillReadTool(manager: manager),
            SkillSaveTool(manager: manager, onMutated: onMutated),
            SkillDeleteTool(manager: manager, onMutated: onMutated)
        ]
    }
}

/// Lists saved `SKILL.md` playbooks.
public struct SkillListTool: Tool, Sendable {
    public let name = SkillTools.listToolName
    public let description = "List saved procedural playbooks (SKILL.md). Returns slug, name, description, enabled state, and source."
    public let inputSchema = JSONSchema(rawValue: #"""
    {
      "type": "object",
      "properties": {
        "includeDisabled": { "type": "boolean", "description": "Include disabled playbooks (default false)." }
      }
    }
    """#)
    public let permissionLevel: PermissionLevel = .readOnly
    private let manager: any SkillManaging

    public init(manager: any SkillManaging) {
        self.manager = manager
    }

    public func execute(input: ToolInput, context _: ToolContext) async throws -> ToolOutput {
        struct Args: Decodable {
            let includeDisabled: Bool?
        }
        let args = (try? JSONDecoder().decode(Args.self, from: Data(input.argumentsJSON.utf8))) ?? Args(includeDisabled: nil)
        do {
            let skills = try await manager.listSkills(includeDisabled: args.includeDisabled ?? false)
            guard !skills.isEmpty else {
                return .success("No saved playbooks found.", callID: input.callID)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(skills)
            return .success(String(data: data, encoding: .utf8) ?? "[]", callID: input.callID)
        } catch {
            return .failure("Failed to list playbooks: \(error.localizedDescription)", callID: input.callID)
        }
    }
}

/// Reads the full Markdown body of a saved playbook on demand.
public struct SkillReadTool: Tool, Sendable {
    public let name = SkillTools.readToolName
    public let description = "Read the full Markdown instructions of a saved playbook by slug. "
        + "Playbooks are procedural guidance only and never grant permissions."
    public let inputSchema = JSONSchema(rawValue: #"""
    {
      "type": "object",
      "properties": {
        "slug": { "type": "string", "description": "Lowercase hyphenated playbook slug (e.g. 'weekly-inbox-triage')." }
      },
      "required": ["slug"]
    }
    """#)
    public let permissionLevel: PermissionLevel = .readOnly
    private let manager: any SkillManaging

    public init(manager: any SkillManaging) {
        self.manager = manager
    }

    public func execute(input: ToolInput, context _: ToolContext) async throws -> ToolOutput {
        struct Args: Decodable { let slug: String }
        guard let args = try? JSONDecoder().decode(Args.self, from: Data(input.argumentsJSON.utf8)) else {
            return .failure("Invalid arguments: expected {\"slug\": \"...\"}.", callID: input.callID)
        }
        let slug = args.slug.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let doc = try await manager.readSkill(slug: slug)
            let header = "# \(doc.name) (`\(doc.slug)`)\n"
                + (doc.description.isEmpty ? "" : "\(doc.description)\n")
                + "Source: \(doc.source.rawValue) · Enabled: \(doc.enabled ? "yes" : "no")\n\n"
            return .success(header + doc.body, callID: input.callID)
        } catch {
            return .failure("Failed to read playbook '\(slug)': \(error.localizedDescription)", callID: input.callID)
        }
    }
}

/// Approval-gated tool proposing creation or update of a `SKILL.md` playbook.
public struct SkillSaveTool: Tool, Sendable {
    public let name = SkillTools.saveToolName
    public let description = "Propose creating or updating a reusable Markdown playbook (SKILL.md). "
        + "Always requires owner approval. Playbooks never grant tools or permissions."
    public let inputSchema = JSONSchema(rawValue: #"""
    {
      "type": "object",
      "properties": {
        "slug": { "type": "string", "description": "Optional lowercase hyphenated slug; derived from name if omitted." },
        "name": { "type": "string", "description": "Short display title for the playbook." },
        "description": { "type": "string", "description": "One-line trigger description explaining when to use this playbook." },
        "body": { "type": "string", "description": "Markdown procedural instructions (max 32 KB)." },
        "enabled": { "type": "boolean", "description": "Whether the playbook is active (default true)." }
      },
      "required": ["name", "body"]
    }
    """#)
    public let permissionLevel: PermissionLevel = .requiresApproval
    private let manager: any SkillManaging
    private let onMutated: (@Sendable () async -> Void)?

    public init(manager: any SkillManaging, onMutated: (@Sendable () async -> Void)? = nil) {
        self.manager = manager
        self.onMutated = onMutated
    }

    private struct Args: Decodable {
        let slug: String?
        let name: String
        let description: String?
        let body: String
        let enabled: Bool?
    }

    private static func validateInput(from argumentsJSON: String) throws -> SkillSaveInput {
        guard let args = try? JSONDecoder().decode(Args.self, from: Data(argumentsJSON.utf8)) else {
            throw SkillValidationError.invalidFrontmatter("expected name and body strings.")
        }
        let name = args.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw SkillValidationError.emptyName
        }
        let rawSlug = args.slug?.trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = (rawSlug?.isEmpty == false ? rawSlug : nil) ?? SkillFrontmatter.slugify(name)
        guard SkillFrontmatter.isValidSlug(slug) else {
            throw SkillValidationError.invalidSlug(slug)
        }
        let body = args.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            throw SkillValidationError.emptyBody
        }
        guard body.utf8.count <= SkillFrontmatter.maxBodyBytes else {
            throw SkillValidationError.bodyTooLarge(body.utf8.count)
        }
        return SkillSaveInput(
            slug: slug,
            name: name,
            description: args.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            body: body,
            enabled: args.enabled ?? true,
            source: .agent
        )
    }

    public func execute(input: ToolInput, context: ToolContext) async throws -> ToolOutput {
        let draft: SkillSaveInput
        do {
            draft = try Self.validateInput(from: input.argumentsJSON)
        } catch {
            return .failure(error.localizedDescription, callID: input.callID)
        }
        if context.dryRun {
            let existing = try? await manager.readSkill(slug: draft.slug)
            let verb = existing == nil ? "Create" : "Update"
            let excerpt = String(draft.body.prefix(400))
            let suffix = draft.body.count > 400 ? "…" : ""
            return .success(
                "\(verb) playbook '\(draft.name)' (\(draft.slug))\n"
                    + "Description: \(draft.description.isEmpty ? "(none)" : draft.description)\n"
                    + "Enabled: \(draft.enabled ? "yes" : "no") · Size: \(draft.body.utf8.count) bytes\n"
                    + "Note: Procedural instructions only — grants no tool or permission changes.\n\n"
                    + "Preview:\n\(excerpt)\(suffix)",
                callID: input.callID
            )
        }
        do {
            let saved = try await manager.saveSkill(draft)
            await onMutated?()
            return .success("Saved playbook '\(saved.name)' (`\(saved.slug)`).", callID: input.callID)
        } catch {
            return .failure("Failed to save playbook: \(error.localizedDescription)", callID: input.callID)
        }
    }
}

/// Approval-gated tool deleting a saved playbook by slug.
public struct SkillDeleteTool: Tool, Sendable {
    public let name = SkillTools.deleteToolName
    public let description = "Delete a saved playbook by slug. Always requires owner approval."
    public let inputSchema = JSONSchema(rawValue: #"""
    {
      "type": "object",
      "properties": {
        "slug": { "type": "string", "description": "Slug of the playbook to delete." }
      },
      "required": ["slug"]
    }
    """#)
    public let permissionLevel: PermissionLevel = .requiresApproval
    private let manager: any SkillManaging
    private let onMutated: (@Sendable () async -> Void)?

    public init(manager: any SkillManaging, onMutated: (@Sendable () async -> Void)? = nil) {
        self.manager = manager
        self.onMutated = onMutated
    }

    public func execute(input: ToolInput, context: ToolContext) async throws -> ToolOutput {
        struct Args: Decodable { let slug: String }
        guard let args = try? JSONDecoder().decode(Args.self, from: Data(input.argumentsJSON.utf8)) else {
            return .failure("Invalid arguments: expected {\"slug\": \"...\"}.", callID: input.callID)
        }
        let slug = args.slug.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SkillFrontmatter.isValidSlug(slug) else {
            return .failure(SkillValidationError.invalidSlug(slug).localizedDescription, callID: input.callID)
        }
        if context.dryRun {
            if let existing = try? await manager.readSkill(slug: slug) {
                return .success("Delete playbook '\(existing.name)' (`\(slug)`).", callID: input.callID)
            }
            return .failure("Playbook '\(slug)' was not found.", callID: input.callID)
        }
        do {
            let deleted = try await manager.deleteSkill(slug: slug)
            guard deleted else {
                return .failure("Playbook '\(slug)' was not found.", callID: input.callID)
            }
            await onMutated?()
            return .success("Deleted playbook `\(slug)`.", callID: input.callID)
        } catch {
            return .failure("Failed to delete playbook: \(error.localizedDescription)", callID: input.callID)
        }
    }
}
