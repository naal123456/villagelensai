const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const html = fs.readFileSync(path.join(__dirname, '../web/a/index.html'), 'utf8');
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];
new vm.Script(script);

function readerContext(overrides = {}) {
  const context = vm.createContext({
    englishMode: true,
    outputLanguage: 'en',
    readingGeneration: 0,
    result: null,
    activeTranslationController: null,
    lastSpokenSourceLanguage: '',
    status: {},
    current: {},
    stopSpeechOnly() {},
    activate() {},
    contextualTranslation: () => '',
    contextualWordTranslation: () => '',
    translatedWord: () => '',
    ...overrides,
  });
  for (const [start, end] of [
    ['const travelLanguages=', 'const controlIds='],
    ['function scriptLanguage(', 'function discardAudioContext('],
    ['function needsTargetTranslation(', 'function overlapScore('],
    ['function sourceLanguageForTarget(', 'async function selectWord('],
  ]) {
    const first = script.indexOf(start);
    vm.runInContext(script.slice(first, script.indexOf(end, first)), context);
  }
  return context;
}

test('photo source speech keeps accents and uses the region language', () => {
  const reader = readerContext();
  for (const [text, language, name] of [
    ['Vehículos', 'es-ES', 'Spanish'],
    ['L’Ensenyança', 'ca-ES', 'Catalan'],
    ['Saída', 'pt-PT', 'Portuguese'],
    ['المدينة القديمة', 'ar-XA', 'Arabic'],
    ['Ancienne médina', 'fr-FR', 'French'],
  ]) {
    assert.equal(reader.sourceLanguageInfo(text, language).name, name);
    const segments = reader.speechSegments(text, language);
    assert.equal(segments.length, 1);
    assert.equal(segments[0].text, text);
    assert.equal(segments[0].language, language);
  }
  assert.equal(reader.sourceLanguageInfo('Saída'), null);
  assert.equal(reader.speechSegments('ಕನ್ನಡ')[0].language, 'kn-IN');
  assert.equal(reader.speechSegments('香港')[0].language, 'cmn-CN');
  assert.equal(reader.speechSegments('سیندر وُوڈ')[0].language, 'ur-IN');
  assert.equal(reader.speechSegments('(1700)', 'fr-FR')[0].language, 'fr-FR');
  assert.equal(reader.speechSegments('( · )', 'fr-FR').length, 0);
  assert.equal(reader.needsTargetTranslation('Vehicles', 'en-IN'), false);
});

test('tap reading speaks the original and then the English translation', async () => {
  const spoken = [];
  const translations = [];
  const reader = readerContext({
    speak: async (...args) => {
      spoken.push(args);
      return true;
    },
  });
  reader.translateOnDemand = async (text, language) => {
    translations.push({text, language});
    return 'Strong currents';
  };

  assert.equal(await reader.readForUser({text: 'CORRENTES FORTES', language: 'pt-PT'}, true), true);
  assert.deepEqual(translations, [{text: 'CORRENTES FORTES', language: 'pt-PT'}]);
  assert.deepEqual(spoken, [
    ['This text is in Portuguese.'],
    ['CORRENTES FORTES', 'pt-PT'],
    ['In English, this means: Strong currents'],
  ]);
});

test('tap reading uses the language of the text line and suppresses duplicate translations', async () => {
  const spoken = [];
  const line = {id: 'line-1', language: 'ca-ES'};
  const reader = readerContext({
    result: {lines: [line]},
    lineForWord: () => line,
    contextualWordTranslation: () => 'Barcelona',
    speak: async (...args) => {
      spoken.push(args);
      return true;
    },
  });
  reader.translateOnDemand = async (text, language) => {
    assert.equal(text, 'Barcelona');
    assert.equal(language, 'ca-ES');
    return 'Barcelona.';
  };

  await reader.readForUser({text: 'Barcelona', language: 'en-IN', line_id: line.id});
  assert.deepEqual(spoken, [['This text is in Catalan.'], ['Barcelona', 'ca-ES']]);
  assert.equal(reader.current.textContent, undefined);
});

test('a known Tifinagh line reads its English meaning in place of OCR digits', async () => {
  const spoken = [];
  const displays = [];
  const lineId = 'vision-line-1';
  const reader = readerContext({
    result: {transcription_kn: [{line_ids: [lineId], text_kn: 'Tifinagh text for “Port”'}]},
    lineForWord: () => null,
    activate: (target, text) => displays.push(text),
    speak: async (...args) => { spoken.push(args); return true; },
  });
  await reader.readForUser({line_id: lineId, text: '138'});
  await reader.readForUser({line_ids: [lineId], text: '° 0 ° 138'}, true);
  assert.deepEqual(spoken, [['Tifinagh text for “Port”'], ['Tifinagh text for “Port”']]);
  assert.deepEqual(displays, ['Tifinagh text for “Port”', 'Tifinagh text for “Port”']);

  await reader.readForUser({line_id: 'vision-line-2', text: '138'});
  assert.deepEqual(spoken[2], ['138', '']);
});

test('a new action clears out old answers and resets the microphone', () => {
  const micStatus = {hidden: false, textContent: 'Answer ready.', dataset: {state: 'ready'}};
  const current = {textContent: 'Old translation'};
  const conversation = {hidden: false};
  const status = {textContent: 'Old answer'};
  const askButton = {textContent: '⏳', classList: {remove() {}}};
  const begin = script.indexOf('function stop(keepControl=');
  const segment = script.slice(begin, script.indexOf('function resetQuality(', begin));
  const reader = vm.createContext({
    micStatus, current, conversation, status, askButton,
    playbackGeneration: 0, readingGeneration: 0, lastSpokenSourceLanguage: '',
    activeTranslationController: null, recordingTimer: 0, activeRecorder: null, mode: 'sentence',
    stopSpeechOnly() {}, stopMicTimer() {}, clearTimeout() {}, clearControls() {},
    stage: {classList: {remove() {}}},
    document: {querySelectorAll: () => []}, overlay: {querySelectorAll: () => []},
  });
  vm.runInContext(segment, reader);
  reader.stop();
  assert.equal(micStatus.hidden, true);
  assert.equal(micStatus.textContent, '');
  assert.equal(current.textContent, '');
  assert.equal(status.textContent, '');
  assert.equal(conversation.hidden, true);
  assert.equal(askButton.textContent, '🎤');
  assert.equal(reader.playbackGeneration, 1);
});

test('a microphone answer arriving after navigation cannot replace the new photo', async () => {
  const begin = script.indexOf('async function askImageQuestion(');
  const segment = script.slice(begin, script.indexOf("$('mode-word').onclick", begin));
  let acceptAnswer, markUpload;
  const uploading = new Promise(resolve => { markUpload = resolve; });
  const pending = new Promise(resolve => { acceptAnswer = resolve; });
  const item = {kind: 'capture', id: 'a'.repeat(32), retained: true};
  const current = {}, status = {}, spoken = [];
  class Recorder {
    start() {
      queueMicrotask(() => {
        this.ondataavailable({data: new Blob(['voice'])});
        this.onstop();
      });
    }
  }
  const reader = vm.createContext({
    current, status, englishMode: true, activeControl: 'ask', playbackGeneration: 1,
    gallery: [item], galleryIndex: 0, activeRecorder: null, recordingTimer: 0, micTimerId: 0,
    askButton: {classList: {add() {}, remove() {}}}, MediaRecorder: Recorder, Blob, FormData,
    navigator: {mediaDevices: {getUserMedia: async () => ({getTracks: () => [{stop() {}}]})}},
    fetch: () => { markUpload(); return pending; },
    setTimeout, clearTimeout,
    speak: async text => spoken.push(text),
    startAction: () => true, finishAction() {}, startMicTimer() {}, showMic() {},
    restoreQuestionFocus() {}, track() {}, setAudioSessionType() {}, testerHeaders: () => ({}),
  });
  vm.runInContext(segment, reader);
  const question = reader.askImageQuestion();
  await uploading;
  reader.playbackGeneration++;
  reader.activeControl = 'mode-word';
  current.textContent = 'New photo';
  status.textContent = 'Tap a word.';
  acceptAnswer({ok: true, json: async () => ({answer_kn: 'Old answer'})});
  await question;
  assert.equal(current.textContent, 'New photo');
  assert.equal(status.textContent, 'Tap a word.');
  assert.deepEqual(spoken, []);
  assert.equal(item.conversation, undefined);
});

test('the reading tap selects media playback and replaces an interrupted audio context', async () => {
  const begin = script.indexOf('function discardAudioContext(');
  const segment = script.slice(begin, script.indexOf('function showKannadaVoiceError(', begin));
  const activity = [];
  class AudioContext {
    state = 'suspended';
    async resume() {
      activity.push('resume');
      this.state = 'running';
    }
    createBufferSource() {
      return {connect() {}, start() { activity.push('start'); }};
    }
    createBuffer() { return {}; }
  }
  const audioSession = {type: 'auto'};
  const reader = vm.createContext({
    window: {AudioContext}, navigator: {audioSession}, activeControl: 'mode-word',
    audioContext: {state: 'interrupted', close: async () => { activity.push('close'); }},
    activeAudioSource: null, activeAudioResolve: null, speechAudioCache: new Map(),
    setTimeout, clearTimeout,
  });
  vm.runInContext(segment, reader);
  await reader.unlockAudioPlayback();
  assert.equal(audioSession.type, 'playback');
  assert.deepEqual(activity, ['close', 'resume', 'start']);
  assert.equal(reader.audioContext.state, 'running');

  reader.activeControl = 'ask';
  audioSession.type = 'auto';
  await reader.unlockAudioPlayback();
  assert.equal(audioSession.type, 'auto');
  assert.deepEqual(activity, ['close', 'resume', 'start']);
});

test('an audio context awaiting activation cannot keep the reader waiting indefinitely', async () => {
  const begin = script.indexOf('function discardAudioContext(');
  const segment = script.slice(begin, script.indexOf('function showKannadaVoiceError(', begin));
  const context = {state: 'suspended', resume: () => new Promise(() => {})};
  const reader = vm.createContext({
    window: {AudioContext: class {}}, audioContext: context,
    setTimeout: callback => queueMicrotask(callback), clearTimeout() {},
  });
  vm.runInContext(segment, reader);
  assert.equal(await reader.ensureAudioContext(), null);
  assert.equal(reader.audioContext, context);
});

test('the saved image explanation stays visible when speech fails', async () => {
  const begin = script.indexOf('async function explainGlobal(');
  const segment = script.slice(begin, script.indexOf('function translatedWord(', begin));
  const current = {}, status = {};
  const reader = vm.createContext({
    current, status, englishMode: true, playbackGeneration: 1, activeControl: 'infer-global',
    result: {brief_spoken_kn: 'A historical decree.', spoken_sections: [{text_kn: 'The heading is French.'}]},
    startAction: () => true, ensureContext: async () => true, activate() {},
    speak: async () => false, finishAction() {}, track() {},
  });
  vm.runInContext(segment, reader);
  await reader.explainGlobal();
  assert.equal(current.textContent, 'A historical decree.\n\nThe heading is French.');
  assert.match(status.textContent, /Audio unavailable/);
});

test('Home Screen button displays and speaks installation guidance in the selected language', async () => {
  const start = script.indexOf('let installPrompt=null;');
  const handler = script.slice(start, script.indexOf("window.addEventListener('pagehide'", start));
  for (const englishMode of [true, false]) {
    for (const [userAgent, outcome, expectedEnglish] of [
      ['iPhone Safari', null, /In Safari, tap Share, then Add to Home Screen/],
      ['Android Chrome', null, /In Chrome, open the menu/],
      ['Android Chrome', 'accepted', /Added to your Home Screen/],
      ['Android Chrome', 'dismissed', /Installation cancelled/],
    ]) {
      const listeners = new Map();
      const button = {classList: {add() {}}};
      const spoken = [];
      const status = {};
      vm.runInNewContext(handler, {
        englishMode,
        activeControl: '',
        status,
        navigator: {userAgent},
        window: {addEventListener: (event, listener) => listeners.set(event, listener)},
        $: () => button,
        stop() {},
        working() {},
        finishAction() {},
        speakRaw: text => spoken.push(text),
      });
      if (outcome) {
        listeners.get('beforeinstallprompt')({
          preventDefault() {},
          prompt: async () => {},
          userChoice: Promise.resolve({outcome}),
        });
      }
      await button.onclick();
      assert.deepEqual(spoken, [status.textContent]);
      if (englishMode) {
        assert.match(status.textContent, expectedEnglish);
        assert.doesNotMatch(status.textContent, /\p{Script=Kannada}/u);
      } else {
        assert.match(status.textContent, /\p{Script=Kannada}/u);
        assert.doesNotMatch(status.textContent, /[A-Za-z]/);
      }
    }
  }
});
