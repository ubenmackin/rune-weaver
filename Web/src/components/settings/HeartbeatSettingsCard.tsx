// Rune Weaver Dashboard — Opt-in Proactive Heartbeat settings card inside Settings → Engine.

import { useCallback, useEffect, useState } from "react";
import {
  getHeartbeatStatus,
  HEARTBEAT_INTERVAL_MAX_MINUTES,
  HEARTBEAT_INTERVAL_MIN_MINUTES,
  HEARTBEAT_MAX_CHECKLIST_CHARS,
  runHeartbeatNow,
  type HeartbeatStatusSnapshot,
} from "../../api";
import { formatRelativeAgo } from "../../relativeTime";

export interface HeartbeatSettingsCardProps {
  enabled: boolean;
  setEnabled: (val: boolean) => void;
  intervalMinutes: number | string;
  setIntervalMinutes: (val: number | string) => void;
  quietHoursStart: string;
  setQuietHoursStart: (val: string) => void;
  quietHoursEnd: string;
  setQuietHoursEnd: (val: string) => void;
  checklist: string;
  setChecklist: (val: string) => void;
}

function formatHeartbeatOutcome(status: HeartbeatStatusSnapshot | null): string {
  if (!status) return "Status unavailable";
  if (!status.enabled) return "Off (fail-closed default)";
  if (status.inQuietHours) return `Quiet hours until ${status.quietHoursEnd}`;
  if (!status.lastBeatAt) return `Active · every ${status.intervalMinutes}m (no checks yet)`;
  const ago = formatRelativeAgo(Date.now() - new Date(status.lastBeatAt).getTime());
  const outcomeLabel =
    status.lastOutcome === "quiet_no_signals"
      ? "All quiet (0 tokens)"
      : status.lastOutcome === "clear"
        ? "Clear"
        : status.lastOutcome === "alerted"
          ? "Alerted"
          : status.lastOutcome === "error"
            ? "Error"
            : "Checked";
  return `Last beat ${ago} · ${outcomeLabel}`;
}

export function HeartbeatSettingsCard({
  enabled,
  setEnabled,
  intervalMinutes,
  setIntervalMinutes,
  quietHoursStart,
  setQuietHoursStart,
  quietHoursEnd,
  setQuietHoursEnd,
  checklist,
  setChecklist,
}: HeartbeatSettingsCardProps) {
  const [status, setStatus] = useState<HeartbeatStatusSnapshot | null>(null);
  const [running, setRunning] = useState(false);
  const [runError, setRunError] = useState<string | null>(null);

  const loadStatus = useCallback(async () => {
    try {
      const next = await getHeartbeatStatus();
      setStatus(next);
    } catch {
      // Status readout is best-effort; form editing still works offline.
    }
  }, []);

  useEffect(() => {
    void loadStatus();
  }, [loadStatus]);

  async function handleRunNow() {
    if (running) return;
    setRunning(true);
    setRunError(null);
    try {
      const next = await runHeartbeatNow();
      setStatus(next);
    } catch (err) {
      setRunError(
        err instanceof Error && err.message ? err.message : "Failed to run heartbeat.",
      );
    } finally {
      setRunning(false);
    }
  }

  return (
    <div data-testid="heartbeat-pane" className="engine-proactive-pane">
      <div className="settings-section-title-group">
        <h3>Proactive Heartbeat</h3>
        <p className="settings-section-hint">
          Opt-in periodic radar with a deterministic 0-token pre-check. Skips the LLM when no signals or checklist exist. Applies live with no restart.
        </p>
      </div>

      <div className="form-row settings-stack-gap">
        <div className="form-group flex-1">
          <label className="checkbox-label" htmlFor="heartbeat-enabled">
            <input
              id="heartbeat-enabled"
              data-testid="heartbeat-enabled-toggle"
              type="checkbox"
              checked={enabled}
              onChange={(e) => setEnabled(e.target.checked)}
            />
            <span>Enable Proactive Heartbeat</span>
          </label>
          <p className="settings-field-hint" data-testid="heartbeat-status-line">
            {formatHeartbeatOutcome(status)}
          </p>
        </div>
        <div className="form-group">
          <button
            type="button"
            className="btn"
            data-testid="heartbeat-run-now-btn"
            disabled={running}
            onClick={() => void handleRunNow()}
          >
            {running ? "Running…" : "Run Heartbeat Now"}
          </button>
        </div>
      </div>

      {runError ? (
        <p className="pulse-error text-xs" role="alert">
          {runError}
        </p>
      ) : null}

      <div className="form-row settings-stack-gap">
        <div className="form-group flex-1">
          <label htmlFor="heartbeat-interval">Interval (minutes)</label>
          <input
            id="heartbeat-interval"
            type="number"
            className="input-field"
            min={HEARTBEAT_INTERVAL_MIN_MINUTES}
            max={HEARTBEAT_INTERVAL_MAX_MINUTES}
            step={1}
            value={intervalMinutes}
            onChange={(e) => setIntervalMinutes(e.target.value)}
          />
          <p className="settings-field-hint">
            Range: {HEARTBEAT_INTERVAL_MIN_MINUTES}–{HEARTBEAT_INTERVAL_MAX_MINUTES} minutes. Default is 30.
          </p>
        </div>
        <div className="form-group flex-1">
          <label htmlFor="heartbeat-quiet-start">Quiet Hours Start</label>
          <input
            id="heartbeat-quiet-start"
            type="time"
            className="input-field"
            value={quietHoursStart}
            onChange={(e) => setQuietHoursStart(e.target.value)}
          />
        </div>
        <div className="form-group flex-1">
          <label htmlFor="heartbeat-quiet-end">Quiet Hours End</label>
          <input
            id="heartbeat-quiet-end"
            type="time"
            className="input-field"
            value={quietHoursEnd}
            onChange={(e) => setQuietHoursEnd(e.target.value)}
          />
        </div>
      </div>

      <div className="form-row settings-stack-gap">
        <div className="form-group flex-1">
          <label htmlFor="heartbeat-checklist">Optional Focus Checklist</label>
          <textarea
            id="heartbeat-checklist"
            className="input-field"
            rows={2}
            maxLength={HEARTBEAT_MAX_CHECKLIST_CHARS}
            placeholder="Optional notes the agent should double-check during active heartbeats..."
            value={checklist}
            onChange={(e) => setChecklist(e.target.value)}
          />
        </div>
      </div>
    </div>
  );
}

export default HeartbeatSettingsCard;
