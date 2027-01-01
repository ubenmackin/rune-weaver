// Rune Weaver Server — Stateful monitor prompt injection and settlement helpers.

import Foundation
import RuneWeaverCore

extension ServerSchedulerWorker {
    /// Appends bounded prior monitor comparison state and `monitor.report` instructions to the
    /// user-turn prompt (never mutating the lead system prompt so KV prefix caching stays intact).
    func monitorRunPrompt(basePrompt: String, for job: SchedulerJob) async -> String {
        guard job.isMonitor else { return basePrompt }
        let prior = await monitorStateStore?.state(for: job.id)
        var lines: [String] = [basePrompt, "", "## Stateful Monitor Context"]
        if let prior {
            if let checked = prior.lastCheckedAt {
                lines.append("- Last checked: \(SharedDateFormatters.isoInternetTimeUTCString(from: checked))")
            }
            if let changed = prior.lastChangedAt {
                lines.append("- Last changed: \(SharedDateFormatters.isoInternetTimeUTCString(from: changed))")
            }
            if let summary = prior.lastSummary, !summary.isEmpty {
                lines.append("- Previous summary: \(summary)")
            }
            if let stateJSON = prior.lastStateJSON, !stateJSON.isEmpty {
                lines.append("- Previous state JSON: \(stateJSON)")
            }
            if prior.consecutiveUnchanged > 0 {
                lines.append("- Consecutive unchanged checks: \(prior.consecutiveUnchanged)")
            }
        } else {
            lines.append("- First check: establish the initial baseline snapshot.")
        }
        lines.append("")
        lines.append(
            "Compare what you observe against the prior state above. Before finishing, call `monitor.report` with "
                + "`status: \"unchanged\"` if nothing meaningful changed (this stays silent and archives the run), "
                + "or `status: \"changed\"` with a concise `summary` if something meaningful changed. "
                + "Include a compact `state` JSON object representing the current baseline when helpful."
        )
        return lines.joined(separator: "\n")
    }

    /// Settles a completed stateful monitor turn using the recorded `monitor.report` verdict.
    /// When the model omits `monitor.report`, defaults to `changed` so findings are never silently dropped.
    func settleMonitorSuccess(
        job: SchedulerJob,
        sessionID: UUID,
        runID: UUID,
        response: OrchestratorResponse,
        timing: (startedAt: Date, finishedAt: Date),
        reason: SchedulerFireReason
    ) async -> SchedulerRunResult {
        let startTime = timing.startedAt
        let finishedAt = timing.finishedAt
        let durationMs = Int(finishedAt.timeIntervalSince(startTime) * 1000)
        let report = await monitorReportInbox?.finishTurn(sessionID: sessionID)
        let publishedDuringTurn = await briefingPublishGate?.finishTurn(sessionID: sessionID) ?? []
        let fallbackSummary = ProactiveEvent.makePreview(response.text)
        let effectiveSummary = report?.summary ?? (fallbackSummary.isEmpty ? job.prompt : fallbackSummary)

        if report?.status == .unchanged {
            await monitorStateStore?.recordUnchanged(
                jobID: job.id,
                summary: report?.summary,
                stateJSONIfNil: report?.stateJSON,
                at: finishedAt
            )
            if let entry = await runs.update(
                id: runID,
                status: "ok",
                kind: "monitor_unchanged",
                response: effectiveSummary,
                toolActions: response.toolActions,
                totalTokens: response.totalTokens,
                durationMs: durationMs
            ) {
                await hub.broadcastRun(entry)
            }
            await conversations.setSessionArchived(id: sessionID, isArchived: true)
            await logger?("Monitor '\(job.name)' unchanged (\(reason.displayName)): \(effectiveSummary)")
            return SchedulerRunResult(
                jobName: job.name,
                sessionID: sessionID,
                fired: true,
                responseText: response.text,
                fireReason: reason,
                startedAt: startTime,
                finishedAt: finishedAt
            )
        }

        await monitorStateStore?.recordChanged(
            jobID: job.id,
            summary: effectiveSummary,
            stateJSON: report?.stateJSON,
            at: finishedAt
        )
        if publishedDuringTurn.isEmpty {
            await publishMonitorBriefing(
                job: job,
                draft: report?.briefing,
                fallbackSummary: effectiveSummary,
                sessionID: sessionID,
                runID: runID,
                at: finishedAt
            )
        }
        if let entry = await runs.update(
            id: runID,
            status: "ok",
            kind: "monitor",
            response: response.text,
            toolActions: response.toolActions,
            totalTokens: response.totalTokens,
            durationMs: durationMs
        ) {
            await hub.broadcastRun(entry)
        }
        await logger?("Monitor '\(job.name)' changed (\(reason.displayName)): \(effectiveSummary)")
        let decision = await outcomeGate.decide(
            event: ProactiveEvent(kind: .monitorChanged, title: job.name, outcome: effectiveSummary)
        )
        if decision.surface, shouldSurfaceNotifications(.schedulerRun) {
            await notifyKindAware(
                notifier,
                kind: .schedulerRun,
                config: notificationsBox.current,
                title: "Rune Weaver: \(job.name)",
                body: effectiveSummary,
                identifier: NotifyID.normalize("monitor-\(job.id.uuidString)")
            )
            await broadcastProactive(
                kind: .monitorChanged,
                title: job.name,
                headline: decision.headline,
                sessionID: sessionID
            )
        }
        return SchedulerRunResult(
            jobName: job.name,
            sessionID: sessionID,
            fired: true,
            responseText: response.text,
            fireReason: reason,
            startedAt: startTime,
            finishedAt: finishedAt
        )
    }

    private func publishMonitorBriefing(
        job: SchedulerJob,
        draft: BriefingDraft?,
        fallbackSummary: String,
        sessionID: UUID,
        runID: UUID,
        at timestamp: Date
    ) async {
        guard let briefingStore else { return }
        let saved = await briefingStore.create(BriefingItem(
            kind: draft?.kind ?? .alert,
            severity: draft?.severity ?? .notable,
            title: draft?.title ?? job.name,
            summary: draft?.summary ?? fallbackSummary,
            markdownBody: draft?.markdownBody,
            metrics: draft?.metrics ?? [],
            highlights: draft?.highlights ?? [],
            actionUrl: draft?.actionUrl,
            actionLabel: draft?.actionLabel,
            sourceKind: .monitor,
            sourceName: job.name,
            jobId: job.id,
            spaceId: job.spaceID,
            sessionId: sessionID,
            runId: runID,
            createdAt: timestamp
        ))
        await hub.broadcastBriefingsChanged(briefingID: saved.id)
    }
}
