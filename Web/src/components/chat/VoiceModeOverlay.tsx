// Rune Weaver Dashboard — Hands-free Voice Mode overlay with live status, transcripts, and approvals.

import type { AccessScopeDTO, PermissionRequest, TrustDuration } from "../../api";
import InlineApprovalBanner from "../InlineApprovalBanner";
import { PersonaAvatar, usePersonaSignals } from "../PersonaAvatar";
import type { VoiceModeState } from "./useChatVoice";
import { MicIcon, MicOffIcon, StopSquareIcon } from "./voiceIcons";

interface VoiceModeOverlayProps {
  isOpen: boolean;
  state: VoiceModeState;
  muted: boolean;
  rmsLevel: number;
  userTranscript: string;
  assistantTranscript: string;
  activeTTSProvider: string | null;
  fallbackNotice: string | null;
  error: string | null;
  sessionApprovals: PermissionRequest[];
  decidingApprovalIDs: Set<string>;
  onToggleMute: () => void;
  onInterrupt: () => void;
  onClose: () => void;
  onDecideApproval: (
    id: string,
    approved: boolean,
    duration: TrustDuration,
    scope?: AccessScopeDTO,
  ) => void;
}

const STATE_LABELS: Record<VoiceModeState, string> = {
  idle: "Ready",
  listening: "Listening…",
  transcribing: "Transcribing…",
  thinking: "Thinking…",
  speaking: "Speaking…",
  awaitingApproval: "Approval needed",
};

export default function VoiceModeOverlay({
  isOpen,
  state,
  muted,
  rmsLevel,
  userTranscript,
  assistantTranscript,
  activeTTSProvider,
  fallbackNotice,
  error,
  sessionApprovals,
  decidingApprovalIDs,
  onToggleMute,
  onInterrupt,
  onClose,
  onDecideApproval,
}: VoiceModeOverlayProps) {
  const { persona } = usePersonaSignals();
  if (!isOpen) return null;

  const avatarState =
    state === "awaitingApproval"
      ? "attention"
      : state === "thinking" || state === "speaking" || state === "transcribing"
        ? "working"
        : "idle";

  const ringClass =
    state === "awaitingApproval" ? "awaiting-approval" : state;
  const levelPct = Math.min(100, Math.round(rmsLevel * 400));

  return (
    <div
      className="voice-overlay-backdrop"
      role="dialog"
      aria-modal="true"
      aria-label="Voice Mode"
      data-testid="voice-mode-overlay"
    >
      <div className="voice-overlay-panel">
        <div className="voice-overlay-header">
          <span className="voice-overlay-status" data-testid="voice-mode-status">
            {STATE_LABELS[state]}
            {activeTTSProvider ? ` · ${activeTTSProvider}` : ""}
          </span>
          <button
            type="button"
            className="ghost"
            onClick={onClose}
            aria-label="Close Voice Mode"
          >
            Done
          </button>
        </div>

        <div className={`voice-orb-ring ${ringClass}`}>
          <PersonaAvatar
            color={persona?.avatar}
            state={avatarState}
            size={64}
            label="Voice assistant"
          />
        </div>

        <div className="progress-track" aria-label="Microphone level">
          <div
            className="progress-fill"
            style={{ width: `${muted ? 0 : levelPct}%` }}
          />
        </div>

        {fallbackNotice ? (
          <p className="muted" data-testid="voice-mode-fallback">
            {fallbackNotice}
          </p>
        ) : null}

        {error ? (
          <div className="voice-overlay-error" role="alert">
            {error}
          </div>
        ) : null}

        <div className="voice-overlay-transcript">
          {userTranscript ? (
            <div>
              <div className="voice-transcript-label">You</div>
              <p className="voice-transcript-text">{userTranscript}</p>
            </div>
          ) : null}
          {assistantTranscript ? (
            <div>
              <div className="voice-transcript-label">Assistant</div>
              <p className="voice-transcript-text">{assistantTranscript}</p>
            </div>
          ) : null}
          {!userTranscript && !assistantTranscript ? (
            <p className="muted">
              {muted
                ? "Microphone muted. Unmute to speak."
                : "Start speaking whenever you're ready."}
            </p>
          ) : null}
        </div>

        {sessionApprovals.length > 0 ? (
          <div className="voice-overlay-approvals">
            {sessionApprovals.map((request) => (
              <InlineApprovalBanner
                key={request.id}
                request={request}
                deciding={decidingApprovalIDs.has(request.id)}
                onDecide={(id, approved, duration, scope) =>
                  onDecideApproval(id, approved, duration, scope)
                }
              />
            ))}
          </div>
        ) : null}

        <div className="voice-overlay-controls">
          <button
            type="button"
            className={muted ? "danger" : "ghost"}
            onClick={onToggleMute}
            aria-label={muted ? "Unmute microphone" : "Mute microphone"}
          >
            {muted ? <MicOffIcon size={16} /> : <MicIcon size={16} />}
            <span>{muted ? "Unmute" : "Mute"}</span>
          </button>

          {(state === "speaking" || state === "thinking") ? (
            <button
              type="button"
              className="ghost"
              onClick={onInterrupt}
              aria-label="Interrupt response"
            >
              <StopSquareIcon size={14} />
              <span>Interrupt</span>
            </button>
          ) : null}

          <button
            type="button"
            className="primary"
            onClick={onClose}
            aria-label="End Voice Mode"
          >
            End Voice Mode
          </button>
        </div>
      </div>
    </div>
  );
}
