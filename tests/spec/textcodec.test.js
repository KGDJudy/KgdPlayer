'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const crypto = require('node:crypto');

const base = process.env.KGD_JS_DIR;
const codec = require(path.join(base, 'core/TextCodec.js'));
const lrc = require(path.join(base, 'core/Lrc.js'));
const types = require(path.join(base, 'model/Types.js'));

function nodeMd5(s) { return crypto.createHash('md5').update(s, 'utf8').digest('hex'); }
function nodeSha256(s) { return crypto.createHash('sha256').update(s, 'utf8').digest('hex'); }

test('md5Hex matches standard test vectors', () => {
  assert.equal(codec.md5Hex(''), 'd41d8cd98f00b204e9800998ecf8427e');
  assert.equal(codec.md5Hex('a'), '0cc175b9c0f1b6a831c399e269772661');
  assert.equal(codec.md5Hex('abc'), '900150983cd24fb0d6963f7d28e17f72');
  assert.equal(codec.md5Hex('message digest'), 'f96b697d7cb7938d525a2f31aaf161d0');
  assert.equal(codec.md5Hex('abcdefghijklmnopqrstuvwxyz'), 'c3fcd3d76192e4007dfb496cca67e13b');
  assert.equal(codec.md5Hex('12345678901234567890123456789012345678901234567890123456789012345678901234567890'),
    '57edf4a22be3c955ac49da2e2107b67a');
});

test('md5Hex handles multi-block and multi-byte UTF-8 like Node crypto', () => {
  const samples = [
    'The quick brown fox jumps over the lazy dog',
    'x'.repeat(55), 'x'.repeat(56), 'x'.repeat(57), 'x'.repeat(64), 'x'.repeat(119),
    '你好，世界', 'KgdPlayer 影音播放器 🎬🎵', 'café naïve', 'a'.repeat(1000)
  ];
  for (const s of samples) {
    assert.equal(codec.md5Hex(s), nodeMd5(s), 'md5 mismatch for ' + JSON.stringify(s.slice(0, 24)));
  }
});

test('sha256Hex matches standard test vectors and Node crypto', () => {
  assert.equal(codec.sha256Hex(''), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
  assert.equal(codec.sha256Hex('abc'), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  assert.equal(codec.sha256Hex('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq'),
    '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1');
  const samples = ['x'.repeat(55), 'x'.repeat(56), 'x'.repeat(64), 'x'.repeat(65), '你好', '影音 🎬', 'y'.repeat(500)];
  for (const s of samples) {
    assert.equal(codec.sha256Hex(s), nodeSha256(s));
  }
});

test('utf8Bytes encodes ASCII and multi-byte characters', () => {
  assert.deepEqual(codec.utf8Bytes('A'), [65]);
  assert.deepEqual(codec.utf8Bytes('é'), [0xc3, 0xa9]);
  assert.deepEqual(codec.utf8Bytes('中'), [0xe4, 0xb8, 0xad]);
  // U+1F3AC (clapper board) = F0 9F 8E AC
  assert.deepEqual(codec.utf8Bytes('🎬'), [0xf0, 0x9f, 0x8e, 0xac]);
  assert.equal(codec.hexOfString('abc'), '616263');
});

test('sortedQueryForSign sorts keys without URL-encoding', () => {
  assert.equal(codec.sortedQueryForSign({ b: '2', a: '1', c: 'x y' }), 'a=1&b=2&c=x y');
  assert.equal(codec.sortedQueryForSign({}), '');
});

test('buildTemplateUrl replaces placeholders and URL-encodes values', () => {
  const url = codec.buildTemplateUrl('https://api.example.com/cover?title={title}&artist={artist}&album={album}&id={id}', {
    title: '晴天 & 雨天', artist: '周杰伦', album: '叶惠美', id: 'a/b?c=1'
  });
  assert.equal(url, 'https://api.example.com/cover?title=' + encodeURIComponent('晴天 & 雨天') +
    '&artist=' + encodeURIComponent('周杰伦') + '&album=' + encodeURIComponent('叶惠美') +
    '&id=' + encodeURIComponent('a/b?c=1'));
  // Unknown placeholders are left untouched; repeated placeholders all replaced.
  assert.equal(codec.buildTemplateUrl('{x}/{x}/{missing}', { x: 'a b' }), 'a%20b/a%20b/{missing}');
});

test('string helpers', () => {
  assert.equal(codec.stripTrailingSlash('http://h:8096///'), 'http://h:8096');
  assert.equal(codec.stripTrailingSlash(''), '');
  assert.equal(codec.safeDecode('a%20b'), 'a b');
  assert.equal(codec.safeDecode('%E0%A4%A'), '%E0%A4%A');
  assert.equal(codec.baseName('http://h/Items/1/Images/Primary?x=1#frag'), 'Primary');
  assert.equal(codec.baseName('/storage/emulated/0/Download/%E6%B5%8B%E8%AF%95.mp4'), '测试.mp4');
});

test('parseLrc: synced lyrics with metadata, offset, multiple timestamps and sorting', () => {
  const raw = [
    '[ti:晴天]', '[ar:周杰伦]', '[al:叶惠美]', '[by:someone]', '[offset:500]',
    '[00:30.00]第二句', '[00:05.50][00:40.00]第一句', '[00:20.25] 中间句 <00:21.00>续 ',
    '[00:10.00]', ''
  ].join('\r\n');
  const p = lrc.parseLrc(raw);
  assert.equal(p.synced, true);
  assert.equal(p.title, '晴天');
  assert.equal(p.artist, '周杰伦');
  assert.equal(p.offsetMs, 500);
  assert.deepEqual(p.lines.map(l => l.text), ['第一句', '中间句 续', '第二句', '第一句']);
  assert.deepEqual(p.lines.map(l => l.timeMs), [5000, 19750, 29500, 39500]);
  assert.equal(lrc.hasSyncedLyrics(p.lines), true);
  assert.equal(lrc.lyricIndexAt(p.lines, 0), -1);
  assert.equal(lrc.lyricIndexAt(p.lines, 4999), -1);
  assert.equal(lrc.lyricIndexAt(p.lines, 5000), 0);
  assert.equal(lrc.lyricIndexAt(p.lines, 30000), 2);
  assert.equal(lrc.lyricIndexAt(p.lines, 999999), 3);
  assert.equal(lrc.lyricText(p.lines), '第一句\n中间句 续\n第二句\n第一句');
});

test('parseLrc: plain lyrics, empty input, negative offset clamping', () => {
  const plain = lrc.parseLrc('第一行\n\n第二行\n第三行');
  assert.equal(plain.synced, false);
  assert.deepEqual(plain.lines.map(l => l.timeMs), [-1, -1, -1]);
  assert.deepEqual(plain.lines.map(l => l.text), ['第一行', '第二行', '第三行']);
  assert.equal(lrc.hasSyncedLyrics(plain.lines), false);
  assert.equal(lrc.lyricIndexAt(plain.lines, 1000), -1);

  const empty = lrc.parseLrc('');
  assert.equal(empty.lines.length, 0);
  assert.equal(empty.synced, false);
  assert.equal(lrc.lyricIndexAt([], 0), -1);

  // offset is subtracted: a negative offset moves lines later, a positive one earlier (clamped at 0).
  const neg = lrc.parseLrc('[offset:-10000]\n[00:03.00]早');
  assert.equal(neg.lines[0].timeMs, 13000);
  const early = lrc.parseLrc('[offset:10000]\n[00:03.00]早');
  assert.equal(early.lines[0].timeMs, 0);
});

test('format helpers and URL normalisation', () => {
  assert.equal(types.formatTime(0), '0:00');
  assert.equal(types.formatTime(-5), '0:00');
  assert.equal(types.formatTime(65000), '1:05');
  assert.equal(types.formatTime(3661000), '1:01:01');
  assert.equal(types.formatRuntime(59999), '1 分钟');
  assert.equal(types.formatRuntime(3600000), '1 小时');
  assert.equal(types.formatRuntime(5400000), '1 小时 30 分钟');
  assert.equal(types.formatBitrate(0), '');
  assert.equal(types.formatBitrate(128000), '128 Kbps');
  assert.equal(types.formatBitrate(5200000), '5.2 Mbps');
  assert.equal(types.normalizeBaseUrl(' 192.168.1.10:8096/ '), 'http://192.168.1.10:8096');
  assert.equal(types.normalizeBaseUrl('https://a.example.com///'), 'https://a.example.com');
  assert.equal(types.joinUrl('http://h:8096/', '/Items/1'), 'http://h:8096/Items/1');
  assert.equal(types.joinUrl('http://h:8096', 'Items'), 'http://h:8096/Items');
  assert.equal(types.joinUrl('http://h', 'https://x/y'), 'https://x/y');
  assert.equal(types.withQuery('http://h/a?x=1', { b: '2', a: 'x y' }), 'http://h/a?x=1&b=2&a=x%20y');
  assert.equal(types.withQuery('http://h/a', {}), 'http://h/a');
});

test('source kinds registry maps every kind to a provider', () => {
  assert.equal(types.SOURCE_KIND_LIST.length, 8);
  assert.equal(types.providerOfKind(types.SourceKinds.EMBY), types.Providers.EMBY);
  assert.equal(types.providerOfKind(types.SourceKinds.PLEX), types.Providers.PLEX);
  assert.equal(types.providerOfKind(types.SourceKinds.NAVIDROME), types.Providers.SUBONIC);
  assert.equal(types.providerOfKind(types.SourceKinds.FNOS), types.Providers.FNOS);
  for (const k of [types.SourceKinds.KINOFLOW, types.SourceKinds.EXTREME, types.SourceKinds.UGREEN]) {
    assert.equal(types.providerOfKind(k), types.Providers.EMBY, k + ' should reuse Emby adapter');
  }
  assert.equal(types.kindInfo('unknown').kind, types.SourceKinds.EMBY);
  assert.equal(types.isAudioKind(types.Kinds.SONG), true);
  assert.equal(types.isAudioKind(types.Kinds.MOVIE), false);
  assert.equal(types.isPlayableKind(types.Kinds.EPISODE), true);
  assert.equal(types.isPlayableKind(types.Kinds.LIBRARY), false);
});

test('settings normalisation clamps and fills defaults', () => {
  const def = types.createDefaultSettings();
  assert.equal(def.preferHdr, false);
  assert.equal(types.normalizeSettings({ preferHdr: true }).preferHdr, false, 'legacy HDR-preference migrates to off');
  assert.equal(def.bufferSeconds, 20);
  assert.equal(types.normalizeSettings(null).bufferSeconds, 20);
  const clampedLow = types.normalizeSettings(Object.assign({}, def, { bufferSeconds: 1 }));
  assert.equal(clampedLow.bufferSeconds, 5);
  const clampedHigh = types.normalizeSettings(Object.assign({}, def, { bufferSeconds: 9999 }));
  assert.equal(clampedHigh.bufferSeconds, 120);
  const filled = types.normalizeSettings({ preferHdr: false });
  assert.equal(filled.preferHdr, false);
  assert.equal(filled.customApiHeader, 'X-API-Key');
  assert.equal(filled.showDebugInfo, true);
  // Second-iteration settings default cleanly for first-version persisted data.
  assert.equal(def.desktopLyrics, false);
  assert.equal(def.playMode, types.PlayModes.SEQUENTIAL);
  assert.equal(filled.desktopLyrics, false);
  assert.equal(filled.playMode, types.PlayModes.SEQUENTIAL);
  const kept = types.normalizeSettings(Object.assign({}, def, { desktopLyrics: true, playMode: types.PlayModes.SHUFFLE }));
  assert.equal(kept.desktopLyrics, true);
  assert.equal(kept.playMode, types.PlayModes.SHUFFLE);
  const badMode = types.normalizeSettings(Object.assign({}, def, { playMode: 'not-a-mode' }));
  assert.equal(badMode.playMode, types.PlayModes.SEQUENTIAL);
});

test('play modes normalise, label and cycle in order', () => {
  assert.deepEqual(types.PLAY_MODE_LIST, [
    types.PlayModes.SEQUENTIAL, types.PlayModes.REPEAT_ALL,
    types.PlayModes.REPEAT_ONE, types.PlayModes.SHUFFLE
  ]);
  assert.equal(types.normalizePlayMode(undefined), types.PlayModes.SEQUENTIAL);
  assert.equal(types.normalizePlayMode('bogus'), types.PlayModes.SEQUENTIAL);
  assert.equal(types.normalizePlayMode(types.PlayModes.REPEAT_ONE), types.PlayModes.REPEAT_ONE);
  assert.equal(types.playModeLabel(types.PlayModes.SEQUENTIAL), '顺序播放');
  assert.equal(types.playModeLabel(types.PlayModes.REPEAT_ALL), '全部循环');
  assert.equal(types.playModeLabel(types.PlayModes.REPEAT_ONE), '单曲循环');
  assert.equal(types.playModeLabel(types.PlayModes.SHUFFLE), '随机播放');
  assert.equal(types.playModeGlyph(types.PlayModes.SHUFFLE).length > 0, true);
  let mode = types.PlayModes.SEQUENTIAL;
  const seen = [];
  for (let i = 0; i < 4; i++) {
    mode = types.nextPlayMode(mode);
    seen.push(mode);
  }
  assert.deepEqual(seen, [
    types.PlayModes.REPEAT_ALL, types.PlayModes.REPEAT_ONE,
    types.PlayModes.SHUFFLE, types.PlayModes.SEQUENTIAL
  ]);
  assert.equal(types.nextPlayMode('bogus'), types.PlayModes.REPEAT_ALL);
});

test('nextQueueIndex covers sequential, repeat and shuffle queue rules', () => {
  const P = types.PlayModes;
  assert.equal(types.nextQueueIndex(P.SEQUENTIAL, 0, 0), -1);
  assert.equal(types.nextQueueIndex(P.SEQUENTIAL, -1, 3), 0);
  assert.equal(types.nextQueueIndex(P.SEQUENTIAL, 0, 3), 1);
  assert.equal(types.nextQueueIndex(P.SEQUENTIAL, 2, 3), -1);
  assert.equal(types.nextQueueIndex(P.REPEAT_ALL, 2, 3), 0);
  assert.equal(types.nextQueueIndex(P.REPEAT_ONE, 1, 3), 2);
  assert.equal(types.nextQueueIndex(P.REPEAT_ONE, 2, 3), 0);
  assert.equal(types.nextQueueIndex(P.SHUFFLE, 0, 1, 0.5), 0);
  // Shuffle never picks the current track and maps randomValue across the remaining tracks.
  assert.equal(types.nextQueueIndex(P.SHUFFLE, 1, 4, 0), 0);
  assert.equal(types.nextQueueIndex(P.SHUFFLE, 1, 4, 0.5), 2);
  assert.equal(types.nextQueueIndex(P.SHUFFLE, 1, 4, 0.999), 3);
  assert.equal(types.nextQueueIndex(P.SHUFFLE, 2, 4, 0.5), 1);
  assert.equal(types.nextQueueIndex(P.SHUFFLE, 2, 4, 0.8), 3);
});

test('prevQueueIndex wraps for repeat and shuffle but stops at the first track sequentially', () => {
  const P = types.PlayModes;
  assert.equal(types.prevQueueIndex(P.SEQUENTIAL, 0, 0), -1);
  assert.equal(types.prevQueueIndex(P.SEQUENTIAL, 0, 4), -1);
  assert.equal(types.prevQueueIndex(P.SEQUENTIAL, 2, 4), 1);
  assert.equal(types.prevQueueIndex(P.REPEAT_ALL, 0, 4), 3);
  assert.equal(types.prevQueueIndex(P.REPEAT_ONE, 0, 4), 3);
  assert.equal(types.prevQueueIndex(P.SHUFFLE, 0, 4), 3);
  assert.equal(types.prevQueueIndex(P.REPEAT_ALL, 2, 4), 1);
  assert.equal(types.prevQueueIndex(P.REPEAT_ALL, 99, 4), 3);
});

test('tolerant JSON helpers and cleanText', () => {
  const obj = { s: 'hi', n: 42, ns: '12.5', t: true, ts: 'true', b: false, arr: ['x', 'y'], o: { a: 1 }, nil: null };
  assert.equal(types.strOf(obj, 's'), 'hi');
  assert.equal(types.strOf(obj, 'n'), '42');
  assert.equal(types.strOf(obj, 'missing', 'd'), 'd');
  assert.equal(types.numOf(obj, 'n'), 42);
  assert.equal(types.numOf(obj, 'ns'), 12.5);
  assert.equal(types.numOf(obj, 'bad', 7), 7);
  assert.equal(types.boolOf(obj, 't'), true);
  assert.equal(types.boolOf(obj, 'b', true), false);
  assert.equal(types.arrOf(obj, 'arr').length, 2);
  assert.equal(types.arrOf(obj, 'missing').length, 0);
  assert.equal(types.objOf(obj, 'o').a, 1);
  assert.equal(types.objOf(obj, 'arr'), null);
  assert.equal(types.asRecord(null), null);
  assert.equal(types.asRecord(obj), obj);
  assert.equal(types.cleanText('  a\nb\rc  ', 100), 'a b c');
  assert.equal(types.cleanText('x'.repeat(50), 10), 'x'.repeat(10) + '…');
});

test('float opacity setting defaults to 50% and clamps legacy / invalid values', () => {
  const def = types.createDefaultSettings();
  assert.equal(def.floatOpacity, 0.5);
  const old = types.normalizeSettings({ preferHdr: false });
  assert.equal(old.floatOpacity, 0.5, 'settings saved before 1.0.2 load as 50%');
  const kept = types.normalizeSettings(Object.assign({}, def, { floatOpacity: 0.75 }));
  assert.equal(kept.floatOpacity, 0.75);
  const low = types.normalizeSettings(Object.assign({}, def, { floatOpacity: 0.01 }));
  assert.equal(low.floatOpacity, 0.2);
  const high = types.normalizeSettings(Object.assign({}, def, { floatOpacity: 9 }));
  assert.equal(high.floatOpacity, 1.0);
  const nan = types.normalizeSettings(Object.assign({}, def, { floatOpacity: NaN }));
  assert.equal(nan.floatOpacity, 0.5);
  assert.equal(types.normalizeFloatOpacity(undefined), 0.5);
  assert.equal(types.normalizeFloatOpacity(-0.5), 0.5);
  assert.equal(types.normalizeFloatOpacity(0.6), 0.6);
});
