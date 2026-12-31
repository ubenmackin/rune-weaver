// Rune Weaver Core — Inbound webhook model, SHA-256 secret helpers, validation, and store actor.

import CryptoKit
import Foundation
#if canImport(Security)
    import Security
#endif

/// Errors raised by ``WebhookStore`` validation and persistence.
public enum WebhookStoreError: Error, Sendable, Equatable, LocalizedError {
    /// A supplied field failed validation.
    case invalidField(String)
    /// Another webhook already uses the requested slug.
    case duplicateSlug(String)
    /// No webhook exists with the supplied identifier.
    case notFound(String)
    /// Underlying SQLite error.
    case databaseError(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidField(detail), let .notFound(detail), let .databaseError(detail):
            detail
        case let .duplicateSlug(slug):
            "A webhook with slug '\(slug)' already exists."
        }
    }
}

/// Cryptographic helpers for generating and verifying webhook secrets (SHA-256 digest-only storage).
public enum WebhookSecret: Sendable {
    /// Prefix attached to generated raw webhook secrets.
    public static let rawPrefix = "rw_hook_"
    /// Length in bytes of CSPRNG secret entropy (256 bits).
    private static let entropyBytes = 32
    /// Display prefix character count retained for owner reference.
    private static let displayPrefixLength = 14

    /// Generated raw secret, SHA-256 hex digest, and redacted display prefix.
    public struct GeneratedSecret: Sendable, Equatable {
        public let raw: String
        public let hash: String
        public let prefix: String
    }

    /// Generates a new CSPRNG raw secret, its SHA-256 hex digest, and a redacted display prefix.
    public static func generate() -> GeneratedSecret {
        var bytes = [UInt8](repeating: 0, count: entropyBytes)
        #if canImport(Security)
            let status = SecRandomCopyBytes(kSecRandomDefault, entropyBytes, &bytes)
            if status != errSecSuccess {
                var rng = SystemRandomNumberGenerator()
                for index in bytes.indices {
                    bytes[index] = UInt8.random(in: 0 ... 255, using: &rng)
                }
            }
        #else
            var rng = SystemRandomNumberGenerator()
            for index in bytes.indices {
                bytes[index] = UInt8.random(in: 0 ... 255, using: &rng)
            }
        #endif
        let encoded = Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let raw = rawPrefix + encoded
        let hash = sha256Hex(raw)
        let prefix = String(raw.prefix(displayPrefixLength)) + "…"
        return GeneratedSecret(raw: raw, hash: hash, prefix: prefix)
    }

    /// Computes lowercase hex SHA-256 digest for `value`.
    public static func sha256Hex(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Constant-time comparison of a candidate raw secret's SHA-256 digest against a stored hex hash.
    public static func verify(candidate: String, againstHash expectedHash: String) -> Bool {
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !expectedHash.isEmpty else { return false }
        let candidateBytes = Array(sha256Hex(trimmed).utf8)
        let expectedBytes = Array(expectedHash.lowercased().utf8)
        guard candidateBytes.count == expectedBytes.count else { return false }
        var diff: UInt8 = 0
        for index in candidateBytes.indices {
            diff |= candidateBytes[index] ^ expectedBytes[index]
        }
        return diff == 0
    }
}

/// Public wire representation of an owner-managed inbound webhook. Never contains raw secrets or hashes.
public struct Webhook: Sendable, Codable, Equatable, Identifiable {
    /// Stable webhook identifier.
    public let id: UUID
    /// Human-readable display name.
    public let name: String
    /// URL slug mounted at `POST /hooks/:slug`.
    public let slug: String
    /// Trusted owner-authored prompt template executed on trigger.
    public let promptTemplate: String
    /// Redacted prefix identifying the current secret (e.g. `rw_hook_9f2a1b…`).
    public let secretPrefix: String
    /// Whether this webhook accepts inbound triggers.
    public let enabled: Bool
    /// Optional linked Project Space identifier.
    public let spaceID: UUID?
    /// Optional tool iteration override (`1...100`), nil inherits default.
    public let maxToolIterations: Int?
    /// Sliding-window per-minute trigger cap (`1...60`).
    public let rateLimitPerMinute: Int
    /// Last accepted trigger instant, if any.
    public let lastTriggeredAt: Date?
    /// Cumulative accepted trigger count.
    public let triggerCount: Int
    /// Creation instant.
    public let createdAt: Date
    /// Last update instant.
    public let updatedAt: Date

    private enum CodingKeys: String, CodingKey {
        case id, name, slug, promptTemplate, secretPrefix, enabled
        case spaceID = "spaceId"
        case maxToolIterations, rateLimitPerMinute
        case lastTriggeredAt, triggerCount, createdAt, updatedAt
    }

    public init(
        id: UUID,
        name: String,
        slug: String,
        promptTemplate: String,
        secretPrefix: String,
        enabled: Bool,
        spaceID: UUID? = nil,
        maxToolIterations: Int? = nil,
        rateLimitPerMinute: Int = WebhookStore.defaultRateLimitPerMinute,
        lastTriggeredAt: Date? = nil,
        triggerCount: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.slug = slug
        self.promptTemplate = promptTemplate
        self.secretPrefix = secretPrefix
        self.enabled = enabled
        self.spaceID = spaceID
        self.maxToolIterations = maxToolIterations
        self.rateLimitPerMinute = rateLimitPerMinute
        self.lastTriggeredAt = lastTriggeredAt
        self.triggerCount = triggerCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Server-only record bundling the public webhook with its stored SHA-256 secret hash for verification.
public struct WebhookRecord: Sendable, Equatable {
    public let webhook: Webhook
    public let secretHash: String

    public init(webhook: Webhook, secretHash: String) {
        self.webhook = webhook
        self.secretHash = secretHash
    }
}

/// Validated creation inputs for ``WebhookStore/create(_:)``.
public struct WebhookCreateFields: Sendable, Equatable {
    public let name: String
    public let slug: String
    public let promptTemplate: String
    public let enabled: Bool
    public let spaceID: UUID?
    public let maxToolIterations: Int?
    public let rateLimitPerMinute: Int

    public init(
        name: String,
        slug: String,
        promptTemplate: String,
        enabled: Bool = true,
        spaceID: UUID? = nil,
        maxToolIterations: Int? = nil,
        rateLimitPerMinute: Int = WebhookStore.defaultRateLimitPerMinute
    ) {
        self.name = name
        self.slug = slug
        self.promptTemplate = promptTemplate
        self.enabled = enabled
        self.spaceID = spaceID
        self.maxToolIterations = maxToolIterations
        self.rateLimitPerMinute = rateLimitPerMinute
    }
}

/// Partial update inputs for ``WebhookStore/update(id:_:)``.
public struct WebhookUpdateFields: Sendable, Equatable {
    public let name: String?
    public let slug: String?
    public let promptTemplate: String?
    public let enabled: Bool?
    public let spaceID: UUID?
    public let clearSpace: Bool
    public let maxToolIterations: Int?
    public let clearMaxToolIterations: Bool
    public let rateLimitPerMinute: Int?

    public init(
        name: String? = nil,
        slug: String? = nil,
        promptTemplate: String? = nil,
        enabled: Bool? = nil,
        spaceID: UUID? = nil,
        clearSpace: Bool = false,
        maxToolIterations: Int? = nil,
        clearMaxToolIterations: Bool = false,
        rateLimitPerMinute: Int? = nil
    ) {
        self.name = name
        self.slug = slug
        self.promptTemplate = promptTemplate
        self.enabled = enabled
        self.spaceID = spaceID
        self.clearSpace = clearSpace
        self.maxToolIterations = maxToolIterations
        self.clearMaxToolIterations = clearMaxToolIterations
        self.rateLimitPerMinute = rateLimitPerMinute
    }
}

/// SQLite-backed store for owner-managed inbound webhooks.
public actor WebhookStore {
    public static let maxWebhooks = 100
    public static let maxNameLength = 120
    public static let maxPromptLength = 8000
    public static let slugMinLength = 2
    public static let slugMaxLength = 64
    public static let defaultRateLimitPerMinute = 10
    public static let minRateLimitPerMinute = 1
    public static let maxRateLimitPerMinute = 60
    public static let maxBodyBytes = 64 * 1024

    public let dbPath: String

    public init(dbPath: String) {
        self.dbPath = (dbPath as NSString).expandingTildeInPath
    }

    /// Validates and normalizes a webhook slug (`a-z`, `0-9`, `-`, length 2...64, no leading/trailing `-` or `--`).
    public static func validatedSlug(_ raw: String) throws -> String {
        let slug = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard slug.count >= slugMinLength, slug.count <= slugMaxLength else {
            throw WebhookStoreError.invalidField("slug must be between \(slugMinLength) and \(slugMaxLength) characters")
        }
        guard !slug.hasPrefix("-"), !slug.hasSuffix("-"), !slug.contains("--") else {
            throw WebhookStoreError.invalidField("slug cannot start/end with '-' or contain '--'")
        }
        let allowed = slug.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 97 && scalar.value <= 122)
                || (scalar.value >= 48 && scalar.value <= 57)
                || scalar.value == 45
        }
        guard allowed else {
            throw WebhookStoreError.invalidField("slug may only contain lowercase letters, numbers, and hyphens")
        }
        return slug
    }

    public static func validatedName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= maxNameLength, !name.contains("\0") else {
            throw WebhookStoreError.invalidField("name must be 1–\(maxNameLength) characters")
        }
        return name
    }

    public static func validatedPrompt(_ raw: String) throws -> String {
        let prompt = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, prompt.count <= maxPromptLength, !prompt.contains("\0") else {
            throw WebhookStoreError.invalidField("promptTemplate must be 1–\(maxPromptLength) characters")
        }
        return prompt
    }

    public static func validatedRateLimit(_ value: Int) throws -> Int {
        guard (minRateLimitPerMinute ... maxRateLimitPerMinute).contains(value) else {
            throw WebhookStoreError.invalidField(
                "rateLimitPerMinute must be between \(minRateLimitPerMinute) and \(maxRateLimitPerMinute)"
            )
        }
        return value
    }

    public static func validatedMaxToolIterations(_ value: Int?) throws -> Int? {
        guard let value else { return nil }
        guard (1 ... 100).contains(value) else {
            throw WebhookStoreError.invalidField("maxToolIterations must be between 1 and 100")
        }
        return value
    }

    public func list() throws -> [Webhook] {
        #if canImport(SQLite3)
            try SQLiteWebhookStore.list(dbPath: dbPath)
        #else
            []
        #endif
    }

    public func get(id: UUID) throws -> Webhook? {
        #if canImport(SQLite3)
            try SQLiteWebhookStore.get(id: id, dbPath: dbPath)
        #else
            nil
        #endif
    }

    public func record(slug: String) throws -> WebhookRecord? {
        let normalized = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }
        #if canImport(SQLite3)
            return try SQLiteWebhookStore.record(slug: normalized, dbPath: dbPath)
        #else
            return nil
        #endif
    }

    public func create(_ fields: WebhookCreateFields) throws -> (webhook: Webhook, secret: String) {
        let name = try Self.validatedName(fields.name)
        let slug = try Self.validatedSlug(fields.slug)
        let prompt = try Self.validatedPrompt(fields.promptTemplate)
        let rateLimit = try Self.validatedRateLimit(fields.rateLimitPerMinute)
        let maxIterations = try Self.validatedMaxToolIterations(fields.maxToolIterations)
        let generated = WebhookSecret.generate()
        let now = Date()
        let webhook = Webhook(
            id: UUID(),
            name: name,
            slug: slug,
            promptTemplate: prompt,
            secretPrefix: generated.prefix,
            enabled: fields.enabled,
            spaceID: fields.spaceID,
            maxToolIterations: maxIterations,
            rateLimitPerMinute: rateLimit,
            lastTriggeredAt: nil,
            triggerCount: 0,
            createdAt: now,
            updatedAt: now
        )
        #if canImport(SQLite3)
            try SQLiteWebhookStore.insert(webhook, secretHash: generated.hash, maxCount: Self.maxWebhooks, dbPath: dbPath)
        #endif
        return (webhook, generated.raw)
    }

    public func update(id: UUID, _ fields: WebhookUpdateFields) throws -> Webhook {
        guard let existing = try get(id: id) else {
            throw WebhookStoreError.notFound("Webhook \(id) not found")
        }
        let name = try fields.name.map(Self.validatedName) ?? existing.name
        let slug = try fields.slug.map(Self.validatedSlug) ?? existing.slug
        let prompt = try fields.promptTemplate.map(Self.validatedPrompt) ?? existing.promptTemplate
        let rateLimit = try fields.rateLimitPerMinute.map(Self.validatedRateLimit) ?? existing.rateLimitPerMinute
        let maxIterations: Int? = if fields.clearMaxToolIterations {
            nil
        } else if let explicit = fields.maxToolIterations {
            try Self.validatedMaxToolIterations(explicit)
        } else {
            existing.maxToolIterations
        }
        let spaceID: UUID? = fields.clearSpace ? nil : (fields.spaceID ?? existing.spaceID)
        let updated = Webhook(
            id: existing.id,
            name: name,
            slug: slug,
            promptTemplate: prompt,
            secretPrefix: existing.secretPrefix,
            enabled: fields.enabled ?? existing.enabled,
            spaceID: spaceID,
            maxToolIterations: maxIterations,
            rateLimitPerMinute: rateLimit,
            lastTriggeredAt: existing.lastTriggeredAt,
            triggerCount: existing.triggerCount,
            createdAt: existing.createdAt,
            updatedAt: Date()
        )
        #if canImport(SQLite3)
            try SQLiteWebhookStore.update(updated, dbPath: dbPath)
        #endif
        return updated
    }

    public func rotateSecret(id: UUID) throws -> (webhook: Webhook, secret: String) {
        let generated = WebhookSecret.generate()
        let now = Date()
        #if canImport(SQLite3)
            let updated = try SQLiteWebhookStore.rotateSecret(
                id: id,
                secretHash: generated.hash,
                secretPrefix: generated.prefix,
                updatedAt: now,
                dbPath: dbPath
            )
            return (updated, generated.raw)
        #else
            throw WebhookStoreError.databaseError("SQLite unavailable")
        #endif
    }

    public func recordTrigger(id: UUID, at date: Date = Date()) throws {
        #if canImport(SQLite3)
            try SQLiteWebhookStore.recordTrigger(id: id, at: date, dbPath: dbPath)
        #endif
    }

    public func delete(id: UUID) throws -> Bool {
        #if canImport(SQLite3)
            try SQLiteWebhookStore.delete(id: id, dbPath: dbPath)
        #else
            false
        #endif
    }
}
