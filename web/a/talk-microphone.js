class TalkMicrophone extends AudioWorkletProcessor {
  constructor() {
    super();
    this.phase = 0;
    this.sum = 0;
    this.count = 0;
    this.frame = new DataView(new ArrayBuffer(3200));
    this.length = 0;
    this.finished = false;
    this.port.onmessage = event => {
      if (event.data !== 'finish' || this.finished) return;
      this.finished = true;
      this.sendFrame();
      this.port.postMessage('finished');
    };
  }

  sendFrame() {
    if (!this.length) return;
    const buffer = this.length === this.frame.byteLength ?
      this.frame.buffer : this.frame.buffer.slice(0, this.length);
    this.port.postMessage(buffer, [buffer]);
    this.frame = new DataView(new ArrayBuffer(3200));
    this.length = 0;
  }

  process(inputs) {
    if (this.finished) return false;
    const input = inputs[0]?.[0];
    if (!input) return true;
    for (const sample of input) {
      this.phase += 16000;
      this.sum += sample;
      this.count++;
      if (this.phase < sampleRate) continue;
      const average = Math.max(-1, Math.min(1, this.sum / this.count));
      const pcm = Math.round(average * (average < 0 ? 32768 : 32767));
      while (this.phase >= sampleRate) {
        this.phase -= sampleRate;
        this.frame.setInt16(this.length, pcm, true);
        this.length += 2;
        if (this.length === this.frame.byteLength) this.sendFrame();
      }
      this.sum = 0;
      this.count = 0;
    }
    return true;
  }
}

registerProcessor('talk-microphone', TalkMicrophone);
