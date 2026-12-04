#!/bin/sh
set -eu
cd "$(dirname "$0")"
(cd sender && go test ./...)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -parse-as-library Sources/Media.swift Sources/StickerPreview.swift Tests/MediaChecks.swift -o "$work/check"
"$work/check" "$work" "${FFMPEG_PATH:-$PWD/.build/ffmpeg}"
