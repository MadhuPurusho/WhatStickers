import { execFile } from 'node:child_process';
import { existsSync } from 'node:fs';
import { mkdir, mkdtemp, readFile, rm, stat, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { extname, join } from 'node:path';
import { promisify } from 'node:util';
import bundledFfmpeg from 'ffmpeg-static';
import { canvasSize, maxStickerBytes, maxVideoSeconds } from './sticker-constants.mjs';

const run = promisify(execFile);
export { canvasSize, maxStickerBytes, maxVideoSeconds } from './sticker-constants.mjs';
export const ffmpegPath = process.env.FFMPEG_PATH ??
  (bundledFfmpeg && existsSync(bundledFfmpeg) ? bundledFfmpeg : 'ffmpeg');

async function ffmpeg(args, signal) {
  try {
    await run(ffmpegPath, ['-hide_banner', '-loglevel', 'error', '-nostdin', '-y', ...args], { signal });
  } catch (error) {
    if (signal?.aborted) throw signal.reason;
    if (error.code === 'ENOENT') {
      throw new Error('FFmpeg is missing. Install it or set FFMPEG_PATH to the executable.');
    }
    if (error.stderr?.includes("Stream map '0:a:0' matches no streams")) {
      throw new Error('The MP4 needs an audio track to make a sound sticker.');
    }
    throw new Error(error.stderr?.trim() || `FFmpeg failed (${error.code ?? error.signal}).`);
  }
}

function normalizeFrameTiming(webp, frameRate) {
  if (webp.toString('ascii', 0, 4) !== 'RIFF' || webp.toString('ascii', 8, 12) !== 'WEBP') {
    throw new Error('FFmpeg did not produce a WebP image.');
  }

  const frameDurations = [];
  for (let offset = 12; offset + 8 <= webp.length;) {
    const size = webp.readUInt32LE(offset + 4);
    const next = offset + 8 + size + (size % 2);
    if (next > webp.length) throw new Error('FFmpeg produced a truncated WebP chunk.');
    if (webp.toString('ascii', offset, offset + 4) === 'ANMF') {
      if (size < 16) throw new Error('FFmpeg produced an invalid WebP frame.');
      const durationOffset = offset + 20;
      const encodedDuration = webp.readUIntLE(durationOffset, 3);
      const duration = Math.max(8, encodedDuration || Math.round(1000 / frameRate));
      if (duration !== encodedDuration) webp.writeUIntLE(duration, durationOffset, 3);
      frameDurations.push(duration);
    }
    offset = next;
  }
  return frameDurations;
}

export async function validateMp4(input) {
  if (extname(input).toLowerCase() !== '.mp4') throw new Error('Choose an MP4 file.');
  const info = await stat(input);
  if (!info.isFile()) throw new Error('Choose a regular MP4 file.');
  return info;
}

export async function exportSticker(directory, { sticker, audio }) {
  await mkdir(directory, { mode: 0o700 });
  for (const [name, bytes] of [['sticker.webp', sticker], ['audio.ogg', audio]]) {
    await writeFile(join(directory, name), bytes, { flag: 'wx', mode: 0o600 });
  }
}

export async function convertMp4(input, { start = 0, duration = maxVideoSeconds, signal, onProgress } = {}) {
  if (!Number.isFinite(start) || start < 0 || !Number.isFinite(duration) || duration <= 0 || duration > maxVideoSeconds) {
    throw new Error('Enter a valid start time and a clip length of up to 10 seconds.');
  }
  const directory = await mkdtemp(join(tmpdir(), 'wa-sound-sticker-'));
  try {
    const webpPath = join(directory, 'sticker.webp');
    const inputArgs = ['-protocol_whitelist', 'file,pipe', '-ss', String(start), '-i', input];
    const presets = [
      { fps: 15, side: 512, quality: 70 },
      { fps: 12, side: 384, quality: 58 },
      { fps: 10, side: 320, quality: 46 },
      { fps: 8, side: 256, quality: 36 },
      { fps: 6, side: 192, quality: 26 },
    ];

    let sticker;
    let frameRate;
    onProgress?.('encoding');
    for (const { fps, side, quality } of presets) {
      const filters = [
        `fps=${fps}:start_time=0:round=up`,
        `scale=w='if(gte(dar,1),${side},max(2,2*trunc(${side}*dar/2)))':h='if(gte(dar,1),max(2,2*trunc(${side}/dar/2)),${side})'`,
        'setsar=1',
        'format=yuva420p',
        `pad=${canvasSize}:${canvasSize}:(ow-iw)/2:(oh-ih)/2:color=black@0`,
      ];
      await ffmpeg([
        ...inputArgs, '-t', String(duration), '-map', '0:V:0', '-map_metadata', '-1',
        '-vf', filters.join(','), '-an', '-c:v', 'libwebp_anim', '-quality', String(quality),
        '-compression_level', '4', '-loop', '0', webpPath,
      ], signal);
      const size = (await stat(webpPath)).size;
      if (size > 0 && size <= maxStickerBytes) {
        sticker = await readFile(webpPath);
        frameRate = fps;
        break;
      }
      onProgress?.('compressing');
    }
    if (!sticker) throw new Error('The animation could not fit within the 500 KB sticker limit.');

    const frameDurations = normalizeFrameTiming(sticker, frameRate);
    const isAnimated = frameDurations.length > 0;
    const durationMs = frameDurations.reduce((sum, frame) => sum + frame, 0) || Math.round(1000 / frameRate);
    const audioPath = join(directory, 'audio.ogg');
    onProgress?.('audio');
    await ffmpeg([
      ...inputArgs, '-t', String(durationMs / 1000), '-map', '0:a:0', '-map_metadata', '-1',
      '-vn', '-af', 'aresample=async=1:first_pts=0,apad', '-c:a', 'libopus', '-ar', '48000',
      '-ac', '1', '-b:a', '64k', '-application', 'audio', audioPath,
    ], signal);
    const audio = await readFile(audioPath);
    if (audio.toString('ascii', 0, 4) !== 'OggS' || !audio.subarray(0, 100).includes('OpusHead')) {
      throw new Error('FFmpeg did not produce Ogg Opus audio.');
    }

    return { sticker, audio, durationMs, isAnimated, frameDurations };
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
}
