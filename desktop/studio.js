const byId = id => document.getElementById(id);
const api = window.studio;
const dropzone = byId('dropzone');
const video = byId('original-video');
const start = byId('start');
const length = byId('length');
const trim = byId('trim-slider');
const pairing = byId('pairing');
const manager = byId('link-manager');

let source;
let sourceDuration;
let output;
let busy;
let view = 'empty';
let session = 'unlinked';

function status(message, tone = '', reveal = false) {
  byId('status').textContent = message;
  byId('status-row').dataset.tone = tone;
  byId('reveal').hidden = !reveal;
}

async function request(method, ...args) {
  const response = await api[method](...args);
  if (response.error) throw Object.assign(new Error(response.error), { code: response.code });
  return response.value;
}

function time(seconds) {
  const value = Math.floor(seconds);
  return `${Math.floor(value / 60)}:${String(value % 60).padStart(2, '0')}`;
}

function size(bytes) {
  return bytes >= 1_000_000 ? `${(bytes / 1_000_000).toFixed(1)} MB` : `${(bytes / 1000).toFixed(1)} KB`;
}

function controls() {
  const locked = !api || Boolean(busy);
  for (const id of ['pick-video', 'change-video', 'manage-link']) byId(id).disabled = locked;
  for (const control of [start, length, byId('convert')]) control.disabled = locked || !source;
  trim.disabled = locked || !sourceDuration || sourceDuration < 0.05;
  byId('show-original').disabled = locked || !source || Boolean(video.error);
  byId('show-sticker').disabled = locked || !output;
  for (const id of ['send', 'export']) byId(id).disabled = locked || !output;
  for (const id of ['play-sticker', 'mute-sticker', 'playhead']) {
    byId(id).disabled = !output || view !== 'sticker';
  }
  byId('cancel-convert').hidden = busy !== 'convert';
  byId('stage').dataset.working = String(busy === 'convert');
  byId('convert-label').textContent = busy === 'convert' ? 'Creating sticker…' : output ? 'Create again' : 'Create sticker';
}

function showView(next) {
  view = next;
  if (next !== 'original') video.pause();
  if (next !== 'sticker') stickerPreview.pause();
  video.hidden = next !== 'original';
  byId('empty-preview').hidden = next !== 'empty';
  byId('sticker-canvas').hidden = next !== 'sticker';
  byId('show-original').setAttribute('aria-pressed', String(next === 'original'));
  byId('show-sticker').setAttribute('aria-pressed', String(next !== 'original'));
  const label = byId('stage-label');
  label.hidden = next !== 'sticker';
  label.textContent = output ? `${(output.durationMs / 1000).toFixed(2)} s` : '';
  controls();
}

function updateSession(next) {
  session = next;
  byId('session-state').dataset.state = next;
  byId('session-label').textContent = { unlinked: 'WhatsApp not linked', linked: 'WhatsApp linked', expired: 'WhatsApp link expired' }[next];
  byId('manage-link').textContent = next === 'unlinked' ? 'Link device' : 'Manage link';
}

async function perform(kind, callback) {
  if (!api || busy) return;
  busy = kind;
  controls();
  try {
    await callback();
  } catch (error) {
    const cancelled = error.code === 'ABORT_ERR' || error.code === 'AbortError';
    if (error.code === 'LINK_EXPIRED') updateSession('expired');
    const message = error.message === 'Connection Failure' ? 'Could not connect to WhatsApp.' : error.message;
    status(cancelled ? 'Cancelled.' : message, cancelled ? '' : 'error');
    if (pairing.open) {
      if (cancelled) closePairing();
      else showPairingError(kind, message, error.code !== 'LINK_EXPIRED');
    }
  } finally {
    busy = undefined;
    controls();
  }
}

function clearOutput() {
  output = undefined;
  stickerPreview.reset();
  byId('output-spec').textContent = 'WebP + Opus';
}

function showSource(file) {
  if (!file) return;
  source = file;
  sourceDuration = undefined;
  clearOutput();
  byId('drop-empty').hidden = true;
  byId('file-details').hidden = false;
  byId('file-name').textContent = file.name;
  byId('file-name').title = file.name;
  byId('file-meta').textContent = size(file.size);
  byId('source-end').textContent = '—';
  start.value = '0.00';
  length.value = '10.00';
  trim.value = '0';
  video.src = file.url;
  video.load();
  showView('original');
  status('Choose a clip range, then create your sticker.');
}

function applyTrim({ seek = true, invalidate = true } = {}) {
  const maxStart = sourceDuration ? Math.max(0, sourceDuration - 0.025) : Infinity;
  const from = Math.min(maxStart, Math.max(0, Number(start.value) || 0));
  const maxLength = sourceDuration ? Math.min(10, Math.max(0.02, sourceDuration - from)) : 10;
  const seconds = Math.min(maxLength, Math.max(0.02, Number(length.value) || maxLength));
  start.value = from.toFixed(2);
  length.value = seconds.toFixed(2);
  trim.value = String(from);
  if (seek && sourceDuration) {
    video.pause();
    video.currentTime = from;
  }
  if (invalidate && output) {
    clearOutput();
    showView(video.error ? 'empty' : 'original');
    status('Clip range updated. Create a sticker with the new range.');
  }
  return { start: from, duration: seconds };
}

function chooseVideo(method, ...args) {
  return perform('source', async () => { showSource(await request(method, ...args)); });
}

for (const id of ['pick-video', 'change-video']) byId(id).addEventListener('click', () => chooseVideo('pick'));

function canDropVideo() {
  return Boolean(api) && !busy && !pairing.open && !manager.open;
}

window.addEventListener('dragover', event => {
  if (!event.dataTransfer?.types.includes('Files')) return;
  event.preventDefault();
  const allowed = canDropVideo();
  event.dataTransfer.dropEffect = allowed ? 'copy' : 'none';
  dropzone.dataset.over = String(allowed);
});
window.addEventListener('dragleave', event => {
  if (!event.relatedTarget) delete dropzone.dataset.over;
});
window.addEventListener('drop', event => {
  if (!event.dataTransfer?.types.includes('Files')) return;
  event.preventDefault();
  delete dropzone.dataset.over;
  if (!canDropVideo()) return;
  if (event.dataTransfer.files.length !== 1) {
    status('Drop one MP4 or MOV at a time.', 'error');
    return;
  }
  void chooseVideo('drop', event.dataTransfer.files[0]);
});
video.addEventListener('loadedmetadata', () => {
  if (!source || !Number.isFinite(video.duration)) return;
  sourceDuration = video.duration;
  trim.max = String(Math.max(0, sourceDuration - 0.025));
  byId('source-end').textContent = time(sourceDuration);
  byId('file-meta').textContent = `${sourceDuration.toFixed(2)} s · ${size(source.size)}`;
  applyTrim({ invalidate: false });
  controls();
});
video.addEventListener('error', () => {
  if (!source || output || busy === 'convert') return;
  byId('stage-caption').textContent = 'Original preview unavailable';
  showView('empty');
  status('The original video cannot be previewed here. You can still convert it.');
});
for (const field of [start, length]) field.addEventListener('change', () => applyTrim());
trim.addEventListener('input', () => {
  start.value = trim.value;
  applyTrim();
});

byId('show-original').addEventListener('click', () => showView('original'));
byId('show-sticker').addEventListener('click', () => showView('sticker'));
byId('convert').addEventListener('click', () => perform('convert', async () => {
  const range = applyTrim({ invalidate: false });
  clearOutput();
  byId('stage-caption').textContent = 'Creating your sticker…';
  showView('empty');
  status('Encoding animation…');
  try {
    const converted = await request('convert', range);
    output = converted;
    try {
      await stickerPreview.setMedia(converted);
      status('Sticker ready. Preview it with sound, export the files, or send it to yourself.', 'success');
    } catch {
      status('Sticker ready to export or send. The preview could not load.', 'error');
    }
    byId('output-spec').textContent = `512 × 512 · ${size(output.sticker.length)}`;
    showView('sticker');
  } catch (error) {
    byId('stage-caption').textContent = video.error ? 'Original preview unavailable' : 'Your sticker will appear here';
    showView(video.error ? 'empty' : 'original');
    throw error;
  }
}));
byId('cancel-convert').addEventListener('click', () => { void request('cancel'); });
byId('export').addEventListener('click', () => perform('export', async () => {
  const folder = await request('export');
  if (folder) status(`Exported sticker.webp and audio.ogg to ${folder}.`, 'success', true);
}));
byId('reveal').addEventListener('click', () => { void request('reveal'); });
window.addEventListener('sticker-preview-error', () => status('The audio preview could not play. You can still export the sticker files.', 'error'));

function openPairing() {
  const image = byId('pair-code');
  const cancel = byId('cancel-pair');
  cancel.disabled = false;
  cancel.textContent = 'Cancel';
  byId('pair-retry').hidden = true;
  byId('pair-message').textContent = 'Scan the QR code with your phone when it appears.';
  image.hidden = true;
  image.removeAttribute('src');
  byId('pair-qr').hidden = false;
  byId('pair-wait').hidden = false;
  if (!pairing.open) pairing.showModal();
  cancel.focus();
}

function showPairingError(kind, message, canRetry) {
  byId('pair-code').removeAttribute('src');
  byId('pair-qr').hidden = true;
  byId('pair-message').textContent = message;
  const close = byId('cancel-pair');
  close.disabled = false;
  close.textContent = 'Close';
  const retry = byId('pair-retry');
  retry.hidden = !canRetry;
  retry.onclick = () => pairOrSend(kind);
  (canRetry ? retry : close).focus();
}

function closePairing() {
  byId('pair-code').removeAttribute('src');
  pairing.close();
}

function pairOrSend(kind) {
  return perform(kind, async () => {
    if (session === 'unlinked' || pairing.open) openPairing();
    const result = await request(kind);
    closePairing();
    updateSession('linked');
    if (kind === 'link') {
      status('WhatsApp linked. You can send stickers to Message yourself.', 'success');
    } else {
      status(result.acknowledged
        ? 'WhatsApp accepted the sticker. Open Message yourself to play it.'
        : 'Sticker submitted. Check Message yourself before sending it again.', 'success');
    }
  });
}
byId('manage-link').addEventListener('click', () => {
  if (session === 'unlinked') {
    void pairOrSend('link');
    return;
  }
  byId('link-details').textContent = session === 'expired'
    ? 'This link has expired. Clear the saved link, then link again from your phone.'
    : 'This Mac has a saved WhatsApp session for sending stickers to Message yourself.';
  manager.showModal();
});
byId('clear-link').addEventListener('click', () => {
  manager.close();
  void perform('forget', async () => {
    if (await request('forget')) {
      updateSession('unlinked');
      status('Saved link cleared. You can link WhatsApp again from the toolbar.');
    }
  });
});
byId('close-manager').addEventListener('click', () => manager.close());
byId('send').addEventListener('click', () => pairOrSend('send'));

function cancelPairing() {
  if (!busy) {
    closePairing();
    return;
  }
  byId('cancel-pair').disabled = true;
  byId('pair-message').textContent = 'Cancelling…';
  void request('cancel');
}
byId('cancel-pair').addEventListener('click', cancelPairing);
pairing.addEventListener('cancel', event => {
  event.preventDefault();
  cancelPairing();
});

const conversionSteps = {
  encoding: 'Encoding animation…',
  compressing: 'Compressing animation to fit WhatsApp’s size limit…',
  audio: 'Matching the audio to the animation…',
};
function onProgress({ event, detail }) {
  if (event === 'conversion') {
    byId('stage-caption').textContent = conversionSteps[detail];
    status(conversionSteps[detail]);
  }
  if (event === 'connecting') status('Connecting to WhatsApp…');
  if (event === 'qr' && (busy === 'link' || busy === 'send')) {
    if (!pairing.open) openPairing();
    byId('pair-wait').hidden = true;
    byId('pair-code').src = detail;
    byId('pair-code').hidden = false;
  }
  if (event === 'sending') {
    closePairing();
    status('Sending to Message yourself…');
  }
  if (event === 'closePending') {
    status('Cancelling before closing…');
  }
  if (event === 'closeBusy') status('Wait for the current action to finish before closing WhatStickers.');
}

if (api) {
  api.onProgress(onProgress);
  request('session').then(saved => updateSession(saved ? 'linked' : 'unlinked'))
    .catch(error => status(error.message, 'error'));
} else {
  byId('studio-description').textContent = 'Open Launch WhatStickers.command in Finder to use WhatStickers.';
  byId('session-state').hidden = true;
  byId('manage-link').textContent = 'Desktop app required';
  byId('status-row').hidden = true;
}
controls();
