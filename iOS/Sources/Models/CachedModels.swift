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

@Model
final class CachedSession {
    @Attribute(.unique) var id: UUID
    var title: String
    var spaceID: UUID?
    var source: String?
    var messageCount: Int
    var updatedAt: Date
    var cachedAt: Date

    init(
        id: UUID,
        title: String,
        spaceID: UUID?,
        source: String?,
        messageCount: Int,
        updatedAt: Date,
        cachedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.spaceID = spaceID
        self.source = source
        self.messageCount = messageCount
        self.updatedAt = updatedAt
        self.cachedAt = cachedAt
    }
}

@Model
final class CachedMessage {
    @Attribute(.unique) var id: UUID
    var sessionID: UUID
    var role: String
    var content: String
    var reasoning: String?
    var createdAt: Date

    init(
        id: UUID,
        sessionID: UUID,
        role: String,
        content: String,
        reasoning: String? = nil,
        createdAt: Date
    ) {
        self.id = id
        self.sessionID = sessionID
        self.role = role
        self.content = content
        self.reasoning = reasoning
        self.createdAt = createdAt
    }
}

@Model
final class CachedGoal {
    @Attribute(.unique) var id: UUID
    var title: String
    var statement: String
    var status: String
    var doneSteps: Int
    var totalSteps: Int
    var stepIntervalMinutes: Int
    var spaceID: UUID?
    var updatedAt: Date

    init(
        id: UUID,
        title: String,
        statement: String,
        status: String,
        doneSteps: Int,
        totalSteps: Int,
        stepIntervalMinutes: Int,
        spaceID: UUID?,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.statement = statement
        self.status = status
        self.doneSteps = doneSteps
        self.totalSteps = totalSteps
        self.stepIntervalMinutes = stepIntervalMinutes
        self.spaceID = spaceID
        self.updatedAt = updatedAt
    }
}

@Model
final class CachedSchedulerJob {
    @Attribute(.unique) var id: UUID
    var name: String
    var schedule: String
    var prompt: String
    var enabled: Bool
    var runAt: Date?
    var firedAt: Date?
    var isMonitor: Bool
    var createdBy: String?
    var spaceID: UUID?
    var monitorSummary: String?
    var updatedAt: Date

    init(
        id: UUID,
        name: String,
        schedule: String,
        prompt: String,
        enabled: Bool,
        runAt: Date?,
        firedAt: Date?,
        isMonitor: Bool,
        createdBy: String?,
        spaceID: UUID?,
        monitorSummary: String?,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.schedule = schedule
        self.prompt = prompt
        self.enabled = enabled
        self.runAt = runAt
        self.firedAt = firedAt
        self.isMonitor = isMonitor
        self.createdBy = createdBy
        self.spaceID = spaceID
        self.monitorSummary = monitorSummary
        self.updatedAt = updatedAt
    }
}

@Model
final class CachedWaitCondition {
    @Attribute(.unique) var id: String
    var title: String
    var channel: String
    var expectedSender: String?
    var subjectOrKeyword: String?
    var resumePrompt: String
    var status: String
    var expiresAt: String
    var matchedSummary: String?
    var updatedAt: Date

    init(
        id: String,
        title: String,
        channel: String,
        expectedSender: String?,
        subjectOrKeyword: String?,
        resumePrompt: String,
        status: String,
        expiresAt: String,
        matchedSummary: String?,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.channel = channel
        self.expectedSender = expectedSender
        self.subjectOrKeyword = subjectOrKeyword
        self.resumePrompt = resumePrompt
        self.status = status
        self.expiresAt = expiresAt
        self.matchedSummary = matchedSummary
        self.updatedAt = updatedAt
    }
}

@Model
final class CachedSkill {
    @Attribute(.unique) var slug: String
    var name: String
    var skillDescription: String
    var enabled: Bool
    var source: String
    var updatedAtText: String
    var cachedAt: Date

    init(
        slug: String,
        name: String,
        skillDescription: String,
        enabled: Bool,
        source: String,
        updatedAtText: String,
        cachedAt: Date = Date()
    ) {
        self.slug = slug
        self.name = name
        self.skillDescription = skillDescription
        self.enabled = enabled
        self.source = source
        self.updatedAtText = updatedAtText
        self.cachedAt = cachedAt
    }
}

/// Builds the shared SwiftData container (in-memory for unit tests and previews).
enum RWModelContainer {
    static let schema = Schema([
        CachedApproval.self,
        CachedBriefing.self,
        CachedSpace.self,
        CachedSession.self,
        CachedMessage.self,
        CachedGoal.self,
        CachedSchedulerJob.self,
        CachedWaitCondition.self,
        CachedSkill.self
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
