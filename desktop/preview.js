const stickerPreview = (() => {
  const canvas = document.getElementById('sticker-canvas');
  const context = canvas.getContext('2d');
  const audio = document.getElementById('sticker-audio');
  const play = document.getElementById('play-sticker');
  const mute = document.getElementById('mute-sticker');
  const playhead = document.getElementById('playhead');
  const clock = document.getElementById('playback-time');
  const waveform = document.getElementById('waveform');

  const bars = Array.from({ length: 36 }, () => document.createElement('span'));
  waveform.replaceChildren(...bars);
  let current;
  let animation;

  function updateControls() {
    const running = !audio.paused && !audio.ended;
    play.dataset.playing = String(running);
    play.setAttribute('aria-label', running ? 'Pause sticker' : 'Play sticker');
    const position = audio.currentTime;
    playhead.value = String(position);
    const seconds = Math.floor(position);
    clock.textContent = current
      ? `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`
      : '0:00';
    bars.forEach((bar, index) => {
      bar.dataset.played = String(Boolean(current && position / current.seconds > index / bars.length));
    });
  }

  async function draw() {
    const active = current;
    if (!active?.decoder || active.drawing) return;
    const position = audio.currentTime * 1000;
    const next = active.frameEnds.findIndex(end => position < end);
    const index = next === -1 ? Math.max(0, active.frameEnds.length - 1) : next;
    if (active.frame === index) return;
    active.drawing = true;
    try {
      const { image } = await active.decoder.decode({ frameIndex: index });
      if (active === current) {
        context.clearRect(0, 0, canvas.width, canvas.height);
        context.drawImage(image, 0, 0, canvas.width, canvas.height);
        active.frame = index;
      }
      image.close();
    } catch {
      // Closing the decoder cancels an in-flight frame when the user edits the trim.
    } finally {
      active.drawing = false;
    }
  }

  function tick() {
    void draw();
    if (!audio.paused) animation = requestAnimationFrame(tick);
  }

  function reset() {
    audio.pause();
    cancelAnimationFrame(animation);
    if (current) {
      current.decoder?.close();
      URL.revokeObjectURL(current.audioUrl);
    }
    current = undefined;
    audio.removeAttribute('src');
    audio.load();
    context.clearRect(0, 0, canvas.width, canvas.height);
    bars.forEach(bar => { bar.style.height = '2px'; });
    updateControls();
  }

  async function setMedia({ sticker, audio: sound, durationMs, frameDurations }) {
    reset();
    let duration = 0;
    const active = {
      seconds: durationMs / 1000,
      audioUrl: URL.createObjectURL(new Blob([sound], { type: 'audio/ogg; codecs=opus' })),
      frameEnds: frameDurations.map(frame => { duration += frame; return duration; }),
    };
    current = active;
    playhead.max = String(active.seconds);
    audio.src = active.audioUrl;
    try {
      const decoder = new ImageDecoder({ type: 'image/webp', data: sticker, preferAnimation: true });
      active.decoder = decoder;
      await decoder.tracks.ready;
      await draw();
    } catch {
      if (current !== active) return;
      active.decoder?.close();
      active.decoder = undefined;
      const image = await createImageBitmap(new Blob([sticker], { type: 'image/webp' }));
      if (current === active) context.drawImage(image, 0, 0, canvas.width, canvas.height);
      image.close();
    }
    void makeWaveform(active, sound);
  }

  async function makeWaveform(active, bytes) {
    try {
      const offlineAudio = new OfflineAudioContext(1, 1, 48_000);
      const buffer = await offlineAudio.decodeAudioData(new Uint8Array(bytes).buffer);
      if (active !== current) return;
      const samples = buffer.getChannelData(0);
      const binSize = Math.max(1, Math.ceil(samples.length / bars.length));
      const levels = bars.map((_, index) => {
        let peak = 0;
        const end = Math.min((index + 1) * binSize, samples.length);
        for (let i = index * binSize; i < end; i += 1) peak = Math.max(peak, Math.abs(samples[i]));
        return peak;
      });
      const scale = Math.max(0.1, ...levels);
      levels.forEach((level, index) => {
        bars[index].style.height = `${Math.round(2 + 21 * level / scale)}px`;
      });
    } catch {
      // The playback controls still work if this platform cannot decode a waveform.
    }
  }

  play.addEventListener('click', async () => {
    if (!current) return;
    if (!audio.paused) {
      audio.pause();
      return;
    }
    if (audio.ended || audio.currentTime >= current.seconds) audio.currentTime = 0;
    try {
      await audio.play();
    } catch {
      window.dispatchEvent(new Event('sticker-preview-error'));
    }
  });
  mute.addEventListener('click', () => {
    audio.muted = !audio.muted;
    mute.setAttribute('aria-pressed', String(audio.muted));
    mute.textContent = audio.muted ? 'Unmute' : 'Mute';
  });
  playhead.addEventListener('input', () => {
    audio.currentTime = Number(playhead.value);
    updateControls();
  });
  audio.addEventListener('play', () => {
    cancelAnimationFrame(animation);
    tick();
    updateControls();
  });
  for (const event of ['pause', 'timeupdate', 'seeked', 'ended']) {
    audio.addEventListener(event, () => {
      if (audio.paused || event === 'seeked') void draw();
      updateControls();
    });
  }
  reset();

  return { reset, setMedia, pause: () => audio.pause() };
})();
