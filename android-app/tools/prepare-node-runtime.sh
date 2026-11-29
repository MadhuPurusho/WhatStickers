#!/bin/sh
set -eu

VERSION='24.22.1-0'
URL="https://github.com/fogtape/nodejs-mobile/releases/download/v${VERSION}/nodejs-mobile-android-lite-${VERSION}.zip"
SHA256='87ac319660b9dbff1c3a878d5dec2e15560a42f04d7660c8ddaf87c24627ac82'
APP_DIR="$(CDPATH= cd -- "$(dirname -- "$0")/../app" && pwd)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT HUP INT TERM

curl --fail --location --silent --show-error --retry 2 --connect-timeout 20 --max-time 900 --output "$TEMP_DIR/node.zip" "$URL"
ACTUAL="$(node -e 'const fs=require("node:fs"),c=require("node:crypto");process.stdout.write(c.createHash("sha256").update(fs.readFileSync(process.argv[1])).digest("hex"))' "$TEMP_DIR/node.zip")"
if [ "$ACTUAL" != "$SHA256" ]; then
    echo 'The Node Mobile archive hash did not match the pinned SHA-256.' >&2
    exit 1
fi

mkdir -p "$APP_DIR/src/main/jniLibs/arm64-v8a" "$APP_DIR/src/main/jniLibs/x86_64" "$APP_DIR/src/main/cpp/node/include"
unzip -p "$TEMP_DIR/node.zip" 'bin/arm64-v8a/libnode.so' > "$APP_DIR/src/main/jniLibs/arm64-v8a/libnode.so"
unzip -p "$TEMP_DIR/node.zip" 'bin/x86_64/libnode.so' > "$APP_DIR/src/main/jniLibs/x86_64/libnode.so"
unzip -q "$TEMP_DIR/node.zip" 'include/node/*' -d "$TEMP_DIR/headers"
rm -rf "$APP_DIR/src/main/cpp/node/include/node"
mkdir -p "$APP_DIR/src/main/cpp/node/include"
cp -R "$TEMP_DIR/headers/include/node" "$APP_DIR/src/main/cpp/node/include/"

test -s "$APP_DIR/src/main/jniLibs/arm64-v8a/libnode.so"
test -s "$APP_DIR/src/main/jniLibs/x86_64/libnode.so"
test -s "$APP_DIR/src/main/cpp/node/include/node/node.h"
printf 'Verified Node Mobile %s; Android libraries and headers are ready.\n' "$VERSION"
