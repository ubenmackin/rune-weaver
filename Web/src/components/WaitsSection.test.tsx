// Rune Weaver Dashboard — WaitsSection and Coming Up wait integration tests.

import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import WaitsSection from "./WaitsSection";
import { buildComingUpItems } from "./dashboard/comingUpHelpers";

const mockWaits = vi.hoisted(() => ({
  items: [
    {
      id: "wait-1",
      title: "Contractor Quote",
      channel: "email" as const,
      expectedSender: "bob@build.test",
      subjectOrKeyword: "quote",
      resumePrompt: "Summarize the quote.",
      status: "waiting" as const,
      expiresAt: "2027-01-02T12:00:00Z",
      originSessionId: "sess-1",
      createdAt: "2026-12-31T12:00:00Z",
      updatedAt: "2026-12-31T12:00:00Z",
    },
    {
      id: "wait-2",
      title: "Hotel RSVP",
      channel: "messages" as const,
      expectedSender: "Hotel",
      resumePrompt: "Save confirmation.",
      status: "replied" as const,
      matchedSummary: "Confirmed #992",
      expiresAt: "2026-12-31T18:00:00Z",
      createdAt: "2026-12-30T12:00:00Z",
      updatedAt: "2026-12-31T11:00:00Z",
      resolvedAt: "2026-12-31T11:00:00Z",
    },
  ],
  cancelWait: vi.fn(),
  deleteWait: vi.fn(),
}));

vi.mock("../api", async () => {
  const actual = await vi.importActual<typeof import("../api")>("../api");
  return {
    ...actual,
    listWaits: vi.fn(async () => ({ waits: mockWaits.items })),
    cancelWait: mockWaits.cancelWait,
    deleteWait: mockWaits.deleteWait,
  };
});

vi.mock("../hooks/useSharedWebSocket", () => ({
  useSharedWebSocket: () => {},
}));

describe("WaitsSection", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it("lists active waits, cancels one, and toggles resolved history", async () => {
    mockWaits.cancelWait.mockResolvedValue({ ...mockWaits.items[0], status: "cancelled" });
    const onCountChange = vi.fn();
    render(<WaitsSection onCountChange={onCountChange} />);

    expect(await screen.findByText("Contractor Quote")).toBeInTheDocument();
    expect(onCountChange).toHaveBeenCalledWith(1);

    fireEvent.click(screen.getByRole("button", { name: "Cancel wait Contractor Quote" }));
    await waitFor(() => {
      expect(mockWaits.cancelWait).toHaveBeenCalledWith("wait-1");
    });

    fireEvent.click(screen.getByRole("button", { name: /Show resolved waits/i }));
    expect(screen.getByText("Hotel RSVP")).toBeInTheDocument();
    expect(screen.getByText("Confirmed #992")).toBeInTheDocument();
  });

  it("merges active wait deadlines into Coming Up items", () => {
    const now = new Date("2026-12-31T12:00:00Z");
    const items = buildComingUpItems([], [], now, mockWaits.items);
    expect(items).toHaveLength(1);
    expect(items[0].kind).toBe("wait");
    expect(items[0].badgeLabel).toBe("Waiting");
    expect(items[0].title).toBe("Contractor Quote");
  });
});
