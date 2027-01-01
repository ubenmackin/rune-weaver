// Rune Weaver Dashboard — Briefings & Alerts history modal (read/dismissed archive).

import { useEffect, useState } from "react";
import {
  listBriefings,
  parseRunTimestamp,
  type BriefingItem,
} from "../../api";
import { formatRelativeAgo } from "../../relativeTime";
import Modal from "../Modal";
import MarkdownText from "../MarkdownText";
import { CloseIcon, MessageSquareIcon } from "../icons";

interface BriefingsHistoryModalProps {
  onClose: () => void;
  onOpenSession?: (sessionId: string) => void;
  onOpenSpace?: (spaceId: string) => void;
}

export default function BriefingsHistoryModal({
  onClose,
  onOpenSession,
  onOpenSpace,
}: BriefingsHistoryModalProps) {
  const [items, setItems] = useState<BriefingItem[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    listBriefings({ status: "all", limit: 40 })
      .then((res) => {
        if (cancelled) return;
        setItems(res.briefings ?? []);
      })
      .catch((err) => {
        if (cancelled) return;
        setError(err instanceof Error ? err.message : "Failed to load briefing history.");
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, []);

  return (
    <Modal label="Briefings History" onClose={onClose}>
      <div className="modal-header">
        <h2>Briefings History</h2>
        <button
          type="button"
          className="modal-close-btn"
          onClick={onClose}
          aria-label="Close Briefings History"
        >
          <CloseIcon size={16} />
        </button>
      </div>
      <div className="modal-body briefings-history-body">
        {error ? <div className="notice-banner error">{error}</div> : null}
        {loading ? (
          <div className="section-loading">
            <div className="spinner" />
            <p>Loading briefings…</p>
          </div>
        ) : items.length === 0 ? (
          <p className="muted text-xs">No briefings recorded yet.</p>
        ) : (
          <div className="briefings-history-list">
            {items.map((item) => {
              const created = parseRunTimestamp(item.createdAt);
              const timeAgo = formatRelativeAgo(Date.now() - created.getTime());
              return (
                <article
                  key={item.id}
                  className={`briefing-history-row${item.dismissedAt ? " is-dismissed" : ""}`}
                >
                  <div className="briefing-card-top">
                    <div className="briefing-badge-row">
                      <span className={`badge briefing-kind-badge kind-${item.kind}`}>
                        {item.kind}
                      </span>
                      <span className="badge briefing-source-badge">
                        {item.sourceName}
                      </span>
                      {item.dismissedAt ? (
                        <span className="badge briefing-read-badge">Read</span>
                      ) : (
                        <span className="badge briefing-unread-badge">Unread</span>
                      )}
                    </div>
                    <span className="text-xs muted">{timeAgo}</span>
                  </div>
                  <h4 className="briefing-card-title">{item.title}</h4>
                  <p className="briefing-card-summary">{item.summary}</p>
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
                      {item.sessionId ? (
                        <button
                          type="button"
                          className="btn-link text-xs"
                          onClick={() => {
                            onClose();
                            onOpenSession?.(item.sessionId!);
                          }}
                        >
                          <MessageSquareIcon size={12} />
                          <span>Thread</span>
                        </button>
                      ) : null}
                      {item.spaceId ? (
                        <button
                          type="button"
                          className="btn-link text-xs"
                          onClick={() => {
                            onClose();
                            onOpenSpace?.(item.spaceId!);
                          }}
                        >
                          <span>Open Space</span>
                        </button>
                      ) : null}
                    </div>
                  </div>
                </article>
              );
            })}
          </div>
        )}
      </div>
    </Modal>
  );
}
