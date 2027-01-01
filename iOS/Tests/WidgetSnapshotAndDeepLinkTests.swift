// Rune Weaver iOS — Tests for App Group WidgetSnapshot persistence and deep-link routing.

import Foundation
@testable import RuneWeaveriOS
import Testing

struct WidgetSnapshotAndDeepLinkTests {
    @Test
    func `WidgetSnapshotStore saves, loads, and clears snapshot cleanly`() {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-widget-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let sample = WidgetSnapshot(
            statusText: "Operational",
            isReachable: true,
            wispMood: "attention",
            personaColor: "violet",
            pendingApprovalCount: 2,
            topApprovalTitle: "Send reply to Bob",
            activeRunCount: 1,
            latestBriefingTitle: "Morning Digest",
            latestBriefingSummary: "3 emails need review",
            upcomingJobs: [WidgetUpcomingItem(id: "j1", title: "Check-in", subtitle: "Jun 2", isMonitor: false)],
            activeWaits: [WidgetWaitItem(id: "w1", title: "Quote", channel: "Email")],
            updatedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )

        WidgetSnapshotStore.save(sample, to: fileURL, reloadTimelines: false)
        let loaded = WidgetSnapshotStore.load(from: fileURL)
        #expect(loaded == sample)

        try? FileManager.default.removeItem(at: fileURL)
        #expect(WidgetSnapshotStore.load(from: fileURL) == .empty)
    }

    @Test
    func `RWDeepLink parses tab, voice, approval, session, and pair routes`() throws {
        let inboxURL = try #require(URL(string: "runeweaver://tab/inbox"))
        let workURL = try #require(URL(string: "runeweaver://tab/work"))
        let voiceURL = try #require(URL(string: "runeweaver://voice"))
        #expect(RWDeepLink.parse(inboxURL) == .tab(.inbox))
        #expect(RWDeepLink.parse(workURL) == .tab(.work))
        #expect(RWDeepLink.parse(voiceURL) == .voice)

        let id = UUID()
        let approvalURL = try #require(URL(string: "runeweaver://approval/\(id.uuidString)"))
        let sessionURL = try #require(URL(string: "runeweaver://session/\(id.uuidString)"))
        #expect(RWDeepLink.parse(approvalURL) == .approval(id))
        #expect(RWDeepLink.parse(sessionURL) == .session(id))

        let pairURL = try #require(URL(string: "runeweaver://pair?url=http://10.0.0.2:8080&token=abc"))
        let webURL = try #require(URL(string: "https://example.com/tab/inbox"))
        #expect(RWDeepLink.parse(pairURL) == .pair(pairURL))
        #expect(RWDeepLink.parse(webURL) == nil)
    }
}
