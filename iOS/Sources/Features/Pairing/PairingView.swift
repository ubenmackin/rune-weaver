// Rune Weaver iOS — System status & direct WireGuard VPN / QR pairing sheet.

import SwiftUI

struct PairingView: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var serverURLText = ""
    @State private var tokenText = ""
    @State private var isTesting = false
    @State private var localError: String?
    @State private var showQRScanner = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    statusCard
                    if store.isPaired, let health = store.health {
                        systemDetailsCard(health: health)
                    }
                    if store.isPaired {
                        PushSettingsCard(store: store, localError: $localError)
                    }
                    voicePreferencesCard
                    pairingCard
                    if store.isPaired {
                        unpairButton
                    }
                }
                .padding(16)
            }
            .background(RWColors.bgMain.ignoresSafeArea())
            .navigationTitle("System & Pairing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
                .axisBehavior(.verticalPreferred)
            }
            .onAppear {
                if serverURLText.isEmpty, let existing = store.credentials {
                    serverURLText = existing.serverURL.absoluteString
                }
            }
            .sheet(isPresented: $showQRScanner) {
                QRScannerView { scanned in
                    showQRScanner = false
                    handleScannedQR(scanned)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var statusCard: some View {
        HStack(spacing: 12) {
            WispAvatarView(color: store.personaColor, mood: store.wispMood, size: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text("Rune Weaver")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(RWColors.textPrimary)
                HStack(spacing: 6) {
                    RWStatusDot(color: statusDotColor, size: 7)
                    Text(store.statusLineText)
                        .font(.system(size: 12.5))
                        .foregroundStyle(RWColors.textSecondary)
                }
                if let host = store.credentials?.serverURL.host {
                    Text(host)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(RWColors.textTertiary)
                }
            }
            Spacer()
        }
        .padding(14)
        .rwCard(accentStripe: store.isReachable ? RWColors.approveGreen : RWColors.stripeAction)
    }

    private var statusDotColor: Color {
        if !store.isPaired { return RWColors.textTertiary }
        if !store.isReachable { return RWColors.dotAmber }
        return store.health?.isOperational == true ? RWColors.dotGreen : RWColors.dotAmber
    }

    private func systemDetailsCard(health: HealthDTO) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            RWSectionLabel(text: "Engine & Resilience")

            detailRow(label: "Model", value: health.model ?? "Auto")
            detailRow(label: "Provider", value: health.provider ?? "Local")
            if let version = health.version {
                detailRow(label: "Version", value: version)
            }
            if let resilience = health.resilience {
                detailRow(label: "Always-On", value: formattedResilienceMode(resilience.mode))
                detailRow(label: "Uptime", value: formattedUptime(resilience.uptimeSeconds))
                if resilience.serverRestarts > 0 {
                    detailRow(label: "Auto-Recoveries", value: "\(resilience.serverRestarts)")
                }
            }
            if let heartbeat = health.heartbeat {
                let state = heartbeat.enabled
                    ? (heartbeat.inQuietHours == true ? "Quiet hours" : "Active")
                    : "Off"
                detailRow(label: "Heartbeat", value: state)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .rwCard()
    }

    private var voicePreferencesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            RWSectionLabel(text: "Voice (This Device)")

            VStack(alignment: .leading, spacing: 6) {
                Text("Dictation")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(RWColors.textSecondary)
                Picker("Dictation", selection: $store.chatStore.voicePreferences.sttPreference) {
                    ForEach(VoiceSTTPreference.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                Text(store.chatStore.voicePreferences.sttPreference.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(RWColors.textTertiary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Spoken Replies")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(RWColors.textSecondary)
                Picker("Spoken Replies", selection: $store.chatStore.voicePreferences.ttsPreference) {
                    ForEach(VoiceTTSPreference.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                Text(store.chatStore.voicePreferences.ttsPreference.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(RWColors.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .rwCard()
    }

    private var pairingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                RWSectionLabel(text: store.isPaired ? "Update Connection" : "Connect Over VPN")
                Spacer()
                Button {
                    showQRScanner = true
                } label: {
                    Label("Scan QR", systemImage: "qrcode.viewfinder")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(RWColors.accentViolet)
                }
                .buttonStyle(.plain)
            }

            Text("Connect directly to your Mac over your private WireGuard VPN. No third-party relays are used.")
                .font(.system(size: 12))
                .foregroundStyle(RWColors.textSecondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("Server URL")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(RWColors.textSecondary)
                TextField("http://10.0.0.2:8080", text: $serverURLText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.system(size: 13.5, design: .monospaced))
                    .foregroundStyle(RWColors.textPrimary)
                    .padding(10)
                    .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(RWColors.hairline, lineWidth: 1)
                    )
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Owner Token")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(RWColors.textSecondary)
                SecureField("Stored securely in Keychain", text: $tokenText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 13.5, design: .monospaced))
                    .foregroundStyle(RWColors.textPrimary)
                    .padding(10)
                    .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(RWColors.hairline, lineWidth: 1)
                    )
            }

            if let errorText = localError ?? store.lastError {
                Text(errorText)
                    .font(.system(size: 12))
                    .foregroundStyle(RWColors.dotRed)
            }

            Button {
                Task { await saveAndTestConnection() }
            } label: {
                HStack(spacing: 8) {
                    if isTesting {
                        ProgressView()
                            .tint(RWColors.approveText)
                            .scaleEffect(0.85)
                    }
                    Text(isTesting ? "Connecting…" : "Test & Save Connection")
                        .font(.system(size: 13.5, weight: .semibold))
                }
                .foregroundStyle(RWColors.approveText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(RWColors.approveGreen, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isTesting)
        }
        .padding(14)
        .rwCard()
    }

    private var unpairButton: some View {
        Button(role: .destructive) {
            Task {
                await store.unpair()
                serverURLText = ""
                tokenText = ""
                localError = nil
            }
        } label: {
            Text("Unpair This Device")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(RWColors.dotRed)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(RWColors.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func detailRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(RWColors.textSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(RWColors.textPrimary)
                .lineLimit(1)
        }
    }

    private func formattedResilienceMode(_ raw: String) -> String {
        switch raw {
        case "crash_guarded": "Crash-Guarded LaunchAgent"
        case "login_item": "Login Item"
        default: "Manual"
        }
    }

    private func formattedUptime(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours >= 24 {
            return "\(hours / 24)d \(hours % 24)h"
        }
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(max(1, minutes))m"
    }

    private func handleScannedQR(_ raw: String) {
        guard let payload = PairingPayload.parse(raw) else {
            localError = "That QR code is not a valid Rune Weaver pairing link."
            return
        }
        serverURLText = payload.serverURL.absoluteString
        tokenText = payload.token
        localError = nil
        Task { await pair(with: payload) }
    }

    private func saveAndTestConnection() async {
        guard let url = PairingPayload.validateServerURL(serverURLText) else {
            localError = "Enter a valid http:// or https:// server URL."
            return
        }
        let trimmedToken = tokenText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else {
            localError = "Enter your Rune Weaver owner token."
            return
        }
        await pair(with: PairingPayload(serverURL: url, token: trimmedToken))
    }

    private func pair(with payload: PairingPayload) async {
        isTesting = true
        localError = nil
        defer { isTesting = false }
        do {
            try await store.pair(with: payload)
            tokenText = ""
            dismiss()
        } catch {
            localError = error.localizedDescription
        }
    }
}
