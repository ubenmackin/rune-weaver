// Rune Weaver Dashboard — One-time webhook secret reveal with curl & Apple Shortcuts snippets.

import { useState } from "react";
import type { Webhook } from "../api";
import Modal from "./Modal";
import { CheckIcon, CloseIcon, CopyIcon } from "./icons";

interface WebhookSecretModalProps {
  webhook: Webhook;
  secret: string;
  onClose: () => void;
}

export default function WebhookSecretModal({
  webhook,
  secret,
  onClose,
}: WebhookSecretModalProps) {
  const [copiedKey, setCopiedKey] = useState<string | null>(null);
  const origin =
    typeof window !== "undefined" && window.location?.origin
      ? window.location.origin
      : "http://127.0.0.1:8082";
  const endpoint = `${origin}/hooks/${webhook.slug}`;
  const curlAsync = `curl -X POST "${endpoint}" \\\n  -H "X-RuneWeaver-Hook-Secret: ${secret}" \\\n  -H "Content-Type: application/json" \\\n  -d '{"note":"Hello from webhook"}'`;
  const curlSync = `curl -X POST "${endpoint}?wait=true" \\\n  -H "X-RuneWeaver-Hook-Secret: ${secret}" \\\n  -H "Content-Type: application/json" \\\n  -d '{"note":"Need an immediate reply"}'`;

  async function copy(key: string, text: string) {
    try {
      await navigator.clipboard.writeText(text);
      setCopiedKey(key);
      setTimeout(() => setCopiedKey((prev) => (prev === key ? null : prev)), 2000);
    } catch {
      // Clipboard API may be unavailable in non-secure contexts.
    }
  }

  return (
    <Modal
      label="Webhook secret"
      onClose={onClose}
      containerClassName="modal-container webhook-secret-modal"
    >
      <div className="modal-header">
        <h3>Save Your Webhook Secret</h3>
        <button
          type="button"
          className="icon-button"
          onClick={onClose}
          aria-label="Close"
        >
          <CloseIcon size={16} />
        </button>
      </div>

      <div className="modal-body webhook-form-body">
        <div className="notice-banner" data-testid="webhook-secret-warning">
          This secret is shown <strong>only once</strong>. Rune Weaver stores only its SHA-256 digest. Rotate it later if you lose it.
        </div>

        <div className="webhook-snippet-block">
          <div className="webhook-snippet-header">
            <span className="text-xs font-semibold">X-RuneWeaver-Hook-Secret</span>
            <button
              type="button"
              className="ghost btn-sm webhook-copy-btn"
              onClick={() => void copy("secret", secret)}
              aria-label="Copy webhook secret"
            >
              {copiedKey === "secret" ? <CheckIcon size={12} /> : <CopyIcon size={12} />}
              <span>{copiedKey === "secret" ? "Copied" : "Copy"}</span>
            </button>
          </div>
          <code className="webhook-code-box font-mono" data-testid="webhook-raw-secret">
            {secret}
          </code>
        </div>

        <div className="webhook-snippet-block">
          <div className="webhook-snippet-header">
            <span className="text-xs font-semibold">curl (async 202)</span>
            <button
              type="button"
              className="ghost btn-sm webhook-copy-btn"
              onClick={() => void copy("async", curlAsync)}
              aria-label="Copy async curl command"
            >
              {copiedKey === "async" ? <CheckIcon size={12} /> : <CopyIcon size={12} />}
              <span>{copiedKey === "async" ? "Copied" : "Copy"}</span>
            </button>
          </div>
          <pre className="webhook-code-box font-mono">{curlAsync}</pre>
        </div>

        <div className="webhook-snippet-block">
          <div className="webhook-snippet-header">
            <span className="text-xs font-semibold">curl (sync ?wait=true, 30s cap)</span>
            <button
              type="button"
              className="ghost btn-sm webhook-copy-btn"
              onClick={() => void copy("sync", curlSync)}
              aria-label="Copy sync curl command"
            >
              {copiedKey === "sync" ? <CheckIcon size={12} /> : <CopyIcon size={12} />}
              <span>{copiedKey === "sync" ? "Copied" : "Copy"}</span>
            </button>
          </div>
          <pre className="webhook-code-box font-mono">{curlSync}</pre>
        </div>

        <div className="webhook-shortcuts-guide">
          <h4 className="text-sm font-semibold m-0">Apple Shortcuts Setup (WireGuard)</h4>
          <ol className="text-xs muted webhook-shortcuts-steps">
            <li>Add <strong>Get Contents of URL</strong> pointing to <code>{endpoint}?wait=true</code>.</li>
            <li>Set <strong>Method</strong> to <code>POST</code> and add header <code>X-RuneWeaver-Hook-Secret</code> (or your owner <code>Authorization: Bearer …</code> token).</li>
            <li>Set <strong>Request Body</strong> to JSON with your shortcut input.</li>
            <li>Add <strong>Get Dictionary Value</strong> for key <code>response</code>, then <strong>Show Result</strong> or <strong>Speak Text</strong>.</li>
          </ol>
        </div>
      </div>

      <div className="modal-footer">
        <button type="button" className="primary" onClick={onClose}>
          I Saved It
        </button>
      </div>
    </Modal>
  );
}
