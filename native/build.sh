#!/bin/sh
set -eu
cd "$(dirname "$0")"

ffmpeg_bin=${FFMPEG_PATH:-../node_modules/ffmpeg-static/ffmpeg}
if [ ! -x "$ffmpeg_bin" ]; then
    echo 'Set FFMPEG_PATH to a native executable with libwebp_anim and libopus.' >&2
    exit 1
fi
arch=$(uname -m)
source_root="$PWD"
if ! lipo "$ffmpeg_bin" -verify_arch "$arch"; then
    echo "FFmpeg needs a native $arch slice." >&2
    exit 1
fi
if ! "$ffmpeg_bin" -hide_banner -filters | awk '$2 == "drawtext" {draw=1} $2 == "lutyuv" {color=1} END {exit !(draw && color)}' ||
   ! "$ffmpeg_bin" -hide_banner -filters | awk '$2 == "aevalsrc" {effects=1} $2 == "amix" {mix=1} $2 == "adelay" {delay=1} $2 == "color" {canvas=1} END {exit !(effects && mix && delay && canvas)}' ||
   ! "$ffmpeg_bin" -hide_banner -demuxers | awk '$2 == "gif" {gif=1} $2 == "matroska,webm" {webm=1} $2 == "wav" {wav=1} $2 == "mp3" {mp3=1} END {exit !(gif && webm && wav && mp3)}'; then
    echo 'Use the full FFmpeg build from npm ci or rebuild the bundled FFmpeg.' >&2
    exit 1
fi

app='.build/WhatStickers.app'
bin="$app/Contents/MacOS"
resources="$app/Contents/Resources"
swift_modules=${WHATSTICKERS_SWIFT_CACHE:-$PWD/.build/SwiftModules}
mkdir -p "$bin" "$resources" "$swift_modules"
cp Info.plist "$app/Contents/Info.plist"
cp ../LICENSE "$resources/WhatStickers-LICENSE"
cp Assets/WhatStickers.icns "$resources/WhatStickers.icns"
(cd sender && MACOSX_DEPLOYMENT_TARGET=14.0 \
    CGO_CFLAGS="${CGO_CFLAGS:--O2 -g} -mmacosx-version-min=14.0" \
    go build -trimpath -buildvcs=false -o "../$bin/sticker-sender" .)
swiftc -target "$arch-apple-macos14.0" -O -parse-as-library \
    -module-cache-path "$swift_modules" \
    -file-prefix-map "$source_root=WhatStickers/native" \
    Sources/Media.swift Sources/TimelineEdits.swift Sources/StickerCLI.swift -o "$bin/sticker"
swiftc -target "$arch-apple-macos14.0" -O -parse-as-library \
    -module-cache-path "$swift_modules" \
    -file-prefix-map "$source_root=WhatStickers/native" \
    Sources/Media.swift Sources/WhatsAppHelper.swift Sources/StickerPreview.swift \
    Sources/StickerLibrary.swift Sources/StickerBatch.swift Sources/StickerTools.swift \
    Sources/StudioModel.swift Sources/TimelineEdits.swift Sources/TimelineEditor.swift \
    Sources/WhatStickers.swift -o "$bin/WhatStickers"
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
