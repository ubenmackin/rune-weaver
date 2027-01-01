// Rune Weaver Dashboard — Shared session grouping, classifiers, and Space badge helpers.

import type { SessionSummary } from "../../api";
import { normalizeSessionID } from "../../approvalsSession";

export interface SessionTree {
  childrenByParent: Map<string, SessionSummary[]>;
  parentKeyByChildKey: Map<string, string>;
  topLevelSessions: SessionSummary[];
}

// Builds the fan-out parent/child tree over already-filtered session candidates.
export function buildSessionTree(candidates: SessionSummary[]): SessionTree {
  const candidateKeys = new Set(
    candidates.map((session) => normalizeSessionID(session.id)),
  );
  const children = new Map<string, SessionSummary[]>();
  const parents = new Map<string, string>();
  for (const session of candidates) {
    const sessionKey = normalizeSessionID(session.id);
    const parentKey = normalizeSessionID(session.parentSessionID);
    if (!parentKey || parentKey === sessionKey || !candidateKeys.has(parentKey)) {
      continue;
    }
    const siblings = children.get(parentKey);
    if (siblings) {
      siblings.push(session);
    } else {
      children.set(parentKey, [session]);
    }
    parents.set(sessionKey, parentKey);
  }
  // Ascending creation order keeps siblings in the order the swarm spawned them.
  for (const siblings of children.values()) {
    siblings.sort(
      (a, b) =>
        new Date(a.createdAt).getTime() - new Date(b.createdAt).getTime(),
    );
  }
  return {
    childrenByParent: children,
    parentKeyByChildKey: parents,
    topLevelSessions: candidates.filter(
      (session) => !parents.has(normalizeSessionID(session.id)),
    ),
  };
}

// Returns all ancestor session keys so the currently viewed worker stays visible.
export function getSessionAncestorKeys(
  parentKeyByChildKey: Map<string, string>,
  sessionID: string,
): Set<string> {
  const ancestors = new Set<string>();
  const visited = new Set<string>();
  let key = normalizeSessionID(sessionID);
  while (key.length > 0 && !visited.has(key)) {
    visited.add(key);
    const parentKey = parentKeyByChildKey.get(key);
    if (!parentKey) break;
    ancestors.add(parentKey);
    key = parentKey;
  }
  return ancestors;
}

export interface GroupedSessions {
  today: SessionSummary[];
  yesterday: SessionSummary[];
  lastWeek: SessionSummary[];
  older: SessionSummary[];
}

export function groupSessionsByDate(sessions: SessionSummary[] = []): GroupedSessions {
  const now = new Date();
  const todayStart = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  const yesterdayStart = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1).getTime();
  const lastWeekStart = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 7).getTime();

  const grouped: GroupedSessions = {
    today: [],
    yesterday: [],
    lastWeek: [],
    older: [],
  };

  if (!Array.isArray(sessions)) return grouped;

  for (const session of sessions) {
    const time = new Date(session.updatedAt).getTime();
    if (time >= todayStart) {
      grouped.today.push(session);
    } else if (time >= yesterdayStart) {
      grouped.yesterday.push(session);
    } else if (time >= lastWeekStart) {
      grouped.lastWeek.push(session);
    } else {
      grouped.older.push(session);
    }
  }

  return grouped;
}

export function isScheduledSession(session: SessionSummary | null | undefined): boolean {
  const raw = session?.source;
  return typeof raw === "string" && raw.trim().toLowerCase() === "scheduler";
}

export function isHeartbeatSession(session: SessionSummary | null | undefined): boolean {
  const raw = session?.source;
  return typeof raw === "string" && raw.trim().toLowerCase() === "heartbeat";
}

export function isWebhookSession(session: SessionSummary | null | undefined): boolean {
  const raw = session?.source;
  return typeof raw === "string" && raw.trim().toLowerCase() === "webhook";
}

export function isFanOutWorkerSession(session: SessionSummary | null | undefined): boolean {
  const raw = session?.source;
  return typeof raw === "string" && raw.trim().toLowerCase() === "fanout_worker";
}

export function isGoalSession(session: SessionSummary | null | undefined): boolean {
  const raw = session?.source;
  const isGoalSource = typeof raw === "string" && raw.trim().toLowerCase() === "goal";
  const hasGoalId = typeof session?.goalId === "string" && session.goalId.trim().length > 0;
  return isGoalSource || hasGoalId;
}

export function isAutomationSession(session: SessionSummary | null | undefined): boolean {
  return (
    isScheduledSession(session) ||
    isHeartbeatSession(session) ||
    isWebhookSession(session) ||
    isGoalSession(session)
  );
}

// Excludes sessions linked to a loaded active Space so they appear only inside
// their Space folder; orphaned Space IDs remain visible in date groups.
export function excludeSpaceSessions(
  sessions: SessionSummary[],
  activeSpaceIDs: ReadonlySet<string>,
): SessionSummary[] {
  if (activeSpaceIDs.size === 0) return sessions;
  return sessions.filter(
    (session) => !session.spaceId || !activeSpaceIDs.has(session.spaceId),
  );
}
