'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const base = process.env.KGD_JS_DIR;
const root = process.env.KGD_ROOT;
const V = require(path.join(base, 'core/VideoCache.js'));
const types = require(path.join(base, 'model/Types.js'));

function read(relPath) {
  return fs.readFileSync(path.join(root, relPath), 'utf8');
}

test('2.1: video cache modes default to disk, with off and memory options', () => {
  assert.deepEqual(V.VIDEO_CACHE_MODE_IDS, ['off', 'memory', 'disk']);
  assert.equal(V.DEFAULT_VIDEO_CACHE_MODE, 'disk');
  assert.equal(V.DEFAULT_VIDEO_CACHE_LIMIT_MB, 1024);
  assert.equal(V.MIN_VIDEO_CACHE_LIMIT_MB, 512);
  assert.equal(V.MAX_VIDEO_CACHE_LIMIT_MB, 2048);
  assert.equal(V.VIDEO_CACHE_LIMIT_STEP_MB, 512);
  assert.equal(V.VIDEO_CACHE_MEMORY_MB, 64);

  assert.equal(V.normalizeVideoCacheMode(undefined), 'disk');
  assert.equal(V.normalizeVideoCacheMode('bogus'), 'disk');
  assert.equal(V.normalizeVideoCacheMode('memory'), 'memory');
  assert.equal(V.normalizeVideoCacheMode('disk'), 'disk');
  assert.equal(V.videoCacheModeLabel('off'), '关闭');
  assert.equal(V.videoCacheModeLabel('memory'), '内存');
  assert.equal(V.videoCacheModeLabel('disk'), '磁盘');
  assert.equal(V.nativeVideoCacheMode('off'), 0);
  assert.equal(V.nativeVideoCacheMode('memory'), 1);
  assert.equal(V.nativeVideoCacheMode('disk'), 2);
  assert.ok(V.videoCacheModeDetail('disk').includes('磁盘'));
  assert.ok(V.videoCacheModeDetail('memory').includes('内存'));
  assert.ok(V.videoCacheModeDetail('disk').includes('默认'));
  assert.ok(V.videoCacheModeDetail('off').includes('不做额外本地缓存'));
});

test('1.9: disk cache limit defaults to 1.0 GB and clamps to 512 MB – 2 GB', () => {
  assert.equal(V.normalizeVideoCacheLimitMB(undefined), 1024);
  assert.equal(V.normalizeVideoCacheLimitMB(0), 1024);
  assert.equal(V.normalizeVideoCacheLimitMB(NaN), 1024);
  assert.equal(V.normalizeVideoCacheLimitMB(100), 512);
  assert.equal(V.normalizeVideoCacheLimitMB(511), 512);
  assert.equal(V.normalizeVideoCacheLimitMB(1024), 1024);
  assert.equal(V.normalizeVideoCacheLimitMB(1536), 1536);
  assert.equal(V.normalizeVideoCacheLimitMB(9999), 2048);
  assert.equal(V.stepVideoCacheLimitMB(1024, -1), 512);
  assert.equal(V.stepVideoCacheLimitMB(1024, 1), 1536);
  assert.equal(V.stepVideoCacheLimitMB(512, -1), 512, 'cannot go below 512 MB');
  assert.equal(V.stepVideoCacheLimitMB(2048, 1), 2048, 'cannot exceed 2 GB');
  assert.equal(V.stepVideoCacheLimitMB(1536, 1), 2048);
  assert.equal(V.videoCacheLimitLabel(512), '512 MB');
  assert.equal(V.videoCacheLimitLabel(1024), '1.0 GB');
  assert.equal(V.videoCacheLimitLabel(1536), '1.5 GB');
  assert.equal(V.videoCacheLimitLabel(2048), '2.0 GB');
  assert.equal(V.videoCacheLimitLabel(9999), '2.0 GB');
});

test('1.9: cache plan only applies to progressive HTTP direct play', () => {
  const ok = V.planVideoCache('disk', 1536, 'http://192.168.1.10:8096/Videos/1605/stream', false, false);
  assert.equal(ok.enabled, true);
  assert.equal(ok.nativeMode, 2);
  assert.equal(ok.limitMB, 1536);
  assert.equal(ok.reason, '');

  const mem = V.planVideoCache('memory', 1024, 'http://nas.local/video.mp4', false, false);
  assert.equal(mem.enabled, true);
  assert.equal(mem.nativeMode, 1);

  const off = V.planVideoCache('off', 1024, 'http://nas.local/video.mp4', false, false);
  assert.equal(off.enabled, false);
  assert.equal(off.nativeMode, 0);
  assert.ok(off.reason.includes('关闭'));

  const local = V.planVideoCache('disk', 1024, 'http://nas.local/video.mp4', false, true);
  assert.equal(local.enabled, false);
  assert.ok(local.reason.includes('本地'));

  const hls = V.planVideoCache('disk', 1024, 'http://nas.local/videos/1765/master.m3u8', true, false);
  assert.equal(hls.enabled, false);
  assert.ok(hls.reason.includes('HLS'));
  const hlsByUrl = V.planVideoCache('disk', 1024, 'HTTP://NAS.LOCAL/x/index.M3U8', false, false);
  assert.equal(hlsByUrl.enabled, false, 'm3u8 URLs are rejected case-insensitively');

  const https = V.planVideoCache('disk', 1024, 'https://nas.local/video.mp4', false, false);
  assert.equal(https.enabled, false);
  assert.ok(https.reason.includes('HTTP 直连'));

  const clamped = V.planVideoCache('disk', 99999, 'http://nas.local/video.mp4', false, false);
  assert.equal(clamped.limitMB, 2048);
});

test('2.1: settings model carries video cache mode (default disk) and limit', () => {
  const def = types.createDefaultSettings();
  assert.equal(def.videoCacheMode, 'disk');
  assert.equal(def.videoCacheDefaultDisk, true);
  assert.equal(def.videoCacheLimitMB, 1024);
  assert.equal(types.normalizeSettings({}).videoCacheMode, 'disk');
  assert.equal(types.normalizeSettings({}).videoCacheLimitMB, 1024);
  // Older persisted settings (no videoCacheDefaultDisk flag) migrate to disk once.
  assert.equal(types.normalizeSettings({ videoCacheMode: 'off' }).videoCacheMode, 'disk');
  const keptOff = types.normalizeSettings({ videoCacheMode: 'off', videoCacheDefaultDisk: true });
  assert.equal(keptOff.videoCacheMode, 'off');
  assert.equal(types.normalizeSettings({ videoCacheMode: 'disk', videoCacheLimitMB: 9999 }).videoCacheLimitMB, 2048);
  assert.equal(types.normalizeSettings({ videoCacheMode: 'memory', videoCacheLimitMB: 100 }).videoCacheLimitMB, 512);
  assert.equal(types.normalizeSettings({ videoCacheMode: 'nope' }).videoCacheMode, 'disk');
  assert.equal(types.normalizeSettings({ videoCacheMode: 'disk', videoCacheLimitMB: 1536 }).videoCacheMode, 'disk');
});

test('1.9: native stream cache, real hardware-only AVCodec probing and first-frame anchoring', () => {
  const cpp = read('entry/src/main/cpp/kgd_player_native.cpp');
  for (const sym of ['class StreamCache', 'doRead', 'doSeek', 'prefetchLoop', 'kgd_vcache_', '::unlink',
    'pwrite', 'pread', 'AVSEEK_SIZE', 'stream cache active', 'stream cache disabled',
    'cacheMode', 'openUrl start=', 'hwActive=', 'hwFed=', 'hwOut=', 'hwRendered=', 'cache=',
    'hwCodecKnownFailed', 'hwCodecMarkFailed', 'AV_ERR_UNKNOWN', 'startupFrame', 'firstFeed',
    'kgd-napi-ffmpeg/2.4.0', 'drainLogs']) {
    assert.ok(cpp.includes(sym), 'native module has ' + sym);
  }
  // The generic software OH.Media.Codec.Decoder.* must no longer be treated as hardware.
  assert.ok(!cpp.includes('OH_AVCodec_GetCapabilityByCategory(entry->mime, false, SOFTWARE)'),
    'software AVCodec capability must not be probed as a hardware decoder');
  assert.ok(cpp.includes('OH_AVCapability_IsHardware('), 'hardware candidates are validated with IsHardware');
  assert.ok(cpp.includes('OH_AVCodec_GetCapabilityByCategory(entry->mime, false, HARDWARE)'));
  // Disk cache temp files are unlinked immediately after creation, so they never linger.
  assert.ok(cpp.includes('O_RDWR | O_CREAT | O_TRUNC') || cpp.includes('O_CREAT'));
  assert.ok(cpp.indexOf('::unlink(') > 0);
  // First frame anchors the PTS clock when the stream starts at a non-zero PTS (HLS / MPEG-TS).
  assert.ok(cpp.includes('wallBaseMs_') && cpp.includes('pausedPosMs_'));

  const nativeJs = read('entry/src/main/ets/playback/NativePlayer.ets');
  for (const sym of ['cacheMode?: number', 'cacheDir?: string', 'cacheLimitMB?: number', 'a.openUrl(']) {
    assert.ok(nativeJs.includes(sym), 'NativePlayer has ' + sym);
  }
  assert.ok(nativeJs.includes("'，缓存='"));

  const engine = read('entry/src/main/ets/playback/PlayerEngine.ets');
  assert.ok(engine.includes('configureCache(mode: string, limitMB: number, cacheDir: string): void'));
  assert.ok(engine.includes('planVideoCache(this.cacheMode, this.cacheLimitMB, req.url, req.isHls,'));
  assert.ok(engine.includes('Date.now() - waitStart >= 16000'), 'first-frame watchdog is 16 s for software decoding');
  assert.ok(!engine.includes('}, 3000);'), '3 s watchdog must be gone');
  assert.ok(engine.includes('let nativeMode: number = cachePlan.enabled ? cachePlan.nativeMode : 0'));
  assert.ok(engine.includes('cacheMode: nativeMode'));
  assert.ok(engine.includes('cacheDir: this.cacheDir'));
  assert.ok(engine.includes('cacheLimitMB: req.isAudio ?'));
  assert.ok(engine.includes('16 秒内未渲染视频画面'));
});

test('1.9: settings UI exposes cache modes and disk limit stepper', () => {
  const p7 = read('tools/ui_parts/p7.txt');
  for (const sym of ['缓冲/预加载', '磁盘缓存限制', 'VIDEO_CACHE_MODE_IDS', 'stepVideoCacheLimit',
    'videoCacheLimitLabel', 'videoCacheModeDetail', 'VideoCacheModes',
    'setCacheMode', 'setCacheLimit', '512 MB – 2 GB', '1.0 GB']) {
    assert.ok(p7.includes(sym), 'p7 has ' + sym);
  }
  assert.ok(p7.indexOf('缓冲/预加载') > 0);
  const p1 = read('tools/ui_parts/p1.txt');
  for (const sym of ['setCacheMode', 'setCacheLimit', 'cacheDir', 'configureCache(', 'VideoCacheModes',
    'DEFAULT_VIDEO_CACHE_MODE', 'DEFAULT_VIDEO_CACHE_LIMIT_MB']) {
    assert.ok(p1.includes(sym), 'p1 has ' + sym);
  }
  const p7Cap = p7.substring(p7.indexOf("Text('• 解码："));
  assert.ok(p7Cap.includes('• 本地缓存：'));
  assert.ok(p7Cap.includes('OH_AVCapability_IsHardware') || p7Cap.includes('真正硬件解码器'));

  const index = read('entry/src/main/ets/pages/Index.ets');
  for (const sym of ['缓冲/预加载', '磁盘缓存限制', 'configureCache(', 'stepVideoCacheLimitMB(']) {
    assert.ok(index.includes(sym), 'Index includes ' + sym);
  }
  const typesSrc = read('entry/src/main/ets/model/Types.ets');
  assert.ok(typesSrc.includes('videoCacheMode: string;'));
  assert.ok(typesSrc.includes('videoCacheLimitMB: number;'));
  assert.ok(fs.existsSync(path.join(root, 'entry/src/main/ets/core/VideoCache.ets')));
});
