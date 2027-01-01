// Rune Weaver Dashboard — Concise, human-readable summaries for approval cards.

import type { PermissionRequest } from "../../api";
import { isRecord } from "../../typeGuards";

export interface ApprovalSummary {
  headline: string;
  detail: string | null;
  isMonospaceHeadline?: boolean;
}

const MAX_COMMAND_CHARS = 120;
const MAX_FALLBACK_CHARS = 160;
const MAX_DETAIL_CHARS = 220;

function trimmedString(value: unknown): string | null {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed : null;
}

function truncateText(text: string, maxChars: number): string {
  const compact = text.replace(/\s+/g, " ").trim();
  if (compact.length <= maxChars) return compact;
  return `${compact.slice(0, maxChars).trimEnd()}…`;
}

function firstSentence(text: string): string {
  const compact = text.replace(/\s+/g, " ").trim();
  const match = compact.match(/^(.+?[.!?])(?:\s+|$)/);
  const candidate = match ? match[1] : compact;
  return truncateText(candidate, MAX_FALLBACK_CHARS);
}

function parseArgs(raw: string | undefined): Record<string, unknown> | null {
  if (!raw || !raw.trim()) return null;
  try {
    const parsed: unknown = JSON.parse(raw);
    return isRecord(parsed) ? parsed : null;
  } catch {
    return null;
  }
}

function joinDetail(parts: Array<string | null | undefined>): string | null {
  const cleaned = parts
    .map((part) => (typeof part === "string" ? part.replace(/\s+/g, " ").trim() : ""))
    .filter((part) => part.length > 0);
  if (cleaned.length === 0) return null;
  return truncateText(cleaned.join(" · "), MAX_DETAIL_CHARS);
}

function formatDatePart(raw: unknown): string | null {
  const text = trimmedString(raw);
  if (!text) return null;
  const date = new Date(text);
  if (Number.isNaN(date.getTime())) return text;
  const hasTime = /T\d{2}:\d{2}/.test(text);
  return hasTime
    ? date.toLocaleString(undefined, {
        weekday: "short",
        month: "short",
        day: "numeric",
        hour: "numeric",
        minute: "2-digit",
      })
    : date.toLocaleDateString(undefined, {
        weekday: "short",
        month: "short",
        day: "numeric",
      });
}

function formatTimeRange(startRaw: unknown, endRaw: unknown): string | null {
  const start = formatDatePart(startRaw);
  const end = formatDatePart(endRaw);
  if (start && end) return `${start} – ${end}`;
  return start ?? end;
}

function formatToolArgs(
  toolName: string,
  args: Record<string, unknown>,
  intent: string | null,
  assessmentOutcome: string | null,
): ApprovalSummary | null {
  switch (toolName) {
    case "api.request": {
      const url = trimmedString(args.url);
      if (!url) return null;
      const method = (trimmedString(args.method) ?? "GET").toUpperCase();
      return {
        headline: `${method} ${url}`,
        detail: joinDetail([intent ?? assessmentOutcome]),
        isMonospaceHeadline: true,
      };
    }

    case "calendar.create": {
      const title = trimmedString(args.title);
      if (!title) return null;
      const calendar = trimmedString(args.calendarName) ?? trimmedString(args.calendar_name) ?? "Calendar";
      const range = formatTimeRange(args.start, args.end);
      return {
        headline: `Add "${title}" to ${calendar}`,
        detail: joinDetail([range, trimmedString(args.location), intent ?? trimmedString(args.notes)]),
      };
    }

    case "calendar.update": {
      const target = trimmedString(args.title) ?? trimmedString(args.eventID) ?? trimmedString(args.eventId);
      if (!target) return null;
      const calendar = trimmedString(args.calendarName) ?? trimmedString(args.calendar_name);
      const suffix = calendar ? ` on ${calendar}` : "";
      const range = formatTimeRange(args.start, args.end);
      return {
        headline: `Update "${target}"${suffix}`,
        detail: joinDetail([range, intent ?? trimmedString(args.notes)]),
      };
    }

    case "calendar.delete": {
      const target =
        trimmedString(args.title) ??
        trimmedString(args.eventID) ??
        trimmedString(args.eventId) ??
        trimmedString(args.id);
      if (!target) return null;
      return {
        headline: `Delete calendar event "${target}"`,
        detail: joinDetail([intent]),
      };
    }

    case "reminders.create": {
      const title = trimmedString(args.title);
      if (!title) return null;
      const listName = trimmedString(args.listName) ?? trimmedString(args.list_name);
      const due = formatDatePart(args.due);
      return {
        headline: listName ? `Add reminder "${title}" to ${listName}` : `Add reminder "${title}"`,
        detail: joinDetail([due ? `Due ${due}` : null, intent ?? trimmedString(args.notes)]),
      };
    }

    case "reminders.update": {
      const target =
        trimmedString(args.title) ??
        trimmedString(args.reminderID) ??
        trimmedString(args.reminderId) ??
        trimmedString(args.id);
      if (!target) return null;
      const due = formatDatePart(args.due);
      return {
        headline: `Update reminder "${target}"`,
        detail: joinDetail([due ? `Due ${due}` : null, intent]),
      };
    }

    case "reminders.delete": {
      const target =
        trimmedString(args.title) ??
        trimmedString(args.reminderID) ??
        trimmedString(args.reminderId) ??
        trimmedString(args.id);
      if (!target) return null;
      return {
        headline: `Delete reminder "${target}"`,
        detail: joinDetail([intent]),
      };
    }

    case "email.move": {
      const destination = trimmedString(args.destination);
      if (!destination) return null;
      const source = trimmedString(args.mailbox) ?? "INBOX";
      const markAsRead = args.markAsRead === true || args.mark_as_read === true;
      const account = trimmedString(args.account);
      const isSameFolder = source.toLowerCase() === destination.toLowerCase();
      const headline =
        isSameFolder && markAsRead
          ? `Mark email as read (${destination})`
          : `Move email to ${destination}${markAsRead ? " (mark read)" : ""}`;
      return {
        headline,
        detail: joinDetail([account ? `Account: ${account}` : null, intent]),
      };
    }

    case "email.send": {
      const to = trimmedString(args.to) ?? trimmedString(args.recipient);
      if (!to) return null;
      const subject = trimmedString(args.subject);
      return {
        headline: `Send email to ${to}`,
        detail: joinDetail([subject ? `Subject: ${subject}` : null, intent]),
      };
    }

    case "messages.send": {
      const recipient = trimmedString(args.recipient) ?? trimmedString(args.to);
      if (!recipient) return null;
      const text = trimmedString(args.text) ?? trimmedString(args.message);
      return {
        headline: `Send message to ${recipient}`,
        detail: joinDetail([intent ?? (text ? truncateText(text, MAX_COMMAND_CHARS) : null)]),
      };
    }

    case "files.write": {
      const path = trimmedString(args.path) ?? trimmedString(args.target);
      if (!path) return null;
      return {
        headline: `Write ${path}`,
        detail: joinDetail([intent]),
        isMonospaceHeadline: true,
      };
    }

    case "bash.exec": {
      const command = trimmedString(args.command);
      if (!command) return null;
      return {
        headline: truncateText(command, MAX_COMMAND_CHARS),
        detail: joinDetail([intent]),
        isMonospaceHeadline: true,
      };
    }

    case "scheduler.create":
    case "scheduler.update": {
      const name = trimmedString(args.name) ?? trimmedString(args.title);
      if (!name) return null;
      const timing = trimmedString(args.schedule) ?? formatDatePart(args.runAt ?? args.run_at);
      return {
        headline: `Schedule "${name}"`,
        detail: joinDetail([timing, intent]),
      };
    }

    default:
      return null;
  }
}

/**
 * Produces a concise, human-readable summary for an approval request so UI cards
 * never dump multi-paragraph LLM tool schema descriptions.
 */
export function formatApprovalSummary(req: PermissionRequest): ApprovalSummary {
  const intent = trimmedString(req.intent);
  const assessmentOutcome = trimmedString(req.assessment?.outcome);
  const args = parseArgs(req.input?.argumentsJSON);

  if (args) {
    const specific = formatToolArgs(req.toolName, args, intent, assessmentOutcome);
    if (specific) return specific;
  }

  if (intent) {
    return {
      headline: truncateText(intent, MAX_FALLBACK_CHARS),
      detail: assessmentOutcome ? truncateText(assessmentOutcome, MAX_DETAIL_CHARS) : null,
    };
  }

  const description = trimmedString(req.description);
  if (description) {
    return {
      headline: firstSentence(description),
      detail: null,
    };
  }

  return {
    headline: "Approval requested for tool execution.",
    detail: null,
  };
}
