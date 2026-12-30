// Rune Weaver Dashboard — Typed HTTP client for voice status, provisioning, STT, and TTS.

import { ApiError, authHeaders, extractHtmlErrorDetail, fetchJson } from "./http";

export type VoiceProvisionTarget = "stt" | "tts" | "all";

export type VoiceProvisionStage =
  | "resolvingPython"
  | "creatingVenv"
  | "installingSTT"
  | "installingTTS"
  | "verifying";

export interface VoiceDescriptor {
  id: string;
  name: string;
  language: string;
  provider: string;
  quality: string;
}

export interface VoiceProvisionProgress {
  target: VoiceProvisionTarget;
  stage: VoiceProvisionStage;
  startedAt: number;
  message: string;
}

export interface VoiceStatusResponse {
  configuredSTTProvider: string;
  activeSTTProvider: string;
  sttFallbackReason?: string | null;
  configuredTTSProvider: string;
  activeTTSProvider: string;
  ttsFallbackReason?: string | null;
  whisperModel: string;
  sttProvisioned: boolean;
  ttsProvisioned: boolean;
  daemonRunning: boolean;
  speechRecognitionPermission: string;
  autoBootstrap: boolean;
  provisioning?: VoiceProvisionProgress | null;
  lastError?: string | null;
  availableVoices: VoiceDescriptor[];
}

export interface VoiceTranscribeResponse {
  text: string;
  language: string;
  durationMs: number;
  provider: string;
  usedFallback: boolean;
  fallbackReason?: string | null;
}

export interface VoiceSynthesizeRequest {
  text: string;
  voice?: string;
  speed?: number;
  sanitizeMarkdown?: boolean;
  provider?: string;
}

export interface VoiceSynthesizeResult {
  blob: Blob;
  provider: string;
  usedFallback: boolean;
}

async function readVoiceError(res: Response): Promise<string> {
  const text = await res.text().catch(() => "");
  if (!text) return `HTTP ${res.status}`;
  try {
    const parsed = JSON.parse(text) as { reason?: string; error?: string };
    if (typeof parsed.reason === "string" && parsed.reason.trim()) return parsed.reason;
    if (typeof parsed.error === "string" && parsed.error.trim()) return parsed.error;
  } catch {
    // Non-JSON error response; sanitize HTML if present.
  }
  return text.includes("<")
    ? extractHtmlErrorDetail(text, res.status, res.statusText)
    : text;
}

export async function getVoiceStatus(): Promise<VoiceStatusResponse> {
  return fetchJson<VoiceStatusResponse>("/voice/status");
}

export async function provisionVoice(
  target: VoiceProvisionTarget = "all",
): Promise<VoiceStatusResponse> {
  return fetchJson<VoiceStatusResponse>("/voice/provision", {
    method: "POST",
    body: JSON.stringify({ target }),
  });
}

export async function transcribeVoiceAudio(
  audioBlob: Blob,
  language?: string,
  signal?: AbortSignal,
): Promise<VoiceTranscribeResponse> {
  const params = new URLSearchParams();
  if (language && language.trim() && language.trim() !== "auto") {
    params.set("language", language.trim());
  }
  const query = params.toString();
  const path = query ? `/voice/transcribe?${query}` : "/voice/transcribe";
  const res = await fetch(path, {
    method: "POST",
    credentials: "same-origin",
    headers: authHeaders({
      "Content-Type": audioBlob.type || "audio/wav",
      Accept: "application/json",
    }),
    body: audioBlob,
    signal,
  });
  if (!res.ok) {
    throw new ApiError(await readVoiceError(res), res.status);
  }
  return (await res.json()) as VoiceTranscribeResponse;
}

export async function synthesizeVoiceSpeech(
  request: VoiceSynthesizeRequest,
  signal?: AbortSignal,
): Promise<VoiceSynthesizeResult> {
  const res = await fetch("/voice/synthesize", {
    method: "POST",
    credentials: "same-origin",
    headers: authHeaders({
      "Content-Type": "application/json",
      Accept: "audio/wav",
    }),
    body: JSON.stringify(request),
    signal,
  });
  if (!res.ok) {
    throw new ApiError(await readVoiceError(res), res.status);
  }
  const blob = await res.blob();
  return {
    blob,
    provider: res.headers.get("X-Voice-Provider") ?? "unknown",
    usedFallback: res.headers.get("X-Voice-Fallback") === "true",
  };
}
