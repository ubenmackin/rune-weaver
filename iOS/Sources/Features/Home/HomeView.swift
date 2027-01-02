// Rune Weaver iOS — Home Control Center (restrained monochrome across all 4 form factors).

import SwiftUI

struct HomeView: View {
    @Bindable var store: AppStore
    let layout: DeviceLayoutClass

    @State private var selectedBriefing: BriefingItemDTO?
    @State private var selectedReport: RunLogDTO?
    @State private var containerWidth: CGFloat = 0

    private var isCompact: Bool { layout == .duoOuterPortrait }
    private var isTwoColumn: Bool { layout == .regularPortrait || layout == .regularLandscape }

    private var rightColumnWidth: CGFloat {
        guard containerWidth > 0 else { return 300 }
        return min(max(260, (containerWidth - 50) * 0.43), 380)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerRow
                quickAskBar

                if isTwoColumn {
                    HStack(alignment: .top, spacing: 18) {
                        VStack(alignment: .leading, spacing: 16) {
                            HomeNeedsActionSection(store: store, isCompact: false)
                            HomeLatestBriefingSection(store: store, isCompact: false) { briefing in
                                selectedBriefing = briefing
                            }
                            HomeRecentReportsSection(store: store, maxRows: 3) { report in
                                selectedReport = report
                            }
                        }
                        .frame(maxWidth: .infinity)

                        VStack(alignment: .leading, spacing: 16) {
                            HomeActivitySection(store: store, isCompact: false)
                            HomeSpacesGoalsSection(store: store)
                        }
                        .frame(width: rightColumnWidth)
                    }
                } else {
                    HomeNeedsActionSection(store: store, isCompact: isCompact)
                    HomeLatestBriefingSection(store: store, isCompact: isCompact) { briefing in
                        selectedBriefing = briefing
                    }
                    HomeActivitySection(store: store, isCompact: isCompact)
                    HomeRecentReportsSection(store: store, maxRows: 2) { report in
                        selectedReport = report
                    }
                    HomeSpacesGoalsSection(store: store)
                }
            }
            .padding(isCompact ? 12 : 16)
            .padding(.bottom, 16)
        }
        .background(RWColors.bgMain)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            containerWidth = newWidth
        }
        .onAppear {
            Task { await store.refreshIfStale() }
        }
        .refreshable {
            await store.refreshAll()
        }
        .sheet(item: $selectedBriefing) { briefing in
            BriefingDetailSheet(briefing: briefing) {
                Task { await store.dismissBriefing(id: briefing.id) }
            }
        }
        .sheet(item: $selectedReport) { report in
            ReportDetailSheet(run: report) { sessionID in
                store.openSessionInChat(id: sessionID)
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 12) {
            Button {
                store.showSystemSheet = true
            } label: {
                WispAvatarView(color: store.personaColor, mood: store.wispMood, size: isCompact ? 34 : 38)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open System and Pairing")

            VStack(alignment: .leading, spacing: 2) {
                Text(greetingText)
                    .font(.system(size: isCompact ? 15.5 : 17, weight: .semibold))
                    .foregroundStyle(RWColors.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    RWStatusDot(color: store.isReachable ? (store.health?.isOperational == true ? RWColors.dotGreen : RWColors.dotAmber) : RWColors.dotAmber)
                    Text(store.statusLineText)
                        .font(.system(size: 12))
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
                store.openNewChat()
            } label: {
                HStack {
                    Text("Ask Weaver anything…")
                        .font(.system(size: isCompact ? 12.5 : 13))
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
                    .frame(width: isCompact ? 30 : 32, height: isCompact ? 30 : 32)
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

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour < 12 { return "Good morning" }
        if hour < 17 { return "Good afternoon" }
        return "Good evening"
    }
}
