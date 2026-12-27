// Rune Weaver Dashboard — CSP-safe AudioWorklet capturing mono Float32 PCM frames.

class RuneWeaverCaptureProcessor extends AudioWorkletProcessor {
  constructor() {
    super();
    this._bufferSize = 2048;
    this._buffer = new Float32Array(this._bufferSize);
    this._offset = 0;
  }

  process(inputs) {
    const input = inputs[0];
    if (!input || !input[0]) return true;
    const channel = input[0];
    let index = 0;
    while (index < channel.length) {
      const remaining = this._bufferSize - this._offset;
      const count = Math.min(remaining, channel.length - index);
      this._buffer.set(channel.subarray(index, index + count), this._offset);
      this._offset += count;
      index += count;
      if (this._offset >= this._bufferSize) {
        const frame = this._buffer.slice(0);
        this.port.postMessage(frame, [frame.buffer]);
        this._offset = 0;
      }
    }
    return true;
  }
}

registerProcessor("runeweaver-capture-processor", RuneWeaverCaptureProcessor);
