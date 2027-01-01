// Rune Weaver iOS — Shared ActivityKit attributes for run & streaming Live Activities.

import ActivityKit
import Foundation

struct WeaverRunActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        let status: String
        let phaseLabel: String
        let toolName: String?
        let needsApproval: Bool
        let wispMood: String
        let updatedAt: Double
    }

    let runID: String
    let sessionID: String?
    let kind: String
    let title: String
    let startedAt: Date
}
