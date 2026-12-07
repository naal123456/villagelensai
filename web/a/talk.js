function initializeTalk({testerId, openOnLoad, stop, stopSpeech, preparePlayback, setAudioSessionType, playAudio}) {
  const launcher = document.getElementById('talk-open');
  const panel = document.getElementById('talk-panel');
  const language = document.getElementById('talk-language');
  const mine = document.getElementById('talk-mine');
  const theirs = document.getElementById('talk-theirs');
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

  let turn = null;
  let lastAudio = null;
  let enrolled = false;
  let enrollmentRequired = false;
  const errors = {
    TALK_BUSY: 'Another conversation turn is active. Try again shortly.',
    NO_SPEECH: 'No speech was heard. Try again.',
    SPEECH_UNAVAILABLE: 'The translation is ready. Audio is unavailable.',
    TRANSLATION_UNAVAILABLE: 'Could not translate this turn.',
  };

  function updateButtons() {
    const label = language.selectedOptions[0].textContent;
    mine.textContent = 'I speak English';
    theirs.textContent = 'They speak ' + label;
    language.disabled = Boolean(turn);
    mine.disabled = theirs.disabled = Boolean(turn);
    if (turn?.phase === 'recording') {
      turn.button.disabled = false;
      turn.button.textContent = 'Stop and translate';
    }
  }

  function closeMicrophone(active) {
    active.stream?.getTracks().forEach(track => track.stop());
    active.stream = null;
    if (active.microphone) {
      active.microphone.port.close();
      active.microphone.disconnect();
      active.microphone = null;
    }
    active.input?.disconnect();
    active.input = null;
    if (active.context && active.context.state !== 'closed') active.context.close().catch(() => {});
    active.context = null;
  }

  function end(active, message = '') {
    if (turn !== active) return;
    turn = null;
    clearTimeout(active.timer);
    clearTimeout(active.flush);
    closeMicrophone(active);
    active.socket?.close();
    updateButtons();
    status.textContent = message;
  }

  async function play(bytes) {
    if (!bytes || !panel.open) return;
    const played = await playAudio(bytes.slice(0));
    if (!played && panel.open && lastAudio === bytes && !turn) {
      status.textContent = 'Tap Replay translation to hear the audio.';
    }
  }

  function finish(active) {
    if (turn !== active || active.phase !== 'recording') return;
    active.phase = 'processing';
    updateButtons();
    status.textContent = 'Translating…';
    active.stream?.getTracks().forEach(track => track.stop());
    preparePlayback();
    clearTimeout(active.timer);
    active.timer = setTimeout(() => end(active, 'The turn timed out. Try again.'), 45000);
    active.microphone.port.postMessage('finish');
    active.flush = setTimeout(() => finishUpload(active), 400);
  }

  function finishUpload(active) {
    if (turn !== active || active.sentFinish) return;
    active.sentFinish = true;
    clearTimeout(active.flush);
    closeMicrophone(active);
    if (active.socket.readyState === WebSocket.OPEN) active.socket.send('finish');
  }

  function beginRecording(active, seconds) {
    active.phase = 'recording';
    active.input = active.context.createMediaStreamSource(active.stream);
    active.microphone = new AudioWorkletNode(active.context, 'talk-microphone');
    active.microphone.port.onmessage = event => {
      if (turn !== active || active.sentFinish || active.socket.readyState !== WebSocket.OPEN) return;
      if (event.data === 'finished') finishUpload(active);
      else if (event.data instanceof ArrayBuffer) {
        if (active.socket.bufferedAmount > 64000) {
          end(active, 'The connection is too slow. Try again.');
          return;
        }
        active.socket.send(event.data);
      }
    };
    active.input.connect(active.microphone);
    active.microphone.connect(active.context.destination);
    updateButtons();
    status.textContent = 'Speak now.';
    clearTimeout(active.timer);
    active.timer = setTimeout(() => finish(active), seconds * 1000);
  }

  function receive(active, event) {
    if (turn !== active) return;
    if (event.data instanceof ArrayBuffer) {
      lastAudio = event.data;
      replay.hidden = false;
      return;
    }
    let message;
    try { message = JSON.parse(event.data); }
    catch (_) { end(active, 'The conversation connection was interrupted.'); return; }
    if (message.type === 'ready' && active.phase === 'starting') {
      try { beginRecording(active, message.seconds); }
      catch (_) { end(active, 'Could not start the microphone.'); }
    } else if (message.type === 'partial' || message.type === 'transcript') {
      captions.hidden = false;
      source.textContent = message.text;
    } else if (message.type === 'processing') {
      clearTimeout(active.timer);
      status.textContent = 'Translating…';
      active.phase = 'processing';
      active.sentFinish = true;
      closeMicrophone(active);
      updateButtons();
      active.timer = setTimeout(() => end(active, 'The turn timed out. Try again.'), 45000);
    } else if (message.type === 'translation') {
      captions.hidden = false;
      translation.textContent = message.text;
    } else if (message.type === 'done') {
      end(active, '');
      play(lastAudio);
    } else if (message.type === 'error') {
      end(active, errors[message.code] || 'Could not complete this turn. Try again.');
    }
  }

  async function start(button, from, to) {
    if (!enrolled || !supported) return;
    if (turn) {
      if (turn.button === button) finish(turn);
      return;
    }
    stopSpeech();
    preparePlayback();
    setAudioSessionType('auto');
    lastAudio = null;
    replay.hidden = true;
    captions.hidden = true;
    source.textContent = '';
    translation.textContent = '';
    const active = {button, phase: 'starting'};
    turn = active;
    updateButtons();
    status.textContent = 'Starting microphone…';
    active.timer = setTimeout(() => end(active, 'Could not connect. Try again.'), 18000);
    try {
      const AudioContextClass = window.AudioContext || window.webkitAudioContext;
      active.context = new AudioContextClass();
      const resume = active.context.resume().catch(() => {});
      const stream = await navigator.mediaDevices.getUserMedia({
        audio: {channelCount: 1, echoCancellation: true, noiseSuppression: true},
      });
      if (turn !== active) {
        stream.getTracks().forEach(track => track.stop());
        return;
      }
      active.stream = stream;
      await resume;
      if (turn !== active) return;
      await active.context.audioWorklet.addModule('/a/talk-microphone.js?v=2026-12-07.5');
      if (turn !== active) return;
      const endpoint = new URL('/api/talk/turn', location.href);
      endpoint.protocol = location.protocol === 'https:' ? 'wss:' : 'ws:';
      endpoint.search = new URLSearchParams({source: from, target: to}).toString();
      const socket = new WebSocket(endpoint);
      active.socket = socket;
      socket.binaryType = 'arraybuffer';
      socket.onmessage = event => receive(active, event);
      socket.onclose = () => end(active, 'The conversation connection was interrupted.');
      socket.onerror = () => end(active, 'Could not connect. Try again.');
    } catch (_) {
      end(active, 'Could not start the microphone. Check permission and try again.');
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
  language.onchange = updateButtons;
  mine.onclick = () => start(mine, 'en', language.value);
  theirs.onclick = () => start(theirs, language.value, 'en');
  replay.onclick = () => { preparePlayback(); play(lastAudio); };
  document.getElementById('talk-close').onclick = () => panel.close();
  panel.addEventListener('close', () => {
    if (turn) end(turn);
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
    if (document.hidden && turn) end(turn, 'Conversation paused. Start a new turn to continue.');
  });
  window.addEventListener('pagehide', () => { if (turn) end(turn); });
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
