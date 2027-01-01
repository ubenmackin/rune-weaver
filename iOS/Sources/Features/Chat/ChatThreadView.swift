// Rune Weaver iOS — Active conversation thread with streaming Markdown, inline approvals, and Space chip.

import SwiftUI
import Textual

struct ChatThreadView: View {
    @Bindable var store: AppStore
    @State private var draftText = ""

    private var chat: ChatStore { store.chatStore }

    private var activeSpace: SpaceSummaryDTO? {
        guard let spaceID = chat.draftSpaceID else { return nil }
        return store.spaces.first(where: { $0.id == spaceID })
    }

    private var sessionApprovals: [PermissionRequestDTO] {
        guard let sid = chat.activeSessionID else { return [] }
        return store.approvals.filter { $0.sessionID == sid }
    }

    private var visibleMessages: [MessageDTO] {
        chat.messages.filter { $0.role == "user" || $0.role == "assistant" }
    }

    private var threadTitle: String {
        guard let sid = chat.activeSessionID,
              let summary = chat.sessions.first(where: { $0.id == sid })
        else { return "New Chat" }
        return summary.title
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    spaceChipBar

                    if visibleMessages.isEmpty, !chat.isStreaming {
                        emptyPrompt
                    }

                    ForEach(visibleMessages) { message in
                        MessageBubbleView(
                            message: message,
                            toolActions: chat.toolActionsByMessage[message.id] ?? [],
                            apiClient: store.apiClient
                        )
                        .id(message.id)
                    }

                    if chat.isStreaming {
                        streamingBubble
                            .id("streaming-anchor")
                    }

                    if !chat.liveWarnings.isEmpty {
                        warningsBanner
                    }

                    ForEach(sessionApprovals) { approval in
                        ApprovalCardView(
                            approval: approval,
                            onApproveOnce: {
                                Task {
                                    await store.decideApproval(
                                        id: approval.id,
                                        approved: true,
                                        duration: "thisTime",
                                        surface: "chat"
                                    )
                                }
                            },
                            onApproveAlways: {
                                Task {
                                    await store.decideApproval(
                                        id: approval.id,
                                        approved: true,
                                        duration: "forever",
                                        surface: "chat"
                                    )
                                }
                            },
                            onDeny: {
                                Task {
                                    await store.decideApproval(
                                        id: approval.id,
                                        approved: false,
                                        duration: "thisTime",
                                        surface: "chat"
                                    )
                                }
                            },
                            onAnswer: { ans in
                                Task { await store.respondToQuestion(id: approval.id, answer: ans) }
                            }
                        )
                    }

                    if let error = chat.threadError {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(RWColors.dotRed)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .rwCard()
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .background(RWColors.bgMain)
            .onChange(of: chat.messages.count) { _, _ in
                if let lastID = chat.messages.last?.id {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
            .onChange(of: chat.streamingText) { _, _ in
                if chat.isStreaming {
                    proxy.scrollTo("streaming-anchor", anchor: .bottom)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ChatComposerView(store: store, draftText: $draftText)
        }
        .navigationTitle(threadTitle)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var spaceChipBar: some View {
        HStack {
            Menu {
                Button {
                    Task { await chat.assignSpace(spaceID: nil, clear: true) }
                } label: {
                    Label("No Space", systemImage: activeSpace == nil ? "checkmark" : "circle")
                }
                ForEach(store.spaces.filter { $0.status.lowercased() == "active" }) { space in
                    Button {
                        Task { await chat.assignSpace(spaceID: space.id, clear: false) }
                    } label: {
                        Label(space.name, systemImage: activeSpace?.id == space.id ? "checkmark" : "folder")
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    RWStatusDot(color: activeSpace == nil ? RWColors.textTertiary : RWColors.accentViolet)
                    Text(activeSpace?.name ?? "No Space")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(RWColors.textSecondary)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(RWColors.textTertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RWColors.bgCard, in: Capsule())
                .overlay(Capsule().strokeBorder(RWColors.hairline, lineWidth: 1))
            }
            Spacer()
        }
    }

    private var emptyPrompt: some View {
        VStack(spacing: 10) {
            WispAvatarView(color: store.personaColor, mood: store.wispMood, size: 52)
            Text("Ask Weaver anything")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(RWColors.textPrimary)
            Text("Streaming directly from your Mac over WireGuard VPN.")
                .font(.system(size: 12.5))
                .foregroundStyle(RWColors.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }

    private var streamingBubble: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !chat.liveToolActions.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.65)
                    Text(chat.liveToolActions.last?.toolName ?? "Working…")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(RWColors.textSecondary)
                }
            }
            if !chat.streamingReasoning.isEmpty, chat.streamingText.isEmpty {
                Text(chat.streamingReasoning)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(RWColors.textTertiary)
                    .lineLimit(4)
            }
            if chat.streamingText.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.75)
                    Text("Thinking…")
                        .font(.system(size: 13))
                        .foregroundStyle(RWColors.textSecondary)
                }
            } else {
                StructuredText(markdown: MarkdownSanitizer.normalize(chat.streamingText))
                    .font(.system(size: 14.5))
                    .foregroundStyle(RWColors.textPrimary)
                    .tint(RWColors.accentViolet)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .rwCard(accentStripe: RWColors.stripeBriefing)
    }

    private var warningsBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(chat.liveWarnings, id: \.self) { warning in
                HStack(spacing: 6) {
                    RWStatusDot(color: RWColors.dotAmber)
                    Text(warning)
                        .font(.system(size: 11.5))
                        .foregroundStyle(RWColors.textSecondary)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .rwCard()
    }
}
