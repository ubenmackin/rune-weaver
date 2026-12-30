// Rune Weaver Dashboard — Tests for Option 4 SidebarSpacesShelf.

import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../../api";
import SidebarSpacesShelf from "./SidebarSpacesShelf";

vi.mock("../../hooks/useSharedWebSocket", () => ({
  useSharedWebSocket: vi.fn(),
}));

describe("SidebarSpacesShelf", () => {
  beforeEach(() => {
    vi.restoreAllMocks();
  });

  it("auto-hides completely when 0 active Spaces exist", async () => {
    vi.spyOn(api, "listSpaces").mockResolvedValue({ spaces: [], count: 0 });
    const { container } = render(
      <SidebarSpacesShelf
        sessions={[]}
        currentSessionID="s1"
        onSelectSession={vi.fn()}
      />,
    );
    await waitFor(() => {
      expect(api.listSpaces).toHaveBeenCalled();
    });
    expect(container.querySelector("[data-testid='sidebar-spaces-shelf']")).toBeNull();
    expect(screen.queryByText("Recents")).not.toBeInTheDocument();
  });

  it("renders collapsed Spaces shelf, expands disclosure, and triggers new chat in Space", async () => {
    vi.spyOn(api, "listSpaces").mockResolvedValue({
      spaces: [
        {
          id: "sp-disney",
          name: "June Disney Trip",
          summary: "",
          brief: "",
          status: "active",
          colorToken: "purple",
          checklistDone: 0,
          checklistTotal: 0,
          sessionCount: 1,
          goalCount: 0,
          jobCount: 0,
          createdAt: "2026-12-01T00:00:00Z",
          updatedAt: "2026-12-28T00:00:00Z",
        },
      ],
      count: 1,
    });
    const onSelect = vi.fn();
    const onNewInSpace = vi.fn();

    render(
      <SidebarSpacesShelf
        sessions={[
          {
            id: "s-disney",
            title: "Lightning Lane prep",
            messageCount: 3,
            createdAt: "2026-12-28T10:00:00Z",
            updatedAt: "2026-12-28T10:00:00Z",
            source: "chat",
            spaceId: "sp-disney",
          },
        ]}
        currentSessionID="other"
        onSelectSession={onSelect}
        onNewSessionInSpace={onNewInSpace}
      />,
    );

    expect(await screen.findByText("Spaces (1)")).toBeInTheDocument();
    expect(screen.getByText("Recents")).toBeInTheDocument();
    // Collapsed by default
    expect(screen.queryByText("Lightning Lane prep")).not.toBeInTheDocument();

    fireEvent.click(screen.getByRole("button", { name: /^June Disney Trip/i }));
    expect(screen.getByText("Lightning Lane prep")).toBeInTheDocument();

    fireEvent.click(screen.getByText("Lightning Lane prep"));
    expect(onSelect).toHaveBeenCalledWith("s-disney");

    const newButtons = screen.getAllByRole("button", { name: "New chat in June Disney Trip" });
    fireEvent.click(newButtons[0]);
    expect(onNewInSpace).toHaveBeenCalledWith("sp-disney");
  });
});
