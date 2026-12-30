// Rune Weaver Dashboard — Voice Pipeline settings, live voice picker, and on-demand runtime bootstrapper.
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  getVoiceStatus,
  provisionVoice,
  synthesizeVoiceSpeech,
  type VoiceProvisionTarget,
  type VoiceStatusResponse,
} from "../../api";
import { useSharedWebSocket } from "../../hooks/useSharedWebSocket";
import { AudioPlaybackQueue } from "../../voice/audioPlaybackQueue";
import { AdvancedDisclosure } from "./AdvancedDisclosure";
import {
  DEFAULT_VOICE_IDLE_UNLOAD_SECONDS,
  DEFAULT_VOICE_WHISPER_MODEL,
} from "./settingsAdvancedCounts";
import { SwitchControl } from "./SwitchControl";
import {
  buildLanguageOptions,
  filterVoicesByProviderAndLanguage,
  normalizeLocaleTag,
} from "./voiceLanguageOptions";

// Advanced Voice validation messages the disclosure can focus. Shared by the
// panel prop and the shell error router so one message never prints twice.
export const VOICE_ADVANCED_ERROR_KEYWORDS = ["whisper", "idle unload"] as const;

export function isVoiceAdvancedError(message: string | null | undefined): boolean {
  if (!message) return false;
  const lowered = message.toLowerCase();
  return VOICE_ADVANCED_ERROR_KEYWORDS.some((keyword) =>
    lowered.includes(keyword)
  );
}

const WHISPER_MODELS = [
  "tiny",
  "tiny.en",
  "base",
  "base.en",
  "small",
  "small.en",
  "medium",
  "medium.en",
  "large-v3-turbo",
] as const;

export interface VoiceTabProps {
  voiceSTTProvider: string;
  setVoiceSTTProvider: (val: string) => void;
  voiceTTSProvider: string;
  setVoiceTTSProvider: (val: string) => void;
  voiceWhisperModel: string;
  setVoiceWhisperModel: (val: string) => void;
  voiceTTSVoice: string;
  setVoiceTTSVoice: (val: string) => void;
  voiceTTSSpeed: number | string;
  setVoiceTTSSpeed: (val: number | string) => void;
  voiceLanguage: string;
  setVoiceLanguage: (val: string) => void;
  voiceAutoBootstrap: boolean;
  setVoiceAutoBootstrap: (val: boolean) => void;
  voiceIdleUnloadSeconds: number | string;
  setVoiceIdleUnloadSeconds: (val: number | string) => void;
  validationError?: string | null;
  pushSuccessToast?: (msg: string) => void;
  pushErrorToast?: (msg: string) => void;
}

export function VoiceTab({
  voiceSTTProvider,
  setVoiceSTTProvider,
  voiceTTSProvider,
  setVoiceTTSProvider,
  voiceWhisperModel,
  setVoiceWhisperModel,
  voiceTTSVoice,
  setVoiceTTSVoice,
  voiceTTSSpeed,
  setVoiceTTSSpeed,
  voiceLanguage,
  setVoiceLanguage,
  voiceAutoBootstrap,
  setVoiceAutoBootstrap,
  voiceIdleUnloadSeconds,
  setVoiceIdleUnloadSeconds,
  validationError = null,
  pushSuccessToast,
  pushErrorToast,
}: VoiceTabProps) {
  const [advancedOpen, setAdvancedOpen] = useState(false);
  const [status, setStatus] = useState<VoiceStatusResponse | null>(null);
  const [statusError, setStatusError] = useState<string | null>(null);
  const [provisionBusy, setProvisionBusy] = useState(false);
  const [testingVoice, setTestingVoice] = useState(false);
  const [testError, setTestError] = useState<string | null>(null);
  const [testStatus, setTestStatus] = useState<string | null>(null);
  const playbackRef = useRef<AudioPlaybackQueue | null>(null);
  const wasProvisioningRef = useRef(false);

  const applyStatus = useCallback(
    (next: VoiceStatusResponse) => {
      const wasProvisioning = wasProvisioningRef.current;
      const isProvisioning = Boolean(next.provisioning);
      wasProvisioningRef.current = isProvisioning;
      setStatus(next);
      setStatusError(null);
      if (wasProvisioning && !isProvisioning) {
        if (next.lastError) {
          pushErrorToast?.(next.lastError);
        } else {
          pushSuccessToast?.("Local voice runtime is ready.");
        }
      }
    },
    [pushErrorToast, pushSuccessToast]
  );

  const loadStatus = useCallback(async () => {
    try {
      const next = await getVoiceStatus();
      applyStatus(next);
    } catch (err) {
      setStatusError(
        err instanceof Error ? err.message : "Could not load voice runtime status."
      );
    }
  }, [applyStatus]);

  useEffect(() => {
    void loadStatus();
    return () => {
      playbackRef.current?.stop();
    };
  }, [loadStatus]);

  const handleWSFrame = useCallback(
    (frame: { type: string; status?: unknown }) => {
      if (frame.type === "voice_status_updated" && frame.status) {
        applyStatus(frame.status as VoiceStatusResponse);
      }
    },
    [applyStatus]
  );

  useSharedWebSocket(handleWSFrame);

  // Poll every 2s while provisioning is in flight as a fallback to WS frames.
  useEffect(() => {
    if (!status?.provisioning) return;
    const timer = setInterval(() => {
      void loadStatus();
    }, 2000);
    return () => clearInterval(timer);
  }, [status?.provisioning, loadStatus]);

  const handleProvision = async (target: VoiceProvisionTarget) => {
    setProvisionBusy(true);
    setStatusError(null);
    try {
      const next = await provisionVoice(target);
      applyStatus(next);
      pushSuccessToast?.("Preparing local voice runtime…");
    } catch (err) {
      const message =
        err instanceof Error ? err.message : "Could not start voice provisioning.";
      setStatusError(message);
      pushErrorToast?.(message);
    } finally {
      setProvisionBusy(false);
    }
  };

  const handleTestVoice = async () => {
    if (!playbackRef.current) {
      playbackRef.current = new AudioPlaybackQueue();
    }
    playbackRef.current.stop();
    playbackRef.current.unlock();
    setTestingVoice(true);
    setTestError(null);
    setTestStatus(null);
    try {
      const speedNum = Number(voiceTTSSpeed);
      const result = await synthesizeVoiceSpeech({
        text: "Hello! Rune Weaver voice is ready to go.",
        voice: voiceTTSVoice.trim() || undefined,
        speed: Number.isFinite(speedNum) ? speedNum : 1.0,
        sanitizeMarkdown: false,
        provider: voiceTTSProvider || undefined,
      });
      await playbackRef.current.playBlob(result.blob, `voice-test-${Date.now()}`);
      const label = result.provider === "kokoro" ? "Kokoro" : result.provider === "system" ? "macOS system voice" : result.provider;
      setTestStatus(`Preview played via ${label}${result.usedFallback ? " (fallback)" : ""}.`);
    } catch (err) {
      setTestError(err instanceof Error ? err.message : "Voice preview failed.");
    } finally {
      setTestingVoice(false);
    }
  };

  const languageOptions = useMemo(
    () => buildLanguageOptions(status?.availableVoices ?? [], voiceLanguage),
    [status?.availableVoices, voiceLanguage]
  );

  const selectedLanguageValue = useMemo(() => {
    const trimmed = voiceLanguage.trim();
    if (!trimmed || trimmed.toLowerCase() === "auto") return "auto";
    const normalized = normalizeLocaleTag(trimmed);
    const exact = languageOptions.find((opt) => opt.value === trimmed);
    if (exact) return exact.value;
    const matched = languageOptions.find(
      (opt) => opt.value.toLowerCase() === normalized.toLowerCase()
    );
    return matched ? matched.value : trimmed;
  }, [languageOptions, voiceLanguage]);

  const voiceFilter = useMemo(
    () =>
      filterVoicesByProviderAndLanguage(
        status?.availableVoices ?? [],
        voiceTTSProvider,
        voiceLanguage
      ),
    [status?.availableVoices, voiceTTSProvider, voiceLanguage]
  );
  const filteredVoices = voiceFilter.voices;

  const resetVoiceIfIncompatible = (nextProvider: string, nextLanguage: string) => {
    if (!status || !voiceTTSVoice.trim()) return;
    const nextFiltered = filterVoicesByProviderAndLanguage(
      status.availableVoices ?? [],
      nextProvider,
      nextLanguage
    );
    if (!nextFiltered.voices.some((v) => v.id === voiceTTSVoice)) {
      setVoiceTTSVoice("");
    }
  };

  const handleTTSProviderChange = (nextProvider: string) => {
    setVoiceTTSProvider(nextProvider);
    resetVoiceIfIncompatible(nextProvider, voiceLanguage);
  };

  const handleLanguageChange = (nextLanguage: string) => {
    setVoiceLanguage(nextLanguage);
    resetVoiceIfIncompatible(voiceTTSProvider, nextLanguage);
  };

  const resetVoiceAdvanced = () => {
    setVoiceWhisperModel(DEFAULT_VOICE_WHISPER_MODEL);
    setVoiceIdleUnloadSeconds(DEFAULT_VOICE_IDLE_UNLOAD_SECONDS);
  };

  const speedDisplay = Number.isFinite(Number(voiceTTSSpeed))
    ? Number(voiceTTSSpeed).toFixed(2)
    : "1.00";

  return (
    <div className="settings-section card">
      <div className="settings-section-title-group">
        <h3>Voice Pipeline</h3>
        <p className="settings-section-hint">
          Local speech-to-text and text-to-speech settings. Changes apply live with no restart, and local ML engines bootstrap on demand using Rune Weaver&apos;s managed Python runtime.
        </p>
      </div>

      <div className="form-row settings-stack-gap">
        <div className="form-group flex-1">
          <label htmlFor="stt-provider">Speech-to-Text (STT) Provider</label>
          <select
            id="stt-provider"
            className="input-field"
            value={voiceSTTProvider}
            onChange={(e) => setVoiceSTTProvider(e.target.value)}
          >
            <option value="auto">Auto (Whisper with Apple fallback)</option>
            <option value="whisper">Local Whisper</option>
            <option value="apple">Apple On-Device Speech</option>
          </select>
          <span className="form-group-hint">
            Whisper runs locally via MLX and falls back to on-device Apple Speech while installing.
          </span>
        </div>

        <div className="form-group flex-1">
          <label htmlFor="tts-provider">Text-to-Speech (TTS) Provider</label>
          <select
            id="tts-provider"
            className="input-field"
            value={voiceTTSProvider}
            onChange={(e) => handleTTSProviderChange(e.target.value)}
          >
            <option value="auto">Auto (Kokoro with macOS fallback)</option>
            <option value="kokoro">Kokoro Neural (Local)</option>
            <option value="system">macOS System Speech</option>
          </select>
          <span className="form-group-hint">
            Kokoro delivers natural neural speech locally and falls back to macOS speech while installing.
          </span>
        </div>
      </div>

      <div className="form-row settings-stack-gap">
        <div className="form-group flex-1">
          <label htmlFor="voice-language">Language</label>
          <select
            id="voice-language"
            className="input-field"
            value={selectedLanguageValue}
            onChange={(e) => handleLanguageChange(e.target.value)}
          >
            {languageOptions.map((option) => (
              <option key={option.value} value={option.value}>
                {option.label}
              </option>
            ))}
          </select>
          <span className="form-group-hint">
            Used for speech recognition and filtering the Voice list.
          </span>
        </div>

        <div className="form-group flex-1">
          <label htmlFor="tts-voice">Voice</label>
          <div className="voice-input-actions">
            <select
              id="tts-voice"
              className="input-field"
              value={voiceTTSVoice}
              onChange={(e) => setVoiceTTSVoice(e.target.value)}
            >
              <option value="">Provider default</option>
              {filteredVoices.map((voice, index) => (
                <option key={`${voice.provider}:${voice.language}:${voice.id}:${index}`} value={voice.id}>
                  {voice.name} ({voice.provider} · {voice.quality})
                </option>
              ))}
            </select>
            <button
              type="button"
              className="ghost"
              onClick={() => void handleTestVoice()}
              disabled={testingVoice}
            >
              {testingVoice ? "Playing…" : "Test Voice"}
            </button>
          </div>
          {testError ? (
            <span className="form-group-hint">{testError}</span>
          ) : testStatus ? (
            <span className="form-group-hint" role="status">{testStatus}</span>
          ) : voiceFilter.usedPrimaryFallback && voiceFilter.primaryLanguageCode ? (
            <span className="form-group-hint">
              No exact regional match for the selected provider; showing {voiceFilter.primaryLanguageCode} voices.
            </span>
          ) : selectedLanguageValue !== "auto" && filteredVoices.length === 0 ? (
            <span className="form-group-hint">
              No voices match this provider and language. Using Provider default.
            </span>
          ) : selectedLanguageValue === "auto" ? (
            <span className="form-group-hint">
              Showing all voices for the selected provider. Choose a language to narrow the list.
            </span>
          ) : (
            <span className="form-group-hint">
              Leave as Provider default to use the active engine&apos;s recommended voice.
            </span>
          )}
        </div>
      </div>

      <div className="form-row settings-stack-gap">
        <div className="form-group flex-1">
          <label htmlFor="tts-speed">Speaking Speed</label>
          <div className="voice-speed-row">
            <input
              id="tts-speed"
              type="range"
              min={0.5}
              max={2.0}
              step={0.05}
              className="flex-1"
              value={Number.isFinite(Number(voiceTTSSpeed)) ? Number(voiceTTSSpeed) : 1.0}
              onChange={(e) => setVoiceTTSSpeed(Number(e.target.value))}
            />
            <span className="voice-speed-value">{speedDisplay}x</span>
          </div>
          <span className="form-group-hint">
            Adjust speech rate between 0.50x and 2.00x.
          </span>
        </div>

        <div className="form-group flex-1">
          <label htmlFor="voice-auto-bootstrap">Auto-download local voice engines</label>
          <SwitchControl
            testId="voice-auto-bootstrap"
            checked={voiceAutoBootstrap}
            onChange={(e) => setVoiceAutoBootstrap(e.target.checked)}
            label="Auto-download local voice engines"
            hint={voiceAutoBootstrap ? "Enabled" : "Manual"}
          />
          <span className="form-group-hint">
            Automatically provision Whisper and Kokoro on first use while falling back to native macOS speech.
          </span>
        </div>
      </div>

      <div className="voice-runtime-card" data-testid="voice-runtime-card">
        <div className="voice-runtime-row">
          <strong>Local Voice Runtime</strong>
          <div className="voice-runtime-actions">
            <span className={`badge ${status?.sttProvisioned ? "badge-green" : "badge-muted"}`}>
              Whisper: {status?.sttProvisioned ? "Installed" : "Not installed"}
            </span>
            <span className={`badge ${status?.ttsProvisioned ? "badge-green" : "badge-muted"}`}>
              Kokoro: {status?.ttsProvisioned ? "Installed" : "Not installed"}
            </span>
            {status?.speechRecognitionPermission ? (
              <span
                className={`badge ${status.speechRecognitionPermission === "granted" ? "badge-green" : "badge-muted"}`}
              >
                Apple Speech: {status.speechRecognitionPermission}
              </span>
            ) : null}
          </div>
        </div>

        {status?.sttFallbackReason ? (
          <p className="form-group-hint">STT: {status.sttFallbackReason}</p>
        ) : null}
        {status?.ttsFallbackReason ? (
          <p className="form-group-hint">TTS: {status.ttsFallbackReason}</p>
        ) : null}
        {status?.provisioning ? (
          <div role="status" aria-live="polite">
            <p className="form-group-hint">{status.provisioning.message}</p>
            <div className="progress-track">
              <div className="progress-fill" style={{ width: "60%" }} />
            </div>
          </div>
        ) : null}
        {status?.lastError ? (
          <div className="error-banner" role="alert" data-testid="voice-runtime-error">
            {status.lastError}
          </div>
        ) : null}
        {statusError ? (
          <div className="error-banner" role="alert" data-testid="voice-runtime-error">
            {statusError}
          </div>
        ) : null}

        <div className="voice-runtime-actions">
          <button
            type="button"
            className="ghost"
            onClick={() => void handleProvision("stt")}
            disabled={provisionBusy || Boolean(status?.provisioning)}
          >
            Prepare Whisper STT
          </button>
          <button
            type="button"
            className="ghost"
            onClick={() => void handleProvision("tts")}
            disabled={provisionBusy || Boolean(status?.provisioning)}
          >
            Prepare Kokoro TTS
          </button>
          <button
            type="button"
            className="primary"
            onClick={() => void handleProvision("all")}
            disabled={provisionBusy || Boolean(status?.provisioning)}
          >
            Prepare All
          </button>
        </div>
      </div>

      <AdvancedDisclosure
        tabName="Voice"
        open={advancedOpen}
        onOpenChange={setAdvancedOpen}
        testId="advanced-voice"
        validationError={validationError}
        errorKeywords={[...VOICE_ADVANCED_ERROR_KEYWORDS]}
        onReset={resetVoiceAdvanced}
      >
        <div className="form-row settings-stack-gap">
          <div className="form-group flex-1">
            <label htmlFor="whisper-model">Whisper Model</label>
            <select
              id="whisper-model"
              className="input-field"
              value={voiceWhisperModel}
              onChange={(e) => setVoiceWhisperModel(e.target.value)}
            >
              {WHISPER_MODELS.map((model) => (
                <option key={model} value={model}>
                  {model}
                </option>
              ))}
            </select>
            <span className="form-group-hint">
              Model size used by local Whisper. Default is base.
            </span>
          </div>

          <div className="form-group flex-1">
            <label htmlFor="voice-idle-unload">Idle Memory Unload (seconds)</label>
            <input
              id="voice-idle-unload"
              type="number"
              min={0}
              max={3600}
              className="input-field"
              value={voiceIdleUnloadSeconds}
              onChange={(e) => setVoiceIdleUnloadSeconds(e.target.value)}
            />
            <span className="form-group-hint">
              Frees unified memory after inactivity (0–3600; 0 disables unloading).
            </span>
          </div>
        </div>
      </AdvancedDisclosure>
    </div>
  );
}

export default VoiceTab;
