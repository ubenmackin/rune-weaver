// Rune Weaver Core — Stateful monitor persistence, heartbeat state, and turn-scoped report inbox.

import Foundation
#if canImport(SQLite3)
    import SQLite3
#endif

/// Status reported by `monitor.report` at the end of a stateful monitor or heartbeat turn.
public enum MonitorReportStatus: String, Sendable, Codable, Equatable {
    /// Nothing meaningful changed since the previous check.
    case unchanged
    /// Something meaningful changed and should interrupt the owner.
    case changed
}

/// Structured report submitted by a stateful monitor or heartbeat run via `monitor.report`.
public struct MonitorReport: Sendable, Equatable {
    /// Change verdict (`unchanged` or `changed`).
    public let status: MonitorReportStatus
    /// Concise summary of what was observed.
    public let summary: String
    /// Optional compact JSON snapshot persisted as the next baseline state.
    public let stateJSON: String?
    /// Optional structured Dashboard Briefing card payload attached when reporting a change.
    public let briefing: BriefingDraft?

    /// Creates a monitor report.
    public init(status: MonitorReportStatus, summary: String, stateJSON: String? = nil, briefing: BriefingDraft? = nil) {
        self.status = status
        self.summary = summary
        self.stateJSON = stateJSON
        self.briefing = briefing
    }
}

/// Durable outcome recorded for a proactive heartbeat evaluation.
public enum HeartbeatOutcome: String, Sendable, Codable, Equatable {
    /// Deterministic pre-check found no active signals; LLM was skipped (0 tokens).
    case quietNoSignals = "quiet_no_signals"
    /// LLM evaluated signals/checklist and reported all clear.
    case clear
    /// LLM evaluated signals/checklist and surfaced an alert.
    case alerted
    /// Heartbeat turn failed with an error.
    case error
}

/// Durable snapshot of one stateful monitor job's comparison state.
public struct MonitorState: Sendable, Codable, Equatable {
    /// Owning scheduler job identifier.
    public let jobID: UUID
    /// Last persisted JSON baseline snapshot, bounded to `MonitorStateStore.maxStateJSONBytes`.
    public let lastStateJSON: String?
    /// Last concise human-readable summary.
    public let lastSummary: String?
    /// When the monitor last completed a check (changed or unchanged).
    public let lastCheckedAt: Date?
    /// When the monitor last reported a meaningful change.
    public let lastChangedAt: Date?
    /// Number of consecutive unchanged checks since the last change.
    public let consecutiveUnchanged: Int
    /// Number of consecutive failed checks since the last success.
    public let consecutiveErrors: Int
    /// Last database write instant.
    public let updatedAt: Date

    /// Creates a monitor state snapshot.
    public init(
        jobID: UUID,
        lastStateJSON: String? = nil,
        lastSummary: String? = nil,
        lastCheckedAt: Date? = nil,
        lastChangedAt: Date? = nil,
        consecutiveUnchanged: Int = 0,
        consecutiveErrors: Int = 0,
        updatedAt: Date = Date()
    ) {
        self.jobID = jobID
        self.lastStateJSON = lastStateJSON
        self.lastSummary = lastSummary
        self.lastCheckedAt = lastCheckedAt
        self.lastChangedAt = lastChangedAt
        self.consecutiveUnchanged = max(0, consecutiveUnchanged)
        self.consecutiveErrors = max(0, consecutiveErrors)
        self.updatedAt = updatedAt
    }

    /// Projects this row to its compact camelCase wire summary.
    public var summary: MonitorStateSummary {
        MonitorStateSummary(
            lastCheckedAt: lastCheckedAt,
            lastChangedAt: lastChangedAt,
            lastSummary: lastSummary,
            consecutiveUnchanged: consecutiveUnchanged,
            consecutiveErrors: consecutiveErrors
        )
    }
}

/// Compact wire summary embedded on `GET /scheduler/jobs` items for stateful monitors.
public struct MonitorStateSummary: Sendable, Codable, Equatable {
    /// When the monitor last checked.
    public let lastCheckedAt: Date?
    /// When the monitor last detected a change.
    public let lastChangedAt: Date?
    /// Most recent summary reported by the monitor.
    public let lastSummary: String?
    /// Consecutive unchanged check count.
    public let consecutiveUnchanged: Int
    /// Consecutive error count.
    public let consecutiveErrors: Int

    /// Creates a monitor state wire summary.
    public init(
        lastCheckedAt: Date? = nil,
        lastChangedAt: Date? = nil,
        lastSummary: String? = nil,
        consecutiveUnchanged: Int = 0,
        consecutiveErrors: Int = 0
    ) {
        self.lastCheckedAt = lastCheckedAt
        self.lastChangedAt = lastChangedAt
        self.lastSummary = lastSummary
        self.consecutiveUnchanged = consecutiveUnchanged
        self.consecutiveErrors = consecutiveErrors
    }
}

/// Durable snapshot of the last proactive heartbeat evaluation.
public struct HeartbeatState: Sendable, Codable, Equatable {
    /// Last heartbeat evaluation timestamp.
    public let lastBeatAt: Date?
    /// Outcome of the last heartbeat evaluation.
    public let lastOutcome: HeartbeatOutcome?
    /// Short summary of the last heartbeat evaluation.
    public let lastSummary: String?
    /// Row update instant.
    public let updatedAt: Date

    /// Creates a heartbeat state snapshot.
    public init(
        lastBeatAt: Date? = nil,
        lastOutcome: HeartbeatOutcome? = nil,
        lastSummary: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.lastBeatAt = lastBeatAt
        self.lastOutcome = lastOutcome
        self.lastSummary = lastSummary
        self.updatedAt = updatedAt
    }
}

/// Turn-scoped sink receiving `monitor.report` calls strictly from active monitor or heartbeat runs.
public actor MonitorReportInbox {
    /// Active sessions mapped to their latest recorded report (nil before first call).
    private var activeTurns: [UUID: MonitorReport?] = [:]

    /// Creates an empty turn-scoped report inbox.
    public init() {}

    /// Opens a monitor or heartbeat turn for `sessionID`.
    public func beginTurn(sessionID: UUID) {
        activeTurns[sessionID] = .some(nil)
    }

    /// Records a report for `sessionID`. Fails closed (returns `false`) if no monitor or heartbeat
    /// turn is active for that session.
    @discardableResult
    public func record(sessionID: UUID, report: MonitorReport) -> Bool {
        guard activeTurns.keys.contains(sessionID) else { return false }
        activeTurns[sessionID] = .some(report)
        return true
    }

    /// Closes the turn for `sessionID`, returning the recorded report if any.
    public func finishTurn(sessionID: UUID) -> MonitorReport? {
        guard let slot = activeTurns.removeValue(forKey: sessionID) else { return nil }
        return slot
    }

    /// Whether `sessionID` currently has an open monitor or heartbeat turn.
    public func isActive(sessionID: UUID) -> Bool {
        activeTurns.keys.contains(sessionID)
    }
}

/// SQLite-backed store for stateful monitor baselines and proactive heartbeat history.
public actor MonitorStateStore {
    /// Maximum UTF-8 byte length persisted for `last_state_json`.
    public static let maxStateJSONBytes = 16 * 1024
    /// Maximum character length persisted for `last_summary`.
    public static let maxSummaryChars = 1000

    /// Expanded filesystem path to the shared SQLite database file.
    public let dbPath: String

    /// Creates a store backed by `dbPath`.
    public init(dbPath: String) {
        self.dbPath = (dbPath as NSString).expandingTildeInPath
    }

    /// Truncates a summary to `maxSummaryChars`.
    public static func boundedSummary(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.count > maxSummaryChars ? String(trimmed.prefix(maxSummaryChars)) : trimmed
    }

    /// Truncates a JSON string safely on UTF-8 boundaries to `maxStateJSONBytes`.
    public static func boundedStateJSON(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let utf8 = Array(trimmed.utf8)
        guard utf8.count > maxStateJSONBytes else { return trimmed }
        var end = maxStateJSONBytes
        while end > 0, (utf8[end] & 0xC0) == 0x80 {
            end -= 1
        }
        return String(bytes: utf8.prefix(end), encoding: .utf8)
    }

    /// Reads the stored state for one monitor job.
    public func state(for jobID: UUID) -> MonitorState? {
        #if canImport(SQLite3)
            SQLiteMonitorState.state(for: jobID, dbPath: dbPath)
        #else
            nil
        #endif
    }

    /// Bulk-reads every stored monitor state keyed by `jobID`.
    public func allStates() -> [UUID: MonitorState] {
        #if canImport(SQLite3)
            SQLiteMonitorState.allStates(dbPath: dbPath)
        #else
            [:]
        #endif
    }

    /// Records an unchanged monitor check, preserving prior `lastChangedAt` and incrementing `consecutiveUnchanged`.
    @discardableResult
    public func recordUnchanged(
        jobID: UUID,
        summary: String?,
        stateJSONIfNil: String? = nil,
        at date: Date = Date()
    ) -> MonitorState {
        let existing = state(for: jobID)
        let boundedSum = Self.boundedSummary(summary) ?? existing?.lastSummary
        let stateJSON = existing?.lastStateJSON ?? Self.boundedStateJSON(stateJSONIfNil)
        let next = MonitorState(
            jobID: jobID,
            lastStateJSON: stateJSON,
            lastSummary: boundedSum,
            lastCheckedAt: date,
            lastChangedAt: existing?.lastChangedAt,
            consecutiveUnchanged: (existing?.consecutiveUnchanged ?? 0) + 1,
            consecutiveErrors: 0,
            updatedAt: date
        )
        #if canImport(SQLite3)
            SQLiteMonitorState.upsertMonitor(next, dbPath: dbPath)
        #endif
        return next
    }

    /// Records a changed monitor check, updating `lastChangedAt`, baseline JSON, and resetting counters.
    @discardableResult
    public func recordChanged(
        jobID: UUID,
        summary: String?,
        stateJSON: String? = nil,
        at date: Date = Date()
    ) -> MonitorState {
        let existing = state(for: jobID)
        let boundedSum = Self.boundedSummary(summary) ?? existing?.lastSummary
        let resolvedState = Self.boundedStateJSON(stateJSON) ?? existing?.lastStateJSON
        let next = MonitorState(
            jobID: jobID,
            lastStateJSON: resolvedState,
            lastSummary: boundedSum,
            lastCheckedAt: date,
            lastChangedAt: date,
            consecutiveUnchanged: 0,
            consecutiveErrors: 0,
            updatedAt: date
        )
        #if canImport(SQLite3)
            SQLiteMonitorState.upsertMonitor(next, dbPath: dbPath)
        #endif
        return next
    }

    /// Records a failed monitor check, incrementing `consecutiveErrors`.
    @discardableResult
    public func recordError(
        jobID: UUID,
        summary: String?,
        at date: Date = Date()
    ) -> MonitorState {
        let existing = state(for: jobID)
        let boundedSum = Self.boundedSummary(summary) ?? existing?.lastSummary
        let next = MonitorState(
            jobID: jobID,
            lastStateJSON: existing?.lastStateJSON,
            lastSummary: boundedSum,
            lastCheckedAt: date,
            lastChangedAt: existing?.lastChangedAt,
            consecutiveUnchanged: existing?.consecutiveUnchanged ?? 0,
            consecutiveErrors: (existing?.consecutiveErrors ?? 0) + 1,
            updatedAt: date
        )
        #if canImport(SQLite3)
            SQLiteMonitorState.upsertMonitor(next, dbPath: dbPath)
        #endif
        return next
    }

    /// Deletes persisted monitor state for a removed job.
    public func deleteState(for jobID: UUID) {
        #if canImport(SQLite3)
            SQLiteMonitorState.deleteMonitor(jobID: jobID, dbPath: dbPath)
        #endif
    }

    /// Reads the durable heartbeat state row.
    public func heartbeatState() -> HeartbeatState? {
        #if canImport(SQLite3)
            SQLiteMonitorState.heartbeatState(dbPath: dbPath)
        #else
            nil
        #endif
    }

    /// Persists one heartbeat evaluation outcome.
    @discardableResult
    public func recordHeartbeat(
        outcome: HeartbeatOutcome,
        summary: String?,
        at date: Date = Date()
    ) -> HeartbeatState {
        let next = HeartbeatState(
            lastBeatAt: date,
            lastOutcome: outcome,
            lastSummary: Self.boundedSummary(summary),
            updatedAt: date
        )
        #if canImport(SQLite3)
            SQLiteMonitorState.upsertHeartbeat(next, dbPath: dbPath)
        #endif
        return next
    }
}

#if canImport(SQLite3)
    private enum MonitorStoreError: Error {
        case databaseError(String)
    }

    private enum SQLiteMonitorState {
        static func open(dbPath: String) -> OpaquePointer? {
            guard let handle = try? SQLiteHelpers.openHandle(
                dbPath: dbPath,
                unavailable: MonitorStoreError.databaseError
            ) else {
                return nil
            }
            let sql = """
            CREATE TABLE IF NOT EXISTS monitor_state (
                job_id TEXT PRIMARY KEY,
                last_state_json TEXT,
                last_summary TEXT,
                last_checked_at REAL,
                last_changed_at REAL,
                consecutive_unchanged INTEGER NOT NULL DEFAULT 0,
                consecutive_errors INTEGER NOT NULL DEFAULT 0,
                updated_at REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS heartbeat_state (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                last_beat_at REAL,
                last_outcome TEXT,
                last_summary TEXT,
                updated_at REAL NOT NULL
            );
            """
            guard (try? SQLiteHelpers.exec(handle: handle, sql: sql, failure: MonitorStoreError.databaseError)) != nil else {
                sqlite3_close(handle)
                return nil
            }
            return handle
        }

        static func dbExists(at dbPath: String) -> Bool {
            FileManager.default.fileExists(atPath: dbPath)
        }

        static func optionalDate(_ statement: OpaquePointer?, index: Int32) -> Date? {
            guard sqlite3_column_type(statement, index) != SQLITE_NULL else { return nil }
            return Date(timeIntervalSince1970: sqlite3_column_double(statement, index))
        }

        static func bindOptionalDate(_ statement: OpaquePointer?, index: Int32, value: Date?) {
            if let value {
                sqlite3_bind_double(statement, index, value.timeIntervalSince1970)
            } else {
                sqlite3_bind_null(statement, index)
            }
        }

        static func readRow(_ statement: OpaquePointer?) -> MonitorState? {
            guard let idText = SQLiteHelpers.columnText(statement, index: 0),
                  let jobID = UUID(uuidString: idText)
            else { return nil }
            return MonitorState(
                jobID: jobID,
                lastStateJSON: SQLiteHelpers.columnText(statement, index: 1),
                lastSummary: SQLiteHelpers.columnText(statement, index: 2),
                lastCheckedAt: optionalDate(statement, index: 3),
                lastChangedAt: optionalDate(statement, index: 4),
                consecutiveUnchanged: Int(sqlite3_column_int(statement, 5)),
                consecutiveErrors: Int(sqlite3_column_int(statement, 6)),
                updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 7))
            )
        }

        static func state(for jobID: UUID, dbPath: String) -> MonitorState? {
            guard dbExists(at: dbPath), let handle = open(dbPath: dbPath) else { return nil }
            defer { sqlite3_close(handle) }
            let sql = """
            SELECT job_id, last_state_json, last_summary, last_checked_at, last_changed_at,
                   consecutive_unchanged, consecutive_errors, updated_at
            FROM monitor_state WHERE job_id = ?;
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(statement) }
            SQLiteHelpers.bindText(statement, index: 1, value: jobID.uuidString)
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
            return readRow(statement)
        }

        static func allStates(dbPath: String) -> [UUID: MonitorState] {
            guard dbExists(at: dbPath), let handle = open(dbPath: dbPath) else { return [:] }
            defer { sqlite3_close(handle) }
            let sql = """
            SELECT job_id, last_state_json, last_summary, last_checked_at, last_changed_at,
                   consecutive_unchanged, consecutive_errors, updated_at
            FROM monitor_state;
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return [:] }
            defer { sqlite3_finalize(statement) }
            var map: [UUID: MonitorState] = [:]
            while sqlite3_step(statement) == SQLITE_ROW {
                if let row = readRow(statement) {
                    map[row.jobID] = row
                }
            }
            return map
        }

        static func upsertMonitor(_ state: MonitorState, dbPath: String) {
            guard let handle = open(dbPath: dbPath) else { return }
            defer { sqlite3_close(handle) }
            let sql = """
            INSERT INTO monitor_state (
                job_id, last_state_json, last_summary, last_checked_at, last_changed_at,
                consecutive_unchanged, consecutive_errors, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(job_id) DO UPDATE SET
                last_state_json = excluded.last_state_json,
                last_summary = excluded.last_summary,
                last_checked_at = excluded.last_checked_at,
                last_changed_at = excluded.last_changed_at,
                consecutive_unchanged = excluded.consecutive_unchanged,
                consecutive_errors = excluded.consecutive_errors,
                updated_at = excluded.updated_at;
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }
            SQLiteHelpers.bindText(statement, index: 1, value: state.jobID.uuidString)
            SQLiteHelpers.bindText(statement, index: 2, value: state.lastStateJSON)
            SQLiteHelpers.bindText(statement, index: 3, value: state.lastSummary)
            bindOptionalDate(statement, index: 4, value: state.lastCheckedAt)
            bindOptionalDate(statement, index: 5, value: state.lastChangedAt)
            sqlite3_bind_int(statement, 6, Int32(state.consecutiveUnchanged))
            sqlite3_bind_int(statement, 7, Int32(state.consecutiveErrors))
            sqlite3_bind_double(statement, 8, state.updatedAt.timeIntervalSince1970)
            _ = sqlite3_step(statement)
        }

        static func deleteMonitor(jobID: UUID, dbPath: String) {
            guard dbExists(at: dbPath), let handle = open(dbPath: dbPath) else { return }
            defer { sqlite3_close(handle) }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "DELETE FROM monitor_state WHERE job_id = ?;", -1, &statement, nil) == SQLITE_OK else {
                return
            }
            defer { sqlite3_finalize(statement) }
            SQLiteHelpers.bindText(statement, index: 1, value: jobID.uuidString)
            _ = sqlite3_step(statement)
        }

        static func heartbeatState(dbPath: String) -> HeartbeatState? {
            guard dbExists(at: dbPath), let handle = open(dbPath: dbPath) else { return nil }
            defer { sqlite3_close(handle) }
            let sql = "SELECT last_beat_at, last_outcome, last_summary, updated_at FROM heartbeat_state WHERE id = 1;"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(statement) }
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
            let outcomeRaw = SQLiteHelpers.columnText(statement, index: 1)
            return HeartbeatState(
                lastBeatAt: optionalDate(statement, index: 0),
                lastOutcome: outcomeRaw.flatMap(HeartbeatOutcome.init(rawValue:)),
                lastSummary: SQLiteHelpers.columnText(statement, index: 2),
                updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 3))
            )
        }

        static func upsertHeartbeat(_ state: HeartbeatState, dbPath: String) {
            guard let handle = open(dbPath: dbPath) else { return }
            defer { sqlite3_close(handle) }
            let sql = """
            INSERT INTO heartbeat_state (id, last_beat_at, last_outcome, last_summary, updated_at)
            VALUES (1, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                last_beat_at = excluded.last_beat_at,
                last_outcome = excluded.last_outcome,
                last_summary = excluded.last_summary,
                updated_at = excluded.updated_at;
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }
            bindOptionalDate(statement, index: 1, value: state.lastBeatAt)
            SQLiteHelpers.bindText(statement, index: 2, value: state.lastOutcome?.rawValue)
            SQLiteHelpers.bindText(statement, index: 3, value: state.lastSummary)
            sqlite3_bind_double(statement, 4, state.updatedAt.timeIntervalSince1970)
            _ = sqlite3_step(statement)
        }
    }
#endif
