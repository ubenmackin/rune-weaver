// Rune Weaver Dashboard — Regression tests ensuring running chat history survives approvals, questions, session switches, and reconnects.

import { act, render, renderHook, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import ChatView from "../ChatView";
import { resetSharedSocket } from "../../hooks/useSharedWebSocket";
import { resetSharedRunsForTesting, useRunningRuns } from "../../hooks/useRunningRuns";
import { jsonResponse } from "../../test-utils/http";
import {
  createMockWebSocket,
  createMockWebSocketCapture,
  dispatchFrameOrThrow,
} from "../../test-utils/mockWebSocket";
import { makeCountingSocket } from "../../test-utils/countingSocket";
import {
  applyToolEndToInFlightTurn,
  commitDoneMessagePreservingHistory,
  findPendingActionMeta,
  reconcileLoadedMessages,
} from "./chatHistoryPreservation";
import type { MessageItem } from "./chatTypes";

describe("chatHistoryPreservation unit helpers", () => {
  it("findPendingActionMeta locates arguments and roundIndex from parked segments or toolActions", () => {
    const messages: MessageItem[] = [
      { id: "u1", role: "user", text: "ask me" },
      {
        id: "a1",
        role: "assistant",
        text: "Waiting for approval to run question.ask.",
        toolActions: [
          {
            toolName: "question.ask",
            callID: "q-1",
            argumentsJSON: '{"question":"Pick one"}',
            roundIndex: 2,
            result: null,
          },
        ],
        segments: [
          {
            kind: "tools",
            actions: [
              {
                toolName: "question.ask",
                callID: "q-1",
                argumentsJSON: '{"question":"Pick one"}',
                roundIndex: 2,
                result: null,
              },
            ],
          },
        ],
      },
    ];
    expect(findPendingActionMeta(messages, "q-1")).toEqual({
      argumentsJSON: '{"question":"Pick one"}',
      roundIndex: 2,
    });
    expect(findPendingActionMeta(messages, "missing")).toBeNull();
  });

  it("applyToolEndToInFlightTurn creates or extends inFlightTurn when tool_start was omitted", () => {
    const fromNull = applyToolEndToInFlightTurn(
      null,
      "q-1",
      "question.ask",
      { toolCallID: "q-1", content: "Option A", isError: false },
      1,
      '{"question":"Pick"}',
    );
    expect(fromNull.toolActions).toHaveLength(1);
    expect(fromNull.toolActions[0].argumentsJSON).toBe('{"question":"Pick"}');
    expect(fromNull.toolActions[0].result?.content).toBe("Option A");
    expect(fromNull.segments).toHaveLength(1);

    const extended = applyToolEndToInFlightTurn(
      fromNull,
      "c-2",
      "engine.continue",
      { toolCallID: "c-2", content: "Granted", isError: false },
      2,
    );
    expect(extended.toolActions.map((a) => a.callID)).toEqual(["q-1", "c-2"]);
  });

  it("commitDoneMessagePreservingHistory keeps pre-park thoughts, prose, completed tools, and media without duplicating overlapping calls", () => {
    const prePark: MessageItem[] = [
      { id: "u1", role: "user", text: "deploy" },
      {
        id: "a-parked",
        role: "assistant",
        text: "Let me check config first.\n\nWaiting for approval to run bash.exec.",
        media: [
          {
            id: "m1",
            kind: "image",
            fileName: "before.png",
            mimeType: "image/png",
            byteCount: 100,
            source: "chatAttachment",
          },
        ],
        toolActions: [
          {
            toolName: "files.read",
            callID: "read-1",
            argumentsJSON: '{"path":"app.toml"}',
            roundIndex: 0,
            result: { toolCallID: "read-1", content: "ok", isError: false },
          },
          {
            toolName: "bash.exec",
            callID: "bash-1",
            argumentsJSON: '{"cmd":"deploy"}',
            roundIndex: 1,
            result: null,
          },
        ],
        segments: [
          { kind: "thought", text: "Need to verify config before deploying." },
          { kind: "text", text: "Let me check config first." },
          {
            kind: "tools",
            actions: [
              {
                toolName: "files.read",
                callID: "read-1",
                argumentsJSON: '{"path":"app.toml"}',
                roundIndex: 0,
                result: { toolCallID: "read-1", content: "ok", isError: false },
              },
            ],
          },
          {
            kind: "tools",
            actions: [
              {
                toolName: "bash.exec",
                callID: "bash-1",
                argumentsJSON: '{"cmd":"deploy"}',
                roundIndex: 1,
                result: null,
              },
            ],
          },
          { kind: "text", text: "Waiting for approval to run bash.exec." },
        ],
      },
    ];

    const finalActions = [
      {
        toolName: "files.read",
        callID: "read-1",
        argumentsJSON: '{"path":"app.toml"}',
        roundIndex: 0,
        result: { toolCallID: "read-1", content: "ok", isError: false },
      },
      {
        toolName: "bash.exec",
        callID: "bash-1",
        argumentsJSON: '{"cmd":"deploy"}',
        roundIndex: 1,
        result: { toolCallID: "bash-1", content: "deployed", isError: false },
      },
    ];
    const finalMsg: MessageItem = {
      id: "a-final",
      role: "assistant",
      text: "Deployment finished.",
      toolActions: finalActions,
      segments: [
        { kind: "tools", actions: finalActions },
        { kind: "text", text: "Deployment finished." },
      ],
      media: [
        {
          id: "m2",
          kind: "image",
          fileName: "after.png",
          mimeType: "image/png",
          byteCount: 200,
          source: "chatAttachment",
        },
      ],
    };

    const committed = commitDoneMessagePreservingHistory(
      prePark,
      finalMsg,
      finalActions,
      false,
    );
    expect(committed).toHaveLength(2);
    const merged = committed[1];
    expect(merged.text).toContain("Let me check config first.");
    expect(merged.text).toContain("Deployment finished.");
    expect(merged.text).not.toContain("Waiting for approval");
    expect(merged.toolActions?.map((a) => a.callID)).toEqual([
      "read-1",
      "bash-1",
    ]);
    expect(merged.toolActions?.[1].result?.content).toBe("deployed");
    expect(merged.segments?.some((s) => s.kind === "thought")).toBe(true);
    expect(merged.media?.map((m) => m.id)).toEqual(["m1", "m2"]);
  });

  it("reconcileLoadedMessages guards same-session monotonicity while allowing session switches", () => {
    const local: MessageItem[] = [
      { id: "u1", role: "user", text: "first" },
      { id: "a1", role: "assistant", text: "reply" },
      { id: "u2", role: "user", text: "second" },
    ];
    expect(
      reconcileLoadedMessages(local, [], {
        sameSession: true,
        isTurnPending: false,
      }),
    ).toBe(local);
    expect(
      reconcileLoadedMessages(local, local.slice(0, 2), {
        sameSession: true,
        isTurnPending: false,
      }),
    ).toBe(local);
    expect(
      reconcileLoadedMessages(local, [{ id: "u-other", role: "user", text: "hi" }], {
        sameSession: false,
        isTurnPending: false,
      }),
    ).toEqual([{ id: "u-other", role: "user", text: "hi" }]);
  });
});

describe("ChatView running history preservation", () => {
  beforeEach(() => {
    vi.unstubAllGlobals();
    resetSharedSocket();
    resetSharedRunsForTesting();
    localStorage.clear();
    if (typeof window !== "undefined") {
      window.location.hash = "";
      window.history.replaceState(null, "", "/");
    }
  });

  it("preserves pre-approval thought, prose, and tool rounds when resuming through approval and completing", async () => {
    const user = userEvent.setup();
    const capture = createMockWebSocketCapture();
    vi.stubGlobal("WebSocket", createMockWebSocket(capture));
    vi.stubGlobal("fetch", vi.fn(async () => jsonResponse({})));

    render(<ChatView />);
    await waitFor(() => expect(capture.onMessage).not.toBeNull());

    await user.type(screen.getByLabelText("Chat input"), "inspect and run deploy");
    await user.click(screen.getByRole("button", { name: "Send" }));
    const turnSID = (JSON.parse(capture.sentFrames[0]) as { sessionID: string }).sessionID;

    await dispatchFrameOrThrow(capture.onMessage, {
      type: "reasoning_delta",
      delta: "Checking release checklist first.",
      sessionID: turnSID,
    });
    await dispatchFrameOrThrow(capture.onMessage, {
      type: "delta",
      delta: "I inspected the release config.",
      sessionID: turnSID,
    });
    await dispatchFrameOrThrow(capture.onMessage, {
      type: "tool_start",
      toolName: "files.read",
      callID: "call-read-1",
      argumentsJSON: '{"path":"release.toml"}',
      roundIndex: 0,
      sessionID: turnSID,
    });
    await dispatchFrameOrThrow(capture.onMessage, {
      type: "tool_end",
      toolName: "files.read",
      callID: "call-read-1",
      roundIndex: 0,
      result: { toolCallID: "call-read-1", content: "ok", isError: false },
      sessionID: turnSID,
    });

    await dispatchFrameOrThrow(capture.onMessage, {
      type: "done",
      isParked: true,
      text: "Waiting for approval to run bash.exec. Approve in the approvals inbox to continue.",
      toolActions: [
        {
          toolName: "files.read",
          callID: "call-read-1",
          argumentsJSON: '{"path":"release.toml"}',
          roundIndex: 0,
          result: { toolCallID: "call-read-1", content: "ok", isError: false },
        },
        {
          toolName: "bash.exec",
          callID: "call-bash-1",
          argumentsJSON: '{"cmd":"./deploy.sh"}',
          roundIndex: 1,
          result: null,
        },
      ],
      sessionID: turnSID,
    });

    await waitFor(() => {
      expect(screen.getByText("I inspected the release config.")).toBeInTheDocument();
      expect(screen.getByText("Checking release checklist first.")).toBeInTheDocument();
      expect(screen.getByText("files.read")).toBeInTheDocument();
      expect(screen.getByText("bash.exec")).toBeInTheDocument();
    });

    await dispatchFrameOrThrow(capture.onMessage, {
      type: "approval_decided",
      id: "appr-1",
      approved: true,
      sessionID: turnSID,
    });
    await dispatchFrameOrThrow(capture.onMessage, {
      type: "tool_start",
      toolName: "bash.exec",
      callID: "call-bash-1",
      argumentsJSON: '{"cmd":"./deploy.sh"}',
      roundIndex: 1,
      sessionID: turnSID,
    });
    await dispatchFrameOrThrow(capture.onMessage, {
      type: "tool_end",
      toolName: "bash.exec",
      callID: "call-bash-1",
      roundIndex: 1,
      result: { toolCallID: "call-bash-1", content: "deployed", isError: false },
      sessionID: turnSID,
    });
    await dispatchFrameOrThrow(capture.onMessage, {
      type: "delta",
      delta: "Deploy completed successfully.",
      sessionID: turnSID,
    });
    await dispatchFrameOrThrow(capture.onMessage, {
      type: "done",
      isParked: false,
      text: "Deploy completed successfully.",
      toolActions: [
        {
          toolName: "files.read",
          callID: "call-read-1",
          argumentsJSON: '{"path":"release.toml"}',
          roundIndex: 0,
          result: { toolCallID: "call-read-1", content: "ok", isError: false },
        },
        {
          toolName: "bash.exec",
          callID: "call-bash-1",
          argumentsJSON: '{"cmd":"./deploy.sh"}',
          roundIndex: 1,
          result: { toolCallID: "call-bash-1", content: "deployed", isError: false },
        },
      ],
      sessionID: turnSID,
    });

    await waitFor(() => {
      expect(screen.getByText("Deploy completed successfully.")).toBeInTheDocument();
    });
    expect(screen.getByText("I inspected the release config.")).toBeInTheDocument();
    expect(screen.getByText("Checking release checklist first.")).toBeInTheDocument();
    expect(screen.getAllByText("files.read")).toHaveLength(1);
    expect(screen.getAllByText("bash.exec")).toHaveLength(1);
    expect(screen.queryByText(/Waiting for approval/)).not.toBeInTheDocument();
  });

  it("handles question.ask tool_end without tool_start and preserves pre-question history across a second park", async () => {
    const user = userEvent.setup();
    const capture = createMockWebSocketCapture();
    vi.stubGlobal("WebSocket", createMockWebSocket(capture));
    vi.stubGlobal("fetch", vi.fn(async () => jsonResponse({})));

    render(<ChatView />);
    await waitFor(() => expect(capture.onMessage).not.toBeNull());

    await user.type(screen.getByLabelText("Chat input"), "create report");
    await user.click(screen.getByRole("button", { name: "Send" }));
    const turnSID = (JSON.parse(capture.sentFrames[0]) as { sessionID: string }).sessionID;

    await dispatchFrameOrThrow(capture.onMessage, {
      type: "delta",
      delta: "Before choosing, I need your format preference.",
      sessionID: turnSID,
    });
    await dispatchFrameOrThrow(capture.onMessage, {
      type: "done",
      isParked: true,
      text: "Waiting for approval to run question.ask. Approve in the approvals inbox to continue.",
      toolActions: [
        {
          toolName: "question.ask",
          callID: "call-q-1",
          argumentsJSON: '{"question":"Format?","options":["PDF","CSV"]}',
          roundIndex: 0,
          result: null,
        },
      ],
      sessionID: turnSID,
    });

    await waitFor(() => {
      expect(screen.getByText("Before choosing, I need your format preference.")).toBeInTheDocument();
      expect(screen.getByText("question.ask")).toBeInTheDocument();
    });

    // question.ask resumes with direct tool_end (no tool_start).
    await dispatchFrameOrThrow(capture.onMessage, {
      type: "tool_end",
      toolName: "question.ask",
      callID: "call-q-1",
      roundIndex: 0,
      result: { toolCallID: "call-q-1", content: "PDF", isError: false },
      sessionID: turnSID,
    });

    await waitFor(() => {
      expect(screen.getByText("question.ask")).toBeInTheDocument();
      expect(screen.getByText("Done")).toBeInTheDocument();
      expect(screen.getByRole("button", { name: "Cancel turn" })).toBeInTheDocument();
    });

    // Parks a second time for a gated write.
    await dispatchFrameOrThrow(capture.onMessage, {
      type: "done",
      isParked: true,
      text: "Waiting for approval to run files.write. Approve in the approvals inbox to continue.",
      toolActions: [
        {
          toolName: "question.ask",
          callID: "call-q-1",
          argumentsJSON: '{"question":"Format?","options":["PDF","CSV"]}',
          roundIndex: 0,
          result: { toolCallID: "call-q-1", content: "PDF", isError: false },
        },
        {
          toolName: "files.write",
          callID: "call-w-1",
          argumentsJSON: '{"path":"report.pdf"}',
          roundIndex: 1,
          result: null,
        },
      ],
      sessionID: turnSID,
    });

    await waitFor(() => {
      expect(screen.getByText("files.write")).toBeInTheDocument();
    });
    expect(screen.getByText("Before choosing, I need your format preference.")).toBeInTheDocument();
    expect(screen.getAllByText("question.ask")).toHaveLength(1);
    expect(screen.getByText("Done")).toBeInTheDocument();
    expect(screen.getByText("Pending")).toBeInTheDocument();
  });

  it("preserves streamed text when delta and done arrive in the same tick", async () => {
    const user = userEvent.setup();
    const capture = createMockWebSocketCapture();
    vi.stubGlobal("WebSocket", createMockWebSocket(capture));
    vi.stubGlobal("fetch", vi.fn(async () => jsonResponse({})));

    render(<ChatView />);
    await waitFor(() => expect(capture.onMessage).not.toBeNull());

    await user.type(screen.getByLabelText("Chat input"), "quick answer");
    await user.click(screen.getByRole("button", { name: "Send" }));
    const turnSID = (JSON.parse(capture.sentFrames[0]) as { sessionID: string }).sessionID;

    await act(async () => {
      const handler = capture.onMessage;
      if (!handler) throw new Error("Expected onMessage handler");
      handler({
        data: JSON.stringify({
          type: "reasoning_delta",
          delta: "Fast thought.",
          sessionID: turnSID,
        }),
      } as MessageEvent);
      handler({
        data: JSON.stringify({
          type: "delta",
          delta: "Streamed reply in same tick.",
          sessionID: turnSID,
        }),
      } as MessageEvent);
      handler({
        data: JSON.stringify({
          type: "done",
          sessionID: turnSID,
          toolActions: [],
        }),
      } as MessageEvent);
    });

    await waitFor(() => {
      expect(screen.getByText("Streamed reply in same tick.")).toBeInTheDocument();
      expect(screen.getByText("Fast thought.")).toBeInTheDocument();
    });
  });

  it("activates live rendering when frames arrive while pending is false", async () => {
    const capture = createMockWebSocketCapture();
    const sessionA = "11111111-1111-4111-8111-111111111111";
    localStorage.setItem("rw_active_session_id", sessionA);
    vi.stubGlobal("WebSocket", createMockWebSocket(capture));
    vi.stubGlobal("fetch", vi.fn(async () => jsonResponse({})));

    render(<ChatView />);
    await waitFor(() => expect(capture.onMessage).not.toBeNull());

    await dispatchFrameOrThrow(capture.onMessage, {
      type: "delta",
      delta: "Resumed synthesis without prior approval_decided.",
      sessionID: sessionA,
    });

    await waitFor(() => {
      expect(
        screen.getByText("Resumed synthesis without prior approval_decided."),
      ).toBeInTheDocument();
      expect(screen.getByRole("button", { name: "Cancel turn" })).toBeInTheDocument();
    });
  });

  it("resets cancelledRef on approval_decided and when switching to a non-parked session", async () => {
    const user = userEvent.setup();
    const capture = createMockWebSocketCapture();
    const sessionA = "22222222-2222-4222-8222-222222222222";
    const sessionB = "33333333-3333-4333-8333-333333333333";
    const now = new Date().toISOString();
    localStorage.setItem("rw_active_session_id", sessionA);
    vi.stubGlobal("WebSocket", createMockWebSocket(capture));
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string) => {
        if (input === "/sessions") {
          return jsonResponse({
            sessions: [
              { id: sessionA, title: "Session A", messageCount: 0, createdAt: now, updatedAt: now, source: "chat" },
              { id: sessionB, title: "Session B", messageCount: 0, createdAt: now, updatedAt: now, source: "chat" },
            ],
            count: 2,
          });
        }
        if (typeof input === "string" && input.endsWith("/tool-actions")) {
          return jsonResponse({ sessionID: sessionA, actions: [], count: 0 });
        }
        if (typeof input === "string" && input.startsWith("/sessions/")) {
          return jsonResponse({ id: sessionA, title: "Session", messages: [], createdAt: now, updatedAt: now, source: "chat" });
        }
        return jsonResponse({});
      }),
    );

    render(<ChatView />);
    await waitFor(() => expect(capture.onMessage).not.toBeNull());

    await user.type(screen.getByLabelText("Chat input"), "first turn");
    await user.click(screen.getByRole("button", { name: "Send" }));
    await user.click(screen.getByRole("button", { name: "Cancel turn" }));

    // Approval resume in the same session clears cancelledRef.
    await dispatchFrameOrThrow(capture.onMessage, {
      type: "approval_decided",
      id: "appr-after-cancel",
      approved: true,
      sessionID: sessionA,
    });
    await dispatchFrameOrThrow(capture.onMessage, {
      type: "delta",
      delta: "Resumed after cancel.",
      sessionID: sessionA,
    });
    await dispatchFrameOrThrow(capture.onMessage, {
      type: "done",
      text: "Resumed after cancel.",
      sessionID: sessionA,
      toolActions: [],
    });

    await waitFor(() => {
      expect(screen.getByText("Resumed after cancel.")).toBeInTheDocument();
    });

    // Cancel again, then switch to Session B and ensure its frames render.
    await user.type(screen.getByLabelText("Chat input"), "second turn");
    await user.click(screen.getByRole("button", { name: "Send" }));
    await user.click(screen.getByRole("button", { name: "Cancel turn" }));

    const sessionBRow = (await screen.findByText("Session B")).closest(".session-item");
    if (!sessionBRow) throw new Error("Missing Session B row");
    await user.click(sessionBRow);

    await dispatchFrameOrThrow(capture.onMessage, {
      type: "delta",
      delta: "Session B live reply.",
      sessionID: sessionB,
    });
    await waitFor(() => {
      expect(screen.getByText("Session B live reply.")).toBeInTheDocument();
    });
  });

  it("preserves restored running session messages if GET /sessions/:id returns empty or 404", async () => {
    const user = userEvent.setup();
    const capture = createMockWebSocketCapture();
    const sessionA = "44444444-4444-4444-8444-444444444444";
    const now = new Date().toISOString();
    let failSessionFetch = false;
    localStorage.setItem("rw_active_session_id", sessionA);
    vi.stubGlobal("WebSocket", createMockWebSocket(capture));
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string) => {
        if (input === "/sessions") {
          return jsonResponse({
            sessions: [
              { id: sessionA, title: "Running A", messageCount: 1, createdAt: now, updatedAt: now, source: "chat" },
            ],
            count: 1,
          });
        }
        if (typeof input === "string" && input.endsWith("/tool-actions")) {
          return jsonResponse({ sessionID: sessionA, actions: [], count: 0 });
        }
        if (typeof input === "string" && input.startsWith(`/sessions/${sessionA}`)) {
          if (failSessionFetch) {
            return jsonResponse({ reason: "Not found" }, 404);
          }
          return jsonResponse({ id: sessionA, title: "Running A", messages: [], createdAt: now, updatedAt: now, source: "chat" });
        }
        return jsonResponse({});
      }),
    );

    render(<ChatView />);
    await waitFor(() => expect(capture.onMessage).not.toBeNull());

    await user.type(screen.getByLabelText("Chat input"), "keep my prompt");
    await user.click(screen.getByRole("button", { name: "Send" }));
    await dispatchFrameOrThrow(capture.onMessage, {
      type: "delta",
      delta: "Still streaming here.",
      sessionID: sessionA,
    });

    await waitFor(() => {
      expect(screen.getByText("keep my prompt")).toBeInTheDocument();
      expect(screen.getByText("Still streaming here.")).toBeInTheDocument();
    });

    await user.click(screen.getByRole("button", { name: "New session" }));
    failSessionFetch = true;
    const rowA = (await screen.findByText("Running A")).closest(".session-item");
    if (!rowA) throw new Error("Missing Running A row");
    await user.click(rowA);

    await waitFor(() => {
      expect(screen.getByText("keep my prompt")).toBeInTheDocument();
      expect(screen.getByText("Still streaming here.")).toBeInTheDocument();
    });
    expect(localStorage.getItem("rw_active_session_id")).toBe(sessionA);
  });

  it("backfills live turn and recovers settled approvals on WebSocket reconnect", async () => {
    const { capture, instances, CountingSocket } = makeCountingSocket();
    const sessionA = "55555555-5555-4555-8555-555555555555";
    const now = new Date().toISOString();
    localStorage.setItem("rw_active_session_id", sessionA);
    vi.stubGlobal("WebSocket", CountingSocket);

    let liveTurnPayload: Record<string, unknown> = {
      active: false,
      sessionID: sessionA,
      text: "",
      reasoning: "",
      toolActions: [],
      warnings: [],
    };
    let approvalsPayload: Array<Record<string, unknown>> = [];
    let historyMessages: Array<Record<string, unknown>> = [
      { id: "u1", role: "user", content: "start task", createdAt: now },
    ];
    let runsPayload: Array<Record<string, unknown>> = [
      { id: "r1", kind: "chat", status: "running", message: "start task", sessionID: sessionA, timestamp: now },
    ];

    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: string) => {
        if (input === "/sessions") {
          return jsonResponse({
            sessions: [{ id: sessionA, title: "Reconnect A", messageCount: historyMessages.length, createdAt: now, updatedAt: now, source: "chat" }],
            count: 1,
          });
        }
        if (typeof input === "string" && input.includes("/live-turn")) {
          return jsonResponse(liveTurnPayload);
        }
        if (typeof input === "string" && input.endsWith("/tool-actions")) {
          return jsonResponse({ sessionID: sessionA, actions: [], count: 0 });
        }
        if (typeof input === "string" && input.startsWith(`/sessions/${sessionA}`)) {
          return jsonResponse({ id: sessionA, title: "Reconnect A", messages: historyMessages, createdAt: now, updatedAt: now, source: "chat" });
        }
        if (typeof input === "string" && input.startsWith("/approvals")) {
          return jsonResponse({ approvals: approvalsPayload, count: approvalsPayload.length });
        }
        if (typeof input === "string" && input.startsWith("/runs")) {
          return jsonResponse({ runs: runsPayload, count: runsPayload.length });
        }
        return jsonResponse({});
      }),
    );

    const { result } = renderHook(() => useRunningRuns());
    render(<ChatView />);
    await waitFor(() => expect(capture.onMessage).not.toBeNull());
    await waitFor(() => expect(screen.getByText("start task")).toBeInTheDocument());

    // Simulate disconnect + reconnect while the turn is still live with missed deltas.
    liveTurnPayload = {
      active: true,
      sessionID: sessionA,
      text: "Missed text during drop.",
      reasoning: "Missed thought.",
      toolActions: [],
      warnings: [],
    };
    await act(async () => {
      for (const inst of instances) inst.close();
    });
    // Trigger reconnect immediately via retry button.
    await act(async () => {
      screen.getByTestId("chat-reconnect-retry").click();
    });

    await waitFor(() => {
      expect(screen.getByText("Missed text during drop.")).toBeInTheDocument();
      expect(screen.getByText("Missed thought.")).toBeInTheDocument();
      expect(screen.getByRole("button", { name: "Cancel turn" })).toBeInTheDocument();
    });

    // Now simulate disconnect + reconnect after the turn parked on a question while polled runs is still stale "running".
    liveTurnPayload = {
      active: false,
      sessionID: sessionA,
      text: "",
      reasoning: "",
      toolActions: [],
      warnings: [],
    };
    historyMessages = [
      { id: "u1", role: "user", content: "start task", createdAt: now },
      { id: "a1", role: "assistant", content: "Completed before parking question.", createdAt: now },
    ];
    approvalsPayload = [
      {
        id: "q-reconnect-1",
        toolName: "question.ask",
        description: "Choose environment",
        sessionID: sessionA,
        input: {
          toolName: "question.ask",
          callID: "call-q-rec",
          argumentsJSON: '{"question":"Which env?","options":["Staging","Prod"]}',
        },
      },
    ];
    runsPayload = [
      { id: "r1", kind: "chat", status: "running", message: "start task", sessionID: sessionA, timestamp: now },
    ];
    result.current.refresh();

    // Advance past the 2s live-turn startup grace.
    const futureSpy = vi.spyOn(Date, "now").mockReturnValue(Date.now() + 5_000);
    try {
      await act(async () => {
        for (const inst of instances) inst.close();
      });
      await act(async () => {
        screen.getByTestId("chat-reconnect-retry").click();
      });

      await waitFor(() => {
        expect(screen.getByText("Completed before parking question.")).toBeInTheDocument();
        expect(screen.getByText("Which env?")).toBeInTheDocument();
        expect(screen.getByRole("button", { name: "Send" })).toBeInTheDocument();
      });
    } finally {
      futureSpy.mockRestore();
    }
  });
});
