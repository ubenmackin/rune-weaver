// Rune Weaver Dashboard — Engine & Logging tab pane.

import { useState } from "react";
import type { SettingsResponse } from "../../api";
import {
  DEFAULT_ENGINE_MAX_TOOL_ITERATIONS,
  DEFAULT_PROACTIVE_JUDGE_TIMEOUT_SECONDS,
  engineMaxToolIterations,
  goalsMaxToolIterations,
  normalizeProactiveMode,
  PROACTIVE_JUDGE_TIMEOUT_MAX_SECONDS,
  PROACTIVE_JUDGE_TIMEOUT_MIN_SECONDS,
  schedulerMaxToolIterations,
  TOOL_ROUNDS_MAX,
  TOOL_ROUNDS_MIN,
} from "../../api";
import { AdvancedDisclosure } from "./AdvancedDisclosure";
import { HeartbeatSettingsCard } from "./HeartbeatSettingsCard";
import {
  DEFAULT_ENGINE_COMPACTION_THRESHOLD,
} from "./settingsAdvancedCounts";

// Advanced Engine validation messages the disclosure can focus. Shared by the
// panel prop and the shell error router so one message never prints twice.
export const ENGINE_ADVANCED_ERROR_KEYWORDS = [
  "compaction",
  "scheduler",
  "goal runs",
] as const;

export function isEngineAdvancedError(message: string | null | undefined): boolean {
  if (!message) return false;
  const lowered = message.toLowerCase();
  return ENGINE_ADVANCED_ERROR_KEYWORDS.some((keyword) =>
    lowered.includes(keyword)
  );
}

export interface EngineTabProps {
  engineName: string;
  setEngineName: (val: string) => void;
  logLevel: string;
  setLogLevel: (val: string) => void;
  compactionThresholdPercent: number;
  setCompactionThresholdPercent: (val: number) => void;
  maxToolIterations: number | string;
  setMaxToolIterations: (val: number | string) => void;
  proactiveMode: string;
  setProactiveMode: (val: string) => void;
  proactiveJudgeTimeoutSeconds: number | string;
  setProactiveJudgeTimeoutSeconds: (val: number | string) => void;
  heartbeatEnabled?: boolean;
  setHeartbeatEnabled?: (val: boolean) => void;
  heartbeatIntervalMinutes?: number | string;
  setHeartbeatIntervalMinutes?: (val: number | string) => void;
  heartbeatQuietHoursStart?: string;
  setHeartbeatQuietHoursStart?: (val: string) => void;
  heartbeatQuietHoursEnd?: string;
  setHeartbeatQuietHoursEnd?: (val: string) => void;
  heartbeatChecklist?: string;
  setHeartbeatChecklist?: (val: string) => void;
  settings: SettingsResponse | null;
  validationError?: string | null;
}

export function EngineTab({
  engineName,
  setEngineName,
  logLevel,
  setLogLevel,
  compactionThresholdPercent,
  setCompactionThresholdPercent,
  maxToolIterations,
  setMaxToolIterations,
  proactiveMode,
  setProactiveMode,
  proactiveJudgeTimeoutSeconds,
  setProactiveJudgeTimeoutSeconds,
  heartbeatEnabled = false,
  setHeartbeatEnabled,
  heartbeatIntervalMinutes = 30,
  setHeartbeatIntervalMinutes,
  heartbeatQuietHoursStart = "22:00",
  setHeartbeatQuietHoursStart,
  heartbeatQuietHoursEnd = "07:00",
  setHeartbeatQuietHoursEnd,
  heartbeatChecklist = "",
  setHeartbeatChecklist,
  settings,
  validationError = null,
}: EngineTabProps) {
  const [advancedOpen, setAdvancedOpen] = useState(false);
  const schedulerRounds = schedulerMaxToolIterations(settings);
  const goalRounds = goalsMaxToolIterations(settings?.goals);

  // Reset restores the stock compaction threshold.
  const resetEngineAdvanced = () => {
    setCompactionThresholdPercent(DEFAULT_ENGINE_COMPACTION_THRESHOLD);
  };
  return (
    <div className="settings-section card">
      <div className="settings-section-title-group">
        <h3>Engine & Logging</h3>
        <p className="settings-section-hint">
          Identity name and logging verbosity for the Rune Weaver daemon.
        </p>
      </div>
      <div className="form-row">
        <div className="form-group flex-1">
          <label htmlFor="engine-name">Engine Name</label>
          <input
            id="engine-name"
            type="text"
            className="input-field"
            value={engineName}
            onChange={(e) => setEngineName(e.target.value)}
            required
          />
        </div>
        <div className="form-group flex-1">
          <label htmlFor="log-level">Log Level</label>
          <select
            id="log-level"
            className="input-field"
            value={logLevel}
            onChange={(e) => setLogLevel(e.target.value)}
          >
            <option value="trace">Trace (Verbose)</option>
            <option value="debug">Debug</option>
            <option value="info">Info</option>
            <option value="notice">Notice</option>
            <option value="warning">Warning</option>
            <option value="error">Error</option>
          </select>
        </div>
      </div>
      <div className="form-row settings-stack-gap">
        <div className="form-group flex-1">
          <label htmlFor="max-tool-iterations">
            Max Tool Rounds per Turn (Chats)
          </label>
          <input
            id="max-tool-iterations"
            type="number"
            className="input-field"
            min={TOOL_ROUNDS_MIN}
            max={TOOL_ROUNDS_MAX}
            step={1}
            value={maxToolIterations}
            onChange={(e) => setMaxToolIterations(e.target.value)}
          />
          <p className="settings-field-hint">
            Applies to interactive chats only. When a chat reaches this many consecutive tool rounds it parks for your approval to continue. Range: {TOOL_ROUNDS_MIN}–{TOOL_ROUNDS_MAX}. Default is {DEFAULT_ENGINE_MAX_TOOL_ITERATIONS}.
          </p>
        </div>
      </div>
      <div data-testid="proactive-pane" className="engine-proactive-pane">
        <div className="settings-section-title-group">
          <h3>Proactivity</h3>
        <p className="settings-section-hint">
          Background interruption policy. Applies live with no restart.
        </p>
        </div>
        <div className="form-row settings-stack-gap">
          <div className="form-group flex-1">
            <label htmlFor="proactive-mode">Proactivity Mode</label>
            <select
              id="proactive-mode"
              className="input-field"
              value={normalizeProactiveMode(proactiveMode) || proactiveMode}
              onChange={(e) => setProactiveMode(normalizeProactiveMode(e.target.value) || e.target.value)}
            >
              <option value="all">All: Surface every background outcome</option>
              <option value="milestones">Milestones: Milestones, errors, and parked turns only</option>
              <option value="guarded">Guarded: Milestones plus a judge call for routine successes</option>
              <option value="off">Off: Never interrupt</option>
            </select>
            <span className="form-group-hint">
              Off never interrupts; the approvals inbox keeps recording.
            </span>
          </div>
          <div className="form-group flex-1">
            <label htmlFor="proactive-judge-timeout">Judge Timeout (seconds)</label>
            <input
              id="proactive-judge-timeout"
              type="number"
              className="input-field"
              min={PROACTIVE_JUDGE_TIMEOUT_MIN_SECONDS}
              max={PROACTIVE_JUDGE_TIMEOUT_MAX_SECONDS}
              step={1}
              value={proactiveJudgeTimeoutSeconds}
              onChange={(e) => setProactiveJudgeTimeoutSeconds(e.target.value)}
            />
            <p className="settings-field-hint">
              Seconds the guarded judge may spend before the gate fails open. Range: {PROACTIVE_JUDGE_TIMEOUT_MIN_SECONDS}–{PROACTIVE_JUDGE_TIMEOUT_MAX_SECONDS}. Default is {DEFAULT_PROACTIVE_JUDGE_TIMEOUT_SECONDS}.
            </p>
          </div>
        </div>
      </div>
      {setHeartbeatEnabled &&
      setHeartbeatIntervalMinutes &&
      setHeartbeatQuietHoursStart &&
      setHeartbeatQuietHoursEnd &&
      setHeartbeatChecklist ? (
        <HeartbeatSettingsCard
          enabled={heartbeatEnabled}
          setEnabled={setHeartbeatEnabled}
          intervalMinutes={heartbeatIntervalMinutes}
          setIntervalMinutes={setHeartbeatIntervalMinutes}
          quietHoursStart={heartbeatQuietHoursStart}
          setQuietHoursStart={setHeartbeatQuietHoursStart}
          quietHoursEnd={heartbeatQuietHoursEnd}
          setQuietHoursEnd={setHeartbeatQuietHoursEnd}
          checklist={heartbeatChecklist}
          setChecklist={setHeartbeatChecklist}
        />
      ) : null}
      <AdvancedDisclosure
        tabName="Engine"
        open={advancedOpen}
        onOpenChange={setAdvancedOpen}
        testId="advanced-engine"
        validationError={validationError}
        errorKeywords={[...ENGINE_ADVANCED_ERROR_KEYWORDS]}
        onReset={resetEngineAdvanced}
      >
        <div className="form-row">
          <div className="form-group flex-1">
            <label htmlFor="compaction-threshold">
              Context Compaction Threshold: {compactionThresholdPercent}%
            </label>
            <div className="engine-compaction-row">
              <input
                id="compaction-threshold"
                type="range"
                min={10}
                max={100}
                step={5}
                value={compactionThresholdPercent}
                onChange={(e) => setCompactionThresholdPercent(Number(e.target.value))}
                className="engine-compaction-slider"
              />
              <span className="engine-compaction-value">
                {compactionThresholdPercent}%
              </span>
            </div>
            <p className="settings-field-hint">
              When session token usage reaches this percentage of the model&apos;s context limit, older tool outputs and turns are compacted to prevent overflow. Default is {DEFAULT_ENGINE_COMPACTION_THRESHOLD}%.
            </p>
          </div>
        </div>
        <div className="form-row settings-stack-gap">
          <div className="form-group flex-1">
            <p className="settings-field-hint">
              Chats use {engineMaxToolIterations(settings)} rounds per turn (parks for approval). Scheduled runs use {schedulerRounds} rounds by default with per-job override (synthesizes plus budget_exceeded, or parks when the job sets on_tool_limit to park). Goal runs use {goalRounds} rounds (always synthesizes plus budget_exceeded).
            </p>
          </div>
        </div>
      </AdvancedDisclosure>
    </div>
  );
}

export default EngineTab;
