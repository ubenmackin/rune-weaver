// Rune Weaver Dashboard — Typed client for async wait-for-reply workflows (`/waits`).

import { fetchJson } from "./http";

export type WaitChannel = "email" | "messages" | "any";
export type WaitStatus = "waiting" | "replied" | "timed_out" | "cancelled";

export interface WaitCondition {
  id: string;
  title: string;
  channel: WaitChannel;
  expectedSender?: string | null;
  subjectOrKeyword?: string | null;
  emailAccount?: string | null;
  chatId?: string | null;
  resumePrompt: string;
  timeoutPrompt?: string | null;
  status: WaitStatus;
  expiresAt: string;
  originSessionId?: string | null;
  spaceId?: string | null;
  goalId?: string | null;
  matchedSummary?: string | null;
  createdAt: string;
  updatedAt: string;
  resolvedAt?: string | null;
}

export function listWaits(includeResolved = true): Promise<{ waits: WaitCondition[] }> {
  const qs = includeResolved ? "?includeResolved=true" : "?includeResolved=false";
  return fetchJson<{ waits: WaitCondition[] }>(`/waits${qs}`);
}

export function cancelWait(id: string): Promise<WaitCondition> {
  return fetchJson<WaitCondition>(`/waits/${encodeURIComponent(id)}/cancel`, {
    method: "POST",
  });
}

export async function deleteWait(id: string): Promise<void> {
  await fetchJson<void>(`/waits/${encodeURIComponent(id)}`, {
    method: "DELETE",
  });
}
