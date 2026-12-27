// Rune Weaver Dashboard — Tests for voice controls across ChatHeader and ChatInputBar.

import { createRef } from "react";
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import { DEFAULT_CHAT_SETTINGS } from "../../chatSettings";
import ChatHeader from "./ChatHeader";
import ChatInputBar from "./ChatInputBar";
import type { ChatVoiceController } from "./useChatVoice";

function makeVoiceStub(overrides: Partial<ChatVoiceController> = {}): ChatVoiceController {
  return {
    isRecording: false,
    isTranscribing: false,
    recordingSeconds: 0,
    rmsLevel: 0,
    playingMessageId: null,
    autoSpeak: false,
    voiceModeOpen: false,
    voiceModeState: "idle",
    voiceModeMuted: false,
    voiceError: null,
    lastUserTranscript: "",
    lastAssistantTranscript: "",
    activeTTSProvider: null,
    fallbackNotice: null,
    toggleAutoSpeak: vi.fn(),
    startRecording: vi.fn(async () => {}),
    stopRecordingAndSend: vi.fn(async () => {}),
    cancelRecording: vi.fn(),
    toggleMessagePlayback: vi.fn(async () => {}),
    openVoiceMode: vi.fn(async () => {}),
    closeVoiceMode: vi.fn(),
    toggleVoiceModeMute: vi.fn(),
    interruptVoicePlayback: vi.fn(),
    handleVoiceWSFrame: vi.fn(() => false),
    ...overrides,
  };
}

describe("Chat voice controls", () => {
  it("toggles auto-speak from ChatHeader", async () => {
    const user = userEvent.setup();
    const voice = makeVoiceStub();
    render(
      <ChatHeader
        sidebarOpen
        historyButtonRef={createRef()}
        onOpenSidebar={vi.fn()}
        personaDisplayName={null}
        sessionID="12345678-0000-0000-0000-000000000000"
        sessionGoal={null}
        goalChipRef={createRef()}
        onOpenGoalDrawer={vi.fn()}
        sessionPendingCount={0}
        onOpenSettings={vi.fn()}
        onNewSession={vi.fn()}
        voice={voice}
      />,
    );

    const toggle = screen.getByRole("button", { name: "Enable auto-speak replies" });
    await user.click(toggle);
    expect(voice.toggleAutoSpeak).toHaveBeenCalledTimes(1);
  });

  it("triggers dictation and Voice Mode from ChatInputBar", async () => {
    const user = userEvent.setup();
    const voice = makeVoiceStub();
    render(
      <ChatInputBar
        textareaRef={createRef()}
        chatSettings={DEFAULT_CHAT_SETTINGS}
        pending={false}
        input=""
        onInputChange={vi.fn()}
        onKeyDown={vi.fn()}
        onCancel={vi.fn()}
        onSteer={vi.fn()}
        onSend={vi.fn()}
        sessionID="12345678-0000-0000-0000-000000000000"
        voice={voice}
      />,
    );

    await user.click(screen.getByRole("button", { name: "Dictate message" }));
    expect(voice.startRecording).toHaveBeenCalledTimes(1);

    await user.click(screen.getByRole("button", { name: "Start Voice Mode" }));
    expect(voice.openVoiceMode).toHaveBeenCalledTimes(1);
  });

  it("shows recording banner and cancel/done controls when active", async () => {
    const user = userEvent.setup();
    const voice = makeVoiceStub({ isRecording: true, recordingSeconds: 4 });
    render(
      <ChatInputBar
        textareaRef={createRef()}
        chatSettings={DEFAULT_CHAT_SETTINGS}
        pending={false}
        input=""
        onInputChange={vi.fn()}
        onKeyDown={vi.fn()}
        onCancel={vi.fn()}
        onSteer={vi.fn()}
        onSend={vi.fn()}
        sessionID="12345678-0000-0000-0000-000000000000"
        voice={voice}
      />,
    );

    expect(screen.getByText("Listening… 4s")).toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: "Cancel recording" }));
    expect(voice.cancelRecording).toHaveBeenCalledTimes(1);
    await user.click(screen.getByRole("button", { name: "Stop recording and transcribe" }));
    expect(voice.stopRecordingAndSend).toHaveBeenCalledTimes(1);
  });
});
