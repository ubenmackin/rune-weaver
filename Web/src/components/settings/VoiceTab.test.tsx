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
    { id: "bf_emma", name: "Emma (UK Female)", language: "en-GB", provider: "kokoro", quality: "neural" },
    { id: "Samantha", name: "Samantha (en-US)", language: "en-US", provider: "system", quality: "enhanced" },
    { id: "Monica", name: "Monica (es-ES)", language: "es-ES", provider: "system", quality: "standard" },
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
    expect(screen.getByLabelText("Language").tagName).toBe("SELECT");
    expect(screen.getByLabelText("Speaking Speed")).toBeInTheDocument();
    expect(screen.getByRole("switch", { name: "Auto-download local voice engines" })).toBeInTheDocument();
    await waitFor(() => {
      expect(screen.getByTestId("voice-runtime-card")).toHaveTextContent("Whisper: Not installed");
      expect(screen.getByTestId("voice-runtime-card")).toHaveTextContent("Kokoro: Not installed");
    });
  });

  it("filters voices by selected language and resets incompatible voice on change", async () => {
    const user = userEvent.setup();
    const setVoiceLanguage = vi.fn();
    const setVoiceTTSVoice = vi.fn();

    render(
      <VoiceTab
        voiceSTTProvider="auto"
        setVoiceSTTProvider={vi.fn()}
        voiceTTSProvider="auto"
        setVoiceTTSProvider={vi.fn()}
        voiceWhisperModel="base"
        setVoiceWhisperModel={vi.fn()}
        voiceTTSVoice="af_heart"
        setVoiceTTSVoice={setVoiceTTSVoice}
        voiceTTSSpeed={1.0}
        setVoiceTTSSpeed={vi.fn()}
        voiceLanguage="en-US"
        setVoiceLanguage={setVoiceLanguage}
        voiceAutoBootstrap
        setVoiceAutoBootstrap={vi.fn()}
        voiceIdleUnloadSeconds={300}
        setVoiceIdleUnloadSeconds={vi.fn()}
      />,
    );

    await waitFor(() => expect(mockGetVoiceStatus).toHaveBeenCalledTimes(1));
    const voiceSelect = screen.getByLabelText("Voice");
    expect(voiceSelect).toHaveTextContent("Heart (US Female)");
    expect(voiceSelect).not.toHaveTextContent("Monica");

    await user.selectOptions(screen.getByLabelText("Language"), "es-ES");
    expect(setVoiceLanguage).toHaveBeenCalledWith("es-ES");
    expect(setVoiceTTSVoice).toHaveBeenCalledWith("");
  });

  it("renders runtime errors as an alert banner and fires provisioning toasts", async () => {
    const user = userEvent.setup();
    const pushSuccessToast = vi.fn();
    const pushErrorToast = vi.fn();
    mockGetVoiceStatus.mockResolvedValue({
      ...sampleStatus,
      lastError: "Installing Whisper STT packages failed. Check Rune Weaver logs for details.",
    });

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
        pushSuccessToast={pushSuccessToast}
        pushErrorToast={pushErrorToast}
      />,
    );

    const errorBanner = await screen.findByTestId("voice-runtime-error");
    expect(errorBanner).toHaveAttribute("role", "alert");
    expect(errorBanner).toHaveClass("error-banner");
    expect(errorBanner).toHaveTextContent("Installing Whisper STT packages failed.");

    await user.click(screen.getByRole("button", { name: "Prepare All" }));
    await waitFor(() => expect(pushSuccessToast).toHaveBeenCalledWith("Preparing local voice runtime…"));

    mockProvisionVoice.mockRejectedValueOnce(new Error("Provisioning rejected"));
    mockGetVoiceStatus.mockResolvedValueOnce({ ...sampleStatus, provisioning: null, lastError: null });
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
        pushSuccessToast={pushSuccessToast}
        pushErrorToast={pushErrorToast}
      />,
    );
    const prepareButtons = screen.getAllByRole("button", { name: "Prepare All" });
    await user.click(prepareButtons[prepareButtons.length - 1]);
    await waitFor(() => expect(pushErrorToast).toHaveBeenCalledWith("Provisioning rejected"));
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

  it("removes stale options from other locales when duplicate voice IDs are filtered", async () => {
    mockGetVoiceStatus.mockResolvedValue({
      ...sampleStatus,
      availableVoices: [
        { id: "Eddy", name: "Eddy (en-US)", language: "en-US", provider: "system", quality: "standard" },
        { id: "Eddy", name: "Eddy (en-GB)", language: "en-GB", provider: "system", quality: "standard" },
        { id: "Eddy", name: "Eddy (es-ES)", language: "es-ES", provider: "system", quality: "standard" },
        { id: "Eddy", name: "Eddy (fr-FR)", language: "fr-FR", provider: "system", quality: "standard" },
        { id: "af_heart", name: "Heart (US Female)", language: "en-US", provider: "kokoro", quality: "neural" },
      ],
    });

    const baseProps = {
      voiceSTTProvider: "auto",
      setVoiceSTTProvider: vi.fn(),
      voiceTTSProvider: "auto",
      setVoiceTTSProvider: vi.fn(),
      voiceWhisperModel: "base",
      setVoiceWhisperModel: vi.fn(),
      voiceTTSVoice: "",
      setVoiceTTSVoice: vi.fn(),
      voiceTTSSpeed: 1.0,
      setVoiceTTSSpeed: vi.fn(),
      setVoiceLanguage: vi.fn(),
      voiceAutoBootstrap: true,
      setVoiceAutoBootstrap: vi.fn(),
      voiceIdleUnloadSeconds: 300,
      setVoiceIdleUnloadSeconds: vi.fn(),
    };

    const { rerender } = render(<VoiceTab {...baseProps} voiceLanguage="auto" />);
    await waitFor(() => {
      expect(screen.getByLabelText("Voice")).toHaveTextContent("Eddy (es-ES)");
      expect(screen.getByLabelText("Voice")).toHaveTextContent("Eddy (fr-FR)");
    });

    rerender(<VoiceTab {...baseProps} voiceLanguage="en-US" />);
    const voiceSelect = screen.getByLabelText("Voice");
    expect(voiceSelect).toHaveTextContent("Eddy (en-US)");
    expect(voiceSelect).toHaveTextContent("Heart (US Female)");
    expect(voiceSelect).not.toHaveTextContent("en-GB");
    expect(voiceSelect).not.toHaveTextContent("es-ES");
    expect(voiceSelect).not.toHaveTextContent("fr-FR");
  });

  it("styles Apple Speech permission badge green when granted and muted otherwise", async () => {
    const baseProps = {
      voiceSTTProvider: "auto",
      setVoiceSTTProvider: vi.fn(),
      voiceTTSProvider: "auto",
      setVoiceTTSProvider: vi.fn(),
      voiceWhisperModel: "base",
      setVoiceWhisperModel: vi.fn(),
      voiceTTSVoice: "",
      setVoiceTTSVoice: vi.fn(),
      voiceTTSSpeed: 1.0,
      setVoiceTTSSpeed: vi.fn(),
      voiceLanguage: "auto",
      setVoiceLanguage: vi.fn(),
      voiceAutoBootstrap: true,
      setVoiceAutoBootstrap: vi.fn(),
      voiceIdleUnloadSeconds: 300,
      setVoiceIdleUnloadSeconds: vi.fn(),
    };

    const { unmount } = render(<VoiceTab {...baseProps} />);
    const grantedBadge = await screen.findByText("Apple Speech: granted");
    expect(grantedBadge).toHaveClass("badge-green");
    unmount();

    mockGetVoiceStatus.mockResolvedValue({ ...sampleStatus, speechRecognitionPermission: "denied" });
    render(<VoiceTab {...baseProps} />);
    const deniedBadge = await screen.findByText("Apple Speech: denied");
    expect(deniedBadge).toHaveClass("badge-muted");
  });
});
