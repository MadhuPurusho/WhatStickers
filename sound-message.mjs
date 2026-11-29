import { createCipheriv, createHash, createHmac } from 'node:crypto';
import {
  generateMessageIDV2,
  getMediaKeys,
  jidNormalizedUser,
  prepareWAMessageMedia,
  proto,
} from '@whiskeysockets/baileys';
import { canvasSize } from './sticker-constants.mjs';

const { Message } = proto;
const originalEncode = Message.encode;
const soundAudio = Symbol('sound sticker audio');

function encodeSoundSticker(message, writer) {
  const audio = message[soundAudio];
  if (!audio) return originalEncode(message, writer);

  // Keep stickerMessage visible to Baileys for media routing, and encode its future-proof wrapper on the wire.
  const { stickerMessage, ...rest } = message;
  const sticker = Message.StickerMessage.encode(stickerMessage)
    .uint32((26 << 3) | 2).bytes(Message.AudioMessage.encode(audio).finish())
    .finish();
  return originalEncode(rest, writer)
    .uint32((134 << 3) | 2).fork()
    .uint32((1 << 3) | 2).fork()
    .uint32((26 << 3) | 2).bytes(sticker)
    .ldelim().ldelim();
}

async function streamingSidecar(audio, { mediaKey, fileEncSha256 }) {
  const { iv, cipherKey, macKey } = await getMediaKeys(mediaKey, 'audio');
  const cipher = createCipheriv('aes-256-cbc', cipherKey, iv);
  const ciphertext = Buffer.concat([cipher.update(audio), cipher.final()]);
  const fileMac = createHmac('sha256', macKey).update(iv).update(ciphertext).digest().subarray(0, 10);
  const hash = createHash('sha256').update(ciphertext).update(fileMac).digest();
  if (!hash.equals(fileEncSha256)) throw new Error('The encrypted audio hash did not match the upload.');

  const tags = [];
  const chunkSize = 64 * 1024;
  for (let offset = 0; offset < ciphertext.length; offset += chunkSize) {
    // A chunk uses the preceding ciphertext block as its CBC IV, or the original IV for the first chunk.
    const chunkIv = offset === 0 ? iv : ciphertext.subarray(offset - 16, offset);
    const chunk = ciphertext.subarray(offset, offset + chunkSize);
    tags.push(createHmac('sha256', macKey).update(chunkIv).update(chunk).digest().subarray(0, 10));
  }
  return Buffer.concat(tags);
}

export async function sendToSelf(socket, { sticker, audio, durationMs, isAnimated }) {
  const user = socket.user;
  if (!user?.id) throw new Error('Link your WhatsApp account before sending a sticker.');
  const jid = jidNormalizedUser(user.lid || user.id);
  if (!jid) throw new Error('WhatsApp did not return an address for your own chat.');

  const uploadOptions = { upload: socket.waUploadToServer, mediaUploadTimeoutMs: 60_000 };
  const { stickerMessage } = await prepareWAMessageMedia({
    sticker, isAnimated, width: canvasSize, height: canvasSize,
  }, uploadOptions);
  const { audioMessage } = await prepareWAMessageMedia({
    audio, mimetype: 'audio/ogg; codecs=opus', seconds: Math.ceil(durationMs / 1000),
  }, uploadOptions);
  if (!stickerMessage || !audioMessage?.mediaKey || !audioMessage.fileEncSha256) {
    throw new Error('WhatsApp did not return the media metadata needed for the sticker.');
  }
  audioMessage.streamingSidecar = await streamingSidecar(audio, audioMessage);

  const content = { stickerMessage, [soundAudio]: audioMessage };
  const messageId = generateMessageIDV2(user.id);
  // Baileys also calls this encoder inside DeviceSentMessage for the user's other devices.
  Message.encode = encodeSoundSticker;
  try {
    const [ack] = await Promise.all([
      socket.waitForMessage(messageId, 30_000),
      socket.relayMessage(jid, content, { messageId }),
    ]);
    if (ack?.attrs?.error) throw new Error(`WhatsApp rejected the sticker (${ack.attrs.error}).`);
    return { messageId, acknowledged: ack?.tag === 'ack' };
  } finally {
    Message.encode = originalEncode;
  }
}
