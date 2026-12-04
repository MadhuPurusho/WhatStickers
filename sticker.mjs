import { spawn } from 'node:child_process';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';
import qr from 'qrcode-terminal';
import { convertMp4, exportSticker, validateMp4 } from './media.mjs';
import { sendToSelf } from './sound-message.mjs';
import { withWhatsApp } from './whatsapp.mjs';

const usage = 'Usage: npm run sticker -- CLIP.(mp4|mov) [--export NEW_DIRECTORY]';

async function main() {
  const { values, positionals } = parseArgs({
    allowPositionals: true,
    options: { export: { type: 'string' }, help: { type: 'boolean', short: 'h' } },
  });
  if (values.help) {
    console.log(usage);
    return;
  }
  if (positionals.length !== 1) throw new Error(usage);
  if (values.export === '') throw new Error('Pass a new directory to --export.');

  if (values.export === undefined && !process.versions.electron) {
    const { default: electron } = await import('electron');
    const args = [fileURLToPath(import.meta.url), ...process.argv.slice(2)];
    const child = spawn(electron, args, { stdio: 'inherit' });
    await new Promise((done, reject) => {
      child.once('error', reject);
      child.once('exit', (code, signal) => {
        process.exitCode = code ?? (signal === 'SIGINT' ? 130 : 1);
        done();
      });
    });
    return;
  }

  const input = resolve(positionals[0]);
  await validateMp4(input);
  const media = await convertMp4(input);
  console.log(`Converted ${(media.durationMs / 1000).toFixed(2)} s to WebP (${media.sticker.length} bytes) and Ogg Opus.`);
  if (values.export !== undefined) {
    const directory = resolve(values.export);
    await exportSticker(directory, media);
    console.log(`Exported sticker.webp and audio.ogg to ${directory}`);
    return;
  }

  const stop = () => process.exit(130);
  process.once('SIGINT', stop);
  try {
    const { messageId, acknowledged } = await withWhatsApp(socket => sendToSelf(socket, media), {
      onQr(pairingCode) {
        console.log('On your phone, open WhatsApp → Linked Devices → Link a device and scan this QR code.');
        qr.generate(pairingCode, { small: true });
      },
    });
    if (acknowledged) {
      console.log(`WhatsApp acknowledged the sticker for your self-chat (${messageId}).`);
    } else {
      console.log(`Submitted (${messageId}). Check your self-chat for the sticker before retrying.`);
    }
  } finally {
    process.removeListener('SIGINT', stop);
  }
}

function printError(error) {
  const message = error.code === 'LINK_EXPIRED'
    ? 'The WhatsApp link expired. Open WhatStickers, clear the saved link, and pair again.'
    : error.message;
  console.error(message);
  process.exitCode = 1;
}

if (process.versions.electron) {
  const { app } = await import('electron');
  // Electron uses this name to look up the existing encryption key.
  app.setName('Sticker Studio');
  app.whenReady().then(main).catch(printError).finally(() => app.exit(process.exitCode ?? 0));
} else {
  main().catch(printError);
}
