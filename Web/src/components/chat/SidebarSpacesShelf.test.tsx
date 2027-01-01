// Rune Weaver Dashboard — Tests for deduplicated SidebarSpacesShelf with persisted disclosures.

import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../../api";
import SidebarSpacesShelf from "./SidebarSpacesShelf";

vi.mock("../../hooks/useSharedWebSocket", () => ({
  useSharedWebSocket: vi.fn(),
}));

const disneySpace = {
  id: "sp-disney",
  name: "June Disney Trip",
  summary: "",
  brief: "",
  status: "active" as const,
  colorToken: "purple" as const,
  checklistDone: 0,
  checklistTotal: 0,
  sessionCount: 1,
  goalCount: 0,
  jobCount: 0,
  createdAt: "2026-12-01T00:00:00Z",
  updatedAt: "2026-12-28T00:00:00Z",
};

const disneySession = {
  id: "s-disney",
  title: "Lightning Lane prep",
  messageCount: 3,
  createdAt: "2026-12-28T10:00:00Z",
  updatedAt: "2026-12-28T10:00:00Z",
  source: "chat",
  spaceId: "sp-disney",
};

describe("SidebarSpacesShelf", () => {
  beforeEach(() => {
    vi.restoreAllMocks();
    localStorage.clear();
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

  it("renders Spaces disclosure without Recents label, persists expansion, and triggers new chat", async () => {
    vi.spyOn(api, "listSpaces").mockResolvedValue({
      spaces: [disneySpace],
      count: 1,
    });
    const onSelect = vi.fn();
    const onNewInSpace = vi.fn();

    const { unmount } = render(
      <SidebarSpacesShelf
        sessions={[disneySession]}
        currentSessionID="other"
        onSelectSession={onSelect}
        onNewSessionInSpace={onNewInSpace}
      />,
    );

    expect(await screen.findByText("Spaces")).toBeInTheDocument();
    expect(screen.getByText("(1)")).toBeInTheDocument();
    expect(screen.queryByText("Recents")).not.toBeInTheDocument();
    // Collapsed by default
    expect(screen.queryByText("Lightning Lane prep")).not.toBeInTheDocument();

    fireEvent.click(screen.getByRole("button", { name: /^June Disney Trip/i }));
    expect(screen.getByText("Lightning Lane prep")).toBeInTheDocument();

    fireEvent.click(screen.getByText("Lightning Lane prep"));
    expect(onSelect).toHaveBeenCalledWith("s-disney");

    fireEvent.click(screen.getByRole("button", { name: "New chat in June Disney Trip" }));
    expect(onNewInSpace).toHaveBeenCalledWith("sp-disney");

    // Remount preserves expanded Space state from localStorage
    unmount();
    render(
      <SidebarSpacesShelf
        sessions={[disneySession]}
        currentSessionID="other"
        onSelectSession={onSelect}
      />,
    );
    expect(await screen.findByText("Lightning Lane prep")).toBeInTheDocument();
  });

  it("shows a Running badge on a collapsed Space containing an active session", async () => {
    vi.spyOn(api, "listSpaces").mockResolvedValue({
      spaces: [disneySpace],
      count: 1,
    });

    render(
      <SidebarSpacesShelf
        sessions={[disneySession]}
        currentSessionID="other"
        onSelectSession={vi.fn()}
        runningSessionIDs={new Set(["s-disney"])}
      />,
    );

    expect(await screen.findByTestId("space-running-badge")).toHaveTextContent("Running");
    expect(screen.queryByText("Lightning Lane prep")).not.toBeInTheDocument();
  });
});
