// Rune Weaver iOS — Restrained monochrome Home control center sections.

import SwiftUI

struct HomeNeedsActionSection: View {
    @Bindable var store: AppStore
    let isCompact: Bool

    var body: some View {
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
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(RWColors.textPrimary)
                    Spacer()
                    Text("0 pending")
                        .font(.system(size: 11))
                        .foregroundStyle(RWColors.textTertiary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .rwCard()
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

            if !store.stagedFiles.isEmpty {
                Button {
                    store.selectedTab = .inbox
                } label: {
                    HStack(spacing: 8) {
                        Text("\(store.stagedFiles.count) staged file \(store.stagedFiles.count == 1 ? "edit" : "edits") waiting for review")
                            .font(.system(size: 11.5))
                            .foregroundStyle(RWColors.textSecondary)
                            .lineLimit(1)
                        Spacer()
                        Text("Review ›")
                            .font(.system(size: 11.5))
                            .foregroundStyle(RWColors.textTertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .rwCard()
            }
        }
    }
}

struct HomeLatestBriefingSection: View {
    @Bindable var store: AppStore
    let isCompact: Bool
    let onSelectBriefing: (BriefingItemDTO) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                RWSectionLabel(text: "Latest Briefing")
                Spacer()
                if let top = store.briefings.first {
                    Button("Mark Read") {
                        Task { await store.dismissBriefing(id: top.id) }
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(RWColors.textSecondary)
                    .buttonStyle(.plain)
                }
            }

            if let top = store.briefings.first {
                Button {
                    onSelectBriefing(top)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(briefingMeta(top))
                            .font(.system(size: 11))
                            .foregroundStyle(RWColors.textTertiary)
                            .lineLimit(1)
                        Text(top.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(RWColors.textPrimary)
                            .lineLimit(2)
                        if !isCompact, !top.summary.isEmpty {
                            Text(top.summary)
                                .font(.system(size: 12))
                                .foregroundStyle(RWColors.textSecondary)
                                .lineLimit(2)
                                .padding(.top, 1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .rwCard(accentStripe: RWColors.stripeBriefing)
            } else {
                HStack(spacing: 8) {
                    Text("No unread briefings")
                        .font(.system(size: 12.5))
                        .foregroundStyle(RWColors.textTertiary)
                    Spacer()
                    Text("All read")
                        .font(.system(size: 11))
                        .foregroundStyle(RWColors.textTertiary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .rwCard()
            }
        }
    }

    private func briefingMeta(_ briefing: BriefingItemDTO) -> String {
        var parts: [String] = [briefing.sourceName ?? "Briefing"]
        if let createdAt = briefing.createdAt, !createdAt.isEmpty {
            parts.append(HomeFormatting.relativeTime(from: createdAt) ?? createdAt)
        }
        return parts.joined(separator: " · ")
    }
}

struct HomeActivitySection: View {
    @Bindable var store: AppStore
    let isCompact: Bool

    private enum ActivityItem: Identifiable {
        case run(RunLogDTO)
        case wait(WaitConditionDTO)
        case job(SchedulerJobDTO)

        var id: String {
            switch self {
            case let .run(run): "run-\(run.id.uuidString)"
            case let .wait(wait): "wait-\(wait.id)"
            case let .job(job): "job-\(job.id.uuidString)"
            }
        }
    }

    var body: some View {
        let items = buildItems()
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                RWSectionLabel(text: "Activity")
                Spacer()
                Button("Schedules ›") {
                    store.openWork(segment: .schedules)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(RWColors.textSecondary)
                .buttonStyle(.plain)
            }

            if items.isEmpty {
                HStack(spacing: 8) {
                    Text("No active tasks or schedules")
                        .font(.system(size: 12.5))
                        .foregroundStyle(RWColors.textTertiary)
                    Spacer()
                    Button("Add ›") {
                        store.openWork(segment: .schedules, createSheet: .schedule)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(RWColors.textSecondary)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .rwCard()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            homeRowDivider
                        }
                        rowView(for: item)
                    }
                }
                .rwCard(accentStripe: RWColors.stripeActivity)
            }
        }
    }

    private func buildItems() -> [ActivityItem] {
        var list: [ActivityItem] = []
        list.append(contentsOf: store.activeRuns.prefix(2).map(ActivityItem.run))
        list.append(contentsOf: store.waits.filter(\.isWaiting).prefix(2).map(ActivityItem.wait))
        let jobs = HomeFormatting.upcomingJobs(from: store.jobs, limit: isCompact ? 2 : 3)
        list.append(contentsOf: jobs.map(ActivityItem.job))
        return list
    }

    @ViewBuilder
    private func rowView(for item: ActivityItem) -> some View {
        switch item {
        case let .run(run):
            runRow(for: run)
        case let .wait(wait):
            waitRow(for: wait)
        case let .job(job):
            jobRow(for: job)
        }
    }

    private func runRow(for run: RunLogDTO) -> some View {
        Button {
            if let sessionID = run.sessionID {
                store.openSessionInChat(id: sessionID)
            }
        } label: {
            HStack(spacing: 10) {
                RWPulsingDot(color: RWColors.accentViolet)
                VStack(alignment: .leading, spacing: 2) {
                    Text(run.message)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(RWColors.textPrimary)
                        .lineLimit(1)
                    Text("Running · \(HomeFormatting.runKindLabel(run.kind))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(RWColors.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text("Live")
                    .font(.system(size: 11))
                    .foregroundStyle(RWColors.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func waitRow(for wait: WaitConditionDTO) -> some View {
        Button {
            store.openWork(segment: .schedules)
        } label: {
            HStack(spacing: 10) {
                RWStatusDot(color: RWColors.dotAmber)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Waiting: \(wait.title)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(RWColors.textPrimary)
                        .lineLimit(1)
                    Text(wait.expectedSender ?? wait.channel.capitalized)
                        .font(.system(size: 11.5))
                        .foregroundStyle(RWColors.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text("Reply")
                    .font(.system(size: 11))
                    .foregroundStyle(RWColors.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func jobRow(for job: SchedulerJobDTO) -> some View {
        let isRunning = store.workStore.runningJobID == job.id
        HStack(spacing: 10) {
            Button {
                store.openWork(segment: .schedules, selection: .schedule(job.id))
            } label: {
                HStack(spacing: 10) {
                    RWStatusDot(color: RWColors.textTertiary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(job.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(RWColors.textPrimary)
                            .lineLimit(1)
                        Text(HomeFormatting.scheduleSubtitle(for: job))
                            .font(.system(size: 11.5))
                            .foregroundStyle(RWColors.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                Task {
                    if await store.workStore.runJobNow(id: job.id) {
                        store.showToast("Run started")
                        await store.refreshAll()
                    } else if let error = store.workStore.workError {
                        store.showToast(error)
                    }
                }
            } label: {
                Group {
                    if isRunning {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(RWColors.textSecondary)
                    } else {
                        Text("Run")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(RWColors.textSecondary)
                    }
                }
                .frame(minWidth: 36)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(RWColors.hairline, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(isRunning)
            .accessibilityLabel("Run \(job.name)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct HomeRecentReportsSection: View {
    @Bindable var store: AppStore
    let maxRows: Int
    let onSelectReport: (RunLogDTO) -> Void

    var body: some View {
        let reports = HomeFormatting.notableRecentReports(from: store.runs, limit: maxRows)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                RWSectionLabel(text: "Recent Reports")
                Spacer()
                if !reports.isEmpty {
                    Button("All ›") {
                        store.selectedTab = .chat
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(RWColors.textSecondary)
                    .buttonStyle(.plain)
                }
            }

            if reports.isEmpty {
                Text("No recent reports yet")
                    .font(.system(size: 12.5))
                    .foregroundStyle(RWColors.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .rwCard()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(reports.enumerated()), id: \.element.id) { index, run in
                        if index > 0 {
                            homeRowDivider
                        }
                        Button {
                            onSelectReport(run)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                RWStatusDot(color: HomeFormatting.statusDotColor(for: run.status))
                                    .padding(.top, 5)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 8) {
                                        Text(run.message)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(RWColors.textPrimary)
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        Text(reportMeta(run))
                                            .font(.system(size: 11))
                                            .foregroundStyle(RWColors.textTertiary)
                                            .lineLimit(1)
                                    }
                                    Text(HomeFormatting.reportSummary(for: run))
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(RWColors.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .rwCard()
            }
        }
    }

    private func reportMeta(_ run: RunLogDTO) -> String {
        let kind = HomeFormatting.runKindLabel(run.kind)
        if let ago = HomeFormatting.relativeTime(from: run.timestamp) {
            return "\(kind) · \(ago)"
        }
        return kind
    }
}

struct HomeSpacesGoalsSection: View {
    @Bindable var store: AppStore
    @State private var selectedSegment: Segment = .spaces

    private enum Segment: Hashable {
        case spaces
        case goals
    }

    var body: some View {
        let activeSpaces = store.spaces.filter { !$0.isArchived }
        let groupedGoals = WorkStore.groupGoals(store.workStore.goals)
        let activeGoals = groupedGoals.needsInput + groupedGoals.active

        VStack(alignment: .leading, spacing: 8) {
            if activeSpaces.isEmpty, activeGoals.isEmpty {
                HStack {
                    RWSectionLabel(text: "Spaces & Goals")
                    Spacer()
                    Button("Work ›") {
                        store.openWork(segment: .spaces)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(RWColors.textSecondary)
                    .buttonStyle(.plain)
                }

                HStack {
                    Text("No active spaces or goals")
                        .font(.system(size: 12.5))
                        .foregroundStyle(RWColors.textTertiary)
                    Spacer()
                    Button("Create ›") {
                        store.openWork(segment: .spaces, createSheet: .space)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(RWColors.textSecondary)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .rwCard()
            } else {
                HStack(spacing: 8) {
                    segmentSwitcher(spacesCount: activeSpaces.count, goalsCount: activeGoals.count)
                    Spacer()
                    Button("Work ›") {
                        store.openWork(segment: selectedSegment == .spaces ? .spaces : .goals)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(RWColors.textSecondary)
                    .buttonStyle(.plain)
                }

                VStack(spacing: 0) {
                    if selectedSegment == .spaces {
                        spacesContent(activeSpaces)
                    } else {
                        goalsContent(activeGoals)
                    }
                }
                .rwCard()
            }
        }
    }

    private func segmentSwitcher(spacesCount: Int, goalsCount: Int) -> some View {
        HStack(spacing: 2) {
            segmentButton("Spaces (\(spacesCount))", segment: .spaces)
            segmentButton("Goals (\(goalsCount))", segment: .goals)
        }
        .padding(2)
        .background(RWColors.bgCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(RWColors.hairline, lineWidth: 1)
        )
    }

    private func segmentButton(_ title: String, segment: Segment) -> some View {
        let isSelected = selectedSegment == segment
        return Button {
            selectedSegment = segment
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isSelected ? RWColors.textPrimary : RWColors.textSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    isSelected ? RWColors.bgSurfaceHi : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func spacesContent(_ spaces: [SpaceSummaryDTO]) -> some View {
        if spaces.isEmpty {
            HStack {
                Text("No active spaces")
                    .font(.system(size: 12.5))
                    .foregroundStyle(RWColors.textTertiary)
                Spacer()
                Button("Create ›") {
                    store.openWork(segment: .spaces, createSheet: .space)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(RWColors.textSecondary)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        } else {
            ForEach(Array(spaces.prefix(2).enumerated()), id: \.element.id) { index, space in
                if index > 0 {
                    homeRowDivider
                }
                Button {
                    store.openWork(segment: .spaces, selection: .space(space.id))
                } label: {
                    HStack(spacing: 10) {
                        RWStatusDot(color: RWSpaceColors.color(for: space.colorToken))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(space.name)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(RWColors.textPrimary)
                                .lineLimit(1)
                            Text("\(space.sessionCount) chats · \(space.goalCount) goals · \(space.jobCount) sched")
                                .font(.system(size: 11.5))
                                .foregroundStyle(RWColors.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Text("Open ›")
                            .font(.system(size: 11))
                            .foregroundStyle(RWColors.textTertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func goalsContent(_ goals: [GoalDTO]) -> some View {
        if goals.isEmpty {
            HStack {
                Text("No active goals")
                    .font(.system(size: 12.5))
                    .foregroundStyle(RWColors.textTertiary)
                Spacer()
                Button("Create ›") {
                    store.openWork(segment: .goals, createSheet: .goal)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(RWColors.textSecondary)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        } else {
            ForEach(Array(goals.prefix(2).enumerated()), id: \.element.id) { index, goal in
                if index > 0 {
                    homeRowDivider
                }
                Button {
                    store.openWork(segment: .goals, selection: .goal(goal.id))
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(goal.title)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(RWColors.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if goal.progress.total > 0 {
                                Text("\(goal.progress.done) / \(goal.progress.total)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(RWColors.textSecondary)
                            } else {
                                Text(WorkFormatting.goalStatusLabel(goal.status))
                                    .font(.system(size: 11))
                                    .foregroundStyle(RWColors.textSecondary)
                            }
                        }

                        if goal.progress.total > 0 {
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(RWColors.bgSurface)
                                    Capsule()
                                        .fill(RWColors.accentViolet)
                                        .frame(width: max(0, proxy.size.width * goal.progress.fraction))
                                }
                            }
                            .frame(height: 4)
                        } else {
                            Text(WorkFormatting.cadenceLabel(minutes: goal.stepIntervalMinutes))
                                .font(.system(size: 11.5))
                                .foregroundStyle(RWColors.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct HomeSystemSection: View {
    @Bindable var store: AppStore

    private var statusColor: Color {
        if !store.isPaired || !store.isReachable { return RWColors.dotAmber }
        return store.health?.isOperational == true ? RWColors.dotGreen : RWColors.dotAmber
    }

    private var statusLabel: String {
        if !store.isPaired { return "Not paired" }
        if !store.isReachable { return "Offline" }
        return store.health?.isOperational == true ? "Operational" : "Degraded"
    }

    private var heartbeatText: String {
        guard let heartbeat = store.health?.heartbeat else { return "—" }
        guard heartbeat.enabled else { return "Off" }
        if heartbeat.inQuietHours == true { return "Quiet hours" }
        if let mins = heartbeat.intervalMinutes { return "Active · \(mins)m" }
        return "Active"
    }

    private var resilienceText: String {
        switch store.health?.resilience?.mode {
        case "crash_guarded": "Crash-Guarded"
        case "login_item": "Login Item"
        case "manual": "Manual"
        default: "—"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                RWSectionLabel(text: "System")
                Spacer()
                HStack(spacing: 6) {
                    RWStatusDot(color: statusColor)
                    Text(statusLabel)
                        .font(.system(size: 11.5))
                        .foregroundStyle(RWColors.textSecondary)
                }
            }

            Button {
                store.showSystemSheet = true
            } label: {
                VStack(spacing: 0) {
                    systemRow(label: "Model", value: store.health?.model ?? "Auto")
                    fullRowDivider
                    systemRow(label: "Heartbeat", value: heartbeatText)
                    fullRowDivider
                    systemRow(label: "Always-On", value: resilienceText)
                    fullRowDivider
                    systemRow(label: "Staged Edits", value: store.stagedFiles.isEmpty ? "0" : "\(store.stagedFiles.count) pending")
                }
                .padding(.horizontal, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .rwCard()
        }
    }

    private func systemRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(RWColors.textSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(RWColors.textPrimary)
                .lineLimit(1)
        }
        .padding(.vertical, 8)
    }

    private var fullRowDivider: some View {
        Rectangle()
            .fill(RWColors.hairline)
            .frame(height: 1)
    }
}

private struct RWPulsingDot: View {
    let color: Color
    @State private var isDimmed = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 6, height: 6)
            .opacity(isDimmed ? 0.4 : 1.0)
            .scaleEffect(isDimmed ? 0.85 : 1.0)
            .onAppear {
                withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                    isDimmed = true
                }
            }
    }
}

private var homeRowDivider: some View {
    Rectangle()
        .fill(RWColors.hairline)
        .frame(height: 1)
        .padding(.leading, 30)
}
