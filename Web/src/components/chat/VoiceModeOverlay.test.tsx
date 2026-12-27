// Rune Weaver Dashboard — Component tests for VoiceModeOverlay.

import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import VoiceModeOverlay from "./VoiceModeOverlay";

describe("VoiceModeOverlay", () => {
  it("renders nothing when closed", () => {
    render(
      <VoiceModeOverlay
        isOpen={false}
        state="idle"
        muted={false}
        rmsLevel={0}
        userTranscript=""
        assistantTranscript=""
        activeTTSProvider={null}
        fallbackNotice={null}
        error={null}
        sessionApprovals={[]}
        decidingApprovalIDs={new Set()}
        onToggleMute={vi.fn()}
        onInterrupt={vi.fn()}
        onClose={vi.fn()}
        onDecideApproval={vi.fn()}
      />,
    );
    expect(screen.queryByTestId("voice-mode-overlay")).not.toBeInTheDocument();
  });

  it("displays transcripts, provider label, and fires mute/interrupt/close callbacks", async () => {
    const user = userEvent.setup();
    const onToggleMute = vi.fn();
    const onInterrupt = vi.fn();
    const onClose = vi.fn();

    render(
      <VoiceModeOverlay
        isOpen
        state="speaking"
        muted={false}
        rmsLevel={0.12}
        userTranscript="What is the weather?"
        assistantTranscript="It is sunny today."
        activeTTSProvider="kokoro"
        fallbackNotice={null}
        error={null}
        sessionApprovals={[]}
        decidingApprovalIDs={new Set()}
        onToggleMute={onToggleMute}
        onInterrupt={onInterrupt}
        onClose={onClose}
        onDecideApproval={vi.fn()}
      />,
    );

    expect(screen.getByTestId("voice-mode-status")).toHaveTextContent("Speaking… · kokoro");
    expect(screen.getByText("What is the weather?")).toBeInTheDocument();
    expect(screen.getByText("It is sunny today.")).toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: "Mute microphone" }));
    expect(onToggleMute).toHaveBeenCalledTimes(1);

    await user.click(screen.getByRole("button", { name: "Interrupt response" }));
    expect(onInterrupt).toHaveBeenCalledTimes(1);

    await user.click(screen.getByRole("button", { name: "End Voice Mode" }));
    expect(onClose).toHaveBeenCalledTimes(1);
  });
});
