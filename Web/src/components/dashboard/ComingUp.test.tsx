// Rune Weaver Dashboard — Tests for chronological Coming Up radar.

import { render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../../api";
import { buildComingUpItems } from "./comingUpHelpers";
import UpcomingSchedules from "./UpcomingSchedules";

vi.mock("../../api", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../../api")>();
  return {
    ...actual,
    listJobs: vi.fn(),
    listScheduledSends: vi.fn(),
    runJobNow: vi.fn(),
  };
});

describe("buildComingUpItems", () => {
  it("merges one-offs, queued sends, cron, and watchers in chronological order", () => {
    const now = new Date("2026-12-28T15:00:00Z");
    const items = buildComingUpItems(
      [
        {
          id: "j-oneoff",
          name: "Book Lightning Lanes",
          schedule: "",
          prompt: "Book",
          enabled: true,
          runAt: "2027-06-02T13:45:00Z",
          createdBy: "agent",
          createdAt: now.toISOString(),
          updatedAt: now.toISOString(),
        },
        {
          id: "j-fired",
          name: "Already Fired",
          schedule: "",
          prompt: "Done",
          enabled: true,
          runAt: "2026-12-01T10:00:00Z",
          firedAt: "2026-12-01T10:00:05Z",
          createdAt: now.toISOString(),
          updatedAt: now.toISOString(),
        },
        {
          id: "j-cron",
          name: "Morning Digest",
          schedule: "0 16 * * *",
          prompt: "Digest",
          enabled: true,
          createdAt: now.toISOString(),
          updatedAt: now.toISOString(),
        },
        {
          id: "j-watch",
          name: "Email Watch",
          schedule: "",
          prompt: "Watch",
          enabled: true,
          watcherSource: "email",
          createdAt: now.toISOString(),
          updatedAt: now.toISOString(),
        },
      ],
      [
        {
          id: "s-1",
          channel: "messages",
          status: "queued",
          recipient: "+15551234567",
          bodyText: "Confirm flights",
          fireAt: "2027-05-30T16:00:00Z",
          createdAt: now.toISOString(),
          updatedAt: now.toISOString(),
        },
      ],
      now,
    );

    expect(items.map((item) => item.title)).toEqual([
      "Morning Digest",
      "Text to +15551234567",
      "Book Lightning Lanes",
      "Email Watch",
    ]);
    expect(items[2].badgeLabel).toBe("One-Off · Agent");
  });
});

describe("UpcomingSchedules (Coming Up)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it("renders one-off check-in and scheduled send badges", async () => {
    vi.mocked(api.listJobs).mockResolvedValue({
      jobs: [
        {
          id: "j-1",
          name: "Book Lightning Lanes",
          schedule: "",
          prompt: "Book",
          enabled: true,
          runAt: "2027-06-02T13:45:00Z",
          createdBy: "agent",
          createdAt: "2026-12-28T00:00:00Z",
          updatedAt: "2026-12-28T00:00:00Z",
        },
      ],
      count: 1,
    });
    vi.mocked(api.listScheduledSends).mockResolvedValue({
      sends: [
        {
          id: "s-1",
          channel: "email",
          status: "queued",
          recipient: "mom@example.com",
          subject: "Disney Flight Times",
          fireAt: "2027-05-30T16:00:00Z",
          createdAt: "2026-12-28T00:00:00Z",
          updatedAt: "2026-12-28T00:00:00Z",
        },
      ],
      count: 1,
    });

    render(<UpcomingSchedules />);

    await waitFor(() => {
      expect(screen.getByText("Coming Up")).toBeInTheDocument();
      expect(screen.getByText("Disney Flight Times")).toBeInTheDocument();
      expect(screen.getByText("Scheduled Send")).toBeInTheDocument();
      expect(screen.getByText("Book Lightning Lanes")).toBeInTheDocument();
      expect(screen.getByText("One-Off · Agent")).toBeInTheDocument();
    });
  });
});
