// Rune Weaver iOS — Shared App Group snapshot written by the app and read by Widgets.

import Foundation
import WidgetKit

struct WidgetUpcomingItem: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let isMonitor: Bool
}

struct WidgetWaitItem: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let title: String
    let channel: String
}

struct WidgetSnapshot: Codable, Sendable, Equatable {
    let statusText: String
    let isReachable: Bool
    let wispMood: String
    let personaColor: String
    let pendingApprovalCount: Int
    let topApprovalTitle: String?
    let activeRunCount: Int
    let latestBriefingTitle: String?
    let latestBriefingSummary: String?
    let upcomingJobs: [WidgetUpcomingItem]
    let activeWaits: [WidgetWaitItem]
    let updatedAt: Date

    static let empty = WidgetSnapshot(
        statusText: "Not paired",
        isReachable: false,
        wispMood: "idle",
        personaColor: "violet",
        pendingApprovalCount: 0,
        topApprovalTitle: nil,
        activeRunCount: 0,
        latestBriefingTitle: nil,
        latestBriefingSummary: nil,
        upcomingJobs: [],
        activeWaits: [],
        updatedAt: Date()
    )
}

enum WidgetSnapshotStore {
    static let appGroup = "group.com.volcrypt.RuneWeaver"
    static let fileName = "widget_snapshot.json"

    static func defaultFileURL() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent(fileName)
    }

    static func save(_ snapshot: WidgetSnapshot, to fileURL: URL? = defaultFileURL(), reloadTimelines: Bool = true) {
        guard let fileURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
        if reloadTimelines {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    static func load(from fileURL: URL? = defaultFileURL()) -> WidgetSnapshot {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else {
            return .empty
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(WidgetSnapshot.self, from: data)) ?? .empty
    }

    static func clear(at fileURL: URL? = defaultFileURL()) {
        guard let fileURL else { return }
        try? FileManager.default.removeItem(at: fileURL)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
