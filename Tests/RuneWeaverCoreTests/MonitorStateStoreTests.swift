// Rune Weaver Core Tests — MonitorStateStore, HeartbeatConfig quiet hours/TOML, and OutcomeGate milestones.

import Foundation
@testable import RuneWeaverCore
import Testing

struct MonitorStateStoreTests {
    private func makeTempDB() throws -> (String, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-monitor-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (dir.appendingPathComponent("episodes.db").path, dir)
    }

    @Test
    func `unchanged, changed, and error transitions persist cleanly`() async throws {
        let (dbPath, dir) = try makeTempDB()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MonitorStateStore(dbPath: dbPath)
        let jobID = UUID()
        let firstCheck = Date(timeIntervalSince1970: 1_700_000_000)
        let secondCheck = firstCheck.addingTimeInterval(3600)
        let thirdCheck = secondCheck.addingTimeInterval(3600)
        let fourthCheck = thirdCheck.addingTimeInterval(3600)

        let baseline = await store.recordChanged(
            jobID: jobID,
            summary: "Initial price $199",
            stateJSON: #"{"price":199}"#,
            at: firstCheck
        )
        #expect(baseline.lastChangedAt == firstCheck)
        #expect(baseline.consecutiveUnchanged == 0)
        #expect(baseline.consecutiveErrors == 0)

        let unchanged = await store.recordUnchanged(jobID: jobID, summary: "Still $199", at: secondCheck)
        #expect(unchanged.lastChangedAt == firstCheck)
        #expect(unchanged.lastCheckedAt == secondCheck)
        #expect(unchanged.consecutiveUnchanged == 1)
        #expect(unchanged.lastStateJSON == #"{"price":199}"#)

        let failed = await store.recordError(jobID: jobID, summary: "Timeout", at: thirdCheck)
        #expect(failed.consecutiveErrors == 1)
        #expect(failed.lastChangedAt == firstCheck)

        let changed = await store.recordChanged(
            jobID: jobID,
            summary: "Dropped to $149",
            stateJSON: #"{"price":149}"#,
            at: fourthCheck
        )
        #expect(changed.lastChangedAt == fourthCheck)
        #expect(changed.consecutiveUnchanged == 0)
        #expect(changed.consecutiveErrors == 0)
        #expect(changed.lastStateJSON == #"{"price":149}"#)

        let all = await store.allStates()
        #expect(all.count == 1)
        #expect(all[jobID]?.lastSummary == "Dropped to $149")

        await store.deleteState(for: jobID)
        #expect(await store.state(for: jobID) == nil)
    }

    @Test
    func `state JSON caps at 16 KB on UTF-8 boundaries`() {
        let oversized = String(repeating: "a", count: MonitorStateStore.maxStateJSONBytes + 500)
        let bounded = MonitorStateStore.boundedStateJSON(oversized)
        #expect(bounded != nil)
        #expect((bounded?.utf8.count ?? 0) <= MonitorStateStore.maxStateJSONBytes)
    }

    @Test
    func `heartbeat state persists across store reloads`() async throws {
        let (dbPath, dir) = try makeTempDB()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MonitorStateStore(dbPath: dbPath)
        let now = Date(timeIntervalSince1970: 1_700_005_000)
        await store.recordHeartbeat(outcome: .quietNoSignals, summary: "All quiet", at: now)

        let reloaded = MonitorStateStore(dbPath: dbPath)
        let state = await reloaded.heartbeatState()
        #expect(state?.lastOutcome == .quietNoSignals)
        #expect(state?.lastSummary == "All quiet")
        #expect(state?.lastBeatAt == now)
    }

    @Test
    func `monitorReportInbox fails closed outside an active turn`() async {
        let inbox = MonitorReportInbox()
        let unknown = UUID()
        let acceptedOutside = await inbox.record(
            sessionID: unknown,
            report: MonitorReport(status: .unchanged, summary: "nope")
        )
        #expect(!acceptedOutside)

        let active = UUID()
        await inbox.beginTurn(sessionID: active)
        #expect(await inbox.isActive(sessionID: active))
        let acceptedInside = await inbox.record(
            sessionID: active,
            report: MonitorReport(status: .changed, summary: "diff found", stateJSON: "{\"n\":2}")
        )
        #expect(acceptedInside)
        let finished = await inbox.finishTurn(sessionID: active)
        #expect(finished?.status == .changed)
        #expect(finished?.summary == "diff found")
        #expect(await inbox.isActive(sessionID: active) == false)
    }

    @Test
    func `heartbeatConfig defaults, quiet hours, and validation enforce invariants`() throws {
        let cfg = HeartbeatConfig()
        #expect(cfg.enabled == false)
        #expect(cfg.intervalMinutes == 30)
        #expect(cfg.quietHoursStart == "22:00")
        #expect(cfg.quietHoursEnd == "07:00")
        try cfg.validate()

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let lateNight = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 23, minute: 15)))
        let earlyMorning = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 6, minute: 30)))
        let midday = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 12, minute: 0)))
        #expect(cfg.isInQuietHours(at: lateNight, calendar: calendar))
        #expect(cfg.isInQuietHours(at: earlyMorning, calendar: calendar))
        #expect(!cfg.isInQuietHours(at: midday, calendar: calendar))

        let daytimeQuiet = HeartbeatConfig(enabled: true, quietHoursStart: "13:00", quietHoursEnd: "15:00")
        let afternoon = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 14, minute: 0)))
        #expect(daytimeQuiet.isInQuietHours(at: afternoon, calendar: calendar))
        #expect(!daytimeQuiet.isInQuietHours(at: midday, calendar: calendar))

        let equal = HeartbeatConfig(enabled: true, quietHoursStart: "08:00", quietHoursEnd: "08:00")
        #expect(!equal.isInQuietHours(at: midday, calendar: calendar))

        var badInterval = cfg
        badInterval.intervalMinutes = 2
        #expect(throws: ConfigError.self) { try badInterval.validate() }

        var badIntervalHigh = cfg
        badIntervalHigh.intervalMinutes = HeartbeatConfig.maxIntervalMinutes + 1
        #expect(throws: ConfigError.self) { try badIntervalHigh.validate() }

        var badTime = cfg
        badTime.quietHoursStart = "25:00"
        #expect(throws: ConfigError.self) { try badTime.validate() }

        var badTimeEnd = cfg
        badTimeEnd.quietHoursEnd = "25:00"
        #expect(throws: ConfigError.self) { try badTimeEnd.validate() }

        var badChecklist = cfg
        badChecklist.checklist = String(repeating: "x", count: HeartbeatConfig.maxChecklistChars + 1)
        #expect(throws: ConfigError.self) { try badChecklist.validate() }
    }

    @Test
    func `monitorChanged and heartbeatAlert surface as milestones`() async {
        let gate = OutcomeGate(mode: .milestones)
        let monitor = await gate.decide(event: ProactiveEvent(kind: .monitorChanged, title: "Price", outcome: "Dropped"))
        let heartbeat = await gate.decide(event: ProactiveEvent(kind: .heartbeatAlert, title: "Heartbeat", outcome: "Needs input"))
        let routine = await gate.decide(event: ProactiveEvent(kind: .schedulerOk, title: "Routine", outcome: "Done"))
        #expect(monitor.surface == true)
        #expect(heartbeat.surface == true)
        #expect(routine.surface == false)
    }

    @Test
    func `heartbeatConfig round-trips through TOML serialization`() throws {
        var config = RuneWeaverConfig.default
        config.heartbeat = HeartbeatConfig(
            enabled: true,
            intervalMinutes: 45,
            quietHoursStart: "23:00",
            quietHoursEnd: "06:30",
            checklist: "Check flight price drop"
        )
        let toml = config.renderTOML()
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("rw-heartbeat-toml-\(UUID().uuidString).toml")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        try toml.write(to: tempURL, atomically: true, encoding: .utf8)

        let loaded = try RuneWeaverConfig.load(from: tempURL)
        #expect(loaded.heartbeat == config.heartbeat)
    }
}
