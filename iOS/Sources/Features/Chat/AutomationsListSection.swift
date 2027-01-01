// Rune Weaver iOS — Automations list disclosures (Scheduled, Heartbeats, Goals, Webhooks).

import SwiftUI

struct AutomationsListSection: View {
    static let heartbeatDisplayCap = 10

    @Bindable var store: AppStore
    let onSelectSession: (UUID) -> Void
    @State private var showAllHeartbeats = false

    private var chat: ChatStore { store.chatStore }
    private var prefs: ChatSidebarPreferencesStore { chat.sidebarPreferences }

    var body: some View {
        let groups = chat.automationGroups()
        if groups.isEmpty {
            Section {
                HStack(spacing: 10) {
                    RWStatusDot(color: RWColors.dotGreen)
                    Text("No automation runs")
                        .font(.system(size: 13))
                        .foregroundStyle(RWColors.textSecondary)
                }
                .listRowBackground(RWColors.bgCard)
            }
        } else {
            if !groups.scheduled.isEmpty {
                automationGroupSection(
                    title: "Scheduled",
                    icon: "clock",
                    iconColor: RWColors.stripeActivity,
                    disclosureKey: "section:auto_scheduled",
                    sessions: groups.scheduled
                )
            }
            if !groups.heartbeats.isEmpty {
                heartbeatsSection(groups.heartbeats)
            }
            if !groups.goals.isEmpty {
                automationGroupSection(
                    title: "Goals",
                    icon: "target",
                    iconColor: RWColors.accentViolet,
                    disclosureKey: "section:auto_goals",
                    sessions: groups.goals
                )
            }
            if !groups.webhooks.isEmpty {
                automationGroupSection(
                    title: "Webhooks",
                    icon: "bolt.horizontal",
                    iconColor: RWColors.approveGreen,
                    disclosureKey: "section:auto_webhooks",
                    sessions: groups.webhooks
                )
            }
        }
    }

    private func automationGroupSection(
        title: String,
        icon: String,
        iconColor: Color,
        disclosureKey: String,
        sessions: [SessionSummaryDTO]
    ) -> some View {
        Section {
            DisclosureGroup(isExpanded: prefs.binding(for: disclosureKey)) {
                ForEach(sessions) { session in
                    automationRow(session, icon: icon, iconColor: iconColor)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(iconColor)
                    RWSectionLabel(text: "\(title) (\(sessions.count))")
                }
            }
            .listRowBackground(RWColors.bgCard)
        }
    }

    private func heartbeatsSection(_ heartbeats: [SessionSummaryDTO]) -> some View {
        let visible = showAllHeartbeats ? heartbeats : Array(heartbeats.prefix(Self.heartbeatDisplayCap))
        let hiddenCount = heartbeats.count - visible.count
        return Section {
            DisclosureGroup(isExpanded: prefs.binding(for: "section:auto_heartbeats", defaultOpen: false)) {
                ForEach(visible) { session in
                    automationRow(session, icon: "waveform.path.ecg", iconColor: RWColors.dotAmber)
                }
                if hiddenCount > 0 {
                    Button("Show all (\(heartbeats.count))") {
                        showAllHeartbeats = true
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(RWColors.accentViolet)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(RWColors.dotAmber)
                    RWSectionLabel(text: "Heartbeats (\(heartbeats.count))")
                    Spacer()
                    Button(chat.isArchivingHeartbeats ? "Clearing…" : "Clear") {
                        let ids = heartbeats.map(\.id)
                        Task { await chat.archiveSessions(ids: ids) }
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(RWColors.textSecondary)
                    .disabled(chat.isArchivingHeartbeats)
                    .buttonStyle(.plain)
                }
            }
            .listRowBackground(RWColors.bgCard)
        }
    }

    private func automationRow(_ session: SessionSummaryDTO, icon: String, iconColor: Color) -> some View {
        let isSelected = chat.activeSessionID == session.id
        return Button {
            onSelectSession(session.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                    .foregroundStyle(iconColor)
                Text(session.title)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(RWColors.textPrimary)
                    .lineLimit(1)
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
}
