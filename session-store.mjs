import { randomUUID } from 'node:crypto';
import { closeSync, constants, openSync, unlinkSync } from 'node:fs';
import { chmod, lstat, mkdir, open, readdir, rename, rm, rmdir, unlink, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { BufferJSON, initAuthCreds, proto } from '@whiskeysockets/baileys';

const credentialsFile = 'creds.json';
const sessionFile = 'session.enc';
const missing = error => {
  if (error.code !== 'ENOENT') throw error;
};

async function withLock(directory, action) {
  if (!(await lstat(directory)).isDirectory()) throw new Error('The WhatsApp session path must be a local directory.');
  await chmod(directory, 0o700);
  const lock = join(directory, 'running.lock');
  try {
    closeSync(openSync(lock, 'wx', 0o600));
  } catch (error) {
    if (error.code === 'EEXIST') throw new Error('Another Sticker Studio process is using the WhatsApp session. Quit it and try again.');
    throw error;
  }
  const unlock = () => unlinkSync(lock);
  process.once('exit', unlock);
  try {
    return await action();
  } finally {
    process.removeListener('exit', unlock);
    unlock();
  }
}

async function readPrivateFile(path, encoding) {
  const file = await open(path, constants.O_RDONLY | constants.O_NOFOLLOW);
  try {
    return await file.readFile(encoding);
  } finally {
    await file.close();
  }
}

function decodeRecord(record) {
  try {
    return JSON.parse(record, BufferJSON.reviver);
  } catch {
    throw new Error('A saved WhatsApp record could not be read.');
  }
}

function signalFilename(type, id) {
  return `${type}-${id}.json`.replaceAll('/', '__').replaceAll(':', '-');
}

export function createSessionStore({ directory, legacyDirectory, encrypt, decrypt }) {
  const destination = join(directory, sessionFile);
  let migrating;

  async function read() {
    const ciphertext = await readPrivateFile(destination).catch(missing);
    if (!ciphertext) return null;
    let records;
    try {
      records = JSON.parse(await decrypt(ciphertext));
    } catch {
      throw new Error('Could not unlock the saved WhatsApp session. Check access to your system credential store.');
    }
    if (!records || typeof records[credentialsFile] !== 'string') {
      throw new Error('The saved WhatsApp session is incomplete.');
    }
    return Object.assign(Object.create(null), records);
  }

  async function write(snapshot) {
    const ciphertext = await encrypt(snapshot);
    const temporary = join(directory, `session-${randomUUID()}.tmp`);
    try {
      await writeFile(temporary, ciphertext, { flag: 'wx', mode: 0o600, flush: true });
      await rename(temporary, destination);
    } finally {
      await rm(temporary, { force: true });
    }
  }

  async function locked(action) {
    await mkdir(directory, { mode: 0o700, recursive: true });
    return withLock(directory, action);
  }

  async function migrate() {
    const legacy = await lstat(legacyDirectory).catch(missing);
    if (!legacy) return;
    if (!legacy.isDirectory()) throw new Error('The older WhatsApp session path must be a local directory.');

    await locked(() => withLock(legacyDirectory, async () => {
      const entries = await readdir(legacyDirectory, { withFileTypes: true });
      const files = entries.filter(file => file.name.endsWith('.json'));
      if (files.some(file => !file.isFile())) throw new Error('The older WhatsApp session contains a non-regular record.');

      const old = Object.create(null);
      for (const { name } of files) {
        old[name] = await readPrivateFile(join(legacyDirectory, name), 'utf8');
      }
      if (!files.length) return;

      let encrypted = await read();
      if (!encrypted) {
        if (!old[credentialsFile] || !decodeRecord(old[credentialsFile])?.me?.id) {
          throw new Error('The older WhatsApp session is incomplete. Unlink the old device on your phone before clearing the old files.');
        }
        await write(JSON.stringify(old));
        encrypted = await read();
      }
      if (!encrypted || files.some(({ name }) => encrypted[name] !== old[name])) {
        throw new Error('The old and encrypted WhatsApp sessions differ. The old files were preserved.');
      }
      // Keep each old record until an exact encrypted copy has been read back.
      for (const { name } of files) await unlink(join(legacyDirectory, name));
    }));
    await rmdir(legacyDirectory).catch(error => {
      if (error.code !== 'ENOTEMPTY') missing(error);
    });
  }

  function migrateOnce() {
    migrating ??= migrate().finally(() => { migrating = undefined; });
    return migrating;
  }

  return {
    async hasSession() {
      await migrateOnce();
      return Boolean((await lstat(destination).catch(missing))?.isFile());
    },
    async withState(action) {
      await migrateOnce();
      return locked(async () => {
        const records = await read() ?? Object.create(null);
        const creds = records[credentialsFile] ? decodeRecord(records[credentialsFile]) : initAuthCreds();
        let pending = Promise.resolve();

        function saveCreds() {
          if (!creds.me?.id) return Promise.resolve();
          records[credentialsFile] = JSON.stringify(creds, BufferJSON.replacer);
          const snapshot = JSON.stringify(records);
          const written = pending.catch(() => {}).then(() => write(snapshot));
          pending = written;
          return written;
        }

        const state = {
          creds,
          keys: {
            async get(type, ids) {
              const keys = Object.create(null);
              for (const id of ids) {
                const record = records[signalFilename(type, id)];
                let value = record === undefined ? undefined : decodeRecord(record);
                if (type === 'app-state-sync-key' && value) value = proto.Message.AppStateSyncKeyData.fromObject(value);
                keys[id] = value;
              }
              return keys;
            },
            async set(data) {
              for (const [type, values] of Object.entries(data)) {
                for (const [id, value] of Object.entries(values)) {
                  const filename = signalFilename(type, id);
                  if (value) records[filename] = JSON.stringify(value, BufferJSON.replacer);
                  else delete records[filename];
                }
              }
              await saveCreds();
            },
          },
        };
        try {
          return await action(state, saveCreds);
        } finally {
          await pending;
        }
      });
    },
    async forget() {
      await migrateOnce();
      await locked(() => unlink(destination).catch(missing));
    },
  };
}
