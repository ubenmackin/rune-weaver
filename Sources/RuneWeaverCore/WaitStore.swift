// Rune Weaver Core — Durable actor store for async wait-for-reply coordination workflows.

import Foundation

// swiftformat:disable redundantReturn

/// Durable store backing `wait_conditions` in `episodes.db`.
public actor WaitStore {
    public let dbPath: String

    public init(dbPath: String = MemoryConfig.defaultEpisodesDBPath) {
        self.dbPath = (dbPath as NSString).expandingTildeInPath
    }

    public func create(_ wait: WaitCondition) throws -> WaitCondition {
        #if canImport(SQLite3)
            return try SQLiteWaitStore.create(wait, dbPath: dbPath)
        #else
            throw WaitValidationError.databaseError("SQLite3 unavailable")
        #endif
    }

    public func get(id: UUID) throws -> WaitCondition? {
        #if canImport(SQLite3)
            return try SQLiteWaitStore.get(id: id, dbPath: dbPath)
        #else
            return nil
        #endif
    }

    public func list(includeResolved: Bool = true) throws -> [WaitCondition] {
        #if canImport(SQLite3)
            return try SQLiteWaitStore.list(includeResolved: includeResolved, dbPath: dbPath)
        #else
            return []
        #endif
    }

    public func listActive() throws -> [WaitCondition] {
        try list(includeResolved: false)
    }

    /// Atomically claims a waiting condition as `replied`. Returns `nil` if already claimed/cancelled.
    public func claimReplied(id: UUID, matchedSummary: String, now: Date = Date()) throws -> WaitCondition? {
        #if canImport(SQLite3)
            return try SQLiteWaitStore.claimTransition(
                id: id,
                targetStatus: .replied,
                matchedSummary: matchedSummary,
                now: now,
                dbPath: dbPath
            )
        #else
            return nil
        #endif
    }

    /// Atomically claims a waiting condition as `timed_out`. Returns `nil` if already claimed/cancelled.
    public func claimTimedOut(id: UUID, now: Date = Date()) throws -> WaitCondition? {
        #if canImport(SQLite3)
            return try SQLiteWaitStore.claimTransition(
                id: id,
                targetStatus: .timedOut,
                matchedSummary: "Deadline reached without a matching reply.",
                now: now,
                dbPath: dbPath
            )
        #else
            return nil
        #endif
    }

    /// Atomically cancels a waiting condition. Returns `nil` if already resolved.
    public func cancel(id: UUID, now: Date = Date()) throws -> WaitCondition? {
        #if canImport(SQLite3)
            return try SQLiteWaitStore.claimTransition(
                id: id,
                targetStatus: .cancelled,
                matchedSummary: "Cancelled.",
                now: now,
                dbPath: dbPath
            )
        #else
            return nil
        #endif
    }

    public func delete(id: UUID) throws -> Bool {
        #if canImport(SQLite3)
            return try SQLiteWaitStore.delete(id: id, dbPath: dbPath)
        #else
            return false
        #endif
    }
}
