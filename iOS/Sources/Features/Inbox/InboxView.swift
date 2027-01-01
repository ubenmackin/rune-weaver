// Rune Weaver iOS — Shared Approval card and full Inbox queue view.

import SwiftUI

struct ApprovalCardView: View {
    let approval: PermissionRequestDTO
    var compact: Bool = false
    let onApproveOnce: () -> Void
    let onApproveAlways: () -> Void
    let onDeny: () -> Void
    let onAnswer: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    RWStatusDot(color: RWColors.dotAmber)
                    Text(approval.toolName)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(RWColors.textSecondary)
                    if let host = approval.egressHost ?? approval.displayTarget {
                        Text("· \(host)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(RWColors.textTertiary)
                            .lineLimit(1)
                    }
                }
                Text(approval.isQuestion ? approval.questionPrompt : approval.summaryTitle)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(RWColors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !compact, !approval.isQuestion, !approval.description.isEmpty, approval.description != approval.summaryTitle {
                Text(approval.description)
                    .font(.system(size: 12))
                    .foregroundStyle(RWColors.textSecondary)
                    .lineLimit(4)
            }

            if approval.isQuestion, !approval.questionOptions.isEmpty {
                VStack(spacing: 6) {
                    ForEach(approval.questionOptions, id: \.self) { option in
                        Button {
                            onAnswer(option)
                        } label: {
                            Text(option)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(RWColors.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(RWColors.hairline))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Button(action: onApproveOnce) {
                        Text("Approve Once")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(RWColors.approveText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(RWColors.approveGreen, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if !compact {
                        Button(action: onApproveAlways) {
                            Text("Always")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(RWColors.textPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(RWColors.hairline))
                        }
                        .buttonStyle(.plain)
                    }

                    Button(action: onDeny) {
                        Text("Deny")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(RWColors.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(RWColors.hairline))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .rwCard(accentStripe: RWColors.stripeAction)
    }
}

struct InboxView: View {
    @Bindable var store: AppStore
    @State private var showHistory = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    RWStatusDot(color: store.approvals.isEmpty ? RWColors.dotGreen : RWColors.dotAmber)
                    Text("\(store.approvals.count) pending")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(RWColors.textSecondary)
                    Spacer()
                }

                if store.approvals.isEmpty {
                    HStack(spacing: 8) {
                        RWStatusDot(color: RWColors.dotGreen)
                        Text("No pending approvals or questions.")
                            .font(.system(size: 13))
                            .foregroundStyle(RWColors.textSecondary)
                        Spacer()
                    }
                    .padding(14)
                    .rwCard()
                } else {
                    ForEach(store.approvals) { approval in
                        ApprovalCardView(
                            approval: approval,
                            onApproveOnce: { Task { await store.decideApproval(id: approval.id, approved: true, duration: "thisTime", surface: "inbox") } },
                            onApproveAlways: { Task { await store.decideApproval(id: approval.id, approved: true, duration: "forever", surface: "inbox") } },
                            onDeny: { Task { await store.decideApproval(id: approval.id, approved: false, duration: "thisTime", surface: "inbox") } },
                            onAnswer: { ans in Task { await store.respondToQuestion(id: approval.id, answer: ans) } }
                        )
                    }
                }

                if !store.stagedFiles.isEmpty {
                    RWSectionLabel(text: "Staged File Edits")
                        .padding(.top, 4)
                    VStack(spacing: 0) {
                        ForEach(store.stagedFiles) { file in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(file.path)
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(RWColors.textPrimary)
                                        .lineLimit(1)
                                    if let summary = file.summary {
                                        Text(summary)
                                            .font(.system(size: 11))
                                            .foregroundStyle(RWColors.textTertiary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                            }
                            .padding(12)
                        }
                    }
                    .rwCard()
                }

                if !store.approvalHistory.isEmpty {
                    DisclosureGroup("Resolved History (\(store.approvalHistory.count))", isExpanded: $showHistory) {
                        VStack(spacing: 0) {
                            ForEach(store.approvalHistory.prefix(15)) { entry in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.toolName)
                                            .font(.system(size: 12, design: .monospaced))
                                            .foregroundStyle(RWColors.textPrimary)
                                        if let target = entry.displayTarget {
                                            Text(target)
                                                .font(.system(size: 11))
                                                .foregroundStyle(RWColors.textTertiary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    Text(entry.allowed ? "Approved" : "Denied")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(entry.allowed ? RWColors.textSecondary : RWColors.dotRed)
                                }
                                .padding(.vertical, 8)
                                .padding(.horizontal, 12)
                            }
                        }
                        .rwCard()
                        .padding(.top, 6)
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(RWColors.textSecondary)
                }
            }
            .padding(16)
            .padding(.bottom, 16)
        }
        .background(RWColors.bgMain)
        .refreshable {
            await store.refreshAll()
        }
    }
}
