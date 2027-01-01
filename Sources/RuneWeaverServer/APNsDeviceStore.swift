// Rune Weaver Server — SQLite store for native iOS APNs device & Live Activity tokens.

import Foundation
import RuneWeaverCore
#if canImport(SQLite3)
    import SQLite3
#endif

public struct APNsDeviceRecord: Sendable, Codable, Equatable, Identifiable {
    public var id: String { deviceToken }
    public let deviceToken: String
    public let bundleID: String
    public let environment: String
    public let deviceName: String?
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        deviceToken: String,
        bundleID: String,
        environment: String,
        deviceName: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.deviceToken = deviceToken
        self.bundleID = bundleID
        self.environment = environment
        self.deviceName = deviceName
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct APNsLiveActivityRecord: Sendable, Codable, Equatable, Identifiable {
    public var id: String { activityID }
    public let activityID: String
    public let pushToken: String
    public let runID: UUID?
    public let sessionID: UUID?
    public let environment: String
    public let updatedAt: Date

    public init(
        activityID: String,
        pushToken: String,
        runID: UUID? = nil,
        sessionID: UUID? = nil,
        environment: String,
        updatedAt: Date = Date()
    ) {
        self.activityID = activityID
        self.pushToken = pushToken
        self.runID = runID
        self.sessionID = sessionID
        self.environment = environment
        self.updatedAt = updatedAt
    }
}

public enum APNsDeviceStoreError: LocalizedError, Sendable {
    case invalidToken
    case invalidEnvironment
    case invalidActivityID
    case databaseUnavailable

    public var errorDescription: String? {
        switch self {
        case .invalidToken:
            "APNs token must be a hex string between 32 and 256 characters."
        case .invalidEnvironment:
            "APNs environment must be 'sandbox' or 'production'."
        case .invalidActivityID:
            "Live Activity identifier must not be empty."
        case .databaseUnavailable:
            "APNs device database is unavailable."
        }
    }
}

/// Durable SQLite-backed actor storing registered iOS APNs device & Live Activity push tokens.
public actor APNsDeviceStore {
    private let dbPath: String

    public init(dbPath: String) {
        self.dbPath = dbPath
    }

    public static func normalizeHexToken(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard (32 ... 256).contains(trimmed.count),
              trimmed.allSatisfy(\.isHexDigit)
        else { return nil }
        return trimmed
    }

    public static func normalizeEnvironment(_ raw: String) -> String? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return (lower == "sandbox" || lower == "production") ? lower : nil
    }

    @discardableResult
    public func registerDevice(
        token: String,
        bundleID: String,
        environment: String,
        deviceName: String? = nil
    ) async throws -> APNsDeviceRecord {
        guard let hex = Self.normalizeHexToken(token) else {
            throw APNsDeviceStoreError.invalidToken
        }
        guard let env = Self.normalizeEnvironment(environment) else {
            throw APNsDeviceStoreError.invalidEnvironment
        }
        let now = Date()
        let cleanedBundle = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = APNsDeviceRecord(
            deviceToken: hex,
            bundleID: cleanedBundle.isEmpty ? "com.volcrypt.RuneWeaver" : cleanedBundle,
            environment: env,
            deviceName: deviceName?.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAt: now,
            updatedAt: now
        )
        let path = dbPath
        let ok = await SQLiteSerialIO.runUncancellable {
            APNsDeviceStoreIO.upsertDevice(record, dbPath: path)
        }
        guard ok else { throw APNsDeviceStoreError.databaseUnavailable }
        return record
    }

    @discardableResult
    public func removeDevice(token: String) async -> Bool {
        let normalized = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let path = dbPath
        return await SQLiteSerialIO.runUncancellable {
            APNsDeviceStoreIO.deleteDevice(token: normalized, dbPath: path)
        }
    }

    public func allDevices() async -> [APNsDeviceRecord] {
        let path = dbPath
        return await SQLiteSerialIO.runUncancellable {
            APNsDeviceStoreIO.listDevices(dbPath: path)
        }
    }

    @discardableResult
    public func registerLiveActivity(
        activityID: String,
        pushToken: String,
        runID: UUID? = nil,
        sessionID: UUID? = nil,
        environment: String
    ) async throws -> APNsLiveActivityRecord {
        let cleanedID = activityID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedID.isEmpty else {
            throw APNsDeviceStoreError.invalidActivityID
        }
        guard let hex = Self.normalizeHexToken(pushToken) else {
            throw APNsDeviceStoreError.invalidToken
        }
        guard let env = Self.normalizeEnvironment(environment) else {
            throw APNsDeviceStoreError.invalidEnvironment
        }
        let record = APNsLiveActivityRecord(
            activityID: cleanedID,
            pushToken: hex,
            runID: runID,
            sessionID: sessionID,
            environment: env,
            updatedAt: Date()
        )
        let path = dbPath
        let ok = await SQLiteSerialIO.runUncancellable {
            APNsDeviceStoreIO.upsertLiveActivity(record, dbPath: path)
        }
        guard ok else { throw APNsDeviceStoreError.databaseUnavailable }
        return record
    }

    @discardableResult
    public func removeLiveActivity(id: String) async -> Bool {
        let path = dbPath
        return await SQLiteSerialIO.runUncancellable {
            APNsDeviceStoreIO.deleteLiveActivity(id: id, dbPath: path)
        }
    }

    @discardableResult
    public func removeLiveActivity(pushToken: String) async -> Bool {
        let normalized = pushToken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let path = dbPath
        return await SQLiteSerialIO.runUncancellable {
            APNsDeviceStoreIO.deleteLiveActivityByToken(pushToken: normalized, dbPath: path)
        }
    }

    public func liveActivities(matchingRunID runID: UUID?, sessionID: UUID?) async -> [APNsLiveActivityRecord] {
        let all = await allLiveActivities()
        guard runID != nil || sessionID != nil else { return all }
        return all.filter { record in
            if let runID, record.runID == runID { return true }
            if let sessionID, record.sessionID == sessionID { return true }
            return false
        }
    }

    public func allLiveActivities() async -> [APNsLiveActivityRecord] {
        let path = dbPath
        return await SQLiteSerialIO.runUncancellable {
            APNsDeviceStoreIO.listLiveActivities(dbPath: path)
        }
    }

    public func clear() async {
        let path = dbPath
        await SQLiteSerialIO.runUncancellable {
            APNsDeviceStoreIO.clear(dbPath: path)
        }
    }
}

// MARK: - Internal SQLite I/O

enum APNsDeviceStoreIO {
    static func ensureTables(handle: OpaquePointer?) throws {
        #if canImport(SQLite3)
            let sql = """
            CREATE TABLE IF NOT EXISTS apns_devices (
                device_token TEXT PRIMARY KEY,
                bundle_id TEXT NOT NULL,
                environment TEXT NOT NULL,
                device_name TEXT,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS apns_live_activities (
                activity_id TEXT PRIMARY KEY,
                push_token TEXT NOT NULL,
                run_id TEXT,
                session_id TEXT,
                environment TEXT NOT NULL,
                updated_at REAL NOT NULL
            );
            """
            try SQLiteHelpers.exec(handle: handle, sql: sql, failure: { _ in APNsDeviceStoreError.databaseUnavailable })
        #endif
    }

    static func upsertDevice(_ record: APNsDeviceRecord, dbPath: String) -> Bool {
        #if canImport(SQLite3)
            do {
                guard let handle = try SQLiteHelpers.openHandle(dbPath: dbPath, unavailable: { _ in APNsDeviceStoreError.databaseUnavailable }) else {
                    return false
                }
                defer { sqlite3_close(handle) }
                try ensureTables(handle: handle)
                let sql = """
                INSERT INTO apns_devices (device_token, bundle_id, environment, device_name, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(device_token) DO UPDATE SET
                    bundle_id = excluded.bundle_id,
                    environment = excluded.environment,
                    device_name = excluded.device_name,
                    updated_at = excluded.updated_at;
                """
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
                defer { sqlite3_finalize(stmt) }
                SQLiteHelpers.bindText(stmt, index: 1, value: record.deviceToken)
                SQLiteHelpers.bindText(stmt, index: 2, value: record.bundleID)
                SQLiteHelpers.bindText(stmt, index: 3, value: record.environment)
                SQLiteHelpers.bindText(stmt, index: 4, value: record.deviceName)
                _ = sqlite3_bind_double(stmt, 5, record.createdAt.timeIntervalSince1970)
                _ = sqlite3_bind_double(stmt, 6, record.updatedAt.timeIntervalSince1970)
                return sqlite3_step(stmt) == SQLITE_DONE
            } catch {
                return false
            }
        #else
            return false
        #endif
    }

    static func deleteDevice(token: String, dbPath: String) -> Bool {
        #if canImport(SQLite3)
            do {
                guard let handle = try SQLiteHelpers.openHandle(dbPath: dbPath, unavailable: { _ in APNsDeviceStoreError.databaseUnavailable }) else {
                    return false
                }
                defer { sqlite3_close(handle) }
                try ensureTables(handle: handle)
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(handle, "DELETE FROM apns_devices WHERE device_token = ?;", -1, &stmt, nil) == SQLITE_OK else { return false }
                defer { sqlite3_finalize(stmt) }
                SQLiteHelpers.bindText(stmt, index: 1, value: token)
                guard sqlite3_step(stmt) == SQLITE_DONE else { return false }
                return sqlite3_changes(handle) > 0
            } catch {
                return false
            }
        #else
            return false
        #endif
    }

    static func listDevices(dbPath: String) -> [APNsDeviceRecord] {
        #if canImport(SQLite3)
            do {
                guard let handle = try SQLiteHelpers.openHandle(dbPath: dbPath, unavailable: { _ in APNsDeviceStoreError.databaseUnavailable }) else {
                    return []
                }
                defer { sqlite3_close(handle) }
                try ensureTables(handle: handle)
                let sql = "SELECT device_token, bundle_id, environment, device_name, created_at, updated_at FROM apns_devices ORDER BY updated_at DESC;"
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
                defer { sqlite3_finalize(stmt) }
                var rows: [APNsDeviceRecord] = []
                while sqlite3_step(stmt) == SQLITE_ROW {
                    guard let token = SQLiteHelpers.columnText(stmt, index: 0),
                          let bundle = SQLiteHelpers.columnText(stmt, index: 1),
                          let env = SQLiteHelpers.columnText(stmt, index: 2)
                    else { continue }
                    rows.append(APNsDeviceRecord(
                        deviceToken: token,
                        bundleID: bundle,
                        environment: env,
                        deviceName: SQLiteHelpers.columnText(stmt, index: 3),
                        createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
                        updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
                    ))
                }
                return rows
            } catch {
                return []
            }
        #else
            return []
        #endif
    }

    static func upsertLiveActivity(_ record: APNsLiveActivityRecord, dbPath: String) -> Bool {
        #if canImport(SQLite3)
            do {
                guard let handle = try SQLiteHelpers.openHandle(dbPath: dbPath, unavailable: { _ in APNsDeviceStoreError.databaseUnavailable }) else {
                    return false
                }
                defer { sqlite3_close(handle) }
                try ensureTables(handle: handle)
                let sql = """
                INSERT INTO apns_live_activities (activity_id, push_token, run_id, session_id, environment, updated_at)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(activity_id) DO UPDATE SET
                    push_token = excluded.push_token,
                    run_id = excluded.run_id,
                    session_id = excluded.session_id,
                    environment = excluded.environment,
                    updated_at = excluded.updated_at;
                """
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
                defer { sqlite3_finalize(stmt) }
                SQLiteHelpers.bindText(stmt, index: 1, value: record.activityID)
                SQLiteHelpers.bindText(stmt, index: 2, value: record.pushToken)
                SQLiteHelpers.bindText(stmt, index: 3, value: record.runID?.uuidString)
                SQLiteHelpers.bindText(stmt, index: 4, value: record.sessionID?.uuidString)
                SQLiteHelpers.bindText(stmt, index: 5, value: record.environment)
                _ = sqlite3_bind_double(stmt, 6, record.updatedAt.timeIntervalSince1970)
                return sqlite3_step(stmt) == SQLITE_DONE
            } catch {
                return false
            }
        #else
            return false
        #endif
    }

    static func deleteLiveActivity(id: String, dbPath: String) -> Bool {
        #if canImport(SQLite3)
            do {
                guard let handle = try SQLiteHelpers.openHandle(dbPath: dbPath, unavailable: { _ in APNsDeviceStoreError.databaseUnavailable }) else {
                    return false
                }
                defer { sqlite3_close(handle) }
                try ensureTables(handle: handle)
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(handle, "DELETE FROM apns_live_activities WHERE activity_id = ?;", -1, &stmt, nil) == SQLITE_OK else { return false }
                defer { sqlite3_finalize(stmt) }
                SQLiteHelpers.bindText(stmt, index: 1, value: id)
                guard sqlite3_step(stmt) == SQLITE_DONE else { return false }
                return sqlite3_changes(handle) > 0
            } catch {
                return false
            }
        #else
            return false
        #endif
    }

    static func deleteLiveActivityByToken(pushToken: String, dbPath: String) -> Bool {
        #if canImport(SQLite3)
            do {
                guard let handle = try SQLiteHelpers.openHandle(dbPath: dbPath, unavailable: { _ in APNsDeviceStoreError.databaseUnavailable }) else {
                    return false
                }
                defer { sqlite3_close(handle) }
                try ensureTables(handle: handle)
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(handle, "DELETE FROM apns_live_activities WHERE push_token = ?;", -1, &stmt, nil) == SQLITE_OK else { return false }
                defer { sqlite3_finalize(stmt) }
                SQLiteHelpers.bindText(stmt, index: 1, value: pushToken)
                guard sqlite3_step(stmt) == SQLITE_DONE else { return false }
                return sqlite3_changes(handle) > 0
            } catch {
                return false
            }
        #else
            return false
        #endif
    }

    static func listLiveActivities(dbPath: String) -> [APNsLiveActivityRecord] {
        #if canImport(SQLite3)
            do {
                guard let handle = try SQLiteHelpers.openHandle(dbPath: dbPath, unavailable: { _ in APNsDeviceStoreError.databaseUnavailable }) else {
                    return []
                }
                defer { sqlite3_close(handle) }
                try ensureTables(handle: handle)
                let sql = "SELECT activity_id, push_token, run_id, session_id, environment, updated_at FROM apns_live_activities ORDER BY updated_at DESC;"
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
                defer { sqlite3_finalize(stmt) }
                var rows: [APNsLiveActivityRecord] = []
                while sqlite3_step(stmt) == SQLITE_ROW {
                    guard let id = SQLiteHelpers.columnText(stmt, index: 0),
                          let token = SQLiteHelpers.columnText(stmt, index: 1),
                          let env = SQLiteHelpers.columnText(stmt, index: 4)
                    else { continue }
                    let runUUID = SQLiteHelpers.columnText(stmt, index: 2).flatMap(UUID.init(uuidString:))
                    let sessionUUID = SQLiteHelpers.columnText(stmt, index: 3).flatMap(UUID.init(uuidString:))
                    rows.append(APNsLiveActivityRecord(
                        activityID: id,
                        pushToken: token,
                        runID: runUUID,
                        sessionID: sessionUUID,
                        environment: env,
                        updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
                    ))
                }
                return rows
            } catch {
                return []
            }
        #else
            return []
        #endif
    }

    static func clear(dbPath: String) {
        #if canImport(SQLite3)
            do {
                guard let handle = try SQLiteHelpers.openHandle(dbPath: dbPath, unavailable: { _ in APNsDeviceStoreError.databaseUnavailable }) else {
                    return
                }
                defer { sqlite3_close(handle) }
                try ensureTables(handle: handle)
                try SQLiteHelpers.exec(
                    handle: handle,
                    sql: "DELETE FROM apns_devices; DELETE FROM apns_live_activities;",
                    failure: { _ in APNsDeviceStoreError.databaseUnavailable }
                )
            } catch {}
        #endif
    }
}
