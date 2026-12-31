// Rune Weaver Core — SQLite backing helpers for ``WebhookStore``.

import Foundation

#if canImport(SQLite3)
    import SQLite3

    enum SQLiteWebhookStore {
        private static let columns =
            "id, name, slug, prompt_template, secret_hash, secret_prefix, enabled, "
                + "space_id, max_tool_iterations, rate_limit_per_minute, "
                + "last_triggered_at, trigger_count, created_at, updated_at"

        static func open(dbPath: String) throws -> OpaquePointer? {
            let handle = try SQLiteHelpers.openHandle(dbPath: dbPath, unavailable: WebhookStoreError.databaseError)
            try SQLiteHelpers.exec(
                handle: handle,
                sql: """
                CREATE TABLE IF NOT EXISTS webhooks (
                    id TEXT PRIMARY KEY,
                    name TEXT NOT NULL,
                    slug TEXT NOT NULL UNIQUE,
                    prompt_template TEXT NOT NULL,
                    secret_hash TEXT NOT NULL,
                    secret_prefix TEXT NOT NULL,
                    enabled INTEGER NOT NULL DEFAULT 1,
                    space_id TEXT,
                    max_tool_iterations INTEGER,
                    rate_limit_per_minute INTEGER NOT NULL DEFAULT 10,
                    last_triggered_at REAL,
                    trigger_count INTEGER NOT NULL DEFAULT 0,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_webhooks_slug ON webhooks(slug);
                """,
                failure: WebhookStoreError.databaseError
            )
            return handle
        }

        private static func dbExists(at dbPath: String) -> Bool {
            FileManager.default.fileExists(atPath: dbPath)
        }

        private static func readRecord(_ statement: OpaquePointer?) -> WebhookRecord? {
            guard let idText = SQLiteHelpers.columnText(statement, index: 0),
                  let id = UUID(uuidString: idText),
                  let name = SQLiteHelpers.columnText(statement, index: 1),
                  let slug = SQLiteHelpers.columnText(statement, index: 2),
                  let prompt = SQLiteHelpers.columnText(statement, index: 3),
                  let secretHash = SQLiteHelpers.columnText(statement, index: 4),
                  let secretPrefix = SQLiteHelpers.columnText(statement, index: 5)
            else { return nil }
            let enabled = sqlite3_column_int(statement, 6) != 0
            let spaceID = SQLiteHelpers.columnText(statement, index: 7).flatMap(UUID.init(uuidString:))
            let maxIterations: Int? = sqlite3_column_type(statement, 8) == SQLITE_NULL
                ? nil : Int(sqlite3_column_int(statement, 8))
            let rateLimit = Int(sqlite3_column_int(statement, 9))
            let lastTriggered: Date? = sqlite3_column_type(statement, 10) == SQLITE_NULL
                ? nil : Date(timeIntervalSince1970: sqlite3_column_double(statement, 10))
            let triggerCount = Int(sqlite3_column_int(statement, 11))
            let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(statement, 12))
            let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(statement, 13))
            let webhook = Webhook(
                id: id,
                name: name,
                slug: slug,
                promptTemplate: prompt,
                secretPrefix: secretPrefix,
                enabled: enabled,
                spaceID: spaceID,
                maxToolIterations: maxIterations,
                rateLimitPerMinute: rateLimit,
                lastTriggeredAt: lastTriggered,
                triggerCount: triggerCount,
                createdAt: createdAt,
                updatedAt: updatedAt
            )
            return WebhookRecord(webhook: webhook, secretHash: secretHash)
        }

        static func list(dbPath: String) throws -> [Webhook] {
            guard dbExists(at: dbPath) else { return [] }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            var statement: OpaquePointer?
            let sql = "SELECT \(columns) FROM webhooks ORDER BY created_at DESC;"
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
                throw WebhookStoreError.databaseError("Could not prepare webhooks list")
            }
            defer { sqlite3_finalize(statement) }
            var results: [Webhook] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                if let record = readRecord(statement) {
                    results.append(record.webhook)
                }
            }
            return results
        }

        static func get(id: UUID, dbPath: String) throws -> Webhook? {
            guard dbExists(at: dbPath) else { return nil }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            return try getOnHandle(id: id, handle: handle)?.webhook
        }

        static func getOnHandle(id: UUID, handle: OpaquePointer?) throws -> WebhookRecord? {
            var statement: OpaquePointer?
            let sql = "SELECT \(columns) FROM webhooks WHERE id = ?;"
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
                throw WebhookStoreError.databaseError("Could not prepare webhook lookup")
            }
            defer { sqlite3_finalize(statement) }
            SQLiteHelpers.bindText(statement, index: 1, value: id.uuidString)
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
            return readRecord(statement)
        }

        static func record(slug: String, dbPath: String) throws -> WebhookRecord? {
            guard dbExists(at: dbPath) else { return nil }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            var statement: OpaquePointer?
            let sql = "SELECT \(columns) FROM webhooks WHERE slug = ?;"
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
                throw WebhookStoreError.databaseError("Could not prepare webhook slug lookup")
            }
            defer { sqlite3_finalize(statement) }
            SQLiteHelpers.bindText(statement, index: 1, value: slug)
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
            return readRecord(statement)
        }

        static func insert(_ webhook: Webhook, secretHash: String, maxCount: Int, dbPath: String) throws {
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            var countStmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "SELECT COUNT(*) FROM webhooks;", -1, &countStmt, nil) == SQLITE_OK else {
                throw WebhookStoreError.databaseError("Could not count webhooks")
            }
            defer { sqlite3_finalize(countStmt) }
            if sqlite3_step(countStmt) == SQLITE_ROW, Int(sqlite3_column_int(countStmt, 0)) >= maxCount {
                throw WebhookStoreError.invalidField("Maximum of \(maxCount) webhooks reached")
            }
            var statement: OpaquePointer?
            let sql = "INSERT INTO webhooks (\(columns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);"
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
                throw WebhookStoreError.databaseError("Could not prepare webhook insert")
            }
            defer { sqlite3_finalize(statement) }
            SQLiteHelpers.bindText(statement, index: 1, value: webhook.id.uuidString)
            SQLiteHelpers.bindText(statement, index: 2, value: webhook.name)
            SQLiteHelpers.bindText(statement, index: 3, value: webhook.slug)
            SQLiteHelpers.bindText(statement, index: 4, value: webhook.promptTemplate)
            SQLiteHelpers.bindText(statement, index: 5, value: secretHash)
            SQLiteHelpers.bindText(statement, index: 6, value: webhook.secretPrefix)
            sqlite3_bind_int(statement, 7, webhook.enabled ? 1 : 0)
            SQLiteHelpers.bindText(statement, index: 8, value: webhook.spaceID?.uuidString)
            if let maxIter = webhook.maxToolIterations {
                sqlite3_bind_int(statement, 9, Int32(maxIter))
            } else {
                sqlite3_bind_null(statement, 9)
            }
            sqlite3_bind_int(statement, 10, Int32(webhook.rateLimitPerMinute))
            sqlite3_bind_null(statement, 11)
            sqlite3_bind_int(statement, 12, Int32(webhook.triggerCount))
            sqlite3_bind_double(statement, 13, webhook.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(statement, 14, webhook.updatedAt.timeIntervalSince1970)
            let code = sqlite3_step(statement)
            if code == SQLITE_CONSTRAINT {
                throw WebhookStoreError.duplicateSlug(webhook.slug)
            }
            guard code == SQLITE_DONE else {
                throw WebhookStoreError.databaseError("Could not insert webhook")
            }
        }

        static func update(_ webhook: Webhook, dbPath: String) throws {
            guard dbExists(at: dbPath) else { throw WebhookStoreError.notFound("Webhook \(webhook.id) not found") }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            var statement: OpaquePointer?
            let sql = "UPDATE webhooks SET name = ?, slug = ?, prompt_template = ?, enabled = ?, "
                + "space_id = ?, max_tool_iterations = ?, rate_limit_per_minute = ?, updated_at = ? WHERE id = ?;"
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
                throw WebhookStoreError.databaseError("Could not prepare webhook update")
            }
            defer { sqlite3_finalize(statement) }
            SQLiteHelpers.bindText(statement, index: 1, value: webhook.name)
            SQLiteHelpers.bindText(statement, index: 2, value: webhook.slug)
            SQLiteHelpers.bindText(statement, index: 3, value: webhook.promptTemplate)
            sqlite3_bind_int(statement, 4, webhook.enabled ? 1 : 0)
            SQLiteHelpers.bindText(statement, index: 5, value: webhook.spaceID?.uuidString)
            if let maxIter = webhook.maxToolIterations {
                sqlite3_bind_int(statement, 6, Int32(maxIter))
            } else {
                sqlite3_bind_null(statement, 6)
            }
            sqlite3_bind_int(statement, 7, Int32(webhook.rateLimitPerMinute))
            sqlite3_bind_double(statement, 8, webhook.updatedAt.timeIntervalSince1970)
            SQLiteHelpers.bindText(statement, index: 9, value: webhook.id.uuidString)
            let code = sqlite3_step(statement)
            if code == SQLITE_CONSTRAINT {
                throw WebhookStoreError.duplicateSlug(webhook.slug)
            }
            guard code == SQLITE_DONE else {
                throw WebhookStoreError.databaseError("Could not update webhook")
            }
            guard sqlite3_changes(handle) > 0 else {
                throw WebhookStoreError.notFound("Webhook \(webhook.id) not found")
            }
        }

        static func rotateSecret(
            id: UUID,
            secretHash: String,
            secretPrefix: String,
            updatedAt: Date,
            dbPath: String
        ) throws -> Webhook {
            guard dbExists(at: dbPath) else { throw WebhookStoreError.notFound("Webhook \(id) not found") }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            var statement: OpaquePointer?
            let sql = "UPDATE webhooks SET secret_hash = ?, secret_prefix = ?, updated_at = ? WHERE id = ?;"
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
                throw WebhookStoreError.databaseError("Could not prepare webhook secret rotation")
            }
            defer { sqlite3_finalize(statement) }
            SQLiteHelpers.bindText(statement, index: 1, value: secretHash)
            SQLiteHelpers.bindText(statement, index: 2, value: secretPrefix)
            sqlite3_bind_double(statement, 3, updatedAt.timeIntervalSince1970)
            SQLiteHelpers.bindText(statement, index: 4, value: id.uuidString)
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw WebhookStoreError.databaseError("Could not rotate webhook secret")
            }
            guard sqlite3_changes(handle) > 0, let updated = try getOnHandle(id: id, handle: handle)?.webhook else {
                throw WebhookStoreError.notFound("Webhook \(id) not found")
            }
            return updated
        }

        static func recordTrigger(id: UUID, at date: Date, dbPath: String) throws {
            guard dbExists(at: dbPath) else { return }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            var statement: OpaquePointer?
            let sql = "UPDATE webhooks SET last_triggered_at = ?, trigger_count = trigger_count + 1 WHERE id = ?;"
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
                throw WebhookStoreError.databaseError("Could not prepare trigger stamp")
            }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_double(statement, 1, date.timeIntervalSince1970)
            SQLiteHelpers.bindText(statement, index: 2, value: id.uuidString)
            _ = sqlite3_step(statement)
        }

        static func delete(id: UUID, dbPath: String) throws -> Bool {
            guard dbExists(at: dbPath) else { return false }
            let handle = try open(dbPath: dbPath)
            defer { sqlite3_close(handle) }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, "DELETE FROM webhooks WHERE id = ?;", -1, &statement, nil) == SQLITE_OK else {
                throw WebhookStoreError.databaseError("Could not prepare webhook delete")
            }
            defer { sqlite3_finalize(statement) }
            SQLiteHelpers.bindText(statement, index: 1, value: id.uuidString)
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw WebhookStoreError.databaseError("Could not delete webhook")
            }
            return sqlite3_changes(handle) > 0
        }
    }
#endif
