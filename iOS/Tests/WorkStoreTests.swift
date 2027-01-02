// Rune Weaver iOS — Tests for WorkStore grouping, preferences, rollback, and SwiftData cache.

import Foundation
@testable import RuneWeaveriOS
import SwiftData
import Testing

@MainActor
struct WorkStoreTests {
    private func makeStore() throws -> (WorkStore, ModelContainer) {
        let container = try RWModelContainer.make(inMemory: true)
        let suiteName = "rw-work-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        let store = WorkStore(
            apiClient: RuneWeaverAPIClient(),
            modelContext: container.mainContext,
            preferences: WorkHubPreferencesStore(defaults: defaults)
        )
        return (store, container)
    }

    @Test
    func `Groups goals by lifecycle status including unplanned under active`() {
        let goals = [
            GoalDTO(id: UUID(), title: "Ask me", statement: "s", status: "needs_input"),
            GoalDTO(id: UUID(), title: "Running", statement: "s", status: "active"),
            GoalDTO(id: UUID(), title: "Drafting", statement: "s", status: "unplanned"),
            GoalDTO(id: UUID(), title: "Paused", statement: "s", status: "paused"),
            GoalDTO(id: UUID(), title: "Done", statement: "s", status: "achieved"),
            GoalDTO(id: UUID(), title: "Dropped", statement: "s", status: "abandoned")
        ]
        let grouped = WorkStore.groupGoals(goals)
        #expect(grouped.needsInput.map(\.title) == ["Ask me"])
        #expect(grouped.active.map(\.title) == ["Running", "Drafting"])
        #expect(grouped.paused.map(\.title) == ["Paused"])
        #expect(grouped.closed.map(\.title) == ["Done", "Dropped"])
    }

    @Test
    func `Groups schedules into one-offs, monitors, and recurring`() {
        let earlier = Date(timeIntervalSince1970: 1_800_000_000)
        let later = Date(timeIntervalSince1970: 1_800_003_600)
        let jobs = [
            SchedulerJobDTO(id: UUID(), name: "Later Check-in", schedule: "", runAt: later),
            SchedulerJobDTO(id: UUID(), name: "Earlier Check-in", schedule: "", runAt: earlier),
            SchedulerJobDTO(id: UUID(), name: "Price Monitor", schedule: "0 * * * *", isMonitor: true),
            SchedulerJobDTO(id: UUID(), name: "Morning Digest", schedule: "0 7 * * *")
        ]
        let grouped = WorkStore.groupSchedules(jobs)
        #expect(grouped.oneOffs.map(\.name) == ["Earlier Check-in", "Later Check-in"])
        #expect(grouped.monitors.map(\.name) == ["Price Monitor"])
        #expect(grouped.recurring.map(\.name) == ["Morning Digest"])
    }

    @Test
    func `spaceColorMapperMapsGreenToGreenSwatchAndDropsEmeraldAlias`() {
        #expect(RWSpaceColors.color(for: "green") == RWColors.dotGreen)
        #expect(RWSpaceColors.color(for: "emerald") == RWColors.accentViolet)
    }

    @Test
    func `WorkHubPreferencesStore persists segment and disclosure states`() throws {
        let suiteName = "rw-work-prefs-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let prefs = WorkHubPreferencesStore(defaults: defaults)
        #expect(prefs.selectedSegment == .spaces)
        #expect(prefs.isExpanded("work:waits"))
        #expect(!prefs.isExpanded("work:goals_closed", defaultOpen: false))

        prefs.selectedSegment = .schedules
        prefs.setExpanded("work:waits", false)
        prefs.setExpanded("work:goals_closed", true)

        let reloaded = WorkHubPreferencesStore(defaults: defaults)
        #expect(reloaded.selectedSegment == .schedules)
        #expect(!reloaded.isExpanded("work:waits"))
        #expect(reloaded.isExpanded("work:goals_closed", defaultOpen: false))
    }

    @Test
    func `toggleSkillEnabled rolls back optimistically on API failure`() async throws {
        let (store, container) = try makeStore()
        defer { _ = container }
        store.skills = [
            SkillSummaryDTO(
                slug: "flight-check",
                name: "Flight Check",
                description: "Compare fares",
                enabled: true,
                source: "owner",
                updatedAt: "2027-01-01T10:00:00Z"
            )
        ]

        await store.toggleSkillEnabled(slug: "flight-check")
        #expect(store.skills.first?.enabled == true)
        #expect(store.workError != nil)
    }

    @Test
    func `SwiftData caches and hydrates goals, jobs, waits, and skills offline`() throws {
        let (store, container) = try makeStore()
        let goalID = UUID()
        let jobID = UUID()
        let spaceID = UUID()
        store.goals = [
            GoalDTO(
                id: goalID,
                title: "Book hotels",
                statement: "Compare options",
                status: "active",
                progress: GoalProgressDTO(done: 1, total: 3),
                stepIntervalMinutes: 1440,
                spaceId: spaceID
            )
        ]
        store.skills = [
            SkillSummaryDTO(
                slug: "hotel-search",
                name: "Hotel Search",
                description: "Find family suites",
                enabled: true,
                source: "owner",
                updatedAt: "2027-01-01T10:00:00Z"
            )
        ]
        let jobs = [
            SchedulerJobDTO(
                id: jobID,
                name: "Check rates",
                schedule: "0 8 * * *",
                prompt: "Compare rates",
                enabled: true,
                isMonitor: true,
                spaceID: spaceID,
                monitorState: MonitorStateSummaryDTO(lastSummary: "Unchanged")
            )
        ]
        let waits = [
            WaitConditionDTO(
                id: "wait-1",
                title: "Hotel confirmation",
                channel: "email",
                resumePrompt: "Update itinerary",
                status: "waiting",
                expiresAt: "2027-01-10T00:00:00Z"
            )
        ]

        store.syncCache(jobs: jobs, waits: waits)

        let hydrated = WorkStore(apiClient: RuneWeaverAPIClient(), modelContext: container.mainContext)
        #expect(hydrated.goals.first?.id == goalID)
        #expect(hydrated.goals.first?.progress.done == 1)
        #expect(hydrated.skills.first?.slug == "hotel-search")
        #expect(hydrated.cachedJobs().first?.id == jobID)
        #expect(hydrated.cachedJobs().first?.monitorState?.lastSummary == "Unchanged")
        #expect(hydrated.cachedWaits().first?.id == "wait-1")
    }

    @Test
    func `WorkDetailSelection maps and matches segments accurately`() {
        let id = UUID()
        let cases: [(WorkDetailSelection, WorkHubSegment)] = [
            (.space(id), .spaces),
            (.goal(id), .goals),
            (.schedule(id), .schedules),
            (.playbook("flight-check"), .playbooks)
        ]

        for (selection, expected) in cases {
            #expect(selection.segment == expected)
            #expect(selection.matches(expected))
            for other in WorkHubSegment.allCases where other != expected {
                #expect(!selection.matches(other))
            }
        }
    }
}
