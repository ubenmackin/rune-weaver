// Rune Weaver Dashboard — Typed client for curated SKILL.md playbooks (`/skills`).

import { fetchJson } from "./http";

export type SkillSource = "owner" | "agent";

export interface SkillSummary {
  slug: string;
  name: string;
  description: string;
  enabled: boolean;
  source: SkillSource;
  updatedAt: string;
}

export interface SkillDocument extends SkillSummary {
  body: string;
}

export interface CreateSkillInput {
  slug?: string;
  name: string;
  description?: string;
  body: string;
  enabled?: boolean;
}

export interface UpdateSkillInput {
  name?: string;
  description?: string;
  body?: string;
  enabled?: boolean;
}

export function listSkills(includeDisabled = true): Promise<{ skills: SkillSummary[] }> {
  const qs = includeDisabled ? "?includeDisabled=true" : "?includeDisabled=false";
  return fetchJson<{ skills: SkillSummary[] }>(`/skills${qs}`);
}

export function getSkill(slug: string): Promise<SkillDocument> {
  return fetchJson<SkillDocument>(`/skills/${encodeURIComponent(slug)}`);
}

export function createSkill(input: CreateSkillInput): Promise<SkillDocument> {
  return fetchJson<SkillDocument>("/skills", {
    method: "POST",
    body: JSON.stringify(input),
  });
}

export function updateSkill(slug: string, input: UpdateSkillInput): Promise<SkillDocument> {
  return fetchJson<SkillDocument>(`/skills/${encodeURIComponent(slug)}`, {
    method: "PUT",
    body: JSON.stringify(input),
  });
}

export async function deleteSkill(slug: string): Promise<void> {
  await fetchJson<void>(`/skills/${encodeURIComponent(slug)}`, {
    method: "DELETE",
  });
}
