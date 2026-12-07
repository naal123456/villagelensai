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
    ['async function readForUser(', 'async function selectWord('],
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
