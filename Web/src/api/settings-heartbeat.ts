// Rune Weaver Dashboard — Opt-in proactive heartbeat config types and defaults.

export interface HeartbeatConfigData {
  enabled: boolean;
  intervalMinutes: number;
  quietHoursStart: string;
  quietHoursEnd: string;
  checklist: string;
}

export interface HeartbeatSettingsUpdate {
  enabled?: boolean;
  intervalMinutes?: number;
  quietHoursStart?: string;
  quietHoursEnd?: string;
  checklist?: string;
}

export const DEFAULT_HEARTBEAT_ENABLED = false;
export const DEFAULT_HEARTBEAT_INTERVAL_MINUTES = 30;
export const HEARTBEAT_INTERVAL_MIN_MINUTES = 5;
export const HEARTBEAT_INTERVAL_MAX_MINUTES = 1440;
export const DEFAULT_HEARTBEAT_QUIET_START = "22:00";
export const DEFAULT_HEARTBEAT_QUIET_END = "07:00";
export const HEARTBEAT_MAX_CHECKLIST_CHARS = 2000;

export function resolveHeartbeatConfig(
  raw?: Partial<HeartbeatConfigData> | null,
): HeartbeatConfigData {
  return {
    enabled: typeof raw?.enabled === "boolean" ? raw.enabled : DEFAULT_HEARTBEAT_ENABLED,
    intervalMinutes:
      typeof raw?.intervalMinutes === "number" && Number.isFinite(raw.intervalMinutes)
        ? Math.min(
            Math.max(Math.round(raw.intervalMinutes), HEARTBEAT_INTERVAL_MIN_MINUTES),
            HEARTBEAT_INTERVAL_MAX_MINUTES,
          )
        : DEFAULT_HEARTBEAT_INTERVAL_MINUTES,
    quietHoursStart:
      typeof raw?.quietHoursStart === "string" && raw.quietHoursStart.trim()
        ? raw.quietHoursStart.trim()
        : DEFAULT_HEARTBEAT_QUIET_START,
    quietHoursEnd:
      typeof raw?.quietHoursEnd === "string" && raw.quietHoursEnd.trim()
        ? raw.quietHoursEnd.trim()
        : DEFAULT_HEARTBEAT_QUIET_END,
    checklist: typeof raw?.checklist === "string" ? raw.checklist : "",
  };
}
