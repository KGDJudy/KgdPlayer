#!/bin/bash
# Compile the platform-independent ArkTS modules with the SDK TypeScript compiler
# and run the Node test suite against them.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/entry/src/main/ets"
BUILD="$ROOT/tests/.build"
TSC="${TSC:-/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript/bin/tsc}"
NODE="${NODE:-node}"

rm -rf "$BUILD"
mkdir -p "$BUILD/src/model" "$BUILD/src/core" "$BUILD/src/floating" "$BUILD/src/playback" "$BUILD/js"

cp "$SRC/model/Types.ets" "$BUILD/src/model/Types.ts"
cp "$SRC/model/ReleaseNotes.ets" "$BUILD/src/model/ReleaseNotes.ts"
cp "$SRC/core/TextCodec.ets" "$BUILD/src/core/TextCodec.ts"
cp "$SRC/core/Lrc.ets" "$BUILD/src/core/Lrc.ts"
cp "$SRC/core/ApiParsing.ets" "$BUILD/src/core/ApiParsing.ts"
cp "$SRC/core/Log.ets" "$BUILD/src/core/Log.ts"
cp "$SRC/core/PlaybackQuality.ets" "$BUILD/src/core/PlaybackQuality.ts"
cp "$SRC/core/VideoAspect.ets" "$BUILD/src/core/VideoAspect.ts"
cp "$SRC/core/DecodeMode.ets" "$BUILD/src/core/DecodeMode.ts"
cp "$SRC/core/VideoCache.ets" "$BUILD/src/core/VideoCache.ts"
cp "$SRC/core/PlayInfo.ets" "$BUILD/src/core/PlayInfo.ts"
cp "$SRC/core/AudioEq.ets" "$BUILD/src/core/AudioEq.ts"
cp "$SRC/core/HomeModel.ets" "$BUILD/src/core/HomeModel.ts"
cp "$SRC/core/MusicCache.ets" "$BUILD/src/core/MusicCache.ts"
cp "$SRC/core/LanCast.ets" "$BUILD/src/core/LanCast.ts"
cp "$SRC/floating/FloatingProtocol.ets" "$BUILD/src/floating/FloatingProtocol.ts"
cp "$SRC/playback/FallbackPolicy.ets" "$BUILD/src/playback/FallbackPolicy.ts"
cp "$SRC/playback/LocalSoftDecoder.ets" "$BUILD/src/playback/LocalSoftDecoder.ts"
cp "$SRC/playback/PlaybackAttempts.ets" "$BUILD/src/playback/PlaybackAttempts.ts"
cp "$SRC/playback/HlsPlaylist.ets" "$BUILD/src/playback/HlsPlaylist.ts"

"$NODE" "$TSC" \
  --target ES2020 --module commonjs --moduleResolution node \
  --strict false --skipLibCheck --noEmitOnError false \
  --outDir "$BUILD/js" \
  "$BUILD/src/model/Types.ts" \
  "$BUILD/src/model/ReleaseNotes.ts" \
  "$BUILD/src/core/TextCodec.ts" \
  "$BUILD/src/core/Lrc.ts" \
  "$BUILD/src/core/ApiParsing.ts" \
  "$BUILD/src/core/Log.ts" \
  "$BUILD/src/core/PlaybackQuality.ts" \
  "$BUILD/src/core/VideoAspect.ts" \
  "$BUILD/src/core/DecodeMode.ts" \
  "$BUILD/src/core/VideoCache.ts" \
  "$BUILD/src/core/PlayInfo.ts" \
  "$BUILD/src/core/AudioEq.ts" \
  "$BUILD/src/core/HomeModel.ts" \
  "$BUILD/src/core/MusicCache.ts" \
  "$BUILD/src/core/LanCast.ts" \
  "$BUILD/src/floating/FloatingProtocol.ts" \
  "$BUILD/src/playback/FallbackPolicy.ts" \
  "$BUILD/src/playback/LocalSoftDecoder.ts" \
  "$BUILD/src/playback/PlaybackAttempts.ts" \
  "$BUILD/src/playback/HlsPlaylist.ts"

# tsc emits nested src/ structure when rootDir is inferred from multiple inputs.
JS_DIR="$BUILD/js"
if [ -d "$JS_DIR/src/core" ]; then JS_DIR="$BUILD/js/src"; fi

KGD_JS_DIR="$JS_DIR" KGD_ROOT="$ROOT" "$NODE" --test "$ROOT/tests/spec/"*.test.js
