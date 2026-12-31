// Rune Weaver Dashboard — Form state slice for `[heartbeat]` settings (keeps useSettingsFormState compact).

import { useCallback, useState } from "react";
import {
  DEFAULT_HEARTBEAT_ENABLED,
  DEFAULT_HEARTBEAT_INTERVAL_MINUTES,
  DEFAULT_HEARTBEAT_QUIET_END,
  DEFAULT_HEARTBEAT_QUIET_START,
  resolveHeartbeatConfig,
  type HeartbeatConfigData,
} from "../../api";

export interface HeartbeatFormState {
  heartbeatEnabled: boolean;
  setHeartbeatEnabled: (val: boolean) => void;
  heartbeatIntervalMinutes: number | string;
  setHeartbeatIntervalMinutes: (val: number | string) => void;
  heartbeatQuietHoursStart: string;
  setHeartbeatQuietHoursStart: (val: string) => void;
  heartbeatQuietHoursEnd: string;
  setHeartbeatQuietHoursEnd: (val: string) => void;
  heartbeatChecklist: string;
  setHeartbeatChecklist: (val: string) => void;
  populateHeartbeatSettings: (raw: HeartbeatConfigData | undefined | null) => void;
}

export function useHeartbeatSettingsState(): HeartbeatFormState {
  const [heartbeatEnabled, setHeartbeatEnabled] = useState<boolean>(
    DEFAULT_HEARTBEAT_ENABLED,
  );
  const [heartbeatIntervalMinutes, setHeartbeatIntervalMinutes] = useState<
    number | string
  >(DEFAULT_HEARTBEAT_INTERVAL_MINUTES);
  const [heartbeatQuietHoursStart, setHeartbeatQuietHoursStart] =
    useState<string>(DEFAULT_HEARTBEAT_QUIET_START);
  const [heartbeatQuietHoursEnd, setHeartbeatQuietHoursEnd] = useState<string>(
    DEFAULT_HEARTBEAT_QUIET_END,
  );
  const [heartbeatChecklist, setHeartbeatChecklist] = useState<string>("");

  const populateHeartbeatSettings = useCallback(
    (raw: HeartbeatConfigData | undefined | null) => {
      const resolved = resolveHeartbeatConfig(raw ?? undefined);
      setHeartbeatEnabled(resolved.enabled);
      setHeartbeatIntervalMinutes(resolved.intervalMinutes);
      setHeartbeatQuietHoursStart(resolved.quietHoursStart);
      setHeartbeatQuietHoursEnd(resolved.quietHoursEnd);
      setHeartbeatChecklist(resolved.checklist);
    },
    [],
  );

  return {
    heartbeatEnabled,
    setHeartbeatEnabled,
    heartbeatIntervalMinutes,
    setHeartbeatIntervalMinutes,
    heartbeatQuietHoursStart,
    setHeartbeatQuietHoursStart,
    heartbeatQuietHoursEnd,
    setHeartbeatQuietHoursEnd,
    heartbeatChecklist,
    setHeartbeatChecklist,
    populateHeartbeatSettings,
  };
}
