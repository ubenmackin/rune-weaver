// Rune Weaver iOS — APNs push registration, Face ID Lock Screen Approve/Deny, and deep links.

import Foundation
import Observation
import UIKit
import UserNotifications
import WidgetKit

enum RWNotificationCategory {
    static let approval = "RW_APPROVAL"
    static let briefing = "RW_BRIEFING"

    static let approveOnceAction = "APPROVE_ONCE"
    static let approveAlwaysAction = "APPROVE_ALWAYS"
    static let denyAction = "DENY"

    static func buildCategories() -> Set<UNNotificationCategory> {
        let approveOnce = UNNotificationAction(
            identifier: approveOnceAction,
            title: "Approve Once",
            options: [.authenticationRequired]
        )
        let approveAlways = UNNotificationAction(
            identifier: approveAlwaysAction,
            title: "Approve Always",
            options: [.authenticationRequired]
        )
        let deny = UNNotificationAction(
            identifier: denyAction,
            title: "Deny",
            options: [.authenticationRequired, .destructive]
        )
        let approvalCategory = UNNotificationCategory(
            identifier: approval,
            actions: [approveOnce, approveAlways, deny],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )
        let briefingCategory = UNNotificationCategory(
            identifier: briefing,
            actions: [],
            intentIdentifiers: [],
            options: []
        )
        return [approvalCategory, briefingCategory]
    }
}

struct RWNotificationDecision: Equatable, Sendable {
    let approvalID: UUID
    let approved: Bool
    let duration: String
}

enum RWNotificationActionParser {
    static func parseDecision(actionIdentifier: String, userInfo: [AnyHashable: Any]) -> RWNotificationDecision? {
        guard let rawID = userInfo["approvalId"] as? String,
              let approvalID = UUID(uuidString: rawID)
        else { return nil }
        switch actionIdentifier {
        case RWNotificationCategory.approveOnceAction:
            return RWNotificationDecision(approvalID: approvalID, approved: true, duration: "thisTime")
        case RWNotificationCategory.approveAlwaysAction:
            return RWNotificationDecision(approvalID: approvalID, approved: true, duration: "forever")
        case RWNotificationCategory.denyAction:
            return RWNotificationDecision(approvalID: approvalID, approved: false, duration: "thisTime")
        default:
            return nil
        }
    }

    static func parseDeepLinkURL(userInfo: [AnyHashable: Any]) -> URL? {
        if let raw = userInfo["url"] as? String, let url = URL(string: raw), url.scheme == "runeweaver" {
            return url
        }
        if let rawID = userInfo["approvalId"] as? String, UUID(uuidString: rawID) != nil {
            return URL(string: "runeweaver://approval/\(rawID)")
        }
        if let rawSID = userInfo["sessionId"] as? String, UUID(uuidString: rawSID) != nil {
            return URL(string: "runeweaver://session/\(rawSID)")
        }
        return URL(string: "runeweaver://tab/home")
    }
}

@Observable
@MainActor
final class PushNotificationManager {
    static let shared = PushNotificationManager()

    var authorizationStatus: UNAuthorizationStatus = .notDetermined
    var deviceTokenHex: String?
    var isRegisteredOnMac = false
    var lastError: String?

    weak var appStore: AppStore?

    static var currentEnvironment: String {
        #if DEBUG
            "sandbox"
        #else
            "production"
        #endif
    }

    private init() {}

    func refreshAuthorizationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorizationStatus = settings.authorizationStatus
    }

    func requestAuthorizationAndRegister() async {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
            await refreshAuthorizationStatus()
            if granted {
                UIApplication.shared.registerForRemoteNotifications()
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func didReceiveDeviceToken(_ data: Data) {
        let hex = data.map { String(format: "%02x", $0) }.joined()
        deviceTokenHex = hex
        lastError = nil
        if let store = appStore, store.isPaired {
            Task { await syncTokenIfPaired(apiClient: store.apiClient) }
        }
    }

    func didFailToRegister(_ error: Error) {
        lastError = error.localizedDescription
    }

    func syncTokenIfPaired(apiClient: RuneWeaverAPIClient) async {
        await refreshAuthorizationStatus()
        guard let token = deviceTokenHex else {
            if authorizationStatus == .authorized || authorizationStatus == .provisional {
                UIApplication.shared.registerForRemoteNotifications()
            }
            return
        }
        do {
            try await apiClient.registerAPNsDevice(
                token: token,
                environment: Self.currentEnvironment,
                deviceName: UIDevice.current.name
            )
            isRegisteredOnMac = true
            lastError = nil
        } catch {
            isRegisteredOnMac = false
            lastError = error.localizedDescription
        }
    }

    func unregisterIfNeeded(apiClient: RuneWeaverAPIClient) async {
        guard let token = deviceTokenHex, isRegisteredOnMac else { return }
        try? await apiClient.unregisterAPNsDevice(token: token)
        isRegisteredOnMac = false
    }

    func handleDecision(_ decision: RWNotificationDecision) async {
        let store = appStore
        let client: RuneWeaverAPIClient
        if let store {
            client = store.apiClient
        } else if let creds = KeychainTokenStore().load() {
            client = RuneWeaverAPIClient(payload: creds)
        } else {
            return
        }
        do {
            try await client.decideApproval(
                id: decision.approvalID,
                approved: decision.approved,
                duration: decision.duration,
                surface: "notification"
            )
            WidgetCenter.shared.reloadAllTimelines()
            if let store {
                await store.refreshAll()
            }
        } catch {
            lastError = error.localizedDescription
        }
    }
}

final class RuneWeaverAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _: UIApplication,
        didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(RWNotificationCategory.buildCategories())
        return true
    }

    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in
            PushNotificationManager.shared.didReceiveDeviceToken(deviceToken)
        }
    }

    func application(_: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in
            PushNotificationManager.shared.didFailToRegister(error)
        }
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent _: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .badge]
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let actionID = response.actionIdentifier
        let userInfo = response.notification.request.content.userInfo
        if let decision = RWNotificationActionParser.parseDecision(actionIdentifier: actionID, userInfo: userInfo) {
            await PushNotificationManager.shared.handleDecision(decision)
            return
        }
        if actionID == UNNotificationDefaultActionIdentifier,
           let url = RWNotificationActionParser.parseDeepLinkURL(userInfo: userInfo)
        {
            await MainActor.run {
                if let store = PushNotificationManager.shared.appStore {
                    Task { await store.handleDeepLink(url) }
                }
            }
        }
    }
}
