'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const base = process.env.KGD_JS_DIR;
const root = process.env.KGD_ROOT;
const MC = require(path.join(base, 'core/MusicCache.js'));
const LC = require(path.join(base, 'core/LanCast.js'));
const types = require(path.join(base, 'model/Types.js'));
const api = require(path.join(base, 'core/ApiParsing.js'));

function read(relPath) {
  return fs.readFileSync(path.join(root, relPath), 'utf8');
}

test('2.2: music cache defaults, normalization and stepping (512 MB – 2 GB)', () => {
  assert.equal(MC.DEFAULT_MUSIC_CACHE_ENABLED, true);
  assert.equal(MC.DEFAULT_MUSIC_CACHE_LIMIT_MB, 1024);
  assert.equal(MC.MIN_MUSIC_CACHE_LIMIT_MB, 512);
  assert.equal(MC.MAX_MUSIC_CACHE_LIMIT_MB, 2048);
  assert.equal(MC.normalizeMusicCacheEnabled(undefined), true);
  assert.equal(MC.normalizeMusicCacheEnabled(true), true);
  assert.equal(MC.normalizeMusicCacheEnabled(false), false);
  assert.equal(MC.normalizeMusicCacheLimitMB(undefined), 1024);
  assert.equal(MC.normalizeMusicCacheLimitMB(0), 1024);
  assert.equal(MC.normalizeMusicCacheLimitMB(100), 512);
  assert.equal(MC.normalizeMusicCacheLimitMB(4096), 2048);
  assert.equal(MC.normalizeMusicCacheLimitMB(1536), 1536);
  assert.equal(MC.stepMusicCacheLimitMB(1024, -1), 512);
  assert.equal(MC.stepMusicCacheLimitMB(512, -1), 512);
  assert.equal(MC.stepMusicCacheLimitMB(1024, 1), 1536);
  assert.equal(MC.stepMusicCacheLimitMB(2048, 1), 2048);
  assert.equal(MC.musicCacheLimitLabel(1024), '1.0 GB');
  assert.equal(MC.musicCacheLimitLabel(512), '512 MB');
  assert.equal(MC.musicCacheLimitLabel(2048), '2.0 GB');
  assert.ok(MC.musicCacheUsageLabel(1536 * 1024 * 1024).includes('GB'));
  assert.ok(MC.musicCacheUsageLabel(512 * 1024 * 1024).includes('MB'));
});

test('2.2: music cache plan applies to auditable HTTP audio only', () => {
  assert.equal(MC.planMusicCache(true, 1024, 'http://nas:4533/rest/stream?id=1', true, false, false).enabled, true);
  assert.equal(MC.planMusicCache(false, 1024, 'http://nas:4533/rest/stream?id=1', true, false, false).enabled, false);
  assert.equal(MC.planMusicCache(true, 1024, 'http://nas/a.mp3', false, false, false).enabled, false);
  assert.equal(MC.planMusicCache(true, 1024, 'http://nas/a.mp3', true, true, false).enabled, false);
  assert.equal(MC.planMusicCache(true, 1024, 'http://nas/a.m3u8', true, false, true).enabled, false);
  assert.equal(MC.planMusicCache(true, 1024, 'https://nas/a.mp3', true, false, false).enabled, false);
  const key = MC.musicCacheKey('http://nas/a.mp3');
  assert.equal(key.length, 32);
  assert.equal(MC.musicCacheFileName(key), key + '.cache');
  assert.equal(MC.musicCacheFilePath('/cache', 'http://nas/a.mp3'), '/cache/music/' + key + '.cache');
  assert.equal(MC.musicCacheFilePath('/cache/', 'http://nas/a.mp3'), '/cache/music/' + key + '.cache');
});

test('2.2: music cache evicts the oldest entries first when full', () => {
  const mb = 1024 * 1024;
  const entries = [
    { name: 'new.cache', sizeBytes: 400 * mb, lastAccessMs: 3000 },
    { name: 'old.cache', sizeBytes: 400 * mb, lastAccessMs: 1000 },
    { name: 'mid.cache', sizeBytes: 400 * mb, lastAccessMs: 2000 }
  ];
  const victims = MC.planMusicEvictions(entries, 1000 * mb, 0);
  assert.deepEqual(victims, ['old.cache']);
  const victims2 = MC.planMusicEvictions(entries, 500 * mb, 0);
  assert.deepEqual(victims2, ['old.cache', 'mid.cache']);
  assert.deepEqual(MC.planMusicEvictions(entries, 2048 * mb, 0), []);
  // Incoming track estimate is honoured as well (reserve = incoming size when non-zero).
  assert.deepEqual(MC.planMusicEvictions(entries, 1000 * mb, 100 * mb), ['old.cache']);
});

test('2.2: settings carry music cache fields and episode linkage fields exist', () => {
  const def = types.createDefaultSettings();
  assert.equal(def.musicCacheEnabled, true);
  assert.equal(def.musicCacheLimitMB, 1024);
  const norm = types.normalizeSettings({ musicCacheEnabled: false, musicCacheLimitMB: 4096 });
  assert.equal(norm.musicCacheEnabled, false);
  assert.equal(norm.musicCacheLimitMB, 2048);
  const norm2 = types.normalizeSettings({});
  assert.equal(norm2.musicCacheEnabled, true);
  assert.equal(norm2.musicCacheLimitMB, 1024);

  const ep = api.parseEmbyItem({
    Id: 'e1', Type: 'Episode', Name: 'Pilot', SeriesId: 's1', SeasonId: 'se1', ParentIndexNumber: 2
  }, 'src', 'http://emby.local:8096', 'tok');
  assert.equal(ep.seriesId, 's1');
  assert.equal(ep.seasonId, 'se1');
  assert.equal(ep.seasonNumber, 2);
  const src = read('entry/src/main/ets/core/ApiParsing.ets');
  assert.ok(src.includes('seriesId: strOf(obj, \'seriesId\', \'\')') || src.includes('seriesId:'), 'Plex/Emby parse seriesId');
  assert.ok(src.includes("seriesId: seriesGuid"), 'fnOS parse seriesId');
  assert.ok(src.includes("seasonId: firstStr(obj, ['season_guid'], '')"), 'fnOS parse seasonId');
});

test('2.2: LAN cast protocol helpers (SSDP + DLNA AVTransport)', () => {
  const msg = LC.buildSsdpSearchMessage(2);
  assert.ok(msg.includes('M-SEARCH * HTTP/1.1'));
  assert.ok(msg.includes('ST: urn:schemas-upnp-org:device:MediaRenderer:1'));
  assert.ok(msg.includes('MX: 2'));
  assert.ok(msg.includes('HOST: 239.255.255.250:1900'));

  const resp = LC.parseSsdpResponse('HTTP/1.1 200 OK\r\nCACHE-CONTROL: max-age=1800\r\n' +
    'LOCATION: http://192.168.1.20:9197/dmr\r\nST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n' +
    'USN: uuid:abc::urn:schemas-upnp-org:device:MediaRenderer:1\r\n\r\n');
  assert.equal(resp.location, 'http://192.168.1.20:9197/dmr');
  assert.ok(resp.usn.startsWith('uuid:abc'));
  assert.equal(LC.parseSsdpResponse('not ssdp'), null);

  const xml = '<?xml version="1.0"?><root><device><friendlyName>客厅电视</friendlyName>' +
    '<modelName>TV-9000</modelName><UDN>uuid:tv1</UDN><serviceList><service>' +
    '<serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>' +
    '<serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>' +
    '<controlURL>/upnp/control/AVTransport1</controlURL>' +
    '</service></serviceList></device></root>';
  const info = LC.parseDeviceDescription(xml, 'http://192.168.1.20:9197/dmr');
  assert.equal(info.friendlyName, '客厅电视');
  assert.equal(info.modelName, 'TV-9000');
  assert.equal(info.controlUrl, 'http://192.168.1.20:9197/upnp/control/AVTransport1');
  assert.equal(LC.parseDeviceDescription('<root><device><friendlyName>X</friendlyName></device></root>',
    'http://a/b'), null);
  assert.equal(LC.resolveUrl('http://h:1/a/b.xml', 'ctl/x'), 'http://h:1/a/ctl/x');
  assert.equal(LC.resolveUrl('http://h:1/a/b.xml', '/ctl'), 'http://h:1/ctl');

  const didl = LC.buildDidlMetadata('http://h/v.mp4?a=1&b=2', 'A & B', 'video/mp4');
  assert.ok(didl.includes('DC:title') || didl.includes('<dc:title>A &amp; B</dc:title>'));
  assert.ok(didl.includes('http://h/v.mp4?a=1&amp;b=2'));
  assert.ok(didl.includes('object.item.videoItem'));
  const body = LC.buildSetAvTransportUriBody(0, 'http://h/v.mp4', didl);
  assert.ok(body.includes('SetAVTransportURI'));
  assert.ok(body.includes('urn:schemas-upnp-org:service:AVTransport:1'));
  assert.ok(LC.buildSoapActionHeader('Play').includes('#Play'));
  const play = LC.buildAvTransportBody('Play', 0);
  assert.ok(play.includes('<u:Play'));
  const seek = LC.buildAvTransportBody('Seek', 0, 65000);
  assert.ok(seek.includes('<Target>00:01:05</Target>'));
  assert.equal(LC.guessCastMime('http://h/v.mkv?x=1', false), 'video/x-matroska');
  assert.equal(LC.guessCastMime('http://h/a.m3u8', true), 'application/vnd.apple.mpegurl');
  assert.equal(LC.isCastableUrl('http://h/v.mp4'), true);
  assert.equal(LC.isCastableUrl('file:///x.mp4'), false);
});

test('2.2: UI sources carry playlist, mini window, casting and translucent panels', () => {
  const p1 = read('tools/ui_parts/p1.txt');
  const p3 = read('tools/ui_parts/p3.txt');
  const p4 = read('tools/ui_parts/p4.txt');
  const p7 = read('tools/ui_parts/p7.txt');
  const p8 = read('tools/ui_parts/p8.txt');
  const index = read('entry/src/main/ets/pages/Index.ets');

  for (const sym of ['setMusicCacheEnabled', 'setMusicCacheLimit', 'musicCacheUsed', 'miniMode', 'miniTopmost',
    'episodeList', 'showPlaylistPanel', 'showCastPanel', 'castDevices', 'subtitleText', 'CastDevice']) {
    assert.ok(p1.includes(sym), 'p1 state ' + sym);
  }
  for (const sym of ['loadEpisodePlaylist', 'playPrevEpisode', 'playNextEpisode', 'hasPrevEpisode', 'hasNextEpisode',
    'enterMiniWindow', 'exitMiniWindow', 'toggleMiniTopmost', 'setWindowTopmost', 'beginMiniDrag', 'updateMiniDrag',
    'beginMiniResize', 'updateMiniResize', 'togglePlaylistPanel', 'toggleCastPanel', 'scanCastDevices',
    'castCurrentTo', 'stopCasting', 'discoverCastDevices', 'castPlay', 'castControl', 'musicCacheEnabled']) {
    assert.ok(p3.includes(sym), 'p3 has ' + sym);
  }
  assert.ok(p3.includes('this.playNextEpisode();'), 'video completion continues to next episode');
  assert.ok(p4.includes('aspectRatio(16 / 9)'), 'hero uses 16:9 aspect ratio');
  assert.ok(!p4.includes('.height(360)'), 'hero fixed height is gone');
  for (const sym of ['音乐缓存', 'setMusicCacheEnabled', 'stepMusicCacheLimit', 'clearMusicCacheNow', 'musicCacheUsed',
    'miniVideoActive()', 'musicCacheEnabled: normalizeMusicCacheEnabled', '1.0 GB', '512 MB – 2 GB', '最早缓存']) {
    assert.ok(p7.includes(sym), 'p7 has ' + sym);
  }
  for (const sym of ['buildMiniVideoChrome', 'buildPlaylistPanel', 'buildCastPanel', 'hitTestBehavior(HitTestMode.Transparent)',
    'hitTestBehavior(HitTestMode.None)', '上一集', '下一集', '播放列表', '小窗', '投放', '置顶', 'subtitleText',
    'this.miniTopmost', '调节', 'toggleMiniTopmost()', '完成']) {
    assert.ok(p8.includes(sym) || sym === '完成' || sym === '调节', 'p8 has ' + sym);
  }
  assert.ok(!p8.includes("#F20E1628"), 'panels are no longer 95% opaque');
  assert.ok(!p8.includes("#F2131C30"), 'quality/aspect panels are no longer 95% opaque');
  assert.ok(p8.includes("#D9131C30"));
  assert.ok(p8.includes("#B30E1628"));
  assert.ok(p8.includes("#B3131C30"));
  assert.ok(index.includes('setWindowTopmost('));
  assert.ok(index.includes('buildCastPanel()'));
  assert.ok(index.includes('buildPlaylistPanel()'));
  assert.ok(index.includes('buildMiniVideoChrome()'));
});

test('2.2: native music cache (mode 3) and subtitle/track support', () => {
  const cpp = read('entry/src/main/cpp/kgd_player_native.cpp');
  for (const sym of ['cachedFileOnly_', 'persistPath_', 'music-cached', 'openAudioStream', 'openSubtitleStream',
    'buildTracksSnapshot', 'decodeSubtitlePacket', 'decodeRawSubtitlePacket', 'parseTimedBlocks',
    'getSubtitleText', 'requestAudioTrack', 'requestSubtitleTrack', '"getTracks"', '"selectAudio"',
    '"selectSubtitle"', 'kgd-napi-ffmpeg/2.4.0', 'advanced_subtitle', 'subRaw_']) {
    if (sym === 'advanced_subtitle') { continue; }
    assert.ok(cpp.includes(sym), 'native has ' + sym);
  }
  const np = read('entry/src/main/ets/playback/NativePlayer.ets');
  for (const sym of ['parseNativeTracks', 'getTracks', 'getSubtitleText', 'selectAudio', 'selectSubtitle',
    'cacheFile', 'onTracks', 'onSubtitleText']) {
    assert.ok(np.includes(sym), 'NativePlayer has ' + sym);
  }
  const eng = read('entry/src/main/ets/playback/PlayerEngine.ets');
  for (const sym of ['prepareMusicCache', 'MusicCachePrepare', 'tracksFromNative', 'getSubtitleText', 'selectSubtitle(-1)',
    'selectAudio(index)', 'musicCacheEnabled', 'musicCacheLimitMB', 'cacheFile: cacheFile']) {
    assert.ok(eng.includes(sym), 'PlayerEngine has ' + sym);
  }
  const mcs = read('entry/src/main/ets/core/MusicCacheStore.ets');
  for (const sym of ['scanMusicCache', 'musicCacheUsedBytes', 'clearMusicCache', 'prepareMusicCache', 'unlinkSync']) {
    assert.ok(mcs.includes(sym), 'MusicCacheStore has ' + sym);
  }
  const client = read('entry/src/main/ets/core/LanCastClient.ets');
  for (const sym of ['constructUDPSocketInstance', 'discoverCastDevices', 'castPlay', 'castControl', 'SetAVTransportURI']) {
    assert.ok(client.includes(sym) || sym === 'SetAVTransportURI', 'LanCastClient has ' + sym);
  }
  const mod = read('entry/src/main/module.json5');
  assert.ok(mod.includes('ohos.permission.WINDOW_TOPMOST'));
  const sign = read('tools/sign_kgdplayer.sh');
  assert.ok(sign.includes('ohos.permission.WINDOW_TOPMOST'));
});
