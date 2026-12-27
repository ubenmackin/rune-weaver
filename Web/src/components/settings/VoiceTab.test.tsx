// Rune Weaver Dashboard — Tests for Settings VoiceTab controls and on-demand bootstrapping.

import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { VoiceTab } from "./VoiceTab";

const mockGetVoiceStatus = vi.fn();
const mockProvisionVoice = vi.fn();
const mockSynthesizeVoiceSpeech = vi.fn();

vi.mock("../../api", async () => {
  const actual = await vi.importActual<typeof import("../../api")>("../../api");
  return {
    ...actual,
    getVoiceStatus: (...args: unknown[]) => mockGetVoiceStatus(...args),
    provisionVoice: (...args: unknown[]) => mockProvisionVoice(...args),
    synthesizeVoiceSpeech: (...args: unknown[]) => mockSynthesizeVoiceSpeech(...args),
  };
});

vi.mock("../../hooks/useSharedWebSocket", () => ({
  useSharedWebSocket: vi.fn(() => ({
    sendMessage: vi.fn(() => false),
    isOpen: vi.fn(() => false),
    retryConnection: vi.fn(),
  })),
}));

const sampleStatus = {
  configuredSTTProvider: "whisper",
  activeSTTProvider: "apple",
  sttFallbackReason: "Whisper is not installed; using Apple fallback.",
  configuredTTSProvider: "kokoro",
  activeTTSProvider: "system",
  ttsFallbackReason: "Kokoro is not installed; using macOS system voice.",
  whisperModel: "base",
  sttProvisioned: false,
  ttsProvisioned: false,
  daemonRunning: false,
  speechRecognitionPermission: "granted",
  autoBootstrap: true,
  provisioning: null,
  lastError: null,
  availableVoices: [
    { id: "af_heart", name: "Heart (US Female)", language: "en-US", provider: "kokoro", quality: "neural" },
    { id: "Samantha", name: "Samantha (en-US)", language: "en-US", provider: "system", quality: "enhanced" },
  ],
};

describe("VoiceTab", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockGetVoiceStatus.mockResolvedValue(sampleStatus);
    mockProvisionVoice.mockResolvedValue({
      ...sampleStatus,
      provisioning: {
        target: "all",
        stage: "installingSTT",
        startedAt: Date.now() / 1000,
        message: "Installing local Whisper speech engine",
      },
    });
  });

  it("exposes all voice controls and renders runtime readiness card", async () => {
    render(
      <VoiceTab
        voiceSTTProvider="auto"
        setVoiceSTTProvider={vi.fn()}
        voiceTTSProvider="auto"
        setVoiceTTSProvider={vi.fn()}
        voiceWhisperModel="base"
        setVoiceWhisperModel={vi.fn()}
        voiceTTSVoice=""
        setVoiceTTSVoice={vi.fn()}
        voiceTTSSpeed={1.0}
        setVoiceTTSSpeed={vi.fn()}
        voiceLanguage="auto"
        setVoiceLanguage={vi.fn()}
        voiceAutoBootstrap
        setVoiceAutoBootstrap={vi.fn()}
        voiceIdleUnloadSeconds={300}
        setVoiceIdleUnloadSeconds={vi.fn()}
      />,
    );

    expect(screen.getByLabelText("Speech-to-Text (STT) Provider")).toBeInTheDocument();
    expect(screen.getByLabelText("Text-to-Speech (TTS) Provider")).toBeInTheDocument();
    expect(screen.getByLabelText("Voice")).toBeInTheDocument();
    expect(screen.getByLabelText("Language")).toBeInTheDocument();
    expect(screen.getByLabelText("Speaking Speed")).toBeInTheDocument();
    expect(screen.getByRole("switch", { name: "Auto-download local voice engines" })).toBeInTheDocument();
    await waitFor(() => {
      expect(screen.getByTestId("voice-runtime-card")).toHaveTextContent("Whisper: Not installed");
      expect(screen.getByTestId("voice-runtime-card")).toHaveTextContent("Kokoro: Not installed");
    });
  });

  it("triggers on-demand provisioning from Prepare All button", async () => {
    const user = userEvent.setup();
    render(
      <VoiceTab
        voiceSTTProvider="whisper"
        setVoiceSTTProvider={vi.fn()}
        voiceTTSProvider="kokoro"
        setVoiceTTSProvider={vi.fn()}
        voiceWhisperModel="base"
        setVoiceWhisperModel={vi.fn()}
        voiceTTSVoice=""
        setVoiceTTSVoice={vi.fn()}
        voiceTTSSpeed={1.0}
        setVoiceTTSSpeed={vi.fn()}
        voiceLanguage="auto"
        setVoiceLanguage={vi.fn()}
        voiceAutoBootstrap
        setVoiceAutoBootstrap={vi.fn()}
        voiceIdleUnloadSeconds={300}
        setVoiceIdleUnloadSeconds={vi.fn()}
      />,
    );

    await waitFor(() => expect(mockGetVoiceStatus).toHaveBeenCalledTimes(1));
    await user.click(screen.getByRole("button", { name: "Prepare All" }));
    await waitFor(() => expect(mockProvisionVoice).toHaveBeenCalledWith("all"));
    expect(screen.getByText("Installing local Whisper speech engine")).toBeInTheDocument();
  });
});
