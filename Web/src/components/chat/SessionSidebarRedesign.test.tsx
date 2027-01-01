// Rune Weaver Dashboard — Tests for SessionSidebar redesign, persisted disclosures, and heartbeats.

import { render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import SessionSidebar from "../SessionSidebar";
import {
  archiveSession,
  listRuns,
  listSessions,
  listSpaces,
  runningSessionIDsFromRuns,
} from "../../api";
import { resetSharedRunsForTesting } from "../../hooks/useRunningRuns";
import {
  SIDEBAR_DISCLOSURES_STORAGE_KEY,
  SIDEBAR_TAB_STORAGE_KEY,
} from "./sidebarDisclosureState";

vi.mock("../../api", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../../api")>();
  return {
    ...actual,
    listSessions: vi.fn(),
    listSpaces: vi.fn(),
    archiveSession: vi.fn(),
    updateSessionTitle: vi.fn(),
    deleteSession: vi.fn(),
    listRuns: vi.fn(),
    runningSessionIDsFromRuns: vi.fn(),
    isActiveRunStatus: vi.fn((status: string) => status === "running"),
  };
});

vi.mock("../../hooks/useSharedWebSocket", () => ({
  useSharedWebSocket: vi.fn(),
}));

const NOW = new Date().toISOString();
const OLD_DATE = new Date(Date.now() - 10 * 24 * 60 * 60 * 1000).toISOString();

const FLORIDA_SPACE = {
  id: "sp-florida",
  name: "Florida Trip 2027",
  summary: "",
  brief: "",
  status: "active" as const,
  colorToken: "amber" as const,
  checklistDone: 0,
  checklistTotal: 0,
  sessionCount: 1,
  goalCount: 0,
  jobCount: 0,
  createdAt: OLD_DATE,
  updatedAt: NOW,
};

function makeHeartbeat(index: number) {
  return {
    id: `hb-${index}`,
    title: `Heartbeat alert #${index}`,
    messageCount: 1,
    createdAt: NOW,
    updatedAt: NOW,
    source: "heartbeat",
  };
}

describe("SessionSidebar redesign", () => {
  beforeEach(() => {
    resetSharedRunsForTesting();
    vi.clearAllMocks();
    localStorage.clear();
    vi.mocked(listRuns).mockResolvedValue({ runs: [], count: 0 });
    vi.mocked(runningSessionIDsFromRuns).mockReturnValue([]);
    vi.mocked(listSpaces).mockResolvedValue({ spaces: [], count: 0 });
    vi.mocked(archiveSession).mockResolvedValue(undefined);
  });

  it("excludes heartbeats, scheduled, webhooks, and goals from Chats and groups them under single-header disclosures in Automations", async () => {
    const user = userEvent.setup();
    vi.mocked(listSessions).mockResolvedValue({
      sessions: [
        { id: "c-1", title: "Normal chat", messageCount: 2, createdAt: NOW, updatedAt: NOW, source: "chat" },
        { id: "hb-1", title: "Heartbeat (4:05 PM)", messageCount: 1, createdAt: NOW, updatedAt: NOW, source: "heartbeat" },
        { id: "sch-1", title: "Morning Briefing", messageCount: 1, createdAt: NOW, updatedAt: NOW, source: "scheduler" },
        { id: "wh-1", title: "GitHub Webhook", messageCount: 1, createdAt: NOW, updatedAt: NOW, source: "webhook" },
        { id: "g-1", title: "Plan Migration", messageCount: 1, createdAt: NOW, updatedAt: NOW, source: "goal" },
      ],
      count: 5,
    });

    render(
      <SessionSidebar
        currentSessionID="c-1"
        onSelectSession={vi.fn()}
        onNewSession={vi.fn()}
        isOpen
        onToggleOpen={vi.fn()}
      />,
    );

    await screen.findByText("Normal chat");
    expect(screen.queryByText("Heartbeat (4:05 PM)")).not.toBeInTheDocument();
    expect(screen.queryByText("Morning Briefing")).not.toBeInTheDocument();
    expect(screen.queryByText("GitHub Webhook")).not.toBeInTheDocument();
    expect(screen.queryByText("Plan Migration")).not.toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: "Automations" }));
    expect(screen.queryByText("Normal chat")).not.toBeInTheDocument();

    // Scheduled, Goals, and Webhooks default expanded
    expect(screen.getByText("Morning Briefing")).toBeInTheDocument();
    expect(screen.getByText("Plan Migration")).toBeInTheDocument();
    expect(screen.getByText("GitHub Webhook")).toBeInTheDocument();

    // Heartbeats uses a single header-as-disclosure and starts collapsed
    const hbSection = screen.getByTestId("auto-section-heartbeats");
    expect(within(hbSection).getAllByText("Heartbeats")).toHaveLength(1);
    const hbToggle = within(hbSection).getByRole("button", { name: /^Heartbeats/i });
    expect(hbToggle).toHaveAttribute("aria-expanded", "false");
    expect(screen.queryByText("Heartbeat (4:05 PM)")).not.toBeInTheDocument();

    await user.click(hbToggle);
    expect(hbToggle).toHaveAttribute("aria-expanded", "true");
    expect(screen.getByText("Heartbeat (4:05 PM)")).toBeInTheDocument();
  });

  it("caps displayed heartbeats at 10 with Show all, 24h Runs link, and Clear archive action", async () => {
    const user = userEvent.setup();
    const onOpenRuns = vi.fn();
    const heartbeats = Array.from({ length: 12 }, (_, idx) => makeHeartbeat(idx + 1));
    vi.mocked(listSessions).mockResolvedValue({
      sessions: heartbeats,
      count: heartbeats.length,
    });

    localStorage.setItem(SIDEBAR_TAB_STORAGE_KEY, "automations");
    localStorage.setItem(
      SIDEBAR_DISCLOSURES_STORAGE_KEY,
      JSON.stringify({ "section:auto_heartbeats": true }),
    );

    render(
      <SessionSidebar
        currentSessionID="none"
        onSelectSession={vi.fn()}
        onNewSession={vi.fn()}
        onOpenRuns={onOpenRuns}
        isOpen
        onToggleOpen={vi.fn()}
      />,
    );

    expect(await screen.findByText("Heartbeat alert #1")).toBeInTheDocument();
    expect(screen.getByText("Heartbeat alert #10")).toBeInTheDocument();
    expect(screen.queryByText("Heartbeat alert #11")).not.toBeInTheDocument();
    expect(screen.getByText(/Last 24h/)).toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: "Show all (12)" }));
    expect(screen.getByText("Heartbeat alert #12")).toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: /Older in Runs/i }));
    expect(onOpenRuns).toHaveBeenCalledTimes(1);

    await user.click(screen.getByRole("button", { name: /View full history in Runs/i }));
    expect(onOpenRuns).toHaveBeenCalledTimes(2);

    expect(screen.getByRole("button", { name: "Clear heartbeats" })).toHaveAttribute(
      "title",
      "Archive all heartbeat sessions",
    );

    await user.click(screen.getByRole("button", { name: "Clear heartbeats" }));
    await waitFor(() => {
      expect(archiveSession).toHaveBeenCalledTimes(12);
    });
    await waitFor(() => {
      expect(screen.queryByText("Heartbeat alert #1")).not.toBeInTheDocument();
    });
  });

  it("archives all heartbeat sessions when Clear is clicked while display is capped at 10", async () => {
    const user = userEvent.setup();
    const heartbeats = Array.from({ length: 12 }, (_, idx) => makeHeartbeat(idx + 1));
    vi.mocked(listSessions).mockResolvedValue({
      sessions: heartbeats,
      count: heartbeats.length,
    });

    localStorage.setItem(SIDEBAR_TAB_STORAGE_KEY, "automations");
    localStorage.setItem(
      SIDEBAR_DISCLOSURES_STORAGE_KEY,
      JSON.stringify({ "section:auto_heartbeats": true }),
    );

    render(
      <SessionSidebar
        currentSessionID="none"
        onSelectSession={vi.fn()}
        onNewSession={vi.fn()}
        isOpen
        onToggleOpen={vi.fn()}
      />,
    );

    expect(await screen.findByText("Heartbeat alert #1")).toBeInTheDocument();
    expect(screen.queryByText("Heartbeat alert #11")).not.toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: "Clear heartbeats" }));
    await waitFor(() => {
      expect(archiveSession).toHaveBeenCalledTimes(12);
    });
  });

  it("places goal-linked scheduled and webhook sessions under Goals and heartbeat goal-linked sessions under Heartbeats", async () => {
    vi.mocked(listSessions).mockResolvedValue({
      sessions: [
        {
          id: "sch-goal-1",
          title: "Goal-linked scheduled run",
          messageCount: 1,
          createdAt: NOW,
          updatedAt: NOW,
          source: "scheduler",
          goalId: "goal-1",
        },
        {
          id: "wh-goal-1",
          title: "Goal-linked webhook run",
          messageCount: 1,
          createdAt: NOW,
          updatedAt: NOW,
          source: "webhook",
          goalId: "goal-1",
        },
        {
          id: "hb-goal-1",
          title: "Goal-linked heartbeat run",
          messageCount: 1,
          createdAt: NOW,
          updatedAt: NOW,
          source: "heartbeat",
          goalId: "goal-1",
        },
      ],
      count: 3,
    });

    localStorage.setItem(SIDEBAR_TAB_STORAGE_KEY, "automations");
    localStorage.setItem(
      SIDEBAR_DISCLOSURES_STORAGE_KEY,
      JSON.stringify({ "section:auto_heartbeats": true }),
    );

    render(
      <SessionSidebar
        currentSessionID="none"
        onSelectSession={vi.fn()}
        onNewSession={vi.fn()}
        isOpen
        onToggleOpen={vi.fn()}
      />,
    );

    expect(await screen.findByText("Goal-linked heartbeat run")).toBeInTheDocument();

    const goalsSection = screen.getByTestId("auto-section-goals");
    expect(within(goalsSection).getByText("Goal-linked scheduled run")).toBeInTheDocument();
    expect(within(goalsSection).getByText("Goal-linked webhook run")).toBeInTheDocument();
    expect(screen.queryByTestId("auto-section-scheduled")).not.toBeInTheDocument();
    expect(screen.queryByTestId("auto-section-webhooks")).not.toBeInTheDocument();

    const heartbeatsSection = screen.getByTestId("auto-section-heartbeats");
    expect(within(heartbeatsSection).getByText("Goal-linked heartbeat run")).toBeInTheDocument();
  });

  it("keeps a heartbeat visible when its archive request rejects while others succeed", async () => {
    const user = userEvent.setup();
    const heartbeats = [makeHeartbeat(1), makeHeartbeat(2), makeHeartbeat(3)];
    vi.mocked(listSessions).mockResolvedValue({
      sessions: heartbeats,
      count: heartbeats.length,
    });
    vi.mocked(archiveSession).mockImplementation(async (id: string) => {
      if (id === "hb-2") {
        throw new Error("archive failed");
      }
    });

    localStorage.setItem(SIDEBAR_TAB_STORAGE_KEY, "automations");
    localStorage.setItem(
      SIDEBAR_DISCLOSURES_STORAGE_KEY,
      JSON.stringify({ "section:auto_heartbeats": true }),
    );

    render(
      <SessionSidebar
        currentSessionID="none"
        onSelectSession={vi.fn()}
        onNewSession={vi.fn()}
        isOpen
        onToggleOpen={vi.fn()}
      />,
    );

    expect(await screen.findByText("Heartbeat alert #2")).toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: "Clear heartbeats" }));
    await waitFor(() => {
      expect(screen.queryByText("Heartbeat alert #1")).not.toBeInTheDocument();
      expect(screen.queryByText("Heartbeat alert #3")).not.toBeInTheDocument();
    });
    expect(archiveSession).toHaveBeenCalledTimes(3);
    expect(screen.getByText("Heartbeat alert #2")).toBeInTheDocument();
  });

  it("falls back to chat tab and default disclosures when localStorage throws", async () => {
    const user = userEvent.setup();
    vi.mocked(listSessions).mockResolvedValue({
      sessions: [
        { id: "c-1", title: "Normal chat", messageCount: 1, createdAt: NOW, updatedAt: NOW, source: "chat" },
        { id: "sch-1", title: "Morning Briefing", messageCount: 1, createdAt: NOW, updatedAt: NOW, source: "scheduler" },
      ],
      count: 2,
    });

    const getItemSpy = vi.spyOn(Storage.prototype, "getItem").mockImplementation(() => {
      throw new Error("storage unavailable");
    });
    const setItemSpy = vi.spyOn(Storage.prototype, "setItem").mockImplementation(() => {
      throw new Error("storage unavailable");
    });

    try {
      render(
        <SessionSidebar
          currentSessionID="c-1"
          onSelectSession={vi.fn()}
          onNewSession={vi.fn()}
          isOpen
          onToggleOpen={vi.fn()}
        />,
      );

      expect(await screen.findByText("Normal chat")).toBeInTheDocument();
      expect(screen.queryByText("Morning Briefing")).not.toBeInTheDocument();

      const todaySection = screen.getByTestId("session-group-section-today");
      await user.click(within(todaySection).getByRole("button", { name: /Today/i }));
      expect(screen.queryByText("Normal chat")).not.toBeInTheDocument();

      await user.click(screen.getByRole("button", { name: "Automations" }));
      expect(await screen.findByText("Morning Briefing")).toBeInTheDocument();
    } finally {
      getItemSpy.mockRestore();
      setItemSpy.mockRestore();
    }
  });

  it("deduplicates Space-linked chats from date groups while keeping orphaned Space IDs visible", async () => {
    const user = userEvent.setup();
    vi.mocked(listSpaces).mockResolvedValue({ spaces: [FLORIDA_SPACE], count: 1 });
    vi.mocked(listSessions).mockResolvedValue({
      sessions: [
        { id: "fl-1", title: "Flight planning", messageCount: 2, createdAt: NOW, updatedAt: NOW, source: "chat", spaceId: "sp-florida" },
        { id: "unfiled-1", title: "Quick question", messageCount: 1, createdAt: NOW, updatedAt: NOW, source: "chat" },
        { id: "orphan-space-1", title: "Legacy archived space chat", messageCount: 1, createdAt: OLD_DATE, updatedAt: OLD_DATE, source: "chat", spaceId: "sp-deleted" },
      ],
      count: 3,
    });

    render(
      <SessionSidebar
        currentSessionID="unfiled-1"
        onSelectSession={vi.fn()}
        onNewSession={vi.fn()}
        isOpen
        onToggleOpen={vi.fn()}
      />,
    );

    await screen.findByText("Quick question");
    await screen.findByText("Spaces");
    // Florida Trip 2027 is collapsed, so its chat must NOT duplicate in Today
    expect(screen.queryByText("Flight planning")).not.toBeInTheDocument();
    // Orphaned Space chat remains visible in Older
    expect(screen.getByText("Legacy archived space chat")).toBeInTheDocument();

    // Expanding Florida Trip reveals it inside the Space folder only
    await user.click(screen.getByRole("button", { name: /^Florida Trip 2027/i }));
    expect(screen.getAllByText("Flight planning")).toHaveLength(1);
  });

  it("renders Active Now with inline Space dot and persists disclosure state across remounts", async () => {
    const user = userEvent.setup();
    vi.mocked(listSpaces).mockResolvedValue({ spaces: [FLORIDA_SPACE], count: 1 });
    vi.mocked(listSessions).mockResolvedValue({
      sessions: [
        { id: "fl-1", title: "Live flight check", messageCount: 2, createdAt: NOW, updatedAt: NOW, source: "chat", spaceId: "sp-florida" },
        { id: "unfiled-1", title: "Regular chat", messageCount: 1, createdAt: NOW, updatedAt: NOW, source: "chat" },
      ],
      count: 2,
    });

    const { unmount } = render(
      <SessionSidebar
        currentSessionID="unfiled-1"
        onSelectSession={vi.fn()}
        onNewSession={vi.fn()}
        runningSessionIDs={new Set(["fl-1"])}
        isOpen
        onToggleOpen={vi.fn()}
      />,
    );

    const activeSection = await screen.findByTestId("sidebar-active-now");
    expect(within(activeSection).getByText("Live flight check")).toBeInTheDocument();
    expect(activeSection.querySelector(".space-dot.color-amber")).not.toBeNull();

    // Collapse Active Now and Today disclosures
    const activeToggle = within(activeSection).getByRole("button", { name: /Active Now/i });
    await user.click(activeToggle);
    expect(within(activeSection).queryByText("Live flight check")).not.toBeInTheDocument();

    const todaySection = screen.getByTestId("session-group-section-today");
    const todayToggle = within(todaySection).getByRole("button", { name: /Today/i });
    await user.click(todayToggle);
    expect(screen.queryByText("Regular chat")).not.toBeInTheDocument();

    // Remount and confirm both collapsed states persisted
    unmount();
    render(
      <SessionSidebar
        currentSessionID="unfiled-1"
        onSelectSession={vi.fn()}
        onNewSession={vi.fn()}
        runningSessionIDs={new Set(["fl-1"])}
        isOpen
        onToggleOpen={vi.fn()}
      />,
    );

    const remountedActive = await screen.findByTestId("sidebar-active-now");
    expect(within(remountedActive).getByRole("button", { name: /Active Now/i })).toHaveAttribute(
      "aria-expanded",
      "false",
    );
    const remountedToday = screen.getByTestId("session-group-section-today");
    expect(within(remountedToday).getByRole("button", { name: /Today/i })).toHaveAttribute(
      "aria-expanded",
      "false",
    );
  });

  it("migrates legacy rw_session_filter values (scheduler -> automations, all -> chat)", async () => {
    vi.mocked(listSessions).mockResolvedValue({
      sessions: [
        { id: "c-1", title: "Normal chat", messageCount: 1, createdAt: NOW, updatedAt: NOW, source: "chat" },
        { id: "sch-1", title: "Morning job", messageCount: 1, createdAt: NOW, updatedAt: NOW, source: "scheduler" },
      ],
      count: 2,
    });

    localStorage.setItem(SIDEBAR_TAB_STORAGE_KEY, "scheduler");
    const { unmount } = render(
      <SessionSidebar
        currentSessionID="c-1"
        onSelectSession={vi.fn()}
        onNewSession={vi.fn()}
        isOpen
        onToggleOpen={vi.fn()}
      />,
    );
    expect(await screen.findByText("Morning job")).toBeInTheDocument();
    expect(screen.queryByText("Normal chat")).not.toBeInTheDocument();

    unmount();
    localStorage.setItem(SIDEBAR_TAB_STORAGE_KEY, "all");
    render(
      <SessionSidebar
        currentSessionID="c-1"
        onSelectSession={vi.fn()}
        onNewSession={vi.fn()}
        isOpen
        onToggleOpen={vi.fn()}
      />,
    );
    expect(await screen.findByText("Normal chat")).toBeInTheDocument();
    expect(screen.queryByText("Morning job")).not.toBeInTheDocument();
  });
});
