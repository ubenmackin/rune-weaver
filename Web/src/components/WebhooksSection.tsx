// Rune Weaver Dashboard — Owner-managed Inbound Webhooks tab panel inside Work → Schedules.

import { useCallback, useEffect, useState } from "react";
import {
  createWebhook,
  deleteWebhook,
  listSpaces,
  listWebhooks,
  rotateWebhookSecret,
  updateWebhook,
  type CreateWebhookInput,
  type UpdateWebhookInput,
  type Webhook,
} from "../api";
import { useSharedWebSocket, type WSIncomingFrame } from "../hooks/useSharedWebSocket";
import { formatRelativeAgo } from "../relativeTime";
import WebhookModal from "./WebhookModal";
import WebhookSecretModal from "./WebhookSecretModal";
import { EditIcon, PlusIcon, RefreshIcon, TrashIcon } from "./icons";

interface WebhooksSectionProps {
  onCountChange?: (count: number) => void;
}

export default function WebhooksSection({ onCountChange }: WebhooksSectionProps) {
  const [webhooks, setWebhooks] = useState<Webhook[]>([]);
  const [spaceNames, setSpaceNames] = useState<Record<string, string>>({});
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [modalOpen, setModalOpen] = useState(false);
  const [editing, setEditing] = useState<Webhook | null>(null);
  const [revealed, setRevealed] = useState<{ webhook: Webhook; secret: string } | null>(null);
  const [busyId, setBusyId] = useState<string | null>(null);

  const refresh = useCallback(async () => {
    setError(null);
    try {
      const [hooksRes, spacesRes] = await Promise.all([
        listWebhooks(),
        listSpaces().catch(() => null),
      ]);
      const items = hooksRes.webhooks ?? [];
      setWebhooks(items);
      onCountChange?.(items.length);
      if (spacesRes?.spaces) {
        const map: Record<string, string> = {};
        for (const s of spacesRes.spaces) map[s.id] = s.name;
        setSpaceNames(map);
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to load webhooks.");
    } finally {
      setLoading(false);
    }
  }, [onCountChange]);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  const handleWSFrame = useCallback(
    (frame: WSIncomingFrame) => {
      if ((frame as { type?: string }).type === "webhooks_changed") {
        void refresh();
      }
    },
    [refresh],
  );

  useSharedWebSocket(handleWSFrame, undefined, () => void refresh());

  async function handleSave(
    input: CreateWebhookInput | UpdateWebhookInput,
    id?: string,
  ) {
    if (id) {
      await updateWebhook(id, input as UpdateWebhookInput);
      setModalOpen(false);
      setEditing(null);
      await refresh();
      return;
    }
    const created = await createWebhook(input as CreateWebhookInput);
    setModalOpen(false);
    setEditing(null);
    setRevealed({ webhook: created.webhook, secret: created.secret });
    await refresh();
  }

  async function handleToggle(hook: Webhook) {
    setBusyId(hook.id);
    setError(null);
    try {
      await updateWebhook(hook.id, { enabled: !hook.enabled });
      await refresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to toggle webhook.");
    } finally {
      setBusyId(null);
    }
  }

  async function handleRotate(hook: Webhook) {
    setBusyId(hook.id);
    setError(null);
    try {
      const rotated = await rotateWebhookSecret(hook.id);
      setRevealed({ webhook: rotated.webhook, secret: rotated.secret });
      await refresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to rotate secret.");
    } finally {
      setBusyId(null);
    }
  }

  async function handleDelete(hook: Webhook) {
    setBusyId(hook.id);
    setError(null);
    try {
      await deleteWebhook(hook.id);
      await refresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to delete webhook.");
    } finally {
      setBusyId(null);
    }
  }

  return (
    <div
      role="tabpanel"
      id="panel-webhooks"
      aria-labelledby="schedules-tab-webhooks"
      data-testid="webhooks-section"
    >
      <div className="webhook-section-toolbar">
        <p className="muted text-xs m-0">
          Owner-managed inbound HTTP triggers at <code>POST /hooks/&lt;slug&gt;</code> for Apple Shortcuts, Home Assistant, and local scripts.
        </p>
        <button
          type="button"
          className="primary webhook-new-btn"
          data-testid="new-webhook-btn"
          onClick={() => {
            setEditing(null);
            setModalOpen(true);
          }}
        >
          <PlusIcon size={14} />
          <span>New Webhook</span>
        </button>
      </div>

      {error ? <div className="notice-banner error">{error}</div> : null}

      {loading ? (
        <div className="section-loading">
          <div className="spinner" />
          <p>Loading webhooks…</p>
        </div>
      ) : webhooks.length === 0 ? (
        <div className="empty-state-box">
          <h3>No inbound webhooks yet</h3>
          <p className="muted">
            Create a webhook to trigger Rune Weaver from Apple Shortcuts (via WireGuard), Home Assistant, or local scripts.
          </p>
          <button
            type="button"
            className="primary mt-3"
            onClick={() => {
              setEditing(null);
              setModalOpen(true);
            }}
          >
            Create Your First Webhook
          </button>
        </div>
      ) : (
        <div className="job-cards-list">
          {webhooks.map((hook) => {
            const busy = busyId === hook.id;
            const lastTriggered = hook.lastTriggeredAt
              ? formatRelativeAgo(Date.now() - new Date(hook.lastTriggeredAt).getTime())
              : "Never";
            return (
              <div
                key={hook.id}
                className={`schedule-card${hook.enabled ? "" : " disabled"}`}
                data-testid={`webhook-card-${hook.slug}`}
              >
                <div className="schedule-card-main">
                  <div className="schedule-card-title-row">
                    <h3 className="schedule-card-name">{hook.name}</h3>
                    <span className="trigger-badge font-mono">
                      POST /hooks/{hook.slug}
                    </span>
                    <span className="trigger-badge muted font-mono">
                      {hook.secretPrefix}
                    </span>
                    {hook.spaceId && spaceNames[hook.spaceId] ? (
                      <span className="trigger-badge agent">
                        {spaceNames[hook.spaceId]}
                      </span>
                    ) : null}
                  </div>
                  <p className="schedule-card-prompt">{hook.promptTemplate}</p>
                  <div className="schedule-card-meta text-xs muted">
                    <span>Limit: {hook.rateLimitPerMinute}/min</span>
                    <span>•</span>
                    <span>Triggered: {hook.triggerCount}</span>
                    <span>•</span>
                    <span>Last: {lastTriggered}</span>
                  </div>
                </div>

                <div className="schedule-card-actions">
                  <button
                    type="button"
                    className="ghost btn-sm"
                    disabled={busy}
                    onClick={() => void handleToggle(hook)}
                  >
                    {hook.enabled ? "Pause" : "Enable"}
                  </button>
                  <button
                    type="button"
                    className="ghost btn-sm webhook-icon-btn"
                    disabled={busy}
                    onClick={() => void handleRotate(hook)}
                    title="Rotate secret"
                    aria-label={`Rotate secret for ${hook.name}`}
                  >
                    <RefreshIcon size={13} />
                    <span>Rotate</span>
                  </button>
                  <button
                    type="button"
                    className="icon-button"
                    disabled={busy}
                    onClick={() => {
                      setEditing(hook);
                      setModalOpen(true);
                    }}
                    aria-label={`Edit ${hook.name}`}
                  >
                    <EditIcon size={14} />
                  </button>
                  <button
                    type="button"
                    className="icon-button danger"
                    disabled={busy}
                    onClick={() => void handleDelete(hook)}
                    aria-label={`Delete ${hook.name}`}
                  >
                    <TrashIcon size={14} />
                  </button>
                </div>
              </div>
            );
          })}
        </div>
      )}

      {modalOpen ? (
        <WebhookModal
          webhook={editing}
          onSave={handleSave}
          onClose={() => {
            setModalOpen(false);
            setEditing(null);
          }}
        />
      ) : null}

      {revealed ? (
        <WebhookSecretModal
          webhook={revealed.webhook}
          secret={revealed.secret}
          onClose={() => setRevealed(null)}
        />
      ) : null}
    </div>
  );
}
