// Rune Weaver Dashboard — SkillsManager (Playbooks) component tests.

import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import SkillsManager from "./SkillsManager";

const mockState = vi.hoisted(() => ({
  skills: [
    {
      slug: "disney-prep",
      name: "Disney Prep",
      description: "Lightning lane booking workflow.",
      enabled: true,
      source: "owner" as const,
      updatedAt: "2026-12-31T12:00:00Z",
    },
  ],
  createSkill: vi.fn(),
  updateSkill: vi.fn(),
  deleteSkill: vi.fn(),
  getSkill: vi.fn(),
}));

vi.mock("../api", async () => {
  const actual = await vi.importActual<typeof import("../api")>("../api");
  return {
    ...actual,
    listSkills: vi.fn(async () => ({ skills: mockState.skills })),
    getSkill: mockState.getSkill,
    createSkill: mockState.createSkill,
    updateSkill: mockState.updateSkill,
    deleteSkill: mockState.deleteSkill,
  };
});

vi.mock("../hooks/useSharedWebSocket", () => ({
  useSharedWebSocket: () => {},
}));

describe("SkillsManager", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it("renders saved playbooks and supports toggling enabled state", async () => {
    mockState.updateSkill.mockResolvedValue({});
    render(<SkillsManager />);

    expect(await screen.findByText("Disney Prep")).toBeInTheDocument();
    expect(screen.getByText("disney-prep")).toBeInTheDocument();
    expect(screen.getByText("Owner")).toBeInTheDocument();

    fireEvent.click(screen.getByRole("checkbox", { name: "Enable Disney Prep" }));
    await waitFor(() => {
      expect(mockState.updateSkill).toHaveBeenCalledWith("disney-prep", { enabled: false });
    });
  });

  it("opens the create modal and submits a new playbook", async () => {
    mockState.createSkill.mockResolvedValue({
      slug: "weekly-triage",
      name: "Weekly Triage",
      description: "Review inbox weekly.",
      body: "1. Read unread mail.",
      enabled: true,
      source: "owner",
      updatedAt: "2026-12-31T12:00:00Z",
    });
    render(<SkillsManager />);

    await screen.findByText("Disney Prep");
    fireEvent.click(screen.getByRole("button", { name: /New Playbook/i }));

    fireEvent.change(screen.getByLabelText("Name"), { target: { value: "Weekly Triage" } });
    fireEvent.change(screen.getByLabelText(/When to use/i), {
      target: { value: "Review inbox weekly." },
    });
    fireEvent.change(screen.getByLabelText(/Instructions/i), {
      target: { value: "1. Read unread mail." },
    });
    fireEvent.click(screen.getByRole("button", { name: "Create Playbook" }));

    await waitFor(() => {
      expect(mockState.createSkill).toHaveBeenCalledWith({
        slug: "weekly-triage",
        name: "Weekly Triage",
        description: "Review inbox weekly.",
        body: "1. Read unread mail.",
        enabled: true,
      });
    });
  });
});
