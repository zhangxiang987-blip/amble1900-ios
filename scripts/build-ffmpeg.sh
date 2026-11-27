#!/bin/bash
# 在云端 macOS 上为 iPhone（arm64）编一个精简版 FFmpeg 静态库，只开系统解不了的几种音频格式的解码器。
# 输出到 ffmpeg/include 和 ffmpeg/lib（工程设置里引用这两个目录）。改这个文件会让云端缓存失效、重新编。
# FFmpeg 按 LGPL 编译（没开 --enable-gpl）。
set -euo pipefail

VER=7.1.1
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/ffmpeg"
WORK="$ROOT/build/ffmpeg-src"

mkdir -p "$WORK"
cd "$WORK"
if [ ! -d "ffmpeg-$VER" ]; then
  curl -fsSL "https://ffmpeg.org/releases/ffmpeg-$VER.tar.xz" -o ffmpeg.tar.xz
  tar xf ffmpeg.tar.xz
fi
cd "ffmpeg-$VER"

SDK="$(xcrun -sdk iphoneos --show-sdk-path)"
CC="$(xcrun -sdk iphoneos -f clang)"
FLAGS="-arch arm64 -miphoneos-version-min=17.0"

./configure \
  --prefix="$OUT" \
  --enable-cross-compile --target-os=darwin --arch=aarch64 \
  --cc="$CC" --sysroot="$SDK" \
  --extra-cflags="$FLAGS" --extra-ldflags="$FLAGS" \
  --enable-static --disable-shared --enable-pic \
  --disable-everything --disable-autodetect --disable-programs --disable-doc --disable-debug \
  --disable-avdevice --disable-avfilter --disable-swscale --disable-network \
  --enable-avformat --enable-avcodec --enable-swresample \
  --enable-protocol=file \
  --enable-demuxer=ape,asf,wv,tta,ogg,mpc,mpc8 \
  --enable-decoder=ape,wmav1,wmav2,wmapro,wmalossless,wavpack,tta,vorbis,opus,mpc7,mpc8 \
  --enable-parser=vorbis,opus

make -j"$(sysctl -n hw.ncpu)"
make install
ls -l "$OUT/lib"
