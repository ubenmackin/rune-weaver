// Rune Weaver Dashboard — Tests for BriefingsFeed active cards and persistent quiet strip.

import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import BriefingsFeed from "./BriefingsFeed";
import {
  dismissAllBriefings,
  dismissBriefing,
  listBriefings,
  listSpaces,
  type BriefingItem,
} from "../../api";

vi.mock("../../api", async () => {
  const actual = await vi.importActual<typeof import("../../api")>("../../api");
  return {
    ...actual,
    listBriefings: vi.fn(),
    dismissBriefing: vi.fn(),
    dismissAllBriefings: vi.fn(),
    listSpaces: vi.fn(),
  };
});

vi.mock("../../hooks/useSharedWebSocket", () => ({
  useSharedWebSocket: vi.fn(),
}));

const SAMPLE_BRIEFING: BriefingItem = {
  id: "b-1",
  kind: "alert",
  severity: "notable",
  title: 'INNOCN 49" dropped to $499',
  summary: "Below your $525 target.",
  markdownBody: "**Details:** In stock at Amazon.",
  metrics: [{ label: "Now", value: "$499.00", tone: "positive" }],
  highlights: [
    {
      badge: "Calendar",
      tone: "warning",
      title: "Dr. Patel reschedule",
      subtitle: "Waiting for approval",
      approvalId: "a-1",
    },
  ],
  actionUrl: "https://example.com/monitor",
  actionLabel: "Open Listing",
  sourceKind: "monitor",
  sourceName: "Price watch",
  spaceId: "sp-1",
  sessionId: "sess-1",
  createdAt: new Date().toISOString(),
};

describe("BriefingsFeed", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(listSpaces).mockResolvedValue({
      spaces: [
        {
          id: "sp-1",
          name: "Shopping",
          summary: "",
          brief: "",
          status: "active",
          colorToken: "sky",
          checklistDone: 0,
          checklistTotal: 0,
          sessionCount: 1,
          goalCount: 0,
          jobCount: 1,
          monitorCount: 1,
          createdAt: new Date().toISOString(),
          updatedAt: new Date().toISOString(),
        },
      ],
      count: 1,
    });
  });

  it("renders persistent one-line quiet strip when there are zero unread briefings", async () => {
    vi.mocked(listBriefings).mockResolvedValue({
      briefings: [],
      unreadCount: 0,
      totalCount: 0,
    });

    render(<BriefingsFeed />);

    expect(await screen.findByText("No New Briefings")).toBeInTheDocument();
    expect(screen.getByText("All caught up")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /History/i })).toBeInTheDocument();
  });

  it("renders active briefing card and collapses to quiet strip when dismissed", async () => {
    const user = userEvent.setup();
    vi.mocked(listBriefings).mockResolvedValue({
      briefings: [SAMPLE_BRIEFING],
      unreadCount: 1,
      totalCount: 1,
    });
    vi.mocked(dismissBriefing).mockResolvedValue({ dismissed: true, id: "b-1" });
    const onUnreadChange = vi.fn();
    const onJumpToAction = vi.fn();

    render(
      <BriefingsFeed
        onUnreadCountChange={onUnreadChange}
        onJumpToAction={onJumpToAction}
      />,
    );

    expect(await screen.findByText('INNOCN 49" dropped to $499')).toBeInTheDocument();
    expect(screen.getByText("$499.00")).toBeInTheDocument();
    expect(screen.getByText("Shopping")).toBeInTheDocument();
    expect(onUnreadChange).toHaveBeenCalledWith(1);

    await user.click(screen.getByRole("button", { name: /Jump to Approval/i }));
    expect(onJumpToAction).toHaveBeenCalledTimes(1);

    await user.click(screen.getByRole("button", { name: "Dismiss" }));
    await waitFor(() => {
      expect(dismissBriefing).toHaveBeenCalledWith("b-1");
    });
    expect(await screen.findByText("No New Briefings")).toBeInTheDocument();
    expect(onUnreadChange).toHaveBeenCalledWith(0);
  });

  it("dismisses all briefings when clicking Mark all read", async () => {
    const user = userEvent.setup();
    vi.mocked(listBriefings).mockResolvedValue({
      briefings: [SAMPLE_BRIEFING],
      unreadCount: 1,
      totalCount: 1,
    });
    vi.mocked(dismissAllBriefings).mockResolvedValue({ dismissedCount: 1 });

    render(<BriefingsFeed />);
    await screen.findByText('INNOCN 49" dropped to $499');

    await user.click(screen.getByRole("button", { name: "Mark all read" }));
    await waitFor(() => {
      expect(dismissAllBriefings).toHaveBeenCalledTimes(1);
    });
    expect(await screen.findByText("No New Briefings")).toBeInTheDocument();
  });
});
