// Rune Weaver Dashboard — Tests for the chat header Space chip (assign, detach, inline create).

import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import * as api from "../../api";
import type { SpaceSummary } from "../../api";
import ChatSpaceChip from "./ChatSpaceChip";
import type { ChatSpaceControl } from "./ChatSpaceChip";

function makeSpace(overrides: Partial<SpaceSummary> = {}): SpaceSummary {
  return {
    id: "space-1",
    name: "June Disney Trip",
    summary: "",
    brief: "",
    status: "active",
    colorToken: "teal",
    checklistDone: 0,
    checklistTotal: 0,
    sessionCount: 0,
    goalCount: 0,
    jobCount: 0,
    createdAt: "2026-12-01T00:00:00Z",
    updatedAt: "2026-12-28T00:00:00Z",
    ...overrides,
  };
}

function makeControl(overrides: Partial<ChatSpaceControl> = {}): ChatSpaceControl {
  return {
    spaces: [],
    activeSpaceId: null,
    onSelectSpace: vi.fn(async () => {}),
    onSpaceCreated: vi.fn(),
    onRefreshSpaces: vi.fn(),
    ...overrides,
  };
}

describe("ChatSpaceChip", () => {
  beforeEach(() => {
    vi.restoreAllMocks();
  });

  it("renders linked space", () => {
    render(<ChatSpaceChip control={makeControl({ spaces: [makeSpace()], activeSpaceId: "space-1" })} />);

    const chip = screen.getByTestId("chat-space-chip");
    expect(chip).toHaveTextContent("June Disney Trip");
    expect(chip).toHaveClass("is-linked");
    expect(screen.queryByRole("menu")).not.toBeInTheDocument();
  });

  it("renders no-space state and opens the menu", async () => {
    const user = userEvent.setup();
    render(<ChatSpaceChip control={makeControl({ spaces: [makeSpace()] })} />);

    const chip = screen.getByTestId("chat-space-chip");
    expect(chip).toHaveTextContent("No Space");
    expect(chip).not.toHaveClass("is-linked");

    await user.click(chip);
    const menu = screen.getByRole("menu", { name: "Assign chat to Space" });
    expect(menu).toBeInTheDocument();
    expect(screen.getByRole("menuitem", { name: /No Space \(General\)/ })).toBeInTheDocument();
    expect(screen.getByRole("menuitem", { name: /June Disney Trip/ })).toBeInTheDocument();
    expect(chip).toHaveAttribute("aria-expanded", "true");
  });

  it("assign switches space", async () => {
    const user = userEvent.setup();
    const onSelectSpace = vi.fn(async () => {});
    render(
      <ChatSpaceChip
        control={makeControl({ spaces: [makeSpace()], activeSpaceId: null, onSelectSpace })}
      />,
    );

    await user.click(screen.getByTestId("chat-space-chip"));
    await user.click(screen.getByRole("menuitem", { name: /June Disney Trip/ }));

    await waitFor(() => {
      expect(onSelectSpace).toHaveBeenCalledWith("space-1");
    });
    expect(screen.queryByRole("menu")).not.toBeInTheDocument();
  });

  it("detach clears space", async () => {
    const user = userEvent.setup();
    const onSelectSpace = vi.fn(async () => {});
    render(
      <ChatSpaceChip
        control={makeControl({ spaces: [makeSpace()], activeSpaceId: "space-1", onSelectSpace })}
      />,
    );

    await user.click(screen.getByTestId("chat-space-chip"));
    await user.click(screen.getByRole("menuitem", { name: /No Space \(General\)/ }));

    await waitFor(() => {
      expect(onSelectSpace).toHaveBeenCalledWith(null);
    });
    expect(screen.queryByRole("menu")).not.toBeInTheDocument();
  });

  it("create inline links new space", async () => {
    const user = userEvent.setup();
    const created = makeSpace({ id: "space-2", name: "Park Days" });
    const createSpaceSpy = vi.spyOn(api, "createSpace").mockResolvedValue({
      space: created,
      items: [],
      sessions: [],
      goals: [],
      jobs: [],
    });
    const onSelectSpace = vi.fn(async () => {});
    const onSpaceCreated = vi.fn();
    render(
      <ChatSpaceChip
        control={makeControl({ onSelectSpace, onSpaceCreated })}
      />,
    );

    await user.click(screen.getByTestId("chat-space-chip"));
    await user.click(screen.getByRole("button", { name: /New Space…/ }));

    await user.type(screen.getByLabelText("New Space name"), "Park Days");
    const form = screen.getByLabelText("New Space name").closest("form");
    expect(form).not.toBeNull();
    fireEvent.submit(form as HTMLFormElement);

    await waitFor(() => {
      expect(createSpaceSpy).toHaveBeenCalledWith({ name: "Park Days" });
    });
    expect(onSpaceCreated).toHaveBeenCalledWith(created);
    await waitFor(() => {
      expect(onSelectSpace).toHaveBeenCalledWith("space-2");
    });
    expect(screen.queryByRole("menu")).not.toBeInTheDocument();
  });
});
