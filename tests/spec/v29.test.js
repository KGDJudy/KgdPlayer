'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = process.env.KGD_ROOT;

function read(relPath) {
  return fs.readFileSync(path.join(root, relPath), 'utf8');
}

test('2.9: software decode and swscale run in a two-stage pipeline (render thread)', () => {
  const cpp = read('entry/src/main/cpp/kgd_player_native.cpp');
  for (const sym of ['struct RenderJob', 'renderThread_', 'rqMu_', 'rqCv_', 'rqSpaceCv_', 'rq_',
    'renderStop_', 'renderGen_', 'firstFrameSubmitted_', 'kRenderQueueMax', 'startRenderThread(',
    'stopRenderThread(', 'renderLoop()', 'enqueueRenderFrame(', 'renderFrame(job.frame)']) {
    assert.ok(cpp.includes(sym), 'native has ' + sym);
  }
  // Worker starts the render thread and cleanup always joins it before freeing the window / sws.
  assert.equal((cpp.match(/startRenderThread\(\);\n\s+worker_ = std::thread\(&Player::workerMain, this\);/g) || []).length, 2,
    'render thread starts with the worker in openFd and openUrl');
  assert.ok(cpp.includes('void cleanup() {\n    stopRenderThread();\n    destroyHwDecoder();'));
  // The worker no longer scales/flushes frames inline: due frames are handed to the render thread.
  assert.ok(cpp.includes('if (enqueueRenderFrame(item.frame)) {'));
  assert.ok(cpp.includes('item.frame = nullptr; // ownership moved to the render thread'));
  assert.ok(!cpp.includes('        renderFrame(item.frame);\n'), 'inline software render on the worker thread removed');
  // First-frame anchoring uses the submission flag (render completion is asynchronous now).
  assert.ok(cpp.includes('if (!firstFrameSubmitted_) {'));
  // Stale queued frames are dropped after seek / teardown by generation and stop flags.
  assert.ok(cpp.includes('renderGen_++;'));
  assert.ok(cpp.includes('live = (job.gen == renderGen_);'));
  assert.ok(cpp.includes('if (renderStop_) { break; }'));
});

test('2.9: adaptive fast scaling under sustained frame drops + playback telemetry', () => {
  const cpp = read('entry/src/main/cpp/kgd_player_native.cpp');
  for (const sym of ['fastScale_', 'decodeAvgUs_', 'swsFastMode_', 'switchFastScale(',
    'SWS_SCALE_POINT', 'SWS_SCALE_BILINEAR', '性能自适应：', '播放统计：', 'videoFramesDropped_.load()',
    'long long fetchedBlocks() const']) {
    assert.ok(cpp.includes(sym), 'native has ' + sym);
  }
  // The fast scaler is only chosen after real drops on high-resolution sources and can switch
  // the already-created swscale context (rebuilt on the render thread).
  assert.ok(cpp.includes('dd >= 4 && dd * 12 > (dr + dd)'));
  assert.ok(cpp.includes('(long long)videoW_ * (long long)videoH_ >= 1920LL * 1080LL * 2'));
  assert.ok(cpp.includes('const bool wantFast = fastScale_.load();'));
  assert.ok(cpp.includes('if (swsf_ != nullptr && swsFastMode_ != wantFast) {'));
  assert.ok(cpp.includes('sws_free_context(&swsf_);'));
  assert.ok(cpp.includes('wantFast ? "point" : "bilinear"'));
  // Per-frame audio conversion buffer is reused instead of allocating a vector per frame.
  assert.ok(cpp.includes('std::vector<int16_t> audioTmp_;'));
  assert.ok(cpp.includes('pushSamples(audioTmp_.data(), (size_t)got * OUT_CH);'));
  assert.ok(!cpp.includes('std::vector<int16_t> tmp((size_t)maxOut * OUT_CH);'));
  // The packaged native library was rebuilt with these changes (same FFmpeg 9.0.3 + dav1d base).
  const so = path.join(root, 'entry/libs/x86_64/libkgdplayer_native.so');
  assert.ok(fs.existsSync(so));
  assert.ok(fs.statSync(so).size > 13030000, 'native library is the rebuilt v2.9 build');
});
