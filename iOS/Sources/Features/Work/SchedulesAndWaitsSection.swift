// Rune Weaver iOS — Schedules, Monitors, and Waiting-for-Reply list section.

import SwiftUI

struct SchedulesAndWaitsSection: View {
    @Bindable var store: AppStore
    let onSelect: (WorkDetailSelection) -> Void

    private var work: WorkStore { store.workStore }
    private var prefs: WorkHubPreferencesStore { work.preferences }

    private var visibleWaits: [WaitConditionDTO] {
        if work.showResolvedWaits, !work.allWaitsIncludingResolved.isEmpty {
            return work.allWaitsIncludingResolved
        }
        return store.waits
    }

    var body: some View {
        let grouped = WorkStore.groupSchedules(store.jobs)

        waitsSection

        if grouped.isEmpty {
            Section {
                Text("No scheduled check-ins or monitors yet. Tap + to create one.")
                    .font(.system(size: 13))
                    .foregroundStyle(RWColors.textSecondary)
                    .listRowBackground(RWColors.bgCard)
            }
        } else {
            if !grouped.oneOffs.isEmpty {
                jobsSection(title: "One-Off Check-ins", key: "work:checkins", jobs: grouped.oneOffs)
            }
            if !grouped.monitors.isEmpty {
                jobsSection(title: "Stateful Monitors", key: "work:monitors", jobs: grouped.monitors)
            }
            if !grouped.recurring.isEmpty {
                jobsSection(title: "Recurring & Watchers", key: "work:recurring", jobs: grouped.recurring)
            }
        }
    }

    private var waitsSection: some View {
        Section {
            DisclosureGroup(isExpanded: prefs.binding(for: "work:waits", defaultOpen: true)) {
                Toggle(isOn: $store.workStore.showResolvedWaits) {
                    Text("Show Resolved")
                        .font(.system(size: 12.5))
                        .foregroundStyle(RWColors.textSecondary)
                }
                .tint(RWColors.accentViolet)
                .onChange(of: work.showResolvedWaits) { _, enabled in
                    if enabled {
                        Task { await work.refreshResolvedWaitsIfNeeded() }
                    }
                }

                if visibleWaits.isEmpty {
                    Text("No active wait-for-reply workflows.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(RWColors.textTertiary)
                } else {
                    ForEach(visibleWaits) { wait in
                        waitRow(wait)
                    }
                }
            } label: {
                RWSectionLabel(text: "Waiting for Reply (\(visibleWaits.count))")
            }
            .listRowBackground(RWColors.bgCard)
        }
    }

    private func waitRow(_ wait: WaitConditionDTO) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                RWStatusDot(color: wait.isWaiting ? RWColors.stripeAction : RWColors.textTertiary)
                Text(wait.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(RWColors.textPrimary)
                    .lineLimit(1)
                Spacer()
                Text(wait.channel.capitalized)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(RWColors.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RWColors.bgSurface, in: Capsule())
            }
            if let sender = wait.expectedSender, !sender.isEmpty {
                Text("From: \(sender)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(RWColors.textSecondary)
            }
            if let summary = wait.matchedSummary, !summary.isEmpty {
                Text(summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(RWColors.dotGreen)
                    .lineLimit(2)
            }
            HStack {
                Text(wait.isWaiting ? "Expires \(WorkFormatting.shortDateTime(isoString: wait.expiresAt))" : wait.status.capitalized)
                    .font(.system(size: 10.5))
                    .foregroundStyle(RWColors.textTertiary)
                Spacer()
                if wait.isWaiting {
                    Button("Cancel") {
                        Task { await cancelWait(wait.id) }
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(RWColors.dotRed)
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 3)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                Task {
                    if await work.deleteWait(id: wait.id) {
                        await store.refreshAll()
                    }
                }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func jobsSection(title: String, key: String, jobs: [SchedulerJobDTO]) -> some View {
        Section {
            DisclosureGroup(isExpanded: prefs.binding(for: key, defaultOpen: true)) {
                ForEach(jobs) { job in
                    jobRow(job)
                }
            } label: {
                RWSectionLabel(text: "\(title) (\(jobs.count))")
            }
            .listRowBackground(RWColors.bgCard)
        }
    }

    private func jobRow(_ job: SchedulerJobDTO) -> some View {
        let space = job.spaceID.flatMap { id in store.spaces.first(where: { $0.id == id }) }
        return HStack(spacing: 8) {
            Button {
                onSelect(.schedule(job.id))
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        RWStatusDot(color: job.enabled ? RWColors.accentViolet : RWColors.textTertiary)
                        Text(job.name)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(job.enabled ? RWColors.textPrimary : RWColors.textSecondary)
                            .lineLimit(1)
                        if job.createdBy == "agent" {
                            badge("Agent", color: RWColors.accentViolet)
                        }
                        if job.isOneOff, job.hasFiredOneOff {
                            badge("Fired", color: RWColors.textTertiary)
                        }
                    }

                    subtitleView(for: job, space: space)

                    if job.isMonitor, let summary = job.monitorState?.lastSummary, !summary.isEmpty {
                        Text(summary)
                            .font(.system(size: 11))
                            .foregroundStyle(RWColors.textSecondary)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            Toggle("", isOn: Binding(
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
        .padding(.vertical, 2)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                Task {
                    if await work.deleteJob(id: job.id) {
                        await store.refreshAll()
                    }
                }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func subtitleView(for job: SchedulerJobDTO, space: SpaceSummaryDTO?) -> some View {
        HStack(spacing: 6) {
            if let runAt = job.runAt {
                Text(WorkFormatting.shortDateTime(runAt))
                    .font(.system(size: 11))
                    .foregroundStyle(RWColors.textSecondary)
            } else if job.hasCronTrigger {
                Text(job.schedule)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(RWColors.textSecondary)
            } else if let source = job.watcherSource {
                Text("Watcher: \(source)")
                    .font(.system(size: 11))
                    .foregroundStyle(RWColors.textSecondary)
            }
            if let space {
                HStack(spacing: 4) {
                    RWStatusDot(color: RWSpaceColors.color(for: space.colorToken), size: 5)
                    Text(space.name)
                        .font(.system(size: 10.5))
                        .foregroundStyle(RWColors.textTertiary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func cancelWait(_ id: String) async {
        do {
            try await store.apiClient.cancelWait(id: id)
            store.showToast("Wait cancelled")
            await store.refreshAll()
        } catch {
            work.workError = error.localizedDescription
        }
    }
}
