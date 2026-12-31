// Rune Weaver Dashboard — Voice controller hook for push-to-talk, playback, auto-speak, and Voice Mode.

import { useCallback, useEffect, useRef, useState, type MutableRefObject } from "react";
import {
  synthesizeVoiceSpeech,
  transcribeVoiceAudio,
  type PermissionRequest,
} from "../../api";
import { normalizeSessionID } from "../../approvalsSession";
import type { ChatSettings } from "../../chatSettings";
import type {
  WSIncomingFrame,
  WSVoiceAudioChunkFrame,
} from "../../hooks/useSharedWebSocket";
import {
  AudioPlaybackQueue,
  decodeBase64Audio,
} from "../../voice/audioPlaybackQueue";
import { BrowserAudioRecorder } from "../../voice/audioRecorder";
import { VADDetector } from "../../voice/vadDetector";
import { encodePCMToWavBlob } from "../../voice/wavEncoder";

export type VoiceModeState =
  | "idle"
  | "listening"
  | "transcribing"
  | "thinking"
  | "speaking"
  | "awaitingApproval";

export interface SendVoiceOptions {
  source?: string;
  speakResponse?: boolean;
}

export interface ChatVoiceController {
  isRecording: boolean;
  isTranscribing: boolean;
  recordingSeconds: number;
  rmsLevel: number;
  preparingMessageId: string | null;
  playingMessageId: string | null;
  autoSpeak: boolean;
  voiceModeOpen: boolean;
  voiceModeState: VoiceModeState;
  voiceModeMuted: boolean;
  voiceError: string | null;
  lastUserTranscript: string;
  lastAssistantTranscript: string;
  activeTTSProvider: string | null;
  fallbackNotice: string | null;
  toggleAutoSpeak: () => void;
  startRecording: () => Promise<void>;
  stopRecordingAndSend: () => Promise<void>;
  cancelRecording: () => void;
  toggleMessagePlayback: (messageId: string, text: string) => Promise<void>;
  openVoiceMode: () => Promise<void>;
  closeVoiceMode: () => void;
  toggleVoiceModeMute: () => void;
  interruptVoicePlayback: () => void;
  unlockPlayback: () => void;
  stopPlayback: () => void;
  handleVoiceWSFrame: (frame: WSIncomingFrame) => boolean;
}

interface UseChatVoiceOptions {
  sessionIDRef: MutableRefObject<string>;
  pending: boolean;
  inFlightText: string;
  sessionApprovals: PermissionRequest[];
  chatSettings: ChatSettings;
  updateChatSettings: (patch: Partial<ChatSettings>) => void;
  setInput: (value: string | ((prev: string) => string)) => void;
  sendPrompt: (
    overrideText?: string,
    overrideSessionID?: string,
    options?: SendVoiceOptions,
  ) => Promise<void>;
  cancelTurn: () => Promise<void>;
  sendWSMessage: (msg: unknown) => boolean;
}

export function useChatVoice({
  sessionIDRef,
  pending,
  inFlightText,
  sessionApprovals,
  chatSettings,
  updateChatSettings,
  setInput,
  sendPrompt,
  cancelTurn,
  sendWSMessage,
}: UseChatVoiceOptions): ChatVoiceController {
  const [isRecording, setIsRecording] = useState(false);
  const [isTranscribing, setIsTranscribing] = useState(false);
  const [recordingSeconds, setRecordingSeconds] = useState(0);
  const [rmsLevel, setRmsLevel] = useState(0);
  const [preparingMessageId, setPreparingMessageId] = useState<string | null>(null);
  const [playingMessageId, setPlayingMessageId] = useState<string | null>(null);
  const [voiceModeOpen, setVoiceModeOpen] = useState(false);
  const [voiceModeState, setVoiceModeState] = useState<VoiceModeState>("idle");
  const [voiceModeMuted, setVoiceModeMuted] = useState(false);
  const [voiceError, setVoiceError] = useState<string | null>(null);
  const [lastUserTranscript, setLastUserTranscript] = useState("");
  const [lastAssistantTranscript, setLastAssistantTranscript] = useState("");
  const [activeTTSProvider, setActiveTTSProvider] = useState<string | null>(null);
  const [fallbackNotice, setFallbackNotice] = useState<string | null>(null);

  const recorderRef = useRef<BrowserAudioRecorder | null>(null);
  const playbackRef = useRef<AudioPlaybackQueue | null>(null);
  const vadRef = useRef<VADDetector | null>(null);
  const timerRef = useRef<ReturnType<typeof setInterval> | null>(null);
  const audioCacheRef = useRef<Map<string, Blob>>(new Map());
  const preparingMessageIdRef = useRef<string | null>(null);
  const playingMessageIdRef = useRef<string | null>(null);
  const synthAbortRef = useRef<AbortController | null>(null);
  const playbackRequestIdRef = useRef(0);
  const voiceModeOpenRef = useRef(false);
  const voiceModeMutedRef = useRef(false);
  const pendingRef = useRef(pending);
  const approvalsCountRef = useRef(sessionApprovals.length);

  preparingMessageIdRef.current = preparingMessageId;
  playingMessageIdRef.current = playingMessageId;
  voiceModeOpenRef.current = voiceModeOpen;
  voiceModeMutedRef.current = voiceModeMuted;
  pendingRef.current = pending;
  approvalsCountRef.current = sessionApprovals.length;

  const getPlayback = useCallback(() => {
    if (!playbackRef.current) {
      playbackRef.current = new AudioPlaybackQueue();
    }
    return playbackRef.current;
  }, []);

  const getRecorder = useCallback(() => {
    if (!recorderRef.current) {
      recorderRef.current = new BrowserAudioRecorder();
    }
    return recorderRef.current;
  }, []);

  // Track live assistant preview inside Voice Mode.
  useEffect(() => {
    if (voiceModeOpen && inFlightText.trim().length > 0) {
      setLastAssistantTranscript(inFlightText.trim());
    }
  }, [voiceModeOpen, inFlightText]);

  // Transition Voice Mode cleanly when approvals park or clear.
  useEffect(() => {
    if (!voiceModeOpen) return;
    if (sessionApprovals.length > 0) {
      setVoiceModeState("awaitingApproval");
      vadRef.current?.setAssistantSpeaking(false);
    } else if (!pending && !getPlayback().isPlaying) {
      setVoiceModeState("listening");
    }
  }, [voiceModeOpen, sessionApprovals.length, pending, getPlayback]);

  // Subscribe to playback queue state for speaker buttons & VAD barge-in mode.
  useEffect(() => {
    const queue = getPlayback();
    return queue.subscribe((state) => {
      if (!state.playing) {
        playingMessageIdRef.current = null;
        setPlayingMessageId(null);
        vadRef.current?.setAssistantSpeaking(false);
        if (voiceModeOpenRef.current) {
          if (approvalsCountRef.current > 0) {
            setVoiceModeState("awaitingApproval");
          } else if (pendingRef.current) {
            setVoiceModeState("thinking");
          } else {
            setVoiceModeState("listening");
          }
        }
      } else {
        if (state.turnID?.startsWith("msg-")) {
          const msgId = state.turnID.slice(4);
          preparingMessageIdRef.current = null;
          setPreparingMessageId(null);
          playingMessageIdRef.current = msgId;
          setPlayingMessageId(msgId);
        }
        vadRef.current?.setAssistantSpeaking(true);
        if (voiceModeOpenRef.current) {
          setVoiceModeState("speaking");
        }
      }
    });
  }, [getPlayback]);

  useEffect(() => {
    return () => {
      if (timerRef.current) clearInterval(timerRef.current);
      synthAbortRef.current?.abort();
      synthAbortRef.current = null;
      recorderRef.current?.cancel();
      playbackRef.current?.stop();
    };
  }, []);

  const cancelMessageSynthesis = useCallback(() => {
    playbackRequestIdRef.current += 1;
    synthAbortRef.current?.abort();
    synthAbortRef.current = null;
    preparingMessageIdRef.current = null;
    setPreparingMessageId(null);
  }, []);

  const unlockPlayback = useCallback(() => {
    getPlayback().unlock();
  }, [getPlayback]);

  const stopPlayback = useCallback(() => {
    cancelMessageSynthesis();
    getPlayback().stop();
    playingMessageIdRef.current = null;
    setPlayingMessageId(null);
    sendWSMessage({ type: "voice_stop", sessionID: sessionIDRef.current });
  }, [cancelMessageSynthesis, getPlayback, sendWSMessage, sessionIDRef]);

  const stopRecordingTimer = useCallback(() => {
    if (timerRef.current) {
      clearInterval(timerRef.current);
      timerRef.current = null;
    }
    setRecordingSeconds(0);
  }, []);

  const toggleAutoSpeak = useCallback(() => {
    getPlayback().unlock();
    const next = !chatSettings.autoSpeakReplies;
    updateChatSettings({ autoSpeakReplies: next });
    if (!next) {
      stopPlayback();
    }
  }, [chatSettings.autoSpeakReplies, getPlayback, stopPlayback, updateChatSettings]);

  const interruptVoicePlayback = useCallback(() => {
    cancelMessageSynthesis();
    getPlayback().stop();
    playingMessageIdRef.current = null;
    setPlayingMessageId(null);
    vadRef.current?.setAssistantSpeaking(false);
    sendWSMessage({ type: "voice_stop", sessionID: sessionIDRef.current });
    if (pendingRef.current) {
      void cancelTurn();
    }
    if (voiceModeOpenRef.current) {
      setVoiceModeState("listening");
    }
  }, [cancelMessageSynthesis, cancelTurn, getPlayback, sendWSMessage, sessionIDRef]);

  const startRecording = useCallback(async () => {
    getPlayback().unlock();
    cancelMessageSynthesis();
    getPlayback().stop();
    setVoiceError(null);
    try {
      const recorder = getRecorder();
      await recorder.start({
        onFrame: (_samples, rms) => setRmsLevel(rms),
      });
      setIsRecording(true);
      setRecordingSeconds(0);
      if (timerRef.current) clearInterval(timerRef.current);
      timerRef.current = setInterval(() => {
        setRecordingSeconds((prev) => prev + 1);
      }, 1000);
    } catch (err) {
      setVoiceError(err instanceof Error ? err.message : "Could not start microphone.");
    }
  }, [cancelMessageSynthesis, getPlayback, getRecorder]);

  const cancelRecording = useCallback(() => {
    stopRecordingTimer();
    recorderRef.current?.cancel();
    setIsRecording(false);
    setRmsLevel(0);
  }, [stopRecordingTimer]);

  const stopRecordingAndSend = useCallback(async () => {
    stopRecordingTimer();
    const recorder = recorderRef.current;
    if (!recorder || !recorder.isActive) {
      setIsRecording(false);
      return;
    }
    const wavBlob = recorder.stop();
    setIsRecording(false);
    setRmsLevel(0);
    setIsTranscribing(true);
    setVoiceError(null);
    try {
      const result = await transcribeVoiceAudio(wavBlob);
      const text = result.text.trim();
      setFallbackNotice(result.usedFallback ? (result.fallbackReason ?? null) : null);
      if (!text) {
        setVoiceError("Didn't catch anything. Try speaking a bit closer to the mic.");
        return;
      }
      setLastUserTranscript(text);
      if (chatSettings.autoSendVoice) {
        await sendPrompt(text, sessionIDRef.current, {
          source: "voice",
          speakResponse: chatSettings.autoSpeakReplies,
        });
      } else {
        setInput((prev) => (prev.trim() ? `${prev.trim()} ${text}` : text));
      }
    } catch (err) {
      setVoiceError(err instanceof Error ? err.message : "Transcription failed.");
    } finally {
      setIsTranscribing(false);
    }
  }, [
    chatSettings.autoSendVoice,
    chatSettings.autoSpeakReplies,
    sendPrompt,
    sessionIDRef,
    setInput,
    stopRecordingTimer,
  ]);

  const toggleMessagePlayback = useCallback(
    async (messageId: string, text: string) => {
      const queue = getPlayback();
      queue.unlock();
      if (preparingMessageIdRef.current === messageId) {
        cancelMessageSynthesis();
        queue.stop();
        return;
      }
      if (playingMessageIdRef.current === messageId && queue.isPlaying) {
        cancelMessageSynthesis();
        queue.stop();
        playingMessageIdRef.current = null;
        setPlayingMessageId(null);
        return;
      }
      cancelMessageSynthesis();
      queue.stop();
      playingMessageIdRef.current = null;
      setPlayingMessageId(null);
      setVoiceError(null);
      sendWSMessage({ type: "voice_stop", sessionID: sessionIDRef.current });
      const requestId = playbackRequestIdRef.current;
      try {
        let blob = audioCacheRef.current.get(messageId);
        if (!blob) {
          const controller = new AbortController();
          synthAbortRef.current = controller;
          preparingMessageIdRef.current = messageId;
          setPreparingMessageId(messageId);
          const result = await synthesizeVoiceSpeech(
            { text, sanitizeMarkdown: true },
            controller.signal,
          );
          if (controller.signal.aborted || playbackRequestIdRef.current !== requestId) {
            return;
          }
          synthAbortRef.current = null;
          blob = result.blob;
          audioCacheRef.current.set(messageId, blob);
          setActiveTTSProvider(result.provider);
        }
        if (playbackRequestIdRef.current !== requestId) {
          return;
        }
        await queue.playBlob(blob, `msg-${messageId}`);
        if (playbackRequestIdRef.current !== requestId) {
          return;
        }
        preparingMessageIdRef.current = null;
        setPreparingMessageId(null);
        if (queue.isPlaying) {
          playingMessageIdRef.current = messageId;
          setPlayingMessageId(messageId);
        }
      } catch (err) {
        const isAbort =
          (typeof DOMException !== "undefined" &&
            err instanceof DOMException &&
            err.name === "AbortError") ||
          (err instanceof Error && err.name === "AbortError");
        if (isAbort || playbackRequestIdRef.current !== requestId) {
          return;
        }
        synthAbortRef.current = null;
        preparingMessageIdRef.current = null;
        setPreparingMessageId(null);
        playingMessageIdRef.current = null;
        setPlayingMessageId(null);
        setVoiceError(err instanceof Error ? err.message : "Could not synthesize speech.");
      }
    },
    [cancelMessageSynthesis, getPlayback, sendWSMessage, sessionIDRef],
  );

  const handleVoiceModeUtterance = useCallback(
    async (samples: Float32Array, sampleRate: number) => {
      if (!voiceModeOpenRef.current || voiceModeMutedRef.current) return;
      if (approvalsCountRef.current > 0 || pendingRef.current) return;
      setVoiceModeState("transcribing");
      setVoiceError(null);
      try {
        const wavBlob = encodePCMToWavBlob(samples, sampleRate);
        const result = await transcribeVoiceAudio(wavBlob);
        const text = result.text.trim();
        setFallbackNotice(result.usedFallback ? (result.fallbackReason ?? null) : null);
        if (!text || !voiceModeOpenRef.current) {
          if (voiceModeOpenRef.current) setVoiceModeState("listening");
          return;
        }
        setLastUserTranscript(text);
        setLastAssistantTranscript("");
        setVoiceModeState("thinking");
        await sendPrompt(text, sessionIDRef.current, {
          source: "voice",
          speakResponse: true,
        });
      } catch (err) {
        setVoiceError(err instanceof Error ? err.message : "Transcription failed.");
        if (voiceModeOpenRef.current) setVoiceModeState("listening");
      }
    },
    [sendPrompt, sessionIDRef],
  );

  const openVoiceMode = useCallback(async () => {
    getPlayback().unlock();
    cancelMessageSynthesis();
    getPlayback().stop();
    cancelRecording();
    setVoiceError(null);
    setVoiceModeMuted(false);
    voiceModeMutedRef.current = false;
    setLastAssistantTranscript("");
    try {
      const recorder = getRecorder();
      const vad = new VADDetector({ sampleRate: 48000 });
      vadRef.current = vad;
      await recorder.start({
        onFrame: (samples, rms) => {
          setRmsLevel(rms);
          if (!voiceModeOpenRef.current || voiceModeMutedRef.current) return;
          const event = vadRef.current?.processFrame(samples);
          if (!event) return;
          if (event.type === "barge_in") {
            interruptVoicePlayback();
          } else if (event.type === "utterance") {
            recorder.clearBuffer();
            void handleVoiceModeUtterance(event.samples, recorder.sampleRate);
          }
        },
      });
      // Re-init VAD using actual hardware AudioContext sample rate.
      vadRef.current = new VADDetector({ sampleRate: recorder.sampleRate });
      setVoiceModeOpen(true);
      voiceModeOpenRef.current = true;
      setVoiceModeState(
        sessionApprovals.length > 0 ? "awaitingApproval" : "listening",
      );
    } catch (err) {
      setVoiceError(err instanceof Error ? err.message : "Could not open Voice Mode.");
    }
  }, [
    cancelMessageSynthesis,
    cancelRecording,
    getPlayback,
    getRecorder,
    handleVoiceModeUtterance,
    interruptVoicePlayback,
    sessionApprovals.length,
  ]);

  const closeVoiceMode = useCallback(() => {
    voiceModeOpenRef.current = false;
    setVoiceModeOpen(false);
    setVoiceModeState("idle");
    setRmsLevel(0);
    vadRef.current?.reset();
    vadRef.current = null;
    recorderRef.current?.cancel();
    cancelMessageSynthesis();
    getPlayback().stop();
    sendWSMessage({ type: "voice_stop", sessionID: sessionIDRef.current });
  }, [cancelMessageSynthesis, getPlayback, sendWSMessage, sessionIDRef]);

  const toggleVoiceModeMute = useCallback(() => {
    setVoiceModeMuted((prev) => {
      const next = !prev;
      voiceModeMutedRef.current = next;
      recorderRef.current?.setMuted(next);
      return next;
    });
  }, []);

  const handleVoiceWSFrame = useCallback(
    (frame: WSIncomingFrame): boolean => {
      if (frame.type !== "voice_audio_chunk") return false;
      const chunk = frame as WSVoiceAudioChunkFrame;
      if (normalizeSessionID(chunk.sessionID) !== normalizeSessionID(sessionIDRef.current)) return true;
      if (chunk.provider && chunk.provider !== "unavailable") {
        setActiveTTSProvider(chunk.provider);
      }
      if (chunk.usedFallback && chunk.fallbackReason) {
        setFallbackNotice(chunk.fallbackReason);
      }
      if (chunk.provider === "unavailable" && !chunk.audioBase64 && chunk.fallbackReason) {
        setVoiceError(chunk.fallbackReason);
      }
      if (chunk.textPreview && voiceModeOpenRef.current) {
        setLastAssistantTranscript((prev) =>
          prev && !chunk.textPreview.startsWith(prev)
            ? `${prev} ${chunk.textPreview}`
            : chunk.textPreview,
        );
      }
      const bytes = chunk.audioBase64
        ? decodeBase64Audio(chunk.audioBase64)
        : null;
      getPlayback().enqueueChunk(
        chunk.turnID,
        chunk.sequence,
        bytes,
        chunk.isFinal,
      );
      return true;
    },
    [getPlayback, sessionIDRef],
  );

  return {
    isRecording,
    isTranscribing,
    recordingSeconds,
    rmsLevel,
    preparingMessageId,
    playingMessageId,
    autoSpeak: chatSettings.autoSpeakReplies,
    voiceModeOpen,
    voiceModeState,
    voiceModeMuted,
    voiceError,
    lastUserTranscript,
    lastAssistantTranscript,
    activeTTSProvider,
    fallbackNotice,
    toggleAutoSpeak,
    startRecording,
    stopRecordingAndSend,
    cancelRecording,
    toggleMessagePlayback,
    openVoiceMode,
    closeVoiceMode,
    toggleVoiceModeMute,
    interruptVoicePlayback,
    unlockPlayback,
    stopPlayback,
    handleVoiceWSFrame,
  };
}
