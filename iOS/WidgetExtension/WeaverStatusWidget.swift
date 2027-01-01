// Rune Weaver Widget Extension — Status & Briefing widget (Home + Lock Screen).

import SwiftUI
import WidgetKit

struct WeaverStatusEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct WeaverStatusProvider: TimelineProvider {
    func placeholder(in _: Context) -> WeaverStatusEntry {
        WeaverStatusEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in _: Context, completion: @escaping (WeaverStatusEntry) -> Void) {
        completion(WeaverStatusEntry(date: Date(), snapshot: WidgetSnapshotStore.load()))
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<WeaverStatusEntry>) -> Void) {
        let entry = WeaverStatusEntry(date: Date(), snapshot: WidgetSnapshotStore.load())
        let refresh = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(refresh)))
    }
}

struct WeaverStatusWidget: Widget {
    let kind = "WeaverStatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WeaverStatusProvider()) { entry in
            WeaverStatusWidgetView(snapshot: entry.snapshot)
                .containerBackground(Color(red: 0x0C / 255, green: 0x0C / 255, blue: 0x0F / 255), for: .widget)
        }
        .configurationDisplayName("Weaver Status")
        .description("Live Mac status, pending approvals, and latest briefing.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

private struct WeaverStatusWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot

    private var deepLinkURL: URL {
        let target = snapshot.pendingApprovalCount > 0 ? "runeweaver://tab/inbox" : "runeweaver://tab/home"
        return URL(string: target)!
    }

    var body: some View {
        switch family {
        case .accessoryCircular:
            accessoryCircular
                .widgetURL(deepLinkURL)
        case .accessoryRectangular:
            accessoryRectangular
                .widgetURL(deepLinkURL)
        case .systemMedium:
            mediumView
                .widgetURL(deepLinkURL)
        default:
            smallView
                .widgetURL(deepLinkURL)
        }
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                wispImage(size: 32)
                Spacer()
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 8, height: 8)
            }
            Spacer()
            Text(snapshot.pendingApprovalCount > 0 ? "\(snapshot.pendingApprovalCount) Pending" : snapshot.statusText)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(snapshot.activeRunCount > 0 ? "\(snapshot.activeRunCount) running" : (snapshot.latestBriefingTitle ?? "All quiet"))
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.65))
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                wispImage(size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Rune Weaver")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.white)
                    HStack(spacing: 5) {
                        Circle().fill(statusDotColor).frame(width: 6, height: 6)
                        Text(snapshot.statusText)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.white.opacity(0.7))
                            .lineLimit(1)
                    }
                }
                Spacer()
                if snapshot.pendingApprovalCount > 0 {
                    Text("\(snapshot.pendingApprovalCount)")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.85), in: Capsule())
                }
            }

            if let topApproval = snapshot.topApprovalTitle, snapshot.pendingApprovalCount > 0 {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(red: 0xD9 / 255, green: 0x9B / 255, blue: 0x3E / 255))
                        .frame(width: 3, height: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("NEEDS APPROVAL")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.55))
                        Text(topApproval)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                }
            } else if let briefing = snapshot.latestBriefingTitle {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(red: 0x7C / 255, green: 0x6E / 255, blue: 0xE6 / 255))
                        .frame(width: 3, height: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("LATEST BRIEFING")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.55))
                        Text(briefing)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                }
            } else {
                Text("All caught up · No pending actions.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.6))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var accessoryCircular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 1) {
                Image(systemName: snapshot.pendingApprovalCount > 0 ? "exclamationmark.circle.fill" : "sparkles")
                    .font(.system(size: 16))
                if snapshot.pendingApprovalCount > 0 {
                    Text("\(snapshot.pendingApprovalCount)")
                        .font(.system(size: 11, weight: .bold))
                }
            }
        }
    }

    private var accessoryRectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(snapshot.pendingApprovalCount > 0 ? "Weaver · \(snapshot.pendingApprovalCount) Pending" : "Rune Weaver")
                .font(.system(size: 12, weight: .semibold))
            Text(snapshot.topApprovalTitle ?? snapshot.latestBriefingTitle ?? snapshot.statusText)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    private var statusDotColor: Color {
        if snapshot.pendingApprovalCount > 0 { return .orange }
        return snapshot.isReachable ? .green : .gray
    }

    private func wispImage(size: CGFloat) -> some View {
        let validColors = ["violet", "cyan", "emerald", "rose"]
        let safeColor = validColors.contains(snapshot.personaColor.lowercased()) ? snapshot.personaColor.lowercased() : "violet"
        let validMoods = ["idle", "working", "attention", "sleeping"]
        let safeMood = validMoods.contains(snapshot.wispMood.lowercased()) ? snapshot.wispMood.lowercased() : "idle"
        return Image("wisp-\(safeColor)-\(safeMood)")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

extension WidgetSnapshot {
    static let placeholder = WidgetSnapshot(
        statusText: "Operational",
        isReachable: true,
        wispMood: "idle",
        personaColor: "violet",
        pendingApprovalCount: 1,
        topApprovalTitle: "Send reply to bob@build.test",
        activeRunCount: 0,
        latestBriefingTitle: "3 emails need review",
        latestBriefingSummary: "Flight confirmed for June 9.",
        upcomingJobs: [
            WidgetUpcomingItem(id: "j1", title: "Lightning Lane Check-in", subtitle: "Jun 2 · 7:00 AM", isMonitor: false)
        ],
        activeWaits: [
            WidgetWaitItem(id: "w1", title: "Hotel confirmation", channel: "Email")
        ],
        updatedAt: Date()
    )
}
