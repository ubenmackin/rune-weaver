// Rune Weaver Core — SQLite backing helpers for ``SpaceStore``.

import Foundation

#if canImport(SQLite3)
    import SQLite3

    struct SpaceUpdateFields: Sendable {
        let name: String?
        let summary: String?
        let brief: String?
        let status: SpaceStatus?
        let colorToken: String?
    }

    struct SpaceItemUpdateFields: Sendable {
        let title: String?
        let body: String?
        let isDone: Bool?
        let sortOrder: Int?
    }

    enum SQLiteSpaceStore {
        private static let spaceColumns = "id, name, summary, brief, status, color_token, created_at, updated_at"
        private static let itemColumns = "id, space_id, kind, title, body, is_done, sort_order, created_at, updated_at"

        static func open(dbPath: String) throws -> OpaquePointer? {
            let handle = try SQLiteHelpers.openHandle(dbPath: dbPath, unavailable: SpaceStoreError.databaseError)
            try SQLiteHelpers.exec(
                handle: handle,
                sql: """
                PRAGMA foreign_keys = ON;
                CREATE TABLE IF NOT EXISTS spaces (
                    id TEXT PRIMARY KEY,
                    name TEXT NOT NULL,
                    summary TEXT NOT NULL DEFAULT '',
                    brief TEXT NOT NULL DEFAULT '',
                    status TEXT NOT NULL DEFAULT 'active',
                    color_token TEXT,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL
                );
                CREATE TABLE IF NOT EXISTS space_items (
                    id TEXT PRIMARY KEY,
                    space_id TEXT NOT NULL REFERENCES spaces(id) ON DELETE CASCADE,
                    kind TEXT NOT NULL,
                    title TEXT NOT NULL,
                    body TEXT NOT NULL DEFAULT '',
                    is_done INTEGER NOT NULL DEFAULT 0,
                    sort_order INTEGER NOT NULL DEFAULT 0,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_space_items_space_id ON space_items(space_id, sort_order, created_at);
                """,
                failure: SpaceStoreError.databaseError
            )
            return handle
        }

        private static func readSpace(_ statement: OpaquePointer?) -> Space? {
            guard let idText = SQLiteHelpers.columnText(statement, index: 0),
                  let id = UUID(uuidString: idText),
                  let name = SQLiteHelpers.columnText(statement, index: 1),
                  let statusRaw = SQLiteHelpers.columnText(statement, index: 4),
                  let status = SpaceStatus(rawValue: statusRaw)
            else { return nil }
            let summary = SQLiteHelpers.columnText(statement, index: 2) ?? ""
            let brief = SQLiteHelpers.columnText(statement, index: 3) ?? ""
            let colorToken = SQLiteHelpers.columnText(statement, index: 5)
            let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(statement, 6))
            let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(statement, 7))
            return Space(
                id: id,
                name: name,
                summary: summary,
                brief: brief,
                status: status,
                colorToken: colorToken,
                createdAt: createdAt,
                updatedAt: updatedAt
            )
        }

        private static func readItem(_ statement: OpaquePointer?) -> SpaceItem? {
            guard let idText = SQLiteHelpers.columnText(statement, index: 0),
                  let id = UUID(uuidString: idText),
                  let spaceText = SQLiteHelpers.columnText(statement, index: 1),
                  let spaceID = UUID(uuidString: spaceText),
                  let kindRaw = SQLiteHelpers.columnText(statement, index: 2),
                  let kind = SpaceItemKind(rawValue: kindRaw),
                  let title = SQLiteHelpers.columnText(statement, index: 3)
            else { return nil }
            let body = SQLiteHelpers.columnText(statement, index: 4) ?? ""
            let isDone = sqlite3_column_int(statement, 5) != 0
            let sortOrder = Int(sqlite3_column_int(statement, 6))
            let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(statement, 7))
            let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(statement, 8))
            return SpaceItem(
                id: id,
                spaceID: spaceID,
                kind: kind,
                title: title,
                body: body,
                isDone: isDone,
                sortOrder: sortOrder,
                createdAt: createdAt,
                updatedAt: updatedAt
            )
        }

        private static func dbExists(at dbPath: String) -> Bool {
            let expanded = (dbPath as NSString).expandingTildeInPath
            return FileManager.default.fileExists(atPath: expanded)
        }

        static func list(includeArchived: Bool, dbPath: String) throws -> [Space] {
            guard dbExists(at: dbPath) else { return [] }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            let sql = includeArchived
                ? "SELECT \(spaceColumns) FROM spaces ORDER BY status ASC, updated_at DESC;"
                : "SELECT \(spaceColumns) FROM spaces WHERE status = 'active' ORDER BY updated_at DESC;"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
                throw SpaceStoreError.databaseError("Could not prepare spaces list")
            }
            defer { sqlite3_finalize(statement) }
            var results: [Space] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                if let space = readSpace(statement) {
                    results.append(space)
                }
            }
            return results
        }

        static func get(id: UUID, dbPath: String) throws -> Space? {
            guard dbExists(at: dbPath) else { return nil }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            return try getOnHandle(id: id, handle: handle)
        }

        private static func getOnHandle(id: UUID, handle: OpaquePointer?) throws -> Space? {
            var statement: OpaquePointer?
            let sql = "SELECT \(spaceColumns) FROM spaces WHERE id = ?;"
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
                throw SpaceStoreError.databaseError("Could not prepare space read")
            }
            defer { sqlite3_finalize(statement) }
            SQLiteHelpers.bindText(statement, index: 1, value: id.uuidString)
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
            return readSpace(statement)
        }

        static func insert(_ space: Space, dbPath: String) throws {
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            var statement: OpaquePointer?
            let sql = "INSERT INTO spaces(\(spaceColumns)) VALUES(?, ?, ?, ?, ?, ?, ?, ?);"
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
                throw SpaceStoreError.databaseError("Could not prepare space insert")
            }
            defer { sqlite3_finalize(statement) }
            SQLiteHelpers.bindText(statement, index: 1, value: space.id.uuidString)
            SQLiteHelpers.bindText(statement, index: 2, value: space.name)
            SQLiteHelpers.bindText(statement, index: 3, value: space.summary)
            SQLiteHelpers.bindText(statement, index: 4, value: space.brief)
            SQLiteHelpers.bindText(statement, index: 5, value: space.status.rawValue)
            SQLiteHelpers.bindText(statement, index: 6, value: space.colorToken)
            sqlite3_bind_double(statement, 7, space.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(statement, 8, space.updatedAt.timeIntervalSince1970)
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw SpaceStoreError.databaseError("Could not insert space \(space.id)")
            }
        }

        static func update(
            id: UUID,
            fields: SpaceUpdateFields,
            dbPath: String
        ) throws -> Space {
            guard dbExists(at: dbPath) else { throw SpaceStoreError.notFound("Space \(id) not found") }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            var statement: OpaquePointer?
            let sql = "UPDATE spaces SET name = COALESCE(?, name), summary = COALESCE(?, summary), "
                + "brief = COALESCE(?, brief), status = COALESCE(?, status), "
                + "color_token = COALESCE(?, color_token), updated_at = ? WHERE id = ?;"
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
                throw SpaceStoreError.databaseError("Could not prepare space update")
            }
            defer { sqlite3_finalize(statement) }
            SQLiteHelpers.bindText(statement, index: 1, value: fields.name)
            SQLiteHelpers.bindText(statement, index: 2, value: fields.summary)
            SQLiteHelpers.bindText(statement, index: 3, value: fields.brief)
            SQLiteHelpers.bindText(statement, index: 4, value: fields.status?.rawValue)
            SQLiteHelpers.bindText(statement, index: 5, value: fields.colorToken)
            sqlite3_bind_double(statement, 6, Date().timeIntervalSince1970)
            SQLiteHelpers.bindText(statement, index: 7, value: id.uuidString)
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw SpaceStoreError.databaseError("Could not update space \(id)")
            }
            guard sqlite3_changes(handle) > 0, let updated = try getOnHandle(id: id, handle: handle) else {
                throw SpaceStoreError.notFound("Space \(id) not found")
            }
            return updated
        }

        static func delete(id: UUID, dbPath: String) throws -> Bool {
            guard dbExists(at: dbPath) else { return false }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            try SQLiteHelpers.exec(handle: handle, sql: "BEGIN IMMEDIATE;", failure: SpaceStoreError.databaseError)
            do {
                var statement: OpaquePointer?
                guard sqlite3_prepare_v2(handle, "DELETE FROM spaces WHERE id = ?;", -1, &statement, nil) == SQLITE_OK else {
                    throw SpaceStoreError.databaseError("Could not prepare space delete")
                }
                defer { sqlite3_finalize(statement) }
                SQLiteHelpers.bindText(statement, index: 1, value: id.uuidString)
                guard sqlite3_step(statement) == SQLITE_DONE else {
                    throw SpaceStoreError.databaseError("Could not delete space \(id)")
                }
                let deleted = sqlite3_changes(handle) > 0
                if deleted {
                    for table in ["sessions", "goals", "scheduler_jobs", "webhooks", "wait_conditions"] {
                        unlinkColumnIfPresent(table: table, spaceID: id, handle: handle)
                    }
                }
                try SQLiteHelpers.exec(handle: handle, sql: "COMMIT;", failure: SpaceStoreError.databaseError)
                return deleted
            } catch {
                try? SQLiteHelpers.exec(handle: handle, sql: "ROLLBACK;", failure: SpaceStoreError.databaseError)
                throw error
            }
        }

        private static func unlinkColumnIfPresent(table: String, spaceID: UUID, handle: OpaquePointer?) {
            var info: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "PRAGMA table_info(\(table));", -1, &info, nil) == SQLITE_OK else { return }
            var hasColumn = false
            while sqlite3_step(info) == SQLITE_ROW {
                if SQLiteHelpers.columnText(info, index: 1)?.lowercased() == "space_id" {
                    hasColumn = true
                    break
                }
            }
            sqlite3_finalize(info)
            guard hasColumn else { return }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "UPDATE \(table) SET space_id = NULL WHERE space_id = ?;", -1, &stmt, nil) == SQLITE_OK else { return }
            SQLiteHelpers.bindText(stmt, index: 1, value: spaceID.uuidString)
            _ = sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
    }

    extension SQLiteSpaceStore {
        static func listItems(spaceID: UUID, dbPath: String) throws -> [SpaceItem] {
            guard dbExists(at: dbPath) else { return [] }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            let sql = "SELECT \(itemColumns) FROM space_items WHERE space_id = ? ORDER BY sort_order ASC, created_at ASC;"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
                throw SpaceStoreError.databaseError("Could not prepare space items read")
            }
            defer { sqlite3_finalize(statement) }
            SQLiteHelpers.bindText(statement, index: 1, value: spaceID.uuidString)
            var results: [SpaceItem] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                if let item = readItem(statement) {
                    results.append(item)
                }
            }
            return results
        }

        static func checklistCounts(spaceID: UUID, dbPath: String) throws -> (done: Int, total: Int) {
            guard dbExists(at: dbPath) else { return (0, 0) }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            let sql = "SELECT COUNT(*), COALESCE(SUM(CASE WHEN is_done != 0 THEN 1 ELSE 0 END), 0) "
                + "FROM space_items WHERE space_id = ? AND kind = 'checklist';"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
                throw SpaceStoreError.databaseError("Could not prepare checklist counts")
            }
            defer { sqlite3_finalize(statement) }
            SQLiteHelpers.bindText(statement, index: 1, value: spaceID.uuidString)
            guard sqlite3_step(statement) == SQLITE_ROW else { return (0, 0) }
            return (done: Int(sqlite3_column_int(statement, 1)), total: Int(sqlite3_column_int(statement, 0)))
        }

        static func addItem(
            spaceID: UUID,
            kind: SpaceItemKind,
            title: String,
            body: String,
            isDone: Bool,
            dbPath: String
        ) throws -> SpaceItem {
            guard dbExists(at: dbPath) else { throw SpaceStoreError.notFound("Space \(spaceID) not found") }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            guard try getOnHandle(id: spaceID, handle: handle) != nil else {
                throw SpaceStoreError.notFound("Space \(spaceID) not found")
            }
            var countStmt: OpaquePointer?
            let countSQL = "SELECT COUNT(*), COALESCE(MAX(sort_order), -1) FROM space_items WHERE space_id = ?;"
            guard sqlite3_prepare_v2(handle, countSQL, -1, &countStmt, nil) == SQLITE_OK else {
                throw SpaceStoreError.databaseError("Could not count space items")
            }
            SQLiteHelpers.bindText(countStmt, index: 1, value: spaceID.uuidString)
            let hasRow = sqlite3_step(countStmt) == SQLITE_ROW
            let count = hasRow ? Int(sqlite3_column_int(countStmt, 0)) : 0
            let nextOrder = hasRow ? Int(sqlite3_column_int(countStmt, 1)) + 1 : 0
            sqlite3_finalize(countStmt)
            guard count < SpaceBounds.maxItemsPerSpace else {
                throw SpaceStoreError.limitExceeded("Space has reached the limit of \(SpaceBounds.maxItemsPerSpace) items")
            }
            let now = Date()
            let item = SpaceItem(
                spaceID: spaceID,
                kind: kind,
                title: title,
                body: body,
                isDone: isDone,
                sortOrder: nextOrder,
                createdAt: now,
                updatedAt: now
            )
            var stmt: OpaquePointer?
            let sql = "INSERT INTO space_items(\(itemColumns)) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?);"
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SpaceStoreError.databaseError("Could not prepare space item insert")
            }
            defer { sqlite3_finalize(stmt) }
            SQLiteHelpers.bindText(stmt, index: 1, value: item.id.uuidString)
            SQLiteHelpers.bindText(stmt, index: 2, value: item.spaceID.uuidString)
            SQLiteHelpers.bindText(stmt, index: 3, value: item.kind.rawValue)
            SQLiteHelpers.bindText(stmt, index: 4, value: item.title)
            SQLiteHelpers.bindText(stmt, index: 5, value: item.body)
            sqlite3_bind_int(stmt, 6, item.isDone ? 1 : 0)
            sqlite3_bind_int(stmt, 7, Int32(item.sortOrder))
            sqlite3_bind_double(stmt, 8, item.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 9, item.updatedAt.timeIntervalSince1970)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw SpaceStoreError.databaseError("Could not insert space item")
            }
            touchSpace(id: spaceID, at: now, handle: handle)
            return item
        }

        static func updateItem(
            spaceID: UUID,
            itemID: UUID,
            fields: SpaceItemUpdateFields,
            dbPath: String
        ) throws -> SpaceItem {
            guard dbExists(at: dbPath) else { throw SpaceStoreError.notFound("Space item \(itemID) not found") }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            let now = Date()
            var stmt: OpaquePointer?
            let sql = "UPDATE space_items SET title = COALESCE(?, title), body = COALESCE(?, body), "
                + "is_done = COALESCE(?, is_done), sort_order = COALESCE(?, sort_order), updated_at = ? "
                + "WHERE id = ? AND space_id = ?;"
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SpaceStoreError.databaseError("Could not prepare space item update")
            }
            defer { sqlite3_finalize(stmt) }
            SQLiteHelpers.bindText(stmt, index: 1, value: fields.title)
            SQLiteHelpers.bindText(stmt, index: 2, value: fields.body)
            if let isDone = fields.isDone {
                sqlite3_bind_int(stmt, 3, isDone ? 1 : 0)
            } else {
                sqlite3_bind_null(stmt, 3)
            }
            if let sortOrder = fields.sortOrder {
                sqlite3_bind_int(stmt, 4, Int32(sortOrder))
            } else {
                sqlite3_bind_null(stmt, 4)
            }
            sqlite3_bind_double(stmt, 5, now.timeIntervalSince1970)
            SQLiteHelpers.bindText(stmt, index: 6, value: itemID.uuidString)
            SQLiteHelpers.bindText(stmt, index: 7, value: spaceID.uuidString)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw SpaceStoreError.databaseError("Could not update space item \(itemID)")
            }
            guard sqlite3_changes(handle) > 0 else {
                throw SpaceStoreError.notFound("Space item \(itemID) not found")
            }
            touchSpace(id: spaceID, at: now, handle: handle)
            var readStmt: OpaquePointer?
            let readSQL = "SELECT \(itemColumns) FROM space_items WHERE id = ? AND space_id = ?;"
            guard sqlite3_prepare_v2(handle, readSQL, -1, &readStmt, nil) == SQLITE_OK else {
                throw SpaceStoreError.databaseError("Could not read updated space item")
            }
            defer { sqlite3_finalize(readStmt) }
            SQLiteHelpers.bindText(readStmt, index: 1, value: itemID.uuidString)
            SQLiteHelpers.bindText(readStmt, index: 2, value: spaceID.uuidString)
            guard sqlite3_step(readStmt) == SQLITE_ROW, let updated = readItem(readStmt) else {
                throw SpaceStoreError.notFound("Space item \(itemID) not found")
            }
            return updated
        }

        static func deleteItem(spaceID: UUID, itemID: UUID, dbPath: String) throws -> Bool {
            guard dbExists(at: dbPath) else { return false }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "DELETE FROM space_items WHERE id = ? AND space_id = ?;", -1, &stmt, nil) == SQLITE_OK else {
                throw SpaceStoreError.databaseError("Could not prepare space item delete")
            }
            defer { sqlite3_finalize(stmt) }
            SQLiteHelpers.bindText(stmt, index: 1, value: itemID.uuidString)
            SQLiteHelpers.bindText(stmt, index: 2, value: spaceID.uuidString)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw SpaceStoreError.databaseError("Could not delete space item \(itemID)")
            }
            let deleted = sqlite3_changes(handle) > 0
            if deleted {
                touchSpace(id: spaceID, at: Date(), handle: handle)
            }
            return deleted
        }

        private static func touchSpace(id: UUID, at date: Date, handle: OpaquePointer?) {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "UPDATE spaces SET updated_at = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else { return }
            sqlite3_bind_double(stmt, 1, date.timeIntervalSince1970)
            SQLiteHelpers.bindText(stmt, index: 2, value: id.uuidString)
            _ = sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
    }
#endif
