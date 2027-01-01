// Rune Weaver iOS — Web-parity Chats vs. Automations list with persisted disclosures.

import SwiftUI

struct SessionListView: View {
    @Bindable var store: AppStore
    let onSelectSession: (UUID) -> Void
    let onNewChat: (UUID?) -> Void

    private var chat: ChatStore { store.chatStore }
    private var prefs: ChatSidebarPreferencesStore { chat.sidebarPreferences }
    private var activeSpaces: [SpaceSummaryDTO] {
        store.spaces.filter { $0.status.lowercased() == "active" }
    }

    var body: some View {
        List {
            if let error = chat.sessionsError {
                Section {
                    HStack(spacing: 8) {
                        RWStatusDot(color: RWColors.dotRed)
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(RWColors.dotRed)
                    }
                    .listRowBackground(RWColors.bgCard)
                }
            }

            Section {
                Picker("View", selection: $store.chatStore.sidebarPreferences.selectedFilter) {
                    ForEach(ChatListFilter.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
            }

            if prefs.selectedFilter == .chats {
                chatsContent
            } else {
                AutomationsListSection(store: store, onSelectSession: onSelectSession)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(RWColors.bgMain)
        .refreshable {
            await chat.loadSessions()
        }
    }

    @ViewBuilder
    private var chatsContent: some View {
        let activeSpaceIDs = Set(activeSpaces.map(\.id))
        if !activeSpaces.isEmpty {
            spacesShelfSection
        }

        let buckets = chat.recentBuckets(excludingSpaceIDs: activeSpaceIDs)
        if buckets.isEmpty, activeSpaces.isEmpty {
            Section {
                HStack(spacing: 10) {
                    RWStatusDot(color: store.isReachable ? RWColors.dotGreen : RWColors.dotAmber)
                    Text(store.isPaired ? "No chats yet. Start a conversation!" : "Pair your Mac to start chatting.")
                        .font(.system(size: 13))
                        .foregroundStyle(RWColors.textSecondary)
                }
                .listRowBackground(RWColors.bgCard)
            }
        } else {
            ForEach(buckets) { bucket in
                Section {
                    DisclosureGroup(isExpanded: prefs.binding(for: bucket.disclosureKey)) {
                        ForEach(bucket.sessions) { session in
                            sessionRow(session)
                        }
                    } label: {
                        RWSectionLabel(text: "\(bucket.title) (\(bucket.sessions.count))")
                    }
                    .listRowBackground(RWColors.bgCard)
                }
            }
        }
    }

    private var spacesShelfSection: some View {
        Section {
            DisclosureGroup(isExpanded: prefs.binding(for: "section:spaces")) {
                ForEach(activeSpaces) { space in
                    spaceRow(space)
                }
            } label: {
                HStack {
                    RWSectionLabel(text: "Spaces (\(activeSpaces.count))")
                    Spacer()
                }
            }
            .listRowBackground(RWColors.bgCard)
        }
    }

    private func spaceRow(_ space: SpaceSummaryDTO) -> some View {
        let spaceKey = "space:\(space.id.uuidString)"
        let isExpanded = prefs.isExpanded(spaceKey, defaultOpen: false)
        let linked = chat.sessions(inSpace: space.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    prefs.toggle(spaceKey, defaultOpen: false)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(RWColors.textTertiary)
                        RWStatusDot(color: spaceColor(for: space.colorToken), size: 7)
                        Text(space.name)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(RWColors.textPrimary)
                            .lineLimit(1)
                        Spacer()
                        Text("\(linked.count)")
                            .font(.system(size: 11))
                            .foregroundStyle(RWColors.textTertiary)
                    }
                }
                .buttonStyle(.plain)

                Button {
                    onNewChat(space.id)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(RWColors.accentViolet)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New chat in \(space.name)")
            }

            if isExpanded {
                ForEach(linked) { session in
                    Button {
                        onSelectSession(session.id)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "bubble.left")
                                .font(.system(size: 10.5))
                                .foregroundStyle(RWColors.textTertiary)
                            Text(session.title)
                                .font(.system(size: 12.5))
                                .foregroundStyle(RWColors.textSecondary)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.leading, 22)
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func sessionRow(_ session: SessionSummaryDTO) -> some View {
        let isSelected = chat.activeSessionID == session.id
        let space = session.spaceId.flatMap { id in store.spaces.first(where: { $0.id == id }) }
        return Button {
            onSelectSession(session.id)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.title)
                        .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(RWColors.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if let space {
                            HStack(spacing: 4) {
                                RWStatusDot(color: spaceColor(for: space.colorToken), size: 5)
                                Text(space.name)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(RWColors.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        Text("\(session.messageCount) msgs")
                            .font(.system(size: 10.5))
                            .foregroundStyle(RWColors.textTertiary)
                    }
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(isSelected ? RWColors.accentViolet.opacity(0.16) : RWColors.bgCard)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                Task { await chat.deleteSession(id: session.id) }
            } label: {
                Label("Delete", systemImage: "trash")
            }
            Button {
                Task { await chat.archiveSession(id: session.id) }
            } label: {
                Label("Archive", systemImage: "archivebox")
            }
            .tint(RWColors.accentViolet)
        }
    }

    private func spaceColor(for token: String) -> Color {
        switch token.lowercased() {
        case "teal", "emerald": RWColors.approveGreen
        case "sky": RWColors.stripeActivity
        case "amber": RWColors.dotAmber
        case "green": RWColors.dotGreen
        default: RWColors.accentViolet
        }
    }
}
