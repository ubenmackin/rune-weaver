// Rune Weaver iOS — Push-to-talk Voice Mode sheet (On-Device Dictation default + Mac Kokoro TTS default).

import SwiftUI

struct VoiceModeSheet: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private var chat: ChatStore { store.chatStore }

    private var orbMood: WispMood {
        if !store.approvals.isEmpty { return .attention }
        switch chat.voicePhase {
        case .starting, .listening, .transcribing, .thinking, .speaking:
            return .working
        case .idle, .error:
            return .idle
        }
    }

    private var phaseLabel: String {
        switch chat.voicePhase {
        case .idle: "Tap to speak"
        case .starting: "Starting microphone…"
        case .listening: chat.activeDictationUsesMac ? "Listening (Mac Whisper)…" : "Listening (On-Device)…"
        case .transcribing: "Transcribing on Mac…"
        case .thinking: "Thinking…"
        case .speaking: chat.voicePreferences.ttsPreference == .macKokoro ? "Speaking (Mac Kokoro)…" : "Speaking (On-Device)…"
        case let .error(message): message
        }
    }

    private var pendingVoiceApprovals: [PermissionRequestDTO] {
        guard let sid = chat.activeSessionID else { return [] }
        return store.approvals.filter { $0.sessionID == sid }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer(minLength: 12)

                ZStack {
                    Circle()
                        .fill(RWColors.accentViolet.opacity(0.18 + Double(chat.voiceAudioLevel) * 0.35))
                        .frame(
                            width: 124 + chat.voiceAudioLevel * 44,
                            height: 124 + chat.voiceAudioLevel * 44
                        )
                        .animation(.easeOut(duration: 0.12), value: chat.voiceAudioLevel)
                    WispAvatarView(color: store.personaColor, mood: orbMood, size: 96)
                }

                Text(phaseLabel)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isErrorPhase ? RWColors.dotRed : RWColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                if !chat.voiceTranscript.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        RWSectionLabel(text: "You")
                        Text(chat.voiceTranscript)
                            .font(.system(size: 14))
                            .foregroundStyle(RWColors.textPrimary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .rwCard()
                    .padding(.horizontal, 20)
                }

                if !chat.voiceReplyCaption.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            RWSectionLabel(text: "Weaver")
                            Text(chat.voiceReplyCaption)
                                .font(.system(size: 14))
                                .foregroundStyle(RWColors.textPrimary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                    }
                    .frame(maxHeight: 160)
                    .rwCard(accentStripe: RWColors.stripeBriefing)
                    .padding(.horizontal, 20)
                }

                ForEach(pendingVoiceApprovals.prefix(1)) { approval in
                    ApprovalCardView(
                        approval: approval,
                        compact: true,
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
                    .padding(.horizontal, 20)
                }

                Spacer(minLength: 12)

                HStack(spacing: 16) {
                    if chat.voicePhase == .speaking || chat.voicePhase == .thinking {
                        Button {
                            Task { await chat.interruptVoice() }
                        } label: {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 56, height: 56)
                                .background(RWColors.dotRed, in: Circle())
                        }
                        .accessibilityLabel("Stop speaking")
                    }

                    Button {
                        Task { await chat.toggleVoiceListening() }
                    } label: {
                        Group {
                            if chat.voicePhase == .starting {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: chat.voicePhase == .listening ? "arrow.up" : "mic.fill")
                                    .font(.system(size: 24, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(width: 72, height: 72)
                        .background(
                            chat.voicePhase == .listening ? RWColors.approveGreen : RWColors.accentViolet,
                            in: Circle()
                        )
                    }
                    .disabled(chat.voicePhase == .starting)
                    .accessibilityLabel(
                        chat.voicePhase == .starting
                            ? "Starting microphone"
                            : (chat.voicePhase == .listening ? "Stop and send" : "Start speaking")
                    )
                }
                .padding(.bottom, 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RWColors.bgMain.ignoresSafeArea())
            .navigationTitle("Voice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) {
                        chat.stopVoiceImmediately()
                        dismiss()
                    }
                }
                .axisBehavior(.verticalPreferred)

                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Section("Dictation (This Device)") {
                            Picker("Dictation", selection: $store.chatStore.voicePreferences.sttPreference) {
                                ForEach(VoiceSTTPreference.allCases) { option in
                                    Text(option.label).tag(option)
                                }
                            }
                        }
                        Section("Spoken Replies") {
                            Picker("Spoken Replies", selection: $store.chatStore.voicePreferences.ttsPreference) {
                                ForEach(VoiceTTSPreference.allCases) { option in
                                    Text(option.label).tag(option)
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Voice Preferences")
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            await chat.refreshVoiceStatus()
        }
        .onDisappear {
            chat.stopVoiceImmediately()
        }
    }

    private var isErrorPhase: Bool {
        if case .error = chat.voicePhase { return true }
        return false
    }
}
