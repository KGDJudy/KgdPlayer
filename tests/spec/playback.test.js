'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const base = process.env.KGD_JS_DIR;
const pa = require(path.join(base, 'playback/PlaybackAttempts.js'));
const hp = require(path.join(base, 'playback/HlsPlaylist.js'));

test('isSelfAuthenticatedUrl detects credential query parameters', () => {
  assert.equal(pa.isSelfAuthenticatedUrl('http://h:8096/Videos/1/stream?static=true&api_key=abc'), true);
  assert.equal(pa.isSelfAuthenticatedUrl('http://h/Video/:/transcode/universal/start.m3u8?X-Plex-Token=abc'), true);
  assert.equal(pa.isSelfAuthenticatedUrl('http://h/a?apikey=1'), true);
  assert.equal(pa.isSelfAuthenticatedUrl('http://h/a?access_token=1'), true);
  assert.equal(pa.isSelfAuthenticatedUrl('http://h/a?token=1'), true);
  assert.equal(pa.isSelfAuthenticatedUrl('http://h/a?auth=1'), true);
  assert.equal(pa.isSelfAuthenticatedUrl('http://h/a?API_KEY=1'), true, 'case-insensitive');
  assert.equal(pa.isSelfAuthenticatedUrl('http://h:8096/Videos/1/stream?static=true'), false);
  assert.equal(pa.isSelfAuthenticatedUrl(''), false);
});

test('buildPlaybackAttempts plans local, audio, HLS and direct-stream fallbacks', () => {
  const local = pa.buildPlaybackAttempts(true, false, false, false, true);
  assert.deepEqual(local.map((a) => a.mode), ['fd']);
  assert.equal(local[0].hdr, false);

  const audio = pa.buildPlaybackAttempts(false, true, false, false, true);
  assert.deepEqual(audio.map((a) => a.mode), ['media'], 'audio without URL credentials never uses URL mode');
  const audioAuth = pa.buildPlaybackAttempts(false, true, true, true, true);
  assert.deepEqual(audioAuth.map((a) => a.mode), ['media', 'url'], 'audio never requests HDR');

  const hls = pa.buildPlaybackAttempts(false, false, true, true, true);
  assert.deepEqual(hls.map((a) => a.mode), ['url', 'media', 'media']);
  assert.deepEqual(hls.map((a) => a.hdr), [false, false, true], 'classic URL first for HLS, HDR last');
  const hlsNoHdr = pa.buildPlaybackAttempts(false, false, true, true, false);
  assert.deepEqual(hlsNoHdr.map((a) => a.mode), ['url', 'media']);

  const direct = pa.buildPlaybackAttempts(false, false, false, true, false);
  assert.deepEqual(direct.map((a) => a.mode), ['media', 'url']);

  const noAuth = pa.buildPlaybackAttempts(false, false, false, false, false);
  assert.deepEqual(noAuth.map((a) => a.mode), ['media']);

  for (const a of hls.concat(direct)) {
    assert.ok(a.label.length > 0);
    assert.ok(pa.attemptLabel(a).includes(a.mode));
  }
  assert.ok(pa.attemptLabel(hls[2]).includes('HDR'));
  assert.equal(pa.SourceModes.FD, 'fd');
  assert.equal(pa.SourceModes.URL, 'url');
  assert.equal(pa.SourceModes.MEDIA, 'media');
});

test('probeHlsPlaylist classifies master, media and invalid playlists', () => {
  const master = '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1280x720\nmain/720p.m3u8?MediaSourceId=1\n';
  const pm = hp.probeHlsPlaylist(master);
  assert.equal(pm.kind, 'master');
  assert.equal(pm.variantUri, 'main/720p.m3u8?MediaSourceId=1');
  assert.equal(pm.reason, '');

  const media = '\uFEFF#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:6\n#EXTINF:6.0,\nseg0.ts\n#EXTINF:6.0,\nseg1.ts\n#EXT-X-ENDLIST\n';
  const pd = hp.probeHlsPlaylist(media);
  assert.equal(pd.kind, 'media');
  assert.equal(pd.segmentCount, 2);
  assert.equal(pd.hasEndList, true);

  const live = '#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:4,\na.ts\n';
  assert.equal(hp.probeHlsPlaylist(live).kind, 'media');

  assert.equal(hp.probeHlsPlaylist('<html>401 Unauthorized</html>').kind, 'invalid');
  assert.ok(hp.probeHlsPlaylist('').reason.length > 0);
  assert.equal(hp.probeHlsPlaylist('#EXTM3U\n#EXT-X-ENDLIST\n').kind, 'invalid', 'no media info');
  assert.equal(hp.probeHlsPlaylist('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\n').kind, 'invalid', 'variant missing');
});

test('resolveUrlAgainst resolves absolute, protocol-relative, rooted and relative refs', () => {
  const base = 'http://h:8096/Videos/1/master.m3u8?api_key=k';
  assert.equal(hp.resolveUrlAgainst(base, 'https://cdn.example/v.m3u8'), 'https://cdn.example/v.m3u8');
  assert.equal(hp.resolveUrlAgainst(base, '//cdn.example/v.m3u8'), 'http://cdn.example/v.m3u8');
  assert.equal(hp.resolveUrlAgainst(base, '/videos/1/hls/720p.m3u8?x=1'), 'http://h:8096/videos/1/hls/720p.m3u8?x=1');
  assert.equal(hp.resolveUrlAgainst(base, 'main/720p.m3u8?MediaSourceId=1'), 'http://h:8096/Videos/1/main/720p.m3u8?MediaSourceId=1');
  assert.equal(hp.resolveUrlAgainst('http://h/a/b.m3u8', '../c/d.m3u8'), 'http://h/c/d.m3u8');
  assert.equal(hp.resolveUrlAgainst(base, './v.m3u8#frag'), 'http://h:8096/Videos/1/v.m3u8#frag');
  assert.equal(hp.resolveUrlAgainst(base, ''), base);
});

test('appendQueryParams adds only missing params and keeps existing query / fragment', () => {
  assert.equal(hp.appendQueryParams('http://h/v.m3u8', { api_key: 'a b' }), 'http://h/v.m3u8?api_key=a%20b');
  assert.equal(hp.appendQueryParams('http://h/v.m3u8?x=1', { api_key: 'k' }), 'http://h/v.m3u8?x=1&api_key=k');
  assert.equal(hp.appendQueryParams('http://h/v.m3u8?api_key=old', { api_key: 'new' }), 'http://h/v.m3u8?api_key=old');
  assert.equal(hp.appendQueryParams('http://h/v.m3u8?x=1#t', { api_key: 'k' }), 'http://h/v.m3u8?x=1&api_key=k#t');
  assert.equal(hp.appendQueryParams('http://h/v.m3u8', {}), 'http://h/v.m3u8');
});

test('resolveHlsPlaybackUrl: master -> absolute variant with auth, media -> request url, invalid -> empty', () => {
  const req = 'http://h:8096/Videos/1/master.m3u8?MediaSourceId=1&api_key=k';
  const master = '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\nmain/720p.m3u8\n';
  // v2.7: session / position params missing from the resolved variant URI are carried over
  assert.equal(hp.resolveHlsPlaybackUrl(master, req, 'api_key', 'k'),
    'http://h:8096/Videos/1/main/720p.m3u8?MediaSourceId=1&api_key=k');
  const masterWithToken = '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\n/main/720p.m3u8?MediaSourceId=1&api_key=old\n';
  assert.equal(hp.resolveHlsPlaybackUrl(masterWithToken, req, 'api_key', 'new'),
    'http://h:8096/main/720p.m3u8?MediaSourceId=1&api_key=old', 'existing token parameter kept');
  const media = '#EXTM3U\n#EXTINF:2,\nseg0.ts\n';
  assert.equal(hp.resolveHlsPlaybackUrl(media, req, 'api_key', 'k'), req);
  assert.equal(hp.resolveHlsPlaybackUrl('<html>no</html>', req, 'api_key', 'k'), '');
  assert.equal(hp.resolveHlsPlaybackUrl(master, req, '', ''),
    'http://h:8096/Videos/1/main/720p.m3u8?MediaSourceId=1');
  assert.equal(hp.HlsKinds.MASTER, 'master');
});
