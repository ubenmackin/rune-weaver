// Rune Weaver Dashboard — Per-message bubble footer: completed-at stamp plus voice playback and copy controls.

import { CheckIcon, CopyIcon } from "../icons";
import { formatCompletionRelative, getMessageCopyContent } from "./chatHelpers";
import type { MessageItem } from "./chatTypes";
import type { ChatVoiceController } from "./useChatVoice";
import { StopSquareIcon, VolumeIcon } from "./voiceIcons";

interface MessageBubbleFooterProps {
  message: MessageItem;
  copiedMessageId: string | null;
  handleCopyMessage: (id: string, text: string) => Promise<void>;
  voice?: ChatVoiceController;
}

export default function MessageBubbleFooter({
  message,
  copiedMessageId,
  handleCopyMessage,
  voice,
}: MessageBubbleFooterProps) {
  const copyContent = getMessageCopyContent(message);
  const hasFooter =
    (message.role === "assistant" && message.completedAt != null) ||
    copyContent.length > 0;
  if (!hasFooter) return null;
  return (
    <div className="message-bubble-footer">
      {message.role === "assistant" && message.completedAt != null ? (
        <div
          className="message-completed-footer muted text-xs"
          title={new Date(message.completedAt).toLocaleString()}
        >
          {formatCompletionRelative(message.completedAt)}
        </div>
      ) : (
        <div />
      )}
      {copyContent.length > 0 ? (
        <div className="voice-input-actions">
          {voice && message.role === "assistant" && !message.isError ? (
            <button
              type="button"
              className={`voice-msg-play-btn${voice.playingMessageId === message.id ? " active" : ""}`}
              onClick={(e) => {
                e.stopPropagation();
                void voice.toggleMessagePlayback(message.id, copyContent);
              }}
              aria-label={
                voice.playingMessageId === message.id
                  ? "Stop reading message"
                  : "Read message aloud"
              }
              title={
                voice.playingMessageId === message.id
                  ? "Stop"
                  : "Speak aloud"
              }
            >
              {voice.playingMessageId === message.id ? (
                <StopSquareIcon size={12} />
              ) : (
                <VolumeIcon size={12} />
              )}
            </button>
          ) : null}
          <button
            type="button"
            className={`message-copy-btn${copiedMessageId === message.id ? " copied" : ""}`}
            onClick={(e) => {
              e.stopPropagation();
              void handleCopyMessage(message.id, copyContent);
            }}
            aria-label={
              copiedMessageId === message.id
                ? "Copied message to clipboard"
                : "Copy message"
            }
            title={
              copiedMessageId === message.id
                ? "Copied!"
                : "Copy message"
            }
          >
            {copiedMessageId === message.id ? (
              <>
                <CheckIcon size={12} className="copy-icon-success" />
                <span className="copy-status-text">Copied</span>
              </>
            ) : (
              <CopyIcon size={12} />
            )}
          </button>
        </div>
      ) : null}
    </div>
  );
}
