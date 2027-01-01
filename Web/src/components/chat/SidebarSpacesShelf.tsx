// Rune Weaver Dashboard — Deduplicated Chat Sidebar Spaces Shelf (auto-hides when 0 Spaces exist).

import { useCallback, useEffect, useState, type FormEvent } from "react";
import {
  createSpace,
  listSpaces,
  normalizeSpaceColor,
  type SessionSummary,
  type SpaceSummary,
} from "../../api";
import { isSameSession, normalizeSessionID } from "../../approvalsSession";
import { useSharedWebSocket, type WSIncomingFrame } from "../../hooks/useSharedWebSocket";
import {
  ChatIcon,
  ChevronDownIcon,
  ChevronRightIcon,
  ClockIcon,
  PlusIcon,
  TargetIcon,
} from "../icons";
import SidebarDisclosureSection from "./SidebarDisclosureSection";
import { useSidebarDisclosures } from "./sidebarDisclosureState";
import { isGoalSession, isScheduledSession } from "./sidebarSpaceHelpers";

interface SidebarSpacesShelfProps {
  sessions: SessionSummary[];
  currentSessionID: string;
  onSelectSession: (id: string) => void;
  onNewSessionInSpace?: (spaceId: string) => void;
  onSpacesLoaded?: (spaces: SpaceSummary[]) => void;
  refreshTrigger?: number;
  isExpanded?: (key: string, defaultOpen?: boolean) => boolean;
  onToggleDisclosure?: (key: string, defaultOpen?: boolean) => void;
  runningSessionIDs?: ReadonlySet<string>;
}

interface SidebarSpacesShelfContentProps extends SidebarSpacesShelfProps {
  isExpanded: (key: string, defaultOpen?: boolean) => boolean;
  onToggleDisclosure: (key: string, defaultOpen?: boolean) => void;
}

function SidebarSpacesShelfContent({
  sessions,
  currentSessionID,
  onSelectSession,
  onNewSessionInSpace,
  onSpacesLoaded,
  refreshTrigger,
  isExpanded,
  onToggleDisclosure: toggleDisclosure,
  runningSessionIDs,
}: SidebarSpacesShelfContentProps) {
  const [spaces, setSpaces] = useState<SpaceSummary[]>([]);
  const [creating, setCreating] = useState(false);
  const [newName, setNewName] = useState("");
  const [busy, setBusy] = useState(false);

  const shelfOpen = isExpanded("section:spaces", true);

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

  // Auto-hide completely when 0 active Spaces exist.
  if (spaces.length === 0) {
    return null;
  }

  const newSpaceButton = (
    <button
      type="button"
      className="sidebar-spaces-new-btn"
      onClick={() => {
        if (!shelfOpen) {
          toggleDisclosure("section:spaces", true);
        }
        setCreating((prev) => !prev);
      }}
      aria-label="New Space"
      title="Create a new Space"
    >
      <PlusIcon size={11} />
      <span>New</span>
    </button>
  );

  return (
    <SidebarDisclosureSection
      title="Spaces"
      count={spaces.length}
      isOpen={shelfOpen}
      onToggle={() => toggleDisclosure("section:spaces", true)}
      actions={newSpaceButton}
      className="sidebar-spaces-shelf"
      testId="sidebar-spaces-shelf"
    >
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
          <button type="submit" className="primary" disabled={busy || !newName.trim()}>
            Add
          </button>
        </form>
      ) : null}

      {spaces.map((space) => {
        const color = normalizeSpaceColor(space.colorToken);
        const linked = sessions.filter((s) => s.spaceId === space.id);
        const spaceKey = `space:${space.id}`;
        const spaceOpen = isExpanded(spaceKey, false);
        const hasRunning =
          runningSessionIDs !== undefined &&
          linked.some((s) => runningSessionIDs.has(normalizeSessionID(s.id)));

        return (
          <div className="sidebar-space-group" key={space.id}>
            <div className="sidebar-space-row">
              <button
                type="button"
                className="sidebar-space-row-btn"
                aria-expanded={spaceOpen}
                onClick={() => toggleDisclosure(spaceKey, false)}
              >
                {spaceOpen ? <ChevronDownIcon size={12} /> : <ChevronRightIcon size={12} />}
                <span className={`space-dot color-${color}`} aria-hidden="true" />
                <span className="sidebar-space-row-name">{space.name}</span>
                {!spaceOpen && hasRunning ? (
                  <span
                    className="session-running-badge"
                    data-testid="space-running-badge"
                    title="Chat running in this Space"
                  >
                    Running
                  </span>
                ) : (
                  <span className="sidebar-space-row-count">{linked.length}</span>
                )}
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
            {spaceOpen ? (
              <div className="sidebar-space-children">
                {linked.length === 0 ? (
                  <span className="sidebar-muted text-xs sidebar-space-empty">
                    No matching sessions
                  </span>
                ) : (
                  linked.map((session) => {
                    const isActive = isSameSession(session.id, currentSessionID);
                    const isRunning =
                      runningSessionIDs?.has(normalizeSessionID(session.id)) ?? false;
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
                        {isRunning ? (
                          <span
                            className="session-running-badge"
                            data-testid="session-running-badge"
                            title="Turn running in background"
                          >
                            Running
                          </span>
                        ) : null}
                      </button>
                    );
                  })
                )}
              </div>
            ) : null}
          </div>
        );
      })}
    </SidebarDisclosureSection>
  );
}

// Standalone variant owns the persisted disclosure state; the embedded path
// (parent supplies both props) must not create a second controller.
function SidebarSpacesShelfStandalone({
  sessions,
  currentSessionID,
  onSelectSession,
  onNewSessionInSpace,
  onSpacesLoaded,
  refreshTrigger,
  isExpanded: isExpandedProp,
  onToggleDisclosure: onToggleDisclosureProp,
  runningSessionIDs,
}: SidebarSpacesShelfProps) {
  const fallback = useSidebarDisclosures();
  return (
    <SidebarSpacesShelfContent
      sessions={sessions}
      currentSessionID={currentSessionID}
      onSelectSession={onSelectSession}
      onNewSessionInSpace={onNewSessionInSpace}
      onSpacesLoaded={onSpacesLoaded}
      refreshTrigger={refreshTrigger}
      isExpanded={isExpandedProp ?? fallback.isExpanded}
      onToggleDisclosure={onToggleDisclosureProp ?? fallback.toggle}
      runningSessionIDs={runningSessionIDs}
    />
  );
}

export default function SidebarSpacesShelf(props: SidebarSpacesShelfProps) {
  const { isExpanded: isExpandedProp, onToggleDisclosure: onToggleDisclosureProp } = props;
  if (isExpandedProp !== undefined && onToggleDisclosureProp !== undefined) {
    return (
      <SidebarSpacesShelfContent
        {...props}
        isExpanded={isExpandedProp}
        onToggleDisclosure={onToggleDisclosureProp}
      />
    );
  }
  return <SidebarSpacesShelfStandalone {...props} />;
}
