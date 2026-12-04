#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
    echo 'Usage: sh native/build-release-ffmpeg.sh SOURCE_ARCHIVES OUTPUT_DIR' >&2
    exit 1
fi
sources=$(cd "$1" && pwd)
mkdir -p "$2"
output=$(cd "$2" && pwd)
work=$(mktemp -d /private/tmp/whatstickers-ffmpeg.XXXXXX)
trap 'rm -rf "$work"' EXIT
prefix="$work/deps"
jobs=${JOBS:-8}
export MACOSX_DEPLOYMENT_TARGET=14.0
export CFLAGS="-O2 -ffile-prefix-map=$work=."
export CXXFLAGS="$CFLAGS"
export PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig"

for archive in ffmpeg-8.1.4.tar.xz libwebp-1.6.0.tar.gz opus-1.6.1.tar.gz \
    freetype-2.14.3.tar.gz harfbuzz-15.1.0.tar.xz; do
    tar -xf "$sources/$archive" -C "$work"
done

cd "$work/libwebp-1.6.0"
./configure --prefix="$prefix" --disable-shared --enable-static --disable-gl --disable-sdl \
    --disable-png --disable-jpeg --disable-tiff --disable-gif
make -j"$jobs"
make install

cd "$work/opus-1.6.1"
./configure --prefix="$prefix" --disable-shared --enable-static --disable-doc --disable-extra-programs
make -j"$jobs"
make install

cmake -S "$work/freetype-VER-2-14-3" -B "$work/freetype-build" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$prefix" -DBUILD_SHARED_LIBS=OFF \
    -DFT_DISABLE_ZLIB=ON -DFT_DISABLE_BZIP2=ON -DFT_DISABLE_PNG=ON \
    -DFT_DISABLE_HARFBUZZ=ON -DFT_DISABLE_BROTLI=ON
cmake --build "$work/freetype-build" --parallel "$jobs"
cmake --install "$work/freetype-build"

cmake -S "$work/harfbuzz-15.1.0" -B "$work/harfbuzz-build" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_PREFIX_PATH="$prefix" \
    -DBUILD_SHARED_LIBS=OFF -DHB_HAVE_FREETYPE=ON -DHB_HAVE_CORETEXT=OFF \
    -DHB_BUILD_SUBSET=OFF -DHB_BUILD_RASTER=OFF -DHB_BUILD_VECTOR=OFF -DHB_BUILD_GPU=OFF
cmake --build "$work/harfbuzz-build" --parallel "$jobs"
cmake --install "$work/harfbuzz-build"

cd "$work/ffmpeg-8.1.4"
./configure --pkg-config-flags=--static --extra-libs=-lc++ \
    --disable-autodetect --disable-gpl --disable-nonfree --disable-doc --disable-debug \
    --disable-ffplay --disable-ffprobe --disable-network --disable-x86asm \
    --disable-encoders --disable-muxers --disable-demuxers --disable-devices --disable-filters \
    --enable-libwebp --enable-libopus --enable-libfreetype --enable-libharfbuzz \
    --enable-demuxer=mov,ogg,gif,matroska,wav,mp3 \
    --enable-filter=aformat,format,aresample,anull,null,trim,atrim,fps,scale,setsar,pad,crop,lutyuv,drawtext,apad,testsrc2,sine,transpose,hflip,vflip,rotate,aevalsrc,adelay,amix,color \
    --enable-muxer=webp,ogg,wav,pcm_s16le,mp4,hash \
    --enable-encoder=libwebp_anim,libopus,pcm_s16le,mpeg4,aac \
    --enable-indev=lavfi --enable-protocol=file,pipe
make -j"$jobs" ffmpeg

mkdir -p "$output/notices"
cp ffmpeg "$output/ffmpeg"
cp COPYING.LGPLv2.1 "$output/ffmpeg.LICENSE"
cp README.md "$output/ffmpeg.README"
cp "$work/libwebp-1.6.0/COPYING" "$output/notices/libwebp-COPYING"
cp "$work/libwebp-1.6.0/PATENTS" "$output/notices/libwebp-PATENTS"
cp "$work/opus-1.6.1/COPYING" "$output/notices/opus-COPYING"
cp "$work/freetype-VER-2-14-3/docs/FTL.TXT" "$output/notices/FreeType-LICENSE"
cp "$work/harfbuzz-15.1.0/COPYING" "$output/notices/HarfBuzz-COPYING"
