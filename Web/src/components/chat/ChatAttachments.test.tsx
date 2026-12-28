// Rune Weaver Dashboard — Tests for the chat composer's attach button, attachment chips, and upload-then-send flow.

import { createRef } from "react";
import { act, render, renderHook, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { DEFAULT_CHAT_SETTINGS } from "../../chatSettings";
import ChatInputBar from "./ChatInputBar";
import {
  formatBytes,
  mediaReferenceFromUpload,
  validateAttachmentSelection,
} from "./chatHelpers";
import { useChatActions } from "./useChatActions";
import type { PendingAttachment } from "./chatTypes";
import { resetSharedSocket } from "../../hooks/useSharedWebSocket";
import { resetSharedRunsForTesting } from "../../hooks/useRunningRuns";
import { resetPersonaSignalsForTesting } from "../PersonaAvatar";
import { jsonResponse } from "../../test-utils/http";
import {
  createMockWebSocket,
  createMockWebSocketCapture,
} from "../../test-utils/mockWebSocket";
import ChatView from "../ChatView";

const ACCEPT_LIST =
  ".png,.jpg,.jpeg,.webp,.gif,.heic,.heif,.pdf,.txt,.md,.markdown,.csv,.json,.log,.html,.rtf,.swift,.ts,.tsx,.js,.jsx,.py,.go,.rs,.css,.xml,.yaml,.yml,.toml,.sh,.sql";

function makeBarProps(overrides: Partial<Parameters<typeof ChatInputBar>[0]> = {}) {
  return {
    textareaRef: createRef<HTMLTextAreaElement>(),
    chatSettings: DEFAULT_CHAT_SETTINGS,
    pending: false,
    input: "",
    onInputChange: vi.fn(),
    onKeyDown: vi.fn(),
    onCancel: vi.fn(),
    onSteer: vi.fn(),
    onSend: vi.fn(),
    sessionID: "12345678-0000-0000-0000-000000000000",
    ...overrides,
  };
}

function makeAttachment(name: string, size = 8, previewUrl: string | null = null): PendingAttachment {
  const file = new File([new Uint8Array(size)], name);
  return { file, previewUrl };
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

describe("chat attachments", () => {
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

  it("renders the + button and a hidden multi-file input with the exact accept list", () => {
    render(<ChatInputBar {...makeBarProps()} />);
    const input = screen.getByLabelText("Attach files");
    expect(input).toHaveAttribute("type", "file");
    expect(input).toHaveAttribute("accept", ACCEPT_LIST);
    expect(input).toHaveAttribute("multiple");
    const trigger = screen.getByTitle("Attach files");
    expect(trigger).toHaveClass("chat-attach-btn");
    expect(trigger.querySelector('input[type="file"]')).toBe(input);
    expect(trigger).toHaveTextContent("+");
  });

  it("disables the attach input while a turn is pending (composer)", () => {
    render(<ChatInputBar {...makeBarProps({ pending: true, input: "steer" })} />);
    expect(screen.getByLabelText("Attach files")).toBeDisabled();
  });

  it("rejects a fifth attachment with the exact count error and adds nothing", () => {
    const existing = [
      makeAttachment("one.png"),
      makeAttachment("two.png"),
      makeAttachment("three.png"),
      makeAttachment("four.png"),
    ];
    const incoming = [makeAttachment("five.png").file, makeAttachment("six.png").file];
    const result = validateAttachmentSelection(existing, incoming);
    expect(result.accepted).toEqual([]);
    expect(result.error).toBe("Only the first 4 files can be attached.");
  });

  it("rejects oversize images, PDFs, and text files with the exact per-kind errors", () => {
    const image = validateAttachmentSelection(
      [],
      [makeAttachment("big.png", 10 * 1024 * 1024 + 1).file],
    );
    expect(image.accepted).toEqual([]);
    expect(image.error).toBe("big.png is too large: images are limited to 10 MiB.");

    const pdf = validateAttachmentSelection(
      [],
      [makeAttachment("big.pdf", 25 * 1024 * 1024 + 1).file],
    );
    expect(pdf.accepted).toEqual([]);
    expect(pdf.error).toBe("big.pdf is too large: PDFs are limited to 25 MiB.");

    const text = validateAttachmentSelection(
      [],
      [makeAttachment("big.txt", 1024 * 1024 + 1).file],
    );
    expect(text.accepted).toEqual([]);
    expect(text.error).toBe("big.txt is too large: text files are limited to 1 MiB.");
  });

  it("keeps the valid files of a mixed selection and reports the rejected one", () => {
    const result = validateAttachmentSelection([], [
      makeAttachment("small.png", 8).file,
      makeAttachment("big.pdf", 25 * 1024 * 1024 + 1).file,
    ]);
    expect(result.accepted.map((entry) => entry.file.name)).toEqual(["small.png"]);
    expect(result.error).toBe("big.pdf is too large: PDFs are limited to 25 MiB.");

    // Two 20 MiB PDFs are each under the per-kind cap but break the 32 MiB total.
    const total = validateAttachmentSelection(
      [makeAttachment("first.pdf", 20 * 1024 * 1024)],
      [makeAttachment("second.pdf", 20 * 1024 * 1024).file],
    );
    expect(total.accepted).toEqual([]);
    expect(total.error).toBe("Attachments exceed the 32 MiB total limit.");
  });

  it("renders chips with a thumbnail or kind prefix, size, and a remove control", async () => {
    const user = userEvent.setup();
    const onAttachmentsChange = vi.fn();
    const attachments = [
      makeAttachment("photo.png", 4096, "blob:preview-photo"),
      makeAttachment("report.pdf", 2048),
      makeAttachment("notes.txt", 12),
    ];
    render(
      <ChatInputBar
        {...makeBarProps({ input: "hi", attachments, onAttachmentsChange })}
      />,
    );

    const thumb = screen.getByAltText("photo.png");
    expect(thumb).toHaveAttribute("src", "blob:preview-photo");
    expect(screen.getByText("PDF")).toBeInTheDocument();
    expect(screen.getByText("TXT")).toBeInTheDocument();
    expect(screen.getByText("4.0 KiB")).toBeInTheDocument();
    expect(formatBytes(512)).toBe("512 B");
    expect(formatBytes(25 * 1024 * 1024)).toBe("25.0 MiB");

    await user.click(screen.getByRole("button", { name: "Remove report.pdf" }));
    expect(onAttachmentsChange).toHaveBeenCalledTimes(1);
    const [next, error] = onAttachmentsChange.mock.calls[0] as [
      PendingAttachment[],
      string | null,
    ];
    expect(next.map((entry) => entry.file.name)).toEqual(["photo.png", "notes.txt"]);
    expect(error).toBeNull();
  });

  it("revokes the preview URL when a chip is removed", async () => {
    const user = userEvent.setup();
    const revokeSpy = vi.spyOn(URL, "revokeObjectURL").mockImplementation(() => {});
    const onAttachmentsChange = vi.fn();
    const attachments = [makeAttachment("photo.png", 4096, "blob:preview-photo")];
    render(
      <ChatInputBar
        {...makeBarProps({ input: "hi", attachments, onAttachmentsChange })}
      />,
    );
    await user.click(screen.getByRole("button", { name: "Remove photo.png" }));
    expect(revokeSpy).toHaveBeenCalledWith("blob:preview-photo");
    expect(onAttachmentsChange).toHaveBeenCalledWith([], null);
  });

  it("shows the attachment error as an alert when given one", () => {
    render(
      <ChatInputBar
        {...makeBarProps({ attachmentError: "Only the first 4 files can be attached." })}
      />,
    );
    const alert = screen.getByRole("alert");
    expect(alert).toHaveClass("chat-attach-error");
    expect(alert).toHaveTextContent("Only the first 4 files can be attached.");
  });

  it("enables Send for an attachment-only message", () => {
    render(
      <ChatInputBar
        {...makeBarProps({
          input: "",
          attachments: [makeAttachment("photo.png")],
        })}
      />,
    );
    expect(screen.getByRole("button", { name: "Send" })).not.toBeDisabled();
  });

  it("keeps Send disabled when there is neither text nor an attachment", () => {
    render(<ChatInputBar {...makeBarProps({ input: "   ", attachments: [] })} />);
    expect(screen.getByRole("button", { name: "Send" })).toBeDisabled();
  });

  it("maps an upload response onto the persisted reference shape", () => {
    const reference = mediaReferenceFromUpload({
      mediaID: "11111111-1111-1111-1111-111111111111",
      kind: "textFile",
      fileName: "notes.txt",
      mimeType: "text/plain",
      byteCount: 12,
    });
    expect(reference).toEqual({
      id: "11111111-1111-1111-1111-111111111111",
      kind: "textFile",
      fileName: "notes.txt",
      mimeType: "text/plain",
      byteCount: 12,
      source: "chatAttachment",
    });
  });

  it("uploads before sending and includes mediaIDs on the WS frame", async () => {
    const user = userEvent.setup();
    const capture = createMockWebSocketCapture();
    vi.stubGlobal("WebSocket", createMockWebSocket(capture));
    const uploadBodies: Array<{ fileName: string; dataBase64: string }> = [];
    vi.stubGlobal(
      "fetch",
      vi.fn(async (url: string, init?: RequestInit) => {
        if (url === "/media/uploads") {
          const body = JSON.parse(String(init?.body ?? "{}")) as {
            fileName: string;
            dataBase64: string;
          };
          uploadBodies.push(body);
          const isPdf = body.fileName.endsWith(".pdf");
          return new Response(
            JSON.stringify({
              mediaID: `00000000-0000-0000-0000-00000000000${uploadBodies.length}`,
              kind: isPdf ? "pdf" : "image",
              fileName: body.fileName,
              mimeType: isPdf ? "application/pdf" : "image/png",
              byteCount: 3,
            }),
            { status: 200, headers: { "Content-Type": "application/json" } },
          );
        }
        return new Response(JSON.stringify({}), {
          status: 200,
          headers: { "Content-Type": "application/json" },
        });
      }),
    );
    render(<ChatView />);
    await waitFor(() => {
      expect(capture.onMessage).not.toBeNull();
    });

    await user.upload(screen.getByLabelText("Attach files"), [
      new File([new Uint8Array([1, 2, 3])], "shot.png", { type: "image/png" }),
      new File([new Uint8Array([4, 5, 6])], "doc.pdf", { type: "application/pdf" }),
    ]);
    await user.type(screen.getByLabelText("Chat input"), "see attached");
    await user.click(screen.getByRole("button", { name: "Send" }));

    await waitFor(() => {
      expect(capture.sentFrames).toHaveLength(1);
    });
    expect(uploadBodies.map((entry) => entry.fileName)).toEqual(["shot.png", "doc.pdf"]);
    expect(uploadBodies[0].dataBase64).toBe("AQID");
    const frame = JSON.parse(capture.sentFrames[0]) as {
      text: string;
      mediaIDs?: string[];
    };
    expect(frame.text).toBe("see attached");
    expect(frame.mediaIDs).toEqual([
      "00000000-0000-0000-0000-000000000001",
      "00000000-0000-0000-0000-000000000002",
    ]);
    await waitFor(() => {
      expect(screen.queryByText("shot.png")).not.toBeInTheDocument();
    });
  });

  it("supports an attachment-only send with an optimistic bubble carrying refs", async () => {
    const user = userEvent.setup();
    const capture = createMockWebSocketCapture();
    vi.stubGlobal("WebSocket", createMockWebSocket(capture));
    vi.stubGlobal(
      "fetch",
      vi.fn(async (url: string) => {
        if (url === "/media/uploads") {
          return new Response(
            JSON.stringify({
              mediaID: "aaaaaaaa-0000-0000-0000-000000000001",
              kind: "image",
              fileName: "shot.png",
              mimeType: "image/png",
              byteCount: 3,
            }),
            { status: 200, headers: { "Content-Type": "application/json" } },
          );
        }
        return new Response(JSON.stringify({}), {
          status: 200,
          headers: { "Content-Type": "application/json" },
        });
      }),
    );
    render(<ChatView />);
    await waitFor(() => {
      expect(capture.onMessage).not.toBeNull();
    });

    await user.upload(
      screen.getByLabelText("Attach files"),
      new File([new Uint8Array([1, 2, 3])], "shot.png", { type: "image/png" }),
    );
    const send = screen.getByRole("button", { name: "Send" });
    expect(send).not.toBeDisabled();
    await user.click(send);

    await waitFor(() => {
      expect(capture.sentFrames).toHaveLength(1);
    });
    const frame = JSON.parse(capture.sentFrames[0]) as { text: string; mediaIDs?: string[] };
    expect(frame.text).toBe("");
    expect(frame.mediaIDs).toEqual(["aaaaaaaa-0000-0000-0000-000000000001"]);
  });

  it("aborts a failed upload before the optimistic bubble, while a REST 413 restores the chips", async () => {
    const setError = vi.fn();
    const setPending = vi.fn();
    const setMessages = vi.fn();
    const setInput = vi.fn();
    const setAttachments = vi.fn();
    const attachment = makeAttachment("broken.png", 16);
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => {
        throw new Error("upload exploded");
      }),
    );
    const { result } = renderHook(() =>
      useChatActions(
        makeActionOptions({
          input: "hello",
          setInput,
          attachments: [attachment],
          setAttachments,
          setMessages,
          setError,
          setPending,
        }),
      ),
    );

    await act(async () => {
      await result.current.send();
    });

    expect(setError).toHaveBeenLastCalledWith("upload exploded");
    expect(setMessages).not.toHaveBeenCalled();
    expect(setAttachments).not.toHaveBeenCalled();
    expect(setPending).toHaveBeenLastCalledWith(false);

    // A REST 413 refusal restores the uploaded chips next to the text.
    const retryAttachment: PendingAttachment = {
      ...attachment,
      uploaded: {
        id: "bbbbbbbb-0000-0000-0000-000000000001",
        kind: "image",
        fileName: "done.png",
        mimeType: "image/png",
        byteCount: 3,
        source: "chatAttachment",
      },
    };
    setError.mockClear();
    setMessages.mockClear();
    setPending.mockClear();
    setAttachments.mockClear();
    setInput.mockClear();
    vi.stubGlobal(
      "fetch",
      vi.fn(async (url: string) => {
        if (url === "/chat") {
          return new Response(
            JSON.stringify({ reason: "text exceeds 100 characters" }),
            { status: 413, headers: { "Content-Type": "application/json" } },
          );
        }
        return new Response(JSON.stringify({}), {
          status: 200,
          headers: { "Content-Type": "application/json" },
        });
      }),
    );
    const restHook = renderHook(() =>
      useChatActions(
        makeActionOptions({
          input: "hello",
          setInput,
          attachments: [retryAttachment],
          setAttachments,
          setMessages,
          setError,
          setPending,
          isOpen: () => false,
        }),
      ),
    );
    await act(async () => {
      await restHook.result.current.send();
    });
    expect(setAttachments).toHaveBeenLastCalledWith([retryAttachment]);
    expect(setInput).toHaveBeenCalledWith(expect.any(Function));
  });

  it("upload-then-sends attached files with mediaIDs and an optimistic bubble", async () => {
    const user = userEvent.setup();
    const capture = createMockWebSocketCapture();
    vi.stubGlobal("WebSocket", createMockWebSocket(capture));
    const uploaded: Array<{ fileName: string; dataBase64: string }> = [];
    const fetchMock = vi.fn(async (url: string, init?: RequestInit) => {
      if (url === "/media/uploads") {
        const body = JSON.parse(String(init?.body ?? "{}")) as {
          fileName: string;
          dataBase64: string;
        };
        uploaded.push(body);
        const id = `media-${uploaded.length}`;
        const kind = body.fileName.toLowerCase().endsWith(".pdf") ? "pdf" : "image";
        return jsonResponse({
          mediaID: id,
          kind,
          fileName: body.fileName,
          mimeType: kind === "pdf" ? "application/pdf" : "image/png",
          byteCount: body.dataBase64.length,
        });
      }
      return jsonResponse({});
    });
    vi.stubGlobal("fetch", fetchMock);
    render(<ChatView />);
    await waitFor(() => {
      expect(capture.onMessage).not.toBeNull();
    });

    const fileInput = screen.getByLabelText("Attach files");
    await user.upload(fileInput, [
      new File([new Uint8Array([1, 2, 3])], "shot.png", { type: "image/png" }),
      new File([new Uint8Array([4, 5, 6])], "doc.pdf", { type: "application/pdf" }),
    ]);
    expect(screen.getByText("shot.png")).toBeInTheDocument();
    expect(screen.getByText("doc.pdf")).toBeInTheDocument();

    await user.type(screen.getByLabelText("Chat input"), "see attachments");
    await user.click(screen.getByRole("button", { name: "Send" }));

    await waitFor(() => {
      expect(capture.sentFrames.length).toBe(1);
    });
    expect(uploaded.map((entry) => entry.fileName)).toEqual(["shot.png", "doc.pdf"]);
    const frame = JSON.parse(capture.sentFrames[0]) as {
      text: string;
      mediaIDs?: string[];
    };
    expect(frame.text).toBe("see attachments");
    expect(frame.mediaIDs).toEqual(["media-1", "media-2"]);
    await waitFor(() => {
      expect(screen.queryByText("shot.png")).not.toBeInTheDocument();
    });
  });

  it("keeps the composer after a failed attachment upload", async () => {
    const user = userEvent.setup();
    const capture = createMockWebSocketCapture();
    vi.stubGlobal("WebSocket", createMockWebSocket(capture));
    let releaseUpload: (() => void) | undefined;
    const uploadGate = new Promise<void>((resolve) => {
      releaseUpload = resolve;
    });
    let rejectUpload: ((error: Error) => void) | undefined;
    const uploadFailure = new Promise<never>((_, reject) => {
      rejectUpload = reject;
    });
    const fetchMock = vi.fn(async (url: string) => {
      if (url === "/media/uploads") {
        await uploadGate;
        return uploadFailure;
      }
      return jsonResponse({});
    });
    vi.stubGlobal("fetch", fetchMock);
    render(<ChatView />);
    await waitFor(() => {
      expect(capture.onMessage).not.toBeNull();
    });

    await user.upload(
      screen.getByLabelText("Attach files"),
      new File([new Uint8Array([1, 2, 3])], "broken.png", { type: "image/png" }),
    );
    await user.type(screen.getByLabelText("Chat input"), "please look");
    await user.click(screen.getByRole("button", { name: "Send" }));
    releaseUpload?.();
    rejectUpload?.(new Error("image bytes could not be decoded as an image"));

    await waitFor(() => {
      expect(screen.getByText(/could not be decoded/i)).toBeInTheDocument();
    });
    expect(capture.sentFrames).toHaveLength(0);
    expect(screen.getByText("broken.png")).toBeInTheDocument();
    expect(screen.getByLabelText("Chat input")).toHaveValue("please look");
    expect(screen.getByRole("button", { name: "Send" })).toBeInTheDocument();
  });

  it("disables attachment picking while a turn is pending", async () => {
    const user = userEvent.setup();
    let resolvePost: ((value: Response) => void) | undefined;
    const pendingPromise = new Promise<Response>((resolve) => {
      resolvePost = resolve;
    });
    vi.stubGlobal(
      "fetch",
      vi.fn(async (url: string) => {
        if (url === "/chat") return pendingPromise;
        return jsonResponse({});
      }),
    );
    render(<ChatView />);
    const attachInput = screen.getByLabelText("Attach files");
    expect(attachInput).not.toBeDisabled();

    await user.type(screen.getByLabelText("Chat input"), "start long query");
    await user.click(screen.getByRole("button", { name: "Send" }));

    await screen.findByRole("button", { name: "Cancel turn" });
    expect(screen.getByLabelText("Attach files")).toBeDisabled();

    await act(async () => {
      resolvePost?.(
        jsonResponse({ text: "done", sessionID: "s1", toolActions: [] }),
      );
    });
    await waitFor(() => {
      expect(screen.getByRole("button", { name: "Send" })).toBeInTheDocument();
    });
  });
});
