// Rune Weaver Dashboard — Tests verifying heartbeats are excluded from Recent Reports Notable.

import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import RecentReports from "./RecentReports";
import { listJobs, listRuns } from "../../api";
import { clearSharedRecentRunsForTesting } from "./sharedRuns";

vi.mock("../../api", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../../api")>();
  return {
    ...actual,
    listRuns: vi.fn(),
    listJobs: vi.fn(),
  };
});

vi.mock("../../hooks/useSharedWebSocket", () => ({
  useSharedWebSocket: vi.fn(),
}));

describe("RecentReports heartbeat filtering", () => {
  beforeEach(() => {
    clearSharedRecentRunsForTesting();
    vi.clearAllMocks();
    vi.mocked(listJobs).mockResolvedValue({ jobs: [], count: 0 });
  });

  it("excludes heartbeat and heartbeat_ok runs from Notable and shows them under All", async () => {
    const user = userEvent.setup();
    vi.mocked(listRuns).mockResolvedValue({
      runs: [
        {
          id: "r-hb-1",
          kind: "heartbeat",
          status: "ok",
          message: "Proactive Heartbeat Check-In",
          response: "Alerted on overdue goal",
          durationMs: 1200,
          timestamp: Date.now(),
        },
        {
          id: "r-hb-ok",
          kind: "heartbeat_ok",
          status: "ok",
          message: "Proactive Heartbeat Quiet",
          response: "All clear",
          durationMs: 400,
          timestamp: Date.now() - 1000,
        },
        {
          id: "r-sch-1",
          kind: "scheduler",
          status: "ok",
          message: "Morning Digest",
          response: "Summary delivered",
          durationMs: 2500,
          timestamp: Date.now() - 2000,
        },
      ],
      count: 3,
    });

    render(<RecentReports />);

    expect(await screen.findByText("Summary delivered")).toBeInTheDocument();
    expect(screen.queryByText("Alerted on overdue goal")).not.toBeInTheDocument();
    expect(screen.queryByText("All clear")).not.toBeInTheDocument();

    const notableTab = screen.getByRole("tab", { name: "Notable (1)" });
    expect(notableTab).toHaveAttribute("aria-selected", "true");

    await user.click(screen.getByRole("tab", { name: "All (3)" }));
    expect(screen.getByText("Alerted on overdue goal")).toBeInTheDocument();
    expect(screen.getByText("All clear")).toBeInTheDocument();
  });

  it("keeps Notable (0) | All (N) toggle when only heartbeat runs exist", async () => {
    const user = userEvent.setup();
    vi.mocked(listRuns).mockResolvedValue({
      runs: [
        {
          id: "r-hb-only",
          kind: "heartbeat",
          status: "ok",
          message: "Proactive Heartbeat",
          response: "Checked flight monitor",
          durationMs: 900,
          timestamp: Date.now(),
        },
      ],
      count: 1,
    });

    render(<RecentReports />);

    expect(await screen.findByRole("tab", { name: "Notable (0)" })).toBeInTheDocument();
    expect(screen.getByText(/Switch to All to inspect routine and heartbeat runs/i)).toBeInTheDocument();
    expect(screen.queryByText("Checked flight monitor")).not.toBeInTheDocument();

    await user.click(screen.getByRole("tab", { name: "All (1)" }));
    expect(screen.getByText("Checked flight monitor")).toBeInTheDocument();
  });
});
