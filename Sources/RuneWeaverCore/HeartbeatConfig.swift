// Rune Weaver Core — Opt-in proactive heartbeat configuration, live box, validation, and TOML helpers.

import Foundation
import os

/// `[heartbeat]` — opt-in periodic autonomous radar with quiet hours and a deterministic pre-check.
public struct HeartbeatConfig: Sendable, Equatable {
    /// Fail-closed default: heartbeat stays off until the owner enables it.
    public static let defaultEnabled = false
    /// Default cadence between heartbeat checks in minutes.
    public static let defaultIntervalMinutes = 30
    /// Minimum allowed heartbeat cadence in minutes.
    public static let minIntervalMinutes = 5
    /// Maximum allowed heartbeat cadence in minutes.
    public static let maxIntervalMinutes = 1440
    /// Default local quiet-hours start (`HH:mm`).
    public static let defaultQuietHoursStart = "22:00"
    /// Default local quiet-hours end (`HH:mm`).
    public static let defaultQuietHoursEnd = "07:00"
    /// Maximum character length for the optional focus checklist.
    public static let maxChecklistChars = 2000

    /// Whether the proactive heartbeat loop is active.
    public var enabled: Bool
    /// Minutes between heartbeat evaluations (`5...1440`).
    public var intervalMinutes: Int
    /// Local quiet-hours start time (`HH:mm`).
    public var quietHoursStart: String
    /// Local quiet-hours end time (`HH:mm`).
    public var quietHoursEnd: String
    /// Optional owner-authored focus checklist evaluated on active beats.
    public var checklist: String

    /// Creates a heartbeat configuration.
    public init(
        enabled: Bool = defaultEnabled,
        intervalMinutes: Int = defaultIntervalMinutes,
        quietHoursStart: String = defaultQuietHoursStart,
        quietHoursEnd: String = defaultQuietHoursEnd,
        checklist: String = ""
    ) {
        self.enabled = enabled
        self.intervalMinutes = intervalMinutes
        self.quietHoursStart = quietHoursStart
        self.quietHoursEnd = quietHoursEnd
        self.checklist = checklist
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case intervalMinutes
        case quietHoursStart
        case quietHoursEnd
        case checklist
    }

    /// Parses a strict `HH:mm` clock string (`00:00` through `23:59`).
    public static func parseHourMinute(_ raw: String) -> (hour: Int, minute: Int)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0 ... 23).contains(hour), (0 ... 59).contains(minute)
        else {
            return nil
        }
        return (hour, minute)
    }

    /// Returns whether `date` falls inside the configured local quiet-hours window.
    /// Overnight windows (e.g. `22:00` to `07:00`) wrap midnight; equal start/end returns `false`.
    public func isInQuietHours(at date: Date, calendar: Calendar = .current) -> Bool {
        guard let start = Self.parseHourMinute(quietHoursStart),
              let end = Self.parseHourMinute(quietHoursEnd)
        else {
            return false
        }
        let startMinutes = start.hour * 60 + start.minute
        let endMinutes = end.hour * 60 + end.minute
        guard startMinutes != endMinutes else { return false }
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let current = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if startMinutes < endMinutes {
            return current >= startMinutes && current < endMinutes
        }
        return current >= startMinutes || current < endMinutes
    }

    /// Returns a copy with interval clamped into `5...1440` and checklist trimmed to bounds.
    public func clamped() -> HeartbeatConfig {
        let trimmedList = checklist.trimmingCharacters(in: .whitespacesAndNewlines)
        let boundedList = trimmedList.count > Self.maxChecklistChars
            ? String(trimmedList.prefix(Self.maxChecklistChars))
            : trimmedList
        return HeartbeatConfig(
            enabled: enabled,
            intervalMinutes: min(max(intervalMinutes, Self.minIntervalMinutes), Self.maxIntervalMinutes),
            quietHoursStart: quietHoursStart.trimmingCharacters(in: .whitespacesAndNewlines),
            quietHoursEnd: quietHoursEnd.trimmingCharacters(in: .whitespacesAndNewlines),
            checklist: boundedList
        )
    }

    /// Validates interval bounds, `HH:mm` clock strings, and checklist length.
    public func validate() throws {
        guard (Self.minIntervalMinutes ... Self.maxIntervalMinutes).contains(intervalMinutes) else {
            throw ConfigError.validationError(
                field: "heartbeat.interval_minutes",
                message: "must be between \(Self.minIntervalMinutes) and \(Self.maxIntervalMinutes) (got \(intervalMinutes))"
            )
        }
        guard Self.parseHourMinute(quietHoursStart) != nil else {
            throw ConfigError.validationError(
                field: "heartbeat.quiet_hours_start",
                message: "must be HH:mm (00:00-23:59), got '\(quietHoursStart)'"
            )
        }
        guard Self.parseHourMinute(quietHoursEnd) != nil else {
            throw ConfigError.validationError(
                field: "heartbeat.quiet_hours_end",
                message: "must be HH:mm (00:00-23:59), got '\(quietHoursEnd)'"
            )
        }
        if checklist.count > Self.maxChecklistChars {
            throw ConfigError.validationError(
                field: "heartbeat.checklist",
                message: "must be \(Self.maxChecklistChars) characters or fewer"
            )
        }
    }
}

extension HeartbeatConfig: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? Self.defaultEnabled
        intervalMinutes = try container.decodeIfPresent(Int.self, forKey: .intervalMinutes) ?? Self.defaultIntervalMinutes
        quietHoursStart = try container.decodeIfPresent(String.self, forKey: .quietHoursStart) ?? Self.defaultQuietHoursStart
        quietHoursEnd = try container.decodeIfPresent(String.self, forKey: .quietHoursEnd) ?? Self.defaultQuietHoursEnd
        checklist = try container.decodeIfPresent(String.self, forKey: .checklist) ?? ""
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(intervalMinutes, forKey: .intervalMinutes)
        try container.encode(quietHoursStart, forKey: .quietHoursStart)
        try container.encode(quietHoursEnd, forKey: .quietHoursEnd)
        try container.encode(checklist, forKey: .checklist)
    }
}

/// Thread-safe live box so Settings updates apply to the scheduler worker without restart.
public final class HeartbeatConfigBox: Sendable {
    private let state: OSAllocatedUnfairLock<HeartbeatConfig>

    /// Creates a box holding the given config snapshot.
    public init(_ config: HeartbeatConfig = HeartbeatConfig()) {
        state = OSAllocatedUnfairLock(initialState: config)
    }

    /// Current heartbeat config snapshot.
    public var current: HeartbeatConfig {
        state.withLock { $0 }
    }

    /// Replaces the live heartbeat config snapshot.
    public func update(_ config: HeartbeatConfig) {
        state.withLock { $0 = config }
    }
}

extension RuneWeaverConfig {
    /// Known `[heartbeat]` TOML keys in file shape.
    static let heartbeatKnownKeys: Set<String> = [
        "enabled",
        "interval_minutes",
        "quiet_hours_start",
        "quiet_hours_end",
        "checklist"
    ]

    /// Decodes the additive `[heartbeat]` section, defaulting omitted keys.
    static func decodeHeartbeat(_ root: TOMLNode, into config: inout RuneWeaverConfig) throws {
        guard let node = root.tables["heartbeat"] else { return }
        for key in node.values.keys where !heartbeatKnownKeys.contains(key) {
            throw ConfigError.validationError(field: "heartbeat.\(key)", message: "unknown key '\(key)'")
        }
        for key in node.tables.keys where !heartbeatKnownKeys.contains(key) {
            throw ConfigError.validationError(field: "heartbeat.\(key)", message: "unknown key '\(key)'")
        }
        for key in node.arrays.keys where !heartbeatKnownKeys.contains(key) {
            throw ConfigError.validationError(field: "heartbeat.\(key)", message: "unknown key '\(key)'")
        }
        if let enabled = try node.strictBool("enabled", field: "heartbeat.enabled") {
            config.heartbeat.enabled = enabled
        }
        if let interval = try node.strictInt("interval_minutes", field: "heartbeat.interval_minutes") {
            config.heartbeat.intervalMinutes = interval
        }
        if let start = try node.strictString("quiet_hours_start", field: "heartbeat.quiet_hours_start") {
            config.heartbeat.quietHoursStart = start
        }
        if let end = try node.strictString("quiet_hours_end", field: "heartbeat.quiet_hours_end") {
            config.heartbeat.quietHoursEnd = end
        }
        if let checklist = try node.strictString("checklist", field: "heartbeat.checklist") {
            config.heartbeat.checklist = checklist
        }
    }

    /// Renders the additive `[heartbeat]` section.
    func renderHeartbeatTOML() -> [String] {
        var lines = [
            "[heartbeat]",
            "enabled = \(heartbeat.enabled)",
            "interval_minutes = \(heartbeat.intervalMinutes)",
            "quiet_hours_start = \(Self.tomlQuoted(heartbeat.quietHoursStart))",
            "quiet_hours_end = \(Self.tomlQuoted(heartbeat.quietHoursEnd))"
        ]
        if !heartbeat.checklist.isEmpty {
            lines.append("checklist = \(Self.tomlQuoted(heartbeat.checklist))")
        }
        lines.append("")
        return lines
    }
}
