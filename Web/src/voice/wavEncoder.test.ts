// Rune Weaver Dashboard — Unit tests for WAV PCM encoder and downsampler.

import { describe, expect, it } from "vitest";
import {
  computeRMS,
  downsamplePCM,
  encodePCMToWavBuffer,
  mergePCMChunks,
  TARGET_SAMPLE_RATE,
} from "./wavEncoder";

describe("wavEncoder", () => {
  it("computes RMS energy accurately", () => {
    expect(computeRMS(new Float32Array(0))).toBe(0);
    expect(computeRMS(new Float32Array([0.5, -0.5, 0.5, -0.5]))).toBeCloseTo(0.5, 4);
  });

  it("merges PCM chunks preserving order", () => {
    const merged = mergePCMChunks([
      new Float32Array([0.1, 0.2]),
      new Float32Array([0.3]),
    ]);
    expect(merged.length).toBe(3);
    expect(merged[2]).toBeCloseTo(0.3, 4);
  });

  it("downsamples 48 kHz mono audio to 16 kHz", () => {
    const input = new Float32Array(4800).fill(0.25);
    const out = downsamplePCM(input, 48000, TARGET_SAMPLE_RATE);
    expect(out.length).toBe(1600);
    expect(out[0]).toBeCloseTo(0.25, 4);
  });

  it("encodes valid RIFF WAVE 16-bit mono 16 kHz header and data", () => {
    const samples = new Float32Array(1600);
    samples[0] = 0.5;
    samples[1] = -0.5;
    const buffer = encodePCMToWavBuffer(samples, 16000);
    const view = new DataView(buffer);
    const header = String.fromCharCode(
      view.getUint8(0),
      view.getUint8(1),
      view.getUint8(2),
      view.getUint8(3),
    );
    const format = String.fromCharCode(
      view.getUint8(8),
      view.getUint8(9),
      view.getUint8(10),
      view.getUint8(11),
    );
    expect(header).toBe("RIFF");
    expect(format).toBe("WAVE");
    expect(view.getUint16(20, true)).toBe(1); // PCM
    expect(view.getUint16(22, true)).toBe(1); // Mono
    expect(view.getUint32(24, true)).toBe(16000);
    expect(view.getUint16(34, true)).toBe(16);
    expect(view.getUint32(40, true)).toBe(1600 * 2);
    expect(buffer.byteLength).toBe(44 + 3200);
  });
});
