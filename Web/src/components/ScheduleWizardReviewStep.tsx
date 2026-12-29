// Rune Weaver Dashboard — Step 4 review summary card for ScheduleWizardModal.

import type { EventRule } from "../api";
import type { TriggerType } from "./scheduleWizardConfig";
import { effectiveCron } from "./scheduleWizardConfig";

interface ScheduleWizardReviewStepProps {
  name: string;
  triggerType: TriggerType;
  runAtLocal: string;
  expiresAtLocal: string;
  selectedPreset: string;
  customCron: string;
  pollAccount: string;
  pollMailbox: string;
  pollIntervalText: string;
  calendarLeadTimeMinutes: number;
  selectedCalendars: string[];
  predicatePreview: string;
  misfirePolicy: "strict" | "catch_up";
  rules: EventRule[];
  enabled: boolean;
  budgetReviewText: string;
  prompt: string;
}

// Local time plus UTC ISO so the exact instant survives timezone/DST ambiguity.
function formatLocalAndUTC(value: string): string {
  const parsed = new Date(value);
  if (Number.isNaN(parsed.getTime())) return parsed.toLocaleString();
  return `${parsed.toLocaleString()} (${parsed.toISOString()} UTC)`;
}

export default function ScheduleWizardReviewStep({
  name,
  triggerType,
  runAtLocal,
  expiresAtLocal,
  selectedPreset,
  customCron,
  pollAccount,
  pollMailbox,
  pollIntervalText,
  calendarLeadTimeMinutes,
  selectedCalendars,
  predicatePreview,
  misfirePolicy,
  rules,
  enabled,
  budgetReviewText,
  prompt,
}: ScheduleWizardReviewStepProps) {
  return (
    <div className="wizard-step">
      <h4>Review Schedule Details</h4>
      <div className="review-card">
        <div className="review-row">
          <span className="review-label">Job Name:</span>
          <strong>{name}</strong>
        </div>
        <div className="review-row">
          <span className="review-label">Type:</span>
          <span>
            {triggerType === "oneoff"
              ? "One-Time Check-In"
              : triggerType === "cron"
              ? "Scheduled Time"
              : triggerType === "email"
              ? "Email Watcher"
              : triggerType === "messages"
              ? "Messages Watcher"
              : "Calendar Watcher"}
          </span>
        </div>
        <div className="review-row">
          <span className="review-label">Trigger:</span>
          <span className="font-mono">
            {triggerType === "oneoff"
              ? runAtLocal ? formatLocalAndUTC(runAtLocal) : "…"
              : triggerType === "cron"
              ? effectiveCron(selectedPreset, customCron)
              : triggerType === "email"
              ? `Watches ${pollAccount || "…"} (${pollMailbox || (pollAccount.trim() === "*" ? "every mailbox" : "…")}) every ${pollIntervalText.trim() || "…"}s`
              : triggerType === "messages"
              ? `Watches Messages every ${pollIntervalText.trim() || "…"}s`
              : `Watches Calendar (lead time ${calendarLeadTimeMinutes}m)`}
          </span>
        </div>
        {triggerType === "cron" && expiresAtLocal ? (
          <div className="review-row">
            <span className="review-label">Ends:</span>
            <span>{formatLocalAndUTC(expiresAtLocal)}</span>
          </div>
        ) : null}
        {(triggerType === "cron" || triggerType === "oneoff") && (
          <div className="review-row">
            <span className="review-label">If Missed:</span>
            <span>
              {misfirePolicy === "catch_up"
                ? "Run as soon as possible (Catch up once)"
                : "Skip if missed (Strict schedule)"}
            </span>
          </div>
        )}
        {triggerType === "email" ? (
          <div className="review-row">
            <span className="review-label">Filters:</span>
            <span>{predicatePreview}</span>
          </div>
        ) : null}
        {triggerType === "calendar" ? (
          <div className="review-row">
            <span className="review-label">Calendars:</span>
            <span>
              {selectedCalendars.length > 0
                ? selectedCalendars.join(", ")
                : "All calendars"}
            </span>
          </div>
        ) : null}
        {rules.length > 0 && (
          <div className="review-row">
            <span className="review-label">Rules:</span>
            <span>
              {rules.length} custom rules ({rules.map((r) => r.name).join(", ")})
            </span>
          </div>
        )}
        <div className="review-row">
          <span className="review-label">Status:</span>
          <span>{enabled ? "Active (Enabled)" : "Paused (Disabled)"}</span>
        </div>
        <div className="review-row">
          <span className="review-label">Tool budget:</span>
          <span>{budgetReviewText}</span>
        </div>
        <div className="review-section mt-3">
          <span className="review-label">
            {rules.length > 0 ? "Fallback Prompt:" : "Agent Prompt:"}
          </span>
          <div className="prompt-preview-box">
            {prompt || (rules.length > 0 ? "(None configured: unmatched events ignored)" : "(Empty)")}
          </div>
        </div>
      </div>
    </div>
  );
}
