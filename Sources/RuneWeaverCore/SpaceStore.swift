// Rune Weaver Core — Actor-isolated SQLite store for project Spaces and their items.

import Foundation

/// Actor-isolated durable store backing `spaces` and `space_items`.
public actor SpaceStore {
    /// Filesystem path of the shared SQLite database.
    public nonisolated let dbPath: String

    /// Creates a store over the shared database file.
    /// - Parameter dbPath: SQLite file path (typically `MemoryConfig.defaultEpisodesDBPath`).
    public init(dbPath: String) {
        self.dbPath = dbPath
    }

    /// Lists Spaces ordered with active rows first and most-recently-updated first.
    public func list(includeArchived: Bool = false) async throws -> [Space] {
        let dbPath = self.dbPath
        return try await SQLiteSerialIO.run {
            #if canImport(SQLite3)
                try SQLiteSpaceStore.list(includeArchived: includeArchived, dbPath: dbPath)
            #else
                throw SpaceStoreError.databaseError("SQLite3 is unavailable on this platform")
            #endif
        }
    }

    /// Reads one Space by identifier, or nil when absent.
    public func get(id: UUID) async throws -> Space? {
        let dbPath = self.dbPath
        return try await SQLiteSerialIO.run {
            #if canImport(SQLite3)
                try SQLiteSpaceStore.get(id: id, dbPath: dbPath)
            #else
                throw SpaceStoreError.databaseError("SQLite3 is unavailable on this platform")
            #endif
        }
    }

    /// Creates and persists a new active Space.
    public func create(
        name: String,
        summary: String = "",
        brief: String = "",
        colorToken: String? = nil
    ) async throws -> Space {
        let validName = try SpaceBounds.validateText(name, field: "name", maxChars: SpaceBounds.maxNameChars, allowEmpty: false)
        let validSummary = try SpaceBounds.validateText(summary, field: "summary", maxChars: SpaceBounds.maxSummaryChars, allowEmpty: true)
        let validBrief = try SpaceBounds.validateText(brief, field: "brief", maxChars: SpaceBounds.maxBriefChars, allowEmpty: true)
        let validColor = try SpaceBounds.normalizedColorToken(colorToken)
        let now = Date()
        let space = Space(
            name: validName,
            summary: validSummary,
            brief: validBrief,
            status: .active,
            colorToken: validColor,
            createdAt: now,
            updatedAt: now
        )
        let dbPath = self.dbPath
        return try await SQLiteSerialIO.run {
            #if canImport(SQLite3)
                try SQLiteSpaceStore.insert(space, dbPath: dbPath)
                return space
            #else
                throw SpaceStoreError.databaseError("SQLite3 is unavailable on this platform")
            #endif
        }
    }

    /// Updates mutable fields on an existing Space.
    public func update(
        id: UUID,
        name: String? = nil,
        summary: String? = nil,
        brief: String? = nil,
        status: SpaceStatus? = nil,
        colorToken: String? = nil
    ) async throws -> Space {
        let validName = try name.map {
            try SpaceBounds.validateText($0, field: "name", maxChars: SpaceBounds.maxNameChars, allowEmpty: false)
        }
        let validSummary = try summary.map {
            try SpaceBounds.validateText($0, field: "summary", maxChars: SpaceBounds.maxSummaryChars, allowEmpty: true)
        }
        let validBrief = try brief.map {
            try SpaceBounds.validateText($0, field: "brief", maxChars: SpaceBounds.maxBriefChars, allowEmpty: true)
        }
        let validColor = try colorToken.map { try SpaceBounds.normalizedColorToken($0) }
        let dbPath = self.dbPath
        return try await SQLiteSerialIO.run {
            #if canImport(SQLite3)
                try SQLiteSpaceStore.update(
                    id: id,
                    fields: SpaceUpdateFields(
                        name: validName,
                        summary: validSummary,
                        brief: validBrief,
                        status: status,
                        colorToken: validColor
                    ),
                    dbPath: dbPath
                )
            #else
                throw SpaceStoreError.databaseError("SQLite3 is unavailable on this platform")
            #endif
        }
    }

    /// Deletes a Space, cascades its items, and defensively clears matching `space_id` links
    /// on co-located tables (`sessions`, `goals`, `scheduler_jobs`).
    @discardableResult
    public func delete(id: UUID) async throws -> Bool {
        let dbPath = self.dbPath
        return try await SQLiteSerialIO.run {
            #if canImport(SQLite3)
                try SQLiteSpaceStore.delete(id: id, dbPath: dbPath)
            #else
                throw SpaceStoreError.databaseError("SQLite3 is unavailable on this platform")
            #endif
        }
    }

    /// Lists ordered items for a Space.
    public func listItems(spaceID: UUID) async throws -> [SpaceItem] {
        let dbPath = self.dbPath
        return try await SQLiteSerialIO.run {
            #if canImport(SQLite3)
                try SQLiteSpaceStore.listItems(spaceID: spaceID, dbPath: dbPath)
            #else
                throw SpaceStoreError.databaseError("SQLite3 is unavailable on this platform")
            #endif
        }
    }

    /// Returns `(done, total)` checklist counts for a Space.
    public func checklistCounts(spaceID: UUID) async throws -> (done: Int, total: Int) {
        let dbPath = self.dbPath
        return try await SQLiteSerialIO.run {
            #if canImport(SQLite3)
                try SQLiteSpaceStore.checklistCounts(spaceID: spaceID, dbPath: dbPath)
            #else
                throw SpaceStoreError.databaseError("SQLite3 is unavailable on this platform")
            #endif
        }
    }

    /// Adds a structured item (note, checklist entry, or link) to a Space.
    public func addItem(
        spaceID: UUID,
        kind: SpaceItemKind,
        title: String,
        body: String = "",
        isDone: Bool = false
    ) async throws -> SpaceItem {
        let validTitle = try SpaceBounds.validateText(title, field: "title", maxChars: SpaceBounds.maxItemTitleChars, allowEmpty: false)
        let validBody = try SpaceBounds.validateText(body, field: "body", maxChars: SpaceBounds.maxItemBodyChars, allowEmpty: true)
        let dbPath = self.dbPath
        return try await SQLiteSerialIO.run {
            #if canImport(SQLite3)
                try SQLiteSpaceStore.addItem(
                    spaceID: spaceID,
                    kind: kind,
                    title: validTitle,
                    body: validBody,
                    isDone: isDone,
                    dbPath: dbPath
                )
            #else
                throw SpaceStoreError.databaseError("SQLite3 is unavailable on this platform")
            #endif
        }
    }

    /// Updates an item belonging to a Space.
    public func updateItem(
        spaceID: UUID,
        itemID: UUID,
        title: String? = nil,
        body: String? = nil,
        isDone: Bool? = nil,
        sortOrder: Int? = nil
    ) async throws -> SpaceItem {
        let validTitle = try title.map {
            try SpaceBounds.validateText($0, field: "title", maxChars: SpaceBounds.maxItemTitleChars, allowEmpty: false)
        }
        let validBody = try body.map {
            try SpaceBounds.validateText($0, field: "body", maxChars: SpaceBounds.maxItemBodyChars, allowEmpty: true)
        }
        let dbPath = self.dbPath
        return try await SQLiteSerialIO.run {
            #if canImport(SQLite3)
                try SQLiteSpaceStore.updateItem(
                    spaceID: spaceID,
                    itemID: itemID,
                    fields: SpaceItemUpdateFields(
                        title: validTitle,
                        body: validBody,
                        isDone: isDone,
                        sortOrder: sortOrder
                    ),
                    dbPath: dbPath
                )
            #else
                throw SpaceStoreError.databaseError("SQLite3 is unavailable on this platform")
            #endif
        }
    }

    /// Deletes one item from a Space.
    @discardableResult
    public func deleteItem(spaceID: UUID, itemID: UUID) async throws -> Bool {
        let dbPath = self.dbPath
        return try await SQLiteSerialIO.run {
            #if canImport(SQLite3)
                try SQLiteSpaceStore.deleteItem(spaceID: spaceID, itemID: itemID, dbPath: dbPath)
            #else
                throw SpaceStoreError.databaseError("SQLite3 is unavailable on this platform")
            #endif
        }
    }

    /// Builds a concise, bounded, prefix-cache-safe context block for an active Space.
    /// Returns nil when the Space is missing or archived.
    public func promptFooting(for spaceID: UUID) async throws -> String? {
        guard let space = try await get(id: spaceID), space.status == .active else {
            return nil
        }
        let items = try await listItems(spaceID: spaceID)
        var lines = [
            "Active Space: \(MemoryEngine.singleLineSquashed(space.name)) (id: \(space.id.uuidString))"
        ]
        let summary = MemoryEngine.singleLineSquashed(space.summary)
        if !summary.isEmpty {
            lines.append("Space Summary: \(summary)")
        }
        let briefTrimmed = space.brief.trimmingCharacters(in: .whitespacesAndNewlines)
        if !briefTrimmed.isEmpty {
            let boundedBrief = MemoryEngine.truncateRecallBlock(briefTrimmed, maxChars: SpaceBounds.maxPromptBriefChars)
            lines.append("Space Brief:\n\(boundedBrief)")
        }
        let pinnedItems = items.filter { $0.kind == .note || $0.kind == .link }
        if !pinnedItems.isEmpty {
            let shown = pinnedItems.prefix(SpaceBounds.maxPromptPinnedItems)
            let bullets = shown.map { item -> String in
                let title = MemoryEngine.singleLineSquashed(item.title)
                let bodyTrimmed = item.body.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !bodyTrimmed.isEmpty else {
                    return "- [\(item.kind.rawValue)] \(title)"
                }
                let snippet = MemoryEngine.truncateRecallBlock(
                    MemoryEngine.singleLineSquashed(bodyTrimmed),
                    maxChars: SpaceBounds.maxPromptItemSnippetChars
                )
                return "- [\(item.kind.rawValue)] \(title): \(snippet)"
            }
            let extraCount = pinnedItems.count - shown.count
            var pinnedBlock = "Pinned Space Notes & Links:\n" + bullets.joined(separator: "\n")
            if extraCount > 0 {
                pinnedBlock += "\n- (+\(extraCount) more pinned item\(extraCount == 1 ? "" : "s"))"
            }
            lines.append(pinnedBlock)
        }
        lines.append("Note: When calling scheduler.create or goal.create in this conversation, they automatically inherit this Space unless overridden.")
        return lines.joined(separator: "\n")
    }
}
