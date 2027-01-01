// Rune Weaver Dashboard — Inline linked schedule & monitor status card inside SpaceDetailView.

import { useState } from "react";
import { parseRunTimestamp, runJobNow, type SpaceLinkedJob } from "../api";
import { formatRelativeAgo } from "../relativeTime";

interface SpaceMonitorCardProps {
  job: SpaceLinkedJob;
  onRunComplete?: () => void;
}

const RECENT_CHANGE_MS = 24 * 60 * 60 * 1000;

export default function SpaceMonitorCard({
  job,
  onRunComplete,
}: SpaceMonitorCardProps) {
  const [running, setRunning] = useState(false);
  const [runError, setRunError] = useState<string | null>(null);

  async function handleRunNow() {
    if (running) return;
    try {
      setRunning(true);
      setRunError(null);
      await runJobNow(job.id);
      onRunComplete?.();
    } catch (err) {
      setRunError(err instanceof Error ? err.message : "Failed to run job.");
    } finally {
      setRunning(false);
    }
  }

  const cadenceLabel = job.firedAt
    ? "Fired"
    : job.runAt
      ? "One-Off"
      : job.schedule;

  if (!job.isMonitor) {
    return (
      <div className="space-monitor-card is-schedule">
        <div className="space-monitor-head">
          <div className="space-monitor-title-wrap">
            <span className="space-monitor-dot is-schedule" aria-hidden="true" />
            <span className="space-monitor-name">{job.name}</span>
          </div>
          <button
            type="button"
            className="run-now-btn"
            onClick={() => void handleRunNow()}
            disabled={running}
          >
            {running ? "Running…" : "Run Now"}
          </button>
        </div>
        <div className="space-monitor-meta">
          <span>{cadenceLabel}</span>
          {!job.enabled ? <span className="space-badge">Paused</span> : null}
        </div>
        {runError ? <p className="space-monitor-error">{runError}</p> : null}
      </div>
    );
  }

  const state = job.monitorState ?? null;
  const errors = state?.consecutiveErrors ?? 0;
  const unchanged = state?.consecutiveUnchanged ?? 0;
  const lastChangedDate = state?.lastChangedAt
    ? parseRunTimestamp(state.lastChangedAt)
    : null;
  const lastCheckedDate = state?.lastCheckedAt
    ? parseRunTimestamp(state.lastCheckedAt)
    : null;
  const changedRecently =
    lastChangedDate != null &&
    lastChangedDate.getTime() > 0 &&
    Date.now() - lastChangedDate.getTime() <= RECENT_CHANGE_MS &&
    errors === 0;

  const toneClass =
    errors > 0
      ? "tone-danger"
      : changedRecently
        ? "tone-positive"
        : "tone-neutral";
  const statusLabel =
    errors > 0
      ? "Error streak"
      : changedRecently
        ? "Changed recently"
        : "Watching · Quiet";

  return (
    <div className={`space-monitor-card is-monitor ${toneClass}`}>
      <div className="space-monitor-head">
        <div className="space-monitor-title-wrap">
          <span className={`badge space-monitor-badge ${toneClass}`}>
            {statusLabel}
          </span>
          <span className="space-monitor-name">{job.name}</span>
        </div>
        <button
          type="button"
          className="run-now-btn"
          onClick={() => void handleRunNow()}
          disabled={running}
        >
          {running ? "Running…" : "Run Now"}
        </button>
      </div>

      <div className="space-monitor-chips">
        <span className="space-monitor-chip">{cadenceLabel}</span>
        {lastCheckedDate && lastCheckedDate.getTime() > 0 ? (
          <span className="space-monitor-chip">
            Checked {formatRelativeAgo(Date.now() - lastCheckedDate.getTime())}
          </span>
        ) : (
          <span className="space-monitor-chip">Awaiting first check</span>
        )}
        {errors > 0 ? (
          <span className="space-monitor-chip tone-danger">
            Errors ×{errors}
          </span>
        ) : unchanged > 0 ? (
          <span className="space-monitor-chip">Unchanged ×{unchanged}</span>
        ) : null}
      </div>

      {state?.lastSummary ? (
        <p className="space-monitor-summary">{state.lastSummary}</p>
      ) : null}
      {runError ? <p className="space-monitor-error">{runError}</p> : null}
    </div>
  );
}
