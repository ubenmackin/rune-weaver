// Rune Weaver Dashboard — Persisted disclosure and tab state for SessionSidebar.

import { useCallback, useState } from "react";

export type SidebarTab = "chat" | "automations";

export const SIDEBAR_DISCLOSURES_STORAGE_KEY = "rw_sidebar_disclosures_v1";
export const SIDEBAR_TAB_STORAGE_KEY = "rw_session_filter";

export const DEFAULT_SIDEBAR_DISCLOSURES: Readonly<Record<string, boolean>> = {
  "section:active_now": true,
  "section:spaces": true,
  "section:today": true,
  "section:yesterday": true,
  "section:last_week": true,
  "section:older": true,
  "section:auto_scheduled": true,
  "section:auto_heartbeats": false,
  "section:auto_goals": true,
  "section:auto_webhooks": true,
};

export function getSavedSidebarTab(): SidebarTab {
  try {
    const saved = localStorage.getItem(SIDEBAR_TAB_STORAGE_KEY);
    if (saved === "automations" || saved === "scheduler") {
      return "automations";
    }
    return "chat";
  } catch {
    return "chat";
  }
}

export function persistSidebarTab(tab: SidebarTab): void {
  try {
    localStorage.setItem(SIDEBAR_TAB_STORAGE_KEY, tab);
  } catch {
    // Storage is best-effort
  }
}

export function loadSidebarDisclosures(): Record<string, boolean> {
  try {
    const raw = localStorage.getItem(SIDEBAR_DISCLOSURES_STORAGE_KEY);
    if (!raw) return {};
    const parsed: unknown = JSON.parse(raw);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return {};
    }
    const result: Record<string, boolean> = {};
    for (const [key, value] of Object.entries(parsed as Record<string, unknown>)) {
      if (typeof value === "boolean") {
        result[key] = value;
      }
    }
    return result;
  } catch {
    return {};
  }
}

export function saveSidebarDisclosures(map: Record<string, boolean>): void {
  try {
    localStorage.setItem(SIDEBAR_DISCLOSURES_STORAGE_KEY, JSON.stringify(map));
  } catch {
    // Storage is best-effort
  }
}

export interface SidebarDisclosuresController {
  isExpanded: (key: string, defaultOpen?: boolean) => boolean;
  toggle: (key: string, defaultOpen?: boolean) => void;
}

export function useSidebarDisclosures(): SidebarDisclosuresController {
  const [state, setState] = useState<Record<string, boolean>>(loadSidebarDisclosures);

  const isExpanded = useCallback(
    (key: string, defaultOpen?: boolean): boolean => {
      if (Object.prototype.hasOwnProperty.call(state, key)) {
        return state[key];
      }
      if (Object.prototype.hasOwnProperty.call(DEFAULT_SIDEBAR_DISCLOSURES, key)) {
        return DEFAULT_SIDEBAR_DISCLOSURES[key];
      }
      return defaultOpen ?? false;
    },
    [state],
  );

  const toggle = useCallback(
    (key: string, defaultOpen?: boolean) => {
      const current = Object.prototype.hasOwnProperty.call(state, key)
        ? state[key]
        : Object.prototype.hasOwnProperty.call(DEFAULT_SIDEBAR_DISCLOSURES, key)
          ? DEFAULT_SIDEBAR_DISCLOSURES[key]
          : (defaultOpen ?? false);
      const next = { ...state, [key]: !current };
      setState(next);
      saveSidebarDisclosures(next);
    },
    [state],
  );

  return { isExpanded, toggle };
}
