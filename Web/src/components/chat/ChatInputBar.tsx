// Rune Weaver Dashboard — Chat prompt input bar with send, steer, cancel controls and ephemeral trust chip.

import type { ChangeEvent, KeyboardEvent, RefObject } from "react";
import type { ChatSettings } from "../../chatSettings";
import EphemeralTrustChip from "../EphemeralTrustChip";
import type { ChatVoiceController } from "./useChatVoice";
import { MicIcon, StopSquareIcon, WaveformIcon } from "./voiceIcons";

interface ChatInputBarProps {
  textareaRef: RefObject<HTMLTextAreaElement>;
  chatSettings: ChatSettings;
  pending: boolean;
  input: string;
  onInputChange: (event: ChangeEvent<HTMLTextAreaElement>) => void;
  onKeyDown: (event: KeyboardEvent<HTMLTextAreaElement>) => void;
  onCancel: () => void | Promise<void>;
  onSteer: () => void;
  onSend: () => void | Promise<void>;
  sessionID: string;
  voice?: ChatVoiceController;
}

export default function ChatInputBar({
  textareaRef,
  chatSettings,
  pending,
  input,
  onInputChange,
  onKeyDown,
  onCancel,
  onSteer,
  onSend,
  sessionID,
  voice,
}: ChatInputBarProps) {
  return (
    <>
      {voice?.isRecording ? (
        <div className="voice-recording-banner" role="status" aria-live="polite">
          <div className="voice-recording-indicator">
            <span className="voice-recording-dot" />
            <span>Listening… {voice.recordingSeconds}s</span>
          </div>
          <div className="voice-input-actions">
            <button
              type="button"
              className="ghost"
              onClick={voice.cancelRecording}
              aria-label="Cancel recording"
            >
              Cancel
            </button>
            <button
              type="button"
              className="primary"
              onClick={() => void voice.stopRecordingAndSend()}
              aria-label="Stop recording and transcribe"
            >
              Done
            </button>
          </div>
        </div>
      ) : null}
      {voice?.isTranscribing ? (
        <div className="voice-recording-banner" role="status" aria-live="polite">
          <span>Transcribing speech locally…</span>
        </div>
      ) : null}
      {voice?.voiceError ? (
        <div className="voice-overlay-error" role="alert">
          {voice.voiceError}
        </div>
      ) : null}
      <div className="chat-input-row">
        <textarea
          ref={textareaRef}
          id="chat-message-prompt"
          name="chat_message_prompt"
          rows={3}
          aria-label="Chat input"
          placeholder={
            chatSettings.sendOnEnter
              ? pending
                ? "Steer agent mid-turn… (Shift+Return for newline)"
                : "Message Rune Weaver… (Shift+Return for newline)"
              : pending
                ? "Steer agent mid-turn… (⌘+Return to send)"
                : "Message Rune Weaver… (⌘+Return to send)"
          }
          value={input}
          onChange={onInputChange}
          onKeyDown={onKeyDown}
          autoComplete="off"
          autoCorrect="off"
          autoCapitalize="off"
          spellCheck={false}
          data-lpignore="true"
          data-1p-ignore="true"
          data-form-type="other"
        />
        {voice ? (
          <div className="voice-input-actions">
            <button
              type="button"
              className={`voice-icon-btn${voice.isRecording ? " recording" : ""}`}
              onClick={() =>
                voice.isRecording
                  ? void voice.stopRecordingAndSend()
                  : void voice.startRecording()
              }
              disabled={voice.isTranscribing}
              aria-label={voice.isRecording ? "Stop recording" : "Dictate message"}
              title={voice.isRecording ? "Stop and transcribe" : "Push to talk / dictate"}
            >
              {voice.isRecording ? <StopSquareIcon size={14} /> : <MicIcon size={16} />}
            </button>
            <button
              type="button"
              className="voice-icon-btn voice-mode-btn"
              onClick={() => void voice.openVoiceMode()}
              aria-label="Start Voice Mode"
              title="Start hands-free Voice Mode"
            >
              <WaveformIcon size={16} />
            </button>
          </div>
        ) : null}
        {pending ? (
          <>
            <button
              type="button"
              className="chat-cancel-btn"
              onClick={() => void onCancel()}
              aria-label="Cancel turn"
              title="Cancel the active turn (briefly paused right after steering so fresh guidance isn't dropped)"
            >
              Cancel
            </button>
            <button
              type="button"
              className="primary chat-send-btn"
              onClick={onSteer}
              aria-label="Steer turn"
              disabled={input.trim().length === 0}
            >
              Steer
            </button>
          </>
        ) : (
          <button
            type="button"
            className="primary chat-send-btn"
            onClick={() => void onSend()}
            disabled={input.trim().length === 0}
          >
            Send
          </button>
        )}
      </div>

      {/* Ephemeral session trust sits directly below the input row */}
      <EphemeralTrustChip sessionID={sessionID} />
    </>
  );
}
