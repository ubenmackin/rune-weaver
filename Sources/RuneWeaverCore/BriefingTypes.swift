// Rune Weaver Core — Briefings & Alerts domain models, bounds, and turn-scoped publish gate.

import Foundation

/// Fixed code bounds for Dashboard Briefings & Alerts (cannot be relaxed via config).
public enum BriefingBounds {
    /// Maximum character length for a briefing card title.
    public static let maxTitleChars = 160
    /// Maximum character length for a briefing card summary.
    public static let maxSummaryChars = 400
    /// Maximum character length for a collapsible markdown body.
    public static let maxBodyChars = 8000
    /// Maximum number of metric chips per briefing card.
    public static let maxMetrics = 6
    /// Maximum character length for a metric label.
    public static let maxMetricLabelChars = 40
    /// Maximum character length for a metric value.
    public static let maxMetricValueChars = 60
    /// Maximum number of structured highlight rows per briefing card.
    public static let maxHighlights = 6
    /// Maximum character length for a highlight badge.
    public static let maxHighlightBadgeChars = 24
    /// Maximum character length for a highlight title.
    public static let maxHighlightTitleChars = 160
    /// Maximum character length for a highlight subtitle.
    public static let maxHighlightSubtitleChars = 240
    /// Maximum character length for an action button label.
    public static let maxActionLabelChars = 48
    /// Maximum character length for a validated external action URL.
    public static let maxActionURLChars = 2048
    /// Maximum persisted briefing rows before oldest-first eviction.
    public static let maxRows = 500
    /// Maximum briefings published via `briefing.publish` inside one background turn.
    public static let maxBriefingsPerTurn = 3
    /// Default list query limit.
    public static let defaultListLimit = 30
    /// Hard maximum list query limit.
    public static let maxListLimit = 100

    /// Trims and caps `raw` to `limit` characters, returning `nil` when blank.
    public static func boundedText(_ raw: String?, limit: Int) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.count > limit ? String(trimmed.prefix(limit)) : trimmed
    }

    /// Validates an external action URL: allows strictly `http://` or `https://` with a non-empty host.
    public static func sanitizedActionURL(_ raw: String?) -> String? {
        guard let trimmed = boundedText(raw, limit: maxActionURLChars),
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty
        else {
            return nil
        }
        return trimmed
    }
}

/// Visual/semantic category of a Dashboard Briefing card.
public enum BriefingKind: String, Sendable, Codable, Equatable, CaseIterable {
    case alert
    case digest
    case update
}

/// Urgency level of a Dashboard Briefing card.
public enum BriefingSeverity: String, Sendable, Codable, Equatable, CaseIterable {
    case info
    case notable
    case urgent
}

/// Accent tone for metric chips and highlight badges.
public enum BriefingTone: String, Sendable, Codable, Equatable, CaseIterable {
    case `default`
    case positive
    case warning
    case danger
}

/// Engine subsystem that emitted a Briefing card.
public enum BriefingSourceKind: String, Sendable, Codable, Equatable, CaseIterable {
    case monitor
    case heartbeat
    case scheduler
    case goal
}

/// Filter selector for listing briefings.
public enum BriefingStatusFilter: String, Sendable, Equatable {
    case unread
    case dismissed
    case all
}

/// Compact key/value metric chip displayed inside a Briefing card.
public struct BriefingMetric: Sendable, Codable, Equatable {
    public let label: String
    public let value: String
    public let tone: BriefingTone

    public init(label: String, value: String, tone: BriefingTone = .default) {
        self.label = BriefingBounds.boundedText(label, limit: BriefingBounds.maxMetricLabelChars) ?? ""
        self.value = BriefingBounds.boundedText(value, limit: BriefingBounds.maxMetricValueChars) ?? ""
        self.tone = tone
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let label = try container.decode(String.self, forKey: .label)
        let value = try container.decode(String.self, forKey: .value)
        let tone = try container.decodeIfPresent(BriefingTone.self, forKey: .tone) ?? .default
        self.init(label: label, value: value, tone: tone)
    }

    private enum CodingKeys: String, CodingKey {
        case label
        case value
        case tone
    }
}

/// Structured row surfaced inside a Briefing card (e.g., urgent email or pending calendar approval).
public struct BriefingHighlight: Sendable, Codable, Equatable {
    public let badge: String
    public let tone: BriefingTone
    public let title: String
    public let subtitle: String?
    public let sessionId: UUID?
    public let approvalId: UUID?

    public init(
        badge: String,
        tone: BriefingTone = .default,
        title: String,
        subtitle: String? = nil,
        sessionId: UUID? = nil,
        approvalId: UUID? = nil
    ) {
        self.badge = BriefingBounds.boundedText(badge, limit: BriefingBounds.maxHighlightBadgeChars) ?? ""
        self.tone = tone
        self.title = BriefingBounds.boundedText(title, limit: BriefingBounds.maxHighlightTitleChars) ?? ""
        self.subtitle = BriefingBounds.boundedText(subtitle, limit: BriefingBounds.maxHighlightSubtitleChars)
        self.sessionId = sessionId
        self.approvalId = approvalId
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let badge = try container.decode(String.self, forKey: .badge)
        let tone = try container.decodeIfPresent(BriefingTone.self, forKey: .tone) ?? .default
        let title = try container.decode(String.self, forKey: .title)
        let subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle)
        let sessionId = try container.decodeIfPresent(UUID.self, forKey: .sessionId)
        let approvalId = try container.decodeIfPresent(UUID.self, forKey: .approvalId)
        self.init(
            badge: badge,
            tone: tone,
            title: title,
            subtitle: subtitle,
            sessionId: sessionId,
            approvalId: approvalId
        )
    }

    private enum CodingKeys: String, CodingKey {
        case badge
        case tone
        case title
        case subtitle
        case sessionId
        case approvalId
    }
}

/// Optional structured Briefing fields carried by `monitor.report` or `briefing.publish`.
public struct BriefingDraft: Sendable, Equatable {
    public let title: String?
    public let kind: BriefingKind?
    public let severity: BriefingSeverity?
    public let summary: String?
    public let markdownBody: String?
    public let metrics: [BriefingMetric]
    public let highlights: [BriefingHighlight]
    public let actionUrl: String?
    public let actionLabel: String?

    public init(
        title: String? = nil,
        kind: BriefingKind? = nil,
        severity: BriefingSeverity? = nil,
        summary: String? = nil,
        markdownBody: String? = nil,
        metrics: [BriefingMetric] = [],
        highlights: [BriefingHighlight] = [],
        actionUrl: String? = nil,
        actionLabel: String? = nil
    ) {
        self.title = BriefingBounds.boundedText(title, limit: BriefingBounds.maxTitleChars)
        self.kind = kind
        self.severity = severity
        self.summary = BriefingBounds.boundedText(summary, limit: BriefingBounds.maxSummaryChars)
        self.markdownBody = BriefingBounds.boundedText(markdownBody, limit: BriefingBounds.maxBodyChars)
        self.metrics = Array(metrics.filter { !$0.label.isEmpty && !$0.value.isEmpty }.prefix(BriefingBounds.maxMetrics))
        self.highlights = Array(highlights.filter { !$0.title.isEmpty }.prefix(BriefingBounds.maxHighlights))
        self.actionUrl = BriefingBounds.sanitizedActionURL(actionUrl)
        self.actionLabel = BriefingBounds.boundedText(actionLabel, limit: BriefingBounds.maxActionLabelChars)
    }

    /// Parses optional `metrics` and `highlights` arrays from decoded JSON arguments.
    public static func parse(from rawObject: [String: Any]) -> BriefingDraft? {
        let title = rawObject["title"] as? String
        let kindRaw = (rawObject["kind"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let kind = kindRaw.flatMap(BriefingKind.init(rawValue:))
        let severityRaw = (rawObject["severity"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let severity = severityRaw.flatMap(BriefingSeverity.init(rawValue:))
        let summary = rawObject["summary"] as? String
        let body = (rawObject["body"] as? String) ?? (rawObject["markdownBody"] as? String)
        let actionUrl = rawObject["actionUrl"] as? String
        let actionLabel = rawObject["actionLabel"] as? String

        var metrics: [BriefingMetric] = []
        if let rawMetrics = rawObject["metrics"] as? [[String: Any]] {
            for entry in rawMetrics.prefix(BriefingBounds.maxMetrics) {
                guard let label = entry["label"] as? String,
                      let value = entry["value"] as? String
                else { continue }
                let toneRaw = (entry["tone"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let tone = toneRaw.flatMap(BriefingTone.init(rawValue:)) ?? .default
                let metric = BriefingMetric(label: label, value: value, tone: tone)
                if !metric.label.isEmpty, !metric.value.isEmpty {
                    metrics.append(metric)
                }
            }
        }

        var highlights: [BriefingHighlight] = []
        if let rawHighlights = rawObject["highlights"] as? [[String: Any]] {
            for entry in rawHighlights.prefix(BriefingBounds.maxHighlights) {
                guard let itemTitle = entry["title"] as? String else { continue }
                let badge = (entry["badge"] as? String) ?? "NOTE"
                let toneRaw = (entry["tone"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let tone = toneRaw.flatMap(BriefingTone.init(rawValue:)) ?? .default
                let subtitle = entry["subtitle"] as? String
                let sessionId = (entry["sessionId"] as? String).flatMap(UUID.init(uuidString:))
                let approvalId = (entry["approvalId"] as? String).flatMap(UUID.init(uuidString:))
                let highlight = BriefingHighlight(
                    badge: badge,
                    tone: tone,
                    title: itemTitle,
                    subtitle: subtitle,
                    sessionId: sessionId,
                    approvalId: approvalId
                )
                if !highlight.title.isEmpty {
                    highlights.append(highlight)
                }
            }
        }

        let hasCardContent =
            BriefingBounds.boundedText(title, limit: BriefingBounds.maxTitleChars) != nil
                || kind != nil
                || severity != nil
                || BriefingBounds.boundedText(body, limit: BriefingBounds.maxBodyChars) != nil
                || !metrics.isEmpty
                || !highlights.isEmpty
                || BriefingBounds.sanitizedActionURL(actionUrl) != nil
        guard hasCardContent else { return nil }

        return BriefingDraft(
            title: title,
            kind: kind,
            severity: severity,
            summary: summary,
            markdownBody: body,
            metrics: metrics,
            highlights: highlights,
            actionUrl: actionUrl,
            actionLabel: actionLabel
        )
    }
}

/// Persisted Dashboard Briefing card.
public struct BriefingItem: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let kind: BriefingKind
    public let severity: BriefingSeverity
    public let title: String
    public let summary: String
    public let markdownBody: String?
    public let metrics: [BriefingMetric]
    public let highlights: [BriefingHighlight]
    public let actionUrl: String?
    public let actionLabel: String?
    public let sourceKind: BriefingSourceKind
    public let sourceName: String
    public let jobId: UUID?
    public let spaceId: UUID?
    public let sessionId: UUID?
    public let runId: UUID?
    public let createdAt: Date
    public let readAt: Date?
    public let dismissedAt: Date?

    public init(
        id: UUID = UUID(),
        kind: BriefingKind = .alert,
        severity: BriefingSeverity = .notable,
        title: String,
        summary: String,
        markdownBody: String? = nil,
        metrics: [BriefingMetric] = [],
        highlights: [BriefingHighlight] = [],
        actionUrl: String? = nil,
        actionLabel: String? = nil,
        sourceKind: BriefingSourceKind,
        sourceName: String,
        jobId: UUID? = nil,
        spaceId: UUID? = nil,
        sessionId: UUID? = nil,
        runId: UUID? = nil,
        createdAt: Date = Date(),
        readAt: Date? = nil,
        dismissedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.severity = severity
        self.title = BriefingBounds.boundedText(title, limit: BriefingBounds.maxTitleChars) ?? "Briefing"
        self.summary = BriefingBounds.boundedText(summary, limit: BriefingBounds.maxSummaryChars) ?? ""
        self.markdownBody = BriefingBounds.boundedText(markdownBody, limit: BriefingBounds.maxBodyChars)
        self.metrics = Array(metrics.filter { !$0.label.isEmpty && !$0.value.isEmpty }.prefix(BriefingBounds.maxMetrics))
        self.highlights = Array(highlights.filter { !$0.title.isEmpty }.prefix(BriefingBounds.maxHighlights))
        self.actionUrl = BriefingBounds.sanitizedActionURL(actionUrl)
        self.actionLabel = BriefingBounds.boundedText(actionLabel, limit: BriefingBounds.maxActionLabelChars)
        self.sourceKind = sourceKind
        self.sourceName = BriefingBounds.boundedText(sourceName, limit: BriefingBounds.maxTitleChars) ?? sourceKind.rawValue
        self.jobId = jobId
        self.spaceId = spaceId
        self.sessionId = sessionId
        self.runId = runId
        self.createdAt = createdAt
        self.readAt = readAt
        self.dismissedAt = dismissedAt
    }
}
