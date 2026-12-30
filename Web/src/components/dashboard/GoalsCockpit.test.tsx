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
    listSpaces: vi.fn(),
    patchGoal: vi.fn(),
    advanceGoal: vi.fn(),
  };
});

describe("GoalsCockpit", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(api.listSpaces).mockResolvedValue({ spaces: [], count: 0 });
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

  it("smart-defaults to Spaces when at least 1 active Space exists", async () => {
    vi.mocked(api.listGoals).mockResolvedValue({ goals: [], count: 0 });
    vi.mocked(api.listSpaces).mockResolvedValue({
      spaces: [
        {
          id: "sp-1",
          name: "June Disney Trip",
          summary: "Lightning Lanes",
          brief: "",
          status: "active",
          colorToken: "purple",
          checklistDone: 1,
          checklistTotal: 2,
          sessionCount: 3,
          goalCount: 1,
          jobCount: 2,
          createdAt: "2026-12-01T00:00:00Z",
          updatedAt: "2026-12-28T00:00:00Z",
        },
      ],
      count: 1,
    });
    const onStartChat = vi.fn();

    render(<GoalsCockpit onStartChatInSpace={onStartChat} />);

    await waitFor(() => {
      expect(screen.getByRole("tab", { name: "Spaces (1)" })).toHaveAttribute("aria-selected", "true");
      expect(screen.getByText("June Disney Trip")).toBeInTheDocument();
      expect(screen.getByText("Lightning Lanes")).toBeInTheDocument();
      expect(screen.getByText("3 chats · 1 goals · 2 sched")).toBeInTheDocument();
      expect(screen.queryByRole("progressbar")).not.toBeInTheDocument();
    });

    fireEvent.click(screen.getByRole("button", { name: "New chat in June Disney Trip" }));
    expect(onStartChat).toHaveBeenCalledWith("sp-1");
  });
});
