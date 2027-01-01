// Rune Weaver Dashboard — Chronological Coming Up merger and lightweight 5-field cron helper.

import type { ScheduledSend, SchedulerJob, WaitCondition } from "../../api";

export type ComingUpKind = "oneoff" | "send" | "cron" | "watcher" | "wait";

export interface ComingUpItem {
  id: string;
  kind: ComingUpKind;
  title: string;
  subtitle: string;
  badgeLabel: string;
  sortTimeMs: number;
  createdByAgent?: boolean;
  job?: SchedulerJob;
  send?: ScheduledSend;
  wait?: WaitCondition;
}

function parseCronField(field: string, min: number, max: number): Set<number> | null {
  const result = new Set<number>();
  const parts = field.split(",");
  for (const rawPart of parts) {
    const part = rawPart.trim();
    if (!part) return null;
    const [base, stepStr] = part.split("/");
    const step = stepStr ? Number(stepStr) : 1;
    if (!Number.isInteger(step) || step <= 0) return null;
    if (base === "*") {
      for (let v = min; v <= max; v += step) result.add(v);
      continue;
    }
    if (base.includes("-")) {
      const [loStr, hiStr] = base.split("-");
      const lo = Number(loStr);
      const hi = Number(hiStr);
      if (!Number.isInteger(lo) || !Number.isInteger(hi) || lo < min || hi > max || lo > hi) {
        return null;
      }
      for (let v = lo; v <= hi; v += step) result.add(v);
      continue;
    }
    const single = Number(base);
    if (!Number.isInteger(single) || single < min || single > max) return null;
    if (stepStr) {
      for (let v = single; v <= max; v += step) result.add(v);
    } else {
      result.add(single);
    }
  }
  return result.size > 0 ? result : null;
}

// Computes the next local fire timestamp for a 5-field cron expression (or @ shortcut).
export function nextCronFireDate(expression: string, after: Date = new Date()): Date | null {
  const trimmed = expression.trim().toLowerCase();
  if (!trimmed) return null;
  const shortcuts: Record<string, string> = {
    "@yearly": "0 0 1 1 *",
    "@annually": "0 0 1 1 *",
    "@monthly": "0 0 1 * *",
    "@weekly": "0 0 * * 0",
    "@daily": "0 0 * * *",
    "@midnight": "0 0 * * *",
    "@hourly": "0 * * * *",
  };
  const resolved = shortcuts[trimmed] ?? trimmed;
  const fields = resolved.split(/\s+/);
  if (fields.length !== 5) return null;

  const minutes = parseCronField(fields[0], 0, 59);
  const hours = parseCronField(fields[1], 0, 23);
  const days = parseCronField(fields[2], 1, 31);
  const months = parseCronField(fields[3], 1, 12);
  const rawWeekdays = parseCronField(fields[4], 0, 7);
  if (!minutes || !hours || !days || !months || !rawWeekdays) return null;
  const weekdays = new Set<number>();
  for (const w of rawWeekdays) weekdays.add(w === 7 ? 0 : w);

  const cursor = new Date(after.getTime());
  cursor.setSeconds(0, 0);
  cursor.setMinutes(cursor.getMinutes() + 1);
  const domAny = days.size === 31;
  const dowAny = weekdays.size === 7;

  // Bounded 366-day scan matching the engine's cron lookahead semantics.
  for (let i = 0; i < 527040; i++) {
    const month = cursor.getMonth() + 1;
    const day = cursor.getDate();
    const dow = cursor.getDay();
    const dayOk = domAny && dowAny
      ? true
      : domAny
        ? weekdays.has(dow)
        : dowAny
          ? days.has(day)
          : days.has(day) || weekdays.has(dow);
    if (months.has(month) && dayOk && hours.has(cursor.getHours()) && minutes.has(cursor.getMinutes())) {
      return cursor;
    }
    if (!months.has(month)) {
      cursor.setMonth(cursor.getMonth() + 1, 1);
      cursor.setHours(0, 0, 0, 0);
    } else if (!dayOk) {
      cursor.setDate(cursor.getDate() + 1);
      cursor.setHours(0, 0, 0, 0);
    } else if (!hours.has(cursor.getHours())) {
      cursor.setHours(cursor.getHours() + 1, 0, 0, 0);
    } else {
      cursor.setMinutes(cursor.getMinutes() + 1);
    }
  }
  return null;
}

export function formatComingUpTime(target: Date, now: Date = new Date()): string {
  const timeStr = target.toLocaleTimeString(undefined, { hour: "numeric", minute: "2-digit" });
  const startOfToday = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  const startOfTarget = new Date(target.getFullYear(), target.getMonth(), target.getDate()).getTime();
  const dayDiff = Math.round((startOfTarget - startOfToday) / 86400000);
  if (dayDiff === 0) return `Today · ${timeStr}`;
  if (dayDiff === 1) return `Tomorrow · ${timeStr}`;
  const dateStr = target.toLocaleDateString(undefined, { month: "short", day: "numeric" });
  return `${dateStr} · ${timeStr}`;
}

export function buildComingUpItems(
  jobs: SchedulerJob[],
  sends: ScheduledSend[],
  now: Date = new Date(),
  waits: WaitCondition[] = [],
): ComingUpItem[] {
  const items: ComingUpItem[] = [];

  for (const job of jobs) {
    if (!job.enabled) continue;
    if (job.runAt) {
      if (job.firedAt) continue;
      const runDate = new Date(job.runAt);
      const valid = !Number.isNaN(runDate.getTime());
      items.push({
        id: `job-${job.id}`,
        kind: "oneoff",
        title: job.name,
        subtitle: valid ? formatComingUpTime(runDate, now) : "One-off check-in",
        badgeLabel: job.createdBy === "agent" ? "One-Off · Agent" : "One-Off",
        sortTimeMs: valid ? runDate.getTime() : Number.MAX_SAFE_INTEGER,
        createdByAgent: job.createdBy === "agent",
        job,
      });
      continue;
    }

    const isWatcher = Boolean(job.watcherSource || job.pollAccount);
    if (isWatcher) {
      const source = job.watcherSource ?? "email";
      items.push({
        id: `job-${job.id}`,
        kind: "watcher",
        title: job.name,
        subtitle: job.pollMailbox
          ? `Watches ${source} (${job.pollMailbox})`
          : `Watches ${source}`,
        badgeLabel: job.isMonitor
          ? job.createdBy === "agent"
            ? "Monitor · Agent"
            : "Monitor"
          : "Watcher",
        sortTimeMs: Number.MAX_SAFE_INTEGER - 1000,
        createdByAgent: job.createdBy === "agent",
        job,
      });
      continue;
    }

    const nextFire = nextCronFireDate(job.schedule || "", now);
    items.push({
      id: `job-${job.id}`,
      kind: "cron",
      title: job.name,
      subtitle: nextFire ? formatComingUpTime(nextFire, now) : job.schedule || "Recurring",
      badgeLabel: job.isMonitor
        ? job.createdBy === "agent"
          ? "Monitor · Agent"
          : "Monitor"
        : "Cron",
      sortTimeMs: nextFire ? nextFire.getTime() : Number.MAX_SAFE_INTEGER - 500,
      createdByAgent: job.createdBy === "agent",
      job,
    });
  }

  for (const send of sends) {
    if (send.status !== "queued" && send.status !== "sending") continue;
    const fireDate = new Date(send.fireAt);
    const valid = !Number.isNaN(fireDate.getTime());
    const channelLabel = send.channel === "email" ? "Email" : "Text";
    items.push({
      id: `send-${send.id}`,
      kind: "send",
      title: send.subject?.trim() || `${channelLabel} to ${send.recipient}`,
      subtitle: valid ? formatComingUpTime(fireDate, now) : "Queued",
      badgeLabel: "Scheduled Send",
      sortTimeMs: valid ? fireDate.getTime() : Number.MAX_SAFE_INTEGER - 100,
      send,
    });
  }

  for (const wait of waits) {
    if (wait.status !== "waiting") continue;
    const deadline = new Date(wait.expiresAt);
    const valid = !Number.isNaN(deadline.getTime());
    items.push({
      id: `wait-${wait.id}`,
      kind: "wait",
      title: wait.title,
      subtitle: valid ? `Times out ${formatComingUpTime(deadline, now)}` : "Waiting for reply",
      badgeLabel: "Waiting",
      sortTimeMs: valid ? deadline.getTime() : Number.MAX_SAFE_INTEGER - 200,
      wait,
    });
  }

  return items.sort((a, b) => a.sortTimeMs - b.sortTimeMs);
}
