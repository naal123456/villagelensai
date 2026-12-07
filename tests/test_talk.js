const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const readScript = name => fs.readFileSync(path.join(__dirname, '../web/a', name), 'utf8');

test('worklet transmits bounded 16 kHz little-endian PCM and flushes the last samples', () => {
  const messages = [];
  let Processor;
  class BaseProcessor {
    port = {postMessage: value => messages.push(value)};
  }
  vm.runInNewContext(readScript('talk-microphone.js'), {
    sampleRate: 48000, AudioWorkletProcessor: BaseProcessor,
    registerProcessor: (name, type) => { Processor = type; },
  });
  const microphone = new Processor();
  assert.equal(microphone.process([[new Float32Array(4800).fill(0.5)]]), true);
  microphone.process([[new Float32Array(6).fill(-1)]]);
  microphone.port.onmessage({data: 'finish'});
  assert.equal(messages[0].byteLength, 3200);
  assert.equal(new DataView(messages[0]).getInt16(0, true), 16384);
  assert.equal(messages[1].byteLength, 4);
  assert.equal(new DataView(messages[1]).getInt16(2, true), -32768);
  assert.equal(messages[2], 'finished');
  assert.equal(microphone.process([[new Float32Array(4800)]]), false);
});

async function talkHarness(enabled) {
  const elements = new Map();
  const sockets = [];
  const worklets = [];
  const played = [];
  const timers = new Map();
  let stoppedTracks = 0;
  let contextsClosed = 0;
  let timerId = 0;
  function element(id) {
    if (!elements.has(id)) {
      elements.set(id, {
        hidden: true, open: false, listeners: {},
        value: 'pt', selectedOptions: [{textContent: 'Portuguese (Portugal)'}],
        addEventListener(kind, fn) { this.listeners[kind] = fn; },
        showModal() { this.open = true; },
        close() { this.open = false; this.listeners.close(); },
      });
    }
    return elements.get(id);
  }
  class Socket {
    static OPEN = 1;
    readyState = Socket.OPEN;
    bufferedAmount = 0;
    sent = [];
    constructor(url) { this.url = String(url); sockets.push(this); }
    send(value) { this.sent.push(value); }
    close() { this.readyState = 3; }
    event(value) { this.onmessage({data: value instanceof ArrayBuffer ? value : JSON.stringify(value)}); }
  }
  class AudioContext {
    audioWorklet = {addModule: async () => {}};
    destination = {};
    state = 'running';
    async resume() {}
    createMediaStreamSource() { return {connect() {}, disconnect() {}}; }
    async close() { this.state = 'closed'; contextsClosed++; }
  }
  class Worklet {
    port = {postMessage: () => {}, close() {}};
    constructor() { worklets.push(this); }
    connect() {}
    disconnect() {}
  }
  const context = vm.createContext({
    window: {WebSocket: Socket, AudioWorkletNode: Worklet, AudioContext, addEventListener() {}},
    navigator: {mediaDevices: {getUserMedia: async () => ({
      getTracks: () => [{stop() { stoppedTracks++; }}],
    })}},
    document: {getElementById: element, addEventListener() {}},
    location: {href: 'https://villagelensai.com/a/?tester=a3', protocol: 'https:'},
    AudioWorkletNode: Worklet, WebSocket: Socket, URL, URLSearchParams, ArrayBuffer,
    fetch: async () => ({ok: true, json: async () => ({enabled})}),
    setTimeout: callback => { timers.set(++timerId, callback); return timerId; },
    clearTimeout: id => timers.delete(id),
  });
  vm.runInContext(readScript('talk.js'), context);
  context.initializeTalk({
    stop() {}, stopSpeech() {}, preparePlayback() {}, setAudioSessionType() {},
    playAudio: async bytes => { played.push(bytes); return true; },
  });
  await new Promise(resolve => setImmediate(resolve));
  return {element, sockets, worklets, played, timers, stopped: () => stoppedTracks, closed: () => contextsClosed};
}

test('disabled conversation leaves the launcher hidden', async () => {
  const app = await talkHarness(false);
  assert.equal(app.element('talk-open').hidden, true);
  assert.equal(app.sockets.length, 0);
});

test('a Portuguese-to-English turn sends live PCM, closes the mic and reuses audio for replay', async () => {
  const app = await talkHarness(true);
  assert.equal(app.element('talk-open').hidden, false);
  app.element('talk-open').onclick();
  await app.element('talk-theirs').onclick();
  const socket = app.sockets[0];
  assert.equal(socket.url, 'wss://villagelensai.com/api/talk/turn?source=pt&target=en');
  socket.event({type: 'ready', seconds: 15});
  const frame = new ArrayBuffer(3200);
  app.worklets[0].port.onmessage({data: frame});
  socket.event({type: 'partial', text: 'Bom'});
  assert.equal(app.element('talk-source').textContent, 'Bom');
  await app.element('talk-theirs').onclick();
  app.worklets[0].port.onmessage({data: 'finished'});
  assert.deepEqual(socket.sent, [frame, 'finish']);
  assert.ok(app.stopped() > 0);
  assert.equal(app.closed(), 1);
  socket.event({type: 'processing'});
  socket.event({type: 'transcript', text: 'Bom dia.'});
  socket.event({type: 'translation', text: 'Good morning.'});
  const audio = new ArrayBuffer(100);
  socket.event(audio);
  socket.event({type: 'done'});
  assert.equal(app.element('talk-translation').textContent, 'Good morning.');
  assert.equal(app.played.length, 1);
  await app.element('talk-replay').onclick();
  assert.equal(app.played.length, 2);
  assert.equal(app.sockets.length, 1);
  assert.equal(app.timers.size, 0);
});

test('closing Talk terminates the turn and clears the captions', async () => {
  const app = await talkHarness(true);
  app.element('talk-open').onclick();
  await app.element('talk-mine').onclick();
  app.sockets[0].event({type: 'ready', seconds: 15});
  app.sockets[0].event({type: 'partial', text: 'Hello'});
  app.element('talk-close').onclick();
  assert.equal(app.element('talk-source').textContent, '');
  assert.equal(app.sockets[0].readyState, 3);
  assert.equal(app.closed(), 1);
  assert.ok(app.stopped() > 0);
  assert.equal(app.timers.size, 0);
});
