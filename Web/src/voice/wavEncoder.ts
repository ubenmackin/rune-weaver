// Rune Weaver Voice — Pure 16 kHz mono 16-bit PCM RIFF WAV encoder.

export const TARGET_SAMPLE_RATE = 16000;

/** Computes normalized root-mean-square energy in [0, 1]. */
export function computeRMS(samples: Float32Array): number {
  if (samples.length === 0) return 0;
  let sum = 0;
  for (let i = 0; i < samples.length; i++) {
    const s = samples[i];
    sum += s * s;
  }
  return Math.sqrt(sum / samples.length);
}

/** Concatenates multiple Float32Array chunks into a single contiguous array. */
export function mergePCMChunks(chunks: readonly Float32Array[]): Float32Array {
  let total = 0;
  for (const chunk of chunks) total += chunk.length;
  const merged = new Float32Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    merged.set(chunk, offset);
    offset += chunk.length;
  }
  return merged;
}

/** Downsamples mono Float32 PCM using box-averaging for alias-reduced speech capture. */
export function downsamplePCM(
  input: Float32Array,
  inputSampleRate: number,
  targetSampleRate: number = TARGET_SAMPLE_RATE,
): Float32Array {
  if (input.length === 0 || inputSampleRate <= 0 || targetSampleRate <= 0) {
    return new Float32Array(0);
  }
  if (inputSampleRate === targetSampleRate) {
    return input;
  }
  const ratio = inputSampleRate / targetSampleRate;
  const outputLength = Math.max(1, Math.floor(input.length / ratio));
  const output = new Float32Array(outputLength);
  let outputOffset = 0;
  let inputOffset = 0;
  while (outputOffset < outputLength) {
    const nextInputOffset = Math.min(
      input.length,
      Math.round((outputOffset + 1) * ratio),
    );
    let sum = 0;
    let count = 0;
    for (let i = inputOffset; i < nextInputOffset; i++) {
      sum += input[i];
      count += 1;
    }
    output[outputOffset] = count > 0 ? sum / count : 0;
    outputOffset += 1;
    inputOffset = nextInputOffset;
  }
  return output;
}

/** Encodes mono Float32 PCM samples into a 16-bit 16 kHz RIFF WAVE ArrayBuffer. */
export function encodePCMToWavBuffer(
  samples: Float32Array,
  inputSampleRate: number,
  targetSampleRate: number = TARGET_SAMPLE_RATE,
): ArrayBuffer {
  const pcm = downsamplePCM(samples, inputSampleRate, targetSampleRate);
  const dataBytes = pcm.length * 2;
  const buffer = new ArrayBuffer(44 + dataBytes);
  const view = new DataView(buffer);

  writeASCII(view, 0, "RIFF");
  view.setUint32(4, 36 + dataBytes, true);
  writeASCII(view, 8, "WAVE");
  writeASCII(view, 12, "fmt ");
  view.setUint32(16, 16, true); // PCM chunk size
  view.setUint16(20, 1, true); // PCM format
  view.setUint16(22, 1, true); // Mono
  view.setUint32(24, targetSampleRate, true);
  view.setUint32(28, targetSampleRate * 2, true); // Byte rate
  view.setUint16(32, 2, true); // Block align
  view.setUint16(34, 16, true); // Bits per sample
  writeASCII(view, 36, "data");
  view.setUint32(40, dataBytes, true);

  let offset = 44;
  for (let i = 0; i < pcm.length; i++) {
    const clamped = Math.max(-1, Math.min(1, pcm[i]));
    const int16 = clamped < 0 ? Math.round(clamped * 0x8000) : Math.round(clamped * 0x7fff);
    view.setInt16(offset, int16, true);
    offset += 2;
  }
  return buffer;
}

/** Encodes mono Float32 PCM samples into a browser Blob typed `audio/wav`. */
export function encodePCMToWavBlob(
  samples: Float32Array,
  inputSampleRate: number,
  targetSampleRate: number = TARGET_SAMPLE_RATE,
): Blob {
  return new Blob(
    [encodePCMToWavBuffer(samples, inputSampleRate, targetSampleRate)],
    { type: "audio/wav" },
  );
}

function writeASCII(view: DataView, offset: number, text: string): void {
  for (let i = 0; i < text.length; i++) {
    view.setUint8(offset + i, text.charCodeAt(i));
  }
}
