// Rune Weaver iOS — Detail sheets for Latest Briefing and Recent Reports on Home.

import SwiftUI

struct BriefingDetailSheet: View {
    let briefing: BriefingItemDTO
    let onMarkRead: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var metadataLine: String {
        var parts: [String] = [briefing.sourceName ?? "Briefing"]
        if let createdAt = briefing.createdAt, !createdAt.isEmpty {
            parts.append(HomeFormatting.relativeTime(from: createdAt) ?? createdAt)
        }
        return parts.joined(separator: " · ")
    }

    private var displayBody: String {
        if let body = briefing.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
            return body
        }
        if !briefing.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return briefing.summary
        }
        return "No additional briefing content."
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(metadataLine)
                        .font(.system(size: 11.5))
                        .foregroundStyle(RWColors.textTertiary)

                    Text(briefing.title)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(RWColors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(displayBody)
                        .font(.system(size: 13.5))
                        .foregroundStyle(RWColors.textSecondary)
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)

                    HStack(spacing: 10) {
                        Button {
                            onMarkRead()
                            dismiss()
                        } label: {
                            Text("Mark Read")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(RWColors.accentViolet, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            dismiss()
                        } label: {
                            Text("Close")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(RWColors.textPrimary)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 11)
                                .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(RWColors.hairline, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 8)
                }
                .padding(18)
            }
            .background(RWColors.bgMain.ignoresSafeArea())
            .navigationTitle("Briefing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
    }
}

struct ReportDetailSheet: View {
    let run: RunLogDTO
    let onOpenChat: ((UUID) -> Void)?
    @Environment(\.dismiss) private var dismiss

    private var metadataLine: String {
        var parts: [String] = [HomeFormatting.runKindLabel(run.kind)]
        if let ago = HomeFormatting.relativeTime(from: run.timestamp) {
            parts.append(ago)
        }
        if let duration = HomeFormatting.durationLabel(milliseconds: run.durationMs) {
            parts.append(duration)
        }
        if let tokens = run.totalTokens, tokens > 0 {
            let formatted = tokens >= 1000 ? "\(tokens / 1000)k tok" : "\(tokens) tok"
            parts.append(formatted)
        }
        return parts.joined(separator: " · ")
    }

    private var displayBody: String {
        if let response = run.response?.trimmingCharacters(in: .whitespacesAndNewlines), !response.isEmpty {
            return response
        }
        return "No response body recorded."
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 6) {
                        RWStatusDot(color: HomeFormatting.statusDotColor(for: run.status))
                        Text(metadataLine)
                            .font(.system(size: 11.5))
                            .foregroundStyle(RWColors.textTertiary)
                    }

                    Text(run.message)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(RWColors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(displayBody)
                        .font(.system(size: 13.5))
                        .foregroundStyle(RWColors.textSecondary)
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)

                    HStack(spacing: 10) {
                        if let sessionID = run.sessionID, let onOpenChat {
                            Button {
                                dismiss()
                                onOpenChat(sessionID)
                            } label: {
                                Text("Open in Chat")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(RWColors.accentViolet, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            dismiss()
                        } label: {
                            Text("Close")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(RWColors.textPrimary)
                                .frame(maxWidth: run.sessionID == nil ? .infinity : nil)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 11)
                                .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(RWColors.hairline, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 8)
                }
                .padding(18)
            }
            .background(RWColors.bgMain.ignoresSafeArea())
            .navigationTitle("Report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
    }
}
