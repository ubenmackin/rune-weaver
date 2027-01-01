// Rune Weaver iOS — Home Control Center (Needs Action → Latest Briefing → Activity).

import SwiftUI

struct HomeView: View {
    @Bindable var store: AppStore
    let layout: DeviceLayoutClass

    private var isCompact: Bool { layout == .duoOuterPortrait }
    private var isTwoColumn: Bool { layout == .regularPortrait || layout == .regularLandscape }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerRow
                quickAskBar

                if isTwoColumn {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 16) {
                            needsActionSection
                            latestBriefingSection
                        }
                        .frame(maxWidth: .infinity)
                        activitySection
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    needsActionSection
                    latestBriefingSection
                    activitySection
                }
            }
            .padding(isCompact ? 12 : 16)
            .padding(.bottom, 16)
        }
        .background(RWColors.bgMain)
        .refreshable {
            await store.refreshAll()
        }
    }

    private var headerRow: some View {
        HStack(spacing: 12) {
            Button {
                store.showSystemSheet = true
            } label: {
                WispAvatarView(color: store.personaColor, mood: store.wispMood, size: isCompact ? 32 : 38)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open System and Pairing")

            VStack(alignment: .leading, spacing: 2) {
                Text(isCompact ? "Weaver" : greetingText)
                    .font(.system(size: isCompact ? 15 : 17, weight: .semibold))
                    .foregroundStyle(RWColors.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    RWStatusDot(color: store.isReachable ? (store.health?.isOperational == true ? RWColors.dotGreen : RWColors.dotAmber) : RWColors.dotAmber)
                    Text(store.statusLineText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(RWColors.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var quickAskBar: some View {
        HStack(spacing: 8) {
            Button {
                store.selectedTab = .chat
            } label: {
                HStack {
                    Text("Ask Weaver anything…")
                        .font(.system(size: 13))
                        .foregroundStyle(RWColors.textTertiary)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                store.showVoicePlaceholder = true
            } label: {
                Image(systemName: "mic.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(RWColors.accentViolet, in: Circle())
            }
            .accessibilityLabel("Voice Mode")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(RWColors.bgCard, in: Capsule())
        .overlay(Capsule().strokeBorder(RWColors.hairline, lineWidth: 1))
    }

    /// 1. Needs Action (muted amber leading stripe)
    private var needsActionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                RWSectionLabel(text: store.approvals.isEmpty ? "Needs Action" : "Needs Action · \(store.approvals.count)")
                Spacer()
                Button("Inbox ›") {
                    store.selectedTab = .inbox
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(RWColors.textSecondary)
                .buttonStyle(.plain)
            }

            if store.approvals.isEmpty {
                HStack(spacing: 8) {
                    RWStatusDot(color: RWColors.dotGreen)
                    Text("All caught up")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(RWColors.textPrimary)
                    Spacer()
                    if let next = store.jobs.first(where: { $0.enabled && $0.firedAt == nil }) {
                        Text(next.name)
                            .font(.system(size: 11))
                            .foregroundStyle(RWColors.textTertiary)
                            .lineLimit(1)
                    }
                }
                .padding(14)
                .rwCard(accentStripe: RWColors.stripeAction)
            } else {
                let items = isCompact ? Array(store.approvals.prefix(1)) : Array(store.approvals.prefix(2))
                ForEach(items) { approval in
                    ApprovalCardView(
                        approval: approval,
                        compact: isCompact,
                        onApproveOnce: { Task { await store.decideApproval(id: approval.id, approved: true, duration: "thisTime", surface: "dashboard") } },
                        onApproveAlways: { Task { await store.decideApproval(id: approval.id, approved: true, duration: "forever", surface: "dashboard") } },
                        onDeny: { Task { await store.decideApproval(id: approval.id, approved: false, duration: "thisTime", surface: "dashboard") } },
                        onAnswer: { ans in Task { await store.respondToQuestion(id: approval.id, answer: ans) } }
                    )
                }
            }
        }
    }

    /// 2. Latest Briefing (muted violet leading stripe)
    private var latestBriefingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                RWSectionLabel(text: "Latest Briefing")
                Spacer()
                if let top = store.briefings.first {
                    Button("Dismiss") {
                        Task { await store.dismissBriefing(id: top.id) }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(RWColors.textTertiary)
                    .buttonStyle(.plain)
                }
            }

            if let top = store.briefings.first {
                VStack(alignment: .leading, spacing: 4) {
                    Text(top.sourceName ?? "Briefing")
                        .font(.system(size: 11))
                        .foregroundStyle(RWColors.textTertiary)
                    Text(top.title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(RWColors.textPrimary)
                        .lineLimit(2)
                    if !isCompact, !top.summary.isEmpty {
                        Text(top.summary)
                            .font(.system(size: 12))
                            .foregroundStyle(RWColors.textSecondary)
                            .lineLimit(2)
                            .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .rwCard(accentStripe: RWColors.stripeBriefing)
            } else {
                Text("No unread briefings right now.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(RWColors.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .rwCard(accentStripe: RWColors.stripeBriefing)
            }
        }
    }

    /// 3. Activity (muted steel-teal leading stripe)
    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            RWSectionLabel(text: "Activity")
            VStack(spacing: 0) {
                let active = store.activeRuns
                let upcomingJobs = store.jobs.filter { $0.enabled && $0.firedAt == nil }.prefix(2)
                let activeWaits = store.waits.filter { $0.status == "waiting" }.prefix(2)

                if active.isEmpty, upcomingJobs.isEmpty, activeWaits.isEmpty {
                    HStack(spacing: 8) {
                        RWStatusDot(color: RWColors.dotGreen)
                        Text("All quiet · No active tasks or waits")
                            .font(.system(size: 12.5))
                            .foregroundStyle(RWColors.textSecondary)
                        Spacer()
                    }
                    .padding(14)
                } else {
                    ForEach(active.prefix(2)) { run in
                        activityRow(dot: RWColors.accentViolet, title: run.message, subtitle: "Running · \(run.kind)", trailing: "Live")
                        rowDivider
                    }
                    ForEach(Array(upcomingJobs)) { job in
                        activityRow(
                            dot: RWColors.textTertiary,
                            title: job.name,
                            subtitle: job.runAt != nil ? "One-Off Check-in" : (job.isMonitor == true ? "Monitor" : job.schedule),
                            trailing: job.createdBy == "agent" ? "Agent" : nil
                        )
                        rowDivider
                    }
                    ForEach(Array(activeWaits)) { wait in
                        activityRow(
                            dot: RWColors.dotAmber,
                            title: "Waiting: \(wait.title)",
                            subtitle: wait.expectedSender ?? wait.channel,
                            trailing: "Reply"
                        )
                    }
                }
            }
            .rwCard(accentStripe: RWColors.stripeActivity)
        }
    }

    private func activityRow(dot: Color, title: String, subtitle: String, trailing: String?) -> some View {
        HStack(spacing: 10) {
            RWStatusDot(color: dot)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RWColors.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(RWColors.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 10.5))
                    .foregroundStyle(RWColors.textTertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(RWColors.hairline)
            .frame(height: 1)
            .padding(.leading, 30)
    }

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour < 12 { return "Good morning" }
        if hour < 17 { return "Good afternoon" }
        return "Good evening"
    }
}
