#!/bin/sh
set -eu
cd "$(dirname "$0")"

ffmpeg_bin=${FFMPEG_PATH:-../node_modules/ffmpeg-static/ffmpeg}
if [ ! -x "$ffmpeg_bin" ]; then
    echo 'Set FFMPEG_PATH to a native executable with libwebp_anim and libopus.' >&2
    exit 1
fi
arch=$(uname -m)
if ! lipo "$ffmpeg_bin" -verify_arch "$arch"; then
    echo "FFmpeg needs a native $arch slice." >&2
    exit 1
fi

app='.build/WhatStickers.app'
bin="$app/Contents/MacOS"
resources="$app/Contents/Resources"
mkdir -p "$bin" "$resources"
cp Info.plist "$app/Contents/Info.plist"
cp ../LICENSE "$resources/WhatStickers-LICENSE"
cp Assets/WhatStickers.icns "$resources/WhatStickers.icns"
(cd sender && MACOSX_DEPLOYMENT_TARGET=14.0 \
    CGO_CFLAGS="${CGO_CFLAGS:--O2 -g} -mmacosx-version-min=14.0" \
    go build -trimpath -o "../$bin/sticker-sender" .)
swiftc -target "$arch-apple-macos14.0" -O -parse-as-library Sources/Media.swift Sources/StickerCLI.swift -o "$bin/sticker"
swiftc -target "$arch-apple-macos14.0" -O -parse-as-library \
    Sources/Media.swift Sources/WhatsAppHelper.swift Sources/StickerPreview.swift \
    Sources/StudioModel.swift Sources/WhatStickers.swift -o "$bin/WhatStickers"
cp "$ffmpeg_bin" "$bin/ffmpeg"
for notice in LICENSE README; do
    if [ -f "$ffmpeg_bin.$notice" ]; then cp "$ffmpeg_bin.$notice" "$resources/ffmpeg.$notice"; fi
done

codesign --force --sign - --identifier com.whatstickers.studio.sender "$bin/sticker-sender"
codesign --force --sign - "$bin/sticker"
codesign --force --sign - "$bin/ffmpeg"
codesign --force --sign - "$app"
for tool in sticker sticker-sender ffmpeg; do
    ln -sfn "WhatStickers.app/Contents/MacOS/$tool" ".build/$tool"
done
printf 'Built %s/%s\n' "$PWD" "$app"
