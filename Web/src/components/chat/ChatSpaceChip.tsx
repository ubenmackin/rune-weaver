// Rune Weaver Dashboard — Compact Chat header pill for assigning/switching/creating a Space.

import { useCallback, useEffect, useRef, useState, type FormEvent } from "react";
import { createSpace, normalizeSpaceColor, type SpaceSummary } from "../../api";
import { ChevronDownIcon, FolderIcon, PlusIcon } from "../icons";

export interface ChatSpaceControl {
  spaces: SpaceSummary[];
  activeSpaceId: string | null;
  onSelectSpace: (spaceId: string | null) => void | Promise<void>;
  onSpaceCreated?: (space: SpaceSummary) => void;
  onRefreshSpaces?: () => void;
}

interface ChatSpaceChipProps {
  control: ChatSpaceControl;
}

export default function ChatSpaceChip({ control }: ChatSpaceChipProps) {
  const { spaces, activeSpaceId, onSelectSpace, onSpaceCreated } = control;
  const [open, setOpen] = useState(false);
  const [creating, setCreating] = useState(false);
  const [newName, setNewName] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const wrapRef = useRef<HTMLDivElement | null>(null);

  const activeSpace = activeSpaceId
    ? spaces.find((s) => s.id === activeSpaceId) ?? null
    : null;

  const closeMenu = useCallback(() => {
    setOpen(false);
    setCreating(false);
    setNewName("");
    setError(null);
  }, []);

  useEffect(() => {
    if (!open) return;
    function onDocClick(event: MouseEvent) {
      if (wrapRef.current && !wrapRef.current.contains(event.target as Node)) {
        closeMenu();
      }
    }
    function onKey(event: KeyboardEvent) {
      if (event.key === "Escape") closeMenu();
    }
    document.addEventListener("mousedown", onDocClick);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", onDocClick);
      document.removeEventListener("keydown", onKey);
    };
  }, [open, closeMenu]);

  async function handleSelect(spaceId: string | null) {
    try {
      setBusy(true);
      setError(null);
      await onSelectSpace(spaceId);
      closeMenu();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not update Space");
    } finally {
      setBusy(false);
    }
  }

  async function handleCreate(event: FormEvent) {
    event.preventDefault();
    const trimmed = newName.trim();
    if (!trimmed) return;
    try {
      setBusy(true);
      setError(null);
      const detail = await createSpace({ name: trimmed });
      onSpaceCreated?.(detail.space);
      await onSelectSpace(detail.space.id);
      closeMenu();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not create Space");
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="chat-space-chip-wrap" ref={wrapRef}>
      <button
        type="button"
        className={`chat-space-chip${activeSpace ? " is-linked" : ""}`}
        data-testid="chat-space-chip"
        onClick={() => (open ? closeMenu() : setOpen(true))}
        aria-haspopup="menu"
        aria-expanded={open}
        title={activeSpace ? `Space: ${activeSpace.name}` : "Assign chat to a Space"}
      >
        {activeSpace ? (
          <span
            className={`space-dot color-${normalizeSpaceColor(activeSpace.colorToken)}`}
            aria-hidden="true"
          />
        ) : (
          <FolderIcon size={12} />
        )}
        <span className="chat-space-chip-label">
          {activeSpace ? activeSpace.name : "No Space"}
        </span>
        <ChevronDownIcon size={11} />
      </button>

      {open ? (
        <div className="chat-space-popover" role="menu" aria-label="Assign chat to Space">
          <div className="chat-space-popover-title">Assign chat to Space</div>
          <button
            type="button"
            role="menuitem"
            className={`chat-space-option${!activeSpaceId ? " selected" : ""}`}
            disabled={busy}
            onClick={() => void handleSelect(null)}
          >
            <span>No Space (General)</span>
            {!activeSpaceId ? <span aria-hidden="true">✓</span> : null}
          </button>

          {spaces.map((space) => {
            const selected = space.id === activeSpaceId;
            return (
              <button
                key={space.id}
                type="button"
                role="menuitem"
                className={`chat-space-option${selected ? " selected" : ""}`}
                disabled={busy}
                onClick={() => void handleSelect(space.id)}
              >
                <span className="chat-space-option-main">
                  <span
                    className={`space-dot color-${normalizeSpaceColor(space.colorToken)}`}
                    aria-hidden="true"
                  />
                  <span>{space.name}</span>
                </span>
                {selected ? <span aria-hidden="true">✓</span> : null}
              </button>
            );
          })}

          <div className="chat-space-popover-divider" />

          {creating ? (
            <form className="chat-space-create-form" onSubmit={(e) => void handleCreate(e)}>
              <input
                type="text"
                value={newName}
                onChange={(e) => setNewName(e.target.value)}
                placeholder="New Space name…"
                maxLength={120}
                aria-label="New Space name"
              />
              <div className="chat-space-create-actions">
                <button
                  type="button"
                  className="ghost"
                  onClick={() => {
                    setCreating(false);
                    setNewName("");
                  }}
                >
                  Cancel
                </button>
                <button type="submit" className="btn" disabled={busy || !newName.trim()}>
                  Create
                </button>
              </div>
            </form>
          ) : (
            <button
              type="button"
              className="chat-space-option"
              onClick={() => setCreating(true)}
            >
              <span className="chat-space-option-main">
                <PlusIcon size={12} />
                <span>New Space…</span>
              </span>
            </button>
          )}

          {error ? <div className="notice-banner error text-xs">{error}</div> : null}
        </div>
      ) : null}
    </div>
  );
}
