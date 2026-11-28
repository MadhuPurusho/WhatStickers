import assert from 'node:assert/strict';
import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';
import { mkdtemp, mkdir, readFile, rm, stat, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { createSessionStore } from './session-store.mjs';

test('migrate an existing link only after verifying its encrypted copy, then persist Signal updates', async t => {
  const root = await mkdtemp(join(tmpdir(), 'sticker-session-test-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const directory = join(root, 'private');
  const legacyDirectory = join(root, '.wa-auth');
  const key = randomBytes(32);
  const encrypt = text => {
    const iv = randomBytes(12);
    const cipher = createCipheriv('aes-256-gcm', key, iv);
    const ciphertext = Buffer.concat([cipher.update(text), cipher.final()]);
    return Buffer.concat([iv, cipher.getAuthTag(), ciphertext]);
  };
  const decrypt = ciphertext => {
    const cipher = createDecipheriv('aes-256-gcm', key, ciphertext.subarray(0, 12));
    cipher.setAuthTag(ciphertext.subarray(12, 28));
    return Buffer.concat([cipher.update(ciphertext.subarray(28)), cipher.final()]).toString();
  };
  const marker = 'fake-record-that-must-stay-private';
  await mkdir(legacyDirectory);
  await writeFile(join(legacyDirectory, 'creds.json'), JSON.stringify({ me: { id: 'test' } }));
  await writeFile(join(legacyDirectory, 'session-test-2.json'), JSON.stringify({ marker }));

  const broken = createSessionStore({ directory, legacyDirectory, encrypt: () => { throw new Error('Locked'); }, decrypt });
  await assert.rejects(broken.hasSession(), /Locked/);
  assert.equal(JSON.parse(await readFile(join(legacyDirectory, 'session-test-2.json'), 'utf8')).marker, marker);

  const store = createSessionStore({ directory, legacyDirectory, encrypt, decrypt });
  assert.equal(await store.hasSession(), true);
  await assert.rejects(stat(legacyDirectory), { code: 'ENOENT' });
  const ciphertext = await readFile(join(directory, 'session.enc'));
  assert.equal(ciphertext.includes(marker), false);
  if (process.platform !== 'win32') assert.equal((await stat(join(directory, 'session.enc'))).mode & 0o777, 0o600);

  await store.withState(async state => {
    assert.equal(state.creds.me.id, 'test');
    assert.equal((await state.keys.get('session', ['test:2']))['test:2'].marker, marker);
    await state.keys.set({ session: { 'test:2': null, new: { marker } } });
  });
  await store.withState(async state => {
    const keys = await state.keys.get('session', ['test:2', 'new']);
    assert.equal(keys['test:2'], undefined);
    assert.equal(keys.new.marker, marker);
  });
  await store.forget();
  assert.equal(await store.hasSession(), false);
});
