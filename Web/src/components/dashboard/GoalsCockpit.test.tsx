// Rune Weaver Dashboard — Tests for GoalsCockpit including paused/open goals and Resume action.

import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../../api";
import GoalsCockpit from "./GoalsCockpit";

vi.mock("../../api", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../../api")>();
  return {
    ...actual,
    listGoals: vi.fn(),
    patchGoal: vi.fn(),
    advanceGoal: vi.fn(),
  };
});

describe("GoalsCockpit", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it("shows paused goals in the count and lets the user resume them while hiding achieved/abandoned", async () => {
    const now = Date.now();
    vi.mocked(api.listGoals).mockResolvedValue({
      goals: [
        {
          id: "g-achieved",
          title: "Finished harness ideas",
          statement: "Done",
          status: "achieved",
          progress: { done: 1, total: 1 },
          stepIntervalMinutes: 240,
          nextDueAt: null,
          originSessionId: null,
          createdAt: now,
          updatedAt: now,
        },
        {
          id: "g-paused",
          title: "Develop a crypto trading plan",
          statement: "Paper trades",
          status: "paused",
          progress: { done: 1, total: 12 },
          stepIntervalMinutes: 1440,
          nextDueAt: null,
          originSessionId: null,
          createdAt: now,
          updatedAt: now,
        },
      ],
      count: 2,
    });
    vi.mocked(api.patchGoal).mockResolvedValue({
      goal: {
        id: "g-paused",
        title: "Develop a crypto trading plan",
        statement: "Paper trades",
        status: "active",
        progress: { done: 1, total: 12 },
        stepIntervalMinutes: 1440,
        nextDueAt: null,
        originSessionId: null,
        createdAt: now,
        updatedAt: now,
      },
      steps: [],
      events: [],
    });

    render(<GoalsCockpit />);

    await waitFor(() => {
      expect(screen.getByRole("tab", { name: "Goals (1)" })).toBeInTheDocument();
      expect(screen.getByText("Develop a crypto trading plan")).toBeInTheDocument();
      expect(screen.queryByText("Finished harness ideas")).not.toBeInTheDocument();
    });

    fireEvent.click(screen.getByRole("button", { name: "Resume goal: Develop a crypto trading plan" }));

    await waitFor(() => {
      expect(api.patchGoal).toHaveBeenCalledWith("g-paused", { status: "active" });
    });
  });
});
