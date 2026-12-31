// Rune Weaver Dashboard — Compact trigger and provenance badges for SchedulerManager rows.

import type { SchedulerJob } from "../api";
import { formatRelativeAgo } from "../relativeTime";
import { CalendarIcon, ChatIcon, ClockIcon, MailIcon } from "./icons";

interface SchedulerJobBadgesProps {
  job: SchedulerJob;
  hasBudgetOverride: boolean;
  effectiveBudget: number;
  budgetPolicySuffix: string;
}

export function formatShortScheduleDate(iso: string): string {
  const parsed = new Date(iso);
  if (Number.isNaN(parsed.getTime())) return iso;
  return parsed.toLocaleString(undefined, {
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
  });
}

export function describeJobScheduleDetail(job: SchedulerJob): string {
  if (job.runAt) {
    const firedText = job.firedAt
      ? `Fired ${formatShortScheduleDate(job.firedAt)}`
      : `Runs once ${formatShortScheduleDate(job.runAt)}`;
    const policyText =
      job.misfirePolicy === "catch_up" ? " · Catch up on wake" : " · Strict window";
    return job.firedAt ? firedText : `${firedText}${policyText}`;
  }
  const expiresSuffix = job.expiresAt
    ? ` · Ends ${formatShortScheduleDate(job.expiresAt)}`
    : "";
  const catchUpSuffix =
    job.misfirePolicy === "catch_up" ? " · Catch up if missed" : "";
  return `Recurring time-based cron schedule${catchUpSuffix}${expiresSuffix}`;
}

export default function SchedulerJobBadges({
  job,
  hasBudgetOverride,
  effectiveBudget,
  budgetPolicySuffix,
}: SchedulerJobBadgesProps) {
  const watcherSource =
    job.watcherSource || (job.pollAccount ? "email" : undefined);
  const ruleCount = job.rules?.length ?? 0;

  return (
    <>
      {job.runAt ? (
        <span
          className="trigger-badge oneoff"
          title={`One-off check-in: ${formatShortScheduleDate(job.runAt)}`}
        >
          <ClockIcon size={12} />
          <span>{job.firedAt ? "Fired" : "One-Off"}</span>
        </span>
      ) : watcherSource === "messages" ? (
        <span className="trigger-badge poll messages">
          <ChatIcon size={12} />
          <span>
            Messages Watcher
            {ruleCount > 0 ? ` (${ruleCount} rule${ruleCount === 1 ? "" : "s"})` : ""}
          </span>
        </span>
      ) : watcherSource === "calendar" ? (
        <span className="trigger-badge poll calendar">
          <CalendarIcon size={12} />
          <span>
            Calendar Watcher
            {ruleCount > 0 ? ` (${ruleCount} rule${ruleCount === 1 ? "" : "s"})` : ""}
          </span>
        </span>
      ) : watcherSource === "email" ? (
        <span className="trigger-badge poll email">
          <MailIcon size={12} />
          <span>
            Email Watcher{job.pollAccount ? ` (${job.pollAccount})` : ""}
            {ruleCount > 0 ? ` · ${ruleCount} rule${ruleCount === 1 ? "" : "s"}` : ""}
          </span>
        </span>
      ) : (
        <span
          className="trigger-badge cron font-mono"
          title={job.schedule || "Cron"}
        >
          <ClockIcon size={12} />
          <span>{job.schedule || "Cron"}</span>
        </span>
      )}

      {job.createdBy === "agent" ? (
        <span className="trigger-badge agent" title="Created by the agent">
          Agent
        </span>
      ) : null}

      {job.isMonitor ? (
        <span
          className={`trigger-badge monitor${(job.monitorState?.consecutiveErrors ?? 0) >= 2 ? " error" : ""}`}
          title={job.monitorState?.lastSummary || "Stateful monitor: quiet when unchanged, notifies on change"}
          data-testid="monitor-status-badge"
        >
          <span>
            {job.monitorState?.consecutiveErrors
              ? `Monitor · Error ×${job.monitorState.consecutiveErrors}`
              : job.monitorState?.lastCheckedAt
                ? `Monitor · Checked ${formatRelativeAgo(Date.now() - new Date(job.monitorState.lastCheckedAt).getTime())}${job.monitorState.consecutiveUnchanged > 0 ? ` · Unchanged ×${job.monitorState.consecutiveUnchanged}` : ""}`
                : "Monitor"}
          </span>
        </span>
      ) : null}

      {job.expiresAt && !job.runAt ? (
        <span
          className="trigger-badge expires"
          title={`Auto-disables ${formatShortScheduleDate(job.expiresAt)}`}
        >
          Ends {formatShortScheduleDate(job.expiresAt)}
        </span>
      ) : null}

      <span className="trigger-badge budget">
        {hasBudgetOverride
          ? job.maxToolIterations != null
            ? `${effectiveBudget} rounds${budgetPolicySuffix}`
            : `Default (${effectiveBudget})${budgetPolicySuffix}`
          : `Default (${effectiveBudget})`}
      </span>
    </>
  );
}
