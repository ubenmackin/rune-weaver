// Rune Weaver Dashboard — Recent Reports (Run Digests).

import { useCallback, useEffect, useState } from "react";
import {
  formatRunDuration,
  listJobs,
  parseRunTimestamp,
  type RunLogEntry,
} from "../../api";
import { getSharedRecentRuns, getSharedRunTitle } from "./sharedRuns";
import { formatRelativeAgo } from "../../relativeTime";
import { useSharedWebSocket, type WSIncomingFrame } from "../../hooks/useSharedWebSocket";
import {
  CheckIcon,
  ChevronRightIcon,
  ClockIcon,
  CloseIcon,
  EyeIcon,
  FanOutIcon,
  MessageSquareIcon,
  RunsIcon,
  SearchIcon,
  TargetIcon,
} from "../icons";

export type ReportRunKind =
  | "goal"
  | "schedule"
  | "monitor"
  | "monitor_unchanged"
  | "heartbeat"
  | "heartbeat_ok"
  | "webhook"
  | "wait_resume"
  | "index"
  | "fanout"
  | "fanout_worker"
  | "chat";

export interface ReportRunKindInfo {
  kind: ReportRunKind;
  label: string;
  className: string;
}

function stripMarkdownForSnippet(text: string): string {
  return text
    .replace(/```[\s\S]*?```/g, " ")
    .replace(/`([^`]+)`/g, "$1")
    .replace(/\[([^\]]+)\]\([^)]+\)/g, "$1")
    .replace(/^#{1,6}\s+/gm, "")
    .replace(/(\*\*|__)(.*?)\1/g, "$2")
    .replace(/(\*|_)(.*?)\1/g, "$2")
    .replace(/\s+/g, " ")
    .trim();
}

export function getReportRunKind(run: RunLogEntry): ReportRunKindInfo {
  if (run.goalId || run.kind === "goal") {
    return { kind: "goal", label: "Goal", className: "kind-goal" };
  }
  if (run.kind === "monitor_unchanged") {
    return { kind: "monitor_unchanged", label: "Monitor · Quiet", className: "kind-index" };
  }
  if (run.kind === "monitor") {
    return { kind: "monitor", label: "Monitor", className: "kind-schedule" };
  }
  if (run.kind === "heartbeat_ok") {
    return { kind: "heartbeat_ok", label: "Heartbeat · Clear", className: "kind-index" };
  }
  if (run.kind === "heartbeat") {
    return { kind: "heartbeat", label: "Heartbeat", className: "kind-goal" };
  }
  if (run.kind === "webhook") {
    return { kind: "webhook", label: "Webhook", className: "kind-schedule" };
  }
  if (run.kind === "wait_resume") {
    const isTimeout = (run.message ?? "").toLowerCase().includes("timed out");
    return {
      kind: "wait_resume",
      label: isTimeout ? "Timeout" : "Reply",
      className: isTimeout ? "kind-goal" : "kind-schedule",
    };
  }
  if (run.jobID || run.kind === "scheduler") {
    return { kind: "schedule", label: "Scheduled", className: "kind-schedule" };
  }
  if (run.kind === "index") {
    return { kind: "index", label: "Index", className: "kind-index" };
  }
  if (run.kind === "fanout") {
    return { kind: "fanout", label: "Fan-out", className: "kind-fanout" };
  }
  if (run.kind === "fanout_worker") {
    return { kind: "fanout_worker", label: "Worker", className: "kind-worker" };
  }
  return { kind: "chat", label: "Chat", className: "kind-chat" };
}

function renderReportKindIcon(kind: ReportRunKind) {
  switch (kind) {
    case "goal":
      return <TargetIcon size={11} />;
    case "schedule":
    case "monitor":
    case "monitor_unchanged":
    case "heartbeat":
    case "heartbeat_ok":
    case "webhook":
    case "wait_resume":
      return <ClockIcon size={11} />;
    case "index":
      return <SearchIcon size={11} />;
    case "fanout":
    case "fanout_worker":
      return <FanOutIcon size={11} />;
    case "chat":
    default:
      return <MessageSquareIcon size={11} />;
  }
}

interface RecentReportsProps {
  onOpenRuns?: () => void;
  onInspectRun?: (run: RunLogEntry) => void;
  onOpenSession?: (sessionId: string) => void;
}

export default function RecentReports({
  onOpenRuns,
  onInspectRun,
  onOpenSession,
}: RecentReportsProps) {
  const [reports, setReports] = useState<RunLogEntry[]>([]);
  const [jobNamesByID, setJobNamesByID] = useState<Record<string, string>>({});
  const [reportFilter, setReportFilter] = useState<"notable" | "all">("notable");
  const [error, setError] = useState<string | null>(null);
  // True only for the initial load so co-mounted widgets show a spinner instead of flashing their
  // empty state before the shared fetch settles.
  const [isLoading, setIsLoading] = useState(true);

  const refreshJobNames = useCallback(async () => {
    try {
      const res = await listJobs();
      const map: Record<string, string> = {};
      for (const job of res?.jobs ?? []) {
        if (job?.id && job?.name) map[job.id] = job.name;
      }
      setJobNamesByID(map);
    } catch {
      // Best-effort name lookup; falls back to run title when unavailable.
    }
  }, []);

  useEffect(() => {
    void refreshJobNames();
  }, [refreshJobNames]);

  // Periodic tick for live relative time formatting ("just now" -> "1m ago")
  const [, setTick] = useState(0);
  useEffect(() => {
    const timer = setInterval(() => {
      setTick((t) => t + 1);
    }, 10000);
    return () => clearInterval(timer);
  }, []);

  const fetchReports = useCallback(async (forceRefresh = false) => {
    try {
      setError(null);
      // Shared single-flight fetch: concurrent dashboard widgets collapse onto one `GET /runs`
      // sized for the hungriest caller, then slice locally.
      const runs = await getSharedRecentRuns(25, { forceRefresh });
      // Filter to terminal / completed runs (non-running, non-parked)
      const completed = (runs || []).filter(
        (r) =>
          r.status !== "running" &&
          r.status !== "awaiting_approval" &&
          (r.status === "ok" ||
            r.status === "completed" ||
            r.status === "error" ||
            r.status === "budget_exceeded" ||
            r.status === "cancelled" ||
            r.status === "skipped" ||
            r.status === "interrupted"),
      );
      setReports(completed);
    } catch (err) {
      // Surface fetch failures in the banner above: without this the
      // `{error && banner}` outlet stays dead and failures only reach the log.
      setError(
        err instanceof Error && err.message
          ? `Failed to load recent reports: ${err.message}`
          : "Failed to load recent reports.",
      );
      console.warn("Failed to fetch recent reports:", err);
    } finally {
      // Settle loading on success and failure alike so a failed first load
      // falls through to the empty state instead of spinning forever.
      setIsLoading(false);
    }
  }, []);

  useEffect(() => {
    fetchReports();
  }, [fetchReports]);

  // Periodic heartbeat polling ensures recent reports are kept fresh even if a
  // WebSocket frame was delayed, dropped, or missed during network reconnection.
  useEffect(() => {
    const interval = setInterval(() => {
      fetchReports();
    }, 8000);
    return () => clearInterval(interval);
  }, [fetchReports]);

  const handleWSFrame = useCallback(
    (frame: WSIncomingFrame) => {
      const frameType = (frame as { type?: string }).type;
      if (frameType === "run_started" || frameType === "run_completed") {
        // Lifecycle frames carry no payload, so force past the shared
        // freshness window: a newly settled run must appear now, not when the
        // TTL lapses.
        fetchReports(true);
      } else if (frameType === "scheduler_jobs_changed") {
        void refreshJobNames();
      }
    },
    [fetchReports, refreshJobNames],
  );

  const handleSocketOpen = useCallback(() => {
    fetchReports(true);
  }, [fetchReports]);

  useSharedWebSocket(handleWSFrame, undefined, handleSocketOpen);

  // Tab visibility resync ensures returning to the tab immediately refreshes
  useEffect(() => {
    function handleVisibility() {
      if (document.visibilityState === "visible") {
        fetchReports(true);
      }
    }
    document.addEventListener("visibilitychange", handleVisibility);
    return () => document.removeEventListener("visibilitychange", handleVisibility);
  }, [fetchReports]);

  // Prefer the human-readable job name for scheduled runs so raw multi-paragraph prompts never
  // flood the dashboard card; fall back to the shared title helper otherwise.
  function getReportTitle(run: RunLogEntry): string {
    if (run.jobID && jobNamesByID[run.jobID]) {
      return jobNamesByID[run.jobID];
    }
    return getSharedRunTitle(run);
  }

  const isRoutineQuietRun = (r: RunLogEntry) =>
    r.kind === "index" ||
    r.kind === "monitor_unchanged" ||
    r.kind === "heartbeat_ok" ||
    r.kind === "heartbeat";
  const nonIndexReports = reports.filter((r) => !isRoutineQuietRun(r));
  const hasRoutineRuns = reports.length !== nonIndexReports.length;
  const visiblePool = reportFilter === "all" ? reports : nonIndexReports;
  const visibleReports = visiblePool.slice(0, 5);

  return (
    <section className="dashboard-section recent-reports-section" aria-label="Recent reports">
      <div className="dashboard-section-header">
        <div className="dashboard-section-title-wrap">
          <RunsIcon size={18} className="dashboard-section-icon accent-purple" />
          <h2 className="dashboard-section-title">Recent Reports</h2>
          {visibleReports.length > 0 ? (
            <span className="dashboard-count-badge">{visibleReports.length}</span>
          ) : null}
        </div>
        <div className="reports-header-actions">
          {hasRoutineRuns ? (
            <div className="segmented-toggle" role="tablist" aria-label="Filter recent reports">
              <button
                type="button"
                role="tab"
                aria-selected={reportFilter === "notable"}
                className={`segmented-toggle-btn${reportFilter === "notable" ? " active" : ""}`}
                onClick={() => setReportFilter("notable")}
              >
                Notable ({nonIndexReports.length})
              </button>
              <button
                type="button"
                role="tab"
                aria-selected={reportFilter === "all"}
                className={`segmented-toggle-btn${reportFilter === "all" ? " active" : ""}`}
                onClick={() => setReportFilter("all")}
              >
                All ({reports.length})
              </button>
            </div>
          ) : null}
          <button
            type="button"
            className="btn-link view-all-link"
            onClick={() => onOpenRuns?.()}
          >
            <span>View All</span>
            <ChevronRightIcon size={13} />
          </button>
        </div>
      </div>

      {error && <div className="notice-banner error">{error}</div>}

      {isLoading ? (
        <div className="section-loading">
          <div className="spinner" />
          <p>Loading recent reports…</p>
        </div>
      ) : visibleReports.length === 0 ? (
        <div className="dashboard-empty-card empty-reports-card">
          <p className="empty-reports-desc">
            {hasRoutineRuns && reportFilter === "notable"
              ? "No notable reports yet. Switch to All to inspect routine and heartbeat runs."
              : "No completed runs recorded yet. Automated and chat runs will report outcomes here."}
          </p>
        </div>
      ) : (
        <div className="recent-reports-list">
          {visibleReports.map((report) => {
            const isOk = report.status === "ok" || report.status === "completed";
            const isBudgetExceeded = report.status === "budget_exceeded";
            const isCancelled = report.status === "cancelled";
            const isSkipped = report.status === "skipped";
            const isInterrupted = report.status === "interrupted";
            const date = parseRunTimestamp(report.timestamp);
            const timeAgo = formatRelativeAgo(Date.now() - date.getTime());
            const kindInfo = getReportRunKind(report);

            const outcomeBadgeClass = isOk
              ? "ok"
              : isBudgetExceeded
              ? "budget-exceeded"
              : isCancelled || isSkipped || isInterrupted
              ? "skipped"
              : "error";

            const cardClass = isOk
              ? "status-ok"
              : isBudgetExceeded
              ? "status-budget-exceeded"
              : isCancelled || isSkipped || isInterrupted
              ? "status-skipped"
              : "status-error";

            const outcomeLabel = isOk
              ? "OK"
              : isBudgetExceeded
              ? "BUDGET EXCEEDED"
              : isCancelled
              ? "CANCELLED"
              : isSkipped
              ? "SKIPPED"
              : isInterrupted
              ? "INTERRUPTED"
              : "FAILED";

            return (
              <article key={report.id} className={`report-card ${cardClass}`}>
                <div className="report-card-top">
                  <div className="report-status-badge-row">
                    <span className={`badge report-outcome-badge ${outcomeBadgeClass}`}>
                      {isOk ? (
                        <CheckIcon size={12} />
                      ) : isBudgetExceeded || isSkipped ? (
                        <ClockIcon size={12} />
                      ) : (
                        <CloseIcon size={12} />
                      )}
                      <span>{outcomeLabel}</span>
                    </span>
                    <span
                      className={`badge report-kind-badge ${kindInfo.className}`}
                      data-testid="report-kind-badge"
                    >
                      {renderReportKindIcon(kindInfo.kind)}
                      <span>{kindInfo.label}</span>
                    </span>
                    <span className="report-time text-xs muted">{timeAgo}</span>
                  </div>

                  <div className="report-card-metrics text-xs muted">
                    {report.durationMs != null && (
                      <span className="report-metric">{formatRunDuration(report.durationMs)}</span>
                    )}
                    {report.durationMs != null && report.totalTokens != null && report.totalTokens > 0 && (
                      <span className="report-metric-sep" aria-hidden="true">•</span>
                    )}
                    {report.totalTokens != null && report.totalTokens > 0 && (
                      <span className="report-metric">{report.totalTokens.toLocaleString()} tokens</span>
                    )}
                  </div>
                </div>

                <h3 className="report-card-title">{getReportTitle(report)}</h3>

                {report.response && (() => {
                  const snippet = stripMarkdownForSnippet(report.response);
                  if (!snippet) return null;
                  return (
                    <p className="report-card-snippet">
                      {snippet.slice(0, 140)}
                      {snippet.length > 140 ? "…" : ""}
                    </p>
                  );
                })()}

                <div className="report-card-footer">
                  <button
                    type="button"
                    className="btn-link inspect-report-link text-xs"
                    onClick={() => onInspectRun?.(report)}
                  >
                    <EyeIcon size={12} />
                    <span>Inspect Run</span>
                  </button>

                  {/* Run kinds with a live chat thread: chat, scheduler, goal, fanout, and
                      fanout_worker sessions all carry a sessionID (matching the sidebar's
                      background-session support); index runs have no chat thread. */}
                  {report.sessionID &&
                    report.sessionID.trim() &&
                    report.kind !== "index" && (
                      <button
                        type="button"
                        className="btn-link open-session-link text-xs"
                        onClick={() => onOpenSession?.(report.sessionID!)}
                      >
                        <MessageSquareIcon size={12} />
                        <span>Thread</span>
                      </button>
                    )}
                </div>
              </article>
            );
          })}
        </div>
      )}
    </section>
  );
}
