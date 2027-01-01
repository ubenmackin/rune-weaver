// Rune Weaver Dashboard — Work → Schedules → Waiting tab for async wait-for-reply workflows.

import { useCallback, useEffect, useState } from "react";
import { ApiError, cancelWait, deleteWait, listWaits, type WaitCondition } from "../api";
import { useSharedWebSocket, type WSIncomingFrame } from "../hooks/useSharedWebSocket";
import { formatRelativeAgo, formatRelativeIn } from "../relativeTime";
import { ChatIcon, TrashIcon } from "./icons";

interface WaitsSectionProps {
  onCountChange?: (activeCount: number) => void;
  onOpenSession?: (sessionId: string) => void;
}

const CHANNEL_LABELS: Record<WaitCondition["channel"], string> = {
  email: "Email",
  messages: "Messages",
  any: "Email or Messages",
};

const STATUS_LABELS: Record<WaitCondition["status"], string> = {
  waiting: "Waiting",
  replied: "Replied",
  timed_out: "Timed Out",
  cancelled: "Cancelled",
};

export default function WaitsSection({ onCountChange, onOpenSession }: WaitsSectionProps) {
  const [waits, setWaits] = useState<WaitCondition[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [showResolved, setShowResolved] = useState(false);
  const [busyId, setBusyId] = useState<string | null>(null);

  const refresh = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const response = await listWaits(true);
      const list = response.waits ?? [];
      setWaits(list);
      onCountChange?.(list.filter((w) => w.status === "waiting").length);
    } catch (failure) {
      setError(failure instanceof ApiError ? failure.message : "Failed to load waits.");
    } finally {
      setLoading(false);
    }
  }, [onCountChange]);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  const handleWSFrame = useCallback(
    (frame: WSIncomingFrame) => {
      const type = (frame as { type?: string }).type;
      if (type === "waits_changed") {
        void refresh();
      }
    },
    [refresh],
  );

  useSharedWebSocket(handleWSFrame, undefined, () => void refresh());

  async function handleCancel(id: string) {
    setBusyId(id);
    setError(null);
    try {
      await cancelWait(id);
      await refresh();
    } catch (failure) {
      setError(failure instanceof ApiError ? failure.message : "Failed to cancel wait.");
    } finally {
      setBusyId(null);
    }
  }

  async function handleDelete(id: string) {
    setBusyId(id);
    setError(null);
    try {
      await deleteWait(id);
      await refresh();
    } catch (failure) {
      setError(failure instanceof ApiError ? failure.message : "Failed to delete wait.");
    } finally {
      setBusyId(null);
    }
  }

  const active = waits.filter((w) => w.status === "waiting");
  const resolved = waits.filter((w) => w.status !== "waiting");

  function renderCard(wait: WaitCondition) {
    const isBusy = busyId === wait.id;
    const deadlineMs = new Date(wait.expiresAt).getTime();
    const matchers: string[] = [];
    if (wait.expectedSender) matchers.push(`From: ${wait.expectedSender}`);
    if (wait.subjectOrKeyword) matchers.push(`Contains: ${wait.subjectOrKeyword}`);
    if (wait.chatId) matchers.push(`Chat: ${wait.chatId}`);

    return (
      <article key={wait.id} className="wait-card">
        <div className="wait-card-head">
          <div className="wait-card-title-row">
            <h3 className="wait-card-title">{wait.title}</h3>
            <span className={`wait-status-badge status-${wait.status}`}>
              {STATUS_LABELS[wait.status]}
            </span>
            <span className="wait-status-badge">{CHANNEL_LABELS[wait.channel]}</span>
          </div>
          <div className="wait-card-actions">
            {wait.originSessionId && onOpenSession ? (
              <button
                type="button"
                className="btn"
                onClick={() => onOpenSession(wait.originSessionId as string)}
                aria-label={`Open chat for ${wait.title}`}
              >
                <ChatIcon size={13} />
                <span>Thread</span>
              </button>
            ) : null}
            {wait.status === "waiting" ? (
              <button
                type="button"
                className="btn"
                onClick={() => void handleCancel(wait.id)}
                disabled={isBusy}
                aria-label={`Cancel wait ${wait.title}`}
              >
                {isBusy ? "Cancelling…" : "Cancel"}
              </button>
            ) : (
              <button
                type="button"
                className="btn danger-ghost"
                onClick={() => void handleDelete(wait.id)}
                disabled={isBusy}
                aria-label={`Delete wait ${wait.title}`}
              >
                <TrashIcon size={13} />
              </button>
            )}
          </div>
        </div>

        <div className="wait-card-details">
          {matchers.length > 0 ? <span>{matchers.join(" · ")}</span> : null}
          {wait.status === "waiting" && Number.isFinite(deadlineMs) ? (
            <span>
              {deadlineMs > Date.now()
                ? `Deadline ${formatRelativeIn(deadlineMs - Date.now())}`
                : "Deadline reached"}
            </span>
          ) : wait.resolvedAt ? (
            <span>Resolved {formatRelativeAgo(Date.now() - new Date(wait.resolvedAt).getTime())}</span>
          ) : null}
        </div>

        <p className="wait-card-prompt">{wait.matchedSummary || wait.resumePrompt}</p>
      </article>
    );
  }

  return (
    <div
      className="waits-section"
      role="tabpanel"
      id="panel-waits"
      aria-labelledby="schedules-tab-waits"
    >
      {error ? <div className="notice-banner error">{error}</div> : null}

      {loading && waits.length === 0 ? (
        <p className="muted">Loading waiting workflows…</p>
      ) : active.length === 0 ? (
        <div className="empty-state-box">
          <h3>Nothing waiting for a reply</h3>
          <p className="muted">
            Ask the agent in chat to wait for an email or text reply with a deadline, and it will
            pause here and resume automatically when the reply arrives.
          </p>
        </div>
      ) : (
        <div className="waits-list">{active.map(renderCard)}</div>
      )}

      {resolved.length > 0 ? (
        <>
          <button
            type="button"
            className="btn-link waits-history-toggle"
            onClick={() => setShowResolved((prev) => !prev)}
          >
            {showResolved ? "Hide resolved waits" : `Show resolved waits (${resolved.length})`}
          </button>
          {showResolved ? <div className="waits-list">{resolved.map(renderCard)}</div> : null}
        </>
      ) : null}
    </div>
  );
}
