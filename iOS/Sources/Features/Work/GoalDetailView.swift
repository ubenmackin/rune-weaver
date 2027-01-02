// Rune Weaver iOS — Goal detail view (status actions, interactive steps, triggers, events).

import SwiftUI

struct GoalDetailView: View {
    @Bindable var store: AppStore
    let goalID: UUID
    var showsNavigationTitle: Bool = true
    let onDeleted: () -> Void

    @State private var showEditSheet = false
    @State private var confirmDelete = false

    private var work: WorkStore { store.workStore }
    private var detail: GoalDetailDTO? {
        work.selectedGoalDetail?.goal.id == goalID ? work.selectedGoalDetail : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !showsNavigationTitle {
                    Text(detail?.goal.title ?? "Goal")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(RWColors.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let detail {
                    headerCard(detail.goal)
                    actionBar(detail.goal)
                    stepsCard(detail.steps)
                    if !detail.triggers.isEmpty {
                        triggersCard(detail.triggers)
                    }
                    if !detail.events.isEmpty {
                        eventsCard(detail.events)
                    }
                } else if work.isLoadingDetail {
                    ProgressView().tint(RWColors.accentViolet).frame(maxWidth: .infinity).padding(.top, 40)
                } else {
                    Text("Goal details unavailable offline.")
                        .font(.system(size: 13))
                        .foregroundStyle(RWColors.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .rwCard()
                }
            }
            .padding(16)
        }
        .background(RWColors.bgMain)
        .rwDetailNavigationTitle(detail?.goal.title ?? "Goal", enabled: showsNavigationTitle)
        .task(id: goalID) {
            await work.loadGoalDetail(id: goalID)
        }
        .sheet(isPresented: $showEditSheet) {
            if let existing = detail?.goal {
                GoalEditorSheet(store: store, existing: existing) { updated in
                    work.selectedGoalDetail = updated
                }
            }
        }
        .confirmationDialog("Remove Goal?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Abandon (Keep History)", role: .destructive) {
                Task {
                    if await work.deleteGoal(id: goalID, purge: false) {
                        store.showToast("Goal abandoned")
                        onDeleted()
                    }
                }
            }
            Button("Delete Permanently", role: .destructive) {
                Task {
                    if await work.deleteGoal(id: goalID, purge: true) {
                        store.showToast("Goal deleted")
                        onDeleted()
                    }
                }
            }
        }
    }

    private func headerCard(_ goal: GoalDTO) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                RWStatusDot(color: WorkFormatting.goalStatusColor(goal.status), size: 8)
                Text(WorkFormatting.goalStatusLabel(goal.status))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(WorkFormatting.goalStatusColor(goal.status))
                Spacer()
                Text(WorkFormatting.cadenceLabel(minutes: goal.stepIntervalMinutes))
                    .font(.system(size: 11))
                    .foregroundStyle(RWColors.textTertiary)
            }
            Text(goal.statement)
                .font(.system(size: 13.5))
                .foregroundStyle(RWColors.textSecondary)
            ProgressView(value: goal.progress.fraction)
                .tint(WorkFormatting.goalStatusColor(goal.status))
            HStack {
                Text("\(goal.progress.done) of \(goal.progress.total) steps done")
                    .font(.system(size: 11.5))
                    .foregroundStyle(RWColors.textTertiary)
                Spacer()
                if let next = goal.nextDueAt {
                    Text("Next: \(WorkFormatting.shortDateTime(next))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(RWColors.textTertiary)
                }
            }
        }
        .padding(14)
        .rwCard(accentStripe: WorkFormatting.goalStatusColor(goal.status))
    }

    private func actionBar(_ goal: GoalDTO) -> some View {
        HStack(spacing: 8) {
            let isAdvancing = work.advancingGoalID == goal.id
            Button {
                Task {
                    if await work.advanceGoal(id: goal.id) {
                        store.showToast("Goal turn started")
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    if isAdvancing {
                        ProgressView().scaleEffect(0.7).tint(.white)
                    } else {
                        Image(systemName: "play.fill").font(.system(size: 11))
                    }
                    Text("Advance")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RWColors.accentViolet, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isAdvancing || goal.normalizedStatus == "achieved" || goal.normalizedStatus == "abandoned")

            if goal.normalizedStatus == "active" || goal.normalizedStatus == "paused" || goal.normalizedStatus == "needs_input" {
                let isPaused = goal.normalizedStatus == "paused"
                Button {
                    Task {
                        let next = isPaused ? "active" : "paused"
                        _ = await work.patchGoal(id: goal.id, GoalPatchRequestDTO(status: next))
                    }
                } label: {
                    Text(isPaused ? "Resume" : "Pause")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(RWColors.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Button {
                showEditSheet = true
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 13))
                    .foregroundStyle(RWColors.textPrimary)
                    .padding(8)
                    .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit Goal")

            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13))
                    .foregroundStyle(RWColors.dotRed)
                    .padding(8)
                    .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete Goal")
        }
    }

    private func stepsCard(_ steps: [GoalStepDTO]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RWSectionLabel(text: "Plan Steps (\(steps.count))")
            if steps.isEmpty {
                Text("Weaver hasn't drafted steps for this goal yet.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(RWColors.textSecondary)
            } else {
                ForEach(steps.sorted(by: { $0.ordinal < $1.ordinal })) { step in
                    stepRow(step)
                }
            }
        }
        .padding(14)
        .rwCard()
    }

    private func stepRow(_ step: GoalStepDTO) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Menu {
                ForEach(["pending", "in_progress", "done", "skipped"], id: \.self) { state in
                    Button {
                        Task { _ = await work.updateGoalStep(goalID: goalID, stepID: step.id, status: state) }
                    } label: {
                        Label(WorkFormatting.stepStatusLabel(state), systemImage: WorkFormatting.stepStatusIcon(state))
                    }
                }
            } label: {
                Image(systemName: WorkFormatting.stepStatusIcon(step.status))
                    .font(.system(size: 16))
                    .foregroundStyle(WorkFormatting.stepStatusColor(step.status))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(step.status.lowercased() == "done" ? RWColors.textSecondary : RWColors.textPrimary)
                    .strikethrough(step.status.lowercased() == "done")
                if let notes = step.notes, !notes.isEmpty {
                    Text(notes)
                        .font(.system(size: 11.5))
                        .foregroundStyle(RWColors.textTertiary)
                }
            }
            Spacer()
        }
        .padding(10)
        .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9))
    }

    private func triggersCard(_ triggers: [GoalTriggerDTO]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RWSectionLabel(text: "Armed Triggers (\(triggers.count))")
            ForEach(triggers) { trigger in
                HStack {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(RWColors.dotAmber)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(trigger.eventKind)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(RWColors.textPrimary)
                        if let pattern = trigger.pattern, !pattern.isEmpty {
                            Text("Matches: \(pattern)")
                                .font(.system(size: 11))
                                .foregroundStyle(RWColors.textSecondary)
                        }
                    }
                    Spacer()
                    Text("\(trigger.cooldownMinutes)m cooldown")
                        .font(.system(size: 10.5))
                        .foregroundStyle(RWColors.textTertiary)
                }
                .padding(9)
                .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9))
            }
        }
        .padding(14)
        .rwCard()
    }

    private func eventsCard(_ events: [GoalEventDTO]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RWSectionLabel(text: "Recent Activity")
            ForEach(events.suffix(12).reversed()) { event in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(event.kind.replacingOccurrences(of: "_", with: " ").capitalized)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(RWColors.textSecondary)
                        Spacer()
                        if let date = event.createdAt {
                            Text(WorkFormatting.shortDateTime(date))
                                .font(.system(size: 10))
                                .foregroundStyle(RWColors.textTertiary)
                        }
                    }
                    Text(event.message)
                        .font(.system(size: 12))
                        .foregroundStyle(RWColors.textPrimary)
                }
                .padding(9)
                .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9))
            }
        }
        .padding(14)
        .rwCard()
    }
}
