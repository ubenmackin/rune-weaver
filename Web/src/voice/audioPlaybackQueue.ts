// Rune Weaver Voice — Ordered AudioContext playback queue with iOS gesture unlock and barge-in stop.

export interface PlaybackState {
  playing: boolean;
  turnID: string | null;
}

interface PendingChunk {
  sequence: number;
  data: ArrayBuffer | null;
  isFinal: boolean;
}

// Minimal valid 1-sample silent PCM16 WAV (22.05 kHz mono) used to prime Safari <audio> inside a user gesture.
const SILENT_WAV_DATA_URI =
  "data:audio/wav;base64,UklGRiYAAABXQVZFZm10IBAAAAABAAEAIlYAAESsAAACABAAZGF0YQIAAAAAAA==";

/** Plays streamed or standalone WAV audio via reusable HTMLAudioElement (with AudioContext fallback). */
export class AudioPlaybackQueue {
  private context: AudioContext | null = null;
  private activeSource: AudioBufferSourceNode | null = null;
  private sharedAudio: HTMLAudioElement | null = null;
  private audioPrimed = false;
  private activeAudioElement: HTMLAudioElement | null = null;
  private activeObjectURL: string | null = null;
  private activeTurnID: string | null = null;
  private nextExpectedSequence = 0;
  private pending = new Map<number, PendingChunk>();
  private sawFinal = false;
  private playing = false;
  private decoding = false;
  private generation = 0;
  private listeners = new Set<(state: PlaybackState) => void>();

  subscribe(listener: (state: PlaybackState) => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  get isPlaying(): boolean {
    return this.playing;
  }

  /** Synchronously primes reusable HTMLAudioElement and AudioContext inside a user gesture handler. */
  unlock(): void {
    if (typeof window === "undefined") return;
    if (typeof Audio !== "undefined") {
      if (!this.sharedAudio) {
        this.sharedAudio = new Audio();
        this.sharedAudio.preload = "auto";
      }
      if (!this.audioPrimed && !this.playing) {
        this.audioPrimed = true;
        const audio = this.sharedAudio;
        audio.src = SILENT_WAV_DATA_URI;
        try {
          const playPromise = audio.play();
          if (playPromise && typeof playPromise.then === "function") {
            void playPromise
              .then(() => {
                if (!this.playing && this.activeAudioElement !== audio) {
                  audio.pause();
                }
              })
              .catch(() => {
                if (this.activeAudioElement !== audio) {
                  this.audioPrimed = false;
                }
              });
          }
        } catch {
          if (this.activeAudioElement !== audio) {
            this.audioPrimed = false;
          }
        }
      }
    }
    this.ensureAudioContext(true);
  }

  /** Enqueues a single streamed chunk belonging to `turnID`. */
  enqueueChunk(
    turnID: string,
    sequence: number,
    audioBytes: ArrayBuffer | null,
    isFinal: boolean,
  ): void {
    if (this.activeTurnID !== turnID) {
      this.stopInternal(false);
      this.activeTurnID = turnID;
      this.nextExpectedSequence = 0;
      this.sawFinal = false;
    }
    this.pending.set(sequence, { sequence, data: audioBytes, isFinal });
    if (isFinal) {
      this.sawFinal = true;
    }
    void this.pump();
  }

  /** Plays a standalone audio Blob (preferring HTMLAudioElement for reliable macOS Safari output). */
  async playBlob(blob: Blob, id: string): Promise<void> {
    if (!blob || blob.size === 0) {
      throw new Error("Synthesized audio was empty.");
    }
    this.stopInternal(false);
    this.activeTurnID = id;
    const myGen = this.generation;
    let lastError: unknown = null;

    if (this.canUseAudioElement()) {
      try {
        await this.playBlobWithAudioElement(blob, id, myGen, () => {
          this.playing = false;
          this.activeTurnID = null;
          this.emit();
        });
        return;
      } catch (err) {
        if (myGen !== this.generation) return;
        lastError = err;
      }
    }

    try {
      await this.playBlobWithAudioContext(blob, myGen);
    } catch (err) {
      if (myGen !== this.generation) return;
      const cause = lastError ?? err;
      throw cause instanceof Error
        ? cause
        : new Error("Audio playback was blocked by the browser.");
    }
  }

  private canUseAudioElement(): boolean {
    return (
      typeof Audio !== "undefined" &&
      typeof URL !== "undefined" &&
      typeof URL.createObjectURL === "function"
    );
  }

  private ensureAudioContext(prime: boolean): AudioContext | null {
    if (typeof window === "undefined") return null;
    if (!this.context) {
      const AudioCtx =
        window.AudioContext ??
        (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
      if (AudioCtx) {
        this.context = new AudioCtx();
      }
    }
    const ctx = this.context;
    if (!ctx) return null;
    if (ctx.state === "suspended" && typeof ctx.resume === "function") {
      void ctx.resume().catch(() => {});
    }
    if (
      prime &&
      typeof ctx.createBuffer === "function" &&
      typeof ctx.createBufferSource === "function"
    ) {
      try {
        const silent = ctx.createBuffer(1, 1, ctx.sampleRate || 22050);
        const src = ctx.createBufferSource();
        src.buffer = silent;
        src.connect(ctx.destination);
        src.start(0);
      } catch {
        // Ignore priming failures in test or restricted contexts.
      }
    }
    return ctx;
  }

  private async playBlobWithAudioContext(blob: Blob, myGen: number): Promise<void> {
    const ctx = this.ensureAudioContext(false);
    if (!ctx) {
      throw new Error("Browser audio playback is unavailable.");
    }
    const arrayBuffer = await blob.arrayBuffer();
    if (myGen !== this.generation) return;
    if (ctx.state === "suspended" && typeof ctx.resume === "function") {
      await ctx.resume();
      if (myGen !== this.generation) return;
    }
    const decoded = await ctx.decodeAudioData(arrayBuffer.slice(0));
    if (myGen !== this.generation) return;
    if (!decoded || (typeof decoded.duration === "number" && decoded.duration <= 0)) {
      throw new Error("Decoded audio buffer has zero duration.");
    }
    const source = ctx.createBufferSource();
    source.buffer = decoded;
    source.connect(ctx.destination);
    this.activeSource = source;
    this.playing = true;
    this.emit();
    source.onended = () => {
      if (myGen !== this.generation) return;
      this.activeSource = null;
      this.playing = false;
      this.activeTurnID = null;
      this.emit();
    };
    source.start(0);
  }

  private getOrCreateSharedAudio(): HTMLAudioElement {
    if (!this.sharedAudio) {
      this.sharedAudio = new Audio();
      this.sharedAudio.preload = "auto";
    }
    return this.sharedAudio;
  }

  private async playBlobWithAudioElement(
    blob: Blob,
    id: string,
    myGen: number,
    onComplete: () => void,
  ): Promise<void> {
    const audio = this.getOrCreateSharedAudio();
    const objectURL = URL.createObjectURL(blob);
    this.revokeActiveObjectURL();
    this.activeAudioElement = audio;
    this.activeObjectURL = objectURL;
    this.activeTurnID = id;
    audio.src = objectURL;

    const cleanup = () => {
      if (this.activeAudioElement === audio) {
        audio.onended = null;
        audio.onerror = null;
        this.activeAudioElement = null;
      }
      if (this.activeObjectURL === objectURL) {
        URL.revokeObjectURL(objectURL);
        this.activeObjectURL = null;
      }
    };

    audio.onended = () => {
      if (myGen !== this.generation) return;
      cleanup();
      onComplete();
    };
    audio.onerror = () => {
      if (myGen !== this.generation) return;
      cleanup();
      onComplete();
    };

    try {
      await audio.play();
      if (myGen !== this.generation) {
        audio.pause();
        cleanup();
        return;
      }
      if (!this.playing) {
        this.playing = true;
        this.emit();
      }
    } catch (err) {
      cleanup();
      throw new Error(
        err instanceof Error && err.message
          ? `Audio playback failed: ${err.message}`
          : "Audio playback was blocked by the browser."
      );
    }
  }

  private revokeActiveObjectURL(): void {
    if (this.activeObjectURL) {
      if (typeof URL !== "undefined" && typeof URL.revokeObjectURL === "function") {
        URL.revokeObjectURL(this.activeObjectURL);
      }
      this.activeObjectURL = null;
    }
  }

  /** Immediately halts active audio and drops queued chunks while keeping sharedAudio unlocked. */
  stop(): void {
    this.stopInternal(true);
  }

  private stopInternal(notify: boolean): void {
    this.generation += 1;
    this.pending.clear();
    this.activeTurnID = null;
    this.nextExpectedSequence = 0;
    this.sawFinal = false;
    this.decoding = false;
    if (this.activeSource) {
      try {
        this.activeSource.onended = null;
        this.activeSource.stop();
        this.activeSource.disconnect();
      } catch {
        // Source may already have ended.
      }
      this.activeSource = null;
    }
    if (this.activeAudioElement) {
      try {
        this.activeAudioElement.onended = null;
        this.activeAudioElement.onerror = null;
        this.activeAudioElement.pause();
      } catch {
        // Ignore teardown errors.
      }
      this.activeAudioElement = null;
    }
    this.revokeActiveObjectURL();
    if (this.playing) {
      this.playing = false;
      if (notify) this.emit();
    } else if (notify) {
      this.emit();
    }
  }

  private async pump(): Promise<void> {
    if (this.decoding || this.activeSource || this.activeAudioElement) return;
    const next = this.pending.get(this.nextExpectedSequence);
    if (!next) {
      if (this.sawFinal && this.pending.size === 0 && this.playing) {
        this.playing = false;
        this.activeTurnID = null;
        this.emit();
      }
      return;
    }
    this.pending.delete(this.nextExpectedSequence);
    this.nextExpectedSequence += 1;

    if (!next.data || next.data.byteLength === 0) {
      if (next.isFinal) {
        this.playing = false;
        this.activeTurnID = null;
        this.emit();
        return;
      }
      void this.pump();
      return;
    }

    const myGen = this.generation;
    const turnID = this.activeTurnID ?? "stream";

    const advanceAfterChunk = () => {
      if (next.isFinal && this.pending.size === 0) {
        this.playing = false;
        this.activeTurnID = null;
        this.emit();
      } else {
        void this.pump();
      }
    };

    if (this.canUseAudioElement()) {
      try {
        const blob = new Blob([next.data], { type: "audio/wav" });
        await this.playBlobWithAudioElement(blob, turnID, myGen, advanceAfterChunk);
        return;
      } catch {
        if (myGen !== this.generation) return;
        // Fall through to AudioContext fallback below.
      }
    }

    const ctx = this.ensureAudioContext(false);
    if (!ctx) return;

    this.decoding = true;
    try {
      if (ctx.state === "suspended" && typeof ctx.resume === "function") {
        await ctx.resume();
        if (myGen !== this.generation) return;
      }
      const bufferCopy = next.data.slice(0);
      const decoded = await ctx.decodeAudioData(bufferCopy);
      if (myGen !== this.generation) return;
      const source = ctx.createBufferSource();
      source.buffer = decoded;
      source.connect(ctx.destination);
      this.activeSource = source;
      this.decoding = false;
      if (!this.playing) {
        this.playing = true;
        this.emit();
      }
      source.onended = () => {
        if (myGen !== this.generation) return;
        this.activeSource = null;
        advanceAfterChunk();
      };
      source.start(0);
    } catch {
      if (myGen !== this.generation) return;
      this.decoding = false;
      void this.pump();
    }
  }

  private emit(): void {
    const snapshot: PlaybackState = {
      playing: this.playing,
      turnID: this.activeTurnID,
    };
    for (const listener of this.listeners) {
      listener(snapshot);
    }
  }
}

/** Converts a base64 string into an ArrayBuffer suitable for `AudioContext.decodeAudioData`. */
export function decodeBase64Audio(base64: string): ArrayBuffer {
  if (!base64) return new ArrayBuffer(0);
  const binary = atob(base64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes.buffer;
}
