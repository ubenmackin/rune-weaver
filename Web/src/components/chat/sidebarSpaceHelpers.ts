// Rune Weaver Dashboard — Shared session grouping, classifiers, and Space badge helpers.

import type { SessionSummary } from "../../api";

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
