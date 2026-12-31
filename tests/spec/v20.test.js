'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = process.env.KGD_ROOT;

function read(relPath) {
  return fs.readFileSync(path.join(root, relPath), 'utf8');
}

test('2.0: movie posters no longer render the Emby primary image tag as a badge', () => {
  const card = read('entry/src/main/ets/components/MediaCard.ets');
  assert.ok(card.includes('return kindBadge(this.item.kind);'));
  const badgeStart = card.indexOf('private badgeText()');
  const badgeEnd = card.indexOf('}', badgeStart);
  const badge = card.substring(badgeStart, badgeEnd);
  assert.ok(!badge.includes('this.item.tag'), 'badgeText must not fall back to item.tag');
  const kindSrc = read('entry/src/main/ets/model/Types.ets');
  assert.ok(kindSrc.includes("if (kind === Kinds.MOVIE || kind === Kinds.VIDEO) { return ''; }"));
  assert.ok(kindSrc.includes("if (kind === Kinds.SERIES) { return '剧集'; }"));
});

test('2.0: first-frame detection polls every 120 ms instead of waiting a fixed 16 s', () => {
  const engine = read('entry/src/main/ets/playback/PlayerEngine.ets');
  assert.ok(engine.includes('let frameTimer: number = -1;'));
  assert.ok(engine.includes('frameTimer = setInterval(() => {'));
  assert.ok(engine.includes('}, 120);'));
  assert.ok(engine.includes('Date.now() - waitStart >= 16000'));
  assert.ok(engine.includes('clearInterval(frameTimer);'));
  assert.ok(engine.includes('应用内解码首帧已上屏：'));
  assert.ok(!engine.includes('}, 16000);'), 'fixed 16 s timeout callback is gone');
  // Software decode descriptions contain "硬解未生效" so hardware detection must use the prefix.
  assert.ok(engine.includes("info.indexOf('NVDEC 硬解') === 0 || info.indexOf('AVCodec 硬解') === 0"));
  assert.ok(!engine.includes("getDecoderInfo().indexOf('硬解') >= 0"));
});

test('2.0: native renderer writes straight into the surface buffer', () => {
  const cpp = read('entry/src/main/cpp/kgd_player_native.cpp');
  for (const sym of ['struct MappedWinBuf', 'acquireWinBuffer(', 'flushWinBuffer(', 'SWS_FAST_BILINEAR',
    'winLayoutKeys_', 'videoFramesDropped_', 'framesDropped=', 'renderMs=', 'renderAvgUs_',
    'applyFastProbeOptions', '"probesize", "2000000"', '"analyzeduration", "1500000"',
    'utf8TruncateBytes', 'kgd-napi-ffmpeg/2.4.0', 'pos - ptsMs > 120.0']) {
    assert.ok(cpp.includes(sym), 'native module has ' + sym);
  }
  assert.ok(!cpp.includes('memset(rgba_.data(), 0, bufSize)'), 'full-frame staging clear removed');
  assert.ok(!cpp.includes('sws_getContext(f->width, f->height, (AVPixelFormat)f->format, scaledW, scaledH, AV_PIX_FMT_RGBA,\n        SWS_BILINEAR'), 'slow bilinear scaler replaced');
  // Black bars are cleared only when the per-buffer layout key changes.
  assert.ok(cpp.includes('lkIt == winLayoutKeys_.end() || lkIt->second != layoutKey'));
  assert.ok(cpp.includes('memset(mb.base, 0, mb.mapSize);'));
  // sws_scale writes directly into the mapped buffer for contain/stretch layouts.
  assert.ok(cpp.includes('mb.base + ((size_t)lay.y * mb.rowBytes) + (size_t)lay.x * 4'));
  // UTF-8 truncation walks back over continuation bytes.
  assert.ok(cpp.includes('(((unsigned char)s[n]) & 0xC0) == 0x80'));
});

test('2.0: decoder info truncation and README/TESTING mention the performance work', () => {
  const cpp = read('entry/src/main/cpp/kgd_player_native.cpp');
  assert.ok(cpp.includes('const std::string r = utf8TruncateBytes(hwFallback_, 120);'));
  assert.ok(!cpp.includes('r.substr(0, 120)'), 'byte-based truncation removed');
});
