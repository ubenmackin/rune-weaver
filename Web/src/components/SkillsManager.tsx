// Rune Weaver Dashboard — Work → Playbooks manager for curated SKILL.md procedures.

import { useCallback, useEffect, useMemo, useState } from "react";
import {
  ApiError,
  createSkill,
  deleteSkill,
  getSkill,
  listSkills,
  updateSkill,
  type CreateSkillInput,
  type SkillDocument,
  type SkillSummary,
  type UpdateSkillInput,
} from "../api";
import { useSharedWebSocket, type WSIncomingFrame } from "../hooks/useSharedWebSocket";
import Modal from "./Modal";
import SkillEditorModal from "./SkillEditorModal";
import { EditIcon, PlusIcon, TrashIcon } from "./icons";

export default function SkillsManager() {
  const [skills, setSkills] = useState<SkillSummary[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [query, setQuery] = useState("");
  const [editorOpen, setEditorOpen] = useState(false);
  const [editingSkill, setEditingSkill] = useState<SkillDocument | null>(null);
  const [loadingSlug, setLoadingSlug] = useState<string | null>(null);
  const [togglingSlug, setTogglingSlug] = useState<string | null>(null);
  const [pendingDelete, setPendingDelete] = useState<SkillSummary | null>(null);
  const [deletingSlug, setDeletingSlug] = useState<string | null>(null);

  const refresh = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const response = await listSkills(true);
      setSkills(response.skills ?? []);
    } catch (failure) {
      setError(failure instanceof ApiError ? failure.message : "Failed to load playbooks.");
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  const handleWSFrame = useCallback(
    (frame: WSIncomingFrame) => {
      const type = (frame as { type?: string }).type;
      if (type === "skills_changed") {
        void refresh();
      }
    },
    [refresh],
  );

  useSharedWebSocket(handleWSFrame, undefined, () => void refresh());

  const filtered = useMemo(() => {
    const trimmed = query.trim().toLowerCase();
    if (!trimmed) return skills;
    return skills.filter(
      (s) =>
        s.name.toLowerCase().includes(trimmed) ||
        s.slug.toLowerCase().includes(trimmed) ||
        s.description.toLowerCase().includes(trimmed),
    );
  }, [skills, query]);

  async function handleOpenEdit(summary: SkillSummary) {
    setLoadingSlug(summary.slug);
    setError(null);
    try {
      const doc = await getSkill(summary.slug);
      setEditingSkill(doc);
      setEditorOpen(true);
    } catch (failure) {
      setError(failure instanceof ApiError ? failure.message : "Failed to read playbook.");
    } finally {
      setLoadingSlug(null);
    }
  }

  async function handleToggleEnabled(summary: SkillSummary) {
    setTogglingSlug(summary.slug);
    setError(null);
    try {
      await updateSkill(summary.slug, { enabled: !summary.enabled });
      await refresh();
    } catch (failure) {
      setError(failure instanceof ApiError ? failure.message : "Failed to update playbook.");
    } finally {
      setTogglingSlug(null);
    }
  }

  async function handleCreate(input: CreateSkillInput) {
    await createSkill(input);
    await refresh();
  }

  async function handleUpdate(slug: string, input: UpdateSkillInput) {
    await updateSkill(slug, input);
    await refresh();
  }

  async function confirmDelete() {
    if (!pendingDelete) return;
    setDeletingSlug(pendingDelete.slug);
    setError(null);
    try {
      await deleteSkill(pendingDelete.slug);
      setPendingDelete(null);
      await refresh();
    } catch (failure) {
      setError(failure instanceof ApiError ? failure.message : "Failed to delete playbook.");
    } finally {
      setDeletingSlug(null);
    }
  }

  return (
    <section className="skills-page" aria-label="Playbooks">
      <div className="skills-header">
        <div>
          <h2>Playbooks</h2>
          <p className="skills-subtitle">
            Curated Markdown procedures loaded on demand via <code>skill.read</code>. Playbooks
            never grant tools or permissions.
          </p>
        </div>
        <button
          type="button"
          className="primary"
          onClick={() => {
            setEditingSkill(null);
            setEditorOpen(true);
          }}
        >
          <PlusIcon size={14} />
          <span>New Playbook</span>
        </button>
      </div>

      <div className="skills-toolbar">
        <input
          type="search"
          className="skills-search"
          aria-label="Search playbooks"
          placeholder="Search playbooks…"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
        />
        <span className="muted text-xs">
          {skills.filter((s) => s.enabled).length} enabled · {skills.length} total
        </span>
      </div>

      {error ? <div className="notice-banner error">{error}</div> : null}

      {loading && skills.length === 0 ? (
        <p className="muted">Loading playbooks…</p>
      ) : filtered.length === 0 ? (
        <div className="empty-state-box">
          <h3>{skills.length === 0 ? "No playbooks yet" : "No matching playbooks"}</h3>
          <p className="muted">
            {skills.length === 0
              ? "Save repeatable workflows as SKILL.md playbooks so the agent follows your exact steps on demand."
              : "Try a different search filter."}
          </p>
          {skills.length === 0 ? (
            <button
              type="button"
              className="primary mt-3"
              onClick={() => {
                setEditingSkill(null);
                setEditorOpen(true);
              }}
            >
              <PlusIcon size={14} />
              <span>Create First Playbook</span>
            </button>
          ) : null}
        </div>
      ) : (
        <div className="skills-grid">
          {filtered.map((skill) => (
            <article
              key={skill.slug}
              className={`skill-card ${skill.enabled ? "" : "is-disabled"}`}
            >
              <div className="skill-card-head">
                <div>
                  <h3 className="skill-card-title">{skill.name}</h3>
                  <span className="skill-card-slug">{skill.slug}</span>
                </div>
                <label className="checkbox-row text-xs">
                  <input
                    type="checkbox"
                    aria-label={`Enable ${skill.name}`}
                    checked={skill.enabled}
                    disabled={togglingSlug === skill.slug}
                    onChange={() => void handleToggleEnabled(skill)}
                  />
                  <span>{skill.enabled ? "On" : "Off"}</span>
                </label>
              </div>
              <p className="skill-card-desc">
                {skill.description || "No description provided."}
              </p>
              <div className="skill-card-footer">
                <div className="skill-card-badges">
                  <span
                    className={`skill-source-badge ${skill.source === "agent" ? "is-agent" : ""}`}
                  >
                    {skill.source === "agent" ? "Agent" : "Owner"}
                  </span>
                </div>
                <div className="skill-card-actions">
                  <button
                    type="button"
                    className="btn"
                    onClick={() => void handleOpenEdit(skill)}
                    disabled={loadingSlug === skill.slug}
                    aria-label={`Edit ${skill.name}`}
                  >
                    <EditIcon size={13} />
                    <span>Edit</span>
                  </button>
                  <button
                    type="button"
                    className="btn danger-ghost"
                    onClick={() => setPendingDelete(skill)}
                    aria-label={`Delete ${skill.name}`}
                  >
                    <TrashIcon size={13} />
                  </button>
                </div>
              </div>
            </article>
          ))}
        </div>
      )}

      {editorOpen ? (
        <SkillEditorModal
          skillToEdit={editingSkill}
          onCreate={handleCreate}
          onUpdate={handleUpdate}
          onClose={() => {
            setEditorOpen(false);
            setEditingSkill(null);
          }}
        />
      ) : null}

      {pendingDelete ? (
        <Modal
          label="Confirm delete playbook"
          onClose={() => {
            if (!deletingSlug) setPendingDelete(null);
          }}
        >
          <h3>Delete playbook “{pendingDelete.name}”?</h3>
          <p className="muted">
            This removes <code>~/.runeweaver/skills/{pendingDelete.slug}/SKILL.md</code>.
          </p>
          <div className="modal-actions">
            <button
              type="button"
              className="btn"
              onClick={() => setPendingDelete(null)}
              disabled={deletingSlug !== null}
            >
              Cancel
            </button>
            <button
              type="button"
              className="danger"
              onClick={() => void confirmDelete()}
              disabled={deletingSlug !== null}
            >
              {deletingSlug ? "Deleting…" : "Delete Playbook"}
            </button>
          </div>
        </Modal>
      ) : null}
    </section>
  );
}
