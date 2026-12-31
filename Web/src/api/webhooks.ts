// Rune Weaver Dashboard — Owner-managed inbound webhooks API client.

import { fetchJson } from "./http";

export interface Webhook {
  id: string;
  name: string;
  slug: string;
  promptTemplate: string;
  secretPrefix: string;
  enabled: boolean;
  spaceId?: string | null;
  maxToolIterations?: number | null;
  rateLimitPerMinute: number;
  lastTriggeredAt?: string | null;
  triggerCount: number;
  createdAt: string;
  updatedAt: string;
}

export interface WebhookListResponse {
  webhooks: Webhook[];
  count: number;
}

export interface WebhookSecretResponse {
  webhook: Webhook;
  secret: string;
}

export interface CreateWebhookInput {
  name: string;
  slug: string;
  promptTemplate: string;
  enabled?: boolean;
  spaceId?: string | null;
  maxToolIterations?: number | null;
  rateLimitPerMinute?: number;
}

export interface UpdateWebhookInput {
  name?: string;
  slug?: string;
  promptTemplate?: string;
  enabled?: boolean;
  spaceId?: string | null;
  clearSpace?: boolean;
  maxToolIterations?: number | null;
  clearMaxToolIterations?: boolean;
  rateLimitPerMinute?: number;
}

export const WEBHOOK_DEFAULT_RATE_LIMIT = 10;
export const WEBHOOK_MIN_RATE_LIMIT = 1;
export const WEBHOOK_MAX_RATE_LIMIT = 60;

export function slugifyWebhookName(name: string): string {
  return name
    .toLowerCase()
    .trim()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .replace(/-{2,}/g, "-")
    .slice(0, 64);
}

export function listWebhooks(): Promise<WebhookListResponse> {
  return fetchJson<WebhookListResponse>("/webhooks");
}

export function createWebhook(
  input: CreateWebhookInput,
): Promise<WebhookSecretResponse> {
  return fetchJson<WebhookSecretResponse>("/webhooks", {
    method: "POST",
    body: JSON.stringify(input),
  });
}

export function updateWebhook(
  id: string,
  input: UpdateWebhookInput,
): Promise<Webhook> {
  return fetchJson<Webhook>(`/webhooks/${encodeURIComponent(id)}`, {
    method: "PUT",
    body: JSON.stringify(input),
  });
}

export function rotateWebhookSecret(
  id: string,
): Promise<WebhookSecretResponse> {
  return fetchJson<WebhookSecretResponse>(
    `/webhooks/${encodeURIComponent(id)}/rotate-secret`,
    { method: "POST", body: JSON.stringify({}) },
  );
}

export function deleteWebhook(id: string): Promise<void> {
  return fetchJson<void>(`/webhooks/${encodeURIComponent(id)}`, {
    method: "DELETE",
  });
}
