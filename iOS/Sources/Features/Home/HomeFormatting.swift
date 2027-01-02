// Rune Weaver iOS — Pure formatting and filtering helpers for the Home control center.

import Foundation
import SwiftUI

enum HomeFormatting: Sendable {
    static func notableRecentReports(
        from runs: [RunLogDTO],
        validSessionIDs: Set<UUID>? = nil,
        limit: Int
    ) -> [RunLogDTO] {
        guard limit > 0 else { return [] }
        var seenSessions = Set<UUID>()
        var result: [RunLogDTO] = []
        result.reserveCapacity(limit)

        for run in runs {
            guard !run.isActive else { continue }
            if run.kind.lowercased() == "index" { continue }
            if run.status.lowercased() == "skipped" { continue }
            if let validSessionIDs,
               run.kind.lowercased() == "chat",
               let sessionID = run.sessionID,
               !validSessionIDs.contains(sessionID)
            {
                continue
            }
            let hasMessage = !run.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasResponse = !(run.response?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            guard hasMessage || hasResponse else { continue }
            if let sessionID = run.sessionID, !seenSessions.insert(sessionID).inserted {
                continue
            }
            result.append(run)
            if result.count == limit {
                break
            }
        }
        return result
    }

    static func upcomingJobs(from jobs: [SchedulerJobDTO], limit: Int) -> [SchedulerJobDTO] {
        guard limit > 0 else { return [] }
        let eligible = jobs.enumerated().filter { _, job in
            job.enabled && !(job.isOneOff && job.hasFiredOneOff)
        }
        let sorted = eligible.sorted { lhs, rhs in
            let leftRank = jobSortRank(lhs.element)
            let rightRank = jobSortRank(rhs.element)
            if leftRank != rightRank {
                return leftRank < rightRank
            }
            if leftRank == 0, let leftDate = lhs.element.runAt, let rightDate = rhs.element.runAt, leftDate != rightDate {
                return leftDate < rightDate
            }
            return lhs.offset < rhs.offset
        }
        return Array(sorted.prefix(limit).map(\.element))
    }

    private static func jobSortRank(_ job: SchedulerJobDTO) -> Int {
        if job.isOneOff, job.runAt != nil { return 0 }
        if job.isMonitor { return 1 }
        return 2
    }

    static func scheduleSubtitle(for job: SchedulerJobDTO) -> String {
        if let runAt = job.runAt {
            return "One-off · \(WorkFormatting.shortDateTime(runAt))"
        }
        if job.hasCronTrigger {
            let humanized = humanizeCron(job.schedule)
            return job.isMonitor ? "Monitor · \(humanized)" : humanized
        }
        if let source = job.watcherSource?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty {
            return "Watcher · \(source)"
        }
        return job.isMonitor ? "Monitor" : "Scheduled"
    }

    static func humanizeCron(_ expression: String) -> String {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count == 5 else { return trimmed }

        let minutePart = parts[0]
        let hourPart = parts[1]
        let dayOfMonth = parts[2]
        let month = parts[3]
        let dayOfWeek = parts[4]

        guard dayOfMonth == "*", month == "*", dayOfWeek == "*" else {
            return trimmed
        }

        if hourPart == "*", minutePart == "0" {
            return "Hourly"
        }

        if hourPart == "*", minutePart.hasPrefix("*/"), let interval = Int(minutePart.dropFirst(2)), interval > 0 {
            return "Every \(interval)m"
        }

        if let minute = Int(minutePart), let hour = Int(hourPart), (0 ... 59).contains(minute), (0 ... 23).contains(hour) {
            return "Daily \(format12Hour(hour: hour, minute: minute))"
        }

        return trimmed
    }

    private static func format12Hour(hour: Int, minute: Int) -> String {
        let suffix = hour < 12 ? "AM" : "PM"
        let displayHour: Int = if hour == 0 {
            12
        } else if hour > 12 {
            hour - 12
        } else {
            hour
        }
        let minuteText = minute < 10 ? "0\(minute)" : "\(minute)"
        return "\(displayHour):\(minuteText) \(suffix)"
    }

    static func relativeTime(from isoString: String?, now: Date = Date()) -> String? {
        guard let isoString, !isoString.isEmpty, let date = FlexibleDateDecoder.parseISO8601(isoString) else {
            return nil
        }
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        if seconds < 86400 { return "\(seconds / 3600)h" }
        if seconds < 86400 * 14 { return "\(seconds / 86400)d" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    static func runKindLabel(_ kind: String) -> String {
        switch kind.lowercased() {
        case "chat": "Chat"
        case "scheduler": "Sched"
        case "goal": "Goal"
        case "webhook": "Hook"
        case "tool": "Tool"
        default: kind.capitalized
        }
    }

    static func durationLabel(milliseconds: Int?) -> String? {
        guard let milliseconds, milliseconds > 0 else { return nil }
        if milliseconds < 1000 { return "\(milliseconds)ms" }
        let totalSeconds = milliseconds / 1000
        if totalSeconds < 60 { return "\(totalSeconds)s" }
        return "\(totalSeconds / 60)m \(totalSeconds % 60)s"
    }

    static func statusDotColor(for status: String) -> Color {
        switch status.lowercased() {
        case "ok": RWColors.dotGreen
        case "error", "denied": RWColors.dotRed
        case "interrupted", "cancelled", "awaiting_approval": RWColors.dotAmber
        default: RWColors.textSecondary
        }
    }

    static func reportSummary(for run: RunLogDTO) -> String {
        if let response = run.response {
            let collapsed = response
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty })
            if let collapsed, !collapsed.isEmpty {
                return collapsed
            }
        }
        return run.status.capitalized
    }
}
