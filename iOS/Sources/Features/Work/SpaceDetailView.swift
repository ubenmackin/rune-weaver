// Rune Weaver iOS — Space detail view (brief editor, Option A Notes & Links, linked resources).

import SwiftUI

struct SpaceDetailView: View {
    @Bindable var store: AppStore
    let spaceID: UUID
    var showsNavigationTitle: Bool = true
    let onOpenGoal: (UUID) -> Void
    let onOpenSchedule: (UUID) -> Void
    let onDeleted: () -> Void

    @State private var name = ""
    @State private var summary = ""
    @State private var brief = ""
    @State private var colorToken = "purple"
    @State private var newItemKind = "note"
    @State private var newItemTitle = ""
    @State private var newItemBody = ""
    @State private var confirmDelete = false

    private var work: WorkStore { store.workStore }
    private var detail: SpaceDetailDTO? {
        work.selectedSpaceDetail?.space.id == spaceID ? work.selectedSpaceDetail : nil
    }

    private let colorChoices = ["purple", "teal", "sky", "amber", "green"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !showsNavigationTitle {
                    Text(detail?.space.name ?? "Space")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(RWColors.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let detail {
                    actionBar(detail.space)
                    metadataCard
                    notesAndLinksCard(detail.items)
                    linkedChatsCard(detail.sessions)
                    linkedGoalsCard(detail.goals)
                    linkedJobsCard(detail.jobs)
                } else if work.isLoadingDetail {
                    ProgressView().tint(RWColors.accentViolet).frame(maxWidth: .infinity).padding(.top, 40)
                } else {
                    Text("Space unavailable offline.")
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
        .rwDetailNavigationTitle(detail?.space.name ?? "Space", enabled: showsNavigationTitle)
        .task(id: spaceID) {
            await work.loadSpaceDetail(id: spaceID)
            syncFields()
        }
        .confirmationDialog("Delete Space?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Space", role: .destructive) {
                Task {
                    if await work.deleteSpace(id: spaceID) {
                        await store.refreshAll()
                        onDeleted()
                    }
                }
            }
        } message: {
            Text("Linked chats, goals, and schedules will be kept and detached from this Space.")
        }
    }

    private func syncFields() {
        guard let space = detail?.space else { return }
        name = space.name
        summary = space.summary
        brief = space.brief
        colorToken = space.colorToken
    }

    private func actionBar(_ space: SpaceSummaryDTO) -> some View {
        HStack(spacing: 8) {
            Button {
                store.openNewChat(spaceID: space.id)
            } label: {
                Label("New Chat", systemImage: "plus")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RWColors.accentViolet, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                Task {
                    let next = space.isArchived ? "active" : "archived"
                    if await work.updateSpace(id: space.id, UpdateSpaceRequestDTO(status: next)) != nil {
                        await store.refreshAll()
                    }
                }
            } label: {
                Text(space.isArchived ? "Restore" : "Archive")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(RWColors.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)

            Spacer()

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
            .accessibilityLabel("Delete Space")
        }
    }

    private var metadataCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                RWSectionLabel(text: "Details & Context Brief")
                Spacer()
                Button {
                    Task {
                        let req = UpdateSpaceRequestDTO(name: name, summary: summary, brief: brief, colorToken: colorToken)
                        if await work.updateSpace(id: spaceID, req) != nil {
                            store.showToast("Space saved")
                            await store.refreshAll()
                        }
                    }
                } label: {
                    Text(work.isSaving ? "Saving…" : "Save")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(RWColors.accentViolet, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(work.isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            TextField("Name", text: $name)
                .font(.system(size: 14))
                .padding(10)
                .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9))
            TextField("One-line summary", text: $summary)
                .font(.system(size: 13))
                .padding(10)
                .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9))
            TextEditor(text: $brief)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 84)
                .padding(6)
                .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9))
            HStack(spacing: 12) {
                ForEach(colorChoices, id: \.self) { token in
                    Button { colorToken = token } label: {
                        Circle()
                            .fill(RWSpaceColors.color(for: token))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(.white, lineWidth: colorToken == token ? 2 : 0))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .rwCard(accentStripe: RWSpaceColors.color(for: colorToken))
    }

    private func notesAndLinksCard(_ items: [SpaceItemDTO]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            RWSectionLabel(text: "Notes & Links (\(items.count))")
            Picker("Type", selection: $newItemKind) {
                Text("Note").tag("note")
                Text("Link").tag("link")
            }
            .pickerStyle(.segmented)

            TextField(newItemKind == "link" ? "Link label" : "Note title", text: $newItemTitle)
                .font(.system(size: 13))
                .padding(9)
                .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9))
            HStack(spacing: 8) {
                TextField(newItemKind == "link" ? "https://…" : "Details (optional)", text: $newItemBody)
                    .font(.system(size: 13))
                    .autocapitalization(.none)
                    .padding(9)
                    .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9))
                Button("Add") {
                    Task {
                        if await work.addSpaceItem(spaceID: spaceID, kind: newItemKind, title: newItemTitle, body: newItemBody) {
                            newItemTitle = ""
                            newItemBody = ""
                        }
                    }
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RWColors.accentViolet, in: RoundedRectangle(cornerRadius: 9))
                .disabled(newItemTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            ForEach(items) { item in
                spaceItemRow(item)
            }
        }
        .padding(14)
        .rwCard()
    }

    private func spaceItemRow(_ item: SpaceItemDTO) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: item.isLink ? "link" : (item.isChecklist ? "checklist" : "note.text"))
                .font(.system(size: 12))
                .foregroundStyle(RWColors.textTertiary)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                if item.isLink, let url = validWebURL(item.body) {
                    Link(item.title, destination: url)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(RWColors.accentViolet)
                } else {
                    Text(item.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(RWColors.textPrimary)
                }
                if !item.body.isEmpty {
                    Text(item.body)
                        .font(.system(size: 11.5))
                        .foregroundStyle(RWColors.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            Button {
                Task { _ = await work.deleteSpaceItem(spaceID: spaceID, itemID: item.id) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(RWColors.textTertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(9)
        .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9))
    }

    private func linkedChatsCard(_ sessions: [SessionSummaryDTO]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RWSectionLabel(text: "Linked Chats (\(sessions.count))")
            if sessions.isEmpty {
                Text("No chats linked to this Space yet.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(RWColors.textSecondary)
            } else {
                ForEach(sessions) { session in
                    Button {
                        store.openSessionInChat(id: session.id)
                    } label: {
                        HStack {
                            Image(systemName: "bubble.left")
                                .font(.system(size: 11.5))
                                .foregroundStyle(RWColors.textTertiary)
                            Text(session.title)
                                .font(.system(size: 13))
                                .foregroundStyle(RWColors.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10))
                                .foregroundStyle(RWColors.textTertiary)
                        }
                        .padding(10)
                        .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .rwCard()
    }

    private func linkedGoalsCard(_ goals: [GoalDTO]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RWSectionLabel(text: "Goals (\(goals.count))")
            if goals.isEmpty {
                Text("No goals linked to this Space.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(RWColors.textSecondary)
            } else {
                ForEach(goals) { goal in
                    Button { onOpenGoal(goal.id) } label: {
                        HStack {
                            RWStatusDot(color: WorkFormatting.goalStatusColor(goal.status))
                            Text(goal.title)
                                .font(.system(size: 13))
                                .foregroundStyle(RWColors.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Text("\(goal.progress.done)/\(goal.progress.total)")
                                .font(.system(size: 11))
                                .foregroundStyle(RWColors.textTertiary)
                        }
                        .padding(10)
                        .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .rwCard()
    }

    private func linkedJobsCard(_ jobs: [SpaceLinkedJobDTO]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RWSectionLabel(text: "Schedules & Monitors (\(jobs.count))")
            if jobs.isEmpty {
                Text("No scheduled jobs or monitors in this Space.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(RWColors.textSecondary)
            } else {
                ForEach(jobs) { job in
                    Button { onOpenSchedule(job.id) } label: {
                        HStack {
                            Image(systemName: job.isMonitor ? "eye" : "calendar.badge.clock")
                                .font(.system(size: 11.5))
                                .foregroundStyle(job.enabled ? RWColors.accentViolet : RWColors.textTertiary)
                            Text(job.name)
                                .font(.system(size: 13))
                                .foregroundStyle(RWColors.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10))
                                .foregroundStyle(RWColors.textTertiary)
                        }
                        .padding(10)
                        .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .rwCard()
    }
}

/// Stateless URL guard for Notes & Links rows: only absolute http(s) links qualify.
extension SpaceDetailView {
    private func validWebURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http"
        else { return nil }
        return url
    }
}
