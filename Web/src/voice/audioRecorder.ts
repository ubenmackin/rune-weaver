// Rune Weaver Voice — Browser microphone recorder using CSP-safe AudioWorklet with fallback.

import { computeRMS, encodePCMToWavBlob, mergePCMChunks } from "./wavEncoder";

export interface AudioRecorderCallbacks {
  onFrame?: (samples: Float32Array, rms: number) => void;
  onError?: (error: Error) => void;
}

/** Captures mono microphone PCM via AudioWorklet (served from `'self'`) or ScriptProcessor fallback. */
export class BrowserAudioRecorder {
  private context: AudioContext | null = null;
  private stream: MediaStream | null = null;
  private source: MediaStreamAudioSourceNode | null = null;
  private workletNode: AudioWorkletNode | null = null;
  private scriptNode: ScriptProcessorNode | null = null;
  private chunks: Float32Array[] = [];
  private callbacks: AudioRecorderCallbacks = {};
  private muted = false;
  private active = false;

  get isActive(): boolean {
    return this.active;
  }

  get sampleRate(): number {
    return this.context?.sampleRate ?? 48000;
  }

  setMuted(muted: boolean): void {
    this.muted = muted;
  }

  async start(callbacks: AudioRecorderCallbacks = {}): Promise<void> {
    if (this.active) return;
    if (
      typeof navigator === "undefined" ||
      !navigator.mediaDevices ||
      typeof navigator.mediaDevices.getUserMedia !== "function"
    ) {
      throw new Error("Microphone capture is unavailable in this browser context.");
    }
    this.callbacks = callbacks;
    this.chunks = [];

    const stream = await navigator.mediaDevices.getUserMedia({
      audio: {
        echoCancellation: true,
        noiseSuppression: true,
        autoGainControl: true,
        channelCount: 1,
      },
    });
    const AudioCtx =
      window.AudioContext ??
      (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
    const context = new AudioCtx();
    if (context.state === "suspended") {
      await context.resume();
    }

    this.stream = stream;
    this.context = context;
    const source = context.createMediaStreamSource(stream);
    this.source = source;

    const handleSamples = (samples: Float32Array) => {
      if (!this.active || this.muted) {
        this.callbacks.onFrame?.(new Float32Array(samples.length), 0);
        return;
      }
      this.chunks.push(samples);
      this.callbacks.onFrame?.(samples, computeRMS(samples));
    };

    try {
      if (context.audioWorklet && typeof AudioWorkletNode !== "undefined") {
        await context.audioWorklet.addModule("/audio-capture-worklet.js");
        const node = new AudioWorkletNode(context, "runeweaver-capture-processor");
        node.port.onmessage = (event: MessageEvent<Float32Array>) => {
          if (event.data instanceof Float32Array) {
            handleSamples(event.data);
          }
        };
        source.connect(node);
        node.connect(context.destination);
        this.workletNode = node;
        this.active = true;
        return;
      }
    } catch {
      // Fall back to ScriptProcessorNode when AudioWorklet fails to load.
    }

    const scriptNode = context.createScriptProcessor(2048, 1, 1);
    scriptNode.onaudioprocess = (event) => {
      const channel = event.inputBuffer.getChannelData(0);
      handleSamples(channel.slice(0));
    };
    source.connect(scriptNode);
    scriptNode.connect(context.destination);
    this.scriptNode = scriptNode;
    this.active = true;
  }

  /** Stops capture and returns recorded audio encoded as a 16 kHz mono WAV Blob. */
  stop(): Blob {
    const rate = this.sampleRate;
    const merged = mergePCMChunks(this.chunks);
    this.teardown();
    return encodePCMToWavBlob(merged, rate);
  }

  /** Clears buffered samples without stopping capture (used between Voice Mode utterances). */
  clearBuffer(): void {
    this.chunks = [];
  }

  /** Stops capture and discards buffered audio. */
  cancel(): void {
    this.teardown();
  }

  private teardown(): void {
    this.active = false;
    this.chunks = [];
    if (this.workletNode) {
      try {
        this.workletNode.port.onmessage = null;
        this.workletNode.disconnect();
      } catch {
        // Ignore teardown errors on already-closed nodes.
      }
      this.workletNode = null;
    }
    if (this.scriptNode) {
      try {
        this.scriptNode.onaudioprocess = null;
        this.scriptNode.disconnect();
      } catch {
        // Ignore teardown errors on already-closed nodes.
      }
      this.scriptNode = null;
    }
    if (this.source) {
      try {
        this.source.disconnect();
      } catch {
        // Ignore teardown errors.
      }
      this.source = null;
    }
    if (this.stream) {
      for (const track of this.stream.getTracks()) {
        track.stop();
      }
      this.stream = null;
    }
    if (this.context) {
      const ctx = this.context;
      this.context = null;
      void ctx.close().catch(() => {});
    }
  }
}
