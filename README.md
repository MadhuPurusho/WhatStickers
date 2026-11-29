# WhatStickers

WhatStickers turns a short MP4 into an animated WhatsApp sticker with its original sound. The `android` branch contains the Android app; `main` contains the macOS desktop app.

## Android APK (`android` branch)

The Android app lets you pick an MP4, trim up to 10 seconds, preview the animation and sound together, export the files, and optionally send the sound sticker to your WhatsApp **Message yourself** chat.

### Build requirements

- macOS or Linux, Git, Node.js 22.12 or newer, and JDK 17.
- Android SDK Platform 36 and Build Tools 36.0.0.
- Android NDK 27.3.13750724 and CMake 3.22.1.
- Python 3.12 or 3.13 with `venv` for the Linux source build.

Open the project in Android Studio and install the listed SDK components with SDK Manager, or install them from a terminal using `sdkmanager`.

### Build on macOS

The Node Mobile 24.22.1-0 Android archive is pinned by SHA-256 in the preparation script. The script verifies the archive before extracting its libraries and headers. The source-build script is also provided for Linux builds from the pinned Node Mobile commit.

```sh
git clone --branch android --single-branch https://github.com/MadhuPurusho/WhatStickers.git
cd WhatStickers
./android-app/tools/prepare-node-runtime.sh
./android-app/gradlew :app:assembleDebug
```

The APK is created at `android-app/app/build/outputs/apk/debug/app-debug.apk`. Install it on a connected Android device with:

```sh
adb install -r android-app/app/build/outputs/apk/debug/app-debug.apk
```

You can also copy the APK to your phone and open it there; Android will show its normal sideload confirmation. Debug APKs are for personal installation and development, not Play Store release.

### Build on Linux

To build Node Mobile from its pinned source commit on Linux, install the SDK components above and set `ANDROID_HOME` or `ANDROID_SDK_ROOT` to your SDK directory, then run:

```sh
./android-app/tools/build-node-mobile-source.sh
./android-app/gradlew :app:assembleDebug
```

The source script checks out an exact Node Mobile commit and builds the arm64 and x86_64 libraries. Gradle verifies its own downloaded distribution checksum, installs the locked Node dependencies without running package install scripts, and stages the runtime into the app assets.

GitHub Actions also builds a debug APK for pushes, pull requests, or manual runs on `android`. It downloads the version-pinned Node Mobile archive, verifies its SHA-256, and uploads the APK plus a SHA-256 file as a short-lived artifact. The build workflow does not sign a release APK.

### Use the Android app

1. Choose an MP4 from Android's system document picker.
2. Trim the clip and preview the selected part.
3. Create the sound sticker, then preview or export its WebP and Ogg files.
4. To send it, choose **Link device**, then scan the temporary QR code from **WhatsApp → Linked Devices → Link a device** on your phone.
5. Choose **Send to myself**. The sticker is sent to your own WhatsApp chat.

Export works without linking WhatsApp. To revoke a linked device, use **WhatsApp → Linked Devices** on your phone. **Clear saved link** removes the local encrypted session; it does not revoke the device from your WhatsApp account by itself.

### Android privacy and security

- Video selection uses Android's document picker. The app asks for no broad photo, video, or storage permission. The selected MP4 is copied into app-private cache, with a 512 MB input limit. The app removes that cache when you select another video and at the next app launch. Cache deletion is not a guaranteed secure erase on flash storage.
- Conversion and preview run on the phone. Export writes only to the folder you choose. Sending uploads the sticker and audio to WhatsApp.
- The app requests Android's `INTERNET` permission for WhatsApp. Pairing and sending connect directly to WhatsApp using the unofficial Baileys protocol; there is no WhatStickers server, analytics, or telemetry. WhatsApp may change this protocol, and it is not an official WhatsApp API.
- Full chat-history sync is disabled. WhatsApp still provides the linked device with the account and protocol information needed to operate it. While linking or sending, those credentials and protocol keys must be decrypted in app memory.
- The saved session is encrypted with AES-256-GCM. Its key is held in Android Keystore and is non-exportable through the app; whether the device backs it with secure hardware depends on that device. App data backups and device-transfer backups are disabled.
- The Node service and credential bridge bind only to `127.0.0.1` and require random, per-run bearer tokens. The Android network policy denies cleartext traffic outside the local loopback exception. The app also sets `FLAG_SECURE` to block ordinary screenshots and screen recording; this cannot stop a camera or a compromised/rooted device.
- This app embeds Node 24 from the community-maintained `fogtape/nodejs-mobile` project, based on Node 24.22.1. The optional source-build script pins commit `b5bcc8d8e70f055333cd5efc317e3eb55bf0c9a5`; the Android archive used by CI is separately SHA-256 pinned. The project is not an independent security audit, and the Android source package is not the official Node Mobile project. Review the [upstream notes](https://github.com/fogtape/nodejs-mobile/blob/recipe/docs/UPSTREAM-24.22.md) and [build notes](https://github.com/fogtape/nodejs-mobile/blob/recipe/docs/BUILDING.md) before changing that pin.
- Video conversion uses the pinned LGPL `ffmpeg-kit-full` dependency from the [maintained FFmpegKit project](https://github.com/ffmpegkit-maintained/ffmpeg). Review its license and notices before distributing a modified or bundled APK.

## Desktop app (`main` branch)

The desktop app, **Sticker Studio**, lets you trim a clip, preview the animation and audio together, export both media files, and send a combined sound sticker to **Message yourself**.

### Install on macOS

Install Node.js 22.12 or newer and Git.

```sh
git clone https://github.com/MadhuPurusho/WhatStickers.git
cd WhatStickers
npm ci
npm start
```

The dependency installer downloads FFmpeg. On first launch, Electron may download its runtime. You can also double-click `Launch Sticker Studio.command` in Finder. To use another FFmpeg build, it needs the `libwebp_anim` and `libopus` encoders; set its path when launching Studio:

```sh
FFMPEG_PATH=/path/to/ffmpeg npm start
```

### Make and send a desktop sticker

1. Drop an MP4 onto **Edit clip** or select **Choose a video**.
2. Set **Start time** and **Clip length**; use **Original** to find the part you want.
3. Choose **Create sticker**, then listen in **Preview**.
4. Choose **Export files** to save the WebP and Ogg files in a new subfolder, or **Send to myself** to send one sound sticker in WhatsApp.

For the first send, open **WhatsApp → Linked Devices → Link a device** on your phone and scan the QR code shown in Studio. After sending, open your **Message yourself** chat in WhatsApp to play the sticker.

### Desktop privacy

- Preview and export work offline. FFmpeg reads the selected MP4 and writes temporary conversion files. Exported media stays in the folder you choose.
- Sending uploads the encoded WebP and Ogg Opus tracks to WhatsApp. Full chat-history sync is disabled.
- On macOS, the encrypted session lives at `~/Library/Application Support/Sticker Studio/whatsapp/session.enc`; macOS Keychain protects its encryption key. See [Electron credential storage](https://www.electronjs.org/docs/latest/api/safe-storage).
- **Manage link → Clear saved link** clears the app's local copy. To revoke the linked device, open **WhatsApp → Linked Devices** on your phone and log out the Studio session.
- Keep videos, exported stickers, QR screenshots, and session data out of commits. Review staged file names before pushing. If credentials were shared, revoke the linked device and follow [GitHub's sensitive-data guide](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/removing-sensitive-data-from-a-repository).

### Command line

Export media locally; the output directory must be new:

```sh
npm run sticker -- "/path/to/clip.mp4" --export ./sticker-preview
```

To send to your WhatsApp self-chat:

```sh
npm run sticker -- "/path/to/clip.mp4"
```

The CLI uses the first 10 seconds and shares Studio's saved link. If you have not paired, it displays a QR code in the terminal. Keep the code out of screenshots and logs.

## Development

```sh
npm test
```

The tests generate a synthetic MP4 and verify conversion, the sound sticker envelope, and encrypted session migration.

| Area | Files |
| --- | --- |
| Android UI, runtime, and conversion | [android-app/](android-app/) |
| Electron window, preview, and trim controls | [desktop/](desktop/) |
| Media conversion and export | [media.mjs](media.mjs) |
| WhatsApp pairing and sound sticker messages | [whatsapp.mjs](whatsapp.mjs), [sound-message.mjs](sound-message.mjs) |
| Encrypted session storage | [session-store.mjs](session-store.mjs), [system-session.mjs](system-session.mjs) |
| Command-line entry point | [sticker.mjs](sticker.mjs) |

The converter generates a 512 × 512 animated WebP within the 500 KB sticker limit and aligns it with mono Ogg Opus audio. The sender uploads both media tracks and combines their descriptors in the WhatsApp sound sticker message. See [WhatsApp sticker requirements](https://github.com/WhatsApp/stickers/blob/main/Android/README.md#sticker-art-and-app-requirements) and the [sound sticker encoding reference](https://github.com/coelhobugado/whatsapp-figurinhas-com-som/blob/main/src/sound-sticker.ts).

## License

[MIT](LICENSE)
