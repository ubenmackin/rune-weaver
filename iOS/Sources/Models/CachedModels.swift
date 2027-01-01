// Rune Weaver iOS — SwiftData offline cache models (no tokens stored here).

import Foundation
import SwiftData

@Model
final class CachedApproval {
    @Attribute(.unique) var id: UUID
    var toolName: String
    var summaryTitle: String
    var detail: String
    var displayTarget: String?
    var severity: String
    var cachedAt: Date

    init(
        id: UUID,
        toolName: String,
        summaryTitle: String,
        detail: String,
        displayTarget: String?,
        severity: String,
        cachedAt: Date = Date()
    ) {
        self.id = id
        self.toolName = toolName
        self.summaryTitle = summaryTitle
        self.detail = detail
        self.displayTarget = displayTarget
        self.severity = severity
        self.cachedAt = cachedAt
    }
}

@Model
final class CachedBriefing {
    @Attribute(.unique) var id: UUID
    var title: String
    var summary: String
    var sourceName: String
    var severity: String
    var createdAtText: String
    var cachedAt: Date

    init(
        id: UUID,
        title: String,
        summary: String,
        sourceName: String,
        severity: String,
        createdAtText: String,
        cachedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.sourceName = sourceName
        self.severity = severity
        self.createdAtText = createdAtText
        self.cachedAt = cachedAt
    }
}

@Model
final class CachedSpace {
    @Attribute(.unique) var id: UUID
    var name: String
    var summary: String
    var status: String
    var colorToken: String
    var sessionCount: Int
    var updatedAt: Date

    init(
        id: UUID,
        name: String,
        summary: String,
        status: String,
        colorToken: String,
        sessionCount: Int,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.status = status
        self.colorToken = colorToken
        self.sessionCount = sessionCount
        self.updatedAt = updatedAt
    }
}

/// Builds the shared SwiftData container (in-memory for unit tests and previews).
enum RWModelContainer {
    static let schema = Schema([
        CachedApproval.self,
        CachedBriefing.self,
        CachedSpace.self
    ])

    @MainActor
    static func make(inMemory: Bool = false) throws -> ModelContainer {
        let config = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            groupContainer: inMemory ? .none : .identifier("group.com.volcrypt.RuneWeaver")
        )
        return try ModelContainer(for: schema, configurations: [config])
    }
}
