// Rune Weaver Voice — Adaptive client-side Voice Activity Detector with barge-in support.

import { computeRMS, mergePCMChunks } from "./wavEncoder";

export interface VADOptions {
  sampleRate: number;
  baseThreshold?: number;
  bargeInMultiplier?: number;
  silenceHangoverMs?: number;
  minSpeechMs?: number;
  maxUtteranceMs?: number;
  preSpeechBufferMs?: number;
  bargeInSustainMs?: number;
}

export type VADEvent =
  | { type: "none"; rms: number }
  | { type: "speech_start"; rms: number }
  | { type: "barge_in"; rms: number }
  | { type: "utterance"; samples: Float32Array; durationMs: number; rms: number };

/** Deterministic frame-by-frame voice activity detector suitable for real-time capture and tests. */
export class VADDetector {
  private readonly sampleRate: number;
  private readonly baseThreshold: number;
  private readonly bargeInMultiplier: number;
  private readonly silenceHangoverMs: number;
  private readonly minSpeechMs: number;
  private readonly maxUtteranceMs: number;
  private readonly preSpeechMaxSamples: number;
  private readonly bargeInSustainMs: number;

  private noiseFloor = 0.008;
  private speaking = false; // Agent is currently playing TTS audio.
  private inSpeech = false;
  private speechMs = 0;
  private silenceMs = 0;
  private bargeInAccumMs = 0;

  private preSpeechChunks: Float32Array[] = [];
  private preSpeechSamples = 0;
  private utteranceChunks: Float32Array[] = [];

  constructor(options: VADOptions) {
    this.sampleRate = Math.max(8000, options.sampleRate);
    this.baseThreshold = options.baseThreshold ?? 0.022;
    this.bargeInMultiplier = options.bargeInMultiplier ?? 2.4;
    this.silenceHangoverMs = options.silenceHangoverMs ?? 1100;
    this.minSpeechMs = options.minSpeechMs ?? 300;
    this.maxUtteranceMs = options.maxUtteranceMs ?? 60_000;
    const preMs = options.preSpeechBufferMs ?? 300;
    this.preSpeechMaxSamples = Math.round((this.sampleRate * preMs) / 1000);
    this.bargeInSustainMs = options.bargeInSustainMs ?? 240;
  }

  /** Marks whether the assistant is currently outputting audio so barge-in uses a higher threshold. */
  setAssistantSpeaking(speaking: boolean): void {
    this.speaking = speaking;
    if (speaking) {
      this.bargeInAccumMs = 0;
    }
  }

  /** Clears buffered speech state while preserving the calibrated noise floor. */
  reset(): void {
    this.inSpeech = false;
    this.speechMs = 0;
    this.silenceMs = 0;
    this.bargeInAccumMs = 0;
    this.preSpeechChunks = [];
    this.preSpeechSamples = 0;
    this.utteranceChunks = [];
  }

  /** Feeds one mono PCM frame and emits any speech-start, barge-in, or completed utterance event. */
  processFrame(frame: Float32Array): VADEvent {
    const rms = computeRMS(frame);
    const frameMs = (frame.length / this.sampleRate) * 1000;
    const dynamicThreshold = Math.max(this.baseThreshold, this.noiseFloor * 3.0);

    if (this.speaking && !this.inSpeech) {
      const bargeThreshold = dynamicThreshold * this.bargeInMultiplier;
      if (rms >= bargeThreshold) {
        this.pushPreSpeech(frame);
        this.bargeInAccumMs += frameMs;
        if (this.bargeInAccumMs >= this.bargeInSustainMs) {
          this.speaking = false;
          this.inSpeech = true;
          this.speechMs = this.bargeInAccumMs;
          this.silenceMs = 0;
          this.bargeInAccumMs = 0;
          this.utteranceChunks = [...this.preSpeechChunks];
          this.preSpeechChunks = [];
          this.preSpeechSamples = 0;
          return { type: "barge_in", rms };
        }
      } else {
        this.bargeInAccumMs = 0;
        this.pushPreSpeech(frame);
      }
      return { type: "none", rms };
    }

    if (!this.inSpeech) {
      if (rms >= dynamicThreshold) {
        this.inSpeech = true;
        this.speechMs = frameMs;
        this.silenceMs = 0;
        this.utteranceChunks = [...this.preSpeechChunks, frame.slice(0)];
        this.preSpeechChunks = [];
        this.preSpeechSamples = 0;
        return { type: "speech_start", rms };
      }
      // Track ambient room noise slowly when idle.
      this.noiseFloor = this.noiseFloor * 0.96 + rms * 0.04;
      this.pushPreSpeech(frame);
      return { type: "none", rms };
    }

    this.utteranceChunks.push(frame.slice(0));
    this.speechMs += frameMs;
    if (rms >= dynamicThreshold * 0.75) {
      this.silenceMs = 0;
    } else {
      this.silenceMs += frameMs;
    }

    const reachedSilence = this.silenceMs >= this.silenceHangoverMs;
    const reachedMax = this.speechMs >= this.maxUtteranceMs;
    if (reachedSilence || reachedMax) {
      const samples = mergePCMChunks(this.utteranceChunks);
      const durationMs = Math.round(this.speechMs);
      this.reset();
      if (durationMs < this.minSpeechMs && !reachedMax) {
        return { type: "none", rms };
      }
      return { type: "utterance", samples, durationMs, rms };
    }

    return { type: "none", rms };
  }

  private pushPreSpeech(frame: Float32Array): void {
    const copy = frame.slice(0);
    this.preSpeechChunks.push(copy);
    this.preSpeechSamples += copy.length;
    while (
      this.preSpeechSamples > this.preSpeechMaxSamples &&
      this.preSpeechChunks.length > 1
    ) {
      const dropped = this.preSpeechChunks.shift();
      if (dropped) this.preSpeechSamples -= dropped.length;
    }
  }
}
