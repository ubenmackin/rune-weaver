// Rune Weaver Dashboard — Create / Edit modal for curated SKILL.md playbooks.

import { useEffect, useState, type FormEvent } from "react";
import { ApiError, type CreateSkillInput, type SkillDocument, type UpdateSkillInput } from "../api";
import Modal from "./Modal";

const MAX_BODY_BYTES = 32 * 1024;
const SLUG_PATTERN = /^[a-z0-9][a-z0-9-]{0,62}$/;

function toSlug(name: string): string {
  return name
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 63)
    .replace(/-+$/g, "");
}

interface SkillEditorModalProps {
  skillToEdit: SkillDocument | null;
  onCreate: (input: CreateSkillInput) => Promise<void>;
  onUpdate: (slug: string, input: UpdateSkillInput) => Promise<void>;
  onClose: () => void;
}

export default function SkillEditorModal({
  skillToEdit,
  onCreate,
  onUpdate,
  onClose,
}: SkillEditorModalProps) {
  const isEditing = skillToEdit !== null;
  const [name, setName] = useState(skillToEdit?.name ?? "");
  const [slug, setSlug] = useState(skillToEdit?.slug ?? "");
  const [slugTouched, setSlugTouched] = useState(isEditing);
  const [description, setDescription] = useState(skillToEdit?.description ?? "");
  const [body, setBody] = useState(skillToEdit?.body ?? "");
  const [enabled, setEnabled] = useState(skillToEdit?.enabled ?? true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!isEditing && !slugTouched) {
      setSlug(toSlug(name));
    }
  }, [name, isEditing, slugTouched]);

  const byteCount = new TextEncoder().encode(body).length;

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    const trimmedName = name.trim();
    const trimmedSlug = slug.trim();
    const trimmedBody = body.trim();
    if (!trimmedName) {
      setError("Playbook name is required.");
      return;
    }
    if (!SLUG_PATTERN.test(trimmedSlug)) {
      setError("Slug must use lowercase letters, numbers, and hyphens (1–63 characters).");
      return;
    }
    if (!trimmedBody) {
      setError("Playbook Markdown body is required.");
      return;
    }
    if (byteCount > MAX_BODY_BYTES) {
      setError(`Playbook body exceeds ${MAX_BODY_BYTES.toLocaleString()} bytes.`);
      return;
    }

    setSaving(true);
    setError(null);
    try {
      if (isEditing && skillToEdit) {
        await onUpdate(skillToEdit.slug, {
          name: trimmedName,
          description: description.trim(),
          body: trimmedBody,
          enabled,
        });
      } else {
        await onCreate({
          slug: trimmedSlug,
          name: trimmedName,
          description: description.trim(),
          body: trimmedBody,
          enabled,
        });
      }
      onClose();
    } catch (failure) {
      setError(
        failure instanceof ApiError
          ? failure.message
          : failure instanceof Error
            ? failure.message
            : "Failed to save playbook.",
      );
    } finally {
      setSaving(false);
    }
  }

  return (
    <Modal
      label={isEditing ? "Edit Playbook" : "New Playbook"}
      onClose={() => {
        if (!saving) onClose();
      }}
    >
      <form className="skill-editor-form" onSubmit={(e) => void handleSubmit(e)}>
        <h3>{isEditing ? "Edit Playbook" : "New Playbook"}</h3>
        <p className="muted text-xs">
          Playbooks are saved as Markdown (SKILL.md). They guide how the agent approaches a task
          and never grant tool or permission changes.
        </p>

        {error ? <div className="notice-banner error">{error}</div> : null}

        <label className="form-field">
          <span>Name</span>
          <input
            type="text"
            value={name}
            onChange={(e) => setName(e.target.value)}
            placeholder="Weekly Inbox Triage"
            maxLength={100}
            required
          />
        </label>

        <label className="form-field">
          <span>Slug</span>
          <input
            type="text"
            value={slug}
            onChange={(e) => {
              setSlugTouched(true);
              setSlug(e.target.value.toLowerCase());
            }}
            placeholder="weekly-inbox-triage"
            disabled={isEditing}
            maxLength={63}
            required
          />
        </label>

        <label className="form-field">
          <span>When to use (short description)</span>
          <input
            type="text"
            value={description}
            onChange={(e) => setDescription(e.target.value)}
            placeholder="Use when reviewing and prioritizing unread weekly emails."
            maxLength={240}
          />
        </label>

        <label className="form-field">
          <span>Instructions (Markdown)</span>
          <textarea
            className="skill-editor-body"
            value={body}
            onChange={(e) => setBody(e.target.value)}
            placeholder={"1. Check unread messages from the past 7 days.\n2. Group by action required vs FYI."}
            required
          />
          <div className="skill-editor-meta">
            <span>Loaded on demand via skill.read</span>
            <span>
              {byteCount.toLocaleString()} / {MAX_BODY_BYTES.toLocaleString()} bytes
            </span>
          </div>
        </label>

        <label className="checkbox-row">
          <input
            type="checkbox"
            checked={enabled}
            onChange={(e) => setEnabled(e.target.checked)}
          />
          <span>Enabled in agent playbook catalog</span>
        </label>

        <div className="modal-actions">
          <button type="button" className="btn" onClick={onClose} disabled={saving}>
            Cancel
          </button>
          <button type="submit" className="primary" disabled={saving}>
            {saving ? "Saving…" : isEditing ? "Save Changes" : "Create Playbook"}
          </button>
        </div>
      </form>
    </Modal>
  );
}
