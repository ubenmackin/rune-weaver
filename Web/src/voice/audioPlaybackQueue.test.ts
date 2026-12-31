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
    const prevAudio = (globalThis as { Audio?: unknown }).Audio;
    (globalThis as { AudioContext?: unknown }).AudioContext = FakeAudioContext;
    (globalThis as { Audio?: unknown }).Audio = undefined;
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
      (globalThis as { Audio?: unknown }).Audio = prevAudio;
    }
  });

  it("rejects empty blobs and prefers reusable HTMLAudioElement even when AudioContext exists", async () => {
    const queue = new AudioPlaybackQueue();
    await expect(queue.playBlob(new Blob([]), "empty-test")).rejects.toThrow("empty");

    const instances: Array<{
      src: string;
      preload: string;
      onended: (() => void) | null;
      onerror: (() => void) | null;
      play: ReturnType<typeof vi.fn>;
      pause: ReturnType<typeof vi.fn>;
    }> = [];
    const decodeSpy = vi.fn(async () => ({ duration: 1.0 }));
    const prevAudio = (globalThis as { Audio?: unknown }).Audio;
    const prevAudioCtx = (globalThis as { AudioContext?: unknown }).AudioContext;
    const prevCreateURL = URL.createObjectURL;
    const prevRevokeURL = URL.revokeObjectURL;

    class WorkingAudioContext {
      state = "running";
      sampleRate = 22050;
      destination = {};
      resume = vi.fn(async () => {});
      createBuffer = vi.fn(() => ({}));
      createBufferSource = vi.fn(() => ({ buffer: null, connect: vi.fn(), start: vi.fn() }));
      decodeAudioData = decodeSpy;
    }

    let urlCounter = 0;
    (globalThis as { AudioContext?: unknown }).AudioContext = WorkingAudioContext;
    (globalThis as { Audio?: unknown }).Audio = class {
      src = "";
      preload = "";
      onended: (() => void) | null = null;
      onerror: (() => void) | null = null;
      play = vi.fn(async () => {});
      pause = vi.fn();
      constructor() {
        instances.push(this);
      }
    };
    URL.createObjectURL = vi.fn(() => `blob:test-audio-${++urlCounter}`);
    URL.revokeObjectURL = vi.fn();

    try {
      const states: boolean[] = [];
      queue.subscribe((s) => states.push(s.playing));

      queue.unlock();
      expect(instances).toHaveLength(1);
      expect(instances[0].src.startsWith("data:audio/wav;base64,")).toBe(true);

      await queue.playBlob(new Blob([new Uint8Array([1, 2, 3, 4])], { type: "audio/wav" }), "primary-1");
      // Reuses the same unlocked Audio element and never touches AudioContext.decodeAudioData.
      expect(instances).toHaveLength(1);
      expect(decodeSpy).not.toHaveBeenCalled();
      expect(queue.isPlaying).toBe(true);
      expect(instances[0].src).toBe("blob:test-audio-1");

      instances[0].onended?.();
      expect(queue.isPlaying).toBe(false);
      expect(URL.revokeObjectURL).toHaveBeenCalledWith("blob:test-audio-1");
      expect(states).toEqual([true, false]);

      // Streamed chunks also use the reusable HTMLAudioElement sequentially.
      queue.enqueueChunk("turn-2", 1, new Uint8Array([5, 6]).buffer, true);
      queue.enqueueChunk("turn-2", 0, new Uint8Array([3, 4]).buffer, false);
      await new Promise((r) => setTimeout(r, 10));
      expect(instances).toHaveLength(1);
      expect(instances[0].src).toBe("blob:test-audio-2");
      expect(queue.isPlaying).toBe(true);

      instances[0].onended?.();
      await new Promise((r) => setTimeout(r, 10));
      expect(URL.revokeObjectURL).toHaveBeenCalledWith("blob:test-audio-2");
      expect(instances[0].src).toBe("blob:test-audio-3");

      queue.stop();
      expect(instances[0].pause).toHaveBeenCalled();
      expect(URL.revokeObjectURL).toHaveBeenCalledWith("blob:test-audio-3");
      expect(queue.isPlaying).toBe(false);
    } finally {
      (globalThis as { Audio?: unknown }).Audio = prevAudio;
      (globalThis as { AudioContext?: unknown }).AudioContext = prevAudioCtx;
      URL.createObjectURL = prevCreateURL;
      URL.revokeObjectURL = prevRevokeURL;
    }
  });

  it("retries silent priming on subsequent unlock calls after a rejected play()", async () => {
    const playSpy = vi
      .fn<() => Promise<void>>()
      .mockRejectedValueOnce(new Error("NotAllowedError"))
      .mockResolvedValueOnce(undefined);
    const pauseSpy = vi.fn();
    const prevAudio = (globalThis as { Audio?: unknown }).Audio;
    const prevAudioCtx = (globalThis as { AudioContext?: unknown }).AudioContext;
    (globalThis as { AudioContext?: unknown }).AudioContext = undefined;
    (globalThis as { Audio?: unknown }).Audio = class {
      src = "";
      preload = "";
      play = playSpy;
      pause = pauseSpy;
    };

    try {
      const queue = new AudioPlaybackQueue();
      queue.unlock();
      expect(playSpy).toHaveBeenCalledTimes(1);
      await Promise.resolve();
      await Promise.resolve();

      queue.unlock();
      expect(playSpy).toHaveBeenCalledTimes(2);
      await Promise.resolve();
      await Promise.resolve();
      expect(pauseSpy).toHaveBeenCalledTimes(1);

      // Once priming succeeded, another unlock call does not re-prime.
      queue.unlock();
      expect(playSpy).toHaveBeenCalledTimes(2);
    } finally {
      (globalThis as { Audio?: unknown }).Audio = prevAudio;
      (globalThis as { AudioContext?: unknown }).AudioContext = prevAudioCtx;
    }
  });
});
