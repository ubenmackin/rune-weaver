// Rune Weaver Server — Partial `[heartbeat]` settings patch DTO and live-apply helper.

import Foundation
import RuneWeaverCore
import Vapor

/// Partial `[heartbeat]` patch for `PUT /settings`. Every field stays optional so editing one
/// control preserves the rest of the section.
public struct HeartbeatSettingsUpdate: Content, Sendable, Equatable {
    /// Whether the proactive heartbeat loop is enabled. Nil preserves the stored value.
    public var enabled: Bool?
    /// Cadence between evaluations in minutes (`5...1440`). Nil preserves the stored value.
    public var intervalMinutes: Int?
    /// Local quiet-hours start (`HH:mm`). Nil preserves the stored value.
    public var quietHoursStart: String?
    /// Local quiet-hours end (`HH:mm`). Nil preserves the stored value.
    public var quietHoursEnd: String?
    /// Optional owner-authored focus checklist. Nil preserves the stored value.
    public var checklist: String?

    /// Creates a partial heartbeat settings patch.
    public init(
        enabled: Bool? = nil,
        intervalMinutes: Int? = nil,
        quietHoursStart: String? = nil,
        quietHoursEnd: String? = nil,
        checklist: String? = nil
    ) {
        self.enabled = enabled
        self.intervalMinutes = intervalMinutes
        self.quietHoursStart = quietHoursStart
        self.quietHoursEnd = quietHoursEnd
        self.checklist = checklist
    }

    /// Populates a patch from a complete `HeartbeatConfig`.
    public init(_ config: HeartbeatConfig) {
        self.enabled = config.enabled
        self.intervalMinutes = config.intervalMinutes
        self.quietHoursStart = config.quietHoursStart
        self.quietHoursEnd = config.quietHoursEnd
        self.checklist = config.checklist
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case intervalMinutes
        case quietHoursStart
        case quietHoursEnd
        case checklist
    }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int?

        init?(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue: Int) {
            self.stringValue = "\(intValue)"
            self.intValue = intValue
        }
    }

    /// Decodes tolerantly on missing keys while rejecting unknown keys fail-closed.
    public init(from decoder: any Decoder) throws {
        let dynamic = try decoder.container(keyedBy: AnyKey.self)
        let known = Set(["enabled", "intervalMinutes", "quietHoursStart", "quietHoursEnd", "checklist"])
        for key in dynamic.allKeys where !known.contains(key.stringValue) {
            throw DecodingError.dataCorruptedError(
                forKey: key,
                in: dynamic,
                debugDescription: "Unknown heartbeat key '\(key.stringValue)'"
            )
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled)
        intervalMinutes = try container.decodeIfPresent(Int.self, forKey: .intervalMinutes)
        quietHoursStart = try container.decodeIfPresent(String.self, forKey: .quietHoursStart)
        quietHoursEnd = try container.decodeIfPresent(String.self, forKey: .quietHoursEnd)
        checklist = try container.decodeIfPresent(String.self, forKey: .checklist)
    }

    /// Merges present fields onto `config` and validates the resulting section.
    public func apply(to config: inout HeartbeatConfig) throws {
        if let enabled { config.enabled = enabled }
        if let intervalMinutes { config.intervalMinutes = intervalMinutes }
        if let quietHoursStart { config.quietHoursStart = quietHoursStart.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let quietHoursEnd { config.quietHoursEnd = quietHoursEnd.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let checklist { config.checklist = checklist }
        try config.validate()
    }
}

extension UpdateSettingsRequest {
    /// Applies the optional `[heartbeat]` patch onto `config`.
    func applyHeartbeat(to config: inout HeartbeatConfig) throws {
        try heartbeat?.apply(to: &config)
    }
}
