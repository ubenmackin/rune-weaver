// Rune Weaver Core — SQLite persistence helpers for ``WaitStore``.

import Foundation

#if canImport(SQLite3)
    import SQLite3

    enum SQLiteWaitStore {
        private static let columns =
            "id, title, channel, expected_sender, subject_or_keyword, email_account, chat_id, "
                + "resume_prompt, timeout_prompt, status, expires_at, origin_session_id, space_id, "
                + "goal_id, baseline_ids_json, matched_summary, created_at, updated_at, resolved_at"

        static func open(dbPath: String) throws -> OpaquePointer? {
            let handle = try SQLiteHelpers.openHandle(dbPath: dbPath, unavailable: WaitValidationError.databaseError)
            try SQLiteHelpers.exec(
                handle: handle,
                sql: """
                CREATE TABLE IF NOT EXISTS wait_conditions (
                    id TEXT PRIMARY KEY,
                    title TEXT NOT NULL,
                    channel TEXT NOT NULL,
                    expected_sender TEXT,
                    subject_or_keyword TEXT,
                    email_account TEXT,
                    chat_id TEXT,
                    resume_prompt TEXT NOT NULL,
                    timeout_prompt TEXT,
                    status TEXT NOT NULL DEFAULT 'waiting',
                    expires_at REAL NOT NULL,
                    origin_session_id TEXT,
                    space_id TEXT,
                    goal_id TEXT,
                    baseline_ids_json TEXT NOT NULL DEFAULT '[]',
                    matched_summary TEXT,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    resolved_at REAL
                );
                CREATE INDEX IF NOT EXISTS idx_wait_conditions_status_expires ON wait_conditions(status, expires_at);
                CREATE INDEX IF NOT EXISTS idx_wait_conditions_space_id ON wait_conditions(space_id);
                """,
                failure: WaitValidationError.databaseError
            )
            return handle
        }

        private static func dbExists(at dbPath: String) -> Bool {
            let expanded = (dbPath as NSString).expandingTildeInPath
            return FileManager.default.fileExists(atPath: expanded)
        }

        static func create(_ wait: WaitCondition, dbPath: String) throws -> WaitCondition {
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            let sql = "INSERT INTO wait_conditions (\(columns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw WaitValidationError.databaseError("Could not prepare wait insert")
            }
            defer { sqlite3_finalize(stmt) }
            bindAll(wait, to: stmt)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw WaitValidationError.databaseError("Could not insert wait condition")
            }
            return wait
        }

        static func get(id: UUID, dbPath: String) throws -> WaitCondition? {
            guard dbExists(at: dbPath) else { return nil }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            return try get(id: id, handle: handle)
        }

        static func list(includeResolved: Bool, dbPath: String) throws -> [WaitCondition] {
            guard dbExists(at: dbPath) else { return [] }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            let sql = includeResolved
                ? "SELECT \(columns) FROM wait_conditions ORDER BY CASE WHEN status = 'waiting' THEN 0 ELSE 1 END, expires_at ASC, created_at DESC;"
                : "SELECT \(columns) FROM wait_conditions WHERE status = 'waiting' ORDER BY expires_at ASC, created_at DESC;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw WaitValidationError.databaseError("Could not prepare wait list")
            }
            defer { sqlite3_finalize(stmt) }
            var results: [WaitCondition] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let wait = readRow(stmt) {
                    results.append(wait)
                }
            }
            return results
        }

        /// Atomically transitions a `waiting` row to a terminal status so overlapping ticks never double-resume.
        static func claimTransition(
            id: UUID,
            targetStatus: WaitStatus,
            matchedSummary: String?,
            now: Date,
            dbPath: String
        ) throws -> WaitCondition? {
            guard dbExists(at: dbPath) else { return nil }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            let sql = """
            UPDATE wait_conditions
            SET status = ?, matched_summary = COALESCE(?, matched_summary), updated_at = ?, resolved_at = ?
            WHERE id = ? AND status = 'waiting';
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw WaitValidationError.databaseError("Could not prepare wait transition")
            }
            defer { sqlite3_finalize(stmt) }
            SQLiteHelpers.bindText(stmt, index: 1, value: targetStatus.rawValue)
            SQLiteHelpers.bindText(stmt, index: 2, value: matchedSummary.map { String($0.prefix(WaitValidation.maxSummaryChars)) })
            sqlite3_bind_double(stmt, 3, now.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 4, now.timeIntervalSince1970)
            SQLiteHelpers.bindText(stmt, index: 5, value: id.uuidString)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw WaitValidationError.databaseError("Could not update wait status")
            }
            guard sqlite3_changes(handle) > 0 else { return nil }
            return try get(id: id, handle: handle)
        }

        static func delete(id: UUID, dbPath: String) throws -> Bool {
            guard dbExists(at: dbPath) else { return false }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "DELETE FROM wait_conditions WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else {
                throw WaitValidationError.databaseError("Could not prepare wait delete")
            }
            defer { sqlite3_finalize(stmt) }
            SQLiteHelpers.bindText(stmt, index: 1, value: id.uuidString)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw WaitValidationError.databaseError("Could not delete wait condition")
            }
            return sqlite3_changes(handle) > 0
        }

        private static func get(id: UUID, handle: OpaquePointer?) throws -> WaitCondition? {
            var stmt: OpaquePointer?
            let sql = "SELECT \(columns) FROM wait_conditions WHERE id = ?;"
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw WaitValidationError.databaseError("Could not prepare wait lookup")
            }
            defer { sqlite3_finalize(stmt) }
            SQLiteHelpers.bindText(stmt, index: 1, value: id.uuidString)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            return readRow(stmt)
        }

        private static func bindAll(_ wait: WaitCondition, to stmt: OpaquePointer?) {
            let baselineJSON = encodeIDs(wait.baselineIDs)
            SQLiteHelpers.bindText(stmt, index: 1, value: wait.id.uuidString)
            SQLiteHelpers.bindText(stmt, index: 2, value: String(wait.title.prefix(WaitValidation.maxTitleChars)))
            SQLiteHelpers.bindText(stmt, index: 3, value: wait.channel.rawValue)
            SQLiteHelpers.bindText(stmt, index: 4, value: wait.expectedSender)
            SQLiteHelpers.bindText(stmt, index: 5, value: wait.subjectOrKeyword)
            SQLiteHelpers.bindText(stmt, index: 6, value: wait.emailAccount)
            SQLiteHelpers.bindText(stmt, index: 7, value: wait.chatID)
            SQLiteHelpers.bindText(stmt, index: 8, value: String(wait.resumePrompt.prefix(WaitValidation.maxPromptChars)))
            SQLiteHelpers.bindText(stmt, index: 9, value: wait.timeoutPrompt.map { String($0.prefix(WaitValidation.maxPromptChars)) })
            SQLiteHelpers.bindText(stmt, index: 10, value: wait.status.rawValue)
            sqlite3_bind_double(stmt, 11, wait.expiresAt.timeIntervalSince1970)
            SQLiteHelpers.bindText(stmt, index: 12, value: wait.originSessionID?.uuidString)
            SQLiteHelpers.bindText(stmt, index: 13, value: wait.spaceID?.uuidString)
            SQLiteHelpers.bindText(stmt, index: 14, value: wait.goalID?.uuidString)
            SQLiteHelpers.bindText(stmt, index: 15, value: baselineJSON)
            SQLiteHelpers.bindText(stmt, index: 16, value: wait.matchedSummary.map { String($0.prefix(WaitValidation.maxSummaryChars)) })
            sqlite3_bind_double(stmt, 17, wait.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 18, wait.updatedAt.timeIntervalSince1970)
            if let resolvedAt = wait.resolvedAt {
                sqlite3_bind_double(stmt, 19, resolvedAt.timeIntervalSince1970)
            } else {
                sqlite3_bind_null(stmt, 19)
            }
        }

        private static func readRow(_ stmt: OpaquePointer?) -> WaitCondition? {
            guard let idStr = SQLiteHelpers.columnText(stmt, index: 0),
                  let id = UUID(uuidString: idStr),
                  let title = SQLiteHelpers.columnText(stmt, index: 1),
                  let channelRaw = SQLiteHelpers.columnText(stmt, index: 2),
                  let channel = WaitChannel(rawValue: channelRaw),
                  let resumePrompt = SQLiteHelpers.columnText(stmt, index: 7),
                  let statusRaw = SQLiteHelpers.columnText(stmt, index: 9),
                  let status = WaitStatus(rawValue: statusRaw)
            else { return nil }

            let baselineJSON = SQLiteHelpers.columnText(stmt, index: 14) ?? "[]"
            let resolvedAt: Date? = sqlite3_column_type(stmt, 18) == SQLITE_NULL
                ? nil
                : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 18))

            return WaitCondition(
                id: id,
                title: title,
                channel: channel,
                expectedSender: SQLiteHelpers.columnText(stmt, index: 3),
                subjectOrKeyword: SQLiteHelpers.columnText(stmt, index: 4),
                emailAccount: SQLiteHelpers.columnText(stmt, index: 5),
                chatID: SQLiteHelpers.columnText(stmt, index: 6),
                resumePrompt: resumePrompt,
                timeoutPrompt: SQLiteHelpers.columnText(stmt, index: 8),
                status: status,
                expiresAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 10)),
                originSessionID: SQLiteHelpers.columnText(stmt, index: 11).flatMap(UUID.init(uuidString:)),
                spaceID: SQLiteHelpers.columnText(stmt, index: 12).flatMap(UUID.init(uuidString:)),
                goalID: SQLiteHelpers.columnText(stmt, index: 13).flatMap(UUID.init(uuidString:)),
                baselineIDs: decodeIDs(baselineJSON),
                matchedSummary: SQLiteHelpers.columnText(stmt, index: 15),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 16)),
                updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 17)),
                resolvedAt: resolvedAt
            )
        }

        private static func encodeIDs(_ ids: [String]) -> String {
            let trimmed = Array(Set(ids)).sorted()
            guard let data = try? JSONEncoder().encode(trimmed),
                  let text = String(data: data, encoding: .utf8)
            else { return "[]" }
            return text
        }

        private static func decodeIDs(_ json: String) -> [String] {
            guard let data = json.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([String].self, from: data)
            else { return [] }
            return decoded
        }
    }
#endif
