// Minimal Swift 6-compatible Fastlane SnapshotHelper for RuneWeaveriOSUITests.

import Foundation
import XCTest

@MainActor
func setupSnapshot(_ app: XCUIApplication, waitForAnimations _: Bool = true) {
    Snapshot.setupSnapshot(app)
}

@MainActor
func snapshot(_ name: String, timeWaitingForIdle _: TimeInterval = 5) {
    Snapshot.snapshot(name)
}

@MainActor
enum Snapshot {
    static var app: XCUIApplication?
    static var cacheDirectory: URL?
    static var screenshotsDirectory: URL? {
        if let dir = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] {
            return URL(fileURLWithPath: dir)
                .appendingPathComponent("Library/Caches/tools.fastlane/screenshots")
        }
        return cacheDirectory
    }

    static func setupSnapshot(_ app: XCUIApplication) {
        self.app = app
        if let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] {
            let root = URL(fileURLWithPath: home).appendingPathComponent("Library/Caches/tools.fastlane")
            cacheDirectory = root
            let locale = (try? String(contentsOf: root.appendingPathComponent("language.txt"), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let locale, !locale.isEmpty {
                app.launchArguments += ["-AppleLanguages", "(\(locale))"]
            }
        }
    }

    static func snapshot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        XCTContext.runActivity(named: "Screenshot \(name)") { activity in
            activity.add(attachment)
        }
        guard let dir = screenshotsDirectory else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let device = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "iPhone"
        let fileURL = dir.appendingPathComponent("\(device)-\(name).png")
        try? screenshot.pngRepresentation.write(to: fileURL)
    }
}
