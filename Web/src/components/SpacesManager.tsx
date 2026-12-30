// Rune Weaver Dashboard — Work -> Spaces manager (list + create + detail navigation).

import { useCallback, useEffect, useState, type FormEvent } from "react";
import {
  SPACE_COLOR_OPTIONS,
  createSpace,
  listSpaces,
  normalizeSpaceColor,
  type SpaceColorToken,
  type SpaceSummary,
} from "../api";
import { useSharedWebSocket, type WSIncomingFrame } from "../hooks/useSharedWebSocket";
import SpaceDetailView from "./SpaceDetailView";
import Modal from "./Modal";
import { ChatIcon, CloseIcon, PlusIcon } from "./icons";

export interface SpacesManagerProps {
  initialSpaceId?: string | null;
  onClearInitialSpaceId?: () => void;
  onOpenSession?: (sessionId: string) => void;
  onStartChatInSpace?: (spaceId: string) => void;
  onOpenGoals?: () => void;
  onOpenSchedules?: () => void;
}

export default function SpacesManager({
  initialSpaceId,
  onClearInitialSpaceId,
  onOpenSession,
  onStartChatInSpace,
  onOpenGoals,
  onOpenSchedules,
}: SpacesManagerProps) {
  const [spaces, setSpaces] = useState<SpaceSummary[]>([]);
  const [includeArchived, setIncludeArchived] = useState(false);
  const [selectedSpaceId, setSelectedSpaceId] = useState<string | null>(initialSpaceId ?? null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [createOpen, setCreateOpen] = useState(false);
  const [newName, setNewName] = useState("");
  const [newSummary, setNewSummary] = useState("");
  const [newBrief, setNewBrief] = useState("");
  const [newColor, setNewColor] = useState<SpaceColorToken>("purple");
  const [creating, setCreating] = useState(false);

  useEffect(() => {
    if (initialSpaceId) {
      setSelectedSpaceId(initialSpaceId);
      onClearInitialSpaceId?.();
    }
  }, [initialSpaceId, onClearInitialSpaceId]);

  const fetchSpaces = useCallback(async () => {
    try {
      setError(null);
      const res = await listSpaces(includeArchived);
      setSpaces(res.spaces ?? []);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to load Spaces");
    } finally {
      setLoading(false);
    }
  }, [includeArchived]);

  useEffect(() => {
    void fetchSpaces();
  }, [fetchSpaces]);

  const handleWSFrame = useCallback(
    (frame: WSIncomingFrame) => {
      const frameType = (frame as { type?: string }).type;
      if (frameType === "spaces_changed") {
        void fetchSpaces();
      }
    },
    [fetchSpaces],
  );
  useSharedWebSocket(handleWSFrame);

  async function handleCreate(event: FormEvent) {
    event.preventDefault();
    if (!newName.trim()) return;
    try {
      setCreating(true);
      setError(null);
      const created = await createSpace({
        name: newName.trim(),
        summary: newSummary.trim(),
        brief: newBrief.trim(),
        colorToken: newColor,
      });
      setNewName("");
      setNewSummary("");
      setNewBrief("");
      setNewColor("purple");
      setCreateOpen(false);
      await fetchSpaces();
      setSelectedSpaceId(created.space.id);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to create Space");
    } finally {
      setCreating(false);
    }
  }

  if (selectedSpaceId) {
    return (
      <SpaceDetailView
        spaceId={selectedSpaceId}
        onBack={() => {
          setSelectedSpaceId(null);
          void fetchSpaces();
        }}
        onDeleted={() => {
          setSelectedSpaceId(null);
          void fetchSpaces();
        }}
        onOpenSession={onOpenSession}
        onStartChatInSpace={onStartChatInSpace}
        onOpenGoals={onOpenGoals}
        onOpenSchedules={onOpenSchedules}
      />
    );
  }

  return (
    <div className="spaces-page">
      <div className="spaces-header">
        <div>
          <h1>Spaces</h1>
          <p className="spaces-header-subtitle">
            Organize project briefs, checklists, linked chats, goals, and scheduled check-ins together.
          </p>
        </div>
        <div className="spaces-toolbar">
          <div className="segmented-toggle" role="tablist" aria-label="Space status filter">
            <button
              type="button"
              role="tab"
              aria-selected={!includeArchived}
              className={`segmented-toggle-btn${!includeArchived ? " active" : ""}`}
              onClick={() => setIncludeArchived(false)}
            >
              Active
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={includeArchived}
              className={`segmented-toggle-btn${includeArchived ? " active" : ""}`}
              onClick={() => setIncludeArchived(true)}
            >
              All
            </button>
          </div>
          <button type="button" className="primary" onClick={() => setCreateOpen(true)}>
            <PlusIcon size={14} />
            <span>New Space</span>
          </button>
        </div>
      </div>

      {error ? <div className="notice-banner error">{error}</div> : null}

      {loading && spaces.length === 0 ? (
        <p className="muted">Loading Spaces…</p>
      ) : spaces.length === 0 ? (
        <div className="dashboard-empty-card empty-goals-card compact-empty">
          <div className="empty-goals-content">
            <h3 className="empty-goals-title">No Spaces Yet</h3>
            <p className="empty-goals-desc">
              Create a Space for an ongoing project, trip, or topic so related chats, checklists, and check-ins stay in one place.
            </p>
            <button type="button" className="btn" onClick={() => setCreateOpen(true)}>
              <PlusIcon size={14} />
              <span>Create Space</span>
            </button>
          </div>
        </div>
      ) : (
        <div className="spaces-grid">
          {spaces.map((space) => {
            const color = normalizeSpaceColor(space.colorToken);
            const pct =
              space.checklistTotal > 0
                ? Math.round((space.checklistDone / space.checklistTotal) * 100)
                : 0;
            return (
              <article key={space.id} className="space-card">
                <div className="space-card-head">
                  <span className={`space-dot color-${color}`} aria-hidden="true" />
                  <h2 className="space-card-title" onClick={() => setSelectedSpaceId(space.id)}>
                    {space.name}
                  </h2>
                  {space.status === "archived" ? <span className="space-badge">Archived</span> : null}
                </div>
                {space.summary ? <p className="space-card-summary">{space.summary}</p> : null}
                {space.checklistTotal > 0 ? (
                  <div className="goal-progress-wrap">
                    <div className="goal-progress-labels">
                      <span className="step-counts-text">
                        {space.checklistDone}/{space.checklistTotal} checklist
                      </span>
                      <span className="percent-text">{pct}%</span>
                    </div>
                    <div className="progress-track" role="progressbar" aria-valuenow={pct} aria-valuemin={0} aria-valuemax={100}>
                      <div className="progress-fill" style={{ width: `${pct}%` }} />
                    </div>
                  </div>
                ) : null}
                <div className="space-card-meta">
                  <span>{space.sessionCount} chats</span>
                  <span>· {space.goalCount} goals</span>
                  <span>· {space.jobCount} schedules</span>
                </div>
                <div className="space-card-footer">
                  <button type="button" className="btn-link" onClick={() => setSelectedSpaceId(space.id)}>
                    Open Space
                  </button>
                  {onStartChatInSpace ? (
                    <button type="button" className="btn" onClick={() => onStartChatInSpace(space.id)}>
                      <ChatIcon size={13} />
                      <span>New Chat</span>
                    </button>
                  ) : null}
                </div>
              </article>
            );
          })}
        </div>
      )}

      {createOpen ? (
        <Modal label="Create project Space" onClose={() => setCreateOpen(false)} containerClassName="modal-container">
          <form onSubmit={(e) => void handleCreate(e)}>
            <div className="modal-header">
              <h3>New Space</h3>
              <button type="button" className="icon-button" onClick={() => setCreateOpen(false)} aria-label="Close">
                <CloseIcon size={16} />
              </button>
            </div>
            <div className="modal-body spaces-modal-body">
              <label className="text-xs muted">
                Name
                <input
                  type="text"
                  value={newName}
                  onChange={(e) => setNewName(e.target.value)}
                  placeholder="e.g. June Disney Trip"
                  maxLength={120}
                  required
                  className="spaces-form-field"
                />
              </label>
              <label className="text-xs muted">
                Summary (optional)
                <input
                  type="text"
                  value={newSummary}
                  onChange={(e) => setNewSummary(e.target.value)}
                  placeholder="Short one-line description"
                  maxLength={400}
                  className="spaces-form-field"
                />
              </label>
              <label className="text-xs muted">
                Brief (optional)
                <textarea
                  className="space-brief-textarea spaces-form-field"
                  value={newBrief}
                  onChange={(e) => setNewBrief(e.target.value)}
                  placeholder="Context injected into chats linked to this Space"
                />
              </label>
              <div className="space-color-picker" role="radiogroup" aria-label="Space color">
                {SPACE_COLOR_OPTIONS.map((opt) => (
                  <button
                    key={opt.value}
                    type="button"
                    role="radio"
                    aria-checked={newColor === opt.value}
                    aria-label={opt.label}
                    className={`space-color-swatch${newColor === opt.value ? " selected" : ""}`}
                    onClick={() => setNewColor(opt.value)}
                  >
                    <span className={`space-dot color-${opt.value}`} />
                  </button>
                ))}
              </div>
            </div>
            <div className="modal-footer">
              <button type="button" className="ghost" onClick={() => setCreateOpen(false)}>
                Cancel
              </button>
              <button type="submit" className="primary" disabled={creating || !newName.trim()}>
                {creating ? "Creating…" : "Create Space"}
              </button>
            </div>
          </form>
        </Modal>
      ) : null}
    </div>
  );
}
