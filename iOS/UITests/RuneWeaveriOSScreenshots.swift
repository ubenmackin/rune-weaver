// Rune Weaver iOS — Fastlane UI screenshot suite covering all 4 core tabs.

import XCTest

@MainActor
final class RuneWeaveriOSScreenshots: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testCaptureCoreTabs() {
        let app = XCUIApplication()
        setupSnapshot(app)
        app.launchArguments.append("-RuneWeaverScreenshots")
        app.launch()

        sleep(1)
        snapshot("01_Home")

        tapTab(named: "Chat", in: app)
        sleep(1)
        snapshot("02_Chat")

        tapTab(named: "Inbox", in: app)
        sleep(1)
        snapshot("03_Inbox")

        tapTab(named: "Work", in: app)
        sleep(1)
        snapshot("04_Work")
    }

    private func tapTab(named label: String, in app: XCUIApplication) {
        let tabButton = app.tabBars.buttons[label]
        if tabButton.waitForExistence(timeout: 2) {
            tabButton.tap()
            return
        }
        let sidebarButton = app.buttons[label].firstMatch
        if sidebarButton.waitForExistence(timeout: 2) {
            sidebarButton.tap()
        }
    }
}
