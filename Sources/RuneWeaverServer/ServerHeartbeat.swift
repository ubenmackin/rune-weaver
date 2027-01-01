// Rune Weaver Server — Opt-in proactive heartbeat with deterministic 0-token pre-check and routes.

import Foundation
import RuneWeaverCore
import Vapor

/// Public wire snapshot describing the proactive heartbeat's live configuration and last outcome.
public struct HeartbeatStatusSnapshot: Content, Sendable, Equatable {
    /// Whether the heartbeat loop is enabled.
    public let enabled: Bool
    /// Minutes between evaluations.
    public let intervalMinutes: Int
    /// Local quiet-hours start (`HH:mm`).
    public let quietHoursStart: String
    /// Local quiet-hours end (`HH:mm`).
    public let quietHoursEnd: String
    /// Whether the current instant is inside local quiet hours.
    public let inQuietHours: Bool
    /// Timestamp of the last completed evaluation, if any.
    public let lastBeatAt: Date?
    /// Earliest next scheduled evaluation when enabled.
    public let nextBeatAt: Date?
    /// Outcome token (`quiet_no_signals`, `clear`, `alerted`, `error`).
    public let lastOutcome: String?
    /// Short summary of the last evaluation.
    public let lastSummary: String?

    public init(
        enabled: Bool,
        intervalMinutes: Int,
        quietHoursStart: String,
        quietHoursEnd: String,
        inQuietHours: Bool,
        lastBeatAt: Date? = nil,
        nextBeatAt: Date? = nil,
        lastOutcome: String? = nil,
        lastSummary: String? = nil
    ) {
        self.enabled = enabled
        self.intervalMinutes = intervalMinutes
        self.quietHoursStart = quietHoursStart
        self.quietHoursEnd = quietHoursEnd
        self.inQuietHours = inQuietHours
        self.lastBeatAt = lastBeatAt
        self.nextBeatAt = nextBeatAt
        self.lastOutcome = lastOutcome
        self.lastSummary = lastSummary
    }
}

extension ServerSchedulerWorker {
    /// Rolling retention window for unarchived heartbeat sessions shown in the sidebar.
    static let heartbeatRetentionWindowSeconds: TimeInterval = 24 * 60 * 60

    /// Replaces the live heartbeat configuration without restarting the server.
    public func updateHeartbeat(_ config: HeartbeatConfig) {
        heartbeatBox.update(config)
    }

    /// Current heartbeat configuration snapshot.
    public var currentHeartbeat: HeartbeatConfig {
        heartbeatBox.current
    }

    /// Builds the live heartbeat status snapshot for `/health` and `/scheduler/heartbeat`.
    public func heartbeatStatus(now: Date = Date(), calendar: Calendar = .current) async -> HeartbeatStatusSnapshot {
        let cfg = heartbeatBox.current
        let persisted = await monitorStateStore?.heartbeatState()
        let inQuiet = cfg.enabled && cfg.isInQuietHours(at: now, calendar: calendar)
        let interval = TimeInterval(max(HeartbeatConfig.minIntervalMinutes, cfg.intervalMinutes) * 60)
        let nextBeat: Date? = if cfg.enabled {
            if let last = persisted?.lastBeatAt {
                max(now, last.addingTimeInterval(interval))
            } else {
                now
            }
        } else {
            nil
        }
        return HeartbeatStatusSnapshot(
            enabled: cfg.enabled,
            intervalMinutes: cfg.intervalMinutes,
            quietHoursStart: cfg.quietHoursStart,
            quietHoursEnd: cfg.quietHoursEnd,
            inQuietHours: inQuiet,
            lastBeatAt: persisted?.lastBeatAt,
            nextBeatAt: nextBeat,
            lastOutcome: persisted?.lastOutcome?.rawValue,
            lastSummary: persisted?.lastSummary
        )
    }

    /// Evaluates the opt-in proactive heartbeat when enabled, outside quiet hours, and interval elapsed.
    func evaluateHeartbeatIfDue(now: Date = Date(), calendar: Calendar = .current) async {
        let cfg = heartbeatBox.current
        guard cfg.enabled, !isHeartbeatRunning, !cfg.isInQuietHours(at: now, calendar: calendar) else { return }
        let interval = TimeInterval(max(HeartbeatConfig.minIntervalMinutes, cfg.intervalMinutes) * 60)
        if let last = await monitorStateStore?.heartbeatState()?.lastBeatAt,
           now.timeIntervalSince(last) < interval
        {
            return
        }
        _ = await executeHeartbeat(config: cfg, now: now, forceRun: false)
    }

    /// Manually triggers one heartbeat evaluation immediately (bypasses interval and quiet hours).
    @discardableResult
    public func runHeartbeatNow(now: Date = Date()) async -> HeartbeatStatusSnapshot {
        let cfg = heartbeatBox.current
        if !isHeartbeatRunning {
            let response = await executeHeartbeat(config: cfg, now: now, forceRun: true)
            _ = response
            await hub.broadcast(text: #"{"type":"health_updated"}"#)
        }
        return await heartbeatStatus(now: now)
    }

    /// Deterministic 0-token pre-check gathering concrete local signals that warrant an LLM heartbeat turn.
    func collectHeartbeatSignals(now: Date, intervalMinutes: Int) async -> [String] {
        var signals: [String] = []
        let agingCutoff = now.addingTimeInterval(-TimeInterval(max(5, intervalMinutes) * 60))

        // 1. Pending approvals awaiting owner decision.
        if let approvals {
            let pending = await approvals.list()
            if !pending.isEmpty {
                signals.append("\(pending.count) pending approval(s) awaiting decision.")
            }
        }

        // 2. Goals awaiting owner input or overdue active goals.
        if let goalStore {
            do {
                let allGoals = try await goalStore.list()
                let needsInput = allGoals.filter { $0.status == .needsInput }
                if !needsInput.isEmpty {
                    let titles = needsInput.prefix(3).map(\.title).joined(separator: ", ")
                    signals.append("\(needsInput.count) goal(s) waiting for input: \(titles).")
                }
                let overdue = allGoals.filter { goal in
                    goal.status == .active && (goal.nextDueAt.map { $0 <= agingCutoff } ?? false)
                }
                if !overdue.isEmpty {
                    let titles = overdue.prefix(3).map(\.title).joined(separator: ", ")
                    signals.append("\(overdue.count) overdue active goal(s): \(titles).")
                }
            } catch {
                await logger?("Heartbeat goal scan failed: \(error.localizedDescription)")
            }
        }

        // 3. Enabled stateful monitors with repeated errors.
        if let monitorStateStore {
            let states = await monitorStateStore.allStates()
            let jobs = await scheduler.list()
            let failing = jobs.filter { job in
                job.enabled && job.isMonitor && (states[job.id]?.consecutiveErrors ?? 0) >= 2
            }
            if !failing.isEmpty {
                let names = failing.prefix(3).map { "\($0.name) (\(states[$0.id]?.consecutiveErrors ?? 0) errors)" }.joined(separator: ", ")
                signals.append("Monitor error streak: \(names).")
            }
        }

        // 4. Recent failed scheduler/monitor runs within the last heartbeat window.
        let recentRuns = await runs.list(limit: 40)
        let recentErrors = recentRuns.filter { run in
            (run.kind == "scheduler" || run.kind == "monitor")
                && run.status == "error"
                && run.timestamp >= agingCutoff
        }
        if !recentErrors.isEmpty {
            signals.append("\(recentErrors.count) failed scheduled/monitor run(s) in the last \(intervalMinutes) minutes.")
        }

        return signals
    }

    /// Archives unarchived heartbeat sessions older than the rolling retention window.
    /// Archived sessions remain fully accessible via `session(id:)`, Runs, and Briefings.
    func pruneExpiredHeartbeatSessions(
        now: Date = Date(),
        retentionSeconds: TimeInterval = ServerSchedulerWorker.heartbeatRetentionWindowSeconds,
        preservingSessionID: UUID? = nil
    ) async {
        let cutoff = now.addingTimeInterval(-retentionSeconds)
        let allSessions = await conversations.listSessions()
        for session in allSessions {
            guard !session.isArchived,
                  session.id != preservingSessionID,
                  session.source?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "heartbeat",
                  session.updatedAt < cutoff
            else {
                continue
            }
            await conversations.setSessionArchived(id: session.id, isArchived: true)
        }
    }

    private func executeHeartbeat(config cfg: HeartbeatConfig, now: Date, forceRun: Bool) async -> HeartbeatOutcome {
        isHeartbeatRunning = true
        defer { isHeartbeatRunning = false }

        let signals = await collectHeartbeatSignals(now: now, intervalMinutes: cfg.intervalMinutes)
        let checklist = cfg.checklist.trimmingCharacters(in: .whitespacesAndNewlines)
        if signals.isEmpty, checklist.isEmpty, !forceRun {
            await pruneExpiredHeartbeatSessions(now: now)
            await monitorStateStore?.recordHeartbeat(
                outcome: .quietNoSignals,
                summary: "All quiet (no active signals)",
                at: now
            )
            await logger?("Heartbeat quiet (0 tokens): no active signals.")
            await hub.broadcast(text: #"{"type":"health_updated"}"#)
            return .quietNoSignals
        }

        let prompt = Self.buildHeartbeatPrompt(signals: signals, checklist: checklist, now: now)
        let sessionID = UUID()
        await conversations.ensureSession(
            id: sessionID,
            title: "Heartbeat (\(SharedDateFormatters.runTitleString(from: now)))",
            source: "heartbeat",
            overwrite: true
        )
        await monitorReportInbox?.beginTurn(sessionID: sessionID)
        let initialEntry = await runs.append(
            kind: "heartbeat",
            status: "running",
            message: prompt,
            sessionID: sessionID,
            durationMs: 0
        )
        await briefingPublishGate?.beginTurn(
            sessionID: sessionID,
            scope: BriefingPublishGate.TurnScope(
                sourceKind: .heartbeat,
                sourceName: "Heartbeat",
                jobID: nil,
                spaceID: nil,
                runID: initialEntry.id
            )
        )
        await hub.broadcastRun(initialEntry)

        let sleepAssertion = acquireSleepAssertion("Rune Weaver proactive heartbeat")
        defer { sleepAssertion?.release() }

        do {
            let response = try await orchestrator.process(
                input: UserInput(
                    text: prompt,
                    sessionID: sessionID,
                    source: "heartbeat",
                    toolLimitPolicy: .forceSynthesis,
                    maxToolIterations: 6
                ),
                onEvent: { [hub] event in
                    await broadcastWSEventFrame(event, sessionID: sessionID, hub: hub)
                }
            )
            return await settleHeartbeatSuccess(
                sessionID: sessionID,
                runID: initialEntry.id,
                response: response,
                startedAt: now
            )
        } catch {
            _ = await monitorReportInbox?.finishTurn(sessionID: sessionID)
            _ = await briefingPublishGate?.finishTurn(sessionID: sessionID)
            let durationMs = Int(Date().timeIntervalSince(now) * 1000)
            let detail = error.localizedDescription
            if let entry = await runs.update(
                id: initialEntry.id,
                status: error is CancellationError ? "cancelled" : "error",
                kind: "heartbeat",
                response: detail,
                durationMs: durationMs
            ) {
                await hub.broadcastRun(entry)
            }
            if !(error is CancellationError) {
                await monitorStateStore?.recordHeartbeat(outcome: .error, summary: detail, at: Date())
                await hub.broadcast(text: #"{"type":"health_updated"}"#)
            }
            await pruneExpiredHeartbeatSessions(now: Date(), preservingSessionID: sessionID)
            return .error
        }
    }

    private func settleHeartbeatSuccess(
        sessionID: UUID,
        runID: UUID,
        response: OrchestratorResponse,
        startedAt: Date
    ) async -> HeartbeatOutcome {
        let finishedAt = Date()
        let durationMs = Int(finishedAt.timeIntervalSince(startedAt) * 1000)
        let report = await monitorReportInbox?.finishTurn(sessionID: sessionID)
        let publishedDuringTurn = await briefingPublishGate?.finishTurn(sessionID: sessionID) ?? []
        let preview = ProactiveEvent.makePreview(response.text)
        let summary = report?.summary ?? (preview.isEmpty ? "Heartbeat completed." : preview)

        if report?.status == .unchanged {
            if let entry = await runs.update(
                id: runID,
                status: "ok",
                kind: "heartbeat_ok",
                response: summary,
                toolActions: response.toolActions,
                totalTokens: response.totalTokens,
                durationMs: durationMs
            ) {
                await hub.broadcastRun(entry)
            }
            await conversations.setSessionArchived(id: sessionID, isArchived: true)
            await pruneExpiredHeartbeatSessions(now: finishedAt, preservingSessionID: nil)
            await monitorStateStore?.recordHeartbeat(outcome: .clear, summary: summary, at: finishedAt)
            await hub.broadcast(text: #"{"type":"health_updated"}"#)
            return .clear
        }

        if let entry = await runs.update(
            id: runID,
            status: "ok",
            kind: "heartbeat",
            response: response.text,
            toolActions: response.toolActions,
            totalTokens: response.totalTokens,
            durationMs: durationMs
        ) {
            await hub.broadcastRun(entry)
        }
        await monitorStateStore?.recordHeartbeat(outcome: .alerted, summary: summary, at: finishedAt)
        if publishedDuringTurn.isEmpty, let briefingStore {
            let draft = report?.briefing
            let saved = await briefingStore.create(BriefingItem(
                kind: draft?.kind ?? .alert,
                severity: draft?.severity ?? .notable,
                title: draft?.title ?? "Proactive Heartbeat Alert",
                summary: draft?.summary ?? summary,
                markdownBody: draft?.markdownBody,
                metrics: draft?.metrics ?? [],
                highlights: draft?.highlights ?? [],
                actionUrl: draft?.actionUrl,
                actionLabel: draft?.actionLabel,
                sourceKind: .heartbeat,
                sourceName: "Heartbeat",
                sessionId: sessionID,
                runId: runID,
                createdAt: finishedAt
            ))
            await hub.broadcastBriefingsChanged(briefingID: saved.id)
        }
        await hub.broadcast(text: #"{"type":"health_updated"}"#)
        let decision = await outcomeGate.decide(
            event: ProactiveEvent(kind: .heartbeatAlert, title: "Heartbeat", outcome: summary)
        )
        if decision.surface, shouldSurfaceNotifications(.schedulerRun) {
            await notifyKindAware(
                notifier,
                kind: .schedulerRun,
                config: notificationsBox.current,
                title: "Rune Weaver: Heartbeat",
                body: summary,
                identifier: NotifyID.normalize("heartbeat-\(sessionID.uuidString)")
            )
            await broadcastProactive(
                kind: .heartbeatAlert,
                title: "Heartbeat",
                headline: decision.headline,
                sessionID: sessionID
            )
        }
        await pruneExpiredHeartbeatSessions(now: finishedAt, preservingSessionID: sessionID)
        return .alerted
    }

    private static func buildHeartbeatPrompt(signals: [String], checklist: String, now: Date) -> String {
        var lines: [String] = [
            "Proactive Heartbeat Check-In (\(SharedDateFormatters.isoInternetTimeUTCString(from: now)))",
            ""
        ]
        if !signals.isEmpty {
            lines.append("## Active Signals")
            for signal in signals {
                lines.append("- \(signal)")
            }
            lines.append("")
        }
        if !checklist.isEmpty {
            lines.append("## Owner Focus Checklist")
            lines.append(checklist)
            lines.append("")
        }
        lines.append(
            "Briefly evaluate the signals and checklist above. Before finishing, call `monitor.report` with "
                + "`status: \"unchanged\"` if nothing requires the owner's attention (stays silent and archives), "
                + "or `status: \"changed\"` with a concise actionable `summary` if the owner should be notified."
        )
        return lines.joined(separator: "\n")
    }
}

/// Registers heartbeat status and manual run routes under `/scheduler/heartbeat`.
func registerSchedulerHeartbeatRoutes(_ app: Application) {
    let heartbeat = app.grouped(PathComponent.constant(ServerPaths.scheduler), PathComponent.constant("heartbeat"))
    heartbeat.get { req async -> HeartbeatStatusSnapshot in
        await req.application.runeWeaver.schedulerWorker.heartbeatStatus()
    }
    heartbeat.post(PathComponent.constant(ServerPaths.run)) { req async -> HeartbeatStatusSnapshot in
        await req.application.runeWeaver.schedulerWorker.runHeartbeatNow()
    }
}
