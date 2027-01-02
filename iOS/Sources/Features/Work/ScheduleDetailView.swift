// Rune Weaver iOS — Schedule / Monitor detail view with Run Now, toggle, and edit sheet.

import SwiftUI

struct ScheduleDetailView: View {
    @Bindable var store: AppStore
    let jobID: UUID
    var showsNavigationTitle: Bool = true
    let onDeleted: () -> Void

    @State private var showEditSheet = false
    @State private var confirmDelete = false

    private var work: WorkStore { store.workStore }
    private var job: SchedulerJobDTO? {
        store.jobs.first(where: { $0.id == jobID })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !showsNavigationTitle {
                    Text(job?.name ?? "Schedule")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(RWColors.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let job {
                    actionBar(job)
                    triggerCard(job)
                    promptCard(job)
                    if job.isMonitor, let monitor = job.monitorState {
                        monitorCard(monitor)
                    }
                } else {
                    Text("This schedule is no longer available.")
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
        .rwDetailNavigationTitle(job?.name ?? "Schedule", enabled: showsNavigationTitle)
        .sheet(isPresented: $showEditSheet) {
            if let existing = job {
                ScheduleEditorSheet(store: store, existing: existing) { _ in
                    Task { await store.refreshAll() }
                }
            }
        }
        .confirmationDialog("Delete Schedule?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task {
                    if await work.deleteJob(id: jobID) {
                        store.showToast("Schedule deleted")
                        await store.refreshAll()
                        onDeleted()
                    }
                }
            }
        }
    }

    private func actionBar(_ job: SchedulerJobDTO) -> some View {
        HStack(spacing: 8) {
            let isRunning = work.runningJobID == job.id
            let canRun = job.enabled && !(job.isOneOff && job.hasFiredOneOff)
            Button {
                Task {
                    if await work.runJobNow(id: job.id) {
                        store.showToast("Run started")
                        await store.refreshAll()
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    if isRunning {
                        ProgressView().scaleEffect(0.7).tint(.white)
                    } else {
                        Image(systemName: "play.fill").font(.system(size: 11))
                    }
                    Text("Run Now")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(canRun ? RWColors.accentViolet : RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!canRun || isRunning)

            Spacer()

            if !job.isWatcher {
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
                .accessibilityLabel("Edit Schedule")
            }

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
            .accessibilityLabel("Delete Schedule")
        }
    }

    private func triggerCard(_ job: SchedulerJobDTO) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                RWSectionLabel(text: "Trigger")
                Spacer()
                Toggle("Enabled", isOn: Binding(
                    get: { job.enabled },
                    set: { newValue in
                        Task {
                            if await work.updateJob(id: job.id, UpdateSchedulerJobDTO(enabled: newValue)) != nil {
                                await store.refreshAll()
                            }
                        }
                    }
                ))
                .labelsHidden()
                .tint(RWColors.accentViolet)
                .disabled(job.isOneOff && job.hasFiredOneOff)
            }

            if let runAt = job.runAt {
                detailRow(label: "Type", value: job.hasFiredOneOff ? "One-Off Check-in (Fired)" : "One-Off Check-in")
                detailRow(label: "Fire At", value: WorkFormatting.shortDateTime(runAt))
            } else if job.hasCronTrigger {
                detailRow(label: "Type", value: job.isMonitor ? "Stateful Monitor (Cron)" : "Recurring Cron")
                detailRow(label: "Schedule", value: job.schedule)
            }
            if job.isWatcher {
                detailRow(label: "Watcher", value: job.watcherSource ?? job.pollAccount ?? "Configured on Mac")
                Text("Watcher & email poll rules are edited on the Mac web dashboard.")
                    .font(.system(size: 11))
                    .foregroundStyle(RWColors.textTertiary)
            }
            if let createdBy = job.createdBy {
                detailRow(label: "Created By", value: createdBy.capitalized)
            }
            if let spaceID = job.spaceID, let space = store.spaces.first(where: { $0.id == spaceID }) {
                detailRow(label: "Space", value: space.name)
            }
        }
        .padding(14)
        .rwCard(accentStripe: job.isMonitor ? RWColors.stripeActivity : RWColors.stripeBriefing)
    }

    private func promptCard(_ job: SchedulerJobDTO) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RWSectionLabel(text: "Instructions")
            Text(job.prompt.isEmpty ? "No prompt configured." : job.prompt)
                .font(.system(size: 13))
                .foregroundStyle(RWColors.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .rwCard()
    }

    private func monitorCard(_ monitor: MonitorStateSummaryDTO) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RWSectionLabel(text: "Monitor State")
            if let checked = monitor.lastCheckedAt {
                detailRow(label: "Last Checked", value: WorkFormatting.shortDateTime(checked))
            }
            if let changed = monitor.lastChangedAt {
                detailRow(label: "Last Changed", value: WorkFormatting.shortDateTime(changed))
            }
            detailRow(label: "Unchanged Streak", value: "\(monitor.consecutiveUnchanged)")
            if monitor.consecutiveErrors > 0 {
                detailRow(label: "Errors", value: "\(monitor.consecutiveErrors)")
            }
            if let summary = monitor.lastSummary, !summary.isEmpty {
                Text(summary)
                    .font(.system(size: 12.5))
                    .foregroundStyle(RWColors.textSecondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(14)
        .rwCard()
    }

    private func detailRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(RWColors.textSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(RWColors.textPrimary)
        }
    }
}
