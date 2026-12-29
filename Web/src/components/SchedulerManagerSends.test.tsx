// Rune Weaver Dashboard — SchedulerManager tests for the scheduled sends tab and its refetch lifecycle.

import { act, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import SchedulerManager from "./SchedulerManager";
import { jsonResponse } from "../test-utils/http";
import {
  createMockWebSocket,
  createMockWebSocketCapture,
  dispatchFrameOrThrow,
  resetSharedSocket,
} from "../test-utils/mockWebSocket";
import { EMPTY_SENDS_RESPONSE, job } from "../test-utils/schedulerFixtures";

describe("SchedulerManager scheduled sends", () => {
  beforeEach(() => {
    vi.unstubAllGlobals();
    resetSharedSocket();
  });

  function send(overrides: Record<string, unknown> = {}) {
    return {
      id: "66666666-6666-6666-6666-666666666666",
      channel: "email",
      status: "queued",
      account: null,
      recipient: "sam@example.com",
      subject: "Hello",
      bodyText: "hi",
      bodyHtml: null,
      fireAt: new Date(Date.now() + 3_600_000).toISOString(),
      createdAt: new Date(0).toISOString(),
      updatedAt: new Date(0).toISOString(),
      settledAt: null,
      failureReason: null,
      ...overrides,
    };
  }

  function stubSchedulerFetch(
    sendsPayload: unknown[] | (() => unknown[]),
    calls: string[] = [],
  ) {
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string, init?: RequestInit) => {
        if (input === "/settings" && !init?.method) {
          return jsonResponse({});
        }
        if (input.startsWith("/runs") && !init?.method) {
          return jsonResponse({ runs: [], count: 0 });
        }
        if (input === "/scheduler/jobs" && !init?.method) {
          return jsonResponse({ jobs: [], count: 0 });
        }
        if (input === "/scheduler/sends" && !init?.method) {
          const sends =
            typeof sendsPayload === "function" ? sendsPayload() : sendsPayload;
          return jsonResponse({ sends, count: sends.length });
        }
        if (
          input.startsWith("/scheduler/sends/") &&
          init?.method === "DELETE"
        ) {
          calls.push(`DELETE ${input}`);
          return jsonResponse(send({ status: "cancelled" }));
        }
        return jsonResponse({});
      }),
    );
    return calls;
  }

  function installSocket() {
    const capture = createMockWebSocketCapture();
    vi.stubGlobal("WebSocket", createMockWebSocket(capture));
    return capture;
  }

  it("lists pending sends earliest first with channel, recipient, fire time, and status", async () => {
    installSocket();
    stubSchedulerFetch([
      send({
        id: "77777777-7777-7777-7777-777777777777",
        recipient: "later@example.com",
        channel: "messages",
        status: "sending",
        fireAt: new Date(Date.now() + 7_200_000).toISOString(),
      }),
      send({
        id: "66666666-6666-6666-6666-666666666666",
        recipient: "sam@example.com",
        channel: "email",
        status: "queued",
        fireAt: new Date(Date.now() + 3_600_000).toISOString(),
      }),
    ]);
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(
        screen.getByRole("tab", { name: "Scheduled sends (2)" }),
      ).toBeInTheDocument();
    });
    expect(
      screen.getByRole("tab", { name: "Automated jobs (0)" }),
    ).toBeInTheDocument();
    fireEvent.click(screen.getByRole("tab", { name: "Scheduled sends (2)" }));
    await waitFor(() => {
      expect(screen.getByText("sam@example.com")).toBeInTheDocument();
    });
    expect(screen.getByText("later@example.com")).toBeInTheDocument();
    expect(screen.getByText("Email")).toBeInTheDocument();
    expect(screen.getByText("Messages")).toBeInTheDocument();
    expect(screen.getByText("queued")).toBeInTheDocument();
    expect(screen.getByText("sending")).toBeInTheDocument();
    const rows = screen.getAllByText(/@example\.com/);
    expect(rows[0]).toHaveTextContent("sam@example.com");
    expect(rows[1]).toHaveTextContent("later@example.com");
  });

  it("drops terminal sends from the list and shows the empty state", async () => {
    installSocket();
    stubSchedulerFetch([
      send({
        id: "88888888-8888-8888-8888-888888888888",
        recipient: "gone@example.com",
        status: "sent",
      }),
      send({
        id: "99999999-9999-9999-9999-999999999999",
        recipient: "bounced@example.com",
        status: "failed",
      }),
      send({
        id: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
        recipient: "stopped@example.com",
        status: "cancelled",
      }),
    ]);
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(
        screen.getByRole("tab", { name: "Scheduled sends (0)" }),
      ).toBeInTheDocument();
    });
    fireEvent.click(screen.getByRole("tab", { name: "Scheduled sends (0)" }));
    await waitFor(() => {
      expect(screen.getByText("No scheduled sends")).toBeInTheDocument();
    });
    expect(screen.queryByText("gone@example.com")).not.toBeInTheDocument();
    expect(screen.queryByText("bounced@example.com")).not.toBeInTheDocument();
    expect(screen.queryByText("stopped@example.com")).not.toBeInTheDocument();
  });

  it("cancels a send with one click, names it in the toast, and refetches", async () => {
    const user = userEvent.setup();
    installSocket();
    let cancelled = false;
    const calls: string[] = [];
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string, init?: RequestInit) => {
        if (input === "/settings" && !init?.method) {
          return jsonResponse({});
        }
        if (input.startsWith("/runs") && !init?.method) {
          return jsonResponse({ runs: [], count: 0 });
        }
        if (input === "/scheduler/jobs" && !init?.method) {
          return jsonResponse({ jobs: [], count: 0 });
        }
        if (input === "/scheduler/sends" && !init?.method) {
          const sends = cancelled ? [] : [send()];
          return jsonResponse({ sends, count: sends.length });
        }
        if (
          input === "/scheduler/sends/66666666-6666-6666-6666-666666666666" &&
          init?.method === "DELETE"
        ) {
          calls.push(`DELETE ${input}`);
          cancelled = true;
          return jsonResponse(send({ status: "cancelled" }));
        }
        return jsonResponse({});
      }),
    );
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(
        screen.getByRole("tab", { name: "Scheduled sends (1)" }),
      ).toBeInTheDocument();
    });
    await user.click(screen.getByRole("tab", { name: "Scheduled sends (1)" }));
    await waitFor(() => {
      expect(screen.getByText("sam@example.com")).toBeInTheDocument();
    });
    await user.click(
      screen.getByRole("button", { name: "Cancel send to sam@example.com" }),
    );
    await waitFor(() => {
      expect(screen.getByText("Cancelled send to sam@example.com")).toBeInTheDocument();
    });
    expect(calls).toContain(
      "DELETE /scheduler/sends/66666666-6666-6666-6666-666666666666",
    );
    await waitFor(() => {
      expect(screen.getByText("No scheduled sends")).toBeInTheDocument();
    });
  });

  it("renders no Edit control and no booking entry point in the sends section", async () => {
    installSocket();
    stubSchedulerFetch([send()]);
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(
        screen.getByRole("tab", { name: "Scheduled sends (1)" }),
      ).toBeInTheDocument();
    });
    fireEvent.click(screen.getByRole("tab", { name: "Scheduled sends (1)" }));
    await waitFor(() => {
      expect(screen.getByText("sam@example.com")).toBeInTheDocument();
    });
    const section = screen.getByLabelText("Scheduled sends");
    expect(
      within(section).queryByRole("button", { name: /edit/i }),
    ).not.toBeInTheDocument();
    expect(
      within(section).queryByRole("button", { name: /book/i }),
    ).not.toBeInTheDocument();
    expect(
      within(section).queryByRole("button", { name: /new send/i }),
    ).not.toBeInTheDocument();
    expect(
      within(section).queryByRole("button", { name: /schedule send/i }),
    ).not.toBeInTheDocument();
    expect(
      within(section).getByRole("button", { name: "Cancel send to sam@example.com" }),
    ).toBeInTheDocument();
  });

  it("refetches sends on scheduled_sends_changed frames, foreground returns, and socket reopen", async () => {
    const capture = installSocket();
    let sendsCalls = 0;
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string, init?: RequestInit) => {
        if (input === "/settings" && !init?.method) {
          return jsonResponse({});
        }
        if (input.startsWith("/runs") && !init?.method) {
          return jsonResponse({ runs: [], count: 0 });
        }
        if (input === "/scheduler/jobs" && !init?.method) {
          return jsonResponse({ jobs: [], count: 0 });
        }
        if (input === "/scheduler/sends" && !init?.method) {
          sendsCalls += 1;
          return jsonResponse({ sends: [send()], count: 1 });
        }
        return jsonResponse({});
      }),
    );
    const view = render(<SchedulerManager />);
    await waitFor(() => {
      expect(
        screen.getByRole("tab", { name: "Scheduled sends (1)" }),
      ).toBeInTheDocument();
    });
    fireEvent.click(screen.getByRole("tab", { name: "Scheduled sends (1)" }));
    await waitFor(() => {
      expect(screen.getByText("sam@example.com")).toBeInTheDocument();
    });
    await waitFor(() => expect(capture.onMessage).not.toBeNull());
    const settledCalls = sendsCalls;
    expect(settledCalls).toBeGreaterThan(0);

    await dispatchFrameOrThrow(capture.onMessage, { type: "scheduled_sends_changed" });
    await waitFor(() => {
      expect(sendsCalls).toBeGreaterThan(settledCalls);
    });

    const afterFrameCalls = sendsCalls;
    const visibilitySpy = vi
      .spyOn(document, "visibilityState", "get")
      .mockReturnValue("visible");
    fireEvent(document, new Event("visibilitychange"));
    await waitFor(() => {
      expect(sendsCalls).toBeGreaterThan(afterFrameCalls);
    });
    visibilitySpy.mockRestore();

    const afterForegroundCalls = sendsCalls;
    view.unmount();
    resetSharedSocket();
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(sendsCalls).toBeGreaterThan(afterForegroundCalls);
    });
  });

  it("retains the sends list when a lifecycle refetch fails", async () => {
    const capture = installSocket();
    let shouldFail = false;
    let sendsCalls = 0;
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string, init?: RequestInit) => {
        if (input === "/settings" && !init?.method) {
          return jsonResponse({});
        }
        if (input.startsWith("/runs") && !init?.method) {
          return jsonResponse({ runs: [], count: 0 });
        }
        if (input === "/scheduler/jobs" && !init?.method) {
          return jsonResponse({ jobs: [], count: 0 });
        }
        if (input === "/scheduler/sends" && !init?.method) {
          sendsCalls += 1;
          if (shouldFail) throw new Error("sends unreachable");
          return jsonResponse({ sends: [send()], count: 1 });
        }
        return jsonResponse({});
      }),
    );
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(
        screen.getByRole("tab", { name: "Scheduled sends (1)" }),
      ).toBeInTheDocument();
    });
    fireEvent.click(screen.getByRole("tab", { name: "Scheduled sends (1)" }));
    await waitFor(() => {
      expect(screen.getByText("sam@example.com")).toBeInTheDocument();
    });
    await waitFor(() => expect(capture.onMessage).not.toBeNull());
    const settledCalls = sendsCalls;
    shouldFail = true;
    await dispatchFrameOrThrow(capture.onMessage, { type: "scheduled_sends_changed" });
    await waitFor(() => {
      expect(sendsCalls).toBeGreaterThan(settledCalls);
    });
    // Settle the failed refetch inside act so retained rows assert quietly.
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 50));
    });
    expect(screen.getByText("sam@example.com")).toBeInTheDocument();
  });

  it("switches between jobs and sends tabs with shared header actions", async () => {
    const user = userEvent.setup();
    installSocket();
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string, init?: RequestInit) => {
        if (input === "/settings" && !init?.method) {
          return jsonResponse({});
        }
        if (input.startsWith("/runs") && !init?.method) {
          return jsonResponse({ runs: [], count: 0 });
        }
        if (input === "/scheduler/jobs" && !init?.method) {
          return jsonResponse({ jobs: [job()], count: 1 });
        }
        if (input === "/scheduler/sends" && !init?.method) {
          return jsonResponse({ sends: [send()], count: 1 });
        }
        return jsonResponse({});
      }),
    );
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(
        screen.getByRole("tab", { name: "Automated jobs (1)" }),
      ).toBeInTheDocument();
    });
    expect(
      screen.getByRole("tab", { name: "Scheduled sends (1)" }),
    ).toBeInTheDocument();
    // Jobs pane owns its tabpanel while sends stays unmounted.
    expect(screen.getByText("morning digest")).toBeInTheDocument();
    expect(screen.queryByText("sam@example.com")).not.toBeInTheDocument();
    expect(document.getElementById("panel-jobs")).not.toBeNull();
    expect(document.getElementById("panel-sends")).toBeNull();
    await user.click(screen.getByRole("tab", { name: "Scheduled sends (1)" }));
    await waitFor(() => {
      expect(screen.getByText("sam@example.com")).toBeInTheDocument();
    });
    expect(screen.queryByText("morning digest")).not.toBeInTheDocument();
    expect(document.getElementById("panel-sends")).not.toBeNull();
    expect(document.getElementById("panel-jobs")).toBeNull();
    // Shared header actions stay visible in both views with no standalone counts.
    // Live frames plus reopen and foreground resync are the only refresh
    // paths, so no manual Refresh control remains.
    expect(screen.queryByRole("button", { name: "Refresh" })).not.toBeInTheDocument();
    expect(screen.queryByRole("button", { name: /Refresh/i })).not.toBeInTheDocument();
    expect(
      screen.getByRole("button", { name: "Create Schedule" }),
    ).toBeInTheDocument();
    expect(screen.queryByText("1 jobs")).not.toBeInTheDocument();
    expect(screen.queryByText("1 pending")).not.toBeInTheDocument();
    await user.click(screen.getByRole("tab", { name: "Automated jobs (1)" }));
    await waitFor(() => {
      expect(screen.getByText("morning digest")).toBeInTheDocument();
    });
    expect(screen.queryByText("sam@example.com")).not.toBeInTheDocument();
  });

  it("refetches jobs on scheduler lifecycle frames", async () => {
    const capture = installSocket();
    let jobsCalls = 0;
    let sendsCalls = 0;
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string, init?: RequestInit) => {
        if (input === "/settings" && !init?.method) {
          return jsonResponse({});
        }
        if (input.startsWith("/runs") && !init?.method) {
          return jsonResponse({ runs: [], count: 0 });
        }
        if (input === "/scheduler/jobs" && !init?.method) {
          jobsCalls += 1;
          return jsonResponse({ jobs: [job()], count: 1 });
        }
        if (input === "/scheduler/sends" && !init?.method) {
          sendsCalls += 1;
          return jsonResponse(EMPTY_SENDS_RESPONSE);
        }
        return jsonResponse({});
      }),
    );
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(screen.getByText("morning digest")).toBeInTheDocument();
    });
    await waitFor(() => expect(capture.onMessage).not.toBeNull());
    await waitFor(() => expect(jobsCalls).toBeGreaterThan(0));
    const settledJobs = jobsCalls;
    const settledSends = sendsCalls;

    // Each scheduler wake-up is type-only, so every matching frame refetches
    // the same GET pair without patching rows from the frame.
    await dispatchFrameOrThrow(capture.onMessage, { type: "scheduler_jobs_changed" });
    await waitFor(() => {
      expect(jobsCalls).toBeGreaterThan(settledJobs);
    });

    const afterJobsFrame = sendsCalls;
    await dispatchFrameOrThrow(capture.onMessage, { type: "scheduled_sends_changed" });
    await waitFor(() => {
      expect(sendsCalls).toBeGreaterThan(afterJobsFrame);
    });

    // A fired job's settlement advances its next due date, so run frames wake
    // the same joined refetch as scheduler frames; unknown types stay ignored.
    const afterSendsFrame = jobsCalls;
    await dispatchFrameOrThrow(capture.onMessage, { type: "run_started" });
    await waitFor(() => {
      expect(jobsCalls).toBeGreaterThan(afterSendsFrame);
    });

    const afterRunStarted = jobsCalls;
    await dispatchFrameOrThrow(capture.onMessage, { type: "run_completed" });
    await waitFor(() => {
      expect(jobsCalls).toBeGreaterThan(afterRunStarted);
    });
    expect(settledSends).toBeGreaterThanOrEqual(0);
  });

  it("refetches jobs on socket reopen and foreground return", async () => {
    const capture = installSocket();
    let jobsCalls = 0;
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string, init?: RequestInit) => {
        if (input === "/settings" && !init?.method) {
          return jsonResponse({});
        }
        if (input.startsWith("/runs") && !init?.method) {
          return jsonResponse({ runs: [], count: 0 });
        }
        if (input === "/scheduler/jobs" && !init?.method) {
          jobsCalls += 1;
          return jsonResponse({ jobs: [job()], count: 1 });
        }
        if (input === "/scheduler/sends" && !init?.method) {
          return jsonResponse(EMPTY_SENDS_RESPONSE);
        }
        return jsonResponse({});
      }),
    );
    const view = render(<SchedulerManager />);
    await waitFor(() => {
      expect(screen.getByText("morning digest")).toBeInTheDocument();
    });
    await waitFor(() => expect(capture.onMessage).not.toBeNull());
    await waitFor(() => expect(jobsCalls).toBeGreaterThan(0));
    const settledCalls = jobsCalls;

    const visibilitySpy = vi
      .spyOn(document, "visibilityState", "get")
      .mockReturnValue("visible");
    fireEvent(document, new Event("visibilitychange"));
    await waitFor(() => {
      expect(jobsCalls).toBeGreaterThan(settledCalls);
    });
    visibilitySpy.mockRestore();

    const afterForegroundCalls = jobsCalls;
    view.unmount();
    resetSharedSocket();
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(jobsCalls).toBeGreaterThan(afterForegroundCalls);
    });
  });

  it("ignores unknown and unrelated frames without refetching", async () => {
    const capture = installSocket();
    let jobsCalls = 0;
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string, init?: RequestInit) => {
        if (input === "/settings" && !init?.method) {
          return jsonResponse({});
        }
        if (input.startsWith("/runs") && !init?.method) {
          return jsonResponse({ runs: [], count: 0 });
        }
        if (input === "/scheduler/jobs" && !init?.method) {
          jobsCalls += 1;
          return jsonResponse({ jobs: [job()], count: 1 });
        }
        if (input === "/scheduler/sends" && !init?.method) {
          return jsonResponse(EMPTY_SENDS_RESPONSE);
        }
        return jsonResponse({});
      }),
    );
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(screen.getByText("morning digest")).toBeInTheDocument();
    });
    await waitFor(() => expect(capture.onMessage).not.toBeNull());
    await waitFor(() => expect(jobsCalls).toBeGreaterThan(0));
    // Drain the mount-plus-reopen coalesced refresh before snapshotting so
    // the ignored-frame assertion proves no new GET fires.
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 300));
    });
    const settledCalls = jobsCalls;
    // Settings and goal pushes belong to other surfaces, so they leave the
    // schedules list still alongside truly unknown types.
    await dispatchFrameOrThrow(capture.onMessage, { type: "settings_changed" });
    await dispatchFrameOrThrow(capture.onMessage, {
      type: "goal_updated",
      goal: job(),
    });
    await dispatchFrameOrThrow(capture.onMessage, { type: "definitely_unknown_xyz" });
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 300));
    });
    expect(jobsCalls).toBe(settledCalls);
  });
});
