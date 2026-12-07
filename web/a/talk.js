function initializeTalk({testerId, openOnLoad, stop, stopSpeech, preparePlayback, setAudioSessionType, playAudio}) {
  const launcher = document.getElementById('talk-open');
  const panel = document.getElementById('talk-panel');
  const myLanguage = document.getElementById('talk-my-language');
  const language = document.getElementById('talk-language');
  const listenButton = document.getElementById('talk-listen');
  const status = document.getElementById('talk-status');
  const captions = document.getElementById('talk-captions');
  const source = document.getElementById('talk-source');
  const translation = document.getElementById('talk-translation');
  const replay = document.getElementById('talk-replay');
  const turnControls = document.getElementById('talk-turn-controls');
  const enrollmentForm = document.getElementById('talk-enrollment');
  const enrollmentLink = document.getElementById('talk-enrollment-link');
  const enrollmentSubmit = document.getElementById('talk-enrollment-submit');
  const supported = 'WebSocket' in window && 'AudioWorkletNode' in window &&
    (window.AudioContext || window.webkitAudioContext) && navigator.mediaDevices?.getUserMedia;
  const browserMessage = 'Use a browser that can access your microphone to start Live Talk.';
  const enrollmentMessage = `Open your signed ${testerId.toUpperCase()} link in this browser, or paste it here.`;
  const page = new URL(location.href);
  const configEndpoint = `/api/talk/config?${new URLSearchParams({tester: testerId})}`;

  let session = null;
  let lastAudio = null;
  let enrolled = false;
  let enrollmentRequired = false;
  const maxSessionMs = 60000;
  const maxTurns = 6;
  // The microphone worklet sends 100 ms PCM frames.
  const preRollFrames = 4;
  const maxTurnFrames = 140;
  const pauseFrames = 7;
  const errors = {
    TALK_BUSY: 'Another conversation is active. Try again shortly.',
    NO_SPEECH: 'No speech was heard. Try a full phrase.',
    LANGUAGE_UNDETECTED: 'Could not tell which language was spoken. Try a full phrase.',
    CHOOSE_OTHER_LANGUAGE: 'Choose the other language to speak first.',
    SPEECH_UNAVAILABLE: 'The translation is ready. Audio is unavailable.',
    TRANSLATION_UNAVAILABLE: 'Could not translate this turn.',
  };

  function updateButtons() {
    for (const option of language.options) option.disabled = option.value === myLanguage.value;
    if (language.value === myLanguage.value) language.value = 'auto';
    myLanguage.disabled = language.disabled = Boolean(session);
    listenButton.textContent = session ? 'Stop listening' : 'Start listening';
  }

  function setMicrophone(active, enabled) {
    active.stream?.getTracks().forEach(track => { track.enabled = enabled; });
  }

  function resumeListening(active, message = 'Listening…') {
    if (session !== active) return;
    if (active.turns >= maxTurns) {
      stopListening(active, 'Conversation paused. Tap Start listening to continue.');
      return;
    }
    active.paused = false;
    active.preRoll = [];
    active.loudFrames = 0;
    setMicrophone(active, true);
    if (active.context.state !== 'running') active.context.resume().catch(() => {});
    status.textContent = message;
  }

  function closeTurn(active) {
    const turn = active.turn;
    if (!turn) return;
    active.turn = null;
    clearTimeout(turn.timer);
    turn.socket.close();
  }

  function stopListening(active, message = '') {
    if (session !== active) return;
    session = null;
    clearTimeout(active.timer);
    closeTurn(active);
    active.stream?.getTracks().forEach(track => track.stop());
    if (active.microphone) {
      active.microphone.port.close();
      active.microphone.disconnect();
    }
    active.input?.disconnect();
    if (active.context && active.context.state !== 'closed') active.context.close().catch(() => {});
    stopSpeech();
    setAudioSessionType('playback');
    updateButtons();
    status.textContent = message;
  }

  async function play(bytes, active = null) {
    if (!bytes || !panel.open) return;
    if (active) {
      active.paused = true;
      setMicrophone(active, false);
    }
    const played = await playAudio(bytes.slice(0), Boolean(active));
    if (active) {
      resumeListening(active, played ? 'Listening…' : 'Listening… Tap Replay to hear the translation.');
    } else if (!played && panel.open && lastAudio === bytes) {
      status.textContent = 'Tap Replay translation to hear the audio.';
    }
  }

  function flushTurn(active, turn) {
    if (!turn.ready || turn.socket.readyState !== WebSocket.OPEN) return;
    for (const frame of turn.frames) {
      if (turn.socket.bufferedAmount > 64000) {
        stopListening(active, 'The connection is too slow. Try again.');
        return;
      }
      turn.socket.send(frame);
    }
    turn.frames = [];
    if (turn.complete && !turn.finishSent) {
      turn.finishSent = true;
      turn.socket.send('finish');
    }
  }

  function finishTurn(active, turn) {
    active.paused = true;
    setMicrophone(active, false);
    turn.complete = true;
    status.textContent = 'Translating…';
    flushTurn(active, turn);
  }

  function receive(active, turn, event) {
    if (session !== active || active.turn !== turn) return;
    if (event.data instanceof ArrayBuffer) {
      turn.audio = event.data;
      return;
    }
    let message;
    try { message = JSON.parse(event.data); }
    catch (_) { stopListening(active, 'The conversation connection was interrupted.'); return; }
    if (message.type === 'ready') {
      turn.ready = true;
      flushTurn(active, turn);
    } else if (message.type === 'partial' || message.type === 'transcript') {
      captions.hidden = false;
      source.textContent = message.text;
      if (message.source && message.source !== active.mine && active.other === 'auto') {
        active.replyLanguage = message.source;
      }
    } else if (message.type === 'processing') {
      active.paused = true;
      setMicrophone(active, false);
      status.textContent = 'Translating…';
    } else if (message.type === 'translation') {
      captions.hidden = false;
      translation.textContent = message.text;
    } else if (message.type === 'done') {
      closeTurn(active);
      lastAudio = turn.audio || null;
      replay.hidden = !lastAudio;
      if (lastAudio) {
        status.textContent = 'Playing translation…';
        play(lastAudio, active);
      } else {
        resumeListening(active);
      }
    } else if (message.type === 'error') {
      const error = errors[message.code] || 'Could not complete this turn. Try again.';
      if (['NO_SPEECH', 'LANGUAGE_UNDETECTED', 'SPEECH_UNAVAILABLE'].includes(message.code)) {
        closeTurn(active);
        resumeListening(active, error);
      } else {
        stopListening(active, error);
      }
    }
  }

  function beginTurn(active) {
    const endpoint = new URL('/api/talk/turn', location.href);
    endpoint.protocol = location.protocol === 'https:' ? 'wss:' : 'ws:';
    endpoint.search = new URLSearchParams({
      my_language: active.mine, other_language: active.other, reply_language: active.replyLanguage,
    }).toString();
    const socket = new WebSocket(endpoint);
    const turn = {socket, frames: active.preRoll, count: active.preRoll.length, quiet: 0};
    active.turn = turn;
    active.turns++;
    active.preRoll = [];
    lastAudio = null;
    replay.hidden = true;
    captions.hidden = true;
    source.textContent = '';
    translation.textContent = '';
    status.textContent = 'Listening…';
    turn.timer = setTimeout(() => stopListening(active, 'The turn timed out. Try again.'), 45000);
    socket.binaryType = 'arraybuffer';
    socket.onmessage = event => receive(active, turn, event);
    socket.onclose = socket.onerror = () => {
      if (session === active && active.turn === turn) {
        stopListening(active, 'The conversation connection was interrupted.');
      }
    };
  }

  function receiveFrame(active, frame) {
    if (session !== active || active.paused || !(frame instanceof ArrayBuffer) || !frame.byteLength) return;
    const samples = new DataView(frame);
    let energy = 0;
    for (let i = 0; i + 1 < samples.byteLength; i += 2) {
      const sample = samples.getInt16(i, true);
      energy += sample * sample;
    }
    const level = Math.sqrt(energy / (samples.byteLength / 2));
    const loud = level >= Math.max(420, active.noiseLevel * 2.5);
    if (!active.turn) {
      if (!loud) active.noiseLevel = active.noiseLevel * .9 + level * .1;
      active.preRoll.push(frame);
      if (active.preRoll.length > preRollFrames) active.preRoll.shift();
      active.loudFrames = loud ? active.loudFrames + 1 : 0;
      if (active.loudFrames >= 2) {
        try { beginTurn(active); }
        catch (_) { stopListening(active, 'Could not connect. Try again.'); }
      }
      return;
    }
    const turn = active.turn;
    turn.frames.push(frame);
    turn.count++;
    turn.quiet = loud ? 0 : turn.quiet + 1;
    if (turn.quiet >= pauseFrames || turn.count >= maxTurnFrames) finishTurn(active, turn);
    else flushTurn(active, turn);
  }

  async function startListening() {
    if (!enrolled || !supported) return;
    if (session) {
      stopListening(session);
      return;
    }
    stopSpeech();
    preparePlayback();
    setAudioSessionType('play-and-record');
    const active = {
      mine: myLanguage.value, other: language.value, replyLanguage: '', noiseLevel: 0, paused: true, turns: 0,
    };
    session = active;
    updateButtons();
    status.textContent = 'Starting microphone…';
    active.timer = setTimeout(() => stopListening(active, 'Conversation paused. Tap Start listening to continue.'), maxSessionMs);
    try {
      const AudioContextClass = window.AudioContext || window.webkitAudioContext;
      active.context = new AudioContextClass();
      const resume = active.context.resume().catch(() => {});
      const stream = await navigator.mediaDevices.getUserMedia({
        audio: {channelCount: 1, echoCancellation: true, noiseSuppression: true},
      });
      if (session !== active) {
        stream.getTracks().forEach(track => track.stop());
        return;
      }
      active.stream = stream;
      await resume;
      if (session !== active) return;
      await active.context.audioWorklet.addModule('/a/talk-microphone.js?v=2026-12-07.5');
      if (session !== active) return;
      active.input = active.context.createMediaStreamSource(active.stream);
      active.microphone = new AudioWorkletNode(active.context, 'talk-microphone');
      active.microphone.port.onmessage = event => receiveFrame(active, event.data);
      active.input.connect(active.microphone);
      active.microphone.connect(active.context.destination);
      resumeListening(active);
    } catch (_) {
      stopListening(active, 'Could not start the microphone. Check permission and try again.');
    }
  }

  function showAvailability() {
    turnControls.hidden = !enrolled || !supported;
    enrollmentForm.hidden = !enrollmentRequired;
    status.textContent = enrollmentRequired ? enrollmentMessage : supported ? '' : browserMessage;
    if (enrolled && supported) updateButtons();
  }

  function openTalk() {
    stop();
    if (typeof panel.showModal !== 'function') {
      window.alert(enrollmentRequired ? enrollmentMessage : browserMessage);
      return;
    }
    panel.showModal();
    showAvailability();
  }

  async function readConfig() {
    const response = await fetch(configEndpoint, {cache: 'no-store'});
    return response.ok ? response.json() : null;
  }

  enrollmentForm.onsubmit = async event => {
    event.preventDefault();
    if (!enrollmentRequired || enrollmentSubmit.disabled) return;
    let token = '';
    try {
      const link = new URL(enrollmentLink.value.trim());
      if (link.origin === page.origin && link.pathname === '/access' && !link.username && !link.password) {
        token = new URLSearchParams(link.hash.slice(1)).get('enroll') || '';
      }
    } catch (_) {}
    if (!token.startsWith(`${testerId}.`)) {
      status.textContent = `Paste the full signed ${testerId.toUpperCase()} VillageLens link.`;
      return;
    }
    enrollmentSubmit.disabled = true;
    status.textContent = 'Activating Live Talk…';
    try {
      const response = await fetch('/access/link', {
        method: 'POST', body: new URLSearchParams({token}), cache: 'no-store',
      });
      if (!response.ok || !(await readConfig())?.enabled) throw new Error();
      enrolled = true;
      enrollmentRequired = false;
      enrollmentLink.value = '';
      if (panel.open) showAvailability();
    } catch (_) {
      if (panel.open) status.textContent = 'Could not activate Live Talk. Check your signed link and try again.';
    } finally {
      enrollmentSubmit.disabled = false;
    }
  };

  launcher.onclick = openTalk;
  myLanguage.onchange = updateButtons;
  language.onchange = updateButtons;
  listenButton.onclick = startListening;
  replay.onclick = () => {
    if (session?.turn || session?.paused) return;
    if (!session) preparePlayback();
    return play(lastAudio, session);
  };
  document.getElementById('talk-close').onclick = () => panel.close();
  panel.addEventListener('close', () => {
    if (session) stopListening(session);
    stopSpeech();
    lastAudio = null;
    captions.hidden = true;
    source.textContent = '';
    translation.textContent = '';
    replay.hidden = true;
    status.textContent = '';
    enrollmentLink.value = '';
  });
  document.addEventListener('visibilitychange', () => {
    if (document.hidden && session) stopListening(session, 'Conversation paused. Tap Start listening to continue.');
  });
  window.addEventListener('pagehide', () => { if (session) stopListening(session); });
  readConfig().then(config => {
    enrolled = config?.enabled === true;
    enrollmentRequired = config?.enrollment_required === true;
    if (!enrolled && !enrollmentRequired) return;
    launcher.hidden = false;
    launcher.parentElement.classList.add('has-live-talk');
    if (openOnLoad && enrolled) openTalk();
  }).catch(() => {});
  if (openOnLoad) {
    page.searchParams.delete('talk');
    history.replaceState(null, '', page.pathname + page.search + page.hash);
  }
}
