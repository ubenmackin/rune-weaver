// Rune Weaver Dashboard — Tests for inline SpaceMonitorCard.

import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import SpaceMonitorCard from "./SpaceMonitorCard";
import { runJobNow } from "../api";

vi.mock("../api", async () => {
  const actual = await vi.importActual<typeof import("../api")>("../api");
  return {
    ...actual,
    runJobNow: vi.fn(),
  };
});

describe("SpaceMonitorCard", () => {
  it("renders monitor status badge, chips, summary, and triggers Run Now", async () => {
    const user = userEvent.setup();
    const onRunComplete = vi.fn();
    vi.mocked(runJobNow).mockResolvedValue({
      text: "ok",
      sessionID: "s-1",
      toolActions: [],
    });

    render(
      <SpaceMonitorCard
        job={{
          id: "job-1",
          name: "INNOCN 49 Monitor",
          schedule: "0 10 * * *",
          runAt: null,
          firedAt: null,
          enabled: true,
          createdBy: "user",
          isMonitor: true,
          monitorState: {
            lastCheckedAt: new Date().toISOString(),
            lastChangedAt: new Date().toISOString(),
            lastSummary: "Dropped to $499",
            consecutiveUnchanged: 0,
            consecutiveErrors: 0,
          },
        }}
        onRunComplete={onRunComplete}
      />,
    );

    expect(screen.getByText("Changed recently")).toBeInTheDocument();
    expect(screen.getByText("Dropped to $499")).toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: "Run Now" }));
    await waitFor(() => {
      expect(runJobNow).toHaveBeenCalledWith("job-1");
    });
    expect(onRunComplete).toHaveBeenCalledTimes(1);
  });

  it("renders error streak badge when monitor has consecutive errors", () => {
    render(
      <SpaceMonitorCard
        job={{
          id: "job-2",
          name: "Failing Watch",
          schedule: "0 10 * * *",
          runAt: null,
          firedAt: null,
          enabled: true,
          createdBy: "user",
          isMonitor: true,
          monitorState: {
            lastCheckedAt: new Date().toISOString(),
            lastChangedAt: null,
            lastSummary: "HTTP 503",
            consecutiveUnchanged: 0,
            consecutiveErrors: 3,
          },
        }}
      />,
    );

    expect(screen.getByText("Error streak")).toBeInTheDocument();
    expect(screen.getByText("Errors ×3")).toBeInTheDocument();
  });
});
