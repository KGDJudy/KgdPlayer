'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const base = process.env.KGD_JS_DIR;
const root = process.env.KGD_ROOT;
const P = require(path.join(base, 'core/PlayInfo.js'));
const api = require(path.join(base, 'core/ApiParsing.js'));
const Q = require(path.join(base, 'core/PlaybackQuality.js'));
const V = require(path.join(base, 'core/VideoCache.js'));
const types = require(path.join(base, 'model/Types.js'));

function read(relPath) {
  return fs.readFileSync(path.join(root, relPath), 'utf8');
}

test('2.1: decode info panel shows only engine, bitrate and playback mode', () => {
  assert.deepEqual(P.buildPlayInfoLines({ transcoded: false, bitrateBps: 5200000 }),
    ['解码引擎：本地解码引擎', '码率：5.2 Mbps', '播放方式：本地直连']);
  assert.deepEqual(P.buildPlayInfoLines({ transcoded: true, bitrateBps: 12000000 }),
    ['解码引擎：服务端解码', '码率：12 Mbps', '播放方式：服务端']);
  assert.equal(P.playInfoBitrateLabel(0), '—');
  assert.equal(P.playInfoBitrateLabel(undefined), '—');
  assert.equal(P.playInfoBitrateLabel(768000), '768 Kbps');
  assert.equal(P.playInfoBitrateLabel(12345678), '12.3 Mbps');
  assert.deepEqual(P.buildPlayInfoLines({ transcoded: false, bitrateBps: 0, available: false }),
    ['解码引擎：—', '码率：—', '播放方式：—']);

  const p8 = read('tools/ui_parts/p8.txt');
  assert.ok(p8.includes('buildPlayInfoLines({'), 'debug panel delegates to the compact summary');
  for (const gone of ['解码尝试：', '视频画面：', '最近错误：', '本机软解：', '应用内软解模块：', '系统硬解能力：',
    '敏感参数与认证信息已隐藏']) {
    assert.ok(!p8.includes(gone), 'decode info panel removed ' + gone);
  }
});

test('2.1: bitrate is provided by Emby / Plex / fnOS descriptors', () => {
  const item = api.parseEmbyItem({
    Id: '1', Type: 'Movie', Name: 'Demo', MediaSources: [{ Id: 'ms1', Bitrate: 8000000 }]
  }, 'src', 'http://emby.local:8096', 'tok');
  assert.equal(item.extra, 'ms1');
  assert.equal(item.bitrate, 8000000);
  const noBitrate = api.parseEmbyItem({ Id: '2', Type: 'Movie', Name: 'NoBitrate' }, 'src', 'http://emby.local:8096', 'tok');
  assert.equal(noBitrate.bitrate, 0);

  const emby = read('entry/src/main/ets/core/EmbyClient.ets');
  assert.ok(emby.includes('item.bitrate'));
  assert.ok(emby.includes('bitrate: item.bitrate === undefined ? 0 : item.bitrate'));
  const plex = read('entry/src/main/ets/core/PlexClient.ets');
  assert.ok(plex.includes('baseDesc.bitrate = target.bitrate > 0'));
  assert.ok(plex.includes('target.bitrate * 1000'), 'Plex kbps is normalised to bit/s');
  const fnos = read('entry/src/main/ets/core/FnosClient.ets');
  assert.ok(fnos.includes('bitrate: bitrate'));
  assert.ok(fnos.includes('bitrate = target.bitrate'));
});

test('2.1: fnOS stream qualities and quality-preset selection', () => {
  const detail = api.parseFnosStreamDetail({
    video_stream: { guid: 'vg', codec_name: 'hevc', width: 1920, height: 1080, bps: 8000000 },
    audio_streams: [{ guid: 'ag', codec_name: 'eac3', channels: 6 }],
    qualities: [
      { resolution: '1080', bitrate: 5000000 }, { resolution: '720', bitrate: 3000000 },
      { resolution: '720', bitrate: 2000000 }, { resolution: '480', bitrate: 1000000 },
      { resolution: 'bogus', bitrate: 0 }
    ]
  });
  assert.equal(detail.qualities.length, 4);
  assert.deepEqual(detail.qualities[0], { resolution: '1080', bitrate: 5000000 });
  assert.equal(api.parseFnosStreamDetail(null).qualities.length, 0);

  assert.deepEqual(api.selectFnosQuality(detail.qualities, 'auto'), { resolution: '1080', bitrate: 5000000 });
  assert.deepEqual(api.selectFnosQuality(detail.qualities, '1080p'), { resolution: '1080', bitrate: 5000000 });
  assert.deepEqual(api.selectFnosQuality(detail.qualities, '720p'), { resolution: '720', bitrate: 3000000 });
  assert.deepEqual(api.selectFnosQuality(detail.qualities, '480p'), { resolution: '480', bitrate: 1000000 });
  // 360P has no exact target: falls back to the smallest available quality.
  assert.deepEqual(api.selectFnosQuality(detail.qualities, '360p'), { resolution: '480', bitrate: 1000000 });
  // Bitrate cap is relaxed when the only matching resolution is above it.
  assert.deepEqual(api.selectFnosQuality([{ resolution: '1080', bitrate: 20000000 }], '1080p'),
    { resolution: '1080', bitrate: 20000000 });
  assert.equal(api.selectFnosQuality([], 'auto'), null);
  assert.equal(api.fnosResolutionHeight('4K'), 2160);
  assert.equal(api.fnosResolutionHeight('1080p'), 1080);
});

test('2.1: fnOS client requests server-side H.264 / AAC HLS transcode and quits it on stop', () => {
  const fnos = read('entry/src/main/ets/core/FnosClient.ets');
  for (const sym of ['/v/api/v1/stream', 'detail.qualities', 'selectFnosQuality(', 'activeVideoQuality()',
    "'/v/api/v1/play/play'", "'video_encoder': 'h264'", "'audio_encoder': 'aac'", "'subtitle_guid': '_no_display_'",
    "'resolution': target.resolution", "'bitrate': target.bitrate", 'play_link', 'non_fatal_errno',
    'transcoded: transcoded', 'canTranscode: canTranscode', '/v/api/v1/media/p', "'req': 'media.quit'",
    "'playLink': link", '!isCloud', 'detail.qualities.length > 0']) {
    assert.ok(fnos.includes(sym), 'FnosClient has ' + sym);
  }
  // Server transcode must only apply to local media, not cloud CDN direct links.
  const transIdx = fnos.indexOf('if (transcode && canTranscode && detail !== null)');
  const cloudIdx = fnos.indexOf('if (!transcoded && isCloud && detail !== null)');
  assert.ok(transIdx > 0 && cloudIdx > transIdx, 'local transcode precedes the cloud CDN link path');
  assert.ok(fnos.includes("badge = '飞牛影视服务端转码 · H.264 / AAC · ' + videoQualityLabel(preset)"));
});

test('2.1: cache defaults to disk 1.0 GB and online quality defaults to auto, with one-time migration', () => {
  assert.equal(V.DEFAULT_VIDEO_CACHE_MODE, 'disk');
  assert.equal(V.DEFAULT_VIDEO_CACHE_LIMIT_MB, 1024);
  assert.equal(Q.DEFAULT_VIDEO_QUALITY, 'auto');

  const def = types.createDefaultSettings();
  assert.equal(def.videoCacheMode, 'disk');
  assert.equal(def.videoCacheLimitMB, 1024);
  assert.equal(def.videoCacheDefaultDisk, true);
  assert.equal(def.videoQuality, 'auto');
  // v2.8: the settings quality block was removed; legacy presets are reset to auto once.
  assert.equal(def.qualityAutoResetV28, true);

  const migrated = types.normalizeSettings({ videoCacheMode: 'off', videoQuality: '1080p' });
  assert.equal(migrated.videoCacheMode, 'disk');
  assert.equal(migrated.videoCacheLimitMB, 1024);
  assert.equal(migrated.videoQuality, 'auto');
  assert.equal(migrated.qualityAutoResetV28, true);
  const explicit = types.normalizeSettings({
    videoCacheMode: 'memory', videoCacheLimitMB: 1536, videoCacheDefaultDisk: true,
    videoQuality: '720p', qualityAutoResetV28: true
  });
  assert.equal(explicit.videoCacheMode, 'memory');
  assert.equal(explicit.videoCacheLimitMB, 1536);
  assert.equal(explicit.videoQuality, '720p');

  const p7 = read('tools/ui_parts/p7.txt');
  for (const sym of ['videoCacheDefaultDisk: true', 'qualityAutoResetV28: true', '默认磁盘', '磁盘缓存限制']) {
    assert.ok(p7.includes(sym), 'settings UI has ' + sym);
  }
  assert.ok(!p7.includes('在线视频画质'), 'v2.8: the settings quality block is removed');
  const typesSrc = read('entry/src/main/ets/model/Types.ets');
  for (const sym of ['qualityAutoResetV28: boolean;', 'videoCacheDefaultDisk: boolean;', 'videoQuality: DEFAULT_VIDEO_QUALITY',
    'videoCacheMode: DEFAULT_VIDEO_CACHE_MODE', 'qualityReset', 'cacheMigrated']) {
    assert.ok(typesSrc.includes(sym), 'AppSettings has ' + sym);
  }
});
