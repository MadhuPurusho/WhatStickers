#!/bin/sh
set -eu

SOURCE_COMMIT='b5bcc8d8e70f055333cd5efc317e3eb55bf0c9a5'
NDK_VERSION='27.3.13750724'
ANDROID_API='28'
APP_DIR="$(CDPATH= cd -- "$(dirname -- "$0")/../app" && pwd)"
WORK_DIR="${WHATSTICKERS_NODE_BUILD_DIR:-${TMPDIR:-/tmp}/whatstickers-node-mobile}"

if [ "$(uname -s)" != 'Linux' ]; then
    echo 'Node Mobile Android source builds require Linux; use prepare-node-runtime.sh on macOS.' >&2
    exit 1
fi

SDK_ROOT="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
if [ -z "$SDK_ROOT" ]; then
    echo 'Set ANDROID_HOME or ANDROID_SDK_ROOT to the Android SDK directory.' >&2
    exit 1
fi
NDK_PATH="${ANDROID_NDK_HOME:-$SDK_ROOT/ndk/$NDK_VERSION}"
if [ ! -x "$NDK_PATH/ndk-build" ]; then
    echo "Install Android NDK $NDK_VERSION in the SDK Manager first." >&2
    exit 1
fi

mkdir -p "$WORK_DIR"
if [ ! -d "$WORK_DIR/.git" ]; then
    git clone --filter=blob:none --no-checkout https://github.com/fogtape/nodejs-mobile "$WORK_DIR"
fi
git -C "$WORK_DIR" fetch --depth 1 origin "$SOURCE_COMMIT"
git -C "$WORK_DIR" checkout --detach "$SOURCE_COMMIT"
test "$(git -C "$WORK_DIR" rev-parse HEAD)" = "$SOURCE_COMMIT"

python3 -m venv "$WORK_DIR/.venv"
. "$WORK_DIR/.venv/bin/activate"
python -m pip install --disable-pip-version-check setuptools
(cd "$WORK_DIR" && ./scripts/prepare.sh)

mkdir -p "$APP_DIR/src/main/jniLibs/arm64-v8a" "$APP_DIR/src/main/jniLibs/x86_64" "$APP_DIR/src/main/cpp/node/include"
(
    cd "$WORK_DIR/out"
    NODEJS_MOBILE_FLAVOR=lite ./tools/android_build.sh "$NDK_PATH" "$ANDROID_API" arm64
    NODEJS_MOBILE_FLAVOR=lite ./tools/android_build.sh "$NDK_PATH" "$ANDROID_API" x86_64
)

cp "$WORK_DIR/out_android/arm64-v8a/libnode.so" "$APP_DIR/src/main/jniLibs/arm64-v8a/libnode.so"
cp "$WORK_DIR/out_android/x86_64/libnode.so" "$APP_DIR/src/main/jniLibs/x86_64/libnode.so"
rm -rf "$APP_DIR/src/main/cpp/node/include/node"
cp -R "$WORK_DIR/out/include/node" "$APP_DIR/src/main/cpp/node/include/node"
test -s "$APP_DIR/src/main/cpp/node/include/node/node.h"
printf 'Built pinned Node Mobile source %s for arm64-v8a and x86_64.\n' "$SOURCE_COMMIT"
