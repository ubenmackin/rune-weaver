// Rune Weaver Core — Curated SKILL.md playbook models, validation, and seams.

import Foundation

/// Who authored a saved playbook.
public enum SkillSource: String, Sendable, Codable, CaseIterable, Equatable {
    case owner
    case agent
}

/// Lightweight metadata describing one saved `SKILL.md` playbook.
public struct SkillSummary: Sendable, Codable, Equatable, Identifiable {
    public var id: String { slug }
    public let slug: String
    public let name: String
    public let description: String
    public let enabled: Bool
    public let source: SkillSource
    public let updatedAt: Date

    public init(
        slug: String,
        name: String,
        description: String,
        enabled: Bool = true,
        source: SkillSource = .owner,
        updatedAt: Date = Date()
    ) {
        self.slug = slug
        self.name = name
        self.description = description
        self.enabled = enabled
        self.source = source
        self.updatedAt = updatedAt
    }
}

/// Full `SKILL.md` playbook including its Markdown procedural body.
public struct SkillDocument: Sendable, Codable, Equatable, Identifiable {
    public var id: String { slug }
    public let slug: String
    public let name: String
    public let description: String
    public let enabled: Bool
    public let source: SkillSource
    public let updatedAt: Date
    public let body: String

    public init(
        slug: String,
        name: String,
        description: String,
        enabled: Bool = true,
        source: SkillSource = .owner,
        updatedAt: Date = Date(),
        body: String
    ) {
        self.slug = slug
        self.name = name
        self.description = description
        self.enabled = enabled
        self.source = source
        self.updatedAt = updatedAt
        self.body = body
    }

    public var summary: SkillSummary {
        SkillSummary(
            slug: slug,
            name: name,
            description: description,
            enabled: enabled,
            source: source,
            updatedAt: updatedAt
        )
    }
}

/// Input payload for creating or updating a playbook without wide parameter lists.
public struct SkillSaveInput: Sendable, Equatable {
    public let slug: String
    public let name: String
    public let description: String
    public let body: String
    public let enabled: Bool
    public let source: SkillSource

    public init(
        slug: String,
        name: String,
        description: String,
        body: String,
        enabled: Bool = true,
        source: SkillSource = .owner
    ) {
        self.slug = slug
        self.name = name
        self.description = description
        self.body = body
        self.enabled = enabled
        self.source = source
    }
}

/// Validation and storage errors for `SKILL.md` playbooks.
public enum SkillValidationError: Error, LocalizedError, Sendable, Equatable {
    case invalidSlug(String)
    case invalidFrontmatter(String)
    case bodyTooLarge(Int)
    case tooManySkills(Int)
    case pathTraversal
    case notFound(String)
    case emptyName
    case emptyBody
    case alreadyExists(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidSlug(slug):
            "Invalid playbook slug '\(slug)'. Use lowercase letters, numbers, and hyphens (1-63 chars)."
        case let .invalidFrontmatter(reason):
            "Invalid playbook frontmatter: \(reason)"
        case let .bodyTooLarge(bytes):
            "Playbook body exceeds maximum size of \(SkillFrontmatter.maxBodyBytes) bytes (got \(bytes))."
        case let .tooManySkills(limit):
            "Cannot exceed \(limit) saved playbooks."
        case .pathTraversal:
            "Playbook path escapes the skills directory."
        case let .notFound(slug):
            "Playbook '\(slug)' was not found."
        case .emptyName:
            "Playbook name cannot be empty."
        case .emptyBody:
            "Playbook body cannot be empty."
        case let .alreadyExists(slug):
            "Playbook '\(slug)' already exists."
        }
    }
}

/// Narrow prefix-cache-safe context provider supplying the compact playbook catalog to `Orchestrator`.
public protocol SkillContextProviding: Sendable {
    func skillCatalogMessage() async -> Message?
}

/// Narrow seam allowing `RuneWeaverTools` and routes to manage playbooks.
public protocol SkillManaging: Sendable {
    func listSkills(includeDisabled: Bool) async throws -> [SkillSummary]
    func readSkill(slug: String) async throws -> SkillDocument
    func saveSkill(_ input: SkillSaveInput) async throws -> SkillDocument
    func deleteSkill(slug: String) async throws -> Bool
}

/// Deterministic validation, frontmatter parsing, and serialization for `SKILL.md` files.
///
/// Security invariant #11: Playbooks are strictly procedural instructions — NEVER permission or
/// tool grants. Only `name`, `description`, `enabled`, and `source` are parsed; any other keys
/// (such as `tools`, `permissions`, `allow`, `exec`, or `egress`) are stripped on parse and
/// never written back.
public enum SkillFrontmatter: Sendable {
    public static let maxBodyBytes = 32 * 1024
    public static let maxSkillsCount = 100
    public static let maxCatalogEntries = 20
    public static let maxCatalogChars = 2048
    public static let maxNameChars = 100
    public static let maxDescriptionChars = 240
    public static let allowedKeys: Set<String> = ["name", "description", "enabled", "source"]

    /// Validates a playbook slug (`^[a-z0-9][a-z0-9-]{0,62}$`).
    public static func isValidSlug(_ raw: String) -> Bool {
        let scalars = Array(raw.unicodeScalars)
        guard !scalars.isEmpty, scalars.count <= 63, let first = scalars.first, isLowerAlnum(first) else { return false }
        for scalar in scalars where !isLowerAlnum(scalar) && scalar != "-" {
            return false
        }
        return true
    }

    private static func isLowerAlnum(_ scalar: Unicode.Scalar) -> Bool {
        (scalar.value >= 97 && scalar.value <= 122) || (scalar.value >= 48 && scalar.value <= 57)
    }

    /// Generates a safe slug from a display name.
    public static func slugify(_ name: String) -> String {
        let lowered = name.lowercased()
        var result = ""
        var lastWasHyphen = false
        for scalar in lowered.unicodeScalars {
            if isLowerAlnum(scalar) {
                result.append(Character(scalar))
                lastWasHyphen = false
            } else if !lastWasHyphen, !result.isEmpty {
                result.append("-")
                lastWasHyphen = true
            }
        }
        while result.hasSuffix("-") {
            result.removeLast()
        }
        if result.count > 63 {
            result = String(result.prefix(63))
            while result.hasSuffix("-") {
                result.removeLast()
            }
        }
        return result
    }

    /// Parsed frontmatter values plus the stripped Markdown body.
    public struct Parsed: Sendable, Equatable {
        public let name: String
        public let description: String
        public let enabled: Bool
        public let source: SkillSource
        public let body: String
    }

    /// Parses a `SKILL.md` file into validated metadata and Markdown body.
    /// Any unrecognized frontmatter keys (including permission/tool fields) are silently stripped.
    public static func parse(slug: String, raw: String) throws -> Parsed {
        guard isValidSlug(slug) else {
            throw SkillValidationError.invalidSlug(slug)
        }
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        var fields: [String: String] = [:]
        let body: String

        if normalized.hasPrefix("---\n") {
            let afterOpen = normalized.dropFirst(4)
            guard let closeRange = afterOpen.range(of: "\n---\n") ?? afterOpen.range(of: "\n---") else {
                throw SkillValidationError.invalidFrontmatter("Missing closing '---' delimiter.")
            }
            let header = String(afterOpen[..<closeRange.lowerBound])
            let remainder = afterOpen[closeRange.upperBound...]
            body = String(remainder).trimmingCharacters(in: .whitespacesAndNewlines)

            for line in header.split(separator: "\n", omittingEmptySubsequences: true) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                guard let colon = trimmed.firstIndex(of: ":") else { continue }
                let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                // Invariant #11: drop all keys outside the narrow metadata allowlist.
                guard allowedKeys.contains(key) else { continue }
                let rawValue = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                fields[key] = unquoteYAMLValue(rawValue)
            }
        } else {
            body = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let name = String((fields["name"] ?? slug).trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNameChars))
        guard !name.isEmpty else {
            throw SkillValidationError.emptyName
        }
        let description = String((fields["description"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxDescriptionChars))
        let enabledRaw = fields["enabled"]?.lowercased()
        let enabled = enabledRaw == nil ? true : (enabledRaw != "false" && enabledRaw != "0" && enabledRaw != "no")
        let source = SkillSource(rawValue: fields["source"]?.lowercased() ?? "") ?? .owner

        let byteCount = body.utf8.count
        if byteCount > maxBodyBytes {
            throw SkillValidationError.bodyTooLarge(byteCount)
        }
        return Parsed(name: name, description: description, enabled: enabled, source: source, body: body)
    }

    /// Serializes validated metadata and Markdown body into canonical `SKILL.md` format.
    public static func serialize(
        name: String,
        description: String,
        enabled: Bool,
        source: SkillSource,
        body: String
    ) -> String {
        let safeName = singleLine(name, limit: maxNameChars)
        let safeDesc = singleLine(description, limit: maxDescriptionChars)
        let cleanBody = body.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return """
        ---
        name: \(yamlQuote(safeName))
        description: \(yamlQuote(safeDesc))
        enabled: \(enabled ? "true" : "false")
        source: \(source.rawValue)
        ---

        \(cleanBody)
        """ + "\n"
    }

    private static func singleLine(_ text: String, limit: Int) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(collapsed.prefix(limit))
    }

    private static func yamlQuote(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private static func unquoteYAMLValue(_ raw: String) -> String {
        guard raw.count >= 2 else { return raw }
        if raw.hasPrefix("\""), raw.hasSuffix("\"") {
            let inner = String(raw.dropFirst().dropLast())
            return inner
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }
        if raw.hasPrefix("'"), raw.hasSuffix("'") {
            return String(raw.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        return raw
    }
}
