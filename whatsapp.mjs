import makeWASocket, { Browsers, DisconnectReason } from '@whiskeysockets/baileys';
import pino from 'pino';
import { systemSession } from './system-session.mjs';

export async function hasWhatsAppSession({ sessionStore } = {}) {
  return (await (sessionStore ?? systemSession())).hasSession();
}

export async function forgetWhatsAppSession({ sessionStore } = {}) {
  await (await (sessionStore ?? systemSession())).forget();
}

function connect(auth, save, { onQr, signal }) {
  signal?.throwIfAborted();
  const socket = makeWASocket({
    auth,
    browser: Browsers.macOS('Desktop'),
    logger: pino({ level: 'silent' }),
    fireInitQueries: false,
    markOnlineOnConnect: false,
    syncFullHistory: false,
    shouldSyncHistoryMessage: () => false,
  });
  socket.ev.on('creds.update', save);

  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => finish(new Error('Timed out connecting to WhatsApp.')), 120_000);
    signal?.addEventListener('abort', onAbort, { once: true });
    socket.ev.on('connection.update', onUpdate);

    function onAbort() {
      finish(signal.reason);
    }

    function onUpdate({ connection, lastDisconnect, qr }) {
      if (qr) onQr?.(qr);
      if (connection === 'open') finish();
      if (connection === 'close') finish(lastDisconnect?.error ?? new Error('WhatsApp disconnected.'));
    }

    function finish(error) {
      clearTimeout(timer);
      socket.ev.off('connection.update', onUpdate);
      signal?.removeEventListener('abort', onAbort);
      if (error) {
        socket.end(error).then(() => reject(error), reject);
      } else {
        resolve(socket);
      }
    }
  });
}

export async function withWhatsApp(action, { onQr, signal, sessionStore } = {}) {
  return (await (sessionStore ?? systemSession())).withState(async (state, saveCreds) => {
    let socket;
    let pendingSave = Promise.resolve();
    let saveError;
    const queueSave = () => {
      pendingSave = pendingSave.then(saveCreds).catch(error => { saveError = error; });
    };
    try {
      try {
        socket = await connect(state, queueSave, { onQr, signal });
      } catch (error) {
        if (error.output?.statusCode !== DisconnectReason.restartRequired) throw error;
        await pendingSave;
        if (saveError) throw saveError;
        socket = await connect(state, queueSave, { onQr, signal });
      }
      await pendingSave;
      if (saveError) throw saveError;
      signal?.throwIfAborted();
      return await action(socket);
    } catch (error) {
      if (error.output?.statusCode === DisconnectReason.loggedOut) {
        throw Object.assign(new Error('The WhatsApp link expired. Clear the saved link and pair again.'), { code: 'LINK_EXPIRED' });
      }
      throw error;
    } finally {
      await socket?.end(undefined);
      await pendingSave;
    }
  });
}
