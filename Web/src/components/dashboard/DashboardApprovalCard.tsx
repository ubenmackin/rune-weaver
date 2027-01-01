// Rune Weaver Dashboard — Extracted Needs Your Action approval card with stacked right rail.

import type { ImpactSeverity, PermissionRequest, TrustDuration } from "../../api";
import BashTierLine from "../BashTierLine";
import { resolveSandboxSummary } from "../InlineApprovalBanner";
import {
  deriveRequestTarget,
  durationOptionsFor,
  truncateTarget,
} from "../../approvalsShared";
import { useSplitMenu } from "../../useSplitMenu";
import {
  ApprovalsIcon,
  CheckIcon,
  CloseIcon,
  MessageSquareIcon,
} from "../icons";
import { formatApprovalSummary } from "./approvalSummary";

// One-shot (coerced-tool) requests, mirroring the engine's oneShotToolNames in ApprovalQueue: any
// durable tier on them coerces to thisTime and mints no rule, so a standing deny on one is a dead
// vote.
export const ONE_SHOT_TOOL_NAMES: ReadonlySet<string> = new Set([
  "engine.continue",
  "question.ask",
  "desktop.resume",
  "behavior.brake",
]);

// Full duration and scope options live in the Approvals Inbox, so every approval card routes there.
export function OpenInboxLink({ req }: { req: PermissionRequest }) {
  return (
    <a
      href="#approvals"
      className="btn-link open-inbox-link"
      title={`Open ${req.toolName} in the Approvals Inbox for duration and scope options`}
    >
      <ApprovalsIcon size={13} />
      <span>Open in Inbox</span>
    </a>
  );
}

export interface DashboardApprovalCardProps {
  req: PermissionRequest;
  severity: ImpactSeverity;
  severityBadgeText: string;
  toolBadgeText: string;
  descriptionText: string;
  useDedicatedDescription?: boolean;
  argSummary: string | null;
  cardClassName?: string;
  isBusy: boolean;
  onOpenSession?: (sessionId: string) => void;
  onDecide: (req: PermissionRequest, approved: boolean, duration: TrustDuration) => void;
}

// Generic approval card with concise summary on the left and stacked duration-only
// Approve / Deny split buttons in a right-hand rail.
export default function DashboardApprovalCard({
  req,
  severity,
  severityBadgeText,
  toolBadgeText,
  descriptionText,
  useDedicatedDescription = false,
  argSummary,
  cardClassName,
  isBusy,
  onOpenSession,
  onDecide,
}: DashboardApprovalCardProps) {
  const isOneShot = ONE_SHOT_TOOL_NAMES.has(req.toolName);
  const allowOptions = durationOptionsFor(req);
  const derivedTarget = deriveRequestTarget(req);
  const summary = useDedicatedDescription
    ? { headline: descriptionText, detail: null, isMonospaceHeadline: false }
    : formatApprovalSummary(req);

  const {
    allowOpen,
    denyOpen,
    allowGroupRef,
    denyGroupRef,
    allowChevronRef,
    denyChevronRef,
    allowItemRefs,
    denyItemRef,
    toggleAllow,
    toggleDeny,
    closeAllowMenu,
    closeDenyMenu,
    handleAllowMenuKeyDown,
    handleDenyMenuKeyDown,
    setFocusedIndex,
  } = useSplitMenu(allowOptions.length);

  const hasOpenMenu = allowOpen || denyOpen;

  function handlePickAllow(value: TrustDuration) {
    closeAllowMenu(false);
    onDecide(req, true, value);
  }

  function handlePickDenyAlways() {
    closeDenyMenu(false);
    onDecide(req, false, "forever");
  }

  const cardClasses = [
    "action-card",
    `severity-${severity}`,
    cardClassName ?? "",
    hasOpenMenu ? "has-open-menu" : "",
  ]
    .filter(Boolean)
    .join(" ");

  return (
    <article className={cardClasses}>
      <div className="action-card-header">
        <div className="action-card-title-row">
          <span className={`badge severity-badge severity-${severity}`}>
            {severityBadgeText}
          </span>
          <span className="tool-name-badge">{toolBadgeText}</span>
        </div>
        <div className="action-card-header-links">
          {req.sessionID ? (
            <button
              type="button"
              className="btn-link open-session-link"
              onClick={() => onOpenSession?.(req.sessionID!)}
              title="Open chat thread for this approval"
            >
              <MessageSquareIcon size={13} />
              <span>Open Thread</span>
            </button>
          ) : null}
          <OpenInboxLink req={req} />
        </div>
      </div>

      <div className="action-card-layout">
        <div className="action-card-body">
          <p
            className={`action-card-desc${summary.isMonospaceHeadline ? " action-card-desc-mono" : ""}`}
          >
            {summary.headline}
          </p>
          {summary.detail ? (
            <p className="action-card-detail">{summary.detail}</p>
          ) : null}
          <BashTierLine summary={resolveSandboxSummary(req)} />
          {derivedTarget ? (
            <p className="action-target-line">
              <span className="action-target-label">Target:</span>{" "}
              <code className="action-target-value" title={derivedTarget}>
                {truncateTarget(derivedTarget)}
              </code>
            </p>
          ) : null}
          {argSummary ? (
            <details className="action-args-details">
              <summary className="action-args-summary">
                <span>View arguments</span>
              </summary>
              <div className="action-args-preview">
                <code>{argSummary}</code>
              </div>
            </details>
          ) : null}
          <p className="action-card-once-note">
            Duration applies to this target only. Scope editing lives in the Inbox.
          </p>
        </div>

        <div className="action-card-rail action-card-buttons">
          <div
            className="split-allow-group"
            ref={allowGroupRef}
            onKeyDown={handleAllowMenuKeyDown}
          >
            <button
              type="button"
              className="btn btn-primary approve-action-btn split-allow-main"
              onClick={() => onDecide(req, true, "thisTime")}
              disabled={isBusy}
              aria-label={`Approve once for ${req.toolName}`}
            >
              <CheckIcon size={15} />
              <span>{isBusy ? "Approving…" : "Approve once"}</span>
            </button>
            <button
              ref={allowChevronRef}
              type="button"
              className="btn btn-primary split-allow-chevron"
              disabled={isBusy}
              aria-haspopup="menu"
              aria-expanded={allowOpen}
              aria-label={`Allow options for ${req.toolName}`}
              onClick={toggleAllow}
            >
              <span aria-hidden="true">▾</span>
            </button>
            {allowOpen && !isBusy ? (
              <ul className="split-allow-menu" role="menu">
                {allowOptions.map((option, index) => (
                  <li key={option.value} role="none">
                    <button
                      ref={(node) => {
                        allowItemRefs.current[index] = node;
                      }}
                      type="button"
                      role="menuitem"
                      className="split-allow-menu-item"
                      onClick={() => handlePickAllow(option.value)}
                      onFocus={() => setFocusedIndex(index)}
                    >
                      {option.label}
                    </button>
                  </li>
                ))}
              </ul>
            ) : null}
          </div>

          <div
            className="split-deny-group"
            ref={denyGroupRef}
            onKeyDown={handleDenyMenuKeyDown}
          >
            <button
              type="button"
              className="btn reject-action-btn split-deny-main"
              onClick={() => onDecide(req, false, "thisTime")}
              disabled={isBusy}
              aria-label={`Deny ${req.toolName}`}
            >
              <CloseIcon size={15} />
              <span>{isBusy ? "Denying…" : "Deny"}</span>
            </button>
            {!isOneShot ? (
              <button
                ref={denyChevronRef}
                type="button"
                className="btn reject-action-btn split-deny-chevron"
                disabled={isBusy}
                aria-haspopup="menu"
                aria-expanded={denyOpen}
                aria-label={`Deny options for ${req.toolName}`}
                onClick={toggleDeny}
              >
                <span aria-hidden="true">▾</span>
              </button>
            ) : null}
            {denyOpen && !isBusy && !isOneShot ? (
              <ul className="split-allow-menu" role="menu">
                <li role="none">
                  <button
                    ref={denyItemRef}
                    type="button"
                    role="menuitem"
                    className="split-allow-menu-item split-allow-menu-item-danger"
                    onClick={handlePickDenyAlways}
                  >
                    Deny always
                  </button>
                </li>
              </ul>
            ) : null}
          </div>
        </div>
      </div>
    </article>
  );
}
