// Rune Weaver iOS — Slice 2 preview placeholders for Chat & Voice Mode.

import SwiftUI

struct ChatPlaceholderView: View {
    @Bindable var store: AppStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "bubble.left.and.text.bubble.right")
                            .font(.system(size: 20))
                            .foregroundStyle(RWColors.accentViolet)
                        Text("Streaming Chat · Slice 2")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(RWColors.textPrimary)
                    }

                    Text("Native token-streaming chat, Spaces Shelf, camera/photo attachments, and push-to-talk Voice Mode arrive in Slice 2.")
                        .font(.system(size: 13))
                        .foregroundStyle(RWColors.textSecondary)

                    HStack(spacing: 12) {
                        metricChip(label: "Spaces", value: "\(store.spaces.count)")
                        metricChip(label: "Active Runs", value: "\(store.activeRuns.count)")
                    }
                    .padding(.top, 4)

                    Button {
                        store.showVoicePlaceholder = true
                    } label: {
                        Label("Preview Voice Mode", systemImage: "mic.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(RWColors.accentViolet, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .rwCard(accentStripe: RWColors.stripeBriefing)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 16)
        }
        .background(RWColors.bgMain)
    }

    private func metricChip(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(RWColors.textPrimary)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(RWColors.textTertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct VoicePlaceholderSheet: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer()
                WispAvatarView(color: store.personaColor, mood: store.wispMood, size: 96)
                Text("Voice Mode")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(RWColors.textPrimary)
                Text("Push-to-talk local voice dictation and live spoken replies arrive in Slice 2.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(RWColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RWColors.bgMain.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
                .axisBehavior(.verticalPreferred)
            }
        }
        .preferredColorScheme(.dark)
    }
}
