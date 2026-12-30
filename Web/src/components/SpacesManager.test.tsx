// Rune Weaver Dashboard — Tests for SpacesManager and SpaceDetailView.

import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../api";
import SpacesManager from "./SpacesManager";

vi.mock("../hooks/useSharedWebSocket", () => ({
  useSharedWebSocket: vi.fn(),
}));

describe("SpacesManager", () => {
  beforeEach(() => {
    vi.restoreAllMocks();
  });

  it("renders active Spaces and opens Space detail with checklist toggle", async () => {
    const space = {
      id: "space-1",
      name: "June Disney Trip",
      summary: "Lightning Lanes prep",
      brief: "Parents arrive June 14",
      status: "active" as const,
      colorToken: "teal" as const,
      checklistDone: 0,
      checklistTotal: 1,
      sessionCount: 2,
      goalCount: 1,
      jobCount: 1,
      createdAt: "2026-12-01T00:00:00Z",
      updatedAt: "2026-12-28T00:00:00Z",
    };
    const item = {
      id: "item-1",
      spaceId: "space-1",
      kind: "checklist" as const,
      title: "Book park reservations",
      body: "",
      isDone: false,
      sortOrder: 0,
      createdAt: "2026-12-01T00:00:00Z",
      updatedAt: "2026-12-01T00:00:00Z",
    };

    vi.spyOn(api, "listSpaces").mockResolvedValue({ spaces: [space], count: 1 });
    vi.spyOn(api, "getSpace").mockResolvedValue({
      space,
      items: [item],
      sessions: [],
      goals: [],
      jobs: [],
    });
    const updateItemSpy = vi
      .spyOn(api, "updateSpaceItem")
      .mockResolvedValue({ ...item, isDone: true });
    const startChatSpy = vi.fn();

    render(<SpacesManager onStartChatInSpace={startChatSpy} />);

    expect(await screen.findByText("June Disney Trip")).toBeInTheDocument();
    expect(screen.getByText("0/1 checklist")).toBeInTheDocument();

    fireEvent.click(screen.getByRole("button", { name: /New Chat/i }));
    expect(startChatSpy).toHaveBeenCalledWith("space-1");

    fireEvent.click(screen.getByRole("button", { name: "Open Space" }));
    const checkbox = await screen.findByRole("checkbox", { name: "Toggle Book park reservations" });
    fireEvent.click(checkbox);

    await waitFor(() => {
      expect(updateItemSpy).toHaveBeenCalledWith("space-1", "item-1", { isDone: true });
    });
  });

  it("create space flow calls api and lists new space", async () => {
    const space = {
      id: "space-1",
      name: "June Disney Trip",
      summary: "Lightning Lanes prep",
      brief: "",
      status: "active" as const,
      colorToken: "teal" as const,
      checklistDone: 0,
      checklistTotal: 0,
      sessionCount: 0,
      goalCount: 0,
      jobCount: 0,
      createdAt: "2026-12-01T00:00:00Z",
      updatedAt: "2026-12-28T00:00:00Z",
    };

    vi.spyOn(api, "listSpaces").mockResolvedValue({ spaces: [], count: 0 });
    const createSpaceSpy = vi.spyOn(api, "createSpace").mockResolvedValue({
      space,
      items: [],
      sessions: [],
      goals: [],
      jobs: [],
    });
    vi.spyOn(api, "getSpace").mockResolvedValue({
      space,
      items: [],
      sessions: [],
      goals: [],
      jobs: [],
    });

    render(<SpacesManager />);

    // Empty state proves the create form is the only path to the new Space.
    expect(await screen.findByText("No Spaces Yet")).toBeInTheDocument();

    fireEvent.click(screen.getByRole("button", { name: "Create Space" }));
    const dialog = screen.getByRole("dialog", { name: "Create project Space" });
    fireEvent.change(within(dialog).getByPlaceholderText("e.g. June Disney Trip"), {
      target: { value: "June Disney Trip" },
    });
    const form = dialog.querySelector("form");
    expect(form).not.toBeNull();
    fireEvent.submit(form as HTMLFormElement);

    await waitFor(() => {
      expect(createSpaceSpy).toHaveBeenCalledWith(
        expect.objectContaining({ name: "June Disney Trip" }),
      );
    });
    // Creation navigates to the new Space's detail view, so the new Space appears.
    expect(await screen.findByRole("heading", { name: "June Disney Trip" })).toBeInTheDocument();
  });
});
