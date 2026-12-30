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

  it("renders active Spaces, opens detail with Notes & Links, dirty Save in header, and no duplicate New Chat", async () => {
    const space = {
      id: "space-1",
      name: "June Disney Trip",
      summary: "Lightning Lanes prep",
      brief: "Parents arrive June 14",
      status: "active" as const,
      colorToken: "teal" as const,
      checklistDone: 0,
      checklistTotal: 0,
      sessionCount: 2,
      goalCount: 1,
      jobCount: 1,
      createdAt: "2026-12-01T00:00:00Z",
      updatedAt: "2026-12-28T00:00:00Z",
    };
    const existingLink = {
      id: "item-1",
      spaceId: "space-1",
      kind: "link" as const,
      title: "Disney Dining",
      body: "https://disneyworld.disney.go.com",
      isDone: false,
      sortOrder: 0,
      createdAt: "2026-12-01T00:00:00Z",
      updatedAt: "2026-12-01T00:00:00Z",
    };
    const createdNote = {
      id: "item-2",
      spaceId: "space-1",
      kind: "note" as const,
      title: "Hotel code",
      body: "ABC-123",
      isDone: false,
      sortOrder: 1,
      createdAt: "2026-12-02T00:00:00Z",
      updatedAt: "2026-12-02T00:00:00Z",
    };

    vi.spyOn(api, "listSpaces").mockResolvedValue({ spaces: [space], count: 1 });
    vi.spyOn(api, "getSpace").mockResolvedValue({
      space,
      items: [existingLink],
      sessions: [],
      goals: [],
      jobs: [],
    });
    const createItemSpy = vi.spyOn(api, "createSpaceItem").mockResolvedValue(createdNote);
    const updateSpaceSpy = vi.spyOn(api, "updateSpace").mockResolvedValue({
      space: { ...space, summary: "Updated summary" },
      items: [existingLink],
      sessions: [],
      goals: [],
      jobs: [],
    });
    const startChatSpy = vi.fn();

    render(<SpacesManager onStartChatInSpace={startChatSpy} />);

    expect(await screen.findByText("June Disney Trip")).toBeInTheDocument();
    expect(screen.getByText("Lightning Lanes prep")).toBeInTheDocument();
    expect(screen.queryByRole("progressbar")).not.toBeInTheDocument();

    fireEvent.click(screen.getByRole("button", { name: /New Chat/i }));
    expect(startChatSpy).toHaveBeenCalledWith("space-1");

    fireEvent.click(screen.getByRole("button", { name: "Open Space" }));
    expect(await screen.findByText("Notes & Links (1)")).toBeInTheDocument();
    // External URL renders as a link anchor.
    expect(screen.getByRole("link", { name: "https://disneyworld.disney.go.com" })).toHaveAttribute(
      "href",
      "https://disneyworld.disney.go.com",
    );
    // Only one New Chat button on the detail page (the header CTA).
    expect(screen.getAllByRole("button", { name: /New Chat/i })).toHaveLength(1);

    // Save lives in the outer header and stays disabled until dirty.
    const saveBtn = screen.getByRole("button", { name: "Save" });
    expect(saveBtn).toBeDisabled();
    fireEvent.change(screen.getByPlaceholderText("One-line overview"), {
      target: { value: "Updated summary" },
    });
    expect(saveBtn).not.toBeDisabled();
    fireEvent.click(saveBtn);
    await waitFor(() => {
      expect(updateSpaceSpy).toHaveBeenCalledWith(
        "space-1",
        expect.objectContaining({ summary: "Updated summary" }),
      );
    });

    // Segmented Note | Link toggle works without a dropdown.
    expect(screen.getByRole("tab", { name: "Note" })).toHaveAttribute("aria-selected", "true");
    fireEvent.click(screen.getByRole("tab", { name: "Link" }));
    expect(screen.getByPlaceholderText("Link label…")).toBeInTheDocument();
    fireEvent.click(screen.getByRole("tab", { name: "Note" }));

    fireEvent.change(screen.getByPlaceholderText("Note title…"), {
      target: { value: "Hotel code" },
    });
    fireEvent.change(screen.getByPlaceholderText("Details (optional)…"), {
      target: { value: "ABC-123" },
    });
    fireEvent.click(screen.getByRole("button", { name: "Add" }));

    await waitFor(() => {
      expect(createItemSpy).toHaveBeenCalledWith("space-1", {
        kind: "note",
        title: "Hotel code",
        body: "ABC-123",
      });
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
