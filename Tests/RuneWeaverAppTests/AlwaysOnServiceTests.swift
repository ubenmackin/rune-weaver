// Rune Weaver App Tests — AlwaysOnService mutual exclusivity and recovery backoff.

import Foundation
@testable import RuneWeaverApp
@testable import RuneWeaverCore
import Testing

private final class MockLoginItemService: LaunchAtLoginManaging, @unchecked Sendable {
    var status: LaunchAtLoginStatus = .notRegistered
    var registerCalls = 0
    var unregisterCalls = 0

    func currentStatus() -> LaunchAtLoginStatus { status }

    func register() throws {
        registerCalls += 1
        status = .enabled
    }

    func unregister() throws {
        unregisterCalls += 1
        status = .notRegistered
    }

    func openSystemSettings() {}
}

private final class LaunchctlRecorder: @unchecked Sendable {
    var calls: [[String]] = []
}

struct AlwaysOnServiceTests {
    @Test func `switching modes keeps smappservice and launchagent mutually exclusive`() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-alwayson-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let plistURL = dir.appendingPathComponent("com.runeweaver.app.plist")
        let logsURL = dir.appendingPathComponent("logs", isDirectory: true)
        let login = MockLoginItemService()
        let recorder = LaunchctlRecorder()

        let service = AlwaysOnService(
            loginItems: login,
            agentPlistURL: plistURL,
            logsDirectory: logsURL,
            appExecutablePath: "/Applications/Rune Weaver.app/Contents/MacOS/RuneWeaverApp",
            launchctlRunner: { args in
                recorder.calls.append(args)
                return .success("")
            },
            uidProvider: { 501 }
        )

        #expect(service.currentMode() == .manual)

        try service.setMode(.loginItem)
        #expect(service.currentMode() == .loginItem)
        #expect(login.registerCalls == 1)
        #expect(!FileManager.default.fileExists(atPath: plistURL.path))

        try service.setMode(.crashGuarded)
        #expect(service.currentMode() == .crashGuarded)
        #expect(login.unregisterCalls == 1)
        #expect(FileManager.default.fileExists(atPath: plistURL.path))
        #expect(recorder.calls.contains(["bootstrap", "gui/501", plistURL.path]))

        try service.setMode(.manual)
        #expect(service.currentMode() == .manual)
        #expect(!FileManager.default.fileExists(atPath: plistURL.path))
    }

    @Test @MainActor func `bounded recovery backoff caps at three attempts per window`() throws {
        let suite = try #require(UserDefaults(suiteName: "rw-test-\(UUID().uuidString)"))
        let model = AppModel(permissionsOnboardingStore: PermissionsOnboardingStore(defaults: suite))
        model.isRunning = true
        model.isServerFailed = false
        let now = Date()

        #expect(model.recoveryDelayIfEligible(now: now) == 2)
        model.recentRecoveryDates.append(now)
        #expect(model.recoveryDelayIfEligible(now: now) == 5)
        model.recentRecoveryDates.append(now)
        #expect(model.recoveryDelayIfEligible(now: now) == 15)
        model.recentRecoveryDates.append(now)
        #expect(model.recoveryDelayIfEligible(now: now) == nil)
    }
}
