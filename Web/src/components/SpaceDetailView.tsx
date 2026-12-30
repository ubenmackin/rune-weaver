// Rune Weaver Dashboard — Project Space detail view (brief, items, and linked resources).

import { useCallback, useEffect, useState, type FormEvent } from "react";
import {
  SPACE_COLOR_OPTIONS,
  createSpaceItem,
  deleteSpace,
  deleteSpaceItem,
  getSpace,
  normalizeSpaceColor,
  updateSpace,
  updateSpaceItem,
  type SpaceColorToken,
  type SpaceDetailResponse,
  type SpaceItemKind,
} from "../api";
import { useSharedWebSocket, type WSIncomingFrame } from "../hooks/useSharedWebSocket";
import { ChatIcon, ChevronRightIcon, PlusIcon, TrashIcon } from "./icons";

interface SpaceDetailViewProps {
  spaceId: string;
  onBack: () => void;
  onDeleted: () => void;
  onOpenSession?: (sessionId: string) => void;
  onStartChatInSpace?: (spaceId: string) => void;
  onOpenGoals?: () => void;
  onOpenSchedules?: () => void;
}

export default function SpaceDetailView({
  spaceId,
  onBack,
  onDeleted,
  onOpenSession,
  onStartChatInSpace,
  onOpenGoals,
  onOpenSchedules,
}: SpaceDetailViewProps) {
  const [detail, setDetail] = useState<SpaceDetailResponse | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [name, setName] = useState("");
  const [summary, setSummary] = useState("");
  const [brief, setBrief] = useState("");
  const [colorToken, setColorToken] = useState<SpaceColorToken>("purple");
  const [saving, setSaving] = useState(false);
  const [newItemKind, setNewItemKind] = useState<SpaceItemKind>("checklist");
  const [newItemTitle, setNewItemTitle] = useState("");
  const [newItemBody, setNewItemBody] = useState("");
  const [addingItem, setAddingItem] = useState(false);
  const [confirmDelete, setConfirmDelete] = useState(false);

  const load = useCallback(async () => {
    try {
      setError(null);
      const data = await getSpace(spaceId);
      setDetail(data);
      setName(data.space.name);
      setSummary(data.space.summary);
      setBrief(data.space.brief);
      setColorToken(normalizeSpaceColor(data.space.colorToken));
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to load Space");
    } finally {
      setLoading(false);
    }
  }, [spaceId]);

  useEffect(() => {
    setLoading(true);
    void load();
  }, [load]);

  const handleWSFrame = useCallback(
    (frame: WSIncomingFrame) => {
      const frameType = (frame as { type?: string }).type;
      if (frameType === "spaces_changed") {
        void load();
      }
    },
    [load],
  );
  useSharedWebSocket(handleWSFrame);

  async function handleSaveMeta(event: FormEvent) {
    event.preventDefault();
    if (!name.trim()) return;
    try {
      setSaving(true);
      setError(null);
      const updated = await updateSpace(spaceId, {
        name: name.trim(),
        summary: summary.trim(),
        brief,
        colorToken,
      });
      setDetail(updated);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to save Space");
    } finally {
      setSaving(false);
    }
  }

  async function handleToggleArchive() {
    if (!detail) return;
    try {
      setSaving(true);
      const nextStatus = detail.space.status === "archived" ? "active" : "archived";
      const updated = await updateSpace(spaceId, { status: nextStatus });
      setDetail(updated);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to update Space status");
    } finally {
      setSaving(false);
    }
  }

  async function handleDelete() {
    try {
      await deleteSpace(spaceId);
      onDeleted();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to delete Space");
    }
  }

  async function handleAddItem(event: FormEvent) {
    event.preventDefault();
    if (!newItemTitle.trim()) return;
    try {
      setAddingItem(true);
      await createSpaceItem(spaceId, {
        kind: newItemKind,
        title: newItemTitle.trim(),
        body: newItemBody.trim(),
      });
      setNewItemTitle("");
      setNewItemBody("");
      await load();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to add item");
    } finally {
      setAddingItem(false);
    }
  }

  async function handleToggleItem(itemId: string, isDone: boolean) {
    try {
      await updateSpaceItem(spaceId, itemId, { isDone: !isDone });
      await load();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to update item");
    }
  }

  async function handleDeleteItem(itemId: string) {
    try {
      await deleteSpaceItem(spaceId, itemId);
      await load();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to delete item");
    }
  }

  if (loading && !detail) {
    return (
      <div className="spaces-page">
        <p className="muted">Loading Space…</p>
      </div>
    );
  }

  if (!detail) {
    return (
      <div className="spaces-page">
        <button type="button" className="ghost" onClick={onBack}>
          ← Back to Spaces
        </button>
        {error ? <div className="notice-banner error">{error}</div> : <p className="muted">Space not found.</p>}
      </div>
    );
  }

  const checklistItems = detail.items.filter((i) => i.kind === "checklist");
  const otherItems = detail.items.filter((i) => i.kind !== "checklist");
  const color = normalizeSpaceColor(detail.space.colorToken);

  return (
    <div className="spaces-page">
      <div className="spaces-header">
        <div className="spaces-detail-head-main">
          <button type="button" className="ghost" onClick={onBack}>
            ← Spaces
          </button>
          <span className={`space-dot color-${color}`} aria-hidden="true" />
          <div>
            <h1>{detail.space.name}</h1>
            <p className="spaces-header-subtitle">
              {detail.space.status === "archived" ? "Archived · " : ""}
              {detail.space.sessionCount} chats · {detail.space.goalCount} goals · {detail.space.jobCount} schedules
            </p>
          </div>
        </div>
        <div className="spaces-toolbar">
          {onStartChatInSpace ? (
            <button type="button" className="primary" onClick={() => onStartChatInSpace(spaceId)}>
              <ChatIcon size={14} />
              <span>New Chat in Space</span>
            </button>
          ) : null}
          <button type="button" className="ghost" onClick={() => void handleToggleArchive()} disabled={saving}>
            {detail.space.status === "archived" ? "Unarchive" : "Archive"}
          </button>
          {confirmDelete ? (
            <>
              <button type="button" className="danger" onClick={() => void handleDelete()}>
                Confirm Delete
              </button>
              <button type="button" className="ghost" onClick={() => setConfirmDelete(false)}>
                Cancel
              </button>
            </>
          ) : (
            <button
              type="button"
              className="ghost"
              onClick={() => setConfirmDelete(true)}
              aria-label="Delete Space"
            >
              <TrashIcon size={14} />
            </button>
          )}
        </div>
      </div>

      {error ? <div className="notice-banner error">{error}</div> : null}

      <div className="space-detail-grid">
        <div className="spaces-detail-column">
          <form className="space-panel" onSubmit={(e) => void handleSaveMeta(e)}>
            <div className="space-panel-head">
              <h2>Details &amp; Context Brief</h2>
              <button type="submit" className="btn" disabled={saving || !name.trim()}>
                {saving ? "Saving…" : "Save"}
              </button>
            </div>
            <label className="text-xs muted">
              Name
              <input
                type="text"
                value={name}
                onChange={(e) => setName(e.target.value)}
                maxLength={120}
                className="spaces-form-field"
              />
            </label>
            <label className="text-xs muted">
              Summary
              <input
                type="text"
                value={summary}
                onChange={(e) => setSummary(e.target.value)}
                maxLength={400}
                placeholder="One-line overview"
                className="spaces-form-field"
              />
            </label>
            <label className="text-xs muted">
              Brief (injected into Space chats before each turn)
              <textarea
                className="space-brief-textarea spaces-form-field"
                value={brief}
                onChange={(e) => setBrief(e.target.value)}
                placeholder="Key dates, constraints, preferences, and goals…"
              />
            </label>
            <div className="space-color-picker" role="radiogroup" aria-label="Space color">
              {SPACE_COLOR_OPTIONS.map((opt) => (
                <button
                  key={opt.value}
                  type="button"
                  role="radio"
                  aria-checked={colorToken === opt.value}
                  aria-label={opt.label}
                  className={`space-color-swatch${colorToken === opt.value ? " selected" : ""}`}
                  onClick={() => setColorToken(opt.value)}
                >
                  <span className={`space-dot color-${opt.value}`} />
                </button>
              ))}
            </div>
          </form>

          <section className="space-panel" aria-label="Checklist and notes">
            <div className="space-panel-head">
              <h2>
                Checklist &amp; Notes ({detail.space.checklistDone}/{detail.space.checklistTotal} done)
              </h2>
            </div>

            <form className="space-item-add-row" onSubmit={(e) => void handleAddItem(e)}>
              <select
                value={newItemKind}
                onChange={(e) => setNewItemKind(e.target.value as SpaceItemKind)}
                aria-label="Item type"
              >
                <option value="checklist">Checklist</option>
                <option value="note">Note</option>
                <option value="link">Link</option>
              </select>
              <input
                type="text"
                value={newItemTitle}
                onChange={(e) => setNewItemTitle(e.target.value)}
                placeholder={newItemKind === "checklist" ? "Add a checklist item…" : "Title…"}
              />
              {newItemKind !== "checklist" ? (
                <input
                  type="text"
                  value={newItemBody}
                  onChange={(e) => setNewItemBody(e.target.value)}
                  placeholder={newItemKind === "link" ? "URL or details…" : "Note details…"}
                />
              ) : null}
              <button type="submit" className="btn" disabled={addingItem || !newItemTitle.trim()}>
                <PlusIcon size={13} />
                <span>Add</span>
              </button>
            </form>

            {checklistItems.length > 0 ? (
              <div className="space-item-list">
                {checklistItems.map((item) => (
                  <div key={item.id} className={`space-item-row${item.isDone ? " is-done" : ""}`}>
                    <input
                      type="checkbox"
                      checked={item.isDone}
                      onChange={() => void handleToggleItem(item.id, item.isDone)}
                      aria-label={`Toggle ${item.title}`}
                    />
                    <div className="space-item-content">
                      <span className="space-item-title">{item.title}</span>
                      {item.body ? <span className="space-item-body">{item.body}</span> : null}
                    </div>
                    <button
                      type="button"
                      className="session-icon-btn delete"
                      onClick={() => void handleDeleteItem(item.id)}
                      aria-label={`Delete ${item.title}`}
                    >
                      <TrashIcon size={12} />
                    </button>
                  </div>
                ))}
              </div>
            ) : null}

            {otherItems.length > 0 ? (
              <div className="space-item-list">
                {otherItems.map((item) => (
                  <div key={item.id} className="space-item-row">
                    <span className="space-badge">{item.kind}</span>
                    <div className="space-item-content">
                      <span className="space-item-title">{item.title}</span>
                      {item.body ? <span className="space-item-body">{item.body}</span> : null}
                    </div>
                    <button
                      type="button"
                      className="session-icon-btn delete"
                      onClick={() => void handleDeleteItem(item.id)}
                      aria-label={`Delete ${item.title}`}
                    >
                      <TrashIcon size={12} />
                    </button>
                  </div>
                ))}
              </div>
            ) : null}

            {detail.items.length === 0 ? (
              <p className="muted text-xs">No notes, checklist items, or links yet.</p>
            ) : null}
          </section>
        </div>

        <div className="spaces-detail-column">
          <section className="space-panel" aria-label="Linked chats">
            <div className="space-panel-head">
              <h2>Linked Chats ({detail.sessions.length})</h2>
              {onStartChatInSpace ? (
                <button type="button" className="btn-link" onClick={() => onStartChatInSpace(spaceId)}>
                  + New Chat
                </button>
              ) : null}
            </div>
            {detail.sessions.length === 0 ? (
              <p className="muted text-xs">No chats attached to this Space yet.</p>
            ) : (
              <div className="space-item-list">
                {detail.sessions.map((session) => (
                  <button
                    key={session.id}
                    type="button"
                    className="space-linked-row"
                    onClick={() => onOpenSession?.(session.id)}
                  >
                    <span>{session.title}</span>
                    <ChevronRightIcon size={13} />
                  </button>
                ))}
              </div>
            )}
          </section>

          <section className="space-panel" aria-label="Linked goals">
            <div className="space-panel-head">
              <h2>Goals ({detail.goals.length})</h2>
              {onOpenGoals ? (
                <button type="button" className="btn-link" onClick={onOpenGoals}>
                  Manage
                </button>
              ) : null}
            </div>
            {detail.goals.length === 0 ? (
              <p className="muted text-xs">No goals linked to this Space.</p>
            ) : (
              <div className="space-item-list">
                {detail.goals.map((goal) => (
                  <div key={goal.id} className="space-linked-row">
                    <span>{goal.title}</span>
                    <span className="muted text-xs">{goal.status}</span>
                  </div>
                ))}
              </div>
            )}
          </section>

          <section className="space-panel" aria-label="Linked schedules">
            <div className="space-panel-head">
              <h2>Schedules &amp; Check-ins ({detail.jobs.length})</h2>
              {onOpenSchedules ? (
                <button type="button" className="btn-link" onClick={onOpenSchedules}>
                  Manage
                </button>
              ) : null}
            </div>
            {detail.jobs.length === 0 ? (
              <p className="muted text-xs">No scheduled jobs or check-ins in this Space.</p>
            ) : (
              <div className="space-item-list">
                {detail.jobs.map((job) => (
                  <div key={job.id} className="space-linked-row">
                    <span>{job.name}</span>
                    <span className="muted text-xs">
                      {job.firedAt ? "Fired" : job.runAt ? "One-Off" : job.schedule}
                    </span>
                  </div>
                ))}
              </div>
            )}
          </section>
        </div>
      </div>
    </div>
  );
}
