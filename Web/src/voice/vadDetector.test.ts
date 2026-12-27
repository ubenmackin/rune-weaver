// Rune Weaver Dashboard — Deterministic unit tests for VADDetector.

import { describe, expect, it } from "vitest";
import { VADDetector } from "./vadDetector";

function frame(length: number, amplitude: number): Float32Array {
  return new Float32Array(length).fill(amplitude);
}

describe("VADDetector", () => {
  it("emits speech_start and utterance after silence hangover", () => {
    const vad = new VADDetector({
      sampleRate: 16000,
      baseThreshold: 0.02,
      silenceHangoverMs: 300,
      minSpeechMs: 200,
    });

    // 100ms per frame at 16kHz = 1600 samples.
    expect(vad.processFrame(frame(1600, 0.001)).type).toBe("none");
    expect(vad.processFrame(frame(1600, 0.1)).type).toBe("speech_start");
    expect(vad.processFrame(frame(1600, 0.1)).type).toBe("none");
    expect(vad.processFrame(frame(1600, 0.001)).type).toBe("none");
    expect(vad.processFrame(frame(1600, 0.001)).type).toBe("none");
    const done = vad.processFrame(frame(1600, 0.001));
    expect(done.type).toBe("utterance");
    if (done.type === "utterance") {
      expect(done.durationMs).toBeGreaterThanOrEqual(500);
      expect(done.samples.length).toBeGreaterThan(1600 * 4);
    }
  });

  it("ignores brief noise bursts shorter than minSpeechMs", () => {
    const vad = new VADDetector({
      sampleRate: 16000,
      baseThreshold: 0.02,
      silenceHangoverMs: 100,
      minSpeechMs: 400,
    });
    expect(vad.processFrame(frame(1600, 0.1)).type).toBe("speech_start");
    expect(vad.processFrame(frame(1600, 0.001)).type).toBe("none");
  });

  it("requires sustained loud speech for barge-in while assistant speaks", () => {
    const vad = new VADDetector({
      sampleRate: 16000,
      baseThreshold: 0.02,
      bargeInMultiplier: 2.0,
      bargeInSustainMs: 200,
    });
    vad.setAssistantSpeaking(true);
    // Low/moderate energy should not trigger barge-in.
    expect(vad.processFrame(frame(1600, 0.03)).type).toBe("none");
    // Loud frame 1 (100ms) accumulates; frame 2 (200ms) triggers barge-in.
    expect(vad.processFrame(frame(1600, 0.2)).type).toBe("none");
    expect(vad.processFrame(frame(1600, 0.2)).type).toBe("barge_in");
  });
});
