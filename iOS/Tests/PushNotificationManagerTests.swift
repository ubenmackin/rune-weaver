// Rune Weaver iOS — Tests for notification categories and Lock Screen approval parsing.

import Foundation
@testable import RuneWeaveriOS
import Testing
import UserNotifications

struct PushNotificationManagerTests {
    @Test
    func `RW_APPROVAL category marks all decision actions as authenticationRequired`() throws {
        let categories = RWNotificationCategory.buildCategories()
        let approval = try #require(categories.first(where: { $0.identifier == RWNotificationCategory.approval }))
        #expect(approval.actions.count == 3)
        for action in approval.actions {
            #expect(action.options.contains(.authenticationRequired))
        }
        let deny = try #require(approval.actions.first(where: { $0.identifier == RWNotificationCategory.denyAction }))
        #expect(deny.options.contains(.destructive))
    }

    @Test
    func `Parses Lock Screen approval decisions and deep links from userInfo`() {
        let id = UUID()
        let info: [AnyHashable: Any] = ["approvalId": id.uuidString]

        let once = RWNotificationActionParser.parseDecision(actionIdentifier: RWNotificationCategory.approveOnceAction, userInfo: info)
        #expect(once == RWNotificationDecision(approvalID: id, approved: true, duration: "thisTime"))

        let always = RWNotificationActionParser.parseDecision(actionIdentifier: RWNotificationCategory.approveAlwaysAction, userInfo: info)
        #expect(always == RWNotificationDecision(approvalID: id, approved: true, duration: "forever"))

        let deny = RWNotificationActionParser.parseDecision(actionIdentifier: RWNotificationCategory.denyAction, userInfo: info)
        #expect(deny == RWNotificationDecision(approvalID: id, approved: false, duration: "thisTime"))

        #expect(RWNotificationActionParser.parseDeepLinkURL(userInfo: info) == URL(string: "runeweaver://approval/\(id.uuidString)"))
    }
}
