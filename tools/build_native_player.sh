#!/bin/bash
# Builds the KgdPlayer in-app FFmpeg software player native module for KaihongOS x86_64.
# Output: entry/libs/x86_64/libkgdplayer_native.so (packaged into the HAP as libs/x86_64/...).
# Requirements: OpenHarmony / KaihongOS Native SDK (clang + sysroot), the FFmpeg 9.0.3 static
# libraries in entry/src/main/cpp/third_party/ffmpeg/lib and the dav1d 1.6.0 static library in
# entry/src/main/cpp/third_party/dav1d/lib (see README "应用内软解").
set -e
N="${OHOS_NATIVE_SDK:-$HOME/Library/OpenHarmony/Sdk/26.0.0/native}"
SRC="$(cd "$(dirname "$0")/.." && pwd)"
CPP="$SRC/entry/src/main/cpp"
OUT="$SRC/entry/libs/x86_64"
WORK="$SRC/tools/.native_build"
mkdir -p "$OUT" "$WORK"

CXX="$N/llvm/bin/clang++"
STRIP="$N/llvm/bin/llvm-strip"
TARGET="--target=x86_64-linux-ohos"
SYSROOT="--sysroot=$N/sysroot"
FF="$CPP/third_party/ffmpeg"
DAV="$CPP/third_party/dav1d"

"$CXX" $TARGET $SYSROOT -std=c++17 -O2 -fPIC \
  -I"$FF/include" -I"$DAV/include" -I"$CPP" \
  -c "$CPP/kgd_player_native.cpp" -o "$WORK/kgd_player_native.o"

"$CXX" $TARGET $SYSROOT -shared -o "$OUT/libkgdplayer_native.so" "$WORK/kgd_player_native.o" \
  -L"$FF/lib" -L"$DAV/lib" -Wl,--start-group \
  -lavformat -lavcodec -lswresample -lswscale -lavutil -ldav1d \
  -Wl,--end-group \
  -lace_napi.z -lhilog_ndk.z -lnative_window -lohaudio \
  -lnative_media_vdec -lnative_media_codecbase -lnative_media_core \
  -static-libstdc++

"$STRIP" --strip-unneeded "$OUT/libkgdplayer_native.so"
ls -la "$OUT/libkgdplayer_native.so"
