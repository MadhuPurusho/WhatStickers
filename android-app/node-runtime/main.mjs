import { createServer } from 'node:http';
import { mkdir, readFile, stat, writeFile } from 'node:fs/promises';
import { basename, join } from 'node:path';
import { timingSafeEqual } from 'node:crypto';
import { configureCryptoBridge, clearSessionKey, decryptSession, encryptSession } from './mobile-crypto.mjs';
import { createSessionStore } from './session-store.mjs';
import { sendToSelf } from './sound-message.mjs';
import { forgetWhatsAppSession, hasWhatsAppSession, withWhatsApp } from './whatsapp.mjs';

function readArgs(args) {
  const options = Object.create(null);
  for (let i = 0; i < args.length; i += 2) {
    const key = args[i]?.replace(/^--/, '');
    const value = args[i + 1];
    if (!key || !value || options[key]) throw new Error('Invalid mobile runtime options.');
    options[key] = value;
  }
  for (const key of ['api-token', 'crypto-port', 'crypto-token', 'media-dir', 'ready-file', 'session-dir']) {
    if (!options[key]) throw new Error('A required mobile runtime option is missing.');
  }
  if (!/^\d{1,5}$/.test(options['crypto-port']) || Number(options['crypto-port']) < 1 || Number(options['crypto-port']) > 65535) {
    throw new Error('The credential bridge address is invalid.');
  }
  return options;
}

const options = readArgs(process.argv.slice(2));
configureCryptoBridge({ port: options['crypto-port'], token: options['crypto-token'] });
const sessionStore = createSessionStore({
  directory: options['session-dir'],
  legacyDirectory: join(options['session-dir'], 'legacy'),
  encrypt: encryptSession,
  decrypt: decryptSession,
});
await mkdir(options['media-dir'], { recursive: true, mode: 0o700 });

const status = { phase: 'idle', qr: null, error: null, note: null };
let job;

function safeError(error) {
  if (error?.code === 'LINK_EXPIRED') return 'The linked-device session expired. Clear the saved link and pair again.';
  if (error?.name === 'AbortError') return 'The action was cancelled.';
  return 'Could not complete the WhatsApp action. Check the connection and try again.';
}

function respond(response, code, value) {
  const body = JSON.stringify(value);
  response.writeHead(code, {
    'Cache-Control': 'no-store',
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
    'X-Content-Type-Options': 'nosniff',
    'Connection': 'close',
  });
  response.end(body);
}

function authenticated(request) {
  const auth = request.headers.authorization ?? '';
  const expected = `Bearer ${options['api-token']}`;
  const provided = Buffer.from(auth);
  const wanted = Buffer.from(expected);
  return provided.length === wanted.length && timingSafeEqual(provided, wanted);
}

async function bodyJson(request) {
  const chunks = [];
  let length = 0;
  for await (const chunk of request) {
    length += chunk.length;
    if (length > 8_192) throw new Error('Request too large.');
    chunks.push(chunk);
  }
  if (length === 0) return Object.create(null);
  return JSON.parse(Buffer.concat(chunks).toString('utf8'));
}

function startOperation(phase, operation) {
  if (job) return false;
  const controller = new AbortController();
  status.phase = phase;
  status.error = null;
  status.note = null;
  status.qr = null;
  const current = { controller };
  job = current;
  Promise.resolve().then(() => operation(controller.signal)).catch(error => {
    status.phase = 'error';
    status.error = safeError(error);
    status.qr = null;
  }).finally(() => {
    if (job === current) job = undefined;
  });
  return true;
}

function validMediaName(name, expected) {
  return typeof name === 'string' && basename(name) === name && name === expected;
}

const server = createServer(async (request, response) => {
  if (request.socket.remoteAddress !== '127.0.0.1' || !authenticated(request)) {
    return respond(response, 401, { error: 'Unauthorized.' });
  }
  try {
    if (request.method === 'GET' && request.url === '/status') {
      return respond(response, 200, {
        session: await hasWhatsAppSession({ sessionStore }),
        phase: status.phase,
        qr: status.qr,
        error: status.error,
        note: status.note,
        busy: Boolean(job),
      });
    }

    if (request.method !== 'POST') return respond(response, 404, { error: 'Not found.' });
    const body = await bodyJson(request);

    if (request.url === '/link') {
      if (!startOperation('connecting', async signal => {
        status.phase = 'waiting';
        await withWhatsApp(async () => {}, {
          sessionStore,
          signal,
          onQr(qr) { status.qr = qr; status.phase = 'scan'; },
        });
        status.qr = null;
        status.phase = 'linked';
        status.note = 'This phone is linked. You can send stickers to Message yourself.';
      })) return respond(response, 409, { error: 'Another action is already running.' });
      return respond(response, 202, { started: true });
    }

    if (request.url === '/send') {
      if (!validMediaName(body.sticker, 'sticker.webp') || !validMediaName(body.audio, 'audio.ogg') ||
          !Number.isInteger(body.durationMs) || body.durationMs < 1 || body.durationMs > 10_000 ||
          typeof body.isAnimated !== 'boolean') {
        return respond(response, 400, { error: 'Sticker details are invalid.' });
      }
      if (!startOperation('sending', async signal => {
        const stickerPath = join(options['media-dir'], body.sticker);
        const audioPath = join(options['media-dir'], body.audio);
        const [stickerInfo, audioInfo] = await Promise.all([stat(stickerPath), stat(audioPath)]);
        if (!stickerInfo.isFile() || stickerInfo.size < 1 || stickerInfo.size > 500_000 ||
            !audioInfo.isFile() || audioInfo.size < 1 || audioInfo.size > 1_000_000) {
          throw new Error('Sticker files are invalid.');
        }
        const media = {
          sticker: await readFile(stickerPath),
          audio: await readFile(audioPath),
          durationMs: body.durationMs,
          isAnimated: body.isAnimated,
        };
        if (media.sticker.toString('ascii', 0, 4) !== 'RIFF' || media.sticker.toString('ascii', 8, 12) !== 'WEBP' ||
            media.audio.toString('ascii', 0, 4) !== 'OggS' || !media.audio.subarray(0, 100).includes('OpusHead')) {
          throw new Error('Sticker files are invalid.');
        }
        await withWhatsApp(async socket => sendToSelf(socket, media), { sessionStore, signal });
        status.phase = 'sent';
        status.note = 'Sound sticker sent to Message yourself.';
      })) return respond(response, 409, { error: 'Another action is already running.' });
      return respond(response, 202, { started: true });
    }

    if (request.url === '/cancel') {
      if (job) job.controller.abort(new Error('Action cancelled.'));
      return respond(response, 202, { cancelled: Boolean(job) });
    }

    if (request.url === '/forget') {
      if (job) return respond(response, 409, { error: 'Wait for the current action to finish.' });
      await forgetWhatsAppSession({ sessionStore });
      await clearSessionKey();
      status.phase = 'idle';
      status.qr = null;
      status.error = null;
      status.note = 'The saved local link was cleared. Remove this device in WhatsApp Linked Devices to revoke it.';
      return respond(response, 200, { cleared: true });
    }

    return respond(response, 404, { error: 'Not found.' });
  } catch {
    return respond(response, 400, { error: 'The request could not be completed.' });
  }
});

server.on('error', () => {
  status.phase = 'error';
  status.error = 'The local WhatsApp service could not start.';
});

server.listen(0, '127.0.0.1', async () => {
  await writeFile(options['ready-file'], String(server.address().port), { mode: 0o600, flag: 'w' });
});
