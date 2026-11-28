import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { promisify } from 'node:util';
import { proto } from '@whiskeysockets/baileys';
import protobuf from 'protobufjs/minimal.js';
import { convertMp4, ffmpegPath, maxStickerBytes } from './media.mjs';
import { sendToSelf } from './sound-message.mjs';

const run = promisify(execFile);

function getField(bytes, number) {
  const reader = protobuf.Reader.create(bytes);
  while (reader.pos < reader.len) {
    const tag = reader.uint32();
    if (tag === ((number << 3) | 2)) return reader.bytes();
    reader.skipType(tag & 7);
  }
  assert.fail(`Missing protobuf field ${number}`);
}

test('convert an MP4 and encode its sound sticker for a linked device', async t => {
  const directory = await mkdtemp(join(tmpdir(), 'sound-sticker-test-'));
  t.after(() => rm(directory, { recursive: true, force: true }));
  const input = join(directory, 'clip.mp4');
  await run(ffmpegPath, [
    '-hide_banner', '-loglevel', 'error',
    '-f', 'lavfi', '-i', 'testsrc2=size=320x240:rate=24',
    '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000',
    '-t', '10.5', '-c:v', 'mpeg4', '-c:a', 'aac', input,
  ]);

  const media = await convertMp4(input);
  assert.equal(media.durationMs, 10_000);
  assert.equal(media.isAnimated, true);
  assert.ok(media.sticker.length <= maxStickerBytes);
  assert.equal(media.sticker.toString('ascii', 12, 16), 'VP8X');
  assert.equal(media.sticker.readUIntLE(24, 3) + 1, 512);
  assert.equal(media.sticker.readUIntLE(27, 3) + 1, 512);
  assert.equal(media.audio.toString('ascii', 0, 4), 'OggS');
  assert.ok(media.audio.subarray(0, 100).includes('OpusHead'));
  assert.equal(media.frameDurations.reduce((total, frame) => total + frame, 0), media.durationMs);

  const tail = await convertMp4(input, { start: 9.5, duration: 4 });
  assert.ok(Math.abs(tail.durationMs - 1000) <= 67);

  const originalEncode = proto.Message.encode;
  const types = [];
  let waitingFor;
  const socket = {
    user: { id: '15550000000:4@s.whatsapp.net', lid: '123456789:4@lid' },
    async waUploadToServer(path, { fileEncSha256B64, mediaType }) {
      const encrypted = await readFile(path);
      assert.equal(createHash('sha256').update(encrypted).digest('base64'), fileEncSha256B64);
      types.push(mediaType);
      return { mediaUrl: `https://example.invalid/${mediaType}`, directPath: `/${mediaType}` };
    },
    async waitForMessage(id) {
      waitingFor = id;
      return { tag: 'ack', attrs: { id } };
    },
    async relayMessage(jid, content, { messageId }) {
      assert.equal(jid, '123456789@lid');
      assert.equal(messageId, waitingFor);
      const encoded = proto.Message.encode(content).finish();
      assert.equal(proto.Message.decode(encoded).stickerMessage, null);

      const envelope = getField(encoded, 134);
      const sticker = getField(getField(envelope, 1), 26);
      const visual = proto.Message.StickerMessage.decode(sticker);
      const audio = proto.Message.AudioMessage.decode(getField(sticker, 26));
      assert.equal(visual.isAnimated, true);
      assert.equal(visual.mimetype, 'image/webp');
      assert.equal(visual.directPath, '/sticker');
      assert.equal(audio.mimetype, 'audio/ogg; codecs=opus');
      assert.equal(audio.directPath, '/audio');
      assert.equal(audio.seconds, 10);
      const encryptedLength = 16 * (Math.floor(media.audio.length / 16) + 1);
      assert.equal(audio.streamingSidecar.length, 10 * Math.ceil(encryptedLength / 65_536));

      const linkedDevice = proto.Message.encode({
        deviceSentMessage: { destinationJid: jid, message: { ...content } },
      }).finish();
      const linkedDeviceField = getField(linkedDevice, 31);
      assert.deepEqual(getField(linkedDeviceField, 2), encoded);
    },
  };
  assert.deepEqual(await sendToSelf(socket, media), { messageId: waitingFor, acknowledged: true });
  assert.deepEqual(types, ['sticker', 'audio']);
  assert.equal(proto.Message.encode, originalEncode);
});
