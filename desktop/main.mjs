import { randomUUID } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { stat } from 'node:fs/promises';
import { basename, dirname, extname, join } from 'node:path';
import { Readable } from 'node:stream';
import { fileURLToPath } from 'node:url';
import { app, BrowserWindow, dialog, ipcMain, protocol, session, shell } from 'electron';
import QRCode from 'qrcode';
import { convertMp4, exportSticker, validateMp4 } from '../media.mjs';
import { sendToSelf } from '../sound-message.mjs';
import { forgetWhatsAppSession, hasWhatsAppSession, withWhatsApp } from '../whatsapp.mjs';

// Electron uses this name to look up the existing encryption key.
app.setName('Sticker Studio');
protocol.registerSchemesAsPrivileged([{
  scheme: 'sticker-source',
  privileges: { standard: true, secure: true, stream: true },
}]);

let window;
let source;
let rendered;
let lastExport;
let job;
let closeRequested = false;
const html = new URL('./index.html', import.meta.url);
const previewPartition = 'sticker-studio-preview';

function report(event, detail) {
  if (window && !window.isDestroyed()) window.webContents.send('studio:progress', { event, detail });
}

async function runJob(kind, action) {
  if (job) throw new Error('Wait for the current action to finish.');
  const controller = new AbortController();
  const current = { kind, controller, cancellable: kind !== 'export' && kind !== 'source' && kind !== 'forget' };
  job = current;
  try {
    return await action(current);
  } finally {
    job = undefined;
    if (closeRequested) {
      closeRequested = false;
      setImmediate(() => window?.close());
    }
  }
}

async function selectSource(path) {
  const info = await validateMp4(path);
  const extension = extname(path).toLowerCase();
  const url = `sticker-source://clip/${randomUUID()}${extension}`;
  source = { path, url };
  rendered = undefined;
  lastExport = undefined;
  return { name: basename(path), size: info.size, url };
}

async function serveSource(request) {
  const active = source;
  if (!active || request.url !== active.url) return new Response(null, { status: 404 });
  const info = await stat(active.path).catch(() => null);
  if (!info?.isFile() || info.size === 0) return new Response(null, { status: 404 });

  const range = request.headers.get('range');
  const match = range?.match(/^bytes=(\d*)-(\d*)$/);
  const start = match?.[1] ? Number(match[1]) : match?.[2] ? Math.max(0, info.size - Number(match[2])) : 0;
  const end = match?.[1] && match[2] ? Math.min(info.size - 1, Number(match[2])) : info.size - 1;
  if ((range && (!match || (!match[1] && !match[2]))) || start > end) {
    return new Response(null, { status: 416, headers: { 'Content-Range': `bytes */${info.size}` } });
  }
  const headers = {
    'Content-Type': extname(active.path).toLowerCase() === '.mov' ? 'video/quicktime' : 'video/mp4',
    'Cache-Control': 'no-store',
    'Accept-Ranges': 'bytes',
    'Content-Length': String(end - start + 1),
  };
  if (range) headers['Content-Range'] = `bytes ${start}-${end}/${info.size}`;
  const stream = Readable.toWeb(createReadStream(active.path, { start, end }));
  return new Response(stream, { status: range ? 206 : 200, headers });
}

function linkOrSend(kind) {
  return runJob(kind, async current => {
    const media = rendered;
    if (kind === 'send' && !media) throw new Error('Create a sticker before sending.');
    report('connecting');
    let qrVersion = 0;
    return withWhatsApp(async socket => {
      qrVersion += 1;
      if (kind === 'link') return { linked: true };
      current.cancellable = false;
      report('sending');
      return { linked: true, ...await sendToSelf(socket, media) };
    }, {
      signal: current.controller.signal,
      onQr(code) {
        const version = ++qrVersion;
        QRCode.toDataURL(code, { width: 276, margin: 3 })
          .then(url => {
            if (job === current && version === qrVersion && !current.controller.signal.aborted) {
              report('qr', url);
            }
          })
          .catch(() => current.controller.abort(new Error('Could not draw the pairing code.')));
      },
    });
  });
}

function handle(channel, action) {
  ipcMain.handle(`studio:${channel}`, async (event, ...args) => {
    if (event.sender !== window?.webContents || event.senderFrame?.url !== html.href) {
      return { error: 'This window cannot use the Studio controls.' };
    }
    try {
      return { value: await action(...args) };
    } catch (error) {
      return { error: error.message, code: error.code ?? error.name };
    }
  });
}

handle('pick', () => runJob('source', async () => {
  const result = await dialog.showOpenDialog(window, {
    title: 'Choose a video',
    properties: ['openFile'],
    filters: [{ name: 'Video', extensions: ['mp4', 'mov'] }],
  });
  return result.canceled ? null : selectSource(result.filePaths[0]);
}));
handle('drop', path => runJob('source', () => selectSource(path)));
handle('convert', ({ start, duration }) => runJob('convert', async current => {
  if (!source) throw new Error('Choose a video first.');
  rendered = undefined;
  lastExport = undefined;
  rendered = await convertMp4(source.path, {
    start, duration,
    signal: current.controller.signal,
    onProgress: step => report('conversion', step),
  });
  return rendered;
}));
handle('export', () => runJob('export', async () => {
  if (!rendered || !source) throw new Error('Create a sticker before exporting.');
  const result = await dialog.showOpenDialog(window, {
    title: 'Choose a folder for the sticker files',
    defaultPath: dirname(source.path),
    properties: ['openDirectory', 'createDirectory'],
  });
  if (result.canceled) return null;

  const stem = basename(source.path, extname(source.path));
  for (let suffix = 1; suffix <= 100; suffix += 1) {
    const name = `${stem}-sticker${suffix === 1 ? '' : `-${suffix}`}`;
    const directory = join(result.filePaths[0], name);
    try {
      await exportSticker(directory, rendered);
      lastExport = join(directory, 'sticker.webp');
      return name;
    } catch (error) {
      if (error.code !== 'EEXIST' || error.syscall !== 'mkdir') throw error;
    }
  }
  throw new Error('Choose a folder with room for a new sticker export.');
}));
handle('reveal', () => {
  if (lastExport) shell.showItemInFolder(lastExport);
});
handle('session', hasWhatsAppSession);
handle('link', () => linkOrSend('link'));
handle('send', () => linkOrSend('send'));
handle('cancel', () => {
  if (job?.cancellable) job.controller.abort();
});
handle('forget', () => runJob('forget', async () => {
  const result = await dialog.showMessageBox(window, {
    type: 'question',
    message: 'Clear the saved WhatsApp link?',
    detail: 'WhatStickers will ask you to link again. To remove the device from your account, use Linked Devices on your phone.',
    buttons: ['Keep link', 'Clear saved link'],
    defaultId: 0,
    cancelId: 0,
  });
  if (result.response !== 1) return false;
  await forgetWhatsAppSession();
  return true;
}));

async function openWindow() {
  window = new BrowserWindow({
    title: 'WhatStickers',
    width: 1136,
    height: 838,
    minWidth: 480,
    minHeight: 660,
    backgroundColor: '#f3f1e8',
    titleBarStyle: process.platform === 'darwin' ? 'hiddenInset' : 'default',
    trafficLightPosition: { x: 18, y: 21 },
    webPreferences: {
      preload: fileURLToPath(new URL('./preload.cjs', import.meta.url)),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
      partition: previewPartition,
    },
  });
  window.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
  window.webContents.on('will-navigate', event => event.preventDefault());
  window.webContents.session.setPermissionRequestHandler((_contents, _permission, callback) => callback(false));
  window.on('close', event => {
    if (!job) return;
    event.preventDefault();
    if (job.cancellable) {
      closeRequested = true;
      job.controller.abort();
      report('closePending');
    } else {
      report('closeBusy');
    }
  });
  window.on('closed', () => {
    window = undefined;
    source = undefined;
    rendered = undefined;
    lastExport = undefined;
  });
  await window.loadFile(fileURLToPath(html));
}

if (!app.requestSingleInstanceLock()) {
  app.quit();
} else {
  app.on('second-instance', () => {
    if (window?.isMinimized()) window.restore();
    window?.focus();
  });
  app.on('window-all-closed', () => { if (process.platform !== 'darwin') app.quit(); });
  app.whenReady().then(async () => {
    session.fromPartition(previewPartition, { cache: false }).protocol.handle('sticker-source', serveSource);
    await openWindow();
    app.on('activate', () => { if (!window) void openWindow(); });
  }).catch(error => {
    dialog.showErrorBox('WhatStickers could not open', error.message);
    app.quit();
  });
}
