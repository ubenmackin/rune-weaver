// Rune Weaver Dashboard — At-a-glance Control Strip surfacing live, planned, and armed state.

import { useCallback, useEffect, useState } from "react";
import {
  isActiveRunStatus,
  listJobs,
  listScheduledSends,
  listWaits,
  listWebhooks,
  type HealthResponse,
} from "../../api";
import { getSharedRecentRuns } from "./sharedRuns";
import { useSharedWebSocket, type WSIncomingFrame } from "../../hooks/useSharedWebSocket";
import { ClockIcon, SearchIcon } from "../icons";

interface DashboardControlStripProps {
  health: HealthResponse | null;
  unreadBriefings?: number;
  onFocusPulse?: () => void;
  onFocusBriefings?: () => void;
  onOpenRuns?: () => void;
  onOpenSchedules?: () => void;
}

interface StripCounts {
  activeTasks: number;
  subAgents: number;
  oneOffs: number;
  queuedSends: number;
  cronJobs: number;
  watchers: number;
  monitors: number;
  waits: number;
  webhooks: number;
}

const INITIAL_COUNTS: StripCounts = {
  activeTasks: 0,
  subAgents: 0,
  oneOffs: 0,
  queuedSends: 0,
  cronJobs: 0,
  watchers: 0,
  monitors: 0,
  waits: 0,
  webhooks: 0,
};

function resolvePulseLabel(health: HealthResponse | null): {
  label: string;
  tone: "green" | "yellow" | "red";
} {
  if (!health) return { label: "Checking", tone: "yellow" };
  if (health.status === "red") return { label: "Attention", tone: "red" };
  if (Array.isArray(health.degradedReasons) && health.degradedReasons.length > 0) {
    return { label: "Degraded", tone: "yellow" };
  }
  if (health.status === "green" || health.status === "ok") {
    return { label: "Operational", tone: "green" };
  }
  return { label: "Degraded", tone: "yellow" };
}

function formatPlannedSummary(counts: StripCounts): string {
  const parts: string[] = [];
  if (counts.oneOffs > 0) {
    parts.push(`${counts.oneOffs} check-in${counts.oneOffs === 1 ? "" : "s"}`);
  }
  if (counts.queuedSends > 0) {
    parts.push(`${counts.queuedSends} send${counts.queuedSends === 1 ? "" : "s"}`);
  }
  if (counts.cronJobs > 0) {
    parts.push(`${counts.cronJobs} cron`);
  }
  return parts.length > 0 ? parts.join(" · ") : "None";
}

export default function DashboardControlStrip({
  health,
  unreadBriefings = 0,
  onFocusPulse,
  onFocusBriefings,
  onOpenRuns,
  onOpenSchedules,
}: DashboardControlStripProps) {
  const [counts, setCounts] = useState<StripCounts>(INITIAL_COUNTS);

  const refreshCounts = useCallback(async (forceRefresh = false) => {
    const [runsRes, jobsRes, sendsRes, hooksRes, waitsRes] = await Promise.all([
      getSharedRecentRuns(30, { forceRefresh }).catch(() => []),
      listJobs().catch(() => null),
      listScheduledSends().catch(() => null),
      listWebhooks().catch(() => null),
      listWaits(false).catch(() => null),
    ]);

    const active = (runsRes || []).filter((r) => isActiveRunStatus(r.status));
    const subAgents = active.filter((r) => r.kind === "fanout_worker").length;
    const activeTasks = Math.max(0, active.length - subAgents);

    let oneOffs = 0;
    let cronJobs = 0;
    let watchers = 0;
    let monitors = 0;
    for (const job of jobsRes?.jobs ?? []) {
      if (!job.enabled) continue;
      if (job.runAt) {
        if (!job.firedAt) oneOffs += 1;
      } else if (job.isMonitor) {
        monitors += 1;
      } else if (job.watcherSource || job.pollAccount) {
        watchers += 1;
      } else {
        cronJobs += 1;
      }
    }

    const queuedSends = (sendsRes?.sends ?? []).filter(
      (send) => send.status === "queued" || send.status === "sending",
    ).length;

    const waits = (waitsRes?.waits ?? []).filter((wait) => wait.status === "waiting").length;
    const webhooks = (hooksRes?.webhooks ?? []).filter((hook) => hook.enabled).length;
    setCounts({ activeTasks, subAgents, oneOffs, queuedSends, cronJobs, watchers, monitors, waits, webhooks });
  }, []);

  useEffect(() => {
    void refreshCounts();
  }, [refreshCounts]);

  const handleWSFrame = useCallback(
    (frame: WSIncomingFrame) => {
      const type = (frame as { type?: string }).type;
      if (
        type === "run_started" ||
        type === "run_completed" ||
        type === "scheduler_jobs_changed" ||
        type === "scheduled_sends_changed" ||
        type === "waits_changed" ||
        type === "webhooks_changed" ||
        type === "health_updated" ||
        type === "settings_changed"
      ) {
        void refreshCounts(true);
      }
    },
    [refreshCounts],
  );

  useSharedWebSocket(handleWSFrame, undefined, () => void refreshCounts(true));

  const pulse = resolvePulseLabel(health);
  const hasLive = counts.activeTasks > 0 || counts.subAgents > 0;
  const liveLabel = hasLive
    ? [
        counts.activeTasks > 0
          ? `${counts.activeTasks} task${counts.activeTasks === 1 ? "" : "s"}`
          : null,
        counts.subAgents > 0
          ? `${counts.subAgents} sub-agent${counts.subAgents === 1 ? "" : "s"}`
          : null,
      ]
        .filter(Boolean)
        .join(" · ")
    : "All quiet";

  return (
    <div className="dashboard-control-strip" role="region" aria-label="Control strip">
      <button
        type="button"
        className="control-strip-pill"
        onClick={() => onFocusPulse?.()}
      >
        <span className={`control-strip-dot tone-${pulse.tone}`} />
        <span className="control-strip-label">Pulse:</span>
        <span className={`control-strip-value tone-${pulse.tone}`}>{pulse.label}</span>
      </button>

      {onFocusBriefings ? (
        <button
          type="button"
          className="control-strip-pill"
          onClick={onFocusBriefings}
        >
          <span
            className={`control-strip-dot ${unreadBriefings > 0 ? "tone-purple" : "tone-muted"}`}
          />
          <span className="control-strip-label">Briefings:</span>
          <span className="control-strip-value">
            {unreadBriefings > 0 ? `${unreadBriefings} unread` : "All read"}
          </span>
        </button>
      ) : null}

      <button
        type="button"
        className="control-strip-pill"
        onClick={() => onOpenRuns?.()}
      >
        <span className={`control-strip-dot ${hasLive ? "tone-purple" : "tone-muted"}`} />
        <span className="control-strip-label">Live:</span>
        <span className="control-strip-value">{liveLabel}</span>
      </button>

      <button
        type="button"
        className="control-strip-pill"
        onClick={() => onOpenSchedules?.()}
      >
        <ClockIcon size={13} className="control-strip-icon" />
        <span className="control-strip-label">Planned:</span>
        <span className="control-strip-value">{formatPlannedSummary(counts)}</span>
      </button>

      {(() => {
        const armedParts: string[] = [];
        if (counts.monitors > 0) {
          armedParts.push(`${counts.monitors} monitor${counts.monitors === 1 ? "" : "s"}`);
        }
        if (counts.watchers > 0) {
          armedParts.push(`${counts.watchers} watcher${counts.watchers === 1 ? "" : "s"}`);
        }
        if (counts.waits > 0) {
          armedParts.push(`${counts.waits} waiting`);
        }
        if (counts.webhooks > 0) {
          armedParts.push(`${counts.webhooks} webhook${counts.webhooks === 1 ? "" : "s"}`);
        }
        if (health?.heartbeat?.enabled) {
          armedParts.push(
            health.heartbeat.inQuietHours
              ? "Heartbeat: Quiet"
              : `Heartbeat ${health.heartbeat.intervalMinutes}m`,
          );
        }
        return armedParts.length > 0 ? (
          <button
            type="button"
            className="control-strip-pill"
            onClick={() => onOpenSchedules?.()}
          >
            <SearchIcon size={13} className="control-strip-icon sky" />
            <span className="control-strip-label">Armed:</span>
            <span className="control-strip-value">{armedParts.join(" · ")}</span>
          </button>
        ) : null;
      })()}
    </div>
  );
}
