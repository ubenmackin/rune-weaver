// Rune Weaver Dashboard — Chat prompt input bar with send, steer, cancel, attachments, and ephemeral trust chip.

import type { ChangeEvent, KeyboardEvent, RefObject } from "react";
import type { ChatSettings } from "../../chatSettings";
import EphemeralTrustChip from "../EphemeralTrustChip";
import {
  attachmentKindForFileName,
  attachmentKindLabel,
  formatBytes,
  validateAttachmentSelection,
} from "./chatHelpers";
import type { PendingAttachment } from "./chatTypes";
import type { ChatVoiceController } from "./useChatVoice";
import { MicIcon, StopSquareIcon, WaveformIcon } from "./voiceIcons";

const ATTACHMENT_ACCEPT =
  ".png,.jpg,.jpeg,.webp,.gif,.heic,.heif,.pdf,.txt,.md,.markdown,.csv,.json,.log,.html,.rtf,.swift,.ts,.tsx,.js,.jsx,.py,.go,.rs,.css,.xml,.yaml,.yml,.toml,.sh,.sql";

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
  attachments?: PendingAttachment[];
  onAttachmentsChange?: (
    next: PendingAttachment[],
    error: string | null,
  ) => void;
  attachmentError?: string | null;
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
  attachments = [],
  onAttachmentsChange,
  attachmentError = null,
}: ChatInputBarProps) {
  const revokePreview = (entry: PendingAttachment) => {
    if (entry.previewUrl) URL.revokeObjectURL(entry.previewUrl);
  };

  const handleAttachmentPick = (event: ChangeEvent<HTMLInputElement>) => {
    const picked = Array.from(event.target.files ?? []);
    // Reset the input so picking the same file again still fires change.
    event.target.value = "";
    if (picked.length === 0 || !onAttachmentsChange) return;
    const { accepted, error } = validateAttachmentSelection(attachments, picked);
    const next: PendingAttachment[] = accepted.map((entry) => {
      const kind = attachmentKindForFileName(entry.file.name);
      return {
        ...entry,
        previewUrl:
          kind === "image" && typeof URL.createObjectURL === "function"
            ? URL.createObjectURL(entry.file)
            : null,
      };
    });
    // Rejected files never enter the chip list; the error string rides along.
    onAttachmentsChange([...attachments, ...next], error);
  };

  const removeAttachment = (target: PendingAttachment) => {
    revokePreview(target);
    onAttachmentsChange?.(
      attachments.filter((entry) => entry !== target),
      null,
    );
  };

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
      {attachments.length > 0 ? (
        <ul className="chat-attach-chips" aria-label="Attachments">
          {attachments.map((entry) => {
            const kind = attachmentKindForFileName(entry.file.name);
            return (
              <li className="chat-attach-chip" key={`${entry.file.name}-${entry.file.size}`}>
                {entry.previewUrl ? (
                  <img
                    className="chat-attach-thumb"
                    src={entry.previewUrl}
                    alt={entry.file.name}
                    width={40}
                    height={40}
                  />
                ) : (
                  <span className="chat-attach-kind">{attachmentKindLabel(kind)}</span>
                )}
                <span className="chat-attach-name" title={entry.file.name}>
                  {entry.file.name}
                </span>
                <span className="chat-attach-size">{formatBytes(entry.file.size)}</span>
                <button
                  type="button"
                  className="chat-attach-remove"
                  onClick={() => removeAttachment(entry)}
                  aria-label={`Remove ${entry.file.name}`}
                >
                  ×
                </button>
              </li>
            );
          })}
        </ul>
      ) : null}
      {attachmentError ? (
        <div role="alert" className="chat-attach-error">
          {attachmentError}
        </div>
      ) : null}
      <div className="chat-composer">
        <textarea
          ref={textareaRef}
          id="chat-message-prompt"
          name="chat_message_prompt"
          rows={2}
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
        <div className="chat-composer-toolbar">
          <div className="chat-composer-tools">
            <label className="chat-attach-btn" title="Attach files">
              <input
                type="file"
                className="chat-attach-input"
                multiple
                accept={ATTACHMENT_ACCEPT}
                aria-label="Attach files"
                disabled={pending}
                onChange={handleAttachmentPick}
              />
              <span aria-hidden="true">+</span>
            </label>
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
          </div>
          <div className="chat-composer-submit">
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
                disabled={input.trim().length === 0 && attachments.length === 0}
              >
                Send
              </button>
            )}
          </div>
        </div>
      </div>

      {/* Ephemeral session trust sits directly below the input row */}
      <EphemeralTrustChip sessionID={sessionID} />
    </>
  );
}
