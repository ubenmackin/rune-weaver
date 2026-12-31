// Rune Weaver Core — Missed-schedule policy and SQLite schema migration constants.

import Foundation

/// How a recurring cron job behaves when a scheduled fire time passed while the host slept or was offline.
public enum SchedulerMisfirePolicy: String, Sendable, Codable, Equatable, CaseIterable {
    /// Only run within the strict grace window of the scheduled time; skip stale slots.
    case strict
    /// Run once as soon as possible on wake or launch when the latest scheduled slot never started.
    case catchUp = "catch_up"

    /// Parses a persisted or user-supplied policy token, trimming surrounding whitespace.
    /// Returns `nil` when non-empty and unrecognized.
    public static func parseStrict(_ raw: String) -> SchedulerMisfirePolicy? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return SchedulerMisfirePolicy(rawValue: trimmed)
    }
}

/// Identifies who created a scheduler job.
public enum SchedulerJobCreator: String, Sendable, Codable, Equatable, CaseIterable {
    /// Created manually by the operator.
    case owner
    /// Proposed by the agent and approved by the operator.
    case agent

    /// Parses a persisted or supplied creator token, trimming whitespace.
    public static func parseStrict(_ raw: String) -> SchedulerJobCreator? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return SchedulerJobCreator(rawValue: trimmed)
    }
}

extension SchedulerJobConfig {
    /// Additive columns tracking cron misfire policy and per-slot execution state.
    public static let cronTrackingColumnMigrationStatements: [String] = [
        "ALTER TABLE scheduler_jobs ADD COLUMN misfire_policy TEXT NOT NULL DEFAULT 'strict';",
        "ALTER TABLE scheduler_jobs ADD COLUMN last_scheduled_slot_at REAL;",
        "ALTER TABLE scheduler_jobs ADD COLUMN schedule_anchor_at REAL;"
    ]

    /// Additive columns tracking one-off check-ins, auto-expiry, provenance, and Space linkage.
    public static let oneOffColumnMigrationStatements: [String] = [
        "ALTER TABLE scheduler_jobs ADD COLUMN run_at REAL;",
        "ALTER TABLE scheduler_jobs ADD COLUMN expires_at REAL;",
        "ALTER TABLE scheduler_jobs ADD COLUMN fired_at REAL;",
        "ALTER TABLE scheduler_jobs ADD COLUMN created_by TEXT NOT NULL DEFAULT 'owner';",
        "ALTER TABLE scheduler_jobs ADD COLUMN origin_session_id TEXT;",
        "ALTER TABLE scheduler_jobs ADD COLUMN space_id TEXT;"
    ]

    /// Additive column marking recurring/watcher jobs as stateful diffing monitors.
    public static let monitorColumnMigrationStatements: [String] = [
        "ALTER TABLE scheduler_jobs ADD COLUMN is_monitor INTEGER NOT NULL DEFAULT 0;"
    ]

    /// Applies the additive cron misfire migrations through a caller-supplied executor.
    public static func applyCronTrackingColumnMigrations(_ exec: (String) -> Void) {
        for statement in cronTrackingColumnMigrationStatements {
            exec(statement)
        }
    }

    /// Applies the additive one-off, expiry, provenance, and Space migrations.
    public static func applyOneOffColumnMigrations(_ exec: (String) -> Void) {
        for statement in oneOffColumnMigrationStatements {
            exec(statement)
        }
    }

    /// Applies the additive stateful monitor column migration.
    public static func applyMonitorColumnMigrations(_ exec: (String) -> Void) {
        for statement in monitorColumnMigrationStatements {
            exec(statement)
        }
    }
}
