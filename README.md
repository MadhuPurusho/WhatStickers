# WhatStickers

The native macOS app turns a video or GIF into a WhatsApp sticker. Trim the clip, add a caption, preview the result, and export it locally. You can send stickers with sound to **Message yourself** after linking a device.

- Choose an MP4, MOV, M4V, WebM, or GIF and trim a clip up to 10 seconds.
- Preview the sticker with playback, scrubbing, and mute controls.
- Export WebP and Ogg files or a ZIP. Sources without audio export as WebP only.

This is an unofficial WhatsApp client. Sound playback requires a WhatsApp client that supports sound stickers.

## Native macOS development

The `native` branch builds **WhatStickers.app** with a SwiftUI window and the native WhatsApp sender. To build it, install the Xcode Command Line Tools and Go 1.27.4. Use the full FFmpeg build installed by `npm ci` or set `FFMPEG_PATH` to a native build with `libwebp_anim`, `libopus`, `drawtext`, `lutyuv`, GIF, and WebM support.

```sh
./native/build.sh
open "native/.build/WhatStickers.app"
./native/test.sh
```

The app bundles the CLI and FFmpeg, so opening the built bundle does not require the build tools.

```sh
./native/.build/sticker clip.mp4 --export ./new-export
./native/.build/sticker clip.gif --export ./silent-export
./native/.build/sticker clip.mp4
```

The GUI and CLI share an encrypted session in `~/Library/Application Support/WhatStickers/native/`. The encryption key is in macOS Keychain under **WhatStickers Native**. Links created by older native builds still use their original storage and Keychain entry. Existing Electron users pair the native app as a new device. The build is signed for local development. Live pairing and playback should be checked in **Message yourself** before release.

## Install the Electron app on macOS

Install [Node.js](https://nodejs.org/en/download) 22.12 or newer and Git. From a checkout of this repository, run the following commands:

```sh
npm ci
npm start
```

The dependency installer downloads FFmpeg. On first launch, Electron may download its runtime. After setup, you can also double-click `Launch WhatStickers.command` in Finder.

The Electron app accepts MP4 and MOV files with audio. If you prefer an existing FFmpeg build, it needs the `libwebp_anim` and `libopus` encoders. Set its path when launching the app.

```sh
FFMPEG_PATH=/path/to/ffmpeg npm start
```

## Make a sticker in the native app

1. Drop a video or GIF into the window or choose one with the file picker.
2. Use the thumbnail timeline or the start and length fields to trim a clip. **Fit** keeps the full frame with transparent padding. **Fill** crops around the center.
3. Open **Appearance** to add a caption, change its placement, or adjust the color. Choose **Create sticker** to see the rendered result.
4. Choose **Export…** to set a name and save the media files or a ZIP. A source with no audio exports as WebP only. If the name exists, the app adds a number to the new export.
5. To send a sound sticker, choose **Link device** first, then **Send to myself**. Open **Message yourself** on your phone to confirm receipt and playback.

Open **Timeline…** for a separate editor window. Trim the clip, remove or restore its video and original audio independently, and drag sound effects into position. Choose a built-in effect or import a WAV, MP3, or M4A file. **Create & Preview** plays the finished mix when you press Play. Removing video leaves a black sticker canvas.

To link, use **WhatsApp → Linked Devices → Link a device** on your phone to scan the QR code. Use **Check connection** to verify the saved link. If it expires, clear it and link again. After an unconfirmed send, check your chat before choosing **Retry send**.

- Choose **Save to Library** to keep the sticker and edit settings on this Mac. Open it again, find the local library in Finder, or move an entry to Trash. A saved sticker can still play and export if the source moves.
- Open **Batch** to choose several files and an output folder. The app uses the first 10 seconds and selected framing. You can skip a clip and retry skipped or failed clips from the queue.

## Use the Electron command line

Export media locally. The output directory must be new.

```sh
npm run sticker -- "/path/to/clip.mov" --export ./sticker-preview
```

Send a sticker to your WhatsApp self-chat.

```sh
npm run sticker -- "/path/to/clip.mov"
```

The CLI uses the first 10 seconds and shares the app’s saved link. If you have yet to pair, it displays a QR code in the terminal. Keep the code out of screenshots and logs.

## Privacy and linked devices

- Preview and export work offline. FFmpeg writes temporary conversion files. Saved stickers stay in your local library, and exports stay in the folder you choose.
- Sending uploads the encoded WebP and Ogg Opus tracks to WhatsApp. Full chat history sync is disabled. WhatsApp still supplies the account and device identifiers, Signal keys, and protocol state a linked device needs.
- On macOS, the Electron build keeps its encrypted session in its original application support directory. macOS Keychain protects the encryption key. WhatStickers verifies the encrypted copy before removing an older project-local `.wa-auth` session. [Electron credential storage](https://www.electronjs.org/docs/latest/api/safe-storage)
- **Clear saved link** clears the app’s local copy. To revoke the linked device on your account, open **WhatsApp → Linked Devices** on your phone and log out the WhatStickers session.
- Keep videos, exported stickers, QR screenshots, and session data out of commits. Review the staged paths with `git diff --cached --name-only` before pushing. If credentials were shared, revoke the linked device and remove the data from Git history. [GitHub’s sensitive-data guide](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/removing-sensitive-data-from-a-repository)

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| `npm ci` fails | Run `node --version` and confirm you have Node.js 22.12 or newer. Installation needs internet access to fetch dependencies and FFmpeg. |
| FFmpeg is missing a feature | Use the full build from `npm ci`, or use `FFMPEG_PATH` with a build that supports the formats and filters listed above. |
| WhatStickers rejects the input | Choose an MP4, MOV, M4V, WebM, or GIF and select a range of up to 10 seconds. |
| The saved link expired | Choose **Clear saved link** from the WhatsApp menu and pair again with your phone. |
| The sticker arrives without audible sound | Open it in an up-to-date WhatsApp client that supports sound stickers and tap the sticker’s play control. |

## Development

```sh
npm test
```

The tests generate a synthetic MP4 and verify conversion, the sound sticker envelope for linked-device sync, and encrypted session migration. They run offline with fabricated account data.

| Area | Files |
| --- | --- |
| Native editor, library, and batch tools | [native/Sources/](native/Sources/) |
| Native WhatsApp sender | [native/sender/](native/sender/) |
| Electron window, preview, and trim controls | [desktop/](desktop/) |
| Media conversion and export | [media.mjs](media.mjs) |
| WhatsApp pairing and sound sticker messages | [whatsapp.mjs](whatsapp.mjs), [sound-message.mjs](sound-message.mjs) |
| Encrypted session storage | [session-store.mjs](session-store.mjs), [system-session.mjs](system-session.mjs) |
| Command-line entry point | [sticker.mjs](sticker.mjs) |

The converter generates a 512 × 512 WebP within the 500 KB animated or 100 KB static sticker limit. When the source has audio, it aligns a mono Ogg Opus track with the animation. The sender combines the two media descriptors in the sound sticker message. [WhatsApp sticker requirements](https://github.com/WhatsApp/stickers/blob/main/Android/README.md#sticker-art-and-app-requirements) · [Sound sticker encoding reference](https://github.com/coelhobugado/whatsapp-figurinhas-com-som/blob/main/src/sound-sticker.ts)

The `native` branch is the default for macOS development. The `android` branch contains the Android app.

## License

[MIT](LICENSE)
