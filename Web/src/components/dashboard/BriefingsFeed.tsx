// Rune Weaver Dashboard — Briefings & Alerts feed with persistent one-line quiet strip.

import { useCallback, useEffect, useState } from "react";
import {
  dismissAllBriefings,
  dismissBriefing,
  listBriefings,
  listSpaces,
  normalizeSpaceColor,
  parseRunTimestamp,
  type BriefingItem,
  type BriefingKind,
  type SpaceSummary,
} from "../../api";
import { formatRelativeAgo } from "../../relativeTime";
import { useSharedWebSocket, type WSIncomingFrame } from "../../hooks/useSharedWebSocket";
import MarkdownText from "../MarkdownText";
import BriefingsHistoryModal from "./BriefingsHistoryModal";
import { MessageSquareIcon, SparklesIcon } from "../icons";

interface BriefingsFeedProps {
  onOpenSession?: (sessionId: string) => void;
  onOpenSpace?: (spaceId: string) => void;
  onJumpToAction?: () => void;
  onUnreadCountChange?: (count: number) => void;
}

function isSafeHttpURL(url?: string | null): url is string {
  if (!url) return false;
  return /^https?:\/\//i.test(url.trim());
}

function kindLabel(kind: BriefingKind): string {
  switch (kind) {
    case "alert":
      return "Alert";
    case "digest":
      return "Digest";
    case "update":
    default:
      return "Update";
  }
}

export default function BriefingsFeed({
  onOpenSession,
  onOpenSpace,
  onJumpToAction,
  onUnreadCountChange,
}: BriefingsFeedProps) {
  const [briefings, setBriefings] = useState<BriefingItem[]>([]);
  const [unreadCount, setUnreadCount] = useState(0);
  const [spacesById, setSpacesById] = useState<Record<string, SpaceSummary>>({});
  const [busyId, setBusyId] = useState<string | null>(null);
  const [dismissingAll, setDismissingAll] = useState(false);
  const [historyOpen, setHistoryOpen] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const refreshSpaces = useCallback(async () => {
    try {
      const res = await listSpaces(true);
      const map: Record<string, SpaceSummary> = {};
      for (const space of res?.spaces ?? []) {
        map[space.id] = space;
      }
      setSpacesById(map);
    } catch {
      // Space chips are optional enrichment; briefings still render without them.
    }
  }, []);

  const fetchBriefings = useCallback(async () => {
    try {
      setError(null);
      const res = await listBriefings({ status: "unread", limit: 20 });
      const items = res?.briefings ?? [];
      const count = typeof res?.unreadCount === "number" ? res.unreadCount : items.length;
      setBriefings(items);
      setUnreadCount(count);
      onUnreadCountChange?.(count);
    } catch (err) {
      setError(
        err instanceof Error && err.message
          ? `Failed to load briefings: ${err.message}`
          : "Failed to load briefings.",
      );
    }
  }, [onUnreadCountChange]);

  useEffect(() => {
    void fetchBriefings();
    void refreshSpaces();
  }, [fetchBriefings, refreshSpaces]);

  const handleWSFrame = useCallback(
    (frame: WSIncomingFrame) => {
      const type = (frame as { type?: string }).type;
      if (type === "briefings_changed") {
        void fetchBriefings();
      } else if (type === "spaces_changed") {
        void refreshSpaces();
      }
    },
    [fetchBriefings, refreshSpaces],
  );

  useSharedWebSocket(handleWSFrame, undefined, () => {
    void fetchBriefings();
  });

  useEffect(() => {
    function handleVisibility() {
      if (document.visibilityState === "visible") {
        void fetchBriefings();
      }
    }
    document.addEventListener("visibilitychange", handleVisibility);
    return () => document.removeEventListener("visibilitychange", handleVisibility);
  }, [fetchBriefings]);

  async function handleDismiss(id: string) {
    try {
      setBusyId(id);
      setError(null);
      await dismissBriefing(id);
      setBriefings((prev) => prev.filter((item) => item.id !== id));
      setUnreadCount((prev) => {
        const next = Math.max(0, prev - 1);
        onUnreadCountChange?.(next);
        return next;
      });
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to dismiss briefing.");
    } finally {
      setBusyId(null);
    }
  }

  async function handleDismissAll() {
    try {
      setDismissingAll(true);
      setError(null);
      await dismissAllBriefings();
      setBriefings([]);
      setUnreadCount(0);
      onUnreadCountChange?.(0);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to mark briefings read.");
    } finally {
      setDismissingAll(false);
    }
  }

  const isQuiet = briefings.length === 0 && !error;

  return (
    <section
      className={`dashboard-section briefings-section${isQuiet ? " is-quiet" : " has-unread"}`}
      aria-label="Briefings and alerts"
    >
      {isQuiet ? (
        <div className="dashboard-quiet-strip briefings-quiet-strip">
          <div className="quiet-strip-left">
            <span className="briefings-quiet-icon" aria-hidden="true">
              ✦
            </span>
            <h3 className="all-clear-title">No New Briefings</h3>
            <span className="quiet-strip-sep">—</span>
            <p className="all-clear-desc">All caught up</p>
          </div>
          <button
            type="button"
            className="btn-link quiet-strip-link"
            onClick={() => setHistoryOpen(true)}
          >
            History ›
          </button>
        </div>
      ) : (
        <>
          <div className="dashboard-section-header">
            <div className="dashboard-section-title-wrap">
              <SparklesIcon size={17} className="dashboard-section-icon accent-purple" />
              <h2 className="dashboard-section-title">Briefings &amp; Alerts</h2>
              {unreadCount > 0 ? (
                <span className="dashboard-count-badge" data-testid="briefings-unread-count">
                  {unreadCount}
                </span>
              ) : null}
            </div>
            <div className="briefings-header-actions">
              <button
                type="button"
                className="btn-link text-xs"
                onClick={() => setHistoryOpen(true)}
              >
                History
              </button>
              {briefings.length > 0 ? (
                <button
                  type="button"
                  className="btn-link text-xs"
                  onClick={() => void handleDismissAll()}
                  disabled={dismissingAll}
                >
                  {dismissingAll ? "Clearing…" : "Mark all read"}
                </button>
              ) : null}
            </div>
          </div>

          {error ? <div className="notice-banner error">{error}</div> : null}

          <div className="briefings-list">
            {briefings.map((item) => {
              const created = parseRunTimestamp(item.createdAt);
              const timeAgo = formatRelativeAgo(Date.now() - created.getTime());
              const space = item.spaceId ? spacesById[item.spaceId] : undefined;
              const safeUrl = isSafeHttpURL(item.actionUrl) ? item.actionUrl.trim() : null;
              const showSummary =
                item.summary.trim().length > 0 &&
                item.summary.trim() !== item.title.trim();

              return (
                <article
                  key={item.id}
                  className={`briefing-card kind-${item.kind} severity-${item.severity}`}
                  data-testid={`briefing-card-${item.id}`}
                >
                  <div className="briefing-card-top">
                    <div className="briefing-badge-row">
                      <span className={`badge briefing-kind-badge kind-${item.kind} severity-${item.severity}`}>
                        {kindLabel(item.kind)}
                      </span>
                      <span className="badge briefing-source-badge">
                        {item.sourceKind}
                      </span>
                      {item.spaceId ? (
                        <button
                          type="button"
                          className="briefing-space-chip"
                          onClick={() => onOpenSpace?.(item.spaceId!)}
                        >
                          <span
                            className={`space-dot color-${normalizeSpaceColor(space?.colorToken)}`}
                            aria-hidden="true"
                          />
                          <span>{space?.name ?? "Space"}</span>
                        </button>
                      ) : null}
                    </div>
                    <span className="text-xs muted">{timeAgo}</span>
                  </div>

                  <h3 className="briefing-card-title">{item.title}</h3>
                  {showSummary ? (
                    <p className="briefing-card-summary">{item.summary}</p>
                  ) : null}

                  {item.metrics.length > 0 ? (
                    <div className="briefing-metrics-row">
                      {item.metrics.map((metric, idx) => (
                        <span
                          key={`${item.id}-m-${idx}`}
                          className={`briefing-metric-chip tone-${metric.tone}`}
                        >
                          <span className="briefing-metric-label">{metric.label}:</span>{" "}
                          <span className="briefing-metric-value">{metric.value}</span>
                        </span>
                      ))}
                    </div>
                  ) : null}

                  {item.highlights.length > 0 ? (
                    <div className="briefing-highlights">
                      {item.highlights.map((hl, idx) => (
                        <div key={`${item.id}-h-${idx}`} className="briefing-highlight-row">
                          <div className="briefing-highlight-main">
                            <div className="briefing-highlight-title-line">
                              <span className={`badge briefing-highlight-badge tone-${hl.tone}`}>
                                {hl.badge}
                              </span>
                              <span className="briefing-highlight-title">{hl.title}</span>
                            </div>
                            {hl.subtitle ? (
                              <p className="briefing-highlight-subtitle">{hl.subtitle}</p>
                            ) : null}
                          </div>
                          {hl.approvalId && onJumpToAction ? (
                            <button
                              type="button"
                              className="btn-link text-xs briefing-highlight-action"
                              onClick={onJumpToAction}
                            >
                              Jump to Approval ↑
                            </button>
                          ) : hl.sessionId && onOpenSession ? (
                            <button
                              type="button"
                              className="btn-link text-xs briefing-highlight-action"
                              onClick={() => onOpenSession(hl.sessionId!)}
                            >
                              Open Thread
                            </button>
                          ) : null}
                        </div>
                      ))}
                    </div>
                  ) : null}

                  {item.markdownBody ? (
                    <details className="briefing-details">
                      <summary className="briefing-details-summary">View details</summary>
                      <div className="briefing-details-body">
                        <MarkdownText text={item.markdownBody} />
                      </div>
                    </details>
                  ) : null}

                  <div className="briefing-card-footer">
                    <div className="briefing-footer-links">
                      {safeUrl ? (
                        <a
                          href={safeUrl}
                          target="_blank"
                          rel="noopener noreferrer"
                          className="btn btn-primary briefing-action-btn"
                        >
                          <span>{item.actionLabel ?? "Open Link"}</span>
                          <span aria-hidden="true">↗</span>
                        </a>
                      ) : null}
                      {item.sessionId && onOpenSession ? (
                        <button
                          type="button"
                          className="btn-link text-xs"
                          onClick={() => onOpenSession(item.sessionId!)}
                        >
                          <MessageSquareIcon size={12} />
                          <span>Thread</span>
                        </button>
                      ) : null}
                      {item.spaceId && onOpenSpace ? (
                        <button
                          type="button"
                          className="btn-link text-xs"
                          onClick={() => onOpenSpace(item.spaceId!)}
                        >
                          <span>Open Space</span>
                        </button>
                      ) : null}
                    </div>
                    <button
                      type="button"
                      className="btn briefing-dismiss-btn"
                      onClick={() => void handleDismiss(item.id)}
                      disabled={busyId === item.id}
                    >
                      {busyId === item.id ? "Dismissing…" : "Dismiss"}
                    </button>
                  </div>
                </article>
              );
            })}
          </div>
        </>
      )}

      {historyOpen ? (
        <BriefingsHistoryModal
          onClose={() => setHistoryOpen(false)}
          onOpenSession={onOpenSession}
          onOpenSpace={onOpenSpace}
        />
      ) : null}
    </section>
  );
}
