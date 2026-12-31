// Rune Weaver Dashboard — Create / Edit modal for owner-managed inbound webhooks.

import { useEffect, useState, type FormEvent } from "react";
import {
  listSpaces,
  slugifyWebhookName,
  WEBHOOK_DEFAULT_RATE_LIMIT,
  WEBHOOK_MAX_RATE_LIMIT,
  WEBHOOK_MIN_RATE_LIMIT,
  type CreateWebhookInput,
  type SpaceSummary,
  type UpdateWebhookInput,
  type Webhook,
} from "../api";
import Modal from "./Modal";
import { CloseIcon } from "./icons";

interface WebhookModalProps {
  webhook?: Webhook | null;
  onSave: (
    input: CreateWebhookInput | UpdateWebhookInput,
    id?: string,
  ) => Promise<void>;
  onClose: () => void;
}

export default function WebhookModal({
  webhook,
  onSave,
  onClose,
}: WebhookModalProps) {
  const isEditing = Boolean(webhook);
  const [name, setName] = useState(webhook?.name ?? "");
  const [slug, setSlug] = useState(webhook?.slug ?? "");
  const [slugTouched, setSlugTouched] = useState(Boolean(webhook));
  const [promptTemplate, setPromptTemplate] = useState(
    webhook?.promptTemplate ?? "",
  );
  const [spaceId, setSpaceId] = useState(webhook?.spaceId ?? "");
  const [rateLimit, setRateLimit] = useState<string>(
    String(webhook?.rateLimitPerMinute ?? WEBHOOK_DEFAULT_RATE_LIMIT),
  );
  const [maxToolIterations, setMaxToolIterations] = useState<string>(
    webhook?.maxToolIterations != null ? String(webhook.maxToolIterations) : "",
  );
  const [spaces, setSpaces] = useState<SpaceSummary[]>([]);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    void listSpaces()
      .then((res) => setSpaces(res.spaces ?? []))
      .catch(() => setSpaces([]));
  }, []);

  function handleNameChange(value: string) {
    setName(value);
    if (!slugTouched) {
      setSlug(slugifyWebhookName(value));
    }
  }

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    const trimmedName = name.trim();
    const trimmedSlug = slug.trim().toLowerCase();
    const trimmedPrompt = promptTemplate.trim();
    if (!trimmedName || !trimmedSlug || !trimmedPrompt) {
      setError("Name, slug, and prompt instructions are required.");
      return;
    }
    const parsedRate = Number(rateLimit);
    if (
      !Number.isInteger(parsedRate) ||
      parsedRate < WEBHOOK_MIN_RATE_LIMIT ||
      parsedRate > WEBHOOK_MAX_RATE_LIMIT
    ) {
      setError(
        `Rate limit must be between ${WEBHOOK_MIN_RATE_LIMIT} and ${WEBHOOK_MAX_RATE_LIMIT} per minute.`,
      );
      return;
    }
    const trimmedRounds = maxToolIterations.trim();
    const parsedRounds = trimmedRounds ? Number(trimmedRounds) : null;
    if (
      parsedRounds !== null &&
      (!Number.isInteger(parsedRounds) || parsedRounds < 1 || parsedRounds > 100)
    ) {
      setError("Max tool rounds must be between 1 and 100.");
      return;
    }

    setSaving(true);
    setError(null);
    try {
      if (isEditing && webhook) {
        const payload: UpdateWebhookInput = {
          name: trimmedName,
          slug: trimmedSlug,
          promptTemplate: trimmedPrompt,
          rateLimitPerMinute: parsedRate,
          ...(spaceId ? { spaceId } : { clearSpace: true }),
          ...(parsedRounds !== null
            ? { maxToolIterations: parsedRounds }
            : { clearMaxToolIterations: true }),
        };
        await onSave(payload, webhook.id);
      } else {
        const payload: CreateWebhookInput = {
          name: trimmedName,
          slug: trimmedSlug,
          promptTemplate: trimmedPrompt,
          enabled: true,
          rateLimitPerMinute: parsedRate,
          ...(spaceId ? { spaceId } : {}),
          ...(parsedRounds !== null ? { maxToolIterations: parsedRounds } : {}),
        };
        await onSave(payload);
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to save webhook.");
    } finally {
      setSaving(false);
    }
  }

  return (
    <Modal
      label={isEditing ? "Edit webhook" : "Create webhook"}
      onClose={onClose}
      containerClassName="modal-container"
    >
      <div className="modal-header">
        <h3>{isEditing ? "Edit Webhook" : "New Inbound Webhook"}</h3>
        <button
          type="button"
          className="icon-button"
          onClick={onClose}
          aria-label="Close"
        >
          <CloseIcon size={16} />
        </button>
      </div>
      <form onSubmit={(e) => void handleSubmit(e)}>
        <div className="modal-body webhook-form-body">
          {error ? <div className="notice-banner error">{error}</div> : null}

          <label className="form-label">
            Name
            <input
              type="text"
              aria-label="Webhook name"
              placeholder="Morning Briefing Shortcut"
              value={name}
              onChange={(e) => handleNameChange(e.target.value)}
              required
            />
          </label>

          <label className="form-label">
            Endpoint Slug
            <div className="webhook-slug-input-row">
              <span className="webhook-slug-prefix font-mono text-xs muted">
                /hooks/
              </span>
              <input
                type="text"
                aria-label="Webhook slug"
                className="font-mono"
                placeholder="morning-briefing"
                value={slug}
                onChange={(e) => {
                  setSlugTouched(true);
                  setSlug(e.target.value.toLowerCase());
                }}
                required
              />
            </div>
            <span className="muted text-xs">
              Lowercase letters, numbers, and hyphens only (2–64 chars).
            </span>
          </label>

          <label className="form-label">
            Prompt Instructions (trusted)
            <textarea
              rows={3}
              aria-label="Webhook prompt instructions"
              placeholder="Summarize the incoming payload and give me a quick 2-sentence answer."
              value={promptTemplate}
              onChange={(e) => setPromptTemplate(e.target.value)}
              required
            />
            <span className="muted text-xs">
              Inbound request payloads are always wrapped as untrusted data below these instructions.
            </span>
          </label>

          <div className="form-grid">
            <label className="form-label">
              Space (optional)
              <select
                aria-label="Webhook Space"
                value={spaceId}
                onChange={(e) => setSpaceId(e.target.value)}
              >
                <option value="">No Space</option>
                {spaces.map((space) => (
                  <option key={space.id} value={space.id}>
                    {space.name}
                  </option>
                ))}
              </select>
            </label>

            <label className="form-label">
              Rate Limit / min
              <input
                type="number"
                aria-label="Rate limit per minute"
                min={WEBHOOK_MIN_RATE_LIMIT}
                max={WEBHOOK_MAX_RATE_LIMIT}
                value={rateLimit}
                onChange={(e) => setRateLimit(e.target.value)}
                required
              />
            </label>

            <label className="form-label">
              Max Tool Rounds (optional)
              <input
                type="number"
                aria-label="Max tool rounds"
                min={1}
                max={100}
                placeholder="Default (10)"
                value={maxToolIterations}
                onChange={(e) => setMaxToolIterations(e.target.value)}
              />
            </label>
          </div>
        </div>

        <div className="modal-footer">
          <button type="button" className="ghost" onClick={onClose}>
            Cancel
          </button>
          <button type="submit" className="primary" disabled={saving}>
            {saving
              ? "Saving…"
              : isEditing
                ? "Save Changes"
                : "Create Webhook"}
          </button>
        </div>
      </form>
    </Modal>
  );
}
