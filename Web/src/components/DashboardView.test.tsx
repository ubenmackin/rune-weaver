// Rune Weaver Dashboard — Unit and integration tests for DashboardView and dashboard components.

import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import DashboardView from "./DashboardView";
import DashboardPromptBar from "./dashboard/DashboardPromptBar";
import MorningRecommendations from "./dashboard/MorningRecommendations";
import NeedsActionQueue from "./dashboard/NeedsActionQueue";
import GoalsCockpit from "./dashboard/GoalsCockpit";
import WorkingNowStream from "./dashboard/WorkingNowStream";
import UpcomingSchedules from "./dashboard/UpcomingSchedules";
import SystemPulseCard from "./dashboard/SystemPulseCard";
import RecentReports, { getReportRunKind } from "./dashboard/RecentReports";
import { clearSharedRecentRunsForTesting } from "./dashboard/sharedRuns";
import * as api from "../api";
import {
  AVATAR_SLEEP_MS,
  publishAgentActivity,
  publishPersonaFromSettings,
  resetPersonaSignalsForTesting,
} from "./PersonaAvatar";
import {
  createMockWebSocket,
  createMockWebSocketCapture,
  dispatchFrameOrThrow,
  resetSharedSocket,
} from "../test-utils/mockWebSocket";

vi.mock("../api", async (importOriginal) => {
  const actual = await importOriginal<typeof api>();
  return {
    ...actual,
    listIdeas: vi.fn(),
    acceptIdea: vi.fn(),
    dismissIdea: vi.fn(),
    listApprovals: vi.fn(),
    decideApproval: vi.fn(),
    listGoals: vi.fn(),
    advanceGoal: vi.fn(),
    listRuns: vi.fn(),
    cancelRun: vi.fn(),
    listJobs: vi.fn(),
    runJobNow: vi.fn(),
  };
});

// The shared runs fetcher caches across widgets in module state, so every
// dashboard test starts from an empty cache; otherwise one test's payload
// would leak into the next through the fresh-cache fast path.
beforeEach(() => {
  clearSharedRecentRunsForTesting();
});

describe("DashboardPromptBar", () => {
  it("submits prompt on Enter and clear", async () => {
    const user = userEvent.setup();
    const onSubmit = vi.fn();
    render(<DashboardPromptBar onSubmitPrompt={onSubmit} />);

    const input = screen.getByPlaceholderText(/Ask RuneWeaver anything/i);
    await user.type(input, "Investigate test failures{enter}");

    expect(onSubmit).toHaveBeenCalledWith("Investigate test failures");
  });

  it("submits when clicking quick suggestion chip", async () => {
    const user = userEvent.setup();
    const onSubmit = vi.fn();
    render(<DashboardPromptBar onSubmitPrompt={onSubmit} />);

    const chip = screen.getByRole("button", { name: /Remind me about an upcoming date/i });
    await user.click(chip);

    expect(onSubmit).toHaveBeenCalledWith("Remind me about an upcoming date");
  });
});

describe("MorningRecommendations", () => {
  const mockIdea = {
    id: "idea-123",
    kind: "flaky_test",
    title: "Fix flaky tests in CI",
    body: "Found 3 flaky tests in RuneWeaverCore",
    goalId: null,
    status: "proposed",
    createdAt: Date.now(),
    updatedAt: Date.now(),
  };

  beforeEach(() => {
    vi.clearAllMocks();
  });

  it("renders proposed ideas and handles accept", async () => {
    const user = userEvent.setup();
    vi.mocked(api.listIdeas).mockResolvedValue({
      ideas: [mockIdea],
      count: 1,
    });
    vi.mocked(api.acceptIdea).mockResolvedValue({
      ...mockIdea,
      status: "accepted",
    });

    const onAccepted = vi.fn();
    render(<MorningRecommendations onIdeaAccepted={onAccepted} />);

    await waitFor(() => {
      expect(screen.getByText("Fix flaky tests in CI")).toBeInTheDocument();
    });

    const acceptBtn = screen.getByRole("button", { name: /Accept idea: Fix flaky tests in CI/i });
    await user.click(acceptBtn);

    expect(api.acceptIdea).toHaveBeenCalledWith("idea-123");
    await waitFor(() => {
      expect(onAccepted).toHaveBeenCalled();
    });
  });

  it("handles dismiss idea", async () => {
    const user = userEvent.setup();
    vi.mocked(api.listIdeas).mockResolvedValue({
      ideas: [mockIdea],
      count: 1,
    });
    vi.mocked(api.dismissIdea).mockResolvedValue({
      ...mockIdea,
      status: "dismissed",
    });

    render(<MorningRecommendations />);

    await waitFor(() => {
      expect(screen.getByText("Fix flaky tests in CI")).toBeInTheDocument();
    });

    const dismissBtn = screen.getByRole("button", { name: /Dismiss idea: Fix flaky tests in CI/i });
    await user.click(dismissBtn);

    expect(api.dismissIdea).toHaveBeenCalledWith("idea-123");
    await waitFor(() => {
      expect(screen.queryByText("Fix flaky tests in CI")).not.toBeInTheDocument();
    });
  });

  it("refetches proposed ideas when receiving a proactive idea_proposed WebSocket frame", async () => {
    const capture = createMockWebSocketCapture();
    vi.stubGlobal("WebSocket", createMockWebSocket(capture));
    resetSharedSocket();

    vi.mocked(api.listIdeas).mockResolvedValueOnce({
      ideas: [mockIdea],
      count: 1,
    });

    render(<MorningRecommendations />);

    await waitFor(() => {
      expect(screen.getByText("Fix flaky tests in CI")).toBeInTheDocument();
    });

    const secondIdea: api.Idea = {
      ...mockIdea,
      id: "idea-456",
      title: "Add concurrency benchmarks",
    };
    vi.mocked(api.listIdeas).mockResolvedValueOnce({
      ideas: [mockIdea, secondIdea],
      count: 2,
    });

    await waitFor(() => expect(capture.onMessage).not.toBeNull());
    await dispatchFrameOrThrow(capture.onMessage, {
      type: "proactive_message",
      kind: "idea_proposed",
      title: "Add concurrency benchmarks",
      headline: "A fresh suggestion",
    });

    await waitFor(() => {
      expect(screen.getByText("Add concurrency benchmarks")).toBeInTheDocument();
    });

    vi.unstubAllGlobals();
    resetSharedSocket();
  });
});

describe("NeedsActionQueue", () => {
  const mockApproval: api.PermissionRequest = {
    id: "appr-1",
    toolName: "git.push",
    description: "Push changes to origin/main",
    input: {
      toolName: "git.push",
      argumentsJSON: "branch: main, force: false",
      callID: "call-1",
    },
    suggestedDurations: ["thisTime"],
    sessionID: "session-abc",
    assessment: {
      severity: "dangerous",
      outcome: "Modifies remote repository",
    },
  };

  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(api.listGoals).mockResolvedValue({ goals: [], count: 0 });
  });

  it("renders pending approval card and approves it", async () => {
    const user = userEvent.setup();
    vi.mocked(api.listApprovals).mockResolvedValue({
      approvals: [mockApproval],
      count: 1,
    });
    vi.mocked(api.decideApproval).mockResolvedValue({
      id: "appr-1",
      approved: true,
      duration: "thisTime",
    });

    render(<NeedsActionQueue />);

    await waitFor(() => {
      expect(screen.getByText("git.push")).toBeInTheDocument();
      expect(screen.getByText("Push changes to origin/main")).toBeInTheDocument();
    });

    const approveBtn = screen.getByRole("button", { name: /Approve once/i });
    await user.click(approveBtn);

    expect(api.decideApproval).toHaveBeenCalledWith("appr-1", true, "thisTime", undefined, "dashboard");
  });

  it("renders all-clear state when there are no approvals or blocked goals", async () => {
    vi.mocked(api.listApprovals).mockResolvedValue({
      approvals: [],
      count: 0,
    });
    vi.mocked(api.listGoals).mockResolvedValue({
      goals: [],
      count: 0,
    });

    render(<NeedsActionQueue />);

    await waitFor(() => {
      expect(screen.getByText("All Caught Up")).toBeInTheDocument();
    });
  });

  it("renders continuation approval with the one-shot Approve once and Deny labels", async () => {
    const user = userEvent.setup();
    const mockContinuation: api.PermissionRequest = {
      id: "cont-1",
      toolName: "engine.continue",
      description: "The agent has completed 10 tool rounds and is requesting continuation.",
      input: {
        toolName: "engine.continue",
        argumentsJSON: "{\"rounds\":10}",
        callID: "call-cont-1",
      },
      suggestedDurations: ["thisTime"],
      sessionID: "session-goal-xyz",
      assessment: {
        severity: "moderate",
        outcome: "Allows the agent to proceed with additional tool execution rounds.",
      },
    };

    vi.mocked(api.listApprovals).mockResolvedValue({
      approvals: [mockContinuation],
      count: 1,
    });
    vi.mocked(api.decideApproval).mockResolvedValue({
      id: "cont-1",
      approved: true,
      duration: "thisTime",
    });

    render(<NeedsActionQueue />);

    await waitFor(() => {
      expect(screen.getByText("Continuation")).toBeInTheDocument();
      expect(screen.getByText("The agent has completed 10 tool rounds and is requesting continuation.")).toBeInTheDocument();
    });

    // Continuation requests are one-shot like every other dashboard quick
    // action: the brake branch is the sole exception to these labels.
    const approveBtn = screen.getByRole("button", { name: /Approve once/i });
    expect(approveBtn).toHaveTextContent("Approve once");
    // The Deny main button is named for its tool ("Deny engine.continue"),
    // which keeps the query off the Deny chevron ("Deny options for …").
    const denyBtn = screen.getByRole("button", { name: "Deny engine.continue" });
    expect(denyBtn).toHaveTextContent("Deny");

    await user.click(approveBtn);
    expect(api.decideApproval).toHaveBeenCalledWith("cont-1", true, "thisTime", undefined, "dashboard");
  });

  it("renders arguments inside expandable disclosure with View arguments summary", async () => {
    vi.mocked(api.listApprovals).mockResolvedValue({
      approvals: [mockApproval],
      count: 1,
    });

    render(<NeedsActionQueue />);

    await waitFor(() => {
      expect(screen.getByText("View arguments")).toBeInTheDocument();
      expect(screen.getByText("branch: main, force: false")).toBeInTheDocument();
    });
  });

  it("renders unplanned goal with UNPLANNED badge and triggers advance on Plan Goal click", async () => {
    const user = userEvent.setup();
    const mockUnplannedGoal: api.Goal = {
      id: "goal-unplanned-1",
      title: "Develop Crypto Trading Plan",
      statement: "Seed account with $100 and double amount.",
      status: "unplanned",
      progress: { done: 0, total: 0 },
      stepIntervalMinutes: 1440,
      nextDueAt: null,
      originSessionId: null,
      createdAt: Date.now() - 1000,
      updatedAt: Date.now() - 1000,
    };

    vi.mocked(api.listApprovals).mockResolvedValue({
      approvals: [],
      count: 0,
    });
    vi.mocked(api.listGoals).mockResolvedValue({
      goals: [mockUnplannedGoal],
      count: 1,
    });
    vi.mocked(api.advanceGoal).mockResolvedValue({
      runID: "run-plan-1",
      sessionID: "sess-plan-1",
      goalId: "goal-unplanned-1",
    });

    render(<NeedsActionQueue />);

    await waitFor(() => {
      expect(screen.getByText("UNPLANNED")).toBeInTheDocument();
      expect(screen.getByText("Goal Planning")).toBeInTheDocument();
      expect(screen.getByText("Develop Crypto Trading Plan")).toBeInTheDocument();
    });

    const planBtn = screen.getByRole("button", { name: /Plan Develop Crypto Trading Plan/i });
    expect(planBtn).toHaveTextContent("Plan Goal");
    await user.click(planBtn);

    expect(api.advanceGoal).toHaveBeenCalledWith("goal-unplanned-1");
  });

  it("does not render unplanned goal in Needs Action queue while actively planning", async () => {
    const mockPlanningGoal: api.Goal = {
      id: "goal-planning-1",
      title: "Drafting Goal",
      statement: "In progress",
      status: "unplanned",
      isPlanning: true,
      progress: { done: 0, total: 0 },
      stepIntervalMinutes: 1440,
      nextDueAt: null,
      originSessionId: null,
      createdAt: Date.now() - 1000,
      updatedAt: Date.now() - 1000,
    };

    vi.mocked(api.listApprovals).mockResolvedValue({
      approvals: [],
      count: 0,
    });
    vi.mocked(api.listGoals).mockResolvedValue({
      goals: [mockPlanningGoal],
      count: 1,
    });

    render(<NeedsActionQueue />);

    await waitFor(() => {
      expect(screen.getByText("All Caught Up")).toBeInTheDocument();
    });
  });
});

describe("WorkingNowStream", () => {
  const mockRunningRun: api.RunLogEntry = {
    id: "run-active-1",
    kind: "goal",
    status: "running",
    message: "Executing migration step 2",
    timestamp: Date.now() - 5000,
    sessionID: "sess-1",
    toolActions: [],
  };

  beforeEach(() => {
    vi.clearAllMocks();
  });

  it("renders running tasks and handles stop", async () => {
    const user = userEvent.setup();
    vi.mocked(api.listRuns).mockResolvedValue({
      runs: [mockRunningRun],
      count: 1,
    });
    vi.mocked(api.cancelRun).mockResolvedValue({
      cancelled: true,
      scope: "run",
    });

    render(<WorkingNowStream />);

    await waitFor(() => {
      expect(screen.getByText("Executing migration step 2")).toBeInTheDocument();
    });

    const stopBtn = screen.getByRole("button", { name: /Stop task: run-active-1/i });
    await user.click(stopBtn);

    expect(api.cancelRun).toHaveBeenCalledWith("run-active-1");
  });

  it("renders idle state when no active runs exist", async () => {
    vi.mocked(api.listRuns).mockResolvedValue({
      runs: [],
      count: 0,
    });

    render(<WorkingNowStream />);

    await waitFor(() => {
      expect(screen.getByText("All quiet")).toBeInTheDocument();
    });
  });
});

describe("GoalsCockpit", () => {
  const mockGoal: api.Goal = {
    id: "goal-1",
    title: "Harness v1.2 Release",
    statement: "Deliver dashboard and companion workflows",
    status: "active",
    progress: { done: 3, total: 6 },
    stepIntervalMinutes: 60,
    nextDueAt: Date.now() + 1800000,
    originSessionId: null,
    createdAt: Date.now(),
    updatedAt: Date.now(),
  };

  beforeEach(() => {
    vi.clearAllMocks();
  });

  it("renders active goal with progress bar and advances on click", async () => {
    const user = userEvent.setup();
    vi.mocked(api.listGoals).mockResolvedValue({
      goals: [mockGoal],
      count: 1,
    });
    vi.mocked(api.advanceGoal).mockResolvedValue({
      runID: "run-10",
      sessionID: "sess-10",
      goalId: "goal-1",
    });

    render(<GoalsCockpit />);

    await waitFor(() => {
      expect(screen.getByText("Harness v1.2 Release")).toBeInTheDocument();
      expect(screen.getByText("Step 3 of 6")).toBeInTheDocument();
      expect(screen.getByText("50%")).toBeInTheDocument();
      const statusPill = screen.getByText("Active");
      expect(statusPill).toHaveClass("status-pill", "running");
      expect(statusPill).not.toHaveClass("pill-running");
    });

    const advanceBtn = screen.getByRole("button", { name: /Advance goal now: Harness v1.2 Release/i });
    await user.click(advanceBtn);

    expect(api.advanceGoal).toHaveBeenCalledWith("goal-1");
  });
});

describe("UpcomingSchedules", () => {
  const mockJob: api.SchedulerJob = {
    id: "job-1",
    name: "PR Watcher",
    schedule: "0 * * * *",
    prompt: "Check open PRs",
    enabled: true,
    createdAt: new Date().toISOString(),
    updatedAt: new Date().toISOString(),
  };

  beforeEach(() => {
    vi.clearAllMocks();
  });

  it("renders active scheduled jobs and handles Run Now", async () => {
    const user = userEvent.setup();
    vi.mocked(api.listJobs).mockResolvedValue({
      jobs: [mockJob],
      count: 1,
    });
    vi.mocked(api.runJobNow).mockResolvedValue({
      text: "Started",
      sessionID: "sess-1",
      toolActions: [],
    });

    render(<UpcomingSchedules />);

    await waitFor(() => {
      expect(screen.getByText("PR Watcher")).toBeInTheDocument();
      expect(screen.getByText("Cron")).toBeInTheDocument();
    });

    const runNowBtn = screen.getByRole("button", { name: /Run schedule now: PR Watcher/i });
    await user.click(runNowBtn);

    expect(api.runJobNow).toHaveBeenCalledWith("job-1");
  });
});

describe("SystemPulseCard", () => {
  it("renders operational engine health and model", () => {
    const health: api.HealthResponse = {
      status: "ok",
      engine: "RuneWeaver",
      version: "1.2.0",
      model: "claude-3-5-sonnet",
      provider: "Anthropic",
    };

    render(<SystemPulseCard health={health} stagedFilesCount={2} />);

    expect(screen.getByText("Operational")).toBeInTheDocument();
    expect(screen.getByText(/claude-3-5-sonnet/i)).toBeInTheDocument();
    expect(screen.getByText("2 files")).toBeInTheDocument();
  });
});

describe("RecentReports", () => {
  const mockCompletedRun: api.RunLogEntry = {
    id: "run-done-1",
    kind: "scheduler",
    status: "ok",
    message: "Morning Inbox Triage",
    response: "Processed 12 emails and flagged 2 PRs.",
    timestamp: Date.now() - 60000,
    durationMs: 4200,
    totalTokens: 1450,
  };

  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(api.listJobs).mockResolvedValue({ jobs: [], count: 0 });
  });

  it("renders completed report card", async () => {
    vi.mocked(api.listRuns).mockResolvedValue({
      runs: [mockCompletedRun],
      count: 1,
    });

    render(<RecentReports />);

    await waitFor(() => {
      expect(screen.getByText("Morning Inbox Triage")).toBeInTheDocument();
      expect(screen.getByText(/Processed 12 emails/i)).toBeInTheDocument();
      expect(screen.getByText("OK")).toBeInTheDocument();
      expect(screen.getByText("1,450 tokens")).toBeInTheDocument();
    });
  });

  it("renders completed report card and handles open session", async () => {
    const user = userEvent.setup();
    const onOpenSession = vi.fn();
    const runWithSession: api.RunLogEntry = {
      ...mockCompletedRun,
      sessionID: "sess-run-456",
    };
    vi.mocked(api.listRuns).mockResolvedValue({
      runs: [runWithSession],
      count: 1,
    });

    render(<RecentReports onOpenSession={onOpenSession} />);

    await waitFor(() => {
      expect(screen.getByText("Morning Inbox Triage")).toBeInTheDocument();
      expect(screen.getByRole("button", { name: /Thread/i })).toBeInTheDocument();
    });

    const threadBtn = screen.getByRole("button", { name: /Thread/i });
    await user.click(threadBtn);

    expect(onOpenSession).toHaveBeenCalledWith("sess-run-456");
  });

  it("hides the Thread button for index runs even if a sessionID is present", async () => {
    const indexRun: api.RunLogEntry = {
      id: "run-index-1",
      kind: "index",
      status: "ok",
      message: "Indexed 150 documents",
      timestamp: Date.now() - 30000,
      sessionID: "sess-index-ignore",
    };
    vi.mocked(api.listRuns).mockResolvedValue({
      runs: [indexRun],
      count: 1,
    });

    render(<RecentReports onOpenSession={vi.fn()} />);
    await userEvent.setup().click(await screen.findByRole("tab", { name: "All (1)" }));
    await waitFor(() => {
      expect(screen.getByText("Indexed 150 documents")).toBeInTheDocument();
      expect(screen.getByRole("button", { name: /Inspect Run/i })).toBeInTheDocument();
      expect(screen.queryByRole("button", { name: /Thread/i })).not.toBeInTheDocument();
    });
  });

  it("classifies run kinds accurately via getReportRunKind", () => {
    expect(getReportRunKind({ id: "1", goalId: "g-1", kind: "chat", status: "ok", message: "", timestamp: 0 })).toEqual({
      kind: "goal",
      label: "Goal",
      className: "kind-goal",
    });
    expect(getReportRunKind({ id: "2", jobID: "j-1", kind: "chat", status: "ok", message: "", timestamp: 0 })).toEqual({
      kind: "schedule",
      label: "Scheduled",
      className: "kind-schedule",
    });
    expect(getReportRunKind({ id: "3", kind: "index", status: "ok", message: "", timestamp: 0 })).toEqual({
      kind: "index",
      label: "Index",
      className: "kind-index",
    });
    expect(getReportRunKind({ id: "4", kind: "fanout", status: "ok", message: "", timestamp: 0 })).toEqual({
      kind: "fanout",
      label: "Fan-out",
      className: "kind-fanout",
    });
    expect(getReportRunKind({ id: "5", kind: "fanout_worker", status: "ok", message: "", timestamp: 0 })).toEqual({
      kind: "fanout_worker",
      label: "Worker",
      className: "kind-worker",
    });
    expect(getReportRunKind({ id: "6", kind: "chat", status: "ok", message: "", timestamp: 0 })).toEqual({
      kind: "chat",
      label: "Chat",
      className: "kind-chat",
    });
  });

  it("renders run kind badge and metric separator between duration and tokens", async () => {
    vi.mocked(api.listRuns).mockResolvedValue({
      runs: [mockCompletedRun],
      count: 1,
    });

    render(<RecentReports />);

    await waitFor(() => {
      const badge = screen.getByTestId("report-kind-badge");
      expect(badge).toHaveTextContent("Scheduled");
      expect(badge).toHaveClass("kind-schedule");
      // Check duration, tokens, and bullet separator
      expect(screen.getByText("4.2s")).toBeInTheDocument();
      expect(screen.getByText("1,450 tokens")).toBeInTheDocument();
      expect(screen.getByText("•")).toBeInTheDocument();
    });
  });

  it("renders cancelled and skipped reports with appropriate outcome badges", async () => {
    const skippedRun: api.RunLogEntry = {
      id: "run-skip-1",
      jobID: "job-1",
      kind: "scheduler",
      status: "skipped",
      message: "Skipped 'Inbox triage': already running",
      timestamp: Date.now() - 10000,
    };
    const cancelledRun: api.RunLogEntry = {
      id: "run-cancel-1",
      kind: "goal",
      status: "cancelled",
      message: "Goal advancement aborted",
      timestamp: Date.now() - 20000,
    };
    vi.mocked(api.listRuns).mockResolvedValue({
      runs: [skippedRun, cancelledRun],
      count: 2,
    });

    render(<RecentReports />);

    await waitFor(() => {
      expect(screen.getByText("SKIPPED")).toBeInTheDocument();
      expect(screen.getByText("CANCELLED")).toBeInTheDocument();
      expect(screen.getByText("Skipped 'Inbox triage': already running")).toBeInTheDocument();
      expect(screen.getByText("Goal advancement aborted")).toBeInTheDocument();
    });
  });

  it("refetches recent reports on visibilitychange", async () => {
    vi.mocked(api.listRuns).mockResolvedValue({
      runs: [mockCompletedRun],
      count: 1,
    });

    render(<RecentReports />);

    await waitFor(() => {
      expect(screen.getByText("Morning Inbox Triage")).toBeInTheDocument();
    });

    const newRun: api.RunLogEntry = {
      id: "run-fresh-1",
      kind: "index",
      status: "ok",
      message: "Indexed workspace files",
      timestamp: Date.now(),
    };
    vi.mocked(api.listRuns).mockResolvedValue({
      runs: [newRun, mockCompletedRun],
      count: 2,
    });

    // Fire visibilitychange event
    const visibilityDescriptor = Object.getOwnPropertyDescriptor(
      document,
      "visibilityState",
    );
    Object.defineProperty(document, "visibilityState", {
      configurable: true,
      get: () => "visible",
    });
    try {
      document.dispatchEvent(new Event("visibilitychange"));

      // Routine index runs appear when switching from Notable to All.
      const allTab = await screen.findByRole("tab", { name: /All \(2\)/i });
      await userEvent.setup().click(allTab);

      await waitFor(() => {
        expect(screen.getByText("Indexed workspace files")).toBeInTheDocument();
      });
    } finally {
      // The override must not leak into later cases: jsdom ships no own visibilityState descriptor
      // (the accessor lives on the prototype), so an unremoved override would pin every
      // visibility-gated refetch open for the rest of the file.
      if (visibilityDescriptor) {
        Object.defineProperty(document, "visibilityState", visibilityDescriptor);
      } else {
        delete (document as { visibilityState?: unknown }).visibilityState;
      }
    }
  });
});

describe("DashboardView integration", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(api.listIdeas).mockResolvedValue({ ideas: [], count: 0 });
    vi.mocked(api.listApprovals).mockResolvedValue({ approvals: [], count: 0 });
    vi.mocked(api.listGoals).mockResolvedValue({ goals: [], count: 0 });
    vi.mocked(api.listRuns).mockResolvedValue({ runs: [], count: 0 });
    vi.mocked(api.listJobs).mockResolvedValue({ jobs: [], count: 0 });
  });

  it("mounts full dashboard with welcome header and sections", async () => {
    // Absent persona is the stock-address path: with nothing published the
    // headline keeps greeting Operator exactly as before.
    resetPersonaSignalsForTesting();
    const onSelectTab = vi.fn();
    const onPromptSubmit = vi.fn();

    render(
      <DashboardView
        health={{ status: "ok", engine: "RuneWeaver", version: "1.0.0" }}
        onSelectTab={onSelectTab}
        onOpenChatWithPrompt={onPromptSubmit}
      />,
    );

    await waitFor(() => {
      expect(screen.getByRole("region", { name: "Executive Operations Dashboard" })).toBeInTheDocument();
      expect(screen.getByText(/Operator/i)).toBeInTheDocument();
      expect(screen.getByPlaceholderText(/Ask RuneWeaver anything/i)).toBeInTheDocument();
    });
  });

  it("greets the persona owner by name when userName is set", async () => {
    // A saved owner name personalizes the headline, proving the greeting reads
    // the shared persona store instead of the stock address.
    resetPersonaSignalsForTesting();
    publishPersonaFromSettings({
      assistantName: "Zephyra",
      tone: "warm",
      style: "",
      userName: "Kupan",
      avatar: "rose",
    });

    render(
      <DashboardView
        health={{ status: "ok", engine: "RuneWeaver", version: "1.0.0" }}
        onSelectTab={vi.fn()}
      />,
    );

    await waitFor(() => {
      expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent(/Kupan/);
    });
    expect(
      screen.getByRole("heading", { level: 1 }),
    ).not.toHaveTextContent(/Operator/);
  });

  it("falls back to Operator when the persona user name is blank", async () => {
    // Whitespace-only owner names carry no address, so the headline keeps the
    // stock fallback rather than greeting an empty string.
    resetPersonaSignalsForTesting();
    publishPersonaFromSettings({
      assistantName: "Zephyra",
      tone: "warm",
      style: "",
      userName: "   ",
      avatar: "rose",
    });

    render(
      <DashboardView
        health={{ status: "ok", engine: "RuneWeaver", version: "1.0.0" }}
        onSelectTab={vi.fn()}
      />,
    );

    await waitFor(() => {
      expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent(
        /Operator/,
      );
    });
  });

  it("forwards onOpenSession from child components", async () => {
    const user = userEvent.setup();
    const onOpenSession = vi.fn();
    vi.mocked(api.listRuns).mockResolvedValue({
      runs: [
        {
          id: "run-recent-99",
          kind: "interactive",
          status: "ok",
          message: "Check build health",
          sessionID: "session-target-777",
          timestamp: Date.now(),
        },
      ],
      count: 1,
    });

    render(
      <DashboardView
        health={{ status: "ok", engine: "RuneWeaver", version: "1.0.0" }}
        onSelectTab={vi.fn()}
        onOpenSession={onOpenSession}
      />,
    );

    await waitFor(() => {
      expect(screen.getByRole("button", { name: /Thread/i })).toBeInTheDocument();
    });

    await user.click(screen.getByRole("button", { name: /Thread/i }));
    expect(onOpenSession).toHaveBeenCalledWith("session-target-777");
  });

  it("refreshes goals when an idea is accepted", async () => {
    const user = userEvent.setup();
    const mockIdea = {
      id: "idea-refresh-1",
      kind: "maintenance",
      title: "Clean build artifacts",
      body: "Clean temporary build files",
      status: "proposed",
      createdAt: Date.now(),
      updatedAt: Date.now(),
    };
    vi.mocked(api.listIdeas).mockResolvedValue({ ideas: [mockIdea as any], count: 1 });
    vi.mocked(api.acceptIdea).mockResolvedValue({ ...mockIdea, status: "accepted" } as any);
    vi.mocked(api.listGoals).mockResolvedValue({ goals: [], count: 0 });

    render(
      <DashboardView
        health={{ status: "ok", engine: "RuneWeaver", version: "1.0.0" }}
        onSelectTab={vi.fn()}
      />,
    );

    await waitFor(() => {
      expect(screen.getByText("Clean build artifacts")).toBeInTheDocument();
    });

    const initialGoalCalls = vi.mocked(api.listGoals).mock.calls.length;

    const acceptBtn = screen.getByRole("button", { name: /Accept idea: Clean build artifacts/i });
    await user.click(acceptBtn);

    await waitFor(() => {
      expect(vi.mocked(api.listGoals).mock.calls.length).toBeGreaterThan(initialGoalCalls);
    });
  });
});

describe("DashboardGreetingIdentity", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    // The persona store is a module singleton: each greeting test starts
    // detached so the resolved colorway and state prove the current publish.
    resetPersonaSignalsForTesting();
    clearSharedRecentRunsForTesting();
    vi.mocked(api.listIdeas).mockResolvedValue({ ideas: [], count: 0 });
    vi.mocked(api.listApprovals).mockResolvedValue({ approvals: [], count: 0 });
    vi.mocked(api.listGoals).mockResolvedValue({ goals: [], count: 0 });
    vi.mocked(api.listRuns).mockResolvedValue({ runs: [], count: 0 });
    vi.mocked(api.listJobs).mockResolvedValue({ jobs: [], count: 0 });
  });

  function renderDashboard(onSelectTab = vi.fn()) {
    render(
      <DashboardView
        health={{ status: "ok", engine: "RuneWeaver", version: "1.0.0" }}
        onSelectTab={onSelectTab}
      />,
    );
    return onSelectTab;
  }

  it("renders the 112px avatar with resolved colorway, name, and working title truncated to 60 chars", async () => {
    publishPersonaFromSettings({
      assistantName: "Zephyra",
      tone: "warm",
      style: "",
      userName: "Kupan",
      avatar: "rose",
    });
    const longMessage = `Migrating the scheduler ledger to the new durable schema with ${"x".repeat(80)}`;
    vi.mocked(api.listRuns).mockResolvedValue({
      runs: [
        {
          id: "run-working-1",
          kind: "goal",
          status: "running",
          message: longMessage,
          timestamp: Date.now(),
        } as any,
      ],
      count: 1,
    });

    renderDashboard();

    const avatar = await screen.findByTestId("dashboard-persona-avatar");
    expect(avatar.tagName).toBe("IMG");
    // Resolved colorway plus working state drive the frame, and the rendered
    // edge pins the greeting size.
    expect(avatar.getAttribute("src")).toBe("/avatars/wisp-rose-working-64.png");
    expect(avatar.getAttribute("width")).toBe("112");
    expect(avatar.getAttribute("height")).toBe("112");
    expect(screen.getByTestId("dashboard-persona-name")).toHaveTextContent("Zephyra");

    const caption = await screen.findByTestId("dashboard-persona-caption");
    const expectedTitle = longMessage.slice(0, 60);
    expect(caption.textContent).toContain("Working on");
    expect(caption.textContent).toContain(expectedTitle);
    // The tail beyond the budget never reaches the one-line caption.
    expect(caption.textContent).not.toContain(longMessage.slice(60));
    // The avatar image exists exactly once in the dashboard mount.
    expect(document.querySelectorAll(".persona-avatar").length).toBe(1);
  });

  it("routes the attention count button to approvals when approvals are pending", async () => {
    const user = userEvent.setup();
    const onSelectTab = vi.fn();
    publishPersonaFromSettings({ assistantName: "Vex", avatar: "cyan" });
    vi.mocked(api.listApprovals).mockResolvedValue({
      approvals: [
        { id: "a1", toolName: "email.send" } as any,
        { id: "a2", toolName: "files.write" } as any,
      ],
      count: 2,
    });
    vi.mocked(api.listGoals).mockResolvedValue({
      goals: [{ id: "g1", status: "needs_input", title: "Blocked" } as any],
      count: 1,
    });

    renderDashboard(onSelectTab);

    const caption = await screen.findByTestId("dashboard-persona-caption");
    expect(caption.tagName).toBe("BUTTON");
    expect(caption.textContent).toContain("3");
    await user.click(caption);
    expect(onSelectTab).toHaveBeenCalledWith("approvals");
  });

  it("routes the attention count button to goals when only goals need input", async () => {
    const user = userEvent.setup();
    const onSelectTab = vi.fn();
    publishPersonaFromSettings({ assistantName: "Vex", avatar: "cyan" });
    vi.mocked(api.listApprovals).mockResolvedValue({ approvals: [], count: 0 });
    vi.mocked(api.listGoals).mockResolvedValue({
      goals: [{ id: "g1", status: "needs_input", title: "Blocked" } as any],
      count: 1,
    });

    renderDashboard(onSelectTab);

    const caption = await screen.findByTestId("dashboard-persona-caption");
    expect(caption.tagName).toBe("BUTTON");
    expect(caption.textContent).toContain("1");
    await user.click(caption);
    expect(onSelectTab).toHaveBeenCalledWith("goals");
  });

  it("renders the sleeping copy after ten quiet minutes with the sleeping frame", async () => {
    publishPersonaFromSettings({ assistantName: "Zephyra", avatar: "violet" });
    publishAgentActivity(Date.now() - AVATAR_SLEEP_MS - 1000);

    renderDashboard();

    const avatar = await screen.findByTestId("dashboard-persona-avatar");
    expect(avatar.getAttribute("src")).toContain("-sleeping-64");
    const caption = await screen.findByTestId("dashboard-persona-caption");
    expect(caption.textContent).toMatch(/Resting/i);
  });

  it("renders the idle copy when history exists but nothing is live", async () => {
    publishPersonaFromSettings({ assistantName: "Zephyra", avatar: "emerald" });
    vi.mocked(api.listRuns).mockResolvedValue({
      runs: [
        {
          id: "run-done-1",
          kind: "scheduler",
          status: "ok",
          message: "Morning triage",
          timestamp: Date.now() - 60000,
        } as any,
      ],
      count: 1,
    });

    renderDashboard();

    const caption = await screen.findByTestId("dashboard-persona-caption");
    expect(caption.textContent).toMatch(/All caught up/i);
    const avatar = screen.getByTestId("dashboard-persona-avatar");
    expect(avatar.getAttribute("src")).toContain("-idle-64");
  });

  it("renders no caption on empty data while keeping avatar and name", async () => {
    // Fresh dashboard: no approvals, no goals, no runs, no activity clock.
    // The cluster keeps identity (avatar plus stock name) but claims no mood.
    renderDashboard();

    const identity = await screen.findByTestId("dashboard-greeting-identity");
    expect(identity).toBeInTheDocument();
    expect(screen.getByTestId("dashboard-persona-avatar")).toBeInTheDocument();
    expect(screen.getByTestId("dashboard-persona-name")).toHaveTextContent(
      "Rune Weaver Agent",
    );
    await waitFor(() => {
      expect(api.listRuns).toHaveBeenCalled();
    });
    await waitFor(() => {
      expect(screen.queryByTestId("dashboard-persona-caption")).toBeNull();
    });
  });
});
