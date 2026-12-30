// Rune Weaver Core — Durable project Space models and context provider seam.

import Foundation

/// Lifecycle state for a project Space. Raw values match wire and SQLite strings.
public enum SpaceStatus: String, Sendable, Codable, CaseIterable, Equatable {
    case active
    case archived
}

/// Kind of structured item stored inside a project Space.
public enum SpaceItemKind: String, Sendable, Codable, CaseIterable, Equatable {
    case note
    case checklist
    case link
}

/// Fixed validation and prompt-injection bounds for project Spaces.
public enum SpaceBounds {
    public static let maxNameChars = 120
    public static let maxSummaryChars = 400
    public static let maxBriefChars = 8000
    public static let maxItemTitleChars = 240
    public static let maxItemBodyChars = 4000
    public static let maxItemsPerSpace = 200
    public static let maxPromptBriefChars = 700
    public static let maxPromptPinnedItems = 6
    public static let maxPromptItemSnippetChars = 140
    public static let allowedColorTokens: Set<String> = ["purple", "teal", "sky", "amber", "green"]
    public static let defaultColorToken = "purple"

    public static func normalizedColorToken(_ raw: String?) throws -> String {
        guard let raw else { return defaultColorToken }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return defaultColorToken }
        guard allowedColorTokens.contains(trimmed) else {
            throw SpaceStoreError.invalidField("colorToken must be one of: amber, green, purple, sky, teal")
        }
        return trimmed
    }

    public static func validateText(
        _ raw: String,
        field: String,
        maxChars: Int,
        allowEmpty: Bool
    ) throws -> String {
        guard !raw.contains("\0") else {
            throw SpaceStoreError.invalidField("\(field) must not contain null bytes")
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !allowEmpty, trimmed.isEmpty {
            throw SpaceStoreError.invalidField("\(field) must not be empty")
        }
        guard trimmed.count <= maxChars else {
            throw SpaceStoreError.invalidField("\(field) must be \(maxChars) characters or fewer")
        }
        return trimmed
    }
}

/// Failures raised by ``SpaceStore``.
public enum SpaceStoreError: Error, LocalizedError, Sendable, Equatable {
    case notFound(String)
    case invalidField(String)
    case limitExceeded(String)
    case databaseError(String)

    public var errorDescription: String? {
        switch self {
        case let .notFound(message),
             let .invalidField(message),
             let .limitExceeded(message),
             let .databaseError(message):
            message
        }
    }
}

/// A durable project workspace grouping notes, checklists, chats, goals, and schedules.
public struct Space: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var summary: String
    public var brief: String
    public var status: SpaceStatus
    public var colorToken: String?
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        summary: String = "",
        brief: String = "",
        status: SpaceStatus = .active,
        colorToken: String? = SpaceBounds.defaultColorToken,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.brief = brief
        self.status = status
        self.colorToken = colorToken
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// One note, checklist entry, or link belonging to a ``Space``.
public struct SpaceItem: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let spaceID: UUID
    public let kind: SpaceItemKind
    public var title: String
    public var body: String
    public var isDone: Bool
    public var sortOrder: Int
    public let createdAt: Date
    public var updatedAt: Date

    private enum CodingKeys: String, CodingKey {
        case id
        case spaceID = "spaceId"
        case kind
        case title
        case body
        case isDone
        case sortOrder
        case createdAt
        case updatedAt
    }

    public init(
        id: UUID = UUID(),
        spaceID: UUID,
        kind: SpaceItemKind,
        title: String,
        body: String = "",
        isDone: Bool = false,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.spaceID = spaceID
        self.kind = kind
        self.title = title
        self.body = body
        self.isDone = isDone
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Summary snapshot pairing a Space with its counts.
public struct SpaceSnapshot: Sendable, Codable, Equatable {
    public let space: Space
    public let items: [SpaceItem]
    public let sessionCount: Int
    public let goalCount: Int
    public let jobCount: Int
    public let checklistDone: Int
    public let checklistTotal: Int

    public init(
        space: Space,
        items: [SpaceItem] = [],
        sessionCount: Int = 0,
        goalCount: Int = 0,
        jobCount: Int = 0,
        checklistDone: Int = 0,
        checklistTotal: Int = 0
    ) {
        self.space = space
        self.items = items
        self.sessionCount = sessionCount
        self.goalCount = goalCount
        self.jobCount = jobCount
        self.checklistDone = checklistDone
        self.checklistTotal = checklistTotal
    }
}

/// Narrow seam providing prefix-cache-safe Space footing to ``Orchestrator``.
public protocol SpaceContextProviding: Sendable {
    /// Returns the bounded system message for a session's linked active Space, if any.
    func spaceContextMessage(forSessionID sessionID: UUID) async -> Message?
    /// Returns the Space UUID linked to a session, if any.
    func sessionSpaceID(forSessionID sessionID: UUID) async -> UUID?
}
