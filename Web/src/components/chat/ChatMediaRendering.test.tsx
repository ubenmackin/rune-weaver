// Rune Weaver Dashboard — Tests for inline chat media rendering across history reloads, live done frames, and REST fallbacks.

import { createRef } from "react";
import { act, fireEvent, render, renderHook, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { DEFAULT_CHAT_SETTINGS } from "../../chatSettings";
import { jsonResponse } from "../../test-utils/http";
import {
  createMockWebSocket,
  createMockWebSocketCapture,
  dispatchFrameOrThrow,
  resetSharedSocket,
} from "../../test-utils/mockWebSocket";
import { resetSharedRunsForTesting } from "../../hooks/useRunningRuns";
import { resetPersonaSignalsForTesting } from "../PersonaAvatar";
import type { MediaReferenceDTO } from "../../api";
import ChatMessageList from "./ChatMessageList";
import { reconstructMessages } from "./chatTimeline";
import type { MessageItem } from "./chatTypes";
import { useChatActions } from "./useChatActions";
import ChatView from "../ChatView";

function mediaRef(overrides: Partial<MediaReferenceDTO> = {}): MediaReferenceDTO {
  return {
    id: "11111111-1111-1111-1111-111111111111",
    kind: "image",
    fileName: "shot.png",
    mimeType: "image/png",
    byteCount: 3,
    source: "chatAttachment",
    ...overrides,
  };
}

function makeListProps(
  overrides: Partial<Parameters<typeof ChatMessageList>[0]> = {},
): Parameters<typeof ChatMessageList>[0] {
  return {
    messages: [],
    pending: false,
    inFlightTurn: null,
    chatSettings: DEFAULT_CHAT_SETTINGS,
    writeReviewOwners: new Map(),
    writeReviewStates: null,
    toolProgressByCallID: new Map(),
    cancellingToolCallIDs: new Set(),
    copiedMessageId: null,
    handleCopyMessage: vi.fn(async () => {}),
    handleCancelTool: vi.fn(),
    messageListRef: createRef<HTMLDivElement>(),
    onScroll: vi.fn(),
    onWheel: vi.fn(),
    onTouchStart: vi.fn(),
    onTouchMove: vi.fn(),
    error: null,
    trimmedLiveFlights: [],
    onDismissTrimmedFlights: vi.fn(),
    turnWarnings: [],
    onDismissWarnings: vi.fn(),
    sessionApprovals: [],
    decidingApprovalIDs: new Set(),
    onDecideApproval: vi.fn(),
    onRespondQuestion: vi.fn(),
    ...overrides,
  };
}

function makeActionOptions(
  overrides: Partial<Parameters<typeof useChatActions>[0]> = {},
): Parameters<typeof useChatActions>[0] {
  return {
    input: "hello",
    setInput: vi.fn(),
    attachments: [],
    setAttachments: vi.fn(),
    pending: false,
    setPending: vi.fn(),
    sessionID: "12345678-0000-0000-0000-000000000000",
    setSessionID: vi.fn(),
    messages: [],
    setMessages: vi.fn(),
    inFlightTurnRef: { current: null },
    setInFlightTurn: vi.fn(),
    setError: vi.fn(),
    setTurnWarnings: vi.fn(),
    setActiveModel: vi.fn(),
    setContextLimit: vi.fn(),
    setLastTurnTokens: vi.fn(),
    setSessionTokens: vi.fn(),
    setContextTokens: vi.fn(),
    setCancellingToolCallIDs: vi.fn(),
    clearAllToolProgress: vi.fn(),
    forgetToolCall: vi.fn(),
    armTurnTimeout: vi.fn(),
    clearTurnTimeout: vi.fn(),
    refreshApprovals: vi.fn(),
    reconcileReconnecting: vi.fn(),
    setSessionRefreshKey: vi.fn(),
    isOpen: () => true,
    sendMessage: vi.fn(() => true),
    markBackgroundRunning: vi.fn(),
    sessionIDRef: { current: "12345678-0000-0000-0000-000000000000" },
    turnSessionIDRef: { current: null },
    cancelledRef: { current: false },
    knownDraftIDRef: { current: null },
    pendingRef: { current: false },
    isFirstMessageRef: { current: false },
    latestPromptRef: { current: "" },
    pendingSteerRef: { current: [] },
    pendingNormalRef: { current: null },
    lastSteerTimestampRef: { current: 0 },
    sessionTokensRef: { current: 0 },
    sessionBaseRef: { current: 0 },
    activeTurnStartMsRef: { current: null },
    inputHistoryRef: { current: [] },
    historyIndexRef: { current: -1 },
    draftRef: { current: "" },
    textareaRef: { current: null },
    userHasScrolledUpRef: { current: false },
    parkedFlightsRef: { current: new Map() },
    ...overrides,
  };
}

describe("chat media rendering", () => {
  beforeEach(() => {
    vi.unstubAllGlobals();
    resetSharedSocket();
    resetSharedRunsForTesting();
    resetPersonaSignalsForTesting();
    localStorage.clear();
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  it("renders user media above the text with inline images, PDF links, and text links", () => {
    const { container } = render(
      <ChatMessageList
        {...makeListProps({
          messages: [
            {
              id: "u1",
              role: "user",
              text: "see attached",
              media: [
                mediaRef({ id: "m-img", fileName: "shot.png" }),
                mediaRef({
                  id: "m-pdf",
                  kind: "pdf",
                  fileName: "report.pdf",
                  mimeType: "application/pdf",
                }),
                mediaRef({
                  id: "m-txt",
                  kind: "textFile",
                  fileName: "notes.txt",
                  mimeType: "text/plain",
                }),
              ],
            },
          ],
        })}
      />,
    );

    const img = screen.getByAltText("shot.png");
    expect(img).toHaveAttribute("src", "/media/m-img");
    expect(img).toHaveClass("chat-media-img");
    expect(img).toHaveAttribute("loading", "lazy");

    const pdfLink = screen.getByText("PDF · report.pdf");
    expect(pdfLink).toHaveClass("chat-media-file");
    expect(pdfLink).toHaveAttribute("href", "/media/m-pdf");
    expect(pdfLink).toHaveAttribute("target", "_blank");
    expect(pdfLink).toHaveAttribute("rel", "noreferrer");

    const txtLink = screen.getByText("TXT · notes.txt");
    expect(txtLink).toHaveClass("chat-media-file");
    expect(txtLink).toHaveAttribute("href", "/media/m-txt");

    // Attachments sit above the user's text inside the same bubble.
    const text = screen.getByText("see attached");
    expect(
      img.compareDocumentPosition(text) & Node.DOCUMENT_POSITION_FOLLOWING,
    ).toBeTruthy();
    expect(container.querySelector(".message.user")).not.toBeNull();
  });

  it("renders assistant media below the message text", () => {
    render(
      <ChatMessageList
        {...makeListProps({
          messages: [
            {
              id: "a1",
              role: "assistant",
              text: "Here is your image",
              media: [mediaRef({ id: "m-gen", fileName: "generated.png" })],
              completedAt: 1700000000000,
            },
          ],
        })}
      />,
    );

    const img = screen.getByAltText("generated.png");
    expect(img).toHaveAttribute("src", "/media/m-gen");
    const text = screen.getByText("Here is your image");
    expect(
      text.compareDocumentPosition(img) & Node.DOCUMENT_POSITION_FOLLOWING,
    ).toBeTruthy();
  });

  it("carries media through history conversion into both bubbles", () => {
    const items = reconstructMessages([
      {
        id: "u1",
        role: "user",
        content: "see attached",
        media: [mediaRef({ id: "m-img", fileName: "shot.png" })],
      },
      {
        id: "a1",
        role: "assistant",
        content: "Here it is",
        media: [mediaRef({ id: "m-gen", fileName: "generated.png" })],
      },
    ]);
    expect(items).toHaveLength(2);
    expect(items[0].role).toBe("user");
    expect(items[0].media?.map((ref) => ref.id)).toEqual(["m-img"]);
    expect(items[1].role).toBe("assistant");
    expect(items[1].media?.map((ref) => ref.id)).toEqual(["m-gen"]);

    // An attachment-only row survives the transcript filter so the bubble renders.
    const mediaOnly = reconstructMessages([
      { id: "u2", role: "user", content: "", media: [mediaRef({ id: "m-only" })] },
    ]);
    expect(mediaOnly).toHaveLength(1);
    expect(mediaOnly[0].media?.[0].id).toBe("m-only");
  });

  it("renders assistant media from a live done frame without a reload", async () => {
    const user = userEvent.setup();
    const capture = createMockWebSocketCapture();
    vi.stubGlobal("WebSocket", createMockWebSocket(capture));
    vi.stubGlobal("fetch", vi.fn(async () => jsonResponse({})));
    render(<ChatView />);
    await waitFor(() => {
      expect(capture.onMessage).not.toBeNull();
    });

    await user.type(screen.getByLabelText("Chat input"), "make an image");
    await user.click(screen.getByRole("button", { name: "Send" }));
    await waitFor(() => {
      expect(capture.sentFrames).toHaveLength(1);
    });
    const turnSID = (JSON.parse(capture.sentFrames[0]) as { sessionID?: string })
      .sessionID;

    await dispatchFrameOrThrow(capture.onMessage, {
      type: "done",
      text: "Here is your image.",
      sessionID: turnSID,
      toolActions: [],
      media: [mediaRef({ id: "m-live", fileName: "generated.png" }), { id: "m-bad" }],
    });

    await waitFor(() => {
      expect(screen.getByRole("button", { name: "Send" })).toBeInTheDocument();
    });
    const img = screen.getByAltText("generated.png");
    expect(img).toHaveAttribute("src", "/media/m-live");
    // The malformed entry (missing kind and fileName) is dropped, leaving one image.
    const rendered = document.querySelectorAll("img.chat-media-img");
    expect(rendered).toHaveLength(1);
    expect(screen.queryByText(/attachment unavailable/)).not.toBeInTheDocument();
  });

  it("attaches parsed media to the REST fallback assistant message", async () => {
    const setMessages = vi.fn();
    vi.stubGlobal(
      "fetch",
      vi.fn(async () =>
        jsonResponse({
          text: "Here it is",
          sessionID: "12345678-0000-0000-0000-000000000000",
          toolActions: [],
          media: [mediaRef({ id: "m-rest", fileName: "out.png" }), { id: "m-bad" }],
        }),
      ),
    );
    const { result } = renderHook(() =>
      useChatActions(
        makeActionOptions({
          input: "hello",
          setMessages,
          isOpen: () => false,
        }),
      ),
    );

    await act(async () => {
      await result.current.send();
    });

    expect(setMessages).toHaveBeenCalledTimes(2);
    const appendAssistant = setMessages.mock.calls[1][0] as (
      prev: MessageItem[],
    ) => MessageItem[];
    const next = appendAssistant([]);
    expect(next).toHaveLength(1);
    expect(next[0].role).toBe("assistant");
    expect(next[0].text).toBe("Here it is");
    expect(next[0].media?.map((ref) => ref.id)).toEqual(["m-rest"]);
  });

  it("renders the unavailable placeholder when an image fails to load", () => {
    render(
      <ChatMessageList
        {...makeListProps({
          messages: [
            {
              id: "a2",
              role: "assistant",
              text: "pic",
              media: [mediaRef({ id: "m-404", fileName: "gone.png" })],
            },
          ],
        })}
      />,
    );

    const img = screen.getByAltText("gone.png");
    fireEvent.error(img);
    const missing = screen.getByText("[attachment unavailable: gone.png]");
    expect(missing).toHaveClass("chat-media-missing");
    expect(screen.queryByAltText("gone.png")).not.toBeInTheDocument();
  });
});
