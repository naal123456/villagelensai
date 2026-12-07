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

async function talkHarness(config, {workletAvailable = true, openOnLoad = false, testerId = 'a3'} = {}) {
  const elements = new Map();
  const sockets = [];
  const worklets = [];
  const played = [];
  const timers = new Map();
  const replacedUrls = [];
  let stoppedTracks = 0;
  let contextsClosed = 0;
  let timerId = 0;
  function element(id) {
    if (!elements.has(id)) {
      elements.set(id, {
        hidden: true, open: false, listeners: {}, parentElement: {classList: {add() {}}},
        value: id === 'talk-my-language' ? 'en' : 'auto',
        options: Object.entries({auto: 'Detect automatically', en: 'English', es: 'Spanish (Spain)',
                                 pt: 'Portuguese (Portugal)', kn: 'Kannada', hi: 'Hindi'})
          .map(([value, textContent]) => ({value, textContent})),
        get selectedOptions() { return this.options.filter(option => option.value === this.value); },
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
    window: {WebSocket: Socket, AudioContext, addEventListener() {},
             ...(workletAvailable ? {AudioWorkletNode: Worklet} : {})},
    navigator: {mediaDevices: {getUserMedia: async () => ({
      getTracks: () => [{stop() { stoppedTracks++; }}],
    })}},
    document: {getElementById: element, addEventListener() {}},
    location: {href: `https://villagelensai.com/a/?tester=${testerId}` + (openOnLoad ? '&talk=1' : ''), protocol: 'https:'},
    history: {replaceState: (_state, _title, url) => replacedUrls.push(url)},
    AudioWorkletNode: Worklet, WebSocket: Socket, URL, URLSearchParams, ArrayBuffer, DataView,
    fetch: async endpoint => {
      assert.equal(endpoint, `/api/talk/config?tester=${testerId}`);
      return {ok: true, json: async () => config};
    },
    setTimeout: callback => { timers.set(++timerId, callback); return timerId; },
    clearTimeout: id => timers.delete(id),
  });
  vm.runInContext(readScript('talk.js'), context);
  context.initializeTalk({
    testerId, openOnLoad, stop() {}, stopSpeech() {}, preparePlayback() {}, setAudioSessionType() {},
    playAudio: async bytes => { played.push(bytes); return true; },
  });
  await new Promise(resolve => setImmediate(resolve));
  return {element, sockets, worklets, played, timers, replacedUrls,
          stopped: () => stoppedTracks, closed: () => contextsClosed};
}

test('disabled conversation leaves the launcher hidden', async () => {
  const app = await talkHarness({enabled: false});
  assert.equal(app.element('talk-open').hidden, true);
  assert.equal(app.sockets.length, 0);
});

test('A1 and A10 can start Live Talk from the normal reader', async () => {
  for (const testerId of ['a1', 'a10']) {
    const app = await talkHarness({enabled: true}, {testerId});
    assert.equal(app.element('talk-open').hidden, false);
    app.element('talk-open').onclick();
    assert.equal(app.element('talk-panel').open, true);
    assert.equal(app.element('talk-turn-controls').hidden, false);
    assert.equal(app.element('talk-status').textContent, '');
    await app.element('talk-listen').onclick();
    sendMicrophone(app, 1800, 2);
    const endpoint = new URL(app.sockets[0].url);
    assert.equal(endpoint.searchParams.get('tester'), testerId);
    app.element('talk-close').onclick();
  }
});

test('a one-tap Talk link opens the enrolled dialog without starting recording', async () => {
  const app = await talkHarness({enabled: true}, {openOnLoad: true});
  assert.deepEqual(app.replacedUrls, ['/a/?tester=a3']);
  assert.equal(app.element('talk-panel').open, true);
  assert.equal(app.element('talk-turn-controls').hidden, false);
  assert.equal(app.sockets.length, 0);
});

test('Live Talk explains unsupported browser audio instead of hiding the button', async () => {
  const app = await talkHarness({enabled: true}, {workletAvailable: false});
  assert.equal(app.element('talk-open').hidden, false);
  app.element('talk-open').onclick();
  assert.match(app.element('talk-status').textContent, /browser that can access your microphone/);
  assert.equal(app.element('talk-turn-controls').hidden, true);
  await app.element('talk-listen').onclick();
  assert.equal(app.sockets.length, 0);
});

function microphoneFrame(level) {
  const buffer = new ArrayBuffer(3200);
  const frame = new DataView(buffer);
  for (let offset = 0; offset < buffer.byteLength; offset += 2) frame.setInt16(offset, level, true);
  return buffer;
}

function sendMicrophone(app, level, count) {
  for (let i = 0; i < count; i++) {
    app.worklets[0].port.onmessage({data: microphoneFrame(level)});
  }
}

test('one listening tap detects an utterance, plays the reply and listens for the next speaker', async () => {
  const app = await talkHarness({enabled: true});
  app.element('talk-open').onclick();
  await app.element('talk-listen').onclick();
  assert.equal(app.element('talk-listen').textContent, 'Stop listening');
  sendMicrophone(app, 0, 10);
  assert.equal(app.sockets.length, 0);
  sendMicrophone(app, 1800, 2);
  const first = app.sockets[0];
  assert.equal(first.url, 'wss://villagelensai.com/api/talk/turn?tester=a3&my_language=en&other_language=auto&reply_language=');
  assert.equal(first.sent.length, 0);
  first.event({type: 'ready', seconds: 15});
  assert.equal(first.sent.length, 4);
  sendMicrophone(app, 1800, 3);
  sendMicrophone(app, 0, 7);
  assert.equal(first.sent.at(-1), 'finish');
  first.event({type: 'partial', text: 'Buenos'});
  assert.equal(app.element('talk-source').textContent, 'Buenos');
  first.event({type: 'processing'});
  first.event({type: 'transcript', text: 'Buenos días.', source: 'es'});
  first.event({type: 'translation', text: 'Good morning.', target: 'en'});
  first.event(new ArrayBuffer(100));
  first.event({type: 'done'});
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(app.played.length, 1);
  assert.equal(app.closed(), 0);
  assert.equal(app.stopped(), 0);
  assert.equal(app.element('talk-translation').textContent, 'Good morning.');
  assert.equal(app.element('talk-source-label').textContent, 'Heard (Spanish (Spain))');
  assert.equal(app.element('talk-translation-label').textContent, 'Translation (English)');
  await app.element('talk-replay').onclick();
  assert.equal(app.played.length, 2);
  sendMicrophone(app, 1800, 2);
  assert.equal(app.sockets.length, 2);
  assert.equal(new URL(app.sockets[1].url).searchParams.get('reply_language'), 'es');
  assert.equal(app.worklets.length, 1);
  await app.element('talk-listen').onclick();
  assert.equal(app.sockets[1].readyState, 3);
  assert.equal(app.closed(), 1);
  assert.equal(app.timers.size, 0);
});

test('a chosen Kannada and Hindi pair is sent without a speaker selection', async () => {
  const app = await talkHarness({enabled: true});
  app.element('talk-open').onclick();
  app.element('talk-my-language').value = 'kn';
  app.element('talk-language').value = 'hi';
  app.element('talk-my-language').onchange();
  await app.element('talk-listen').onclick();
  sendMicrophone(app, 1600, 2);
  const endpoint = new URL(app.sockets[0].url);
  assert.equal(endpoint.searchParams.get('my_language'), 'kn');
  assert.equal(endpoint.searchParams.get('other_language'), 'hi');
  assert.equal(endpoint.searchParams.has('source'), false);
  app.element('talk-close').onclick();
  assert.equal(app.sockets[0].readyState, 3);
  assert.equal(app.closed(), 1);
  assert.ok(app.stopped() > 0);
  assert.equal(app.timers.size, 0);
  assert.equal(app.element('talk-source').textContent, '');
});
