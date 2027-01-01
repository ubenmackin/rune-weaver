// Rune Weaver Dashboard — Project Spaces API client and camelCase models.
import { fetchJson } from "./http";
import type { SessionSummary } from "./chat";
import type { Goal } from "./goals";
import type { MonitorStateSummary } from "./scheduler";

export type SpaceStatus = "active" | "archived";
export type SpaceColorToken = "purple" | "teal" | "sky" | "amber" | "green";
export type SpaceItemKind = "note" | "checklist" | "link";

export interface SpaceSummary {
  id: string;
  name: string;
  summary: string;
  brief: string;
  status: SpaceStatus;
  colorToken: SpaceColorToken;
  checklistDone: number;
  checklistTotal: number;
  sessionCount: number;
  goalCount: number;
  jobCount: number;
  monitorCount?: number;
  createdAt: string | number;
  updatedAt: string | number;
}

export interface SpaceItem {
  id: string;
  spaceId: string;
  kind: SpaceItemKind;
  title: string;
  body: string;
  isDone: boolean;
  sortOrder: number;
  createdAt: string | number;
  updatedAt: string | number;
}

export interface SpaceLinkedJob {
  id: string;
  name: string;
  schedule: string;
  runAt: string | number | null;
  firedAt: string | number | null;
  enabled: boolean;
  createdBy: string;
  isMonitor?: boolean;
  monitorState?: MonitorStateSummary | null;
}

export interface SpacesListResponse {
  spaces: SpaceSummary[];
  count: number;
}

export interface SpaceDetailResponse {
  space: SpaceSummary;
  items: SpaceItem[];
  sessions: SessionSummary[];
  goals: Goal[];
  jobs: SpaceLinkedJob[];
}

export interface CreateSpaceInput {
  name: string;
  summary?: string;
  brief?: string;
  colorToken?: SpaceColorToken;
}

export interface UpdateSpaceInput {
  name?: string;
  summary?: string;
  brief?: string;
  status?: SpaceStatus;
  colorToken?: SpaceColorToken;
}

export interface CreateSpaceItemInput {
  kind: SpaceItemKind;
  title: string;
  body?: string;
  isDone?: boolean;
}

export interface UpdateSpaceItemInput {
  title?: string;
  body?: string;
  isDone?: boolean;
  sortOrder?: number;
}

export const SPACE_COLOR_OPTIONS: Array<{ value: SpaceColorToken; label: string }> = [
  { value: "purple", label: "Purple" },
  { value: "teal", label: "Teal" },
  { value: "sky", label: "Sky" },
  { value: "amber", label: "Amber" },
  { value: "green", label: "Green" },
];

export function normalizeSpaceColor(token?: string | null): SpaceColorToken {
  switch (token) {
    case "teal":
    case "sky":
    case "amber":
    case "green":
    case "purple":
      return token;
    default:
      return "purple";
  }
}

export function listSpaces(includeArchived = false): Promise<SpacesListResponse> {
  const query = includeArchived ? "?includeArchived=true" : "";
  return fetchJson<SpacesListResponse>(`/spaces${query}`);
}

export function getSpace(id: string): Promise<SpaceDetailResponse> {
  return fetchJson<SpaceDetailResponse>(`/spaces/${encodeURIComponent(id)}`);
}

export function createSpace(input: CreateSpaceInput): Promise<SpaceDetailResponse> {
  return fetchJson<SpaceDetailResponse>("/spaces", {
    method: "POST",
    body: JSON.stringify(input),
  });
}

export function updateSpace(id: string, input: UpdateSpaceInput): Promise<SpaceDetailResponse> {
  return fetchJson<SpaceDetailResponse>(`/spaces/${encodeURIComponent(id)}`, {
    method: "PATCH",
    body: JSON.stringify(input),
  });
}

export function deleteSpace(id: string): Promise<void> {
  return fetchJson<void>(`/spaces/${encodeURIComponent(id)}`, {
    method: "DELETE",
  });
}

export function createSpaceItem(spaceId: string, input: CreateSpaceItemInput): Promise<SpaceItem> {
  return fetchJson<SpaceItem>(`/spaces/${encodeURIComponent(spaceId)}/items`, {
    method: "POST",
    body: JSON.stringify(input),
  });
}

export function updateSpaceItem(
  spaceId: string,
  itemId: string,
  input: UpdateSpaceItemInput,
): Promise<SpaceItem> {
  return fetchJson<SpaceItem>(
    `/spaces/${encodeURIComponent(spaceId)}/items/${encodeURIComponent(itemId)}`,
    {
      method: "PATCH",
      body: JSON.stringify(input),
    },
  );
}

export function deleteSpaceItem(spaceId: string, itemId: string): Promise<void> {
  return fetchJson<void>(
    `/spaces/${encodeURIComponent(spaceId)}/items/${encodeURIComponent(itemId)}`,
    {
      method: "DELETE",
    },
  );
}
