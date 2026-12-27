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

/** Decodes and plays streamed WAV chunks strictly in sequence with instant cancellation. */
export class AudioPlaybackQueue {
  private context: AudioContext | null = null;
  private activeSource: AudioBufferSourceNode | null = null;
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

  /** Synchronously creates/resumes AudioContext inside a user gesture handler (iOS Safari requirement). */
  unlock(): void {
    if (typeof window === "undefined") return;
    if (!this.context) {
      const AudioCtx =
        window.AudioContext ??
        (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
      if (AudioCtx) {
        this.context = new AudioCtx();
      }
    }
    if (this.context && this.context.state === "suspended") {
      void this.context.resume().catch(() => {});
    }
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

  /** Plays a standalone audio Blob (for per-message replay or Voice Settings test). */
  async playBlob(blob: Blob, id: string): Promise<void> {
    this.unlock();
    const arrayBuffer = await blob.arrayBuffer();
    this.enqueueChunk(id, 0, arrayBuffer, true);
  }

  /** Immediately halts active audio and drops queued chunks (used on barge-in and manual stop). */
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
    if (this.playing) {
      this.playing = false;
      if (notify) this.emit();
    } else if (notify) {
      this.emit();
    }
  }

  private async pump(): Promise<void> {
    if (this.decoding || this.activeSource) return;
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

    this.unlock();
    const ctx = this.context;
    if (!ctx) return;

    const myGen = this.generation;
    this.decoding = true;
    try {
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
        if (next.isFinal && this.pending.size === 0) {
          this.playing = false;
          this.activeTurnID = null;
          this.emit();
        } else {
          void this.pump();
        }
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
