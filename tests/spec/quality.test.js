'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const base = process.env.KGD_JS_DIR;
const Q = require(path.join(base, 'core/PlaybackQuality.js'));
const types = require(path.join(base, 'model/Types.js'));

test('video quality presets cover auto and 2160P..360P with descending limits', () => {
  // v2.7: the original coarse presets come first, followed by the Emby Web bitrate ladder.
  assert.deepEqual(Q.VIDEO_QUALITY_IDS.slice(0, 6), ['auto', '2160p', '1080p', '720p', '480p', '360p']);
  assert.equal(Q.VIDEO_QUALITY_IDS.length, 6 + 8 + 12);
  assert.equal(Q.DEFAULT_VIDEO_QUALITY, 'auto');
  const labels = Q.VIDEO_QUALITY_IDS.slice(0, 6).map((id) => Q.videoQualityLabel(id));
  assert.deepEqual(labels, ['自动', '2160P', '1080P', '720P', '480P', '360P']);

  let prev = null;
  for (const id of ['2160p', '1080p', '720p', '480p', '360p']) {
    const q = Q.videoQualityInfo(id);
    assert.equal(q.id, id);
    assert.ok(q.maxWidth > 0 && q.maxHeight > 0, id + ' caps resolution');
    assert.ok(q.videoBitrate > 0 && q.maxStreamingBitrate >= q.videoBitrate, id + ' bitrate caps');
    if (prev !== null) {
      assert.ok(q.maxWidth < prev.maxWidth, id + ' width decreases');
      assert.ok(q.videoBitrate < prev.videoBitrate, id + ' bitrate decreases');
    }
    prev = q;
  }
  const auto = Q.videoQualityInfo('auto');
  assert.equal(auto.maxWidth, 0);
  assert.equal(auto.maxHeight, 0);
  assert.ok(auto.maxStreamingBitrate > 0);
});

test('normalizeVideoQuality falls back to auto for unknown / missing values', () => {
  assert.equal(Q.normalizeVideoQuality(undefined), 'auto');
  assert.equal(Q.normalizeVideoQuality(''), 'auto');
  assert.equal(Q.normalizeVideoQuality('8k'), 'auto');
  for (const id of Q.VIDEO_QUALITY_IDS) {
    assert.equal(Q.normalizeVideoQuality(id), id);
  }
  assert.equal(Q.nextVideoQuality('auto'), '2160p');
  assert.equal(Q.nextVideoQuality('360p'), '2160p-200');
  assert.equal(Q.nextVideoQuality('bogus'), '2160p');
});

test('Emby quality params cap resolution and bitrate, auto only bounds streaming bitrate', () => {
  const auto = Q.embyQualityParams('auto');
  assert.deepEqual(Object.keys(auto), ['MaxStreamingBitrate']);
  assert.equal(auto.MaxStreamingBitrate, '16000000');

  const p1080 = Q.embyQualityParams('1080p');
  assert.equal(p1080.MaxWidth, '1920');
  assert.equal(p1080.MaxHeight, '1080');
  assert.equal(p1080.VideoBitRate, '12000000');
  assert.equal(p1080.MaxStreamingBitrate, '16000000');

  const p360 = Q.embyQualityParams('360p');
  assert.equal(p360.MaxWidth, '640');
  assert.equal(p360.MaxHeight, '360');
  assert.equal(p360.VideoBitRate, '1200000');
  assert.equal(p360.MaxStreamingBitrate, '2000000');

  // Unknown preset resolves to the auto default instead of throwing.
  assert.deepEqual(Q.embyQualityParams('nope'), auto);
});

test('Plex quality params use kbps bitrate caps and WIDTHxHEIGHT resolution', () => {
  const p720 = Q.plexQualityParams('720p');
  assert.equal(p720.maxVideoBitrate, '8000');
  assert.equal(p720.videoResolution, '1280x720');

  const p2160 = Q.plexQualityParams('2160p');
  assert.equal(p2160.maxVideoBitrate, '25000');
  assert.equal(p2160.videoResolution, '3840x2160');

  const auto = Q.plexQualityParams('auto');
  assert.equal(auto.maxVideoBitrate, '16000');
  assert.equal(auto.videoResolution, undefined);

  const p480 = Q.plexQualityParams('480p');
  assert.equal(p480.maxVideoBitrate, '4000');
  assert.equal(p480.videoResolution, '854x480');
});

test('active video quality setter normalizes input', () => {
  Q.setActiveVideoQuality('720p');
  assert.equal(Q.activeVideoQuality(), '720p');
  Q.setActiveVideoQuality('bogus');
  assert.equal(Q.activeVideoQuality(), 'auto');
  Q.setActiveVideoQuality('auto');
  assert.equal(Q.activeVideoQuality(), 'auto');
  Q.setActiveVideoQuality(Q.DEFAULT_VIDEO_QUALITY);
});

test('videoQuality setting defaults to auto and normalizes legacy / invalid values', () => {
  const def = types.createDefaultSettings();
  assert.equal(def.videoQuality, 'auto');
  assert.equal(def.qualityAutoResetV28, true);
  // Settings persisted before v2.8 (no qualityAutoResetV28 flag) are reset to auto once.
  const legacy = types.normalizeSettings({ preferHdr: false });
  assert.equal(legacy.videoQuality, 'auto');
  assert.equal(legacy.qualityAutoResetV28, true);
  const legacy1080 = types.normalizeSettings(Object.assign({}, def, { videoQuality: '1080p', qualityAutoResetV28: false }));
  assert.equal(legacy1080.videoQuality, 'auto');
  assert.equal(legacy1080.qualityAutoResetV28, true);
  const kept = types.normalizeSettings(Object.assign({}, def, { videoQuality: '720p', qualityAutoResetV28: true }));
  assert.equal(kept.videoQuality, '720p');
  const bogus = types.normalizeSettings(Object.assign({}, def, { videoQuality: '8k' }));
  assert.equal(bogus.videoQuality, 'auto');
  const auto = types.normalizeSettings(Object.assign({}, def, { videoQuality: 'auto' }));
  assert.equal(auto.videoQuality, 'auto');
});
