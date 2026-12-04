#!/bin/sh
set -eu
cd "$(dirname "$0")"
(cd sender && go test ./...)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swift_modules=${WHATSTICKERS_SWIFT_CACHE:-$PWD/.build/SwiftModules}
mkdir -p "$swift_modules"
swiftc -parse-as-library -module-cache-path "$swift_modules" \
    Sources/Media.swift Sources/TimelineEdits.swift Sources/StickerPreview.swift Sources/StickerLibrary.swift \
    Tests/MediaChecks.swift -o "$work/check"
"$work/check" "$work" "${FFMPEG_PATH:-$PWD/.build/ffmpeg}"
