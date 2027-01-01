// Rune Weaver Dashboard — Chronological Coming Up radar (check-ins, sends, cron, and watchers).

import { useCallback, useEffect, useState } from "react";
import {
  listJobs,
  listScheduledSends,
  listWaits,
  listWebhooks,
  runJobNow,
  type ScheduledSend,
  type SchedulerJob,
  type WaitCondition,
} from "../../api";
import { useSharedWebSocket, type WSIncomingFrame } from "../../hooks/useSharedWebSocket";
import { ChevronRightIcon, ClockIcon, PlusIcon } from "../icons";
import { buildComingUpItems } from "./comingUpHelpers";

interface UpcomingSchedulesProps {
  onOpenSchedules?: () => void;
  onJobTriggered?: () => void;
}

export default function UpcomingSchedules({
  onOpenSchedules,
  onJobTriggered,
}: UpcomingSchedulesProps) {
  const [jobs, setJobs] = useState<SchedulerJob[]>([]);
  const [sends, setSends] = useState<ScheduledSend[]>([]);
  const [waits, setWaits] = useState<WaitCondition[]>([]);
  const [armedWebhookCount, setArmedWebhookCount] = useState(0);
  const [runningJobId, setRunningJobId] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  const fetchUpcoming = useCallback(async () => {
    try {
      setError(null);
      const [jobsRes, sendsRes, hooksRes, waitsRes] = await Promise.all([
        listJobs(),
        listScheduledSends().catch(() => null),
        listWebhooks().catch(() => null),
        listWaits(false).catch(() => null),
      ]);
      setJobs(jobsRes?.jobs ?? []);
      setSends(sendsRes?.sends ?? []);
      setWaits(waitsRes?.waits ?? []);
      setArmedWebhookCount(
        (hooksRes?.webhooks ?? []).filter((hook) => hook.enabled).length,
      );
    } catch (err) {
      console.warn("Failed to fetch scheduled items:", err);
    }
  }, []);

  useEffect(() => {
    void fetchUpcoming();
  }, [fetchUpcoming]);

  const handleWSFrame = useCallback(
    (frame: WSIncomingFrame) => {
      const frameType = (frame as { type?: string }).type;
      if (
        frameType === "run_started" ||
        frameType === "run_completed" ||
        frameType === "scheduler_jobs_changed" ||
        frameType === "scheduled_sends_changed" ||
        frameType === "waits_changed" ||
        frameType === "webhooks_changed"
      ) {
        void fetchUpcoming();
      }
    },
    [fetchUpcoming],
  );

  const handleSocketOpen = useCallback(() => {
    void fetchUpcoming();
  }, [fetchUpcoming]);

  useSharedWebSocket(handleWSFrame, undefined, handleSocketOpen);

  useEffect(() => {
    function handleVisibility() {
      if (document.visibilityState === "visible") {
        void fetchUpcoming();
      }
    }
    document.addEventListener("visibilitychange", handleVisibility);
    return () => document.removeEventListener("visibilitychange", handleVisibility);
  }, [fetchUpcoming]);

  useEffect(() => {
    const interval = setInterval(() => void fetchUpcoming(), 10000);
    return () => clearInterval(interval);
  }, [fetchUpcoming]);

  async function handleRunNow(job: SchedulerJob) {
    try {
      setRunningJobId(job.id);
      await runJobNow(job.id);
      onJobTriggered?.();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to run job");
    } finally {
      setRunningJobId(null);
    }
  }

  const allItems = buildComingUpItems(jobs, sends, new Date(), waits);
  const visibleItems = allItems.slice(0, 5);

  return (
    <section className="dashboard-section upcoming-schedules-section" aria-label="Coming up">
      <div className="dashboard-section-header">
        <div className="dashboard-section-title-wrap">
          <ClockIcon size={18} className="dashboard-section-icon accent-purple" />
          <h2 className="dashboard-section-title">Coming Up</h2>
          {allItems.length > 0 ? (
            <span className="dashboard-count-badge">{allItems.length}</span>
          ) : null}
        </div>
        <button
          type="button"
          className="btn-link view-all-link"
          onClick={() => onOpenSchedules?.()}
        >
          <span>View All</span>
          <ChevronRightIcon size={13} />
        </button>
      </div>

      {error && <div className="notice-banner error">{error}</div>}

      {visibleItems.length === 0 ? (
        <div className="dashboard-empty-card empty-schedules-card">
          <div className="empty-schedules-content">
            <h3 className="empty-schedules-title">No Active Schedules</h3>
            <p className="empty-schedules-desc">
              Create a one-off check-in or recurring schedule so nothing slips through the cracks.
            </p>
            <button
              type="button"
              className="btn new-schedule-btn"
              onClick={() => onOpenSchedules?.()}
            >
              <PlusIcon size={14} />
              <span>Add Schedule</span>
            </button>
          </div>
        </div>
      ) : (
        <div className="upcoming-schedules-list">
          {visibleItems.map((item) => {
            const job = item.job;
            const isBusy = job ? runningJobId === job.id : false;
            // A consumed one-off is never offered again, even on a stale snapshot.
            const isConsumedOneOff = Boolean(job?.runAt && job?.firedAt);

            return (
              <article key={item.id} className="schedule-cockpit-card">
                <div className="schedule-cockpit-main">
                  <div className="schedule-cockpit-title-row">
                    <span className={`schedule-dot kind-${item.kind}`} />
                    <h3 className="schedule-cockpit-title" title={item.title}>
                      {item.title}
                    </h3>
                  </div>
                  <div className="schedule-cockpit-meta">
                    <span className="schedule-cron-chip text-xs">{item.subtitle}</span>
                    <span className={`coming-up-kind-badge kind-${item.kind}`}>
                      {item.badgeLabel}
                    </span>
                  </div>
                </div>

                {job && item.kind !== "watcher" && !isConsumedOneOff ? (
                  <div className="schedule-cockpit-actions">
                    <button
                      type="button"
                      className="btn run-now-btn"
                      onClick={() => void handleRunNow(job)}
                      disabled={isBusy}
                      aria-label={`Run schedule now: ${job.name}`}
                    >
                      <span>{isBusy ? "Starting…" : "Run Now"}</span>
                    </button>
                  </div>
                ) : null}
              </article>
            );
          })}
        </div>
      )}

      {armedWebhookCount > 0 ? (
        <div className="coming-up-footer" data-testid="coming-up-webhooks-footer">
          <span className="text-xs muted">
            {armedWebhookCount} armed webhook{armedWebhookCount === 1 ? "" : "s"}
          </span>
          <button
            type="button"
            className="btn-link text-xs"
            onClick={() => onOpenSchedules?.()}
          >
            Manage →
          </button>
        </div>
      ) : null}
    </section>
  );
}
