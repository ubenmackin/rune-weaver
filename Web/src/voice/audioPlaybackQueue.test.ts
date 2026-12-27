// Rune Weaver Dashboard — Unit tests for AudioPlaybackQueue ordering and base64 decoding.

import { describe, expect, it, vi } from "vitest";
import { AudioPlaybackQueue, decodeBase64Audio } from "./audioPlaybackQueue";

describe("audioPlaybackQueue", () => {
  it("decodes base64 strings into ArrayBuffer bytes", () => {
    const encoded = btoa("RIFF");
    const buffer = decodeBase64Audio(encoded);
    const bytes = new Uint8Array(buffer);
    expect(String.fromCharCode(...bytes)).toBe("RIFF");
    expect(decodeBase64Audio("").byteLength).toBe(0);
  });

  it("orders chunks sequentially and notifies on stop", async () => {
    const played: number[] = [];
    const createdSources: Array<{ onended: (() => void) | null; stop: ReturnType<typeof vi.fn> }> = [];
    class FakeAudioContext {
      state = "running";
      destination = {};
      resume = vi.fn(async () => {});
      decodeAudioData = vi.fn(async (buf: ArrayBuffer) => {
        const tag = new Uint8Array(buf)[0];
        played.push(tag);
        return { tag };
      });
      createBufferSource = vi.fn(() => {
        const src = {
          buffer: null as unknown,
          connect: vi.fn(),
          disconnect: vi.fn(),
          onended: null as (() => void) | null,
          start: vi.fn(),
          stop: vi.fn(),
        };
        createdSources.push(src);
        return src;
      });
    }
    const prev = (globalThis as { AudioContext?: unknown }).AudioContext;
    (globalThis as { AudioContext?: unknown }).AudioContext = FakeAudioContext;
    try {
      const queue = new AudioPlaybackQueue();
      const states: boolean[] = [];
      queue.subscribe((s) => states.push(s.playing));

      // Enqueue out of order: sequence 1 before sequence 0.
      queue.enqueueChunk("turn-1", 1, new Uint8Array([2]).buffer, true);
      queue.enqueueChunk("turn-1", 0, new Uint8Array([1]).buffer, false);
      await new Promise((r) => setTimeout(r, 10));
      expect(played).toEqual([1]);

      // Finish chunk 0 so chunk 1 plays next.
      createdSources[0]?.onended?.();
      await new Promise((r) => setTimeout(r, 10));
      expect(played).toEqual([1, 2]);

      queue.stop();
      expect(queue.isPlaying).toBe(false);
      expect(states).toContain(true);
      expect(states[states.length - 1]).toBe(false);
    } finally {
      (globalThis as { AudioContext?: unknown }).AudioContext = prev;
    }
  });
});
