'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const crypto = require('node:crypto');

const base = process.env.KGD_JS_DIR;
const api = require(path.join(base, 'core/ApiParsing.js'));
const types = require(path.join(base, 'model/Types.js'));
const { Kinds, Providers } = types;

function nodeMd5(s) { return crypto.createHash('md5').update(s, 'utf8').digest('hex'); }

// ------------------------------------------------------------------ Emby / Jellyfin

test('Emby image URLs and auth header', () => {
  assert.equal(api.embyPrimaryUrl('http://h:8096', '42', 'tag 1', 'tok en', 500),
    'http://h:8096/Items/42/Images/Primary?maxWidth=500&quality=88&tag=tag%201&api_key=tok%20en');
  assert.equal(api.embyPrimaryUrl('http://h', '', 't', 'x', 500), '');
  assert.equal(api.embyBackdropUrl('http://h', '42', 'bt', '', 1600),
    'http://h/Items/42/Images/Backdrop?maxWidth=1600&quality=85&tag=bt');
  assert.equal(api.embyAuthHeader('dev1', ''),
    'MediaBrowser Client="KgdPlayer", Device="KaihongOS Desktop", DeviceId="dev1", Version="1.1"');
  assert.match(api.embyAuthHeader('dev1', 'abc'), /, Token="abc"$/);
  assert.equal(api.imageUrlWithToken('http://h/x', '/p', 'k'), 'http://h/x/p?api_key=k');
  assert.equal(api.imageUrlWithToken('http://h/x', '/p?a=1', 'k'), 'http://h/x/p?a=1&api_key=k');
});

test('embyKindOf and embyLibraryType', () => {
  assert.equal(api.embyKindOf('Movie', ''), Kinds.MOVIE);
  assert.equal(api.embyKindOf('Series', ''), Kinds.SERIES);
  assert.equal(api.embyKindOf('Season', ''), Kinds.SEASON);
  assert.equal(api.embyKindOf('Episode', ''), Kinds.EPISODE);
  assert.equal(api.embyKindOf('MusicAlbum', ''), Kinds.ALBUM);
  assert.equal(api.embyKindOf('MusicArtist', ''), Kinds.ARTIST);
  assert.equal(api.embyKindOf('Audio', ''), Kinds.SONG);
  assert.equal(api.embyKindOf('Video', ''), Kinds.VIDEO);
  assert.equal(api.embyKindOf('CollectionFolder', 'movies'), Kinds.LIBRARY);
  assert.equal(api.embyKindOf('Whatever', 'music'), Kinds.ALBUM);
  assert.equal(api.embyKindOf('Whatever', ''), Kinds.VIDEO);

  assert.equal(api.embyLibraryType('movies', ''), 'movies');
  assert.equal(api.embyLibraryType('tvshows', ''), 'tvshows');
  assert.equal(api.embyLibraryType('music', ''), 'music');
  assert.equal(api.embyLibraryType('homevideos', ''), 'movies');
  assert.equal(api.embyLibraryType('mixed', ''), 'mixed');
  assert.equal(api.embyLibraryType('', 'music'), 'music');
  assert.equal(api.embyLibraryType('', ''), 'mixed');
});

test('parseEmbyItem: movie with progress, artwork, ticks and source id', () => {
  const raw = {
    Id: 'm1', Type: 'Movie', Name: '流浪地球', ProductionYear: 2019, CommunityRating: 7.9,
    Overview: '太阳即将毁灭...', RunTimeTicks: 7500000000, // 750 s
    Genres: ['Sci-Fi', 'Adventure'],
    ImageTags: { Primary: 'ptag' },
    BackdropImageTags: ['btag'],
    MediaSources: [{ Id: 'src-9', Container: 'mkv' }],
    UserData: { PlaybackPositionTicks: 750000000, PlayedPercentage: 10, Played: false }
  };
  const it = api.parseEmbyItem(raw, 's1', 'http://h:8096', 'tok');
  assert.equal(it.id, 'm1');
  assert.equal(it.sourceId, 's1');
  assert.equal(it.kind, Kinds.MOVIE);
  assert.equal(it.title, '流浪地球');
  assert.equal(it.year, '2019');
  assert.equal(it.rating, 7.9);
  assert.equal(it.durationMs, 750000);
  assert.equal(it.subtitle, '2019 · Sci-Fi');
  assert.equal(it.progress, 0.1);
  assert.equal(it.extra, 'src-9');
  assert.equal(it.transcodable, true);
  assert.equal(it.poster, 'http://h:8096/Items/m1/Images/Primary?maxWidth=500&quality=88&tag=ptag&api_key=tok');
  assert.equal(it.backdrop, 'http://h:8096/Items/m1/Images/Backdrop?maxWidth=1600&quality=85&tag=btag&api_key=tok');
  assert.equal(it.tag, 'ptag');
});

test('parseEmbyItem: played marks progress 1, tiny progress is cleared', () => {
  const played = api.parseEmbyItem({ Id: 'x', Type: 'Movie', Name: 'A', RunTimeTicks: 10000000, UserData: { Played: true } }, 's', 'http://h', '');
  assert.equal(played.progress, 1);
  const tiny = api.parseEmbyItem({ Id: 'x', Type: 'Movie', Name: 'A', RunTimeTicks: 10000000, UserData: { PlaybackPositionTicks: 50000 } }, 's', 'http://h', '');
  assert.equal(tiny.progress, 0);
  const clamp = api.parseEmbyItem({ Id: 'x', Type: 'Movie', Name: 'A', UserData: { PlayedPercentage: 140 } }, 's', 'http://h', '');
  assert.equal(clamp.progress, 1);
});

test('parseEmbyItem: episode uses series artwork and combined subtitle', () => {
  const ep = api.parseEmbyItem({
    Id: 'e1', Type: 'Episode', Name: '第一集', SeriesName: '三体', SeriesId: 'ser1',
    ParentIndexNumber: 1, IndexNumber: 2, ProductionYear: 2023,
    ImageTags: { Primary: 'e' }, SeriesPrimaryImageTag: 'stag', BackdropImageTags: []
  }, 's', 'http://h', '');
  assert.equal(ep.kind, Kinds.EPISODE);
  assert.equal(ep.subtitle, 'S1E2 · 三体 · 2023');
  assert.equal(ep.parentId, 'ser1');
  assert.equal(ep.index, 2);
  assert.equal(ep.poster, 'http://h/Items/ser1/Images/Primary?maxWidth=500&quality=88&tag=stag');
  // falls back to the series primary as wide hero
  assert.equal(ep.backdrop, 'http://h/Items/ser1/Images/Primary?maxWidth=1600&quality=88&tag=stag');
});

test('parseEmbyItem: song, album, artist and library hints', () => {
  const song = api.parseEmbyItem({
    Id: 'so1', Type: 'Audio', Name: '晴天', Artists: ['周杰伦'], Album: '叶惠美', AlbumId: 'al1',
    AlbumPrimaryImageTag: 'atag', RunTimeTicks: 2690000000, IndexNumber: 3, UserData: { Played: false }
  }, 's', 'http://h', '');
  assert.equal(song.kind, Kinds.SONG);
  assert.equal(song.subtitle, '周杰伦 · 叶惠美');
  assert.equal(song.durationMs, 269000);
  assert.equal(song.poster, 'http://h/Items/al1/Images/Primary?maxWidth=500&quality=88&tag=atag');
  assert.equal(song.transcodable, true);

  const album = api.parseEmbyItem({ Id: 'al1', Type: 'MusicAlbum', Name: '叶惠美', AlbumArtist: '周杰伦', ProductionYear: 2003 }, 's', 'http://h', '');
  assert.equal(album.subtitle, '周杰伦 · 2003');
  assert.equal(album.transcodable, false);

  const artist = api.parseEmbyItem({ Id: 'ar1', Type: 'MusicArtist', Name: '周杰伦' }, 's', 'http://h', '');
  assert.equal(artist.kind, Kinds.ARTIST);
  assert.equal(artist.subtitle, '艺人');

  const lib = api.parseEmbyItem({ Id: 'lib1', Type: 'CollectionFolder', Name: '电影', CollectionType: 'movies' }, 's', 'http://h', '');
  assert.equal(lib.kind, Kinds.LIBRARY);
  assert.equal(lib.extra, 'movies');
  const hinted = api.parseEmbyItem({ Id: 'v1', Type: 'Video', Name: '家庭录像' }, 's', 'http://h', '', Kinds.MOVIE);
  assert.equal(hinted.kind, Kinds.MOVIE);
});

test('parseEmbyItems, embyItemsFromAny and parseEmbyViews', () => {
  const list = { Items: [{ Id: 'a', Type: 'Movie', Name: 'A' }, { Id: 'b', Type: 'Movie', Name: 'B' }, null] };
  assert.deepEqual(api.parseEmbyItems(list, 's', 'http://h', '').map(x => x.id), ['a', 'b']);
  assert.deepEqual(api.embyItemsFromAny([{ Id: 'c', Type: 'Movie', Name: 'C' }], 's', 'http://h', '').map(x => x.id), ['c']);
  assert.deepEqual(api.embyItemsFromAny(list, 's', 'http://h', '').map(x => x.id), ['a', 'b']);
  assert.deepEqual(api.embyItemsFromAny(null, 's', 'http://h', ''), []);

  const views = api.parseEmbyViews({ Items: [
    { Id: 'v1', Name: '电影', CollectionType: 'movies' },
    { Id: 'v2', Name: '剧集', CollectionType: 'tvshows' },
    { Id: 'v3', Name: '音乐', CollectionType: 'music' },
    { Name: '无 id 忽略' }
  ] });
  assert.deepEqual(views, [
    { id: 'v1', title: '电影', type: 'movies' },
    { id: 'v2', title: '剧集', type: 'tvshows' },
    { id: 'v3', title: '音乐', type: 'music' }
  ]);
  assert.equal(api.embyTicks(1500), 15000000);
  assert.equal(api.embyTicks(-5), 0);
});

// ------------------------------------------------------------------ Plex

test('Plex sections, items and play target', () => {
  const sections = api.parsePlexSections({ MediaContainer: { Directory: [
    { key: '1', type: 'movie', title: 'Movies' },
    { key: '2', type: 'show', title: 'TV' },
    { key: '3', type: 'artist', title: 'Music' },
    { key: '4', type: 'photo', title: 'Photos' }
  ] } });
  assert.deepEqual(sections, [
    { id: '1', title: 'Movies', type: 'movies' },
    { id: '2', title: 'TV', type: 'tvshows' },
    { id: '3', title: 'Music', type: 'music' }
  ]);

  const items = api.parsePlexItems({ MediaContainer: { Metadata: [
    { ratingKey: '10', type: 'movie', title: 'Dune', year: 2021, duration: 9300000, viewOffset: 930000,
      thumb: '/library/metadata/10/thumb/1', art: '/library/metadata/10/art/1', contentRating: 'PG-13' },
    { ratingKey: '11', type: 'episode', title: 'Pilot', parentIndex: 1, index: 1, grandparentTitle: 'Show', duration: 3000000 }
  ] } }, 'p1', 'http://plex:32400');
  assert.equal(items.length, 2);
  assert.equal(items[0].kind, Kinds.MOVIE);
  assert.equal(items[0].progress, 0.1);
  assert.equal(items[0].title, 'Dune');
  assert.equal(items[0].poster, 'http://plex:32400/library/metadata/10/thumb/1?width=500&height=750&fit=crop');
  assert.equal(items[0].backdrop, 'http://plex:32400/library/metadata/10/art/1?width=1600&height=900&fit=crop');
  assert.equal(items[1].kind, Kinds.EPISODE);
  assert.equal(items[1].subtitle, 'S1E1 · Show');

  const target = api.parsePlexPlayTarget({ MediaContainer: { Metadata: [{ Media: [{
    container: 'mkv', videoCodec: 'hevc', audioCodec: 'dts', width: 3840, height: 2160, duration: 9300000, bitrate: 50000,
    Part: [{ key: '/library/parts/10/file.mkv', container: 'mkv' }]
  }] }] } });
  assert.deepEqual(target, {
    partKey: '/library/parts/10/file.mkv', container: 'mkv', videoCodec: 'hevc', audioCodec: 'dts',
    width: 3840, height: 2160, durationMs: 9300000, bitrate: 50000
  });
  assert.equal(api.parsePlexPlayTarget({ MediaContainer: { Metadata: [] } }), null);
  assert.equal(api.parsePlexPlayTarget(null), null);
  assert.equal(api.plexKindOf('Track'), Kinds.SONG);
  assert.equal(api.plexKindOf('Show'), Kinds.SERIES);
});

// ------------------------------------------------------------------ fnOS

test('fnOS Authx signature follows md5(KEY_path_nonce_ts_md5(body)_SECRET)', () => {
  const signedPath = '/v/api/v1/play/play';
  const signData = 'a=1&b=2';
  const nonce = 'abc123';
  const ts = 1700000000000;
  const expectedSign = crypto.createHash('md5')
    .update(api.FnosConst.API_KEY + '_' + signedPath + '_' + nonce + '_' + ts + '_' +
      nodeMd5(signData) + '_' + api.FnosConst.API_SECRET, 'utf8').digest('hex');
  assert.equal(api.buildFnosAuthx(signedPath, signData, nonce, ts),
    'nonce=' + nonce + '&timestamp=' + ts + '&sign=' + expectedSign);
  assert.match(api.buildFnosAuthx(signedPath, '', 'n', 1), /^nonce=n&timestamp=1&sign=[0-9a-f]{32}$/);
  // independent known vector: md5('') and md5('abc') under the same construction
  assert.equal(nodeMd5(''), 'd41d8cd98f00b204e9800998ecf8427e');
});

test('fnOS query signing, image URLs and libraries', () => {
  assert.equal(api.fnosQuerySignData({ b: '2', a: '1' }), 'a=1&b=2');
  assert.equal(api.fnosQuerySignData({}), '');
  assert.equal(api.fnosImageUrl('http://fn:5666', ''), '');
  assert.equal(api.fnosImageUrl('http://fn:5666', 'https://cdn/x.jpg'), 'https://cdn/x.jpg');
  assert.equal(api.fnosImageUrl('http://fn:5666', '/v/api/v1/sys/img/abc'), 'http://fn:5666/v/api/v1/sys/img/abc?w=500');
  assert.equal(api.fnosImageUrl('http://fn:5666', '/abc'), 'http://fn:5666/v/api/v1/sys/img/abc?w=500');
  assert.equal(api.fnosImageUrl('http://fn:5666', 'abc'), 'http://fn:5666/v/api/v1/sys/img/abc?w=500');
  assert.equal(api.fnosBackdropUrl('http://fn:5666', 'abc'), 'http://fn:5666/v/api/v1/sys/img/abc?w=1280');

  const libs = api.parseFnosLibraries([
    { guid: 'g1', title: '电影', category: 'movie' },
    { item_guid: 'g2', name: '剧集', category: 'tv' },
    { title: '无 guid' }
  ]);
  assert.deepEqual(libs, [
    { id: 'g1', title: '电影', type: 'movies' },
    { id: 'g2', title: '剧集', type: 'tvshows' }
  ]);
  assert.equal(api.fnosLibraryType('Movie'), 'movies');
  assert.equal(api.fnosLibraryType('unknown'), 'mixed');
});

test('parseFnosItem / parseFnosItems handle nested poster lists and progress', () => {
  const movie = {
    guid: 'fm1', type: 'movie', title: '测试影片', release_date: '2022-05-01', overview: '简介',
    vote_average: 8.2, duration: 7200, ts: 3600,
    posters: ['https://img/p1.jpg,https://img/p2.jpg', 'https://img/p3.jpg'],
    backdrops: ['https://img/b1.jpg']
  };
  const it = api.parseFnosItem(movie, 'fn', 'http://fn:5666');
  assert.equal(it.id, 'fm1');
  assert.equal(it.kind, Kinds.MOVIE);
  assert.equal(it.year, '2022');
  assert.equal(it.durationMs, 7200000);
  assert.equal(it.progress, 0.5);
  assert.equal(it.poster, 'https://img/p1.jpg');
  assert.equal(it.backdrop, 'https://img/b1.jpg');
  assert.equal(it.transcodable, false);

  const episode = api.parseFnosItems({ list: [
    { guid: 'fe1', type: 'episode', title: '第一集', parent_title: '剧名', season_number: 2, episode_number: 3, runtime: 45, is_watched: 1 },
    { guid: '', type: 'movie', title: '无效' }
  ] }, 'fn', 'http://fn:5666');
  assert.equal(episode.length, 1);
  assert.equal(episode[0].kind, Kinds.EPISODE);
  assert.equal(episode[0].subtitle, 'S2E3 · 剧名');
  assert.equal(episode[0].durationMs, 45 * 60000);
  assert.equal(episode[0].progress, 1);
  assert.equal(episode[0].transcodable, false);
  assert.equal(api.fnosKindOf('tv'), Kinds.SERIES);
  assert.equal(api.fnosKindOf('Directory'), Kinds.SERIES);
  assert.equal(api.fnosKindOf('nonsense'), '');
});

test('parseFnosStreamChoice picks the first direct link and header hints', () => {
  const c = api.parseFnosStreamChoice({
    direct_link_qualities: [{ url: 'http://fn:5666/v/api/v1/play/x.m3u8', is_m3u8: true }],
    cloud_storage_info: { provider: 'aliyun' },
    header: { Cookie: ['c1=2', 3], 'User-Agent': ['UA/1.0'] }
  });
  assert.deepEqual(c, { directUrl: 'http://fn:5666/v/api/v1/play/x.m3u8', isM3u8: true, cloud: true, cookies: ['c1=2'], userAgents: ['UA/1.0'] });
  assert.deepEqual(api.parseFnosStreamChoice(null), { directUrl: '', isM3u8: false, cloud: false, cookies: [], userAgents: [] });
});

test('parseFnosEnvelope unwraps the fnOS { code, msg, data } wrapper', () => {
  assert.deepEqual(api.parseFnosEnvelope({ code: 0, msg: 'ok', data: { token: 't1' } }),
    { code: 0, message: 'ok', data: { token: 't1' } });
  assert.equal(api.parseFnosEnvelope({ code: -2, msg: '会话已过期' }).code, -2);
  assert.equal(api.parseFnosEnvelope({ code: -2, msg: '会话已过期' }).message, '会话已过期');
  assert.equal(api.parseFnosEnvelope({ code: -2, msg: '会话已过期' }).data, null);
  assert.deepEqual(api.parseFnosEnvelope(null), { code: -1, message: '返回内容无法解析', data: null });
});

test('parseFnosPlayInfo reads media/video/audio/subtitle guids and resume position', () => {
  const info = api.parseFnosPlayInfo({
    media_guid: 'mg1', video_guid: 'vg1', audio_guid: 'ag1', subtitle_guid: 'sg1', ts: 125,
    item: { guid: 'item-1' }
  });
  assert.deepEqual(info, {
    itemGuid: 'item-1', mediaGuid: 'mg1', videoGuid: 'vg1', audioGuid: 'ag1', subtitleGuid: 'sg1', tsSec: 125
  });
  assert.equal(api.parseFnosPlayInfo({ item: { guid: 'x' } }), null, 'missing media_guid is rejected');
  assert.equal(api.parseFnosPlayInfo(null), null);
  const flat = api.parseFnosPlayInfo({ media_guid: 'mg2', item_guid: 'item-2' });
  assert.equal(flat.itemGuid, 'item-2');
  assert.equal(flat.tsSec, 0);
});

test('parseFnosStreamDetail exposes track info and cloud direct links', () => {
  const d = api.parseFnosStreamDetail({
    video_stream: { guid: 'vg1', codec_name: 'hevc', resolution_type: '4K', width: 3840, height: 2160, bps: 20000000 },
    audio_streams: [{ guid: 'ag1', codec_name: 'eac3', channels: 6 }, { guid: 'ag2', codec_name: 'aac', channels: 2 }],
    file_stream: { file_name: 'movie.mkv' },
    direct_link_qualities: [{ url: 'https://pan/x.m3u8', is_m3u8: true }],
    header: { Cookie: ['k=v'] }
  });
  assert.equal(d.hasCloudDirect, true);
  assert.equal(d.directUrl, 'https://pan/x.m3u8');
  assert.equal(d.isM3u8, true);
  assert.deepEqual(d.cookies, ['k=v']);
  assert.equal(d.videoGuid, 'vg1');
  assert.equal(d.videoCodec, 'hevc');
  assert.equal(d.resolution, '4K');
  assert.equal(d.bitrate, 20000000);
  assert.equal(d.audioGuid, 'ag1');
  assert.equal(d.audioCodec, 'eac3');
  assert.equal(d.audioChannels, 6);
  assert.equal(d.fileName, 'movie.mkv');

  const local = api.parseFnosStreamDetail({
    video_stream: { codec_name: 'h264', width: 1920, height: 1080 },
    file_stream: { file_name: 'local.mp4' }
  });
  assert.equal(local.hasCloudDirect, false);
  assert.equal(local.directUrl, '');
  assert.equal(local.resolution, '1920x1080');
  assert.equal(local.audioCodec, 'acodec');
  assert.equal(local.audioChannels, 2);
  assert.equal(api.parseFnosStreamDetail(null).hasCloudDirect, false);
});

// ------------------------------------------------------------------ Subsonic / Navidrome

test('Subsonic auth query uses salted MD5 token', () => {
  const salt = 'c19b2d';
  const q = api.subsonicQuery('alice', 'secret', salt);
  const token = nodeMd5('secret' + salt);
  assert.equal(q, 'u=alice&t=' + token + '&s=' + salt + '&v=1.16.1&c=KgdPlayer&f=json');
  assert.match(api.subsonicQuery('用户', 'p@ss', 's1'), /^u=%E7%94%A8%E6%88%B7&t=[0-9a-f]{32}&s=s1&/);
});

test('Subsonic error decoding and URL builders', () => {
  assert.equal(api.subsonicError({ 'subsonic-response': { status: 'ok', version: '1.16.1' } }), '');
  assert.equal(api.subsonicError({ 'subsonic-response': { status: 'failed', error: { code: 40, message: 'Wrong credentials' } } }), '账号或密码错误');
  assert.equal(api.subsonicError({ 'subsonic-response': { status: 'failed', error: { code: 41 } } }), '服务器不支持 Token 认证');
  assert.equal(api.subsonicError({ 'subsonic-response': { status: 'failed', error: { code: 50 } } }), '当前账号无权限执行此操作');
  assert.equal(api.subsonicError({ 'subsonic-response': { status: 'failed', error: { code: 60 } } }), '服务器试用期已过');
  assert.equal(api.subsonicError({ 'subsonic-response': { status: 'failed', error: { code: 70, message: 'Data not found' } } }), 'Data not found（Subsonic 70）');
  assert.equal(api.subsonicError({}), '服务器返回了无效的 Subsonic 响应');
  assert.equal(api.subsonicError(null), '服务器返回了无效的 Subsonic 响应');
  assert.equal(api.subsonicCoverUrl('http://n', 'ar-1', 'u=a&t=b', 500), 'http://n/rest/getCoverArt?id=ar-1&size=500&u=a&t=b');
  assert.equal(api.subsonicCoverUrl('http://n', '', 'q', 500), '');
  assert.equal(api.subsonicStreamUrl('http://n', 's 1', 'q'), 'http://n/rest/stream?id=s%201&format=raw&q');
});

test('Subsonic search, album and artist parsing', () => {
  const json = { 'subsonic-response': { status: 'ok', searchResult3: {
    song: [{ id: 's1', title: '晴天', artist: '周杰伦', album: '叶惠美', albumId: 'al1', duration: 269, track: 3, suffix: 'flac',
      coverArt: 'ar-s1', path: 'Jay/叶惠美/03.flac', year: 2003 }],
    album: [{ id: 'al1', name: '叶惠美', artist: '周杰伦', songCount: 11, duration: 3000, year: 2003, coverArt: 'al1' }],
    artist: [{ id: 'ar1', name: '周杰伦', albumCount: 15, coverArt: 'ar-ar1' }]
  } } };
  const out = api.parseSubsonicSearch(json, 'nav', 'http://n', 'u=a&t=b');
  // Order is artists, albums, then songs.
  assert.deepEqual(out.map(x => x.id), ['ar1', 'al1', 's1']);
  const artist = out[0];
  assert.equal(artist.kind, Kinds.ARTIST);
  assert.equal(artist.subtitle, '15 张专辑');
  // Artist artwork is fetched through getCoverArt, never the bare coverArt id.
  assert.equal(artist.poster, 'http://n/rest/getCoverArt?id=ar-ar1&size=500&u=a&t=b');
  const album = out[1];
  assert.equal(album.kind, Kinds.ALBUM);
  assert.equal(album.transcodable, false);
  const song = out[2];
  assert.equal(song.kind, Kinds.SONG);
  assert.equal(song.subtitle, '周杰伦 · 叶惠美');
  assert.equal(song.durationMs, 269000);
  assert.equal(song.index, 3);
  assert.equal(song.poster, 'http://n/rest/getCoverArt?id=ar-s1&size=500&u=a&t=b');
  assert.equal(song.fileName, 'Jay/叶惠美/03.flac');
  assert.equal(song.tag, 'flac');
  assert.equal(api.parseSubsonicSearch({}, 'nav', 'http://n', 'q').length, 0);
});

test('Subsonic getArtists builds artist cover URLs (and falls back to artistImageUrl)', () => {
  const indexes = [{ name: 'A', artist: [
    { id: 'ar1', name: '周杰伦', albumCount: 15, coverArt: 'ar-ar1' },
    { id: 'ar2', name: '无图艺人', albumCount: 3 },
    { id: 'ar3', name: '外链艺人', albumCount: 1, artistImageUrl: 'https://img.example.com/a.jpg' }
  ] }];
  const out = api.parseSubsonicArtists(indexes, 'nav', 'http://n', 'u=a&t=b');
  assert.equal(out.length, 3);
  assert.equal(out[0].kind, Kinds.ARTIST);
  assert.equal(out[0].poster, 'http://n/rest/getCoverArt?id=ar-ar1&size=500&u=a&t=b');
  assert.equal(out[1].poster, '');
  assert.equal(out[2].poster, 'https://img.example.com/a.jpg');
});

test('Subsonic artist cover fallback uses the first album cover from getArtist', () => {
  const withAlbum = { 'subsonic-response': { status: 'ok', artist: { id: 'ar2', name: '无图艺人', album: [
    { id: 'al9', name: '无封面专辑', artist: '无图艺人', songCount: 1 },
    { id: 'al10', name: '有封面专辑', artist: '无图艺人', songCount: 8, coverArt: 'al10' }
  ] } } };
  // The first album always yields a getCoverArt URL (albums fall back to their own id as
  // the coverArt id, which Navidrome / Subsonic accepts).
  assert.equal(api.parseSubsonicArtistCover(withAlbum, 'nav', 'http://n', 'u=a&t=b'),
    'http://n/rest/getCoverArt?id=al9&size=500&u=a&t=b');
  // No artist / no albums yield '' so the placeholder stays.
  assert.equal(api.parseSubsonicArtistCover({}, 'nav', 'http://n', 'q'), '');
  assert.equal(api.parseSubsonicArtistCover({ 'subsonic-response': { status: 'ok', artist: { id: 'ar3', album: [] } } },
    'nav', 'http://n', 'q'), '');
  assert.equal(api.parseSubsonicArtistCover({ 'subsonic-response': { status: 'ok', artist: { id: 'ar4', album: [
    { id: 'al11', name: '无封面', artist: 'x', songCount: 2 }
  ] } } }, 'nav', 'http://n', 'q'), 'http://n/rest/getCoverArt?id=al11&size=500&q');
});

test('Subsonic lyrics: structured, plain and LRC fallback', () => {
  const structured = { 'subsonic-response': { status: 'ok', lyricsList: { structuredLyrics: [
    { synced: false, line: [{ value: '同步前先跳过' }] },
    { synced: true, line: [{ start: 1000, value: 'line one' }, { start: 5000, value: 'line two' }, { value: ' ' }] }
  ] } } };
  assert.deepEqual(api.parseSubsonicStructuredLyrics(structured), [
    { timeMs: 1000, text: 'line one' }, { timeMs: 5000, text: 'line two' }
  ]);
  const unsynced = { 'subsonic-response': { lyricsList: { structuredLyrics: [{ synced: false, line: [{ start: 10, value: 'a' }] }] } } };
  assert.deepEqual(api.parseSubsonicStructuredLyrics(unsynced), [{ timeMs: -1, text: 'a' }]);
  assert.deepEqual(api.parseSubsonicStructuredLyrics(null), []);

  const plain = api.parseSubsonicPlainLyrics({ 'subsonic-response': { lyrics: '[00:01.00]hello\n[00:02.50]world' } });
  assert.deepEqual(plain, [{ timeMs: 1000, text: 'hello' }, { timeMs: 2500, text: 'world' }]);
  const viaList = api.parseSubsonicPlainLyrics({ 'subsonic-response': { lyricsList: { lyrics: [{ value: 'line A\nline B' }] } } });
  assert.deepEqual(viaList, [{ timeMs: -1, text: 'line A' }, { timeMs: -1, text: 'line B' }]);
  assert.deepEqual(api.parseSubsonicPlainLyrics({ 'subsonic-response': {} }), []);
});

// ------------------------------------------------------------------ Local files

test('local file helpers', () => {
  assert.equal(api.localUriTail('file://docs/storage/Users/currentUser/Download/%E7%94%B5%E5%BD%B1.mp4'), '电影.mp4');
  assert.equal(api.localUriTail('a/b/c.flac?x=1#y'), 'c.flac');
  assert.equal(api.titleFromFileName('My_Movie_2020.mkv'), 'My Movie 2020');
  assert.equal(api.titleFromFileName('  '), '未命名媒体');
  assert.equal(api.guessKindFromName('song.FLAC'), Kinds.SONG);
  assert.equal(api.guessKindFromName('track.mka'), Kinds.SONG);
  assert.equal(api.guessKindFromName('movie.mp4'), Kinds.VIDEO);
  assert.equal(api.guessKindFromName('noext'), Kinds.VIDEO);
  assert.equal(api.yearOf('2019-03-01'), '2019');
  assert.equal(api.yearOf(''), '');
  assert.equal(api.joinParts(['a', ' ', 'b'], ' · '), 'a · b');
});
