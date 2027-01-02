// Rune Weaver iOS — Unit tests for Home formatting helpers and Work deep navigation.

import Foundation
@testable import RuneWeaveriOS
import SwiftData
import Testing

struct HomeFormattingTests {
    @Test
    func `notableRecentReports filters active, index, skipped, and blank runs`() {
        let okChat = makeRun(kind: "chat", status: "ok", message: "Plan trip", response: "Booked.")
        let running = makeRun(kind: "chat", status: "running", message: "Working", response: nil)
        let indexRun = makeRun(kind: "index", status: "ok", message: "Indexed mail", response: "Done.")
        let skipped = makeRun(kind: "scheduler", status: "skipped", message: "Skipped job", response: nil)
        let blank = makeRun(kind: "chat", status: "ok", message: "   ", response: "  \n ")
        let okSched = makeRun(kind: "scheduler", status: "ok", message: "Morning Summary", response: "10 emails.")
        let okGoal = makeRun(kind: "goal", status: "ok", message: "Goal step", response: "Updated.")

        let limited = HomeFormatting.notableRecentReports(
            from: [running, okChat, indexRun, skipped, blank, okSched, okGoal],
            limit: 2
        )
        #expect(limited.count == 2)
        #expect(limited.map(\.id) == [okChat.id, okSched.id])
    }

    @Test
    func `notableRecentReports excludes deleted chat sessions and deduplicates by sessionID`() {
        let liveSession = UUID()
        let deletedSession = UUID()

        let newestLive = makeRun(kind: "chat", status: "ok", message: "Latest turn", response: "Done.", sessionID: liveSession)
        let olderLive = makeRun(kind: "chat", status: "ok", message: "Earlier turn", response: "Old.", sessionID: liveSession)
        let deletedChat = makeRun(kind: "chat", status: "ok", message: "Hi", response: "Happy New Year!", sessionID: deletedSession)
        let schedRun = makeRun(kind: "scheduler", status: "ok", message: "Morning Summary", response: "Sent.", sessionID: nil)
        let goalRun = makeRun(kind: "goal", status: "ok", message: "Goal step", response: "Checked.", sessionID: deletedSession)

        let filtered = HomeFormatting.notableRecentReports(
            from: [deletedChat, newestLive, olderLive, schedRun, goalRun],
            validSessionIDs: [liveSession],
            limit: 5
        )
        #expect(filtered.map(\.id) == [newestLive.id, schedRun.id, goalRun.id])

        // When validSessionIDs is nil (sessions not yet loaded), chat runs are kept and still deduplicated.
        let withoutFilter = HomeFormatting.notableRecentReports(
            from: [deletedChat, newestLive, olderLive],
            validSessionIDs: nil,
            limit: 5
        )
        #expect(withoutFilter.map(\.id) == [deletedChat.id, newestLive.id])
    }

    @Test
    func `upcomingJobs excludes disabled and fired one-offs and prioritizes one-offs then monitors`() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let firedOneOff = SchedulerJobDTO(
            id: UUID(),
            name: "Fired",
            schedule: "",
            enabled: true,
            runAt: now.addingTimeInterval(-3600),
            firedAt: now.addingTimeInterval(-3500)
        )
        let disabled = SchedulerJobDTO(
            id: UUID(),
            name: "Disabled",
            schedule: "0 9 * * *",
            enabled: false
        )
        let recurring = SchedulerJobDTO(
            id: UUID(),
            name: "Recurring",
            schedule: "0 7 * * *",
            enabled: true,
            isMonitor: false
        )
        let monitor = SchedulerJobDTO(
            id: UUID(),
            name: "Monitor",
            schedule: "0 10 * * *",
            enabled: true,
            isMonitor: true
        )
        let laterOneOff = SchedulerJobDTO(
            id: UUID(),
            name: "Later One-Off",
            schedule: "",
            enabled: true,
            runAt: now.addingTimeInterval(7200)
        )
        let soonerOneOff = SchedulerJobDTO(
            id: UUID(),
            name: "Sooner One-Off",
            schedule: "",
            enabled: true,
            runAt: now.addingTimeInterval(1800)
        )

        let result = HomeFormatting.upcomingJobs(
            from: [firedOneOff, disabled, recurring, monitor, laterOneOff, soonerOneOff],
            limit: 3
        )
        #expect(result.map(\.name) == ["Sooner One-Off", "Later One-Off", "Monitor"])
    }

    @Test
    func `scheduleSubtitle humanizes cron expressions and formats one-offs and watchers`() {
        let monitorDaily = SchedulerJobDTO(
            id: UUID(),
            name: "Price watch",
            schedule: "0 10 * * *",
            isMonitor: true
        )
        #expect(HomeFormatting.scheduleSubtitle(for: monitorDaily) == "Monitor · Daily 10:00 AM")

        let eveningDaily = SchedulerJobDTO(
            id: UUID(),
            name: "Evening check",
            schedule: "30 19 * * *",
            isMonitor: false
        )
        #expect(HomeFormatting.scheduleSubtitle(for: eveningDaily) == "Daily 7:30 PM")

        let midnightDaily = SchedulerJobDTO(
            id: UUID(),
            name: "Nightly",
            schedule: "0 0 * * *",
            isMonitor: false
        )
        #expect(HomeFormatting.scheduleSubtitle(for: midnightDaily) == "Daily 12:00 AM")

        let hourly = SchedulerJobDTO(
            id: UUID(),
            name: "Hourly check",
            schedule: "0 * * * *"
        )
        #expect(HomeFormatting.scheduleSubtitle(for: hourly) == "Hourly")

        let interval = SchedulerJobDTO(
            id: UUID(),
            name: "Fast poll",
            schedule: "*/15 * * * *"
        )
        #expect(HomeFormatting.scheduleSubtitle(for: interval) == "Every 15m")

        let complex = SchedulerJobDTO(
            id: UUID(),
            name: "Weekdays",
            schedule: "0 9 * * 1-5"
        )
        #expect(HomeFormatting.scheduleSubtitle(for: complex) == "0 9 * * 1-5")

        let watcher = SchedulerJobDTO(
            id: UUID(),
            name: "Mail watcher",
            schedule: "",
            watcherSource: "email"
        )
        #expect(HomeFormatting.scheduleSubtitle(for: watcher) == "Watcher · email")

        let oneOff = SchedulerJobDTO(
            id: UUID(),
            name: "Brief",
            schedule: "",
            runAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        #expect(HomeFormatting.scheduleSubtitle(for: oneOff).hasPrefix("One-off · "))
    }

    @Test
    func `relativeTime formats seconds, minutes, hours, days, and rejects invalid strings`() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let iso = ISO8601DateFormatter()

        #expect(HomeFormatting.relativeTime(from: iso.string(from: now.addingTimeInterval(-20)), now: now) == "now")
        #expect(HomeFormatting.relativeTime(from: iso.string(from: now.addingTimeInterval(-300)), now: now) == "5m")
        #expect(HomeFormatting.relativeTime(from: iso.string(from: now.addingTimeInterval(-18000)), now: now) == "5h")
        #expect(HomeFormatting.relativeTime(from: iso.string(from: now.addingTimeInterval(-259_200)), now: now) == "3d")
        #expect(HomeFormatting.relativeTime(from: "not-a-date", now: now) == nil)
        #expect(HomeFormatting.relativeTime(from: nil, now: now) == nil)
    }

    @Test
    func `runKindLabel and durationLabel return compact labels`() {
        #expect(HomeFormatting.runKindLabel("chat") == "Chat")
        #expect(HomeFormatting.runKindLabel("scheduler") == "Sched")
        #expect(HomeFormatting.runKindLabel("goal") == "Goal")
        #expect(HomeFormatting.runKindLabel("webhook") == "Hook")
        #expect(HomeFormatting.runKindLabel("tool") == "Tool")
        #expect(HomeFormatting.runKindLabel("custom") == "Custom")

        #expect(HomeFormatting.durationLabel(milliseconds: nil) == nil)
        #expect(HomeFormatting.durationLabel(milliseconds: 0) == nil)
        #expect(HomeFormatting.durationLabel(milliseconds: 450) == "450ms")
        #expect(HomeFormatting.durationLabel(milliseconds: 12000) == "12s")
        #expect(HomeFormatting.durationLabel(milliseconds: 125_000) == "2m 5s")
    }

    @Test
    @MainActor
    func `AppStore openWork updates tab, segment, pending selection, and create sheet`() throws {
        let container = try RWModelContainer.make(inMemory: true)
        let store = AppStore(
            credentialsStore: InMemoryCredentialsStore(),
            modelContext: container.mainContext
        )
        let jobID = UUID()

        store.openWork(segment: .schedules, selection: .schedule(jobID), createSheet: nil)
        #expect(store.selectedTab == .work)
        #expect(store.workStore.preferences.selectedSegment == .schedules)
        #expect(store.workStore.pendingSelection == .schedule(jobID))
        #expect(store.workStore.activeCreateSheet == nil)

        store.openWork(segment: .spaces, createSheet: .space)
        #expect(store.selectedTab == .work)
        #expect(store.workStore.preferences.selectedSegment == .spaces)
        #expect(store.workStore.pendingSelection == nil)
        #expect(store.workStore.activeCreateSheet == .space)
    }

    private func makeRun(
        kind: String,
        status: String,
        message: String,
        response: String?,
        sessionID: UUID? = nil
    ) -> RunLogDTO {
        RunLogDTO(
            id: UUID(),
            jobID: nil,
            sessionID: sessionID,
            goalId: nil,
            kind: kind,
            status: status,
            message: message,
            timestamp: "2027-01-01T12:00:00Z",
            response: response,
            totalTokens: 1200,
            durationMs: 2500
        )
    }
}
