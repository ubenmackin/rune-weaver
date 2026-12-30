// Rune Weaver Dashboard — Goals & Spaces Cockpit (smart-defaults to Spaces when >= 1 exists).

import { useCallback, useEffect, useRef, useState } from "react";
import {
  advanceGoal,
  formatGoalNextAdvance,
  goalProgressPercent,
  goalStatusLabel,
  goalStatusTone,
  listGoals,
  listSpaces,
  normalizeSpaceColor,
  patchGoal,
  type Goal,
  type SpaceSummary,
} from "../../api";
import { useSharedWebSocket, type WSIncomingFrame } from "../../hooks/useSharedWebSocket";
import { ChatIcon, ChevronRightIcon, PlusIcon } from "../icons";

interface GoalsCockpitProps {
  onOpenGoals?: () => void;
  onOpenGoalDetail?: (goalId: string) => void;
  onOpenSpaces?: () => void;
  onOpenSpaceDetail?: (spaceId: string) => void;
  onStartChatInSpace?: (spaceId: string) => void;
  onGoalAdvanced?: () => void;
  refreshTrigger?: number;
}

export default function GoalsCockpit({
  onOpenGoals,
  onOpenGoalDetail,
  onOpenSpaces,
  onOpenSpaceDetail,
  onStartChatInSpace,
  onGoalAdvanced,
  refreshTrigger,
}: GoalsCockpitProps) {
  const [goals, setGoals] = useState<Goal[]>([]);
  const [totalOpenGoals, setTotalOpenGoals] = useState(0);
  const [spaces, setSpaces] = useState<SpaceSummary[]>([]);
  const [totalSpaces, setTotalSpaces] = useState(0);
  const [activeTab, setActiveTab] = useState<"goals" | "spaces">("goals");
  const userSelectedTabRef = useRef(false);
  const [advancingId, setAdvancingId] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  const fetchActiveWork = useCallback(async () => {
    try {
      setError(null);
      const [goalsRes, spacesRes] = await Promise.allSettled([listGoals(), listSpaces(false)]);
      if (goalsRes.status === "fulfilled") {
        const open = (goalsRes.value.goals || [])
          .filter((g) => g.status !== "achieved" && g.status !== "abandoned")
          .sort((a, b) => (a.status === "paused" ? 1 : 0) - (b.status === "paused" ? 1 : 0));
        setTotalOpenGoals(open.length);
        setGoals(open.slice(0, 4));
      }
      if (spacesRes.status === "fulfilled") {
        const activeSpaces = spacesRes.value.spaces || [];
        setTotalSpaces(activeSpaces.length);
        setSpaces(activeSpaces.slice(0, 4));
        if (!userSelectedTabRef.current) {
          setActiveTab(activeSpaces.length >= 1 ? "spaces" : "goals");
        }
      }
    } catch (err) {
      console.warn("Failed to fetch active work:", err);
    }
  }, []);

  useEffect(() => {
    void fetchActiveWork();
  }, [fetchActiveWork, refreshTrigger]);

  // Periodic tick for live goal advancement countdowns
  const [, setCountTick] = useState(0);
  useEffect(() => {
    const timer = setInterval(() => {
      setCountTick((c) => c + 1);
    }, 10000);
    return () => clearInterval(timer);
  }, []);

  const handleWSFrame = useCallback(
    (frame: WSIncomingFrame) => {
      const frameType = (frame as { type?: string }).type;
      if (
        frameType === "goal_updated" ||
        frameType === "spaces_changed" ||
        frameType === "run_completed" ||
        frameType === "run_started"
      ) {
        void fetchActiveWork();
      }
    },
    [fetchActiveWork],
  );

  const handleSocketOpen = useCallback(() => {
    void fetchActiveWork();
  }, [fetchActiveWork]);

  useSharedWebSocket(handleWSFrame, undefined, handleSocketOpen);

  useEffect(() => {
    function handleVisibility() {
      if (document.visibilityState === "visible") {
        void fetchActiveWork();
      }
    }
    document.addEventListener("visibilitychange", handleVisibility);
    return () => document.removeEventListener("visibilitychange", handleVisibility);
  }, [fetchActiveWork]);

  useEffect(() => {
    const interval = setInterval(() => void fetchActiveWork(), 10000);
    return () => clearInterval(interval);
  }, [fetchActiveWork]);

  async function handleAdvance(goal: Goal) {
    try {
      setAdvancingId(goal.id);
      await advanceGoal(goal.id);
      onGoalAdvanced?.();
      await fetchActiveWork();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to advance goal");
    } finally {
      setAdvancingId(null);
    }
  }

  async function handleResume(goal: Goal) {
    try {
      setAdvancingId(goal.id);
      await patchGoal(goal.id, { status: "active" });
      onGoalAdvanced?.();
      await fetchActiveWork();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to resume goal");
    } finally {
      setAdvancingId(null);
    }
  }

  function handleSelectTab(tab: "spaces" | "goals") {
    userSelectedTabRef.current = true;
    setActiveTab(tab);
  }

  return (
    <section className="dashboard-section goals-cockpit-section" aria-label="Active work">
      <div className="dashboard-section-header">
        <div className="dashboard-section-title-wrap">
          <div className="segmented-toggle" role="tablist" aria-label="Active work view">
            <button
              type="button"
              role="tab"
              aria-selected={activeTab === "spaces"}
              className={`segmented-toggle-btn${activeTab === "spaces" ? " active" : ""}`}
              onClick={() => handleSelectTab("spaces")}
            >
              Spaces ({totalSpaces})
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={activeTab === "goals"}
              className={`segmented-toggle-btn${activeTab === "goals" ? " active" : ""}`}
              onClick={() => handleSelectTab("goals")}
            >
              Goals ({totalOpenGoals})
            </button>
          </div>
        </div>
        <button
          type="button"
          className="btn-link view-all-link"
          onClick={() => (activeTab === "spaces" ? (onOpenSpaces ?? onOpenGoals)?.() : onOpenGoals?.())}
        >
          <span>View All</span>
          <ChevronRightIcon size={13} />
        </button>
      </div>

      {error && <div className="notice-banner error">{error}</div>}

      {activeTab === "spaces" ? (
        spaces.length === 0 ? (
          <div className="dashboard-empty-card empty-goals-card compact-empty">
            <div className="empty-goals-content">
              <h3 className="empty-goals-title">No Spaces Yet</h3>
              <p className="empty-goals-desc">
                Group notes, checklists, linked chats, goals, and upcoming check-ins under one project workspace.
              </p>
              <button
                type="button"
                className="btn new-goal-btn"
                onClick={() => onOpenSpaces?.()}
              >
                <PlusIcon size={14} />
                <span>Create Space</span>
              </button>
            </div>
          </div>
        ) : (
          <div className="goals-cockpit-list">
            {spaces.map((space) => {
              const color = normalizeSpaceColor(space.colorToken);
              const pct =
                space.checklistTotal > 0
                  ? Math.round((space.checklistDone / space.checklistTotal) * 100)
                  : 0;
              return (
                <article key={space.id} className="space-cockpit-card">
                  <div className="space-cockpit-header">
                    <span className={`space-dot color-${color}`} aria-hidden="true" />
                    <h3
                      className="space-cockpit-title"
                      onClick={() => (onOpenSpaceDetail ? onOpenSpaceDetail(space.id) : onOpenSpaces?.())}
                      title={space.name}
                    >
                      {space.name}
                    </h3>
                  </div>
                  {space.checklistTotal > 0 ? (
                    <div className="goal-progress-wrap">
                      <div className="goal-progress-labels">
                        <span className="step-counts-text">
                          {space.checklistDone}/{space.checklistTotal} done
                        </span>
                        <span className="percent-text">{pct}%</span>
                      </div>
                      <div className="progress-track" role="progressbar" aria-valuenow={pct} aria-valuemin={0} aria-valuemax={100}>
                        <div className="progress-fill" style={{ width: `${pct}%` }} />
                      </div>
                    </div>
                  ) : null}
                  <div className="space-cockpit-footer">
                    <span>
                      {space.sessionCount} chats · {space.goalCount} goals · {space.jobCount} sched
                    </span>
                    {onStartChatInSpace ? (
                      <button
                        type="button"
                        className="btn advance-btn"
                        onClick={() => onStartChatInSpace(space.id)}
                        aria-label={`New chat in ${space.name}`}
                      >
                        <ChatIcon size={11} />
                        <span>Chat</span>
                      </button>
                    ) : null}
                  </div>
                </article>
              );
            })}
          </div>
        )
      ) : goals.length === 0 ? (
        <div className="dashboard-empty-card empty-goals-card compact-empty">
          <div className="empty-goals-content">
            <h3 className="empty-goals-title">No Active Goals</h3>
            <p className="empty-goals-desc">
              Track multi-step outcomes on a recurring cadence.
            </p>
            <button
              type="button"
              className="btn new-goal-btn"
              onClick={() => onOpenGoals?.()}
            >
              <PlusIcon size={14} />
              <span>Create Goal</span>
            </button>
          </div>
        </div>
      ) : (
        <div className="goals-cockpit-list">
          {goals.map((goal) => {
            const isBusy = advancingId === goal.id;
            const percent = goalProgressPercent(goal.progress);
            const statusTone = goalStatusTone(goal.status);
            const nextAdvance = formatGoalNextAdvance(goal.status, goal.nextDueAt);

            return (
              <article key={goal.id} className="goal-cockpit-card">
                <div className="goal-cockpit-header">
                  <h3
                    className="goal-cockpit-title"
                    onClick={() => onOpenGoalDetail?.(goal.id)}
                    title={goal.title}
                  >
                    {goal.title}
                  </h3>
                  <span className={`status-pill ${goal.isPlanning ? "running" : statusTone}`}>
                    {goal.isPlanning ? "Drafting Plan" : goalStatusLabel(goal.status)}
                  </span>
                </div>

                <div className="goal-progress-wrap">
                  <div className="goal-progress-labels">
                    <span className="step-counts-text">
                      Step {goal.progress?.done ?? 0} of {goal.progress?.total ?? 0}
                    </span>
                    <span className="percent-text">{percent}%</span>
                  </div>
                  <div className="progress-track" role="progressbar" aria-valuenow={percent} aria-valuemin={0} aria-valuemax={100}>
                    <div
                      className="progress-fill"
                      style={{ width: `${percent}%` }}
                    />
                  </div>
                </div>

                <div className="goal-cockpit-footer">
                  <span className="next-cadence-text text-xs muted">
                    {goal.isPlanning
                      ? "Agent is drafting plan…"
                      : goal.status === "paused"
                      ? "Paused"
                      : nextAdvance
                      ? `Next: ${nextAdvance}`
                      : "Every interval"}
                  </span>

                  <div className="goal-cockpit-actions">
                    {goal.status === "paused" ? (
                      <button
                        type="button"
                        className="btn advance-btn"
                        onClick={() => void handleResume(goal)}
                        disabled={isBusy}
                        aria-label={`Resume goal: ${goal.title}`}
                      >
                        <span>{isBusy ? "Resuming…" : "Resume"}</span>
                      </button>
                    ) : (
                      <button
                        type="button"
                        className="btn advance-btn"
                        onClick={() => void handleAdvance(goal)}
                        disabled={isBusy || goal.isPlanning}
                        aria-label={`Advance goal now: ${goal.title}`}
                      >
                        <span>{isBusy ? "Working…" : "Advance"}</span>
                      </button>
                    )}
                  </div>
                </div>
              </article>
            );
          })}
        </div>
      )}
    </section>
  );
}
