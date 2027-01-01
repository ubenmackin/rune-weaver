// Rune Weaver Widget Extension — Upcoming check-ins, active waits & briefing widget.

import SwiftUI
import WidgetKit

struct WeaverNextUpWidget: Widget {
    let kind = "WeaverNextUpWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WeaverStatusProvider()) { entry in
            WeaverNextUpWidgetView(snapshot: entry.snapshot)
                .containerBackground(Color(red: 0x0C / 255, green: 0x0C / 255, blue: 0x0F / 255), for: .widget)
        }
        .configurationDisplayName("Weaver Next Up")
        .description("Upcoming check-ins, stateful monitors, and waiting-for-reply workflows.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

private struct WeaverNextUpWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot

    private var jobLimit: Int { family == .systemLarge ? 4 : 2 }
    private var waitLimit: Int { family == .systemLarge ? 3 : 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("NEXT UP")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer()
                Text(snapshot.isReachable ? "Operational" : "Offline")
                    .font(.system(size: 10))
                    .foregroundStyle(snapshot.isReachable ? Color.green : Color.orange)
            }

            if snapshot.upcomingJobs.isEmpty, snapshot.activeWaits.isEmpty {
                Text("Nothing scheduled or waiting right now.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.white.opacity(0.65))
                Spacer()
            } else {
                ForEach(snapshot.upcomingJobs.prefix(jobLimit)) { job in
                    HStack(spacing: 8) {
                        Image(systemName: job.isMonitor ? "eye" : "calendar.badge.clock")
                            .font(.system(size: 11))
                            .foregroundStyle(Color(red: 0x7C / 255, green: 0x6E / 255, blue: 0xE6 / 255))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(job.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(job.subtitle)
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.white.opacity(0.55))
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                }

                if !snapshot.activeWaits.isEmpty {
                    Divider().overlay(Color.white.opacity(0.08))
                    ForEach(snapshot.activeWaits.prefix(waitLimit)) { wait in
                        HStack(spacing: 8) {
                            Image(systemName: "clock.badge.questionmark")
                                .font(.system(size: 11))
                                .foregroundStyle(Color(red: 0xD9 / 255, green: 0x9B / 255, blue: 0x3E / 255))
                            Text(wait.title)
                                .font(.system(size: 12))
                                .foregroundStyle(Color.white.opacity(0.9))
                                .lineLimit(1)
                            Spacer()
                            Text(wait.channel)
                                .font(.system(size: 10))
                                .foregroundStyle(Color.white.opacity(0.5))
                        }
                    }
                }

                if family == .systemLarge, let briefing = snapshot.latestBriefingTitle {
                    Spacer(minLength: 4)
                    Divider().overlay(Color.white.opacity(0.08))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("LATEST BRIEFING")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.5))
                        Text(briefing)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        if let summary = snapshot.latestBriefingSummary, !summary.isEmpty {
                            Text(summary)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.white.opacity(0.6))
                                .lineLimit(2)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(URL(string: "runeweaver://tab/work")!)
    }
}
