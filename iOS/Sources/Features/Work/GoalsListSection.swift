// Rune Weaver iOS — Status-grouped Goals list section with persisted disclosures.

import SwiftUI

struct GoalsListSection: View {
    @Bindable var store: AppStore
    let onSelect: (WorkDetailSelection) -> Void

    private var work: WorkStore { store.workStore }
    private var prefs: WorkHubPreferencesStore { work.preferences }

    var body: some View {
        let grouped = WorkStore.groupGoals(work.goals)
        if grouped.isEmpty {
            Section {
                Text("No goals yet. Tap + to track a multi-step outcome.")
                    .font(.system(size: 13))
                    .foregroundStyle(RWColors.textSecondary)
                    .listRowBackground(RWColors.bgCard)
            }
        } else {
            if !grouped.needsInput.isEmpty {
                goalGroup(title: "Needs Input", key: "work:goals_needs_input", items: grouped.needsInput, defaultOpen: true)
            }
            if !grouped.active.isEmpty {
                goalGroup(title: "Active", key: "work:goals_active", items: grouped.active, defaultOpen: true)
            }
            if !grouped.paused.isEmpty {
                goalGroup(title: "Paused", key: "work:goals_paused", items: grouped.paused, defaultOpen: true)
            }
            if !grouped.closed.isEmpty {
                goalGroup(title: "Completed & Abandoned", key: "work:goals_closed", items: grouped.closed, defaultOpen: false)
            }
        }
    }

    private func goalGroup(title: String, key: String, items: [GoalDTO], defaultOpen: Bool) -> some View {
        Section {
            DisclosureGroup(isExpanded: prefs.binding(for: key, defaultOpen: defaultOpen)) {
                ForEach(items) { goal in
                    goalRow(goal)
                }
            } label: {
                RWSectionLabel(text: "\(title) (\(items.count))")
            }
            .listRowBackground(RWColors.bgCard)
        }
    }

    private func goalRow(_ goal: GoalDTO) -> some View {
        let space = goal.spaceId.flatMap { id in store.spaces.first(where: { $0.id == id }) }
        return Button {
            onSelect(.goal(goal.id))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    RWStatusDot(color: WorkFormatting.goalStatusColor(goal.status), size: 7)
                    Text(goal.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(RWColors.textPrimary)
                        .lineLimit(1)
                    if goal.isPlanning {
                        Text("Planning…")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(RWColors.accentViolet)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(RWColors.accentViolet.opacity(0.16), in: Capsule())
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(RWColors.textTertiary)
                }

                ProgressView(value: goal.progress.fraction)
                    .tint(WorkFormatting.goalStatusColor(goal.status))

                HStack(spacing: 8) {
                    Text("\(goal.progress.done)/\(goal.progress.total) steps")
                        .font(.system(size: 11))
                        .foregroundStyle(RWColors.textSecondary)
                    Text("· \(WorkFormatting.cadenceLabel(minutes: goal.stepIntervalMinutes))")
                        .font(.system(size: 11))
                        .foregroundStyle(RWColors.textTertiary)
                    if let space {
                        HStack(spacing: 4) {
                            RWStatusDot(color: RWSpaceColors.color(for: space.colorToken), size: 5)
                            Text(space.name)
                                .font(.system(size: 10.5))
                                .foregroundStyle(RWColors.textSecondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                Task { _ = await work.deleteGoal(id: goal.id, purge: false) }
            } label: {
                Label("Abandon", systemImage: "xmark.circle")
            }
            if goal.normalizedStatus == "active" || goal.normalizedStatus == "paused" {
                Button {
                    let next = goal.normalizedStatus == "paused" ? "active" : "paused"
                    Task { _ = await work.patchGoal(id: goal.id, GoalPatchRequestDTO(status: next)) }
                } label: {
                    Label(goal.normalizedStatus == "paused" ? "Resume" : "Pause", systemImage: "pause.circle")
                }
                .tint(RWColors.accentViolet)
            }
        }
    }
}
