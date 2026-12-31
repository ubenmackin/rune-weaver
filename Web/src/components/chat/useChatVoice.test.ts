// Rune Weaver Dashboard — Unit tests for useChatVoice session matching, warm-up state, and unlock.

import { act, renderHook } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { VoiceSynthesizeResult } from "../../api";
import { DEFAULT_CHAT_SETTINGS } from "../../chatSettings";
import type { WSVoiceAudioChunkFrame } from "../../hooks/useSharedWebSocket";
import { useChatVoice } from "./useChatVoice";

const synthesizeVoiceSpeechMock = vi.fn<
  (request: { text: string; sanitizeMarkdown?: boolean }, signal?: AbortSignal) => Promise<VoiceSynthesizeResult>
>();

vi.mock("../../api", async () => {
  const actual = await vi.importActual<typeof import("../../api")>("../../api");
  return {
    ...actual,
    synthesizeVoiceSpeech: (
      request: { text: string; sanitizeMarkdown?: boolean },
      signal?: AbortSignal,
    ) => synthesizeVoiceSpeechMock(request, signal),
  };
});

interface FakeAudioInstance {
  src: string;
  preload: string;
  onended: (() => void) | null;
  onerror: (() => void) | null;
  play: ReturnType<typeof vi.fn>;
  pause: ReturnType<typeof vi.fn>;
}

describe("useChatVoice", () => {
  let prevAudio: unknown;
  let prevAudioCtx: unknown;
  let prevCreateURL: typeof URL.createObjectURL;
  let prevRevokeURL: typeof URL.revokeObjectURL;
  let audioInstances: FakeAudioInstance[];
  let urlCounter: number;

  beforeEach(() => {
    synthesizeVoiceSpeechMock.mockReset();
    audioInstances = [];
    urlCounter = 0;
    prevAudio = (globalThis as { Audio?: unknown }).Audio;
    prevAudioCtx = (globalThis as { AudioContext?: unknown }).AudioContext;
    prevCreateURL = URL.createObjectURL;
    prevRevokeURL = URL.revokeObjectURL;

    (globalThis as { AudioContext?: unknown }).AudioContext = undefined;
    (globalThis as { Audio?: unknown }).Audio = class {
      src = "";
      preload = "";
      onended: (() => void) | null = null;
      onerror: (() => void) | null = null;
      play = vi.fn(async () => {});
      pause = vi.fn();
      constructor() {
        audioInstances.push(this);
      }
    };
    URL.createObjectURL = vi.fn(() => `blob:voice-test-${++urlCounter}`);
    URL.revokeObjectURL = vi.fn();
  });

  afterEach(() => {
    (globalThis as { Audio?: unknown }).Audio = prevAudio;
    (globalThis as { AudioContext?: unknown }).AudioContext = prevAudioCtx;
    URL.createObjectURL = prevCreateURL;
    URL.revokeObjectURL = prevRevokeURL;
  });

  function setupHook(sessionID = "d7a36a8d-0000-0000-0000-000000000001") {
    const sessionIDRef = { current: sessionID };
    const sendWSMessage = vi.fn(() => true);
    const updateChatSettings = vi.fn();
    const hook = renderHook(() =>
      useChatVoice({
        sessionIDRef,
        pending: false,
        inFlightText: "",
        sessionApprovals: [],
        chatSettings: { ...DEFAULT_CHAT_SETTINGS, autoSpeakReplies: true },
        updateChatSettings,
        setInput: vi.fn(),
        sendPrompt: vi.fn(async () => {}),
        cancelTurn: vi.fn(async () => {}),
        sendWSMessage,
      }),
    );
    return { ...hook, sessionIDRef, sendWSMessage, updateChatSettings };
  }

  it("matches voice_audio_chunk sessionID case-insensitively and ignores other sessions", async () => {
    const { result } = setupHook("d7a36a8d-0000-0000-0000-000000000001");

    const otherFrame: WSVoiceAudioChunkFrame = {
      type: "voice_audio_chunk",
      sessionID: "99999999-0000-0000-0000-000000000002",
      turnID: "turn-other",
      sequence: 0,
      mimeType: "audio/wav",
      audioBase64: btoa("RIFF"),
      textPreview: "Ignore me",
      isFinal: true,
      provider: "kokoro",
    };

    act(() => {
      expect(result.current.handleVoiceWSFrame(otherFrame)).toBe(true);
    });
    await act(async () => {
      await new Promise((r) => setTimeout(r, 10));
    });
    expect(audioInstances).toHaveLength(0);

    const matchingUpperFrame: WSVoiceAudioChunkFrame = {
      type: "voice_audio_chunk",
      sessionID: "D7A36A8D-0000-0000-0000-000000000001",
      turnID: "turn-1",
      sequence: 0,
      mimeType: "audio/wav",
      audioBase64: btoa("RIFF"),
      textPreview: "Hello there",
      isFinal: true,
      provider: "kokoro",
    };

    act(() => {
      expect(result.current.handleVoiceWSFrame(matchingUpperFrame)).toBe(true);
    });
    await act(async () => {
      await new Promise((r) => setTimeout(r, 10));
    });

    expect(audioInstances).toHaveLength(1);
    expect(audioInstances[0].play).toHaveBeenCalledTimes(1);
    expect(result.current.activeTTSProvider).toBe("kokoro");
  });

  it("surfaces voiceError when a terminal chunk reports unavailable TTS", () => {
    const { result } = setupHook("d7a36a8d-0000-0000-0000-000000000001");

    const unavailableFrame: WSVoiceAudioChunkFrame = {
      type: "voice_audio_chunk",
      sessionID: "D7A36A8D-0000-0000-0000-000000000001",
      turnID: "turn-err",
      sequence: 0,
      mimeType: "audio/wav",
      audioBase64: "",
      textPreview: "",
      isFinal: true,
      provider: "unavailable",
      usedFallback: true,
      fallbackReason: "Speech synthesis is unavailable.",
    };

    act(() => {
      result.current.handleVoiceWSFrame(unavailableFrame);
    });

    expect(result.current.voiceError).toBe("Speech synthesis is unavailable.");
    expect(result.current.fallbackNotice).toBe("Speech synthesis is unavailable.");
  });

  it("transitions preparingMessageId -> playingMessageId and bypasses preparing on cached replay", async () => {
    let resolveSynth!: (value: VoiceSynthesizeResult) => void;
    synthesizeVoiceSpeechMock.mockImplementationOnce(
      () =>
        new Promise<VoiceSynthesizeResult>((resolve) => {
          resolveSynth = resolve;
        }),
    );

    const { result, sendWSMessage } = setupHook();

    let firstPlaybackPromise!: Promise<void>;
    act(() => {
      firstPlaybackPromise = result.current.toggleMessagePlayback("msg-1", "Hello world");
    });

    expect(sendWSMessage).toHaveBeenCalledWith({
      type: "voice_stop",
      sessionID: "d7a36a8d-0000-0000-0000-000000000001",
    });
    expect(result.current.preparingMessageId).toBe("msg-1");
    expect(result.current.playingMessageId).toBeNull();
    expect(synthesizeVoiceSpeechMock).toHaveBeenCalledTimes(1);

    await act(async () => {
      resolveSynth({
        blob: new Blob([new Uint8Array([1, 2, 3, 4])], { type: "audio/wav" }),
        provider: "kokoro",
        usedFallback: false,
      });
      await firstPlaybackPromise;
    });

    expect(result.current.preparingMessageId).toBeNull();
    expect(result.current.playingMessageId).toBe("msg-1");
    expect(result.current.activeTTSProvider).toBe("kokoro");

    // End audio playback cleanly.
    act(() => {
      audioInstances[0]?.onended?.();
    });
    expect(result.current.playingMessageId).toBeNull();

    // Cached replay skips preparingMessageId and does not call synthesizeVoiceSpeech again.
    await act(async () => {
      await result.current.toggleMessagePlayback("msg-1", "Hello world");
    });
    expect(synthesizeVoiceSpeechMock).toHaveBeenCalledTimes(1);
    expect(result.current.preparingMessageId).toBeNull();
    expect(result.current.playingMessageId).toBe("msg-1");
  });

  it("aborts in-flight synthesis cleanly when clicked again during preparing", async () => {
    let capturedSignal: AbortSignal | undefined;
    synthesizeVoiceSpeechMock.mockImplementationOnce(
      (_request, signal) =>
        new Promise<VoiceSynthesizeResult>((_resolve, reject) => {
          capturedSignal = signal;
          signal?.addEventListener("abort", () => {
            reject(new DOMException("Aborted", "AbortError"));
          });
        }),
    );

    const { result } = setupHook();

    let firstPromise!: Promise<void>;
    act(() => {
      firstPromise = result.current.toggleMessagePlayback("msg-2", "Slow message");
    });
    expect(result.current.preparingMessageId).toBe("msg-2");
    expect(capturedSignal?.aborted).toBe(false);

    await act(async () => {
      await result.current.toggleMessagePlayback("msg-2", "Slow message");
      await firstPromise;
    });

    expect(capturedSignal?.aborted).toBe(true);
    expect(result.current.preparingMessageId).toBeNull();
    expect(result.current.playingMessageId).toBeNull();
    expect(result.current.voiceError).toBeNull();
  });

  it("unlockPlayback primes the reusable Audio element", () => {
    const { result } = setupHook();

    act(() => {
      result.current.unlockPlayback();
    });

    expect(audioInstances).toHaveLength(1);
    expect(audioInstances[0].src.startsWith("data:audio/wav;base64,")).toBe(true);
    expect(audioInstances[0].play).toHaveBeenCalledTimes(1);
  });
});
