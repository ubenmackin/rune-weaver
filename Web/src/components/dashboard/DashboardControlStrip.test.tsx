// Rune Weaver Dashboard — Tests for the At-a-Glance Control Strip.

import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../../api";
import DashboardControlStrip from "./DashboardControlStrip";
import { clearSharedRecentRunsForTesting } from "./sharedRuns";

vi.mock("../../api", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../../api")>();
  return {
    ...actual,
    listRuns: vi.fn(),
    listJobs: vi.fn(),
    listScheduledSends: vi.fn(),
  };
});

describe("DashboardControlStrip", () => {
  beforeEach(() => {
    clearSharedRecentRunsForTesting();
    vi.clearAllMocks();
  });

  it("renders pulse, live sub-agents, planned check-ins/sends/cron, and watchers", async () => {
    vi.mocked(api.listRuns).mockResolvedValue({
      runs: [
        { id: "r1", kind: "fanout", status: "running", message: "Parent", timestamp: Date.now() },
        { id: "w1", kind: "fanout_worker", status: "running", message: "Worker 1", timestamp: Date.now() },
        { id: "w2", kind: "fanout_worker", status: "running", message: "Worker 2", timestamp: Date.now() },
      ],
      count: 3,
    });
    vi.mocked(api.listJobs).mockResolvedValue({
      jobs: [
        {
          id: "j1",
          name: "Lightning Lanes",
          schedule: "",
          prompt: "Book",
          enabled: true,
          runAt: "2027-06-02T13:45:00Z",
          createdAt: "2026-12-28T00:00:00Z",
          updatedAt: "2026-12-28T00:00:00Z",
        },
        {
          id: "j2",
          name: "Morning Digest",
          schedule: "0 7 * * *",
          prompt: "Digest",
          enabled: true,
          createdAt: "2026-12-28T00:00:00Z",
          updatedAt: "2026-12-28T00:00:00Z",
        },
        {
          id: "j3",
          name: "VIP Mail",
          schedule: "",
          prompt: "Watch",
          enabled: true,
          watcherSource: "email",
          createdAt: "2026-12-28T00:00:00Z",
          updatedAt: "2026-12-28T00:00:00Z",
        },
      ],
      count: 3,
    });
    vi.mocked(api.listScheduledSends).mockResolvedValue({
      sends: [
        {
          id: "s1",
          channel: "messages",
          status: "queued",
          recipient: "+15551234567",
          bodyText: "Flight check",
          fireAt: "2027-05-30T16:00:00Z",
          createdAt: "2026-12-28T00:00:00Z",
          updatedAt: "2026-12-28T00:00:00Z",
        },
      ],
      count: 1,
    });

    render(<DashboardControlStrip health={{ status: "green", engine: "RuneWeaver", version: "0.1.0" }} />);

    await waitFor(() => {
      expect(screen.getByText("Operational")).toBeInTheDocument();
      expect(screen.getByText("1 task · 2 sub-agents")).toBeInTheDocument();
      expect(screen.getByText("1 check-in · 1 send · 1 cron")).toBeInTheDocument();
      expect(screen.getByText("1 watcher")).toBeInTheDocument();
    });
  });

  it("shows All quiet when nothing is running", async () => {
    vi.mocked(api.listRuns).mockResolvedValue({ runs: [], count: 0 });
    vi.mocked(api.listJobs).mockResolvedValue({ jobs: [], count: 0 });
    vi.mocked(api.listScheduledSends).mockResolvedValue({ sends: [], count: 0 });

    render(<DashboardControlStrip health={{ status: "green", engine: "RuneWeaver", version: "0.1.0" }} />);

    await waitFor(() => {
      expect(screen.getByText("All quiet")).toBeInTheDocument();
      expect(screen.getByText("None")).toBeInTheDocument();
    });
  });

  it("invokes in-place focus callbacks when clicking pills", async () => {
    vi.mocked(api.listRuns).mockResolvedValue({ runs: [], count: 0 });
    vi.mocked(api.listJobs).mockResolvedValue({ jobs: [], count: 0 });
    vi.mocked(api.listScheduledSends).mockResolvedValue({ sends: [], count: 0 });

    const onFocusPulse = vi.fn();
    const onOpenRuns = vi.fn();
    const onOpenSchedules = vi.fn();

    render(
      <DashboardControlStrip
        health={{ status: "green", engine: "RuneWeaver", version: "0.1.0" }}
        onFocusPulse={onFocusPulse}
        onOpenRuns={onOpenRuns}
        onOpenSchedules={onOpenSchedules}
      />,
    );

    fireEvent.click(await screen.findByRole("button", { name: /Pulse:/i }));
    fireEvent.click(screen.getByRole("button", { name: /Live:/i }));
    fireEvent.click(screen.getByRole("button", { name: /Planned:/i }));

    expect(onFocusPulse).toHaveBeenCalledTimes(1);
    expect(onOpenRuns).toHaveBeenCalledTimes(1);
    expect(onOpenSchedules).toHaveBeenCalledTimes(1);
  });
});
