// Rune Weaver App — macOS native APNs (.p8) direct-push configuration section.

import Foundation
import RuneWeaverServer
import SwiftUI
import UniformTypeIdentifiers

/// Native macOS Settings section for importing an Apple `.p8` APNs Auth Key
/// and configuring direct-to-APNs delivery (no third-party relays).
struct APNsSettingsSection: View {
    let serverBaseURL: URL
    let ownerTokenProvider: () async -> String?

    @State private var isExpanded = false
    @State private var isImporterPresented = false
    @State private var status: APNsStatusResponse?
    @State private var enabled = false
    @State private var teamID = ""
    @State private var keyID = ""
    @State private var bundleID = "com.volcrypt.RuneWeaver"
    @State private var environment = "sandbox"
    @State private var privacyMode = "minimal"
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var isWorking = false

    private let keyStore = KeychainAPNsKeyStore()

    var body: some View {
        DisclosureGroup("iOS Push Notifications (APNs)", isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Signs ES256 JWTs locally via CryptoKit and pushes directly to Apple APNs. Your .p8 key stays strictly in macOS Keychain.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Enable Direct-to-APNs", isOn: $enabled)

                HStack {
                    TextField("Team ID (e.g. LYYD96F2J8)", text: $teamID)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.callout, design: .monospaced))
                    TextField("Key ID (10 chars)", text: $keyID)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.callout, design: .monospaced))
                }

                TextField("Bundle ID", text: $bundleID)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.callout, design: .monospaced))

                Picker("Environment", selection: $environment) {
                    Text("Sandbox (Dev / Simulator)").tag("sandbox")
                    Text("Production (TestFlight / Release)").tag("production")
                }
                .pickerStyle(.segmented)

                Picker("Privacy Mode", selection: $privacyMode) {
                    Text("Minimal (Enrich over VPN)").tag("minimal")
                    Text("Rich (Title & Summary)").tag("rich")
                }
                .pickerStyle(.segmented)

                HStack(spacing: 8) {
                    Button(keyStore.hasKey() || status?.hasKey == true ? "Replace .p8 Key…" : "Import .p8 Key…") {
                        isImporterPresented = true
                    }
                    if keyStore.hasKey() || status?.hasKey == true {
                        Button("Remove Key", role: .destructive) {
                            removeKey()
                        }
                    }
                    Spacer()
                    if let status {
                        Text("\(status.deviceCount) device(s)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 8) {
                    Button("Save APNs Settings") {
                        Task { await saveSettings() }
                    }
                    .disabled(isWorking)

                    Button("Send Test Push") {
                        Task { await sendTestPush() }
                    }
                    .disabled(isWorking)

                    Button("Refresh") {
                        Task { await loadStatus() }
                    }
                    .disabled(isWorking)
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.green)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .padding(.top, 6)
        }
        .onAppear {
            Task { await loadStatus() }
        }
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [.data],
            allowsMultipleSelection: false
        ) { result in
            handleKeyImport(result)
        }
    }

    private func handleKeyImport(_ result: Result<[URL], Error>) {
        errorMessage = nil
        statusMessage = nil
        switch result {
        case let .success(urls):
            guard let url = urls.first else { return }
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            do {
                let pem = try String(contentsOf: url, encoding: .utf8)
                try keyStore.saveKeyPEM(pem)
                Task { await uploadKeyIfReachable(pem) }
                statusMessage = "APNs .p8 key saved in macOS Keychain."
            } catch {
                errorMessage = error.localizedDescription
            }
        case let .failure(error):
            errorMessage = error.localizedDescription
        }
    }

    private func removeKey() {
        errorMessage = nil
        statusMessage = nil
        do {
            try keyStore.deleteKeyPEM()
            statusMessage = "Removed .p8 key from Keychain."
            Task { _ = await sendRequest(method: "DELETE", path: "push/apns/key", body: nil) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func uploadKeyIfReachable(_ pem: String) async {
        let payload = APNsKeyUploadRequest(keyPEM: pem)
        if let body = try? JSONEncoder().encode(payload) {
            _ = await sendRequest(method: "POST", path: "push/apns/key", body: body)
            await loadStatus()
        }
    }

    private func loadStatus() async {
        guard let data = await sendRequest(method: "GET", path: "push/apns/status", body: nil),
              let decoded = try? JSONDecoder().decode(APNsStatusResponse.self, from: data)
        else { return }
        status = decoded
        enabled = decoded.enabled
        teamID = decoded.teamId
        keyID = decoded.keyId
        bundleID = decoded.bundleId
        environment = decoded.environment
        privacyMode = decoded.privacyMode
    }

    private func saveSettings() async {
        isWorking = true
        defer { isWorking = false }
        errorMessage = nil
        statusMessage = nil
        let patch = UpdateSettingsRequest(
            notifications: NotificationsSettingsUpdate(
                apnsEnabled: enabled,
                apnsTeamId: teamID.trimmingCharacters(in: .whitespacesAndNewlines),
                apnsKeyId: keyID.trimmingCharacters(in: .whitespacesAndNewlines),
                apnsBundleId: bundleID.trimmingCharacters(in: .whitespacesAndNewlines),
                apnsEnvironment: environment,
                apnsPrivacyMode: privacyMode
            )
        )
        guard let body = try? JSONEncoder().encode(patch),
              await sendRequest(method: "PUT", path: "settings", body: body) != nil
        else {
            errorMessage = "Could not save APNs settings (ensure server is running and owner token is set)."
            return
        }
        statusMessage = "APNs settings saved."
        await loadStatus()
    }

    private func sendTestPush() async {
        isWorking = true
        defer { isWorking = false }
        errorMessage = nil
        statusMessage = nil
        guard let data = await sendRequest(method: "POST", path: "push/apns/test", body: Data("{}".utf8)),
              let result = try? JSONDecoder().decode(APNsDeliveryResult.self, from: data)
        else {
            errorMessage = "Test push request failed."
            return
        }
        if result.delivered > 0 {
            statusMessage = "Delivered to \(result.delivered)/\(result.totalTargets) device(s)."
        } else if result.totalTargets == 0 {
            statusMessage = "No iOS devices registered yet."
        } else {
            errorMessage = result.errors.first ?? "Push delivery failed."
        }
    }

    private func sendRequest(method: String, path: String, body: Data?) async -> Data? {
        let url = serverBaseURL.appendingPathComponent(path)
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = method
        if let token = await ownerTokenProvider(), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200 ... 299).contains(http.statusCode)
        else { return nil }
        return data
    }
}
