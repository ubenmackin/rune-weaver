// Rune Weaver Dashboard — Component tests for SchedulerManager job creation, update, and manual run.

import { render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import SchedulerManager from "./SchedulerManager";
import { jsonResponse } from "../test-utils/http";
import { resetSharedSocket } from "../test-utils/mockWebSocket";
import { EMPTY_SENDS_RESPONSE, job } from "../test-utils/schedulerFixtures";

describe("SchedulerManager", () => {
  beforeEach(() => {
    vi.unstubAllGlobals();
    resetSharedSocket();
  });

  it("lists scheduled jobs with run history linkage hints", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async () =>
        jsonResponse({
          jobs: [
            job(),
            job({
              id: "44444444-4444-4444-4444-444444444444",
              name: "mail watcher",
              schedule: "",
              prompt: "Summarize arrivals",
              pollAccount: "icloud",
              pollQuery: "from:alerts",
              pollMailbox: "INBOX",
              pollIntervalSeconds: 300,
            }),
          ],
          count: 2,
        }),
      ),
    );
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(screen.getByText("morning digest")).toBeInTheDocument();
    });
    expect(screen.getByText("mail watcher")).toBeInTheDocument();
    expect(
      screen.getByRole("tab", { name: "Automated jobs (2)" }),
    ).toBeInTheDocument();
    expect(screen.getByText(/watches icloud/)).toBeInTheDocument();
    expect(
      screen.getAllByRole("button", { name: "Run now" }).length,
    ).toBeGreaterThan(0);
  });

  it("creates a job with name, cron schedule, and prompt", async () => {
    const user = userEvent.setup();
    const bodies: string[] = [];
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string, init?: RequestInit) => {
        if (input === "/settings" && !init?.method) {
          return jsonResponse({});
        }
        if (input === "/scheduler/jobs" && !init?.method) {
          return jsonResponse({ jobs: [], count: 0 });
        }
        if (input === "/scheduler/sends" && !init?.method) {
          return jsonResponse(EMPTY_SENDS_RESPONSE);
        }
        if (input.startsWith("/runs") && !init?.method) {
          return jsonResponse({ runs: [], count: 0 });
        }
        bodies.push(String(init?.body ?? ""));
        return jsonResponse(job());
      }),
    );
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(
        screen.getByRole("tab", { name: "Automated jobs (0)" }),
      ).toBeInTheDocument();
    });
    await user.click(screen.getByRole("button", { name: "Create Schedule" }));
    await user.type(screen.getByLabelText("Job Name"), "morning digest");
    await user.click(screen.getByRole("button", { name: "Continue" }));
    // Step 2: default preset is daily 8am ("0 8 * * *")
    await user.click(screen.getByRole("button", { name: "Continue" }));
    // Step 3: prompt
    await user.type(
      screen.getByLabelText("Agent Task Instructions"),
      "Summarize mail",
    );
    await user.click(screen.getByRole("button", { name: "Continue" }));
    // Step 4: confirm
    await user.click(screen.getByRole("button", { name: "Save Schedule" }));
    await waitFor(() => {
      expect(screen.getByText("morning digest")).toBeInTheDocument();
    });
    expect(JSON.parse(bodies[0])).toMatchObject({
      name: "morning digest",
      schedule: "0 8 * * *",
      prompt: "Summarize mail",
    });
  });

  it("creates a poll-only event-rule job", async () => {
    const user = userEvent.setup();
    const bodies: string[] = [];
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string, init?: RequestInit) => {
        if (input === "/settings" && !init?.method) {
          return jsonResponse({ emailAccounts: [{ name: "icloud", type: "imap", host: "mail.example.com", port: 993, username: "user" }] });
        }
        if (input === "/scheduler/jobs" && !init?.method) {
          return jsonResponse({ jobs: [], count: 0 });
        }
        if (input === "/scheduler/sends" && !init?.method) {
          return jsonResponse(EMPTY_SENDS_RESPONSE);
        }
        if (input.startsWith("/runs") && !init?.method) {
          return jsonResponse({ runs: [], count: 0 });
        }
        if (input.startsWith("/email/accounts/") && input.endsWith("/mailboxes") && !init?.method) return jsonResponse({ mailboxes: ["INBOX"], delimiter: "/" });
        bodies.push(String(init?.body ?? ""));
        return jsonResponse(
          job({
            name: "mail watcher",
            schedule: "",
            pollAccount: "icloud",
            pollQuery: "from:alerts",
            pollMailbox: "INBOX",
            pollIntervalSeconds: 300,
          }),
        );
      }),
    );
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(
        screen.getByRole("tab", { name: "Automated jobs (0)" }),
      ).toBeInTheDocument();
    });
    await user.click(screen.getByRole("button", { name: "Create Schedule" }));
    await user.type(screen.getByLabelText("Job Name"), "mail watcher");
    await user.click(screen.getByText("Email Event Watcher"));
    await user.click(screen.getByRole("button", { name: "Continue" }));
    await screen.findByText("Configure Email Watcher");
    await user.selectOptions(screen.getByLabelText("Mail Account"), "icloud");
    await waitFor(() => {
      expect(within(screen.getByLabelText("Mailbox") as HTMLElement).getAllByRole("option").map((o) => (o as HTMLOptionElement).value)).toContain("INBOX");
    });
    await user.selectOptions(screen.getByLabelText("Mailbox"), "INBOX");
    await user.click(screen.getByRole("button", { name: "Continue" }));
    // Step 3: prompt
    await user.type(
      screen.getByLabelText("Agent Task Instructions"),
      "Summarize arrivals",
    );
    await user.click(screen.getByRole("button", { name: "Continue" }));
    // Step 4: confirm
    await user.click(screen.getByRole("button", { name: "Save Schedule" }));
    await waitFor(() => {
      expect(screen.getByText("mail watcher")).toBeInTheDocument();
    });
    expect(JSON.parse(bodies[0])).toMatchObject({
      name: "mail watcher",
      pollAccount: "icloud",
      pollIntervalSeconds: 300,
    });
  });

  it("disables an enabled job without touching config files", async () => {
    const user = userEvent.setup();
    const seen: Array<{ path: string; body: string }> = [];
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string, init?: RequestInit) => {
        if (input === "/settings" && !init?.method) {
          return jsonResponse({});
        }
        if (input === "/scheduler/jobs" && !init?.method) {
          return jsonResponse({ jobs: [job()], count: 1 });
        }
        if (input === "/scheduler/sends" && !init?.method) {
          return jsonResponse(EMPTY_SENDS_RESPONSE);
        }
        if (input.startsWith("/runs") && !init?.method) {
          return jsonResponse({ runs: [], count: 0 });
        }
        seen.push({ path: input, body: String(init?.body ?? "") });
        return jsonResponse(job({ enabled: false }));
      }),
    );
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(screen.getByText("morning digest")).toBeInTheDocument();
    });
    await user.click(screen.getByRole("button", { name: "Disable" }));
    await waitFor(() => {
      expect(screen.getByText("disabled")).toBeInTheDocument();
    });
    expect(seen[0].path).toBe(
      "/scheduler/jobs/33333333-3333-3333-3333-333333333333",
    );
    expect(JSON.parse(seen[0].body)).toMatchObject({ enabled: false });
  });

  it("runs a job now and deletes it through the shared modal", async () => {
    const user = userEvent.setup();
    const calls: string[] = [];
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string, init?: RequestInit) => {
        if (input.startsWith("/runs") && !init?.method) {
          return jsonResponse({ runs: [], count: 0 });
        }
        if (input === "/settings" && !init?.method) {
          return jsonResponse({});
        }
        calls.push(`${init?.method ?? "GET"} ${input}`);
        if (input === "/scheduler/jobs" && !init?.method) {
          return jsonResponse({ jobs: [job()], count: 1 });
        }
        if (input.endsWith("/run")) {
          return jsonResponse({
            text: "digest done",
            sessionID: job().id,
            toolActions: [],
          });
        }
        if (init?.method === "DELETE") {
          return new Response(null, { status: 204 });
        }
        return jsonResponse(job());
      }),
    );
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(screen.getByText("morning digest")).toBeInTheDocument();
    });
    await user.click(screen.getByRole("button", { name: "Run now" }));
    await waitFor(() => {
      expect(screen.getByText(/Ran "morning digest"/)).toBeInTheDocument();
    });
    expect(
      calls.includes(
        "POST /scheduler/jobs/33333333-3333-3333-3333-333333333333/run",
      ),
    ).toBe(true);
    await user.click(screen.getByRole("button", { name: "Delete" }));
    // Shared Modal portals the confirmation with the compact delete styling.
    const dialog = screen.getByRole("dialog", { name: "Confirm delete schedule" });
    expect(dialog).toBeInTheDocument();
    expect(document.querySelector(".session-delete-modal")).not.toBeNull();
    // Keep dismisses without a request.
    await user.click(screen.getByRole("button", { name: "Keep" }));
    expect(
      screen.queryByRole("dialog", { name: "Confirm delete schedule" }),
    ).not.toBeInTheDocument();
    expect(screen.getByText("morning digest")).toBeInTheDocument();
    expect(calls.some((call) => call.startsWith("DELETE"))).toBe(false);
    // Delete confirms the persisted removal.
    await user.click(screen.getByRole("button", { name: "Delete" }));
    await user.click(screen.getByRole("button", { name: "Confirm delete" }));
    await waitFor(() => {
      expect(screen.getByText(/No scheduled jobs yet/)).toBeInTheDocument();
    });
  });

  it("shows an empty state when no jobs exist", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => jsonResponse({ jobs: [], count: 0 })),
    );
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(screen.getByText(/No scheduled jobs yet/)).toBeInTheDocument();
    });
  });

  it("detects in-progress run on mount and displays Running… state", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string, init?: RequestInit) => {
        if (input === "/scheduler/jobs" && !init?.method) {
          return jsonResponse({ jobs: [job()], count: 1 });
        }
        if (input.startsWith("/runs") && !init?.method) {
          return jsonResponse({
            runs: [
              {
                id: "55555555-5555-5555-5555-555555555555",
                kind: "scheduler",
                status: "running",
                message: "Morning digest running",
                jobID: "33333333-3333-3333-3333-333333333333",
                timestamp: new Date().toISOString(),
              },
            ],
            count: 1,
          });
        }
        return jsonResponse({});
      }),
    );
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(screen.getByText("morning digest")).toBeInTheDocument();
    });
    // The Run Now button should display "Running…" and be disabled
    await waitFor(() => {
      const runBtn = screen.getByRole("button", { name: "Run now" });
      expect(runBtn).toHaveTextContent("Running…");
      expect(runBtn).toBeDisabled();
    });
  });

  it("shows the live scheduler default in the header from GET /settings", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string, init?: RequestInit) => {
        if (input === "/settings" && !init?.method) {
          return jsonResponse({ schedulerMaxToolIterations: 40 });
        }
        if (input.startsWith("/runs") && !init?.method) {
          return jsonResponse({ runs: [], count: 0 });
        }
        if (input === "/scheduler/jobs" && !init?.method) {
          return jsonResponse({ jobs: [job()], count: 1 });
        }
        return jsonResponse({});
      }),
    );
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(
        screen.getByText(
          "Each run uses 40 consecutive tool rounds by default (per-job override below, range 1-100). Budget-exceeded runs synthesize a summary; only jobs with on_tool_limit set to park request continuation.",
        ),
      ).toBeInTheDocument();
    });
    expect(screen.getByText("Default (40)")).toBeInTheDocument();
  });

  it("shows per-job override versus inherited budget badges", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string, init?: RequestInit) => {
        if (input === "/settings" && !init?.method) {
          return jsonResponse({ schedulerMaxToolIterations: 33 });
        }
        if (input.startsWith("/runs") && !init?.method) {
          return jsonResponse({ runs: [], count: 0 });
        }
        if (input === "/scheduler/jobs" && !init?.method) {
          return jsonResponse({
            jobs: [
              job({
                id: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
                name: "override job",
                maxToolIterations: 50,
              }),
              job({
                id: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
                name: "inherited job",
                maxToolIterations: null,
              }),
            ],
            count: 2,
          });
        }
        return jsonResponse({});
      }),
    );
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(screen.getByText("override job")).toBeInTheDocument();
    });
    expect(screen.getByText("inherited job")).toBeInTheDocument();
    expect(screen.getByText("50 rounds")).toBeInTheDocument();
    expect(screen.getByText("Default (33)")).toBeInTheDocument();
  });

  it("still renders the job list when the settings read fails", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string, init?: RequestInit) => {
        if (input === "/settings" && !init?.method) {
          throw new Error("settings unreachable");
        }
        if (input.startsWith("/runs") && !init?.method) {
          return jsonResponse({ runs: [], count: 0 });
        }
        if (input === "/scheduler/jobs" && !init?.method) {
          return jsonResponse({ jobs: [job()], count: 1 });
        }
        return jsonResponse({});
      }),
    );
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(screen.getByText("morning digest")).toBeInTheDocument();
    });
    // Settings failure falls back to the engine default so the header and the
    // inherited badge stay consistent instead of hiding one side.
    expect(
      screen.getByText(
        "Each run uses 25 consecutive tool rounds by default (per-job override below, range 1-100). Budget-exceeded runs synthesize a summary; only jobs with on_tool_limit set to park request continuation.",
      ),
    ).toBeInTheDocument();
    expect(screen.getByText("Default (25)")).toBeInTheDocument();
  });

  // Badge cases share one fetch stub and card lookup so each test names
  // only the job shape it exercises.
  function stubJobsFetch(jobs: ReturnType<typeof job>[]) {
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
          return jsonResponse({ jobs, count: jobs.length });
        }
        if (input === "/scheduler/sends" && !init?.method) {
          return jsonResponse(EMPTY_SENDS_RESPONSE);
        }
        return jsonResponse({});
      }),
    );
  }

  function cardFor(name: string): HTMLElement {
    const card = screen.getByText(name).closest(".schedule-card");
    if (!card) throw new Error(`No schedule card for ${name}`);
    return card as HTMLElement;
  }

  it("renders the One-Off badge and runs-once detail for an unfired one-off job", async () => {
    stubJobsFetch([
      job({
        id: "11111111-1111-1111-1111-111111111111",
        name: "one-off check-in",
        schedule: "",
        runAt: "2027-01-15T14:30:00.000Z",
        firedAt: null,
        expiresAt: "2027-02-01T00:00:00.000Z",
        createdBy: "owner",
      }),
    ]);
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(screen.getByText("one-off check-in")).toBeInTheDocument();
    });
    const card = within(cardFor("one-off check-in"));
    expect(card.getByText("One-Off")).toBeInTheDocument();
    expect(card.getByTitle(/One-off check-in:/)).toBeInTheDocument();
    expect(
      card.getByText(/Runs once .*· Strict window/),
    ).toBeInTheDocument();
    expect(card.queryByText("Fired")).not.toBeInTheDocument();
    expect(card.queryByText("Agent")).not.toBeInTheDocument();
    // Ends badge is suppressed on one-off jobs even when expiresAt is set.
    expect(card.queryByText(/^Ends /)).not.toBeInTheDocument();
    expect(card.queryByTitle(/Auto-disables/)).not.toBeInTheDocument();
  });

  it("renders the Agent badge for an agent-created job", async () => {
    stubJobsFetch([
      job({
        id: "22222222-2222-2222-2222-222222222222",
        name: "agent-created digest",
        createdBy: "agent",
      }),
    ]);
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(screen.getByText("agent-created digest")).toBeInTheDocument();
    });
    const card = within(cardFor("agent-created digest"));
    expect(card.getByText("Agent")).toBeInTheDocument();
    expect(card.getByTitle("Created by the agent")).toBeInTheDocument();
    expect(
      card.getByText(/Recurring time-based cron schedule/),
    ).toBeInTheDocument();
    expect(card.queryByText("One-Off")).not.toBeInTheDocument();
    expect(card.queryByText("Fired")).not.toBeInTheDocument();
    expect(card.queryByText(/^Ends /)).not.toBeInTheDocument();
  });

  it("renders the Fired badge and fired detail for a fired one-off job", async () => {
    stubJobsFetch([
      job({
        id: "77777777-7777-7777-7777-777777777777",
        name: "fired one-off",
        schedule: "",
        runAt: "2026-12-01T09:55:00.000Z",
        firedAt: "2026-12-01T10:00:00.000Z",
        createdBy: "owner",
      }),
    ]);
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(screen.getByText("fired one-off")).toBeInTheDocument();
    });
    const card = within(cardFor("fired one-off"));
    expect(card.getByText("Fired")).toBeInTheDocument();
    expect(card.getByTitle(/One-off check-in:/)).toBeInTheDocument();
    expect(card.getByText(/Fired .+/)).toBeInTheDocument();
    expect(card.queryByText("One-Off")).not.toBeInTheDocument();
    expect(card.queryByText(/Runs once/)).not.toBeInTheDocument();
    expect(card.queryByText(/Strict window/)).not.toBeInTheDocument();
    expect(card.queryByText("Agent")).not.toBeInTheDocument();
  });

  it("renders the Ends badge and recurring detail for an expiring job", async () => {
    stubJobsFetch([
      job({
        id: "88888888-8888-8888-8888-888888888888",
        name: "expiring digest",
        runAt: null,
        expiresAt: "2027-03-01T00:00:00.000Z",
        createdBy: "owner",
      }),
    ]);
    render(<SchedulerManager />);
    await waitFor(() => {
      expect(screen.getByText("expiring digest")).toBeInTheDocument();
    });
    const card = within(cardFor("expiring digest"));
    expect(card.getByText(/^Ends /)).toBeInTheDocument();
    expect(card.getByTitle(/Auto-disables/)).toBeInTheDocument();
    expect(
      card.getByText(/Recurring time-based cron schedule · Ends /),
    ).toBeInTheDocument();
    expect(card.queryByText("One-Off")).not.toBeInTheDocument();
    expect(card.queryByText("Fired")).not.toBeInTheDocument();
    expect(card.queryByText("Agent")).not.toBeInTheDocument();
  });
});
