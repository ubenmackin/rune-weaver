// Rune Weaver iOS — Spaces list section for the flat Work Hub.

import SwiftUI

struct SpacesListSection: View {
    @Bindable var store: AppStore
    let onSelect: (WorkDetailSelection) -> Void

    private var work: WorkStore { store.workStore }

    private var visibleSpaces: [SpaceSummaryDTO] {
        if work.showArchivedSpaces, !work.allSpacesIncludingArchived.isEmpty {
            return work.allSpacesIncludingArchived
        }
        return store.spaces
    }

    var body: some View {
        Section {
            Toggle(isOn: $store.workStore.showArchivedSpaces) {
                Text("Show Archived")
                    .font(.system(size: 13))
                    .foregroundStyle(RWColors.textSecondary)
            }
            .tint(RWColors.accentViolet)
            .listRowBackground(RWColors.bgCard)
            .onChange(of: work.showArchivedSpaces) { _, enabled in
                if enabled {
                    Task { await work.refreshArchivedSpacesIfNeeded() }
                }
            }
        }

        if visibleSpaces.isEmpty {
            Section {
                Text("No Spaces yet. Tap + to group chats, notes, goals, and schedules.")
                    .font(.system(size: 13))
                    .foregroundStyle(RWColors.textSecondary)
                    .listRowBackground(RWColors.bgCard)
            }
        } else {
            Section {
                ForEach(visibleSpaces) { space in
                    spaceRow(space)
                }
            } header: {
                RWSectionLabel(text: "Spaces (\(visibleSpaces.count))")
            }
        }
    }

    private func spaceRow(_ space: SpaceSummaryDTO) -> some View {
        Button {
            onSelect(.space(space.id))
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    RWStatusDot(color: RWSpaceColors.color(for: space.colorToken), size: 7)
                    Text(space.name)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(space.isArchived ? RWColors.textSecondary : RWColors.textPrimary)
                        .lineLimit(1)
                    if space.isArchived {
                        Text("Archived")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(RWColors.textTertiary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(RWColors.bgSurface, in: Capsule())
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(RWColors.textTertiary)
                }
                if !space.summary.isEmpty {
                    Text(space.summary)
                        .font(.system(size: 12.5))
                        .foregroundStyle(RWColors.textSecondary)
                        .lineLimit(2)
                }
                HStack(spacing: 10) {
                    countBadge(icon: "bubble.left", count: space.sessionCount)
                    countBadge(icon: "target", count: space.goalCount)
                    countBadge(icon: "calendar.badge.clock", count: space.jobCount)
                    if space.monitorCount > 0 {
                        countBadge(icon: "eye", count: space.monitorCount)
                    }
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(RWColors.bgCard)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                Task {
                    if await work.deleteSpace(id: space.id) {
                        await store.refreshAll()
                    }
                }
            } label: {
                Label("Delete", systemImage: "trash")
            }
            Button {
                Task {
                    let next = space.isArchived ? "active" : "archived"
                    if await work.updateSpace(id: space.id, UpdateSpaceRequestDTO(status: next)) != nil {
                        await store.refreshAll()
                    }
                }
            } label: {
                Label(space.isArchived ? "Restore" : "Archive", systemImage: "archivebox")
            }
            .tint(RWColors.accentViolet)
        }
    }

    private func countBadge(icon: String, count: Int) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10))
            Text("\(count)")
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(RWColors.textTertiary)
    }
}
