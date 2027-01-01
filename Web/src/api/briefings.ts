// Rune Weaver Dashboard — Briefings & Alerts REST client and camelCase models.
import { fetchJson } from "./http";

export type BriefingKind = "alert" | "digest" | "update";
export type BriefingSeverity = "info" | "notable" | "urgent";
export type BriefingTone = "default" | "positive" | "warning" | "danger";
export type BriefingSourceKind = "monitor" | "heartbeat" | "scheduler" | "goal";
export type BriefingStatusFilter = "unread" | "dismissed" | "all";

export interface BriefingMetric {
  label: string;
  value: string;
  tone: BriefingTone;
}

export interface BriefingHighlight {
  badge: string;
  tone: BriefingTone;
  title: string;
  subtitle?: string | null;
  sessionId?: string | null;
  approvalId?: string | null;
}

export interface BriefingItem {
  id: string;
  kind: BriefingKind;
  severity: BriefingSeverity;
  title: string;
  summary: string;
  markdownBody?: string | null;
  metrics: BriefingMetric[];
  highlights: BriefingHighlight[];
  actionUrl?: string | null;
  actionLabel?: string | null;
  sourceKind: BriefingSourceKind;
  sourceName: string;
  jobId?: string | null;
  spaceId?: string | null;
  sessionId?: string | null;
  runId?: string | null;
  createdAt: string | number;
  readAt?: string | number | null;
  dismissedAt?: string | number | null;
}

export interface BriefingsListResponse {
  briefings: BriefingItem[];
  unreadCount: number;
  totalCount: number;
}

export interface BriefingDismissResponse {
  dismissed: boolean;
  id: string;
}

export interface BriefingDismissAllResponse {
  dismissedCount: number;
}

export function listBriefings(params?: {
  status?: BriefingStatusFilter;
  spaceId?: string;
  limit?: number;
}): Promise<BriefingsListResponse> {
  const query = new URLSearchParams();
  if (params?.status) query.set("status", params.status);
  if (params?.spaceId) query.set("spaceId", params.spaceId);
  if (params?.limit != null) query.set("limit", String(params.limit));
  const suffix = query.toString() ? `?${query.toString()}` : "";
  return fetchJson<BriefingsListResponse>(`/briefings${suffix}`);
}

export function dismissBriefing(id: string): Promise<BriefingDismissResponse> {
  return fetchJson<BriefingDismissResponse>(
    `/briefings/${encodeURIComponent(id)}/dismiss`,
    { method: "POST" },
  );
}

export function dismissAllBriefings(): Promise<BriefingDismissAllResponse> {
  return fetchJson<BriefingDismissAllResponse>("/briefings/dismiss-all", {
    method: "POST",
  });
}
