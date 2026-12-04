# WhatStickers

WhatStickers turns an MP4 or MOV into an animated WhatsApp sticker with its original sound. The desktop app lets you trim the clip, preview the animation and audio together, export both media files, and send the complete sticker to **Message yourself**.

- Choose an MP4 or MOV with an audio track and trim a clip up to 10 seconds.
- Preview the sticker with playback, scrubbing, and mute controls.
- Export `sticker.webp` and `audio.ogg` locally or send the combined sound sticker through a linked WhatsApp device.

This is an unofficial WhatsApp client. Sound playback requires a WhatsApp client that supports sound stickers.

## Native macOS development

The `native` branch builds **WhatStickers.app** with a SwiftUI window and the native WhatsApp sender. To build it, install the Xcode Command Line Tools and Go 1.27.4. Set `FFMPEG_PATH` to a native FFmpeg executable with `libwebp_anim` and `libopus`, or use the development copy installed by `npm ci`.

```sh
./native/build.sh
open "native/.build/WhatStickers.app"
./native/test.sh
```

Drop an MP4 or MOV into the window or choose one with the file picker. Set a start time and length, then choose **Create sticker**. From the preview you can export locally or choose **Send to myself**. To pair ahead of time, choose **WhatsApp → Link device** and scan the QR code in the window from **Linked devices** on your phone. The app bundles the CLI and FFmpeg, so opening the built bundle does not require the build tools.

```sh
./native/.build/sticker clip.mp4 --export ./new-export
./native/.build/sticker clip.mp4
```

The GUI and CLI share an encrypted session in `~/Library/Application Support/WhatStickers/native/`. The encryption key is in macOS Keychain under **WhatStickers Native**. Links created by older native builds still use their original storage and Keychain entry. Existing Electron users pair the native app as a new device. The build is signed for local development. Live pairing and playback should be checked in **Message yourself** before release.

## Install the Electron app on macOS

Install [Node.js](https://nodejs.org/en/download) 22.12 or newer and Git. The desktop app has been tested on macOS.

```sh
git clone https://github.com/MadhuPurusho/WhatStickers.git
cd WhatStickers
npm ci
npm start
```

The dependency installer downloads FFmpeg. On first launch, Electron may download its runtime. After setup, you can also double-click `Launch WhatStickers.command` in Finder.

If you prefer an existing FFmpeg build, it needs the `libwebp_anim` and `libopus` encoders. Set its path when launching WhatStickers.

```sh
FFMPEG_PATH=/path/to/ffmpeg npm start
```

## Make a sticker

1. Drop an MP4 or MOV anywhere in the WhatStickers window or select **Choose a video**.
2. Set the **Start time** and **Clip length**. Use **Original** to find the part you want.
3. Choose **Create sticker**, then listen to the result in **Preview**.
4. Choose **Export files** to save the WebP and Ogg files in a new subfolder, or choose **Send to myself** to send a single sound sticker in WhatsApp.

For the first send, open **WhatsApp → Linked Devices → Link a device** on your phone and scan the QR code shown in WhatStickers. You can also pair ahead of time with **Link device**. After sending, open your **Message yourself** chat in WhatsApp to play the sticker.

## Use the command line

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

- Preview and export work offline. FFmpeg reads the selected MP4 or MOV and writes temporary conversion files. Exported media stays in the folder you choose.
- Sending uploads the encoded WebP and Ogg Opus tracks to WhatsApp. Full chat history sync is disabled. WhatsApp still supplies the account and device identifiers, Signal keys, and protocol state a linked device needs.
- On macOS, the Electron build keeps its encrypted session in its original application support directory. macOS Keychain protects the encryption key. WhatStickers verifies the encrypted copy before removing an older project-local `.wa-auth` session. [Electron credential storage](https://www.electronjs.org/docs/latest/api/safe-storage)
- **Manage link → Clear saved link** clears the app’s local copy. To revoke the linked device on your account, open **WhatsApp → Linked Devices** on your phone and log out the WhatStickers session.
- Keep videos, exported stickers, QR screenshots, and session data out of commits. Review the staged paths with `git diff --cached --name-only` before pushing. If credentials were shared, revoke the linked device and remove the data from Git history. [GitHub’s sensitive-data guide](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/removing-sensitive-data-from-a-repository)

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| `npm ci` fails | Run `node --version` and confirm you have Node.js 22.12 or newer. Installation needs internet access to fetch dependencies and FFmpeg. |
| FFmpeg is missing or lacks an encoder | Use `FFMPEG_PATH` with a build that includes `libwebp_anim` and `libopus`. |
| WhatStickers rejects the input | Choose an MP4 or MOV with an audio track and a clip no longer than 10 seconds. |
| The saved link expired | Clear it under **Manage link** and pair again with your phone. |
| The sticker arrives without audible sound | Open it in an up-to-date WhatsApp client that supports sound stickers and tap the sticker’s play control. |

## Development

```sh
npm test
```

The tests generate a synthetic MP4 and verify conversion, the sound sticker envelope for linked-device sync, and encrypted session migration. They run offline with fabricated account data.

| Area | Files |
| --- | --- |
| Electron window, preview, and trim controls | [desktop/](desktop/) |
| Media conversion and export | [media.mjs](media.mjs) |
| WhatsApp pairing and sound sticker messages | [whatsapp.mjs](whatsapp.mjs), [sound-message.mjs](sound-message.mjs) |
| Encrypted session storage | [session-store.mjs](session-store.mjs), [system-session.mjs](system-session.mjs) |
| Command-line entry point | [sticker.mjs](sticker.mjs) |

The converter generates a 512 × 512 animated WebP within the 500 KB animated sticker limit and aligns it with mono Ogg Opus audio. The sender uploads them separately and combines their media descriptors in the WhatsApp sound sticker message. [WhatsApp sticker requirements](https://github.com/WhatsApp/stickers/blob/main/Android/README.md#sticker-art-and-app-requirements) · [Sound sticker encoding reference](https://github.com/coelhobugado/whatsapp-figurinhas-com-som/blob/main/src/sound-sticker.ts)

The `native` branch is the default for macOS development. The `android` branch contains the Android app.

## License

[MIT](LICENSE)
