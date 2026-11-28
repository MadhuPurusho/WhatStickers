import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createSessionStore } from './session-store.mjs';

let storage;

export async function systemSession() {
  if (storage) return storage;
  const { app, safeStorage } = await import('electron');
  if (!app?.isReady()) throw new Error('Run Sticker Studio to access the system credential store.');

  async function ensureProtectedStorage() {
    const available = await safeStorage.isAsyncEncryptionAvailable();
    const weakLinuxBackend = process.platform === 'linux' && ['basic_text', 'unknown'].includes(safeStorage.getSelectedStorageBackend());
    if (!available || weakLinuxBackend) {
      throw new Error('System credential storage is unavailable. Unlock your credential store to link WhatsApp.');
    }
  }

  storage = createSessionStore({
    directory: join(app.getPath('appData'), 'Sticker Studio', 'whatsapp'),
    legacyDirectory: fileURLToPath(new URL('./.wa-auth', import.meta.url)),
    async encrypt(text) {
      await ensureProtectedStorage();
      return safeStorage.encryptStringAsync(text);
    },
    async decrypt(ciphertext) {
      await ensureProtectedStorage();
      return (await safeStorage.decryptStringAsync(ciphertext)).result;
    },
  });
  return storage;
}
