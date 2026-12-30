// Rune Weaver Dashboard — Option 4 Chat Sidebar Spaces Shelf (auto-hides when 0 Spaces exist).

import { useCallback, useEffect, useState, type FormEvent } from "react";
import {
  createSpace,
  listSpaces,
  normalizeSpaceColor,
  type SessionSummary,
  type SpaceSummary,
} from "../../api";
import { isSameSession } from "../../approvalsSession";
import { useSharedWebSocket, type WSIncomingFrame } from "../../hooks/useSharedWebSocket";
import {
  ChatIcon,
  ChevronDownIcon,
  ChevronRightIcon,
  ClockIcon,
  PlusIcon,
  TargetIcon,
} from "../icons";
import { isGoalSession, isScheduledSession } from "./sidebarSpaceHelpers";

interface SessionSpaceBadgeProps {
  space: SpaceSummary;
}

export function SessionSpaceBadge({ space }: SessionSpaceBadgeProps) {
  const color = normalizeSpaceColor(space.colorToken);
  return (
    <span className={`space-badge color-${color}`} title={`Space: ${space.name}`}>
      <span className={`space-dot color-${color}`} aria-hidden="true" />
      <span>{space.name}</span>
    </span>
  );
}

interface SidebarSpacesShelfProps {
  sessions: SessionSummary[];
  currentSessionID: string;
  onSelectSession: (id: string) => void;
  onNewSessionInSpace?: (spaceId: string) => void;
  onSpacesLoaded?: (spaces: SpaceSummary[]) => void;
  refreshTrigger?: number;
}

export default function SidebarSpacesShelf({
  sessions,
  currentSessionID,
  onSelectSession,
  onNewSessionInSpace,
  onSpacesLoaded,
  refreshTrigger,
}: SidebarSpacesShelfProps) {
  const [spaces, setSpaces] = useState<SpaceSummary[]>([]);
  const [shelfOpen, setShelfOpen] = useState(true);
  const [expandedIDs, setExpandedIDs] = useState<Set<string>>(() => new Set<string>());
  const [creating, setCreating] = useState(false);
  const [newName, setNewName] = useState("");
  const [busy, setBusy] = useState(false);

  const loadSpaces = useCallback(async () => {
    try {
      const res = await listSpaces(false);
      const list = Array.isArray(res?.spaces) ? res.spaces : [];
      setSpaces(list);
      onSpacesLoaded?.(list);
    } catch {
      // Fail quietly inside sidebar so session history stays usable.
      setSpaces([]);
      onSpacesLoaded?.([]);
    }
  }, [onSpacesLoaded]);

  useEffect(() => {
    void loadSpaces();
  }, [loadSpaces, refreshTrigger]);

  const handleWSFrame = useCallback(
    (frame: WSIncomingFrame) => {
      const frameType = (frame as { type?: string }).type;
      if (frameType === "spaces_changed") {
        void loadSpaces();
      }
    },
    [loadSpaces],
  );
  useSharedWebSocket(handleWSFrame);

  function toggleSpace(spaceId: string) {
    setExpandedIDs((prev) => {
      const next = new Set(prev);
      if (next.has(spaceId)) next.delete(spaceId);
      else next.add(spaceId);
      return next;
    });
  }

  async function handleCreateSpace(event: FormEvent) {
    event.preventDefault();
    const trimmed = newName.trim();
    if (!trimmed) return;
    try {
      setBusy(true);
      await createSpace({ name: trimmed });
      setNewName("");
      setCreating(false);
      await loadSpaces();
    } finally {
      setBusy(false);
    }
  }

  // Option 4 invariant: auto-hide completely when 0 active Spaces exist.
  if (spaces.length === 0) {
    return null;
  }

  return (
    <>
      <div className="sidebar-spaces-shelf" data-testid="sidebar-spaces-shelf">
        <div className="sidebar-spaces-head">
          <button
            type="button"
            className="sidebar-spaces-toggle"
            aria-expanded={shelfOpen}
            onClick={() => setShelfOpen((prev) => !prev)}
          >
            {shelfOpen ? <ChevronDownIcon size={12} /> : <ChevronRightIcon size={12} />}
            <span>Spaces ({spaces.length})</span>
          </button>
          <button
            type="button"
            className="sidebar-spaces-new-btn"
            onClick={() => {
              setShelfOpen(true);
              setCreating((prev) => !prev);
            }}
            aria-label="New Space"
            title="Create a new Space"
          >
            <PlusIcon size={11} />
            <span>New</span>
          </button>
        </div>

        {creating ? (
          <form className="sidebar-space-inline-form" onSubmit={(e) => void handleCreateSpace(e)}>
            <input
              type="text"
              value={newName}
              onChange={(e) => setNewName(e.target.value)}
              placeholder="Space name…"
              maxLength={120}
              aria-label="New Space name"
            />
            <button type="submit" className="btn" disabled={busy || !newName.trim()}>
              Add
            </button>
          </form>
        ) : null}

        {shelfOpen ? (
          <>
            {spaces.map((space) => {
              const color = normalizeSpaceColor(space.colorToken);
              const linked = sessions.filter((s) => s.spaceId === space.id);
              const isExpanded = expandedIDs.has(space.id);
              return (
                <div className="sidebar-space-group" key={space.id}>
                  <div className="sidebar-space-row">
                    <button
                      type="button"
                      className="sidebar-space-row-btn"
                      aria-expanded={isExpanded}
                      onClick={() => toggleSpace(space.id)}
                    >
                      {isExpanded ? <ChevronDownIcon size={12} /> : <ChevronRightIcon size={12} />}
                      <span className={`space-dot color-${color}`} aria-hidden="true" />
                      <span className="sidebar-space-row-name">{space.name}</span>
                      <span className="sidebar-space-row-count">{linked.length}</span>
                    </button>
                    {onNewSessionInSpace ? (
                      <button
                        type="button"
                        className="sidebar-space-add-btn"
                        onClick={() => onNewSessionInSpace(space.id)}
                        aria-label={`New chat in ${space.name}`}
                        title={`New chat in ${space.name}`}
                      >
                        <PlusIcon size={12} />
                      </button>
                    ) : null}
                  </div>
                  {isExpanded ? (
                    <div className="sidebar-space-children">
                      {linked.length === 0 ? (
                        <span className="sidebar-muted text-xs sidebar-space-empty">
                          No matching sessions
                        </span>
                      ) : (
                        linked.map((session) => {
                          const isActive = isSameSession(session.id, currentSessionID);
                          return (
                            <button
                              key={session.id}
                              type="button"
                              className={`sidebar-space-session-item session-item${isActive ? " active" : ""}`}
                              onClick={() => onSelectSession(session.id)}
                            >
                              {isGoalSession(session) ? (
                                <TargetIcon size={13} className="session-item-icon goal" />
                              ) : isScheduledSession(session) ? (
                                <ClockIcon size={13} className="session-item-icon scheduled" />
                              ) : (
                                <ChatIcon size={13} className="session-item-icon" />
                              )}
                              <span className="session-title" title={session.title}>
                                {session.title}
                              </span>
                            </button>
                          );
                        })
                      )}
                      {onNewSessionInSpace ? (
                        <button
                          type="button"
                          className="sidebar-space-child-new"
                          onClick={() => onNewSessionInSpace(space.id)}
                        >
                          <PlusIcon size={11} />
                          <span>New chat in {space.name}</span>
                        </button>
                      ) : null}
                    </div>
                  ) : null}
                </div>
              );
            })}
          </>
        ) : null}
      </div>
      <div className="sidebar-recents-label">Recents</div>
    </>
  );
}
