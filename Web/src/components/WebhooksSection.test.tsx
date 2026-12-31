// Rune Weaver Dashboard Tests — Inbound Webhooks tab, one-time secret modal, and Dashboard badges.

import { beforeEach, describe, expect, it, vi } from "vitest";
import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import WebhooksSection from "./WebhooksSection";
import DashboardControlStrip from "./dashboard/DashboardControlStrip";
import { getReportRunKind } from "./dashboard/RecentReports";
import type { RunLogEntry, Webhook } from "../api";

const sampleWebhook = vi.hoisted((): Webhook => ({
  id: "w1",
  name: "Morning Shortcut",
  slug: "morning-shortcut",
  promptTemplate: "Summarize my day",
  secretPrefix: "rw_hook_abc123…",
  enabled: true,
  rateLimitPerMinute: 10,
  triggerCount: 2,
  createdAt: "2026-12-30T00:00:00Z",
  updatedAt: "2026-12-30T00:00:00Z",
}));

vi.mock("../api", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../api")>();
  return {
    ...actual,
    listSpaces: vi.fn().mockResolvedValue({ count: 0, spaces: [] }),
    listJobs: vi.fn().mockResolvedValue({ count: 0, jobs: [] }),
    listScheduledSends: vi.fn().mockResolvedValue({ count: 0, sends: [] }),
    listWebhooks: vi.fn().mockResolvedValue({ count: 1, webhooks: [sampleWebhook] }),
    createWebhook: vi.fn().mockResolvedValue({
      webhook: { ...sampleWebhook, id: "w2", slug: "quick-note", name: "Quick Note" },
      secret: "rw_hook_once_only_secret_value",
    }),
    rotateWebhookSecret: vi.fn().mockResolvedValue({
      webhook: sampleWebhook,
      secret: "rw_hook_rotated_secret_value",
    }),
    updateWebhook: vi.fn().mockResolvedValue(sampleWebhook),
    deleteWebhook: vi.fn().mockResolvedValue(undefined),
  };
});

vi.mock("./dashboard/sharedRuns", () => ({
  getSharedRecentRuns: vi.fn().mockResolvedValue([]),
}));

vi.mock("../hooks/useSharedWebSocket", () => ({
  useSharedWebSocket: vi.fn(),
}));

describe("Inbound Webhooks UI", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it("lists webhooks and shows one-time secret reveal with curl & Shortcuts guide after rotate", async () => {
    const user = userEvent.setup();
    render(<WebhooksSection />);

    await waitFor(() => {
      expect(screen.getByTestId("webhook-card-morning-shortcut")).toBeTruthy();
    });

    await user.click(screen.getByRole("button", { name: /Rotate secret for Morning Shortcut/i }));
    await waitFor(() => {
      expect(screen.getByTestId("webhook-raw-secret").textContent).toBe(
        "rw_hook_rotated_secret_value",
      );
    });
    expect(screen.getByText(/Apple Shortcuts Setup/i)).toBeTruthy();
    expect(screen.getByText(/shown/i)).toBeTruthy();
  });

  it("creates a webhook and reveals its secret once", async () => {
    const user = userEvent.setup();
    render(<WebhooksSection />);
    await waitFor(() => expect(screen.getByTestId("new-webhook-btn")).toBeTruthy());

    await user.click(screen.getByTestId("new-webhook-btn"));
    await user.type(screen.getByLabelText("Webhook name"), "Quick Note");
    await user.type(screen.getByLabelText("Webhook prompt instructions"), "Save note");
    await user.click(screen.getByRole("button", { name: "Create Webhook" }));

    await waitFor(() => {
      expect(screen.getByTestId("webhook-raw-secret").textContent).toBe(
        "rw_hook_once_only_secret_value",
      );
    });
  });

  it("shows armed webhooks in DashboardControlStrip and labels webhook runs", async () => {
    render(<DashboardControlStrip health={{ status: "green", engine: "Rune Weaver", version: "0.1.0" }} />);
    await waitFor(() => {
      expect(screen.getByText(/1 webhook/)).toBeTruthy();
    });

    const entry: RunLogEntry = {
      id: "r1",
      kind: "webhook",
      status: "ok",
      message: "Morning Shortcut",
      timestamp: new Date().toISOString(),
      toolActions: [],
    };
    expect(getReportRunKind(entry).label).toBe("Webhook");
  });
});
