// Rune Weaver Core — Disk-backed store for curated SKILL.md playbooks.

import Foundation

/// Disk-backed manager for `~/.runeweaver/skills/<slug>/SKILL.md`.
///
/// Resolves canonical symlinks before every read/write/delete to prevent path traversal, enforces
/// body-size and file-count caps, and exposes a compact bounded catalog for prefix-cache-safe
/// starter-slot injection.
public actor SkillStore: SkillManaging {
    public let directory: URL
    private let fileManager: FileManager

    public init(directory: URL = SkillStore.defaultSkillsDirectory(), fileManager: FileManager = .default) {
        self.directory = directory.standardizedFileURL
        self.fileManager = fileManager
    }

    /// Default root directory (`~/.runeweaver/skills`).
    public static func defaultSkillsDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".runeweaver/skills", isDirectory: true)
    }

    public func listSkills(includeDisabled: Bool = true) async throws -> [SkillSummary] {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: directory.path, isDirectory: &isDir), isDir.boolValue else {
            return []
        }
        let entries = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )
        var summaries: [SkillSummary] = []
        for entry in entries {
            let slug = entry.lastPathComponent
            guard SkillFrontmatter.isValidSlug(slug), let skillFile = try? resolveSkillFileURL(slug: slug, mustExist: true),
                  let raw = try? String(contentsOf: skillFile, encoding: .utf8),
                  let parsed = try? SkillFrontmatter.parse(slug: slug, raw: raw)
            else {
                continue
            }
            if !includeDisabled, !parsed.enabled { continue }
            let attrs = try? fileManager.attributesOfItem(atPath: skillFile.path)
            let updatedAt = (attrs?[.modificationDate] as? Date) ?? Date()
            summaries.append(SkillSummary(
                slug: slug,
                name: parsed.name,
                description: parsed.description,
                enabled: parsed.enabled,
                source: parsed.source,
                updatedAt: updatedAt
            ))
        }
        return summaries.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func readSkill(slug: String) async throws -> SkillDocument {
        let skillFile = try resolveSkillFileURL(slug: slug, mustExist: true)
        guard fileManager.fileExists(atPath: skillFile.path) else {
            throw SkillValidationError.notFound(slug)
        }
        let raw = try String(contentsOf: skillFile, encoding: .utf8)
        let parsed = try SkillFrontmatter.parse(slug: slug, raw: raw)
        let attrs = try? fileManager.attributesOfItem(atPath: skillFile.path)
        let updatedAt = (attrs?[.modificationDate] as? Date) ?? Date()
        return SkillDocument(
            slug: slug,
            name: parsed.name,
            description: parsed.description,
            enabled: parsed.enabled,
            source: parsed.source,
            updatedAt: updatedAt,
            body: parsed.body
        )
    }

    public func saveSkill(_ input: SkillSaveInput) async throws -> SkillDocument {
        guard SkillFrontmatter.isValidSlug(input.slug) else {
            throw SkillValidationError.invalidSlug(input.slug)
        }
        let name = input.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw SkillValidationError.emptyName
        }
        let body = input.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            throw SkillValidationError.emptyBody
        }
        let byteCount = body.utf8.count
        guard byteCount <= SkillFrontmatter.maxBodyBytes else {
            throw SkillValidationError.bodyTooLarge(byteCount)
        }

        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let skillFile = try resolveSkillFileURL(slug: input.slug, mustExist: false)
        let isNew = !fileManager.fileExists(atPath: skillFile.path)
        if isNew {
            let existing = try await listSkills(includeDisabled: true)
            if existing.count >= SkillFrontmatter.maxSkillsCount {
                throw SkillValidationError.tooManySkills(SkillFrontmatter.maxSkillsCount)
            }
        }

        let skillDir = skillFile.deletingLastPathComponent()
        try fileManager.createDirectory(at: skillDir, withIntermediateDirectories: true)
        try ensureInsideRoot(skillDir)

        let description = input.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let serialized = SkillFrontmatter.serialize(
            name: name,
            description: description,
            enabled: input.enabled,
            source: input.source,
            body: body
        )
        guard let data = serialized.data(using: .utf8) else {
            throw SkillValidationError.invalidFrontmatter("Could not encode UTF-8 content.")
        }
        try data.write(to: skillFile, options: [.atomic])
        let now = Date()
        return SkillDocument(
            slug: input.slug,
            name: String(name.prefix(SkillFrontmatter.maxNameChars)),
            description: String(description.prefix(SkillFrontmatter.maxDescriptionChars)),
            enabled: input.enabled,
            source: input.source,
            updatedAt: now,
            body: body
        )
    }

    public func deleteSkill(slug: String) async throws -> Bool {
        guard SkillFrontmatter.isValidSlug(slug) else {
            throw SkillValidationError.invalidSlug(slug)
        }
        let skillDir = directory.appendingPathComponent(slug, isDirectory: true)
        guard fileManager.fileExists(atPath: skillDir.path) else {
            return false
        }
        try ensureInsideRoot(skillDir)
        try fileManager.removeItem(at: skillDir)
        return true
    }

    /// Builds a compact, bounded catalog of enabled playbooks for starter-slot injection.
    /// Returns `nil` when no enabled playbooks exist (zero token cost).
    public func promptCatalog() async -> String? {
        guard let summaries = try? await listSkills(includeDisabled: false), !summaries.isEmpty else {
            return nil
        }
        let header = "[Available Playbooks]\nCall `skill.read` with a slug when a request matches one of these saved procedures:"
        var lines = [header]
        var totalChars = header.count
        var count = 0

        for summary in summaries {
            guard count < SkillFrontmatter.maxCatalogEntries else { break }
            let desc = summary.description.trimmingCharacters(in: .whitespacesAndNewlines)
            let line = desc.isEmpty
                ? "- \(summary.slug): \(summary.name)"
                : "- \(summary.slug): \(summary.name) — \(desc)"
            let projected = totalChars + 1 + line.count
            if projected > SkillFrontmatter.maxCatalogChars {
                if count == 0 {
                    let allowed = max(16, SkillFrontmatter.maxCatalogChars - totalChars - 2)
                    lines.append(String(line.prefix(allowed)) + "…")
                }
                break
            }
            lines.append(line)
            totalChars = projected
            count += 1
        }
        return lines.count > 1 ? lines.joined(separator: "\n") : nil
    }

    // MARK: - Path Safety

    private func resolveSkillFileURL(slug: String, mustExist: Bool) throws -> URL {
        guard SkillFrontmatter.isValidSlug(slug) else {
            throw SkillValidationError.invalidSlug(slug)
        }
        let skillDir = directory.appendingPathComponent(slug, isDirectory: true)
        let skillFile = skillDir.appendingPathComponent("SKILL.md", isDirectory: false)
        if mustExist {
            guard fileManager.fileExists(atPath: skillFile.path) else {
                throw SkillValidationError.notFound(slug)
            }
        }
        try ensureInsideRoot(skillDir)
        if fileManager.fileExists(atPath: skillFile.path) {
            try ensureInsideRoot(skillFile)
        }
        return skillFile
    }

    private func ensureInsideRoot(_ target: URL) throws {
        let rootResolved = directory.resolvingSymlinksInPath().standardizedFileURL.path
        let targetResolved = target.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPrefix = rootResolved.hasSuffix("/") ? rootResolved : rootResolved + "/"
        guard targetResolved == rootResolved || targetResolved.hasPrefix(rootPrefix) else {
            throw SkillValidationError.pathTraversal
        }
    }
}
