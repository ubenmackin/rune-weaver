// Rune Weaver Notification Service Extension — Enriches minimal APNs pushes over WireGuard VPN.

import Foundation
import UserNotifications

private final class NotificationDeliveryBox: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: ((UNNotificationContent) -> Void)?
    private var content: UNMutableNotificationContent
    private var delivered = false

    init(handler: @escaping (UNNotificationContent) -> Void, content: UNMutableNotificationContent) {
        self.handler = handler
        self.content = content
    }

    func finish(title: String? = nil, subtitle: String? = nil, body: String? = nil) {
        var callback: ((UNNotificationContent) -> Void)?
        var payload: UNMutableNotificationContent?
        lock.lock()
        if !delivered, let existing = handler {
            if let title { content.title = title }
            if let subtitle { content.subtitle = subtitle }
            if let body { content.body = body }
            delivered = true
            handler = nil
            callback = existing
            payload = content
        }
        lock.unlock()
        if let callback, let payload {
            callback(payload)
        }
    }
}

final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
    private let lock = NSLock()
    private var activeBox: NotificationDeliveryBox?

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        let mutable = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        let box = NotificationDeliveryBox(handler: contentHandler, content: mutable)
        lock.lock()
        activeBox = box
        lock.unlock()

        guard let approvalIDString = mutable.userInfo["approvalId"] as? String,
              let approvalID = UUID(uuidString: approvalIDString),
              let credentials = KeychainTokenStore().load()
        else {
            box.finish()
            return
        }

        Task {
            if let enriched = await Self.fetchApprovalSummary(approvalID: approvalID, credentials: credentials) {
                box.finish(title: enriched.title, subtitle: enriched.subtitle, body: enriched.body)
            } else {
                box.finish()
            }
        }
    }

    override func serviceExtensionTimeWillExpire() {
        lock.lock()
        let box = activeBox
        lock.unlock()
        box?.finish()
    }

    private struct EnrichedAlert: Sendable {
        let title: String
        let subtitle: String
        let body: String
    }

    private static func fetchApprovalSummary(approvalID: UUID, credentials: PairingPayload) async -> EnrichedAlert? {
        let url = credentials.serverURL.appendingPathComponent("approvals")
        var request = URLRequest(url: url, timeoutInterval: 6)
        request.setValue("Bearer \(credentials.token)", forHTTPHeaderField: "Authorization")

        struct ListResp: Decodable { let approvals: [Item] }
        struct Item: Decodable {
            let id: UUID
            let toolName: String
            let description: String
            let intent: String?
            let displayTarget: String?
            let assessment: Assessment?
        }
        struct Assessment: Decodable { let severity: String? }

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200 ... 299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(ListResp.self, from: data),
              let item = decoded.approvals.first(where: { $0.id == approvalID })
        else { return nil }

        let severity = item.assessment?.severity?.uppercased() ?? "REVIEW"
        let title = item.intent?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? (item.intent ?? item.toolName)
            : "Approval Needed · \(item.toolName)"
        let target = item.displayTarget ?? item.toolName
        return EnrichedAlert(
            title: title,
            subtitle: "\(severity) · \(target)",
            body: item.description.isEmpty ? "Open Inbox or press & hold to decide." : item.description
        )
    }
}
