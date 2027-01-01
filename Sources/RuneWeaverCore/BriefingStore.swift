// Rune Weaver Core — SQLite store for Dashboard Briefings & turn-scoped publish gate.

import Foundation
#if canImport(SQLite3)
    import SQLite3
#endif

/// Turn-scoped gate permitting `briefing.publish` strictly during active background runs.
public actor BriefingPublishGate {
    /// Attribution scope stamped onto briefings published during one background run.
    public struct TurnScope: Sendable, Equatable {
        public let sourceKind: BriefingSourceKind
        public let sourceName: String
        public let jobID: UUID?
        public let spaceID: UUID?
        public let runID: UUID?

        public init(
            sourceKind: BriefingSourceKind,
            sourceName: String,
            jobID: UUID? = nil,
            spaceID: UUID? = nil,
            runID: UUID? = nil
        ) {
            self.sourceKind = sourceKind
            self.sourceName = sourceName
            self.jobID = jobID
            self.spaceID = spaceID
            self.runID = runID
        }
    }

    private struct ActiveTurn {
        let scope: TurnScope
        var published: [BriefingItem] = []
    }

    private var activeTurns: [UUID: ActiveTurn] = [:]

    public init() {}

    /// Opens a background turn allowed to publish up to `BriefingBounds.maxBriefingsPerTurn` briefings.
    public func beginTurn(sessionID: UUID, scope: TurnScope) {
        activeTurns[sessionID] = ActiveTurn(scope: scope)
    }

    /// Outcome returned by `record(sessionID:draft:now:)`.
    public struct RecordResult: Sendable, Equatable {
        public let accepted: Bool
        public let reason: String?
        public let item: BriefingItem?

        public init(accepted: Bool, reason: String? = nil, item: BriefingItem? = nil) {
            self.accepted = accepted
            self.reason = reason
            self.item = item
        }
    }

    /// Attempts to mint a `BriefingItem` from `draft` for `sessionID`. Fails closed outside active turns.
    public func record(
        sessionID: UUID,
        draft: BriefingDraft,
        now: Date = Date()
    ) -> RecordResult {
        guard var turn = activeTurns[sessionID] else {
            return RecordResult(
                accepted: false,
                reason: "briefing.publish is only available during an active scheduled, monitor, heartbeat, or goal run."
            )
        }
        guard turn.published.count < BriefingBounds.maxBriefingsPerTurn else {
            return RecordResult(
                accepted: false,
                reason: "Per-turn briefing limit reached (\(BriefingBounds.maxBriefingsPerTurn) max per run)."
            )
        }
        guard let title = draft.title else {
            return RecordResult(accepted: false, reason: "Invalid briefing.publish arguments: 'title' must be a non-empty string.")
        }
        guard let summary = draft.summary else {
            return RecordResult(accepted: false, reason: "Invalid briefing.publish arguments: 'summary' must be a non-empty string.")
        }
        let item = BriefingItem(
            kind: draft.kind ?? .digest,
            severity: draft.severity ?? .notable,
            title: title,
            summary: summary,
            markdownBody: draft.markdownBody,
            metrics: draft.metrics,
            highlights: draft.highlights,
            actionUrl: draft.actionUrl,
            actionLabel: draft.actionLabel,
            sourceKind: turn.scope.sourceKind,
            sourceName: turn.scope.sourceName,
            jobId: turn.scope.jobID,
            spaceId: turn.scope.spaceID,
            sessionId: sessionID,
            runId: turn.scope.runID,
            createdAt: now
        )
        turn.published.append(item)
        activeTurns[sessionID] = turn
        return RecordResult(accepted: true, item: item)
    }

    /// Closes `sessionID` and returns all briefings published during that turn.
    @discardableResult
    public func finishTurn(sessionID: UUID) -> [BriefingItem] {
        activeTurns.removeValue(forKey: sessionID)?.published ?? []
    }

    /// Whether `sessionID` already published at least one briefing this turn.
    public func hasPublished(sessionID: UUID) -> Bool {
        !(activeTurns[sessionID]?.published.isEmpty ?? true)
    }
}

/// SQLite-backed store for Dashboard Briefings & Alerts in the shared `episodes.db`.
public actor BriefingStore {
    /// Expanded filesystem path to the shared SQLite database file.
    public let dbPath: String

    public init(dbPath: String) {
        self.dbPath = (dbPath as NSString).expandingTildeInPath
    }

    /// Persists a briefing card (applying bounds + URL sanitization) and evicts excess rows oldest-first.
    @discardableResult
    public func create(_ item: BriefingItem) -> BriefingItem {
        let bounded = BriefingItem(
            id: item.id,
            kind: item.kind,
            severity: item.severity,
            title: item.title,
            summary: item.summary,
            markdownBody: item.markdownBody,
            metrics: item.metrics,
            highlights: item.highlights,
            actionUrl: item.actionUrl,
            actionLabel: item.actionLabel,
            sourceKind: item.sourceKind,
            sourceName: item.sourceName,
            jobId: item.jobId,
            spaceId: item.spaceId,
            sessionId: item.sessionId,
            runId: item.runId,
            createdAt: item.createdAt,
            readAt: item.readAt,
            dismissedAt: item.dismissedAt
        )
        #if canImport(SQLite3)
            SQLiteBriefings.insert(bounded, dbPath: dbPath)
            SQLiteBriefings.pruneIfNeeded(maxRows: BriefingBounds.maxRows, dbPath: dbPath)
        #endif
        return bounded
    }

    /// Lists briefings ordered newest-first.
    public func list(
        status: BriefingStatusFilter = .unread,
        spaceID: UUID? = nil,
        limit: Int = BriefingBounds.defaultListLimit
    ) -> [BriefingItem] {
        let clampedLimit = min(max(limit, 1), BriefingBounds.maxListLimit)
        #if canImport(SQLite3)
            return SQLiteBriefings.list(status: status, spaceID: spaceID, limit: clampedLimit, dbPath: dbPath)
        #else
            return []
        #endif
    }

    /// Returns the number of unread (undismissed) briefings.
    public func unreadCount(spaceID: UUID? = nil) -> Int {
        #if canImport(SQLite3)
            SQLiteBriefings.count(unreadOnly: true, spaceID: spaceID, dbPath: dbPath)
        #else
            0
        #endif
    }

    /// Returns total stored briefing rows.
    public func totalCount() -> Int {
        #if canImport(SQLite3)
            SQLiteBriefings.count(unreadOnly: false, spaceID: nil, dbPath: dbPath)
        #else
            0
        #endif
    }

    /// Marks one briefing as read and dismissed. Returns `true` if a row existed.
    @discardableResult
    public func dismiss(id: UUID, at date: Date = Date()) -> Bool {
        #if canImport(SQLite3)
            SQLiteBriefings.dismiss(id: id, at: date, dbPath: dbPath)
        #else
            false
        #endif
    }

    /// Marks all unread briefings as read and dismissed. Returns count updated.
    @discardableResult
    public func dismissAll(at date: Date = Date()) -> Int {
        #if canImport(SQLite3)
            SQLiteBriefings.dismissAll(at: date, dbPath: dbPath)
        #else
            0
        #endif
    }

    /// Clears `space_id` links when a Space is deleted so briefings survive unlinked.
    /// Returns the number of briefing rows updated.
    @discardableResult
    public func unlinkSpace(_ spaceID: UUID) -> Int {
        #if canImport(SQLite3)
            SQLiteBriefings.unlinkSpace(spaceID, dbPath: dbPath)
        #else
            0
        #endif
    }
}

#if canImport(SQLite3)
    private enum BriefingStoreError: Error {
        case databaseError(String)
    }

    private enum SQLiteBriefings {
        static func open(dbPath: String) -> OpaquePointer? {
            guard let handle = try? SQLiteHelpers.openHandle(
                dbPath: dbPath,
                unavailable: BriefingStoreError.databaseError
            ) else {
                return nil
            }
            let sql = """
            CREATE TABLE IF NOT EXISTS briefings (
                id TEXT PRIMARY KEY,
                kind TEXT NOT NULL,
                severity TEXT NOT NULL,
                title TEXT NOT NULL,
                summary TEXT NOT NULL,
                markdown_body TEXT,
                metrics_json TEXT,
                highlights_json TEXT,
                action_url TEXT,
                action_label TEXT,
                source_kind TEXT NOT NULL,
                source_name TEXT NOT NULL,
                job_id TEXT,
                space_id TEXT,
                session_id TEXT,
                run_id TEXT,
                created_at REAL NOT NULL,
                read_at REAL,
                dismissed_at REAL
            );
            CREATE INDEX IF NOT EXISTS idx_briefings_dismissed_created
                ON briefings (dismissed_at, created_at DESC);
            CREATE INDEX IF NOT EXISTS idx_briefings_space
                ON briefings (space_id);
            """
            guard (try? SQLiteHelpers.exec(handle: handle, sql: sql, failure: BriefingStoreError.databaseError)) != nil else {
                sqlite3_close(handle)
                return nil
            }
            return handle
        }

        static func dbExists(at dbPath: String) -> Bool {
            FileManager.default.fileExists(atPath: dbPath)
        }

        static func encodeJSON(_ value: some Encodable) -> String? {
            guard let data = try? JSONEncoder().encode(value) else { return nil }
            return String(data: data, encoding: .utf8)
        }

        static func decodeJSON<T: Decodable>(_ raw: String?, as type: T.Type) -> T? {
            guard let raw, let data = raw.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(type, from: data)
        }

        static func bindOptionalDate(_ statement: OpaquePointer?, index: Int32, value: Date?) {
            if let value {
                sqlite3_bind_double(statement, index, value.timeIntervalSince1970)
            } else {
                sqlite3_bind_null(statement, index)
            }
        }

        static func optionalDate(_ statement: OpaquePointer?, index: Int32) -> Date? {
            guard sqlite3_column_type(statement, index) != SQLITE_NULL else { return nil }
            return Date(timeIntervalSince1970: sqlite3_column_double(statement, index))
        }

        static func readRow(_ statement: OpaquePointer?) -> BriefingItem? {
            guard let idText = SQLiteHelpers.columnText(statement, index: 0),
                  let id = UUID(uuidString: idText),
                  let kindRaw = SQLiteHelpers.columnText(statement, index: 1),
                  let kind = BriefingKind(rawValue: kindRaw),
                  let severityRaw = SQLiteHelpers.columnText(statement, index: 2),
                  let severity = BriefingSeverity(rawValue: severityRaw),
                  let title = SQLiteHelpers.columnText(statement, index: 3),
                  let summary = SQLiteHelpers.columnText(statement, index: 4),
                  let sourceKindRaw = SQLiteHelpers.columnText(statement, index: 10),
                  let sourceKind = BriefingSourceKind(rawValue: sourceKindRaw),
                  let sourceName = SQLiteHelpers.columnText(statement, index: 11)
            else { return nil }
            let metrics = decodeJSON(SQLiteHelpers.columnText(statement, index: 6), as: [BriefingMetric].self) ?? []
            let highlights = decodeJSON(SQLiteHelpers.columnText(statement, index: 7), as: [BriefingHighlight].self) ?? []
            return BriefingItem(
                id: id,
                kind: kind,
                severity: severity,
                title: title,
                summary: summary,
                markdownBody: SQLiteHelpers.columnText(statement, index: 5),
                metrics: metrics,
                highlights: highlights,
                actionUrl: SQLiteHelpers.columnText(statement, index: 8),
                actionLabel: SQLiteHelpers.columnText(statement, index: 9),
                sourceKind: sourceKind,
                sourceName: sourceName,
                jobId: SQLiteHelpers.columnText(statement, index: 12).flatMap(UUID.init(uuidString:)),
                spaceId: SQLiteHelpers.columnText(statement, index: 13).flatMap(UUID.init(uuidString:)),
                sessionId: SQLiteHelpers.columnText(statement, index: 14).flatMap(UUID.init(uuidString:)),
                runId: SQLiteHelpers.columnText(statement, index: 15).flatMap(UUID.init(uuidString:)),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 16)),
                readAt: optionalDate(statement, index: 17),
                dismissedAt: optionalDate(statement, index: 18)
            )
        }

        static func insert(_ item: BriefingItem, dbPath: String) {
            guard let handle = open(dbPath: dbPath) else { return }
            defer { sqlite3_close(handle) }
            let sql = """
            INSERT INTO briefings (
                id, kind, severity, title, summary, markdown_body, metrics_json, highlights_json,
                action_url, action_label, source_kind, source_name, job_id, space_id, session_id,
                run_id, created_at, read_at, dismissed_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }
            SQLiteHelpers.bindText(statement, index: 1, value: item.id.uuidString)
            SQLiteHelpers.bindText(statement, index: 2, value: item.kind.rawValue)
            SQLiteHelpers.bindText(statement, index: 3, value: item.severity.rawValue)
            SQLiteHelpers.bindText(statement, index: 4, value: item.title)
            SQLiteHelpers.bindText(statement, index: 5, value: item.summary)
            SQLiteHelpers.bindText(statement, index: 6, value: item.markdownBody)
            SQLiteHelpers.bindText(statement, index: 7, value: item.metrics.isEmpty ? nil : encodeJSON(item.metrics))
            SQLiteHelpers.bindText(statement, index: 8, value: item.highlights.isEmpty ? nil : encodeJSON(item.highlights))
            SQLiteHelpers.bindText(statement, index: 9, value: item.actionUrl)
            SQLiteHelpers.bindText(statement, index: 10, value: item.actionLabel)
            SQLiteHelpers.bindText(statement, index: 11, value: item.sourceKind.rawValue)
            SQLiteHelpers.bindText(statement, index: 12, value: item.sourceName)
            SQLiteHelpers.bindText(statement, index: 13, value: item.jobId?.uuidString)
            SQLiteHelpers.bindText(statement, index: 14, value: item.spaceId?.uuidString)
            SQLiteHelpers.bindText(statement, index: 15, value: item.sessionId?.uuidString)
            SQLiteHelpers.bindText(statement, index: 16, value: item.runId?.uuidString)
            sqlite3_bind_double(statement, 17, item.createdAt.timeIntervalSince1970)
            bindOptionalDate(statement, index: 18, value: item.readAt)
            bindOptionalDate(statement, index: 19, value: item.dismissedAt)
            _ = sqlite3_step(statement)
        }

        static func list(
            status: BriefingStatusFilter,
            spaceID: UUID?,
            limit: Int,
            dbPath: String
        ) -> [BriefingItem] {
            guard dbExists(at: dbPath), let handle = open(dbPath: dbPath) else { return [] }
            defer { sqlite3_close(handle) }
            var clauses: [String] = []
            switch status {
            case .unread:
                clauses.append("dismissed_at IS NULL")
            case .dismissed:
                clauses.append("dismissed_at IS NOT NULL")
            case .all:
                break
            }
            if spaceID != nil {
                clauses.append("space_id = ?")
            }
            let whereClause = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
            let sql = """
            SELECT id, kind, severity, title, summary, markdown_body, metrics_json, highlights_json,
                   action_url, action_label, source_kind, source_name, job_id, space_id, session_id,
                   run_id, created_at, read_at, dismissed_at
            FROM briefings \(whereClause)
            ORDER BY created_at DESC
            LIMIT ?;
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(statement) }
            var bindIndex: Int32 = 1
            if let spaceID {
                SQLiteHelpers.bindText(statement, index: bindIndex, value: spaceID.uuidString)
                bindIndex += 1
            }
            sqlite3_bind_int(statement, bindIndex, Int32(limit))
            var rows: [BriefingItem] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                if let row = readRow(statement) {
                    rows.append(row)
                }
            }
            return rows
        }

        static func count(unreadOnly: Bool, spaceID: UUID?, dbPath: String) -> Int {
            guard dbExists(at: dbPath), let handle = open(dbPath: dbPath) else { return 0 }
            defer { sqlite3_close(handle) }
            var clauses: [String] = []
            if unreadOnly {
                clauses.append("dismissed_at IS NULL")
            }
            if spaceID != nil {
                clauses.append("space_id = ?")
            }
            let whereClause = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
            let sql = "SELECT COUNT(*) FROM briefings \(whereClause);"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return 0 }
            defer { sqlite3_finalize(statement) }
            if let spaceID {
                SQLiteHelpers.bindText(statement, index: 1, value: spaceID.uuidString)
            }
            guard sqlite3_step(statement) == SQLITE_ROW else { return 0 }
            return Int(sqlite3_column_int(statement, 0))
        }

        static func dismiss(id: UUID, at date: Date, dbPath: String) -> Bool {
            guard dbExists(at: dbPath), let handle = open(dbPath: dbPath) else { return false }
            defer { sqlite3_close(handle) }
            let sql = "UPDATE briefings SET dismissed_at = ?, read_at = COALESCE(read_at, ?) WHERE id = ?;"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return false }
            defer { sqlite3_finalize(statement) }
            let stamp = date.timeIntervalSince1970
            sqlite3_bind_double(statement, 1, stamp)
            sqlite3_bind_double(statement, 2, stamp)
            SQLiteHelpers.bindText(statement, index: 3, value: id.uuidString)
            guard sqlite3_step(statement) == SQLITE_DONE else { return false }
            return sqlite3_changes(handle) > 0
        }

        static func dismissAll(at date: Date, dbPath: String) -> Int {
            guard dbExists(at: dbPath), let handle = open(dbPath: dbPath) else { return 0 }
            defer { sqlite3_close(handle) }
            let sql = "UPDATE briefings SET dismissed_at = ?, read_at = COALESCE(read_at, ?) WHERE dismissed_at IS NULL;"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return 0 }
            defer { sqlite3_finalize(statement) }
            let stamp = date.timeIntervalSince1970
            sqlite3_bind_double(statement, 1, stamp)
            sqlite3_bind_double(statement, 2, stamp)
            guard sqlite3_step(statement) == SQLITE_DONE else { return 0 }
            return Int(sqlite3_changes(handle))
        }

        static func unlinkSpace(_ spaceID: UUID, dbPath: String) -> Int {
            guard dbExists(at: dbPath), let handle = open(dbPath: dbPath) else { return 0 }
            defer { sqlite3_close(handle) }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "UPDATE briefings SET space_id = NULL WHERE space_id = ?;", -1, &statement, nil) == SQLITE_OK else {
                return 0
            }
            defer { sqlite3_finalize(statement) }
            SQLiteHelpers.bindText(statement, index: 1, value: spaceID.uuidString)
            guard sqlite3_step(statement) == SQLITE_DONE else { return 0 }
            return Int(sqlite3_changes(handle))
        }

        static func pruneIfNeeded(maxRows: Int, dbPath: String) {
            guard let handle = open(dbPath: dbPath) else { return }
            defer { sqlite3_close(handle) }
            let sql = """
            DELETE FROM briefings
            WHERE id IN (
                SELECT id FROM briefings
                ORDER BY (dismissed_at IS NOT NULL) DESC, created_at ASC
                LIMIT MAX(0, (SELECT COUNT(*) FROM briefings) - ?)
            );
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int(statement, 1, Int32(maxRows))
            _ = sqlite3_step(statement)
        }
    }
#endif
