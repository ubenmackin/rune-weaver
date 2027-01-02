// Rune Weaver iOS — Observable Work Hub state store (Spaces, Goals, Schedules/Waits, Playbooks).

import Foundation
import Observation
import SwiftData
import SwiftUI

enum WorkCreateSheetKind: String, Identifiable, Sendable {
    case space
    case goal
    case schedule
    case playbook

    var id: String { rawValue }
}

enum WorkDetailSelection: Hashable, Sendable {
    case space(UUID)
    case goal(UUID)
    case schedule(UUID)
    case playbook(String)

    var segment: WorkHubSegment {
        switch self {
        case .space: .spaces
        case .goal: .goals
        case .schedule: .schedules
        case .playbook: .playbooks
        }
    }

    func matches(_ segment: WorkHubSegment) -> Bool {
        self.segment == segment
    }
}

struct GoalGroups: Equatable, Sendable {
    let needsInput: [GoalDTO]
    let active: [GoalDTO]
    let paused: [GoalDTO]
    let closed: [GoalDTO]

    var isEmpty: Bool {
        needsInput.isEmpty && active.isEmpty && paused.isEmpty && closed.isEmpty
    }
}

struct ScheduleGroups: Equatable, Sendable {
    let oneOffs: [SchedulerJobDTO]
    let monitors: [SchedulerJobDTO]
    let recurring: [SchedulerJobDTO]

    var isEmpty: Bool {
        oneOffs.isEmpty && monitors.isEmpty && recurring.isEmpty
    }
}

enum WorkFormatting {
    static func cadenceLabel(minutes: Int) -> String {
        if minutes < 60 { return "Every \(minutes)m" }
        if minutes == 60 { return "Hourly" }
        if minutes % 1440 == 0 {
            let days = minutes / 1440
            return days == 1 ? "Daily" : "Every \(days)d"
        }
        if minutes % 60 == 0 { return "Every \(minutes / 60)h" }
        return "Every \(minutes)m"
    }

    static func shortDateTime(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    static func shortDateTime(isoString: String) -> String {
        guard let date = FlexibleDateDecoder.parseISO8601(isoString) else { return isoString }
        return shortDateTime(date)
    }

    static func goalStatusLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "needs_input", "needsinput": "Needs Input"
        case "unplanned": "Planning"
        default: raw.capitalized
        }
    }

    static func goalStatusColor(_ raw: String) -> Color {
        switch raw.lowercased() {
        case "active", "unplanned": RWColors.accentViolet
        case "needs_input", "needsinput": RWColors.dotAmber
        case "paused": RWColors.textTertiary
        case "achieved": RWColors.dotGreen
        case "abandoned": RWColors.dotRed
        default: RWColors.textSecondary
        }
    }

    static func stepStatusColor(_ raw: String) -> Color {
        switch raw.lowercased() {
        case "done": RWColors.dotGreen
        case "in_progress": RWColors.accentViolet
        case "skipped": RWColors.textTertiary
        default: RWColors.textSecondary
        }
    }

    static func stepStatusIcon(_ raw: String) -> String {
        switch raw.lowercased() {
        case "done": "checkmark.circle.fill"
        case "in_progress": "circle.dotted.circle"
        case "skipped": "forward.circle"
        default: "circle"
        }
    }

    static func stepStatusLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "in_progress": "In Progress"
        default: raw.capitalized
        }
    }
}

@Observable
@MainActor
final class WorkStore {
    var goals: [GoalDTO] = []
    var skills: [SkillSummaryDTO] = []
    var allSpacesIncludingArchived: [SpaceSummaryDTO] = []
    var allWaitsIncludingResolved: [WaitConditionDTO] = []

    var showArchivedSpaces = false
    var showResolvedWaits = false

    var selectedSpaceDetail: SpaceDetailDTO?
    var selectedGoalDetail: GoalDetailDTO?
    var selectedSkillDocument: SkillDocumentDTO?
    var activeCreateSheet: WorkCreateSheetKind?
    var pendingSelection: WorkDetailSelection?

    var isLoadingLists = false
    var isLoadingDetail = false
    var isSaving = false
    var advancingGoalID: UUID?
    var runningJobID: UUID?
    var workError: String?

    let apiClient: RuneWeaverAPIClient
    let modelContext: ModelContext?
    var preferences: WorkHubPreferencesStore

    init(
        apiClient: RuneWeaverAPIClient,
        modelContext: ModelContext? = nil,
        preferences: WorkHubPreferencesStore = WorkHubPreferencesStore()
    ) {
        self.apiClient = apiClient
        self.modelContext = modelContext
        self.preferences = preferences
        hydrateFromCache()
    }

    // MARK: - Grouping

    static func groupGoals(_ items: [GoalDTO]) -> GoalGroups {
        var needsInput: [GoalDTO] = []
        var active: [GoalDTO] = []
        var paused: [GoalDTO] = []
        var closed: [GoalDTO] = []
        for goal in items {
            switch goal.normalizedStatus {
            case "needs_input", "needsinput":
                needsInput.append(goal)
            case "paused":
                paused.append(goal)
            case "achieved", "abandoned":
                closed.append(goal)
            default:
                active.append(goal)
            }
        }
        return GoalGroups(needsInput: needsInput, active: active, paused: paused, closed: closed)
    }

    static func groupSchedules(_ items: [SchedulerJobDTO]) -> ScheduleGroups {
        var oneOffs: [SchedulerJobDTO] = []
        var monitors: [SchedulerJobDTO] = []
        var recurring: [SchedulerJobDTO] = []
        for job in items {
            if job.isOneOff {
                oneOffs.append(job)
            } else if job.isMonitor {
                monitors.append(job)
            } else {
                recurring.append(job)
            }
        }
        oneOffs.sort { ($0.runAt ?? .distantFuture) < ($1.runAt ?? .distantFuture) }
        return ScheduleGroups(oneOffs: oneOffs, monitors: monitors, recurring: recurring)
    }

    func presentCreateSheetForActiveSegment() {
        switch preferences.selectedSegment {
        case .spaces: activeCreateSheet = .space
        case .goals: activeCreateSheet = .goal
        case .schedules: activeCreateSheet = .schedule
        case .playbooks: activeCreateSheet = .playbook
        }
    }

    func reset() {
        goals = []
        skills = []
        allSpacesIncludingArchived = []
        allWaitsIncludingResolved = []
        selectedSpaceDetail = nil
        selectedGoalDetail = nil
        selectedSkillDocument = nil
        activeCreateSheet = nil
        pendingSelection = nil
        workError = nil
        advancingGoalID = nil
        runningJobID = nil
    }

    // MARK: - List & Detail Loading

    func loadWorkLists(silent: Bool = false) async {
        isLoadingLists = true
        defer { isLoadingLists = false }
        var firstError: Error?

        do {
            goals = try await apiClient.fetchGoals()
        } catch {
            firstError = firstError ?? error
        }

        do {
            skills = try await apiClient.fetchSkills(includeDisabled: true)
        } catch {
            firstError = firstError ?? error
        }

        if showArchivedSpaces, let rows = try? await apiClient.fetchSpaces(includeArchived: true) {
            allSpacesIncludingArchived = rows
        }

        if showResolvedWaits, let rows = try? await apiClient.fetchWaits(includeResolved: true) {
            allWaitsIncludingResolved = rows
        }

        if let firstError {
            if !silent {
                workError = firstError.localizedDescription
            }
        } else {
            workError = nil
        }
    }

    func loadSpaceDetail(id: UUID) async {
        isLoadingDetail = true
        defer { isLoadingDetail = false }
        do {
            selectedSpaceDetail = try await apiClient.fetchSpace(id: id)
            workError = nil
        } catch {
            workError = error.localizedDescription
        }
    }

    func loadGoalDetail(id: UUID) async {
        isLoadingDetail = true
        defer { isLoadingDetail = false }
        do {
            selectedGoalDetail = try await apiClient.fetchGoal(id: id)
            workError = nil
        } catch {
            workError = error.localizedDescription
        }
    }

    func loadSkillDocument(slug: String) async {
        isLoadingDetail = true
        defer { isLoadingDetail = false }
        do {
            selectedSkillDocument = try await apiClient.fetchSkill(slug: slug)
            workError = nil
        } catch {
            workError = error.localizedDescription
        }
    }

    func refreshArchivedSpacesIfNeeded() async {
        guard showArchivedSpaces else { return }
        if let rows = try? await apiClient.fetchSpaces(includeArchived: true) {
            allSpacesIncludingArchived = rows
        }
    }

    func refreshResolvedWaitsIfNeeded() async {
        guard showResolvedWaits else { return }
        if let rows = try? await apiClient.fetchWaits(includeResolved: true) {
            allWaitsIncludingResolved = rows
        }
    }
}
