// Rune Weaver iOS — APNs push notification status & test card for System & Pairing.

import SwiftUI
import UserNotifications

struct PushSettingsCard: View {
    @Bindable var store: AppStore
    @Binding var localError: String?

    var body: some View {
        let push = PushNotificationManager.shared
        VStack(alignment: .leading, spacing: 10) {
            RWSectionLabel(text: "Push Notifications (APNs)")
            row(label: "Permission", value: permissionLabel(push.authorizationStatus))
            row(label: "Mac Registry", value: push.isRegisteredOnMac ? "Registered" : "Not registered")
            row(label: "Environment", value: PushNotificationManager.currentEnvironment.capitalized)

            HStack(spacing: 8) {
                if push.authorizationStatus != .authorized {
                    Button("Enable Notifications") {
                        Task {
                            await push.requestAuthorizationAndRegister()
                            await push.syncTokenIfPaired(apiClient: store.apiClient)
                        }
                    }
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RWColors.accentViolet, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .buttonStyle(.plain)
                }

                Button("Send Test Push") {
                    Task {
                        do {
                            let res = try await store.apiClient.sendAPNsTestPush()
                            store.showToast(res.delivered > 0 ? "Test push sent" : "No devices registered")
                        } catch {
                            localError = error.localizedDescription
                        }
                    }
                }
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(RWColors.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RWColors.bgSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .buttonStyle(.plain)
            }

            if let pushErr = push.lastError {
                Text(pushErr)
                    .font(.system(size: 11))
                    .foregroundStyle(RWColors.dotRed)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .rwCard()
        .task {
            await push.refreshAuthorizationStatus()
        }
    }

    private func row(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(RWColors.textSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(RWColors.textPrimary)
        }
    }

    private func permissionLabel(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .authorized: "Allowed"
        case .provisional: "Provisional"
        case .denied: "Denied"
        case .ephemeral: "Ephemeral"
        case .notDetermined: "Not asked"
        @unknown default: "Unknown"
        }
    }
}
