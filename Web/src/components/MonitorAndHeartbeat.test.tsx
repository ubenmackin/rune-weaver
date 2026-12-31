// Rune Weaver Dashboard Tests — Stateful Monitors & Proactive Heartbeat UI.

import { describe, expect, it, vi, beforeEach } from "vitest";
import { act, fireEvent, render, renderHook, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import MonitorOptionField from "./MonitorOptionField";
import SchedulerJobBadges from "./SchedulerJobBadges";
import HeartbeatSettingsCard from "./settings/HeartbeatSettingsCard";
import { isSettingsFormDirty } from "./settings/useSettingsDirty";
import { useSettingsFormState } from "./settings/useSettingsFormState";
import { buildHeartbeatPayload } from "./settings/useSettingsSave";
import DashboardControlStrip from "./dashboard/DashboardControlStrip";
import RecentReports, { getReportRunKind } from "./dashboard/RecentReports";
import SystemPulseCard from "./dashboard/SystemPulseCard";
import { getSharedRecentRuns } from "./dashboard/sharedRuns";
import { buildComingUpItems } from "./dashboard/comingUpHelpers";
import { listJobs, resolveHeartbeatConfig, type RunLogEntry, type SchedulerJob, type SettingsResponse } from "../api";

vi.mock("../api", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../api")>();
  return {
    ...actual,
    getHeartbeatStatus: vi.fn().mockResolvedValue({
      enabled: true,
      intervalMinutes: 30,
      quietHoursStart: "22:00",
      quietHoursEnd: "07:00",
      inQuietHours: false,
      lastBeatAt: new Date(Date.now() - 60_000).toISOString(),
      lastOutcome: "quiet_no_signals",
      lastSummary: "All quiet",
    }),
    runHeartbeatNow: vi.fn().mockResolvedValue({
      enabled: true,
      intervalMinutes: 30,
      quietHoursStart: "22:00",
      quietHoursEnd: "07:00",
      inQuietHours: false,
      lastBeatAt: new Date().toISOString(),
      lastOutcome: "clear",
      lastSummary: "Clear",
    }),
    listJobs: vi.fn().mockResolvedValue({
      count: 2,
      jobs: [
        {
          id: "m1",
          name: "Price Watch",
          schedule: "0 * * * *",
          prompt: "Check price",
          enabled: true,
          isMonitor: true,
          createdAt: "2026-12-01T00:00:00Z",
          updatedAt: "2026-12-01T00:00:00Z",
        },
        {
          id: "c1",
          name: "Morning Digest",
          schedule: "0 7 * * *",
          prompt: "Digest",
          enabled: true,
          isMonitor: false,
          createdAt: "2026-12-01T00:00:00Z",
          updatedAt: "2026-12-01T00:00:00Z",
        },
      ],
    }),
    listScheduledSends: vi.fn().mockResolvedValue({ count: 0, sends: [] }),
  };
});

vi.mock("./dashboard/sharedRuns", () => ({
  getSharedRecentRuns: vi.fn().mockResolvedValue([]),
  getSharedRunTitle: (run: RunLogEntry) => run.message?.trim() || run.id,
}));

vi.mock("../hooks/useSharedWebSocket", () => ({
  useSharedWebSocket: vi.fn(),
}));

describe("Stateful Monitors & Proactive Heartbeat UI", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it("toggles MonitorOptionField", async () => {
    const user = userEvent.setup();
    const onChange = vi.fn();
    render(<MonitorOptionField checked={false} onChange={onChange} />);
    await user.click(screen.getByRole("checkbox", { name: /Stateful Monitor/i }));
    expect(onChange).toHaveBeenCalledWith(true);
  });

  it("renders Monitor badge and consecutive unchanged count", () => {
    const job: SchedulerJob = {
      id: "m1",
      name: "Flight Watch",
      schedule: "0 * * * *",
      prompt: "Watch",
      enabled: true,
      isMonitor: true,
      monitorState: {
        lastCheckedAt: new Date(Date.now() - 120_000).toISOString(),
        lastSummary: "Still $420",
        consecutiveUnchanged: 4,
        consecutiveErrors: 0,
      },
      createdAt: "2026-12-01T00:00:00Z",
      updatedAt: "2026-12-01T00:00:00Z",
    };
    render(
      <SchedulerJobBadges
        job={job}
        hasBudgetOverride={false}
        effectiveBudget={25}
        budgetPolicySuffix=""
      />,
    );
    expect(screen.getByTestId("monitor-status-badge").textContent).toContain("Unchanged ×4");
  });

  it("renders no monitor badge for a plain cron job", () => {
    const job: SchedulerJob = {
      id: "c1",
      name: "Morning Digest",
      schedule: "0 7 * * *",
      prompt: "Digest",
      enabled: true,
      isMonitor: false,
      createdAt: "2026-12-01T00:00:00Z",
      updatedAt: "2026-12-01T00:00:00Z",
    };
    render(
      <SchedulerJobBadges
        job={job}
        hasBudgetOverride={false}
        effectiveBudget={25}
        budgetPolicySuffix=""
      />,
    );
    expect(screen.queryByTestId("monitor-status-badge")).toBeNull();
  });

  it("renders HeartbeatSettingsCard status and triggers manual beat", async () => {
    const user = userEvent.setup();
    render(
      <HeartbeatSettingsCard
        enabled={true}
        setEnabled={vi.fn()}
        intervalMinutes={30}
        setIntervalMinutes={vi.fn()}
        quietHoursStart="22:00"
        setQuietHoursStart={vi.fn()}
        quietHoursEnd="07:00"
        setQuietHoursEnd={vi.fn()}
        checklist=""
        setChecklist={vi.fn()}
      />,
    );
    await waitFor(() => {
      expect(screen.getByTestId("heartbeat-status-line").textContent).toContain("All quiet (0 tokens)");
    });
    await user.click(screen.getByTestId("heartbeat-run-now-btn"));
    await waitFor(() => {
      expect(screen.getByTestId("heartbeat-status-line").textContent).toContain("Clear");
    });
  });

  it("wires heartbeat card edits to their setters", async () => {
    const user = userEvent.setup();
    const setEnabled = vi.fn();
    const setIntervalMinutes = vi.fn();
    const setQuietHoursStart = vi.fn();
    const setQuietHoursEnd = vi.fn();
    const setChecklist = vi.fn();
    render(
      <HeartbeatSettingsCard
        enabled={false}
        setEnabled={setEnabled}
        intervalMinutes={30}
        setIntervalMinutes={setIntervalMinutes}
        quietHoursStart="22:00"
        setQuietHoursStart={setQuietHoursStart}
        quietHoursEnd="07:00"
        setQuietHoursEnd={setQuietHoursEnd}
        checklist=""
        setChecklist={setChecklist}
      />,
    );
    await user.click(screen.getByTestId("heartbeat-enabled-toggle"));
    expect(setEnabled).toHaveBeenCalledWith(true);
    fireEvent.change(screen.getByLabelText(/Interval/), { target: { value: "45" } });
    expect(setIntervalMinutes).toHaveBeenCalledWith("45");
    fireEvent.change(screen.getByLabelText("Quiet Hours Start"), { target: { value: "21:30" } });
    expect(setQuietHoursStart).toHaveBeenCalledWith("21:30");
    fireEvent.change(screen.getByLabelText("Quiet Hours End"), { target: { value: "06:45" } });
    expect(setQuietHoursEnd).toHaveBeenCalledWith("06:45");
  });

  it("tracks heartbeat edits in settings dirty state", () => {
    const storedSettings = {
      engineName: "",
      logLevel: "info",
      defaultProvider: "",
      providers: {},
      memoryVectorDBPath: "",
      memoryEpisodesDBPath: "",
      memoryEmbeddingModel: "",
      memoryEmbeddingBackend: "local",
      voiceSTTProvider: "",
      voiceWhisperModel: "",
      voiceTTSProvider: "",
      emailAccounts: [],
      pluginsDir: "~/.runeweaver/plugins",
      pluginsMarketplaceIndexURL:
        "https://raw.githubusercontent.com/ubenmackin/rune-weaver-marketplace/main/index.json",
      pluginsAutoRescan: true,
      configPath: "",
      heartbeat: {
        enabled: false,
        intervalMinutes: 30,
        quietHoursStart: "22:00",
        quietHoursEnd: "07:00",
        checklist: "",
      },
    } as unknown as SettingsResponse;
    const { result } = renderHook(() => useSettingsFormState());
    act(() => {
      result.current.populateForm(storedSettings);
    });
    expect(isSettingsFormDirty(result.current)).toBe(false);
    act(() => {
      result.current.setHeartbeatEnabled(true);
    });
    expect(isSettingsFormDirty(result.current)).toBe(true);
  });

  it("builds the heartbeat save payload from changed fields only", () => {
    const stored = resolveHeartbeatConfig({
      enabled: false,
      intervalMinutes: 30,
      quietHoursStart: "22:00",
      quietHoursEnd: "07:00",
      checklist: "",
    });
    const unchangedDraft = { ...stored };
    expect(buildHeartbeatPayload(stored, unchangedDraft)).toEqual({});
    expect(
      buildHeartbeatPayload(stored, { ...unchangedDraft, enabled: true }),
    ).toEqual({ enabled: true });
  });

  it("shows monitors and enabled heartbeat in DashboardControlStrip Armed pill", async () => {
    render(
      <DashboardControlStrip
        health={{
          status: "green",
          engine: "Rune Weaver",
          version: "0.1.0",
          heartbeat: {
            enabled: true,
            intervalMinutes: 30,
            quietHoursStart: "22:00",
            quietHoursEnd: "07:00",
            inQuietHours: false,
          },
        }}
      />,
    );
    await waitFor(() => {
      expect(screen.getByText(/1 monitor · Heartbeat 30m/)).toBeTruthy();
    });
  });

  it("classifies monitor and heartbeat report kinds cleanly", () => {
    const base: RunLogEntry = {
      id: "r1",
      kind: "chat",
      status: "ok",
      message: "msg",
      timestamp: new Date().toISOString(),
      toolActions: [],
    };
    expect(getReportRunKind({ ...base, kind: "monitor" }).label).toBe("Monitor");
    expect(getReportRunKind({ ...base, kind: "monitor_unchanged" }).label).toBe("Monitor · Quiet");
    expect(getReportRunKind({ ...base, kind: "heartbeat" }).label).toBe("Heartbeat");
    expect(getReportRunKind({ ...base, kind: "heartbeat_ok" }).label).toBe("Heartbeat · Clear");

    const items = buildComingUpItems([
      {
        id: "m1",
        name: "Price Watch",
        schedule: "0 * * * *",
        prompt: "Check price",
        enabled: true,
        isMonitor: true,
        createdAt: "2026-12-01T00:00:00Z",
        updatedAt: "2026-12-01T00:00:00Z",
      },
    ], []);
    expect(items[0]?.badgeLabel).toBe("Monitor");
  });

  it("hides quiet kinds under the default Notable filter and shows them under All", async () => {
    const monitorMessage = "Price dropped to $399";
    const unchangedMessage = "Monitor unchanged quietly";
    const heartbeatMessage = "Heartbeat all clear";
    const indexMessage = "Index sweep finished";
    const quietBase = {
      status: "ok",
      timestamp: new Date().toISOString(),
      toolActions: [],
    };
    const quietRuns: RunLogEntry[] = [
      {
        ...quietBase,
        id: "run-unchanged",
        kind: "monitor_unchanged",
        message: unchangedMessage,
      },
      {
        ...quietBase,
        id: "run-heartbeat",
        kind: "heartbeat_ok",
        message: heartbeatMessage,
      },
      {
        ...quietBase,
        id: "run-index",
        kind: "index",
        message: indexMessage,
      },
    ];
    const notableRuns: RunLogEntry[] = [
      { ...quietBase, id: "run-monitor", kind: "monitor", message: monitorMessage },
    ];
    vi.mocked(getSharedRecentRuns).mockResolvedValue([...notableRuns, ...quietRuns]);
    const { unmount } = render(<RecentReports />);
    await screen.findByText(monitorMessage);
    expect(screen.queryByText(unchangedMessage)).toBeNull();
    expect(screen.queryByText(heartbeatMessage)).toBeNull();
    expect(screen.queryByText(indexMessage)).toBeNull();
    await userEvent.setup().click(screen.getByRole("tab", { name: /^All \(/ }));
    expect(screen.getByText(unchangedMessage)).toBeTruthy();
    expect(screen.getByText(heartbeatMessage)).toBeTruthy();
    expect(screen.getByText(indexMessage)).toBeTruthy();
    expect(screen.getByText(monitorMessage)).toBeTruthy();
    unmount();
    // clearAllMocks keeps mockResolvedValue implementations, so reset the
    // shared-runs payload explicitly for the other tests in this file.
    vi.mocked(getSharedRecentRuns).mockResolvedValue([]);
  });

  it("renders the disabled heartbeat pulse row as Off", () => {
    render(
      <SystemPulseCard
        health={{
          status: "green",
          engine: "Rune Weaver",
          version: "0.1.0",
          heartbeat: {
            enabled: false,
            intervalMinutes: 30,
            quietHoursStart: "22:00",
            quietHoursEnd: "07:00",
            inQuietHours: false,
          },
        }}
      />,
    );
    expect(screen.getByTestId("pulse-heartbeat-status").textContent).toBe("Off");
  });

  it("renders the in-quiet-hours heartbeat pulse row", () => {
    render(
      <SystemPulseCard
        health={{
          status: "green",
          engine: "Rune Weaver",
          version: "0.1.0",
          heartbeat: {
            enabled: true,
            intervalMinutes: 30,
            quietHoursStart: "22:00",
            quietHoursEnd: "07:00",
            inQuietHours: true,
          },
        }}
      />,
    );
    expect(screen.getByTestId("pulse-heartbeat-status").textContent).toBe("Quiet until 07:00");
  });

  it("renders the active heartbeat pulse row with a last beat", () => {
    render(
      <SystemPulseCard
        health={{
          status: "green",
          engine: "Rune Weaver",
          version: "0.1.0",
          heartbeat: {
            enabled: true,
            intervalMinutes: 30,
            quietHoursStart: "22:00",
            quietHoursEnd: "07:00",
            inQuietHours: false,
            lastBeatAt: new Date(Date.now() - 60_000).toISOString(),
          },
        }}
      />,
    );
    expect(screen.getByTestId("pulse-heartbeat-status").textContent).toMatch(
      /^Active · 30m \(last /,
    );
  });

  it("renders the active heartbeat pulse row with no beat yet", () => {
    render(
      <SystemPulseCard
        health={{
          status: "green",
          engine: "Rune Weaver",
          version: "0.1.0",
          heartbeat: {
            enabled: true,
            intervalMinutes: 30,
            quietHoursStart: "22:00",
            quietHoursEnd: "07:00",
            inQuietHours: false,
          },
        }}
      />,
    );
    expect(screen.getByTestId("pulse-heartbeat-status").textContent).toBe("Active · every 30m");
  });

  it("renders no Armed pill with no enabled monitors, watchers, or heartbeat", async () => {
    vi.mocked(listJobs).mockResolvedValue({
      count: 1,
      jobs: [
        {
          id: "c1",
          name: "Morning Digest",
          schedule: "0 7 * * *",
          prompt: "Digest",
          enabled: true,
          isMonitor: false,
          createdAt: "2026-12-01T00:00:00Z",
          updatedAt: "2026-12-01T00:00:00Z",
        },
      ],
    });
    const { unmount } = render(
      <DashboardControlStrip
        health={{
          status: "green",
          engine: "Rune Weaver",
          version: "0.1.0",
        }}
      />,
    );
    await screen.findByText("1 cron");
    expect(screen.queryByText(/Armed:/)).toBeNull();
    unmount();
    // clearAllMocks keeps mockResolvedValue implementations, so restore the
    // two-job default the Armed-positive test in this file relies on.
    vi.mocked(listJobs).mockResolvedValue({
      count: 2,
      jobs: [
        {
          id: "m1",
          name: "Price Watch",
          schedule: "0 * * * *",
          prompt: "Check price",
          enabled: true,
          isMonitor: true,
          createdAt: "2026-12-01T00:00:00Z",
          updatedAt: "2026-12-01T00:00:00Z",
        },
        {
          id: "c1",
          name: "Morning Digest",
          schedule: "0 7 * * *",
          prompt: "Digest",
          enabled: true,
          isMonitor: false,
          createdAt: "2026-12-01T00:00:00Z",
          updatedAt: "2026-12-01T00:00:00Z",
        },
      ],
    });
  });
});
