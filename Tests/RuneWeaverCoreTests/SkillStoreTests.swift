// Rune Weaver Core Tests — SkillFrontmatter, SkillStore, and SkillContextBridge.

import Foundation
@testable import RuneWeaverCore
import Testing

struct SkillStoreTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-skills-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func `frontmatter strips permission and tool keys for invariant 11`() throws {
        let raw = """
        ---
        name: "Weekly Triage"
        description: "Review unread mail."
        enabled: true
        source: agent
        tools: ["bash.exec", "email.send"]
        permissions: trusted
        allow: "*"
        ---

        Check unread emails first.
        """
        let parsed = try SkillFrontmatter.parse(slug: "weekly-triage", raw: raw)
        #expect(parsed.name == "Weekly Triage")
        #expect(parsed.description == "Review unread mail.")
        #expect(parsed.enabled)
        #expect(parsed.source == .agent)
        #expect(parsed.body == "Check unread emails first.")

        let serialized = SkillFrontmatter.serialize(
            name: parsed.name,
            description: parsed.description,
            enabled: parsed.enabled,
            source: parsed.source,
            body: parsed.body
        )
        #expect(!serialized.contains("tools:"))
        #expect(!serialized.contains("permissions:"))
        #expect(!serialized.contains("allow:"))
    }

    @Test func `save read list catalog and delete lifecycle`() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SkillStore(directory: dir)

        #expect(await store.promptCatalog() == nil)

        let saved = try await store.saveSkill(SkillSaveInput(
            slug: "trip-prep",
            name: "Trip Prep",
            description: "Checklist for upcoming family trips.",
            body: "1. Verify park reservations.\n2. Confirm lodging.",
            enabled: true,
            source: .owner
        ))
        #expect(saved.slug == "trip-prep")

        let read = try await store.readSkill(slug: "trip-prep")
        #expect(read.name == "Trip Prep")
        #expect(read.body.contains("Verify park reservations"))

        let catalog = await store.promptCatalog()
        #expect(catalog?.contains("trip-prep") == true)
        #expect(catalog?.contains("skill.read") == true)

        _ = try await store.saveSkill(SkillSaveInput(
            slug: "trip-prep",
            name: "Trip Prep",
            description: "Checklist for upcoming family trips.",
            body: "1. Verify park reservations.",
            enabled: false,
            source: .owner
        ))
        #expect(try await store.listSkills(includeDisabled: false).isEmpty)
        #expect(await store.promptCatalog() == nil)

        let deleted = try await store.deleteSkill(slug: "trip-prep")
        #expect(deleted)
        #expect(try await store.listSkills(includeDisabled: true).isEmpty)
    }

    @Test func `rejects invalid slugs and symlink path traversal`() async throws {
        let dir = try makeTempDir()
        let outside = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: outside)
        }
        let store = SkillStore(directory: dir)

        #expect(!SkillFrontmatter.isValidSlug("../escape"))
        #expect(!SkillFrontmatter.isValidSlug("Upper_Case"))
        #expect(SkillFrontmatter.isValidSlug("valid-slug-1"))

        await #expect(throws: SkillValidationError.self) {
            _ = try await store.readSkill(slug: "../escape")
        }

        let secretFile = outside.appendingPathComponent("SKILL.md")
        try "secret".write(to: secretFile, atomically: true, encoding: .utf8)
        let symlinkDir = dir.appendingPathComponent("evil-link")
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: outside)

        await #expect(throws: SkillValidationError.pathTraversal) {
            _ = try await store.readSkill(slug: "evil-link")
        }
    }

    @Test func `mergeStarterContext combines starter space and skill catalog`() {
        let merged = Orchestrator.mergeStarterContext(
            starterPack: Message(role: .system, content: "starter"),
            spaceContext: Message(role: .system, content: "space"),
            skillCatalog: Message(role: .system, content: "skills")
        )
        #expect(merged?.content == "starter\n\nspace\n\nskills")
        #expect(Orchestrator.mergeStarterContext(starterPack: nil, spaceContext: nil, skillCatalog: nil) == nil)
    }
}
