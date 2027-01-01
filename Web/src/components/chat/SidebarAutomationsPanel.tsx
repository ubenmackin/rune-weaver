// Rune Weaver Dashboard — Automations tab view grouped by origin type with single-header disclosures.

import { useState, type ReactElement } from "react";
import type { SessionSummary } from "../../api";
import { ClockIcon, TargetIcon } from "../icons";
import SidebarDisclosureSection from "./SidebarDisclosureSection";
import { HeartbeatIcon, WebhookIcon } from "./sidebarIcons";
import {
  isGoalSession,
  isHeartbeatSession,
  isScheduledSession,
  isWebhookSession,
} from "./sidebarSpaceHelpers";

export const HEARTBEAT_DISPLAY_CAP = 10;

interface SidebarAutomationsPanelProps {
  sessions: SessionSummary[];
  renderSessionRow: (
    session: SessionSummary,
    opts: { isChild: boolean; showInlineSpaceDot?: boolean },
  ) => ReactElement;
  isExpanded: (key: string, defaultOpen?: boolean) => boolean;
  onToggleSection: (key: string, defaultOpen?: boolean) => void;
  onArchiveHeartbeats: (ids: string[]) => Promise<void> | void;
  archivingHeartbeats?: boolean;
  onOpenRuns?: () => void;
}

export default function SidebarAutomationsPanel({
  sessions,
  renderSessionRow,
  isExpanded,
  onToggleSection,
  onArchiveHeartbeats,
  archivingHeartbeats = false,
  onOpenRuns,
}: SidebarAutomationsPanelProps) {
  const [showAllHeartbeats, setShowAllHeartbeats] = useState(false);

  const scheduled: SessionSummary[] = [];
  const heartbeats: SessionSummary[] = [];
  const goals: SessionSummary[] = [];
  const webhooks: SessionSummary[] = [];

  for (const session of sessions) {
    if (isHeartbeatSession(session)) {
      heartbeats.push(session);
    } else if (isGoalSession(session)) {
      goals.push(session);
    } else if (isWebhookSession(session)) {
      webhooks.push(session);
    } else if (isScheduledSession(session)) {
      scheduled.push(session);
    }
  }

  const visibleHeartbeats = showAllHeartbeats
    ? heartbeats
    : heartbeats.slice(0, HEARTBEAT_DISPLAY_CAP);
  const hiddenHeartbeatCount = heartbeats.length - visibleHeartbeats.length;

  return (
    <div className="sidebar-automations-panel" data-testid="sidebar-automations-panel">
      {sessions.length === 0 ? (
        <p className="sidebar-muted">No automation runs</p>
      ) : (
        <>
          {scheduled.length > 0 ? (
            <SidebarDisclosureSection
              title="Scheduled"
              count={scheduled.length}
              isOpen={isExpanded("section:auto_scheduled", true)}
              onToggle={() => onToggleSection("section:auto_scheduled", true)}
              icon={<ClockIcon size={12} className="session-item-icon scheduled" />}
              testId="auto-section-scheduled"
            >
              {scheduled.map((session) =>
                renderSessionRow(session, { isChild: false }),
              )}
            </SidebarDisclosureSection>
          ) : null}

          {heartbeats.length > 0 ? (
            <SidebarDisclosureSection
              title="Heartbeats"
              count={heartbeats.length}
              isOpen={isExpanded("section:auto_heartbeats", false)}
              onToggle={() => onToggleSection("section:auto_heartbeats", false)}
              icon={<HeartbeatIcon size={12} className="session-item-icon heartbeat" />}
              testId="auto-section-heartbeats"
              actions={
                <button
                  type="button"
                  className="sidebar-clear-btn"
                  disabled={archivingHeartbeats}
                  onClick={() =>
                    void onArchiveHeartbeats(heartbeats.map((session) => session.id))
                  }
                  aria-label="Clear heartbeats"
                  title="Archive all heartbeat sessions"
                >
                  {archivingHeartbeats ? "Clearing…" : "Clear"}
                </button>
              }
            >
              {visibleHeartbeats.map((session) =>
                renderSessionRow(session, { isChild: false }),
              )}
              {hiddenHeartbeatCount > 0 ? (
                <button
                  type="button"
                  className="sidebar-heartbeats-show-all"
                  onClick={() => setShowAllHeartbeats(true)}
                >
                  Show all ({heartbeats.length})
                </button>
              ) : null}
              <div className="sidebar-heartbeats-note">
                <span>Last 24h &middot; </span>
                {onOpenRuns ? (
                  <button
                    type="button"
                    className="sidebar-heartbeats-link"
                    onClick={onOpenRuns}
                  >
                    Older in Runs &rarr;
                  </button>
                ) : (
                  <span>Older in Runs</span>
                )}
              </div>
            </SidebarDisclosureSection>
          ) : null}

          {goals.length > 0 ? (
            <SidebarDisclosureSection
              title="Goals"
              count={goals.length}
              isOpen={isExpanded("section:auto_goals", true)}
              onToggle={() => onToggleSection("section:auto_goals", true)}
              icon={<TargetIcon size={12} className="session-item-icon goal" />}
              testId="auto-section-goals"
            >
              {goals.map((session) =>
                renderSessionRow(session, { isChild: false }),
              )}
            </SidebarDisclosureSection>
          ) : null}

          {webhooks.length > 0 ? (
            <SidebarDisclosureSection
              title="Webhooks"
              count={webhooks.length}
              isOpen={isExpanded("section:auto_webhooks", true)}
              onToggle={() => onToggleSection("section:auto_webhooks", true)}
              icon={<WebhookIcon size={12} className="session-item-icon webhook" />}
              testId="auto-section-webhooks"
            >
              {webhooks.map((session) =>
                renderSessionRow(session, { isChild: false }),
              )}
            </SidebarDisclosureSection>
          ) : null}
        </>
      )}

      {onOpenRuns ? (
        <div className="sidebar-automations-footer">
          <button
            type="button"
            className="sidebar-automations-runs-btn"
            onClick={onOpenRuns}
          >
            View full history in Runs &rarr;
          </button>
        </div>
      ) : null}
    </div>
  );
}
