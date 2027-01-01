// Rune Weaver iOS — Slice 3 preview placeholder for the flat Work Hub.

import SwiftUI

struct WorkPlaceholderView: View {
    @Bindable var store: AppStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    summaryTile(title: "Spaces", count: store.spaces.count, color: RWColors.stripeBriefing)
                    summaryTile(title: "Schedules", count: store.jobs.count, color: RWColors.stripeActivity)
                    summaryTile(title: "Waiting", count: store.waits.count, color: RWColors.stripeAction)
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "briefcase")
                            .font(.system(size: 18))
                            .foregroundStyle(RWColors.accentViolet)
                        Text("Flat Work Hub · Slice 3")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(RWColors.textPrimary)
                    }
                    Text("Full Spaces, Goals, Schedules & Waiting, and Playbooks management lands in Slice 3.")
                        .font(.system(size: 13))
                        .foregroundStyle(RWColors.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .rwCard()

                if !store.spaces.isEmpty {
                    RWSectionLabel(text: "Synced Spaces")
                    VStack(spacing: 8) {
                        ForEach(store.spaces) { space in
                            HStack(spacing: 10) {
                                RWStatusDot(color: RWColors.accentViolet)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(space.name)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(RWColors.textPrimary)
                                    if !space.summary.isEmpty {
                                        Text(space.summary)
                                            .font(.system(size: 12))
                                            .foregroundStyle(RWColors.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Text("\(space.sessionCount)")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(RWColors.textTertiary)
                            }
                            .padding(12)
                            .rwCard()
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 16)
        }
        .background(RWColors.bgMain)
        .refreshable {
            await store.refreshAll()
        }
    }

    private func summaryTile(title: String, count: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(count)")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(RWColors.textPrimary)
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(RWColors.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .rwCard(accentStripe: color)
    }
}
