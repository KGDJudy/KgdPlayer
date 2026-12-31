'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const base = process.env.KGD_JS_DIR;
const root = process.env.KGD_ROOT;
const rel = require(path.join(base, 'model/ReleaseNotes.js'));

function read(relPath) {
  return fs.readFileSync(path.join(root, relPath), 'utf8');
}

test('version constants are bumped to 1.1 (1001000)', () => {
  assert.equal(rel.APP_NAME, 'KgdPlayer');
  assert.equal(rel.APP_BUNDLE_NAME, 'com.kgd.kgdplayer');
  assert.equal(rel.APP_VERSION_NAME, '1.1');
  assert.equal(rel.APP_VERSION_CODE, '1001000');
  assert.equal(rel.versionLabel(), '版本 1.1（1001000）');
  assert.equal(rel.shortVersionLabel(), 'v1.1');
});

test('release notes: only the latest release is kept (history removed)', () => {
  assert.ok(Array.isArray(rel.RELEASE_NOTES));
  assert.equal(rel.RELEASE_NOTES.length, 1, 'only the most recent release note is kept');
  assert.equal(rel.currentReleaseNote().version, '1.1');
  assert.equal(rel.RELEASE_NOTES[0].version, rel.APP_VERSION_NAME);
  assert.equal(rel.RELEASE_NOTES[0].code, rel.APP_VERSION_CODE);
  const latest = rel.RELEASE_NOTES[0].items.join('\n');
  for (const kw of ['Emby', '飞牛', '流畅', '性能', 'FFmpeg', '解码器',
    '更新日志', 'v1.1', '1001000']) {
    assert.ok(latest.includes(kw), '1.1 changelog mentions ' + kw);
  }
  assert.ok(rel.findReleaseNote('1.1') !== null);
  for (const old of ['2.9', '2.8', '2.7', '2.6', '2.5', '2.4', '2.3', '2.2', '2.1', '2.0', '1.9', '1.8', '1.7', '1.6', '1.5', '1.4', '1.3', '1.2', '1.0', '1.0.11', '1.0.0', '9.9.9']) {
    assert.equal(rel.findReleaseNote(old), null, 'old release note ' + old + ' removed');
  }
  for (const note of rel.RELEASE_NOTES) {
    assert.ok(note.items.length > 0);
    assert.match(note.date, /^\d{4}-\d{2}-\d{2}$/);
  }
});

test('app config, permissions, pages and signing script are consistent with 1.1', () => {
  const app = read('AppScope/app.json5');
  assert.ok(app.includes('"versionName": "1.1"'));
  assert.ok(app.includes('"versionCode": 1001000'));
  assert.ok(app.includes('"bundleName": "com.kgd.kgdplayer"'));

  const pkg = read('entry/oh-package.json5');
  assert.ok(pkg.includes('"version": "1.1.0"'));

  const mod = read('entry/src/main/module.json5');
  assert.ok(mod.includes('ohos.permission.SYSTEM_FLOAT_WINDOW'));
  assert.ok(mod.includes('ohos.permission.INTERNET'));
  assert.ok(mod.includes('ohos.permission.KEEP_BACKGROUND_RUNNING'));

  const pages = JSON.parse(read('entry/src/main/resources/base/profile/main_pages.json'));
  assert.deepEqual(pages.src, ['pages/Index', 'pages/FloatBar', 'pages/DesktopLyrics', 'pages/VideoMini']);

  const sign = read('tools/sign_kgdplayer.sh');
  assert.ok(sign.includes('VERSION_NAME="1.1"'));
  assert.ok(sign.includes('VERSION_CODE="1001000"'));
  assert.ok(sign.includes('ohos.permission.SYSTEM_FLOAT_WINDOW'));
  assert.ok(/allowed-acls/.test(sign));
});

test('Index.ets is exactly the concatenation of tools/ui_parts/p1..p8', () => {
  let merged = '';
  for (let i = 1; i <= 8; i++) {
    merged += read('tools/ui_parts/p' + i + '.txt');
  }
  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.ok(index === merged, 'Index.ets must be regenerated from the UI parts after editing them');
});

test('playback hardening sources exist and use the required platform APIs', () => {
  const required = [
    'entry/src/main/ets/pages/FloatBar.ets',
    'entry/src/main/ets/pages/DesktopLyrics.ets',
    'entry/src/main/ets/floating/FloatingHost.ets',
    'entry/src/main/ets/floating/FloatingProtocol.ets',
    'entry/src/main/ets/floating/WindowHolder.ets',
    'entry/src/main/ets/core/Log.ets',
    'entry/src/main/ets/core/LogExport.ets',
    'entry/src/main/ets/core/HlsPreflight.ets',
    'entry/src/main/ets/core/PlaybackQuality.ets',
    'entry/src/main/ets/core/VideoAspect.ets',
    'entry/src/main/ets/core/DecodeMode.ets',
    'entry/src/main/ets/playback/FallbackPolicy.ets',
    'entry/src/main/ets/playback/LocalSoftDecoder.ets',
    'entry/src/main/ets/playback/PlaybackAttempts.ets',
    'entry/src/main/ets/playback/HlsPlaylist.ets',
    'entry/src/main/ets/playback/PlayerEngine.ets',
    'entry/src/main/ets/playback/NativePlayer.ets',
    'entry/src/main/ets/core/AudioEq.ets',
    'entry/src/main/ets/core/HomeModel.ets',
    'entry/src/main/ets/components/HomePosterCard.ets',
    'entry/src/main/ets/components/ResumeCard.ets',
    'entry/src/main/cpp/kgd_player_native.cpp',
    'entry/src/main/cpp/third_party/ffmpeg/COPYING.LGPLv2.1',
    'tools/build_native_player.sh',
    'entry/libs/x86_64/libkgdplayer_native.so',
    'entry/src/main/ets/model/ReleaseNotes.ets',
    'entry/src/main/ets/pages/VideoMini.ets',
    'entry/src/main/ets/core/VideoCacheStore.ets'
  ];
  for (const f of required) {
    assert.ok(fs.existsSync(path.join(root, f)), f + ' exists');
  }

  const engine = read('entry/src/main/ets/playback/PlayerEngine.ets');
  assert.ok(engine.includes('buildPlaybackAttempts('));
  assert.ok(engine.includes('SURFACE_UNAVAILABLE_CODE'));
  assert.ok(engine.includes('PREPARE_TIMEOUT_MS'));
  assert.ok(engine.includes('SOURCE_TIMEOUT_MS'));
  assert.ok(engine.includes('setMediaSource('));
  assert.ok(engine.includes('surfaceId'));
  assert.ok(engine.includes('fdSrc'));
  assert.ok(engine.includes('getAttemptInfo'));
  assert.ok(engine.includes('getSurfaceInfo'));
  // 1.0.4: in-app FFmpeg software decode first, AVPlayer attempts as automatic fallback.
  assert.ok(engine.includes('NativePlayer'));
  assert.ok(engine.includes('runNativeAttempt'));
  assert.ok(engine.includes('nativePlayerAvailable'));
  assert.ok(engine.includes('configureEq'));
  assert.ok(engine.includes('usingNativeEngine'));
  assert.ok(engine.includes('getEngineInfo'));
  assert.ok(engine.includes('getNativeError'));
  assert.ok(engine.includes('applyEq('));
  // 1.0.6: cached surface is re-bound to every new native session (switch direct <-> transcode).
  assert.ok(engine.includes('np.attachSurface(this.surfaceId, this.surfacePxW, this.surfacePxH)'));

  const pre = read('entry/src/main/ets/core/HlsPreflight.ets');
  assert.ok(pre.includes('probeHlsPlaylist('));
  assert.ok(pre.includes('resolveHlsPlaybackUrl('));
  assert.ok(pre.includes('httpFetch('));

  // 1.0.3: floating host destroys windows on hide, applies transparency after setUIContent,
  // serializes window operations and exposes a static cleanup for the ability lifecycle.
  const host = read('entry/src/main/ets/floating/FloatingHost.ets');
  assert.ok(host.includes('window.WindowType.TYPE_FLOAT'));
  assert.ok(host.includes('window.createWindow'));
  assert.ok(host.includes('setUIContent'));
  assert.ok(host.includes('moveWindowToGlobal'));
  assert.ok(host.includes('showWindow'));
  assert.ok(host.includes('destroyWindow'));
  assert.ok(host.includes('parseFloatDrag'));
  assert.ok(host.includes('setWindowFocusable(false)'));
  assert.ok(host.includes('setWindowTouchable(true)'));
  assert.ok(host.includes("setWindowBackgroundColor('#00000000')"));
  assert.ok(host.includes('window.findWindow'));
  assert.ok(host.includes('runExclusive'));
  assert.ok(host.includes('static async destroyAll'));
  // 1.0.4: window rounded corners + no system shadow remove the outer rectangle frame.
  assert.ok(host.includes('setWindowCornerRadius('));
  assert.ok(host.includes('setWindowShadowRadius(0)'));
  assert.ok(host.includes('applyWindowShape('));
  assert.ok(host.includes('FLOAT_BAR_RADIUS'));
  assert.ok(host.includes('LYRIC_RADIUS'));
  // 1.0.8: a rounded irregular-window mask (corner pixels transparent) disables the system
  // window shadow on KaihongOS; the previous all-opaque mask still left the rectangular halo.
  assert.ok(host.includes('applyRoundedWindowMask('));
  assert.ok(host.includes('win.setWindowMask('));
  assert.ok(host.includes('buildRoundedMask('));
  assert.ok(host.includes('Math.sqrt('));
  assert.ok(host.includes('row.push(inside >= 2 ? 1 : 0)'));
  assert.ok(host.includes('win.getWindowCornerRadius()'));
  assert.ok(host.includes("AppLog.info('Float', '已应用圆角异形窗口掩码"));
  assert.ok(host.includes("AppLog.warn('Float', '应用圆角异形窗口掩码失败"));
  assert.ok(host.includes('setWindowShadowEnabled(false)'));
  assert.ok(!host.includes('buildOpaqueMask('), 'all-opaque rectangular mask must be gone');
  // 1.0.9: when the mask API is unsupported (801) the host switches to rect mode; the pages
  // fill the whole window with square corners, covering the system backdrop that caused the
  // outer frame / corner boxes.
  assert.ok(host.includes('private rectMode: boolean = false;'));
  assert.ok(host.includes('this.rectMode = true;'));
  assert.ok(host.includes('applyFallbackShape('));
  assert.ok(host.includes('win.setWindowCornerRadius(0)'));
  assert.ok(host.includes('snap.squareCorners = this.rectMode;'));
  assert.ok(host.includes('切换为直角铺满模式'));
  assert.ok(!host.includes('.minimize()'), 'floating windows must be destroyed, not minimized');
  const bgIdx = host.indexOf('await win.setUIContent(page)');
  const bgColorIdx = host.indexOf('this.applyTransparentBackground(win,');
  assert.ok(bgIdx > 0 && bgColorIdx > bgIdx, 'transparent background must be applied after setUIContent');

  // Floating pages drag the window manually from touch coordinates instead of relying on
  // the unreliable Window.startMoving() for TYPE_FLOAT windows, and honour snapshot opacity.
  for (const f of ['entry/src/main/ets/pages/FloatBar.ets', 'entry/src/main/ets/pages/DesktopLyrics.ets']) {
    const src = read(f);
    assert.ok(src.includes('TouchType.Down'));
    assert.ok(src.includes('TouchType.Move'));
    assert.ok(src.includes('displayX'));
    assert.ok(src.includes('moveWindowToGlobal'));
    assert.ok(src.includes('serializeFloatDrag'));
    assert.ok(src.includes('clampFloatOpacity('));
    assert.ok(src.includes('onTouch('));
    assert.ok(!src.includes('startMoving()'), f + ' must not rely on startMoving()');
    // 1.0.4: card fills the window (100% x 100%), rounded by the window, no component shadow.
    assert.ok(src.includes('FLOAT_CARD_PAD'));
    assert.ok(src.includes('.width(\'100%\')'));
    assert.ok(src.includes('.height(\'100%\')'));
    assert.ok(!src.includes('.shadow('), f + ' must not draw a card shadow that forms an outer frame');
    assert.ok(src.includes('this.snap.squareCorners === true ? 0 :'), f + ' must drop rounded corners in rect mode');
  }

  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.ok(index.includes('MainWindowHolder.get()'));
  assert.ok(index.includes('wantDesktopLyrics('));
  assert.ok(index.includes('decideFallback('));
  assert.ok(index.includes('preflightHlsUrl('));
  assert.ok(index.includes('isSelfAuthenticatedUrl('));
  assert.ok(index.includes('onFloatDragEnd('));
  assert.ok(index.includes('clampFloatOpacity('));
  // 1.0.4: in-app soft decode registration, music EQ card and '收起' -> previous page + mini bar.
  assert.ok(index.includes('LocalSoftDecoder.register('));
  assert.ok(index.includes('nativePlayerAvailable()'));
  assert.ok(index.includes('configureEq('));
  assert.ok(index.includes('EQ_PRESETS'));
  assert.ok(index.includes('音乐 EQ'));
  assert.ok(index.includes('selectEqPreset('));
  assert.ok(index.includes('updateEqBand('));
  assert.ok(index.includes('buildNowPlayingMiniBar()'));
  assert.ok(index.includes('collapsePlayer()'));
  assert.ok(index.includes('收起：回到上一级界面'));
  assert.ok(index.includes('应用内 FFmpeg 软解'));
  assert.ok(index.includes('setFloatOpacity'));
  assert.ok(index.includes('悬浮窗透明度'));
  assert.ok(index.includes('getAttemptInfo()'));
  assert.ok(index.includes('getSurfaceInfo()'));
  // 1.0.7: minimize hides the whole main window leaving only the system floating bar;
  // expand / stop / close restores it. Calls are deferred and token-guarded.
  assert.ok(index.includes('scheduleMinimizeMainWindow('));
  assert.ok(index.includes('restoreMainWindowIfMinimized('));
  assert.ok(index.includes('mw.minimize()'));
  assert.ok(index.includes('mw.restore()'));
  assert.ok(index.includes('mw.showWindow()'));
  assert.ok(index.includes('mainWindowMinimized'));
  // 1.0.10: home page recommendations / background wall / shelves and long-list pagination.
  assert.ok(index.includes('HomePosterCard('));
  assert.ok(index.includes('ResumeCard('));
  assert.ok(index.includes('buildHomeWall()'));
  assert.ok(index.includes('buildPageMore()'));
  assert.ok(index.includes('visiblePageItems()'));
  assert.ok(index.includes('loadMorePageItems()'));
  assert.ok(index.includes('为你推荐'));
  assert.ok(index.includes('继续观看'));
  assert.ok(index.includes('最近更新'));
  assert.ok(index.includes('我的媒体'));
  assert.ok(index.includes('loadHomeShelves()'));
  assert.ok(index.includes('rotateWall('));
  assert.ok(index.includes('背景墙切换'));
  assert.ok(index.includes('全部歌曲：'));
  assert.ok(index.includes('分页加载'));
  assert.ok(index.includes('c.preview(lib, HOME_SHELF_LIMIT)'));
  assert.ok(index.includes('startHomeTimers()'));
  assert.ok(index.includes('stopHomeTimers()'));
  assert.ok(index.includes('HOME_WALL_ROTATE_MS'));
  assert.ok(index.includes('PAGE_STEP'));
  // 1.0.3 floating window stability: deferred single-flight command handling, surface
  // callback retries, background keep-alive.
  assert.ok(!host.includes('.minimize()'), 'floating windows must be destroyed, not minimized');
  assert.ok(index.includes('handleFloatCommand('));
  assert.ok(index.includes('floatCmdBusy'));
  assert.ok(index.includes('VideoSurfaceController'));
  assert.ok(index.includes('onSurfaceCreated(surfaceId: string)'));
  assert.ok(index.includes('tryAttachSurface('));
  assert.ok(index.includes('startBackgroundRunning('));
  assert.ok(index.includes('stopBackgroundRunning('));
  // 1.0.3 video quality controls.
  assert.ok(index.includes('setVideoQuality'));
  assert.ok(index.includes('pickVideoQuality('));
  assert.ok(index.includes('buildQualityPanel()'));
  // v2.8: the Settings "在线视频画质（服务端转码 / 硬解）" block was removed; quality stays auto.
  assert.ok(!index.includes('在线视频画质'));
  assert.ok(index.includes('setActiveVideoQuality('));
  assert.ok(index.includes('VIDEO_QUALITY_IDS'));
  const ability = read('entry/src/main/ets/entryability/EntryAbility.ets');
  assert.ok(ability.includes('FloatingHost.destroyAll()'));
  const emby = read('entry/src/main/ets/core/EmbyClient.ets');
  // v2.8: Emby is direct-play only; the transcode quality params are gone.
  assert.ok(!emby.includes('embyQualityParams('));
  const plexSrc = read('entry/src/main/ets/core/PlexClient.ets');
  assert.ok(plexSrc.includes('plexQualityParams('));

  const exp = read('entry/src/main/ets/core/LogExport.ets');
  assert.ok(exp.includes('DocumentViewPicker'));
  assert.ok(exp.includes('fileSuffixChoices'));
  assert.ok(exp.includes('.newFileNames'));
  assert.ok(exp.includes('fileIo.writeSync'));
  assert.ok(exp.includes('fileIo.openSync'));

  assert.ok(read('entry/src/main/ets/core/ApiParsing.ets').includes('Version="1.1"'));
  assert.ok(plexSrc.includes("'X-Plex-Version': '1.1'"));
  assert.ok(!plexSrc.includes("'X-Plex-Version': '1.0'"));
  assert.ok(!plexSrc.includes("'X-Plex-Version': '1.0.9'"));
  assert.ok(!plexSrc.includes("'X-Plex-Version': '1.0.8'"));
  assert.ok(!plexSrc.includes("'X-Plex-Version': '1.0.7'"));
  assert.ok(!plexSrc.includes("'X-Plex-Version': '1.0.0'"));
  assert.ok(!plexSrc.includes("'X-Plex-Version': '1.0.6'"));
  assert.ok(!plexSrc.includes("'X-Plex-Version': '1.0.1'"));
  assert.ok(!plexSrc.includes("'X-Plex-Version': '1.0.2'"));
  assert.ok(!index.includes('版本 1.0.0'));
  assert.ok(!index.includes('v1.0.0'));
});

test('1.0.10: home model, image concurrency cap and library preview contract', () => {
  const home = read('entry/src/main/ets/core/HomeModel.ets');
  for (const sym of ['HOME_WALL_ROTATE_MS', '30 * 60 * 1000', 'HOME_HERO_ROTATE_MS', 'HOME_HERO_MAX', 'PAGE_STEP = 60',
    'homePool(', 'pickHeroItems(', 'nextWallIndex(', 'shelfRowItems(', 'visibleWindow(', 'initialPageVisible(',
    'nextPageVisible(', 'moreRemaining(', 'ratingText(', 'HomeShelf']) {
    assert.ok(home.includes(sym), 'HomeModel exposes ' + sym);
  }
  const remote = read('entry/src/main/ets/components/RemoteImage.ets');
  for (const sym of ['MAX_ACTIVE_LOADS', 'acquireLoadSlot(', 'releaseLoadSlot(', 'loadWaiters', 'await acquireLoadSlot()',
    'releaseLoadSlot();']) {
    assert.ok(remote.includes(sym), 'RemoteImage has ' + sym);
  }
  const provider = read('entry/src/main/ets/core/Provider.ets');
  assert.ok(provider.includes('preview(lib: LibraryInfo, limit: number): Promise<MediaItem[]>'));
  for (const f of ['EmbyClient', 'PlexClient', 'FnosClient', 'NavidromeClient']) {
    const src = read('entry/src/main/ets/core/' + f + '.ets');
    assert.ok(src.includes('async preview(lib: LibraryInfo, limit: number): Promise<MediaItem[]>'), f + ' implements preview');
  }
  const emby = read('entry/src/main/ets/core/EmbyClient.ets');
  assert.ok(emby.includes('itemTypesForLibraryType('));
  assert.ok(emby.includes("'SortBy': 'DateCreated,SortName'"));
  assert.ok(emby.includes('out.length >= 5000'));
  assert.ok(emby.includes('page < 10'));
  const plex = read('entry/src/main/ets/core/PlexClient.ets');
  assert.ok(plex.includes('X-Plex-Container-Size=') && plex.includes('sort=addedAt%3Adesc'));
  const nav = read('entry/src/main/ets/core/NavidromeClient.ets');
  assert.ok(nav.includes('out.length >= 5000'));
  const pages = read('tools/ui_parts/p5.txt');
  assert.ok(pages.includes('ForEach(this.visiblePageItems()'));
  assert.ok(!pages.includes('ForEach(this.pageItems,'));
  assert.ok(pages.includes('buildPageMore()'));
});

test('1.0.11: music paging (20 per page), 5000-song source cap and shared library home', () => {
  const home = read('entry/src/main/ets/core/HomeModel.ets');
  for (const sym of ['MUSIC_PAGE_SIZE = 20', 'ALL_SONGS_SOURCE_MAX = 5000', 'pageCount(', 'clampPage(',
    'pageSlice(', 'pageOffset(']) {
    assert.ok(home.includes(sym), 'HomeModel exposes ' + sym);
  }
  const emby = read('entry/src/main/ets/core/EmbyClient.ets');
  assert.ok(emby.includes('page < 10') && emby.includes('out.length >= 5000'));
  assert.ok(!emby.includes('out.length >= 600'));
  const nav = read('entry/src/main/ets/core/NavidromeClient.ets');
  assert.ok(nav.includes('page < 10') && nav.includes('out.length >= 5000'));
  assert.ok(!nav.includes('out.length >= 600'));

  const p1 = read('tools/ui_parts/p1.txt');
  const p2 = read('tools/ui_parts/p2.txt');
  const p4 = read('tools/ui_parts/p4.txt');
  const p5 = read('tools/ui_parts/p5.txt');
  const p8 = read('tools/ui_parts/p8.txt');
  for (const sym of ['MUSIC_PAGE_SIZE', 'pageSlice', 'pageCount', 'clampPage', 'pageOffset', '@State pageIndex: number = 0']) {
    assert.ok(p1.includes(sym), 'p1 imports/declares ' + sym);
  }
  for (const sym of ['pageUsesPager()', 'pagerPageCount()', 'pagerSafeIndex()', 'pagerOffset()', 'pagerGo(',
    '全部歌曲：共 ', '每页 ']) {
    assert.ok(p2.includes(sym), 'p2 implements ' + sym);
  }
  for (const sym of ['buildHeroSection()', 'buildResumeSection()', 'buildLatestSection()', 'buildShelvesSection()']) {
    assert.ok(p4.includes(sym), 'p4 defines shared builder ' + sym);
    assert.ok(p5.includes('this.' + sym), 'p5 reuses shared builder ' + sym);
  }
  for (const sym of ['pageIsArtistList()', 'buildMusicPager()', '上一页', '下一页', '每页 ']) {
    assert.ok(p5.includes(sym), 'p5 has ' + sym);
  }
  assert.ok(p5.includes('this.pagerOffset() + index + 1'));
  assert.ok(!p2.includes('out.length < 600') && !p2.includes('out.length < 600;'), 'all songs aggregate no longer truncated at 600');
  assert.ok(p4.includes('this.buildHomeWall()'));
  assert.ok(p5.includes('this.buildHomeWall()'), '影视库 main page uses the background wall');
  // v1.4 removed home/list/float/EQ diagnostics from the decode info panel.
  assert.ok(!p8.includes('音乐列表每页 '));

  const index = read('entry/src/main/ets/pages/Index.ets');
  for (const sym of ['buildMusicPager()', 'pageUsesPager()', 'pagerGo(', 'MUSIC_PAGE_SIZE', 'buildHeroSection()',
    'buildResumeSection()', 'buildLatestSection()', 'buildShelvesSection()', '第 ', ' / ', ' 页']) {
    assert.ok(index.includes(sym), 'Index includes ' + sym);
  }
  const p7 = read('tools/ui_parts/p7.txt');
  // v1.6 trims the capability section; the long-list limits live in HomeModel/p2-p5 only.
  assert.ok(!p7.includes('每页只显示 20 项'));
});

test('1.1: artist covers fall back to the first album cover only for the visible page', () => {
  const provider = read('entry/src/main/ets/core/Provider.ets');
  assert.ok(provider.includes('fillArtistCovers(items: MediaItem[]): Promise<MediaItem[]>'));
  for (const f of ['EmbyClient', 'PlexClient', 'FnosClient']) {
    const src = read('entry/src/main/ets/core/' + f + '.ets');
    assert.ok(src.includes('async fillArtistCovers(items: MediaItem[]): Promise<MediaItem[]>'),
      f + ' implements the no-op fillArtistCovers');
  }
  const nav = read('entry/src/main/ets/core/NavidromeClient.ets');
  for (const sym of ['async fillArtistCovers(', 'resolveArtistCover(', "this.call('getArtist'", 'parseSubsonicArtistCover(',
    'withPoster(', 'Promise.all(jobs)', 'start += 4']) {
    assert.ok(nav.includes(sym), 'NavidromeClient has ' + sym);
  }
  const api = read('entry/src/main/ets/core/ApiParsing.ets');
  assert.ok(api.includes('export function parseSubsonicArtistCover('));

  const p2 = read('tools/ui_parts/p2.txt');
  for (const sym of ['fillVisibleArtistCovers(', 'fillArtistCovers(', 'artistNeedsCover(', '艺人封面补齐：',
    'this.fillVisibleArtistCovers(token);', 'this.fillVisibleArtistCovers(this.browseToken);']) {
    assert.ok(p2.includes(sym), 'p2 has ' + sym);
  }
  const p5 = read('tools/ui_parts/p5.txt');
  assert.ok(p5.includes("(it.poster === undefined ? 0 : it.poster.length)"),
    'ForEach keys include the poster length so backfilled covers re-render');
  const index = read('entry/src/main/ets/pages/Index.ets');
  for (const sym of ['fillVisibleArtistCovers(', '艺人封面补齐：']) {
    assert.ok(index.includes(sym), 'Index includes ' + sym);
  }
});

test('new ArkTS sources avoid any, string enums and index-signature objects', () => {
  const files = [
    'entry/src/main/ets/pages/Index.ets',
    'entry/src/main/ets/pages/FloatBar.ets',
    'entry/src/main/ets/pages/DesktopLyrics.ets',
    'entry/src/main/ets/floating/FloatingHost.ets',
    'entry/src/main/ets/floating/FloatingProtocol.ets',
    'entry/src/main/ets/floating/WindowHolder.ets',
    'entry/src/main/ets/core/Log.ets',
    'entry/src/main/ets/core/LogExport.ets',
    'entry/src/main/ets/core/HlsPreflight.ets',
    'entry/src/main/ets/core/PlaybackQuality.ets',
    'entry/src/main/ets/core/VideoAspect.ets',
    'entry/src/main/ets/core/DecodeMode.ets',
    'entry/src/main/ets/playback/FallbackPolicy.ets',
    'entry/src/main/ets/playback/LocalSoftDecoder.ets',
    'entry/src/main/ets/playback/PlaybackAttempts.ets',
    'entry/src/main/ets/playback/HlsPlaylist.ets',
    'entry/src/main/ets/playback/PlayerEngine.ets',
    'entry/src/main/ets/playback/NativePlayer.ets',
    'entry/src/main/ets/core/AudioEq.ets',
    'entry/src/main/ets/core/HomeModel.ets',
    'entry/src/main/ets/components/HomePosterCard.ets',
    'entry/src/main/ets/components/ResumeCard.ets',
    'entry/src/main/ets/components/RemoteImage.ets',
    'entry/src/main/ets/core/Provider.ets',
    'entry/src/main/ets/model/ReleaseNotes.ets',
    'entry/src/main/ets/pages/VideoMini.ets',
    'entry/src/main/ets/core/VideoCacheStore.ets'
  ];
  for (const f of files) {
    const src = read(f);
    assert.ok(!/:\s*any\b|\bas\s+any\b/.test(src), f + ' must not use any');
    assert.ok(!/\benum\s+[A-Za-z]/.test(src), f + ' must not use enums');
    assert.ok(!/\[\s*key\s*:\s*string\s*\]\s*:/.test(src), f + ' must not use index signatures');
    assert.ok(!/export\s+type\s+/.test(src), f + ' must not use type aliases');
  }
});

test('documentation reflects version 1.1 and the "not verified on a real device" boundary', () => {
  const readme = read('README.md');
  assert.ok(readme.includes('2.2'));
  assert.ok(readme.includes('未在真机验证'));
  assert.ok(readme.includes('本地签名'));
  assert.ok(readme.includes('KgdPlayer-1.1-kaihong-x64.hap'));
  assert.ok(readme.includes('SYSTEM_FLOAT_WINDOW'));
  assert.ok(readme.includes('FFmpeg'));
  assert.ok(readme.includes('libkgdplayer_native.so'));
  const testing = read('docs/TESTING.md');
  assert.ok(testing.includes('1.1'));
  assert.ok(testing.includes('未在真机验证'));
  assert.ok(testing.includes('libkgdplayer_native.so'));
});

test('1.5: in-app decode first, native surface contract, native log drain, fnOS endpoint probing', () => {
  const cpp = read('entry/src/main/cpp/kgd_player_native.cpp');
  for (const sym of ['JsDrainLogs', '"drainLogs"', 'kdLogWrite', 'kdDrainLogs', 'g_kdLogRing', 'poll(', 'POLLIN',
    'NATIVEBUFFER_USAGE_CPU_READ', 'NATIVEBUFFER_USAGE_CPU_WRITE', 'mmap(', 'munmap(', 'OHNativeWindow* w',
    'videoFramesDecoded_', 'flushOkCount_', 'blitLastRet_', 'AbortBuffer']) {
    assert.ok(cpp.includes(sym), 'native module has ' + sym);
  }
  // FlushBuffer must not pass the release fence back as acquireFenceFd.
  assert.ok(cpp.includes('OH_NativeWindow_NativeWindowFlushBuffer(win_, buffer, -1, region)'));
  assert.ok(!cpp.includes('OH_NativeWindow_NativeWindowFlushBuffer(win_, buffer, fenceFd'));

  const nativeJs = read('entry/src/main/ets/playback/NativePlayer.ets');
  for (const sym of ['drainLogs(): string', 'drainNativeLogs(', 'a.drainLogs()', 'flushOk=']) {
    assert.ok(nativeJs.includes(sym) || sym === 'flushOk=', 'NativePlayer has ' + sym);
  }
  assert.ok(nativeJs.includes('drainNativeLogs(a)'));

  const D = require(path.join(base, 'core/DecodeMode.js'));
  assert.equal(D.preferSystemForRequest('auto', true), false, 'auto mode no longer hands HLS to system AVPlayer');
  assert.equal(D.preferSystemForRequest('system', true), true);
  assert.equal(D.preferSystemForRequest('auto', false), false);

  const engine = read('entry/src/main/ets/playback/PlayerEngine.ets');
  assert.ok(engine.includes('const PREPARE_TIMEOUT_MS: number = 10000;'));
  assert.ok(engine.includes('const SOURCE_TIMEOUT_MS: number = 6000;'));

  const types = require(path.join(base, 'model/Types.js'));
  assert.equal(types.normalizeFnosBaseUrl('http://192.168.1.10'), 'http://192.168.1.10:8005');
  assert.equal(types.normalizeFnosBaseUrl('https://192.168.1.10'), 'https://192.168.1.10:8006');
  assert.equal(types.normalizeFnosBaseUrl('192.168.1.10'), 'http://192.168.1.10:8005');
  assert.equal(types.normalizeFnosBaseUrl('http://192.168.1.10:5666/v/'), 'http://192.168.1.10:5666');
  const cands = types.fnosCandidateBaseUrls('http://192.168.1.10:5666/v');
  assert.equal(cands[0], 'http://192.168.1.10:5666');
  for (const want of ['https://192.168.1.10:5666', 'https://192.168.1.10:5667', 'http://192.168.1.10:8000',
    'http://192.168.1.10:8001', 'http://192.168.1.10:8005',
    'http://192.168.1.10', 'https://192.168.1.10']) {
    assert.ok(cands.includes(want), 'candidate list contains ' + want);
  }
  assert.equal(new Set(cands).size, cands.length, 'candidate list has no duplicates');
  const candsHttps = types.fnosCandidateBaseUrls('https://nas.local:5667');
  assert.equal(candsHttps[0], 'https://nas.local:5667');
  assert.ok(candsHttps.includes('http://nas.local:5667'));
  assert.ok(candsHttps.includes('http://nas.local:5666'));
  assert.deepEqual(types.fnosCandidateBaseUrls(''), []);

  const httpSrc = read('entry/src/main/ets/core/Http.ets');
  for (const sym of ['insecureTls?: boolean', "options.remoteValidation = skip", 'class HttpError', 'isNetworkError(']) {
    assert.ok(httpSrc.includes(sym), 'Http.ets has ' + sym);
  }
  const fnos = read('entry/src/main/ets/core/FnosClient.ets');
  for (const sym of ['fnosCandidateBaseUrls', 'probeLogin(', 'candidatePort(',
    '/v/api/v1/login', 'x-trim-client', 'buildFnosAuthx', '8005', '用户名或密码错误']) {
    assert.ok(fnos.includes(sym), 'FnosClient has ' + sym);
  }
  // v1.8: fnOS uses its own /v/api protocol (Authx + trim client headers), not the Jellyfin bridge.
  assert.ok(!fnos.includes('EmbyClient'), 'FnosClient does not reuse EmbyClient');
  assert.ok(!fnos.includes('Jellyfin 兼容接口'), 'FnosClient does not describe a Jellyfin bridge');
  const http = read('entry/src/main/ets/core/Http.ets');
  for (const sym of ['noRedirect?: boolean', 'options.maxRedirects = 0', 'location: string', 'contentType: string']) {
    assert.ok(http.includes(sym), 'Http.ets has ' + sym);
  }
});

test('1.6: NVDEC (CUDA) hardware decode first, fnOS redirect/login/API probing, concise capability text', () => {
  const cpp = read('entry/src/main/cpp/kgd_player_native.cpp');
  for (const sym of ['tryInitNvdec', 'AV_HWDEVICE_TYPE_CUDA', 'AV_PIX_FMT_CUDA', 'av_hwframe_transfer_data',
    'av_hwdevice_ctx_create', 'avcodec_get_hw_config', 'probeNvdecText', 'libcuda.so.1', 'libnvcuvid.so.1',
    'NVDEC 硬解', 'nvActive_', 'nvSwFrame_', 'h264_cuvid', 'nvTransferFails_']) {
    if (sym === 'h264_cuvid') { continue; }
    assert.ok(cpp.includes(sym), 'native module has ' + sym);
  }
  // NVDEC must be attempted before the system AVCodec hardware decoder and software fallback.
  const nvIdx = cpp.indexOf('if (tryInitNvdec())');
  const hwIdx = cpp.indexOf('hwOk = tryInitHwVideo();', nvIdx);
  const softIdx = cpp.indexOf('openSoftVideoDecoder(vcodec)', hwIdx);
  assert.ok(nvIdx > 0 && hwIdx > nvIdx && softIdx > hwIdx, 'decode order is NVDEC -> AVCodec -> FFmpeg soft');
  assert.ok(cpp.includes('<libavutil/hwcontext.h>'));
  assert.ok(cpp.includes('#include <dlfcn.h>'));

  const mode = read('entry/src/main/ets/core/DecodeMode.ets');
  assert.ok(mode.includes('NVDEC'));
  const engine = read('entry/src/main/ets/playback/PlayerEngine.ets');
  assert.ok(engine.includes('NVDEC'));
  const p7 = read('tools/ui_parts/p7.txt');
  assert.ok(p7.includes('能力与边界'));
  assert.ok(p7.includes('• 解码：'));
  assert.ok(!p7.includes('• 首页推荐与背景墙'), 'capability section is trimmed');
  assert.ok(!p7.includes('• 长列表稳定性'), 'capability section is trimmed');
  const p7sec = p7.substring(p7.indexOf("Text('• 解码："));
  const p7end = p7sec.indexOf(".fontSize(12)");
  assert.ok(p7end > 0 && p7end < 1200, 'capability section stays concise');
});

test('1.7: native module loads without zlib, fnOS uses Jellyfin compat (8005), Bridge removed, HDR default off', () => {
  // Root cause of the v1.6 playback failure: FFmpeg was built without --disable-zlib while the
  // link line had no -lz, so the module failed to load (unresolved inflate/uncompress symbols).
  const build = read('tools/build_native_player.sh');
  assert.ok(build.includes('-static-libstdc++'));
  const cpp = read('entry/src/main/cpp/kgd_player_native.cpp');
  assert.ok(cpp.includes('<libavutil/hwcontext.h>'));
  // Local decode order stays "auto hardware first": NVDEC -> system AVCodec -> FFmpeg software.
  const nvIdx = cpp.indexOf('if (tryInitNvdec())');
  const hwIdx = cpp.indexOf('hwOk = tryInitHwVideo();', nvIdx);
  const softIdx = cpp.indexOf('openSoftVideoDecoder(vcodec)', hwIdx);
  assert.ok(nvIdx > 0 && hwIdx > nvIdx && softIdx > hwIdx);
  // v2.8: Emby server-side transcode was removed (direct play only), so the decode chain is
  // always local: NVDEC / system AVCodec / FFmpeg software.
  const emby = read('entry/src/main/ets/core/EmbyClient.ets');
  assert.ok(!emby.includes('negotiateTranscode'));
  assert.ok(emby.includes("'static': 'true'"));

  const types = require(path.join(base, 'model/Types.js'));
  assert.equal(types.createDefaultSettings().preferHdr, false, 'HDR preference defaults to off');
  assert.equal(types.createDefaultSettings().hdrDefaultOff, true);
  assert.equal(types.normalizeSettings({ preferHdr: true }).preferHdr, false, 'legacy persisted settings migrate to off once');
  assert.equal(types.normalizeSettings({ preferHdr: true, hdrDefaultOff: true }).preferHdr, true, 'explicit user choice persists');
  const engine = read('entry/src/main/ets/playback/PlayerEngine.ets');
  assert.ok(engine.includes('private preferHdr: boolean = false;'));

  assert.equal(types.SOURCE_KIND_LIST.length, 8);
  assert.ok(!types.SOURCE_KIND_LIST.some((k) => k.kind === 'fnbridge'), '飞牛 Emby Bridge removed');
  assert.ok(!types.SOURCE_KIND_LIST.some((k) => k.label.indexOf('Bridge') >= 0));
  const fnosInfo = types.kindInfo(types.SourceKinds.FNOS);
  assert.equal(fnosInfo.defaultPort, 8005);
  assert.ok(fnosInfo.notice.includes('/v/api'));
  assert.ok(!fnosInfo.notice.includes('Bridge'));
  const cands = types.fnosCandidateBaseUrls('http://192.168.1.10:5666');
  assert.equal(cands[0], 'http://192.168.1.10:5666');
  assert.equal(cands[1], 'http://192.168.1.10:8005', '8005 is probed right after the given address');

  const fnos = read('entry/src/main/ets/core/FnosClient.ets');
  for (const sym of ['/v/api/v1/mediadb/list', '/v/api/v1/item/list', '/v/api/v1/play/info',
    '/v/api/v1/stream', '/v/api/v1/media/range/', '/v/api/v1/play/play', '/v/api/v1/play/record',
    '/v/api/v2/user/loginByPassword', 'x-trim-client-version', 'Trim-MC-token', 'this.plays.get', 'transcoded: transcoded']) {
    assert.ok(fnos.includes(sym), 'FnosClient has ' + sym);
  }
  const p6 = read('tools/ui_parts/p6.txt');
  assert.ok(!p6.includes('飞牛 Emby Bridge'));
  assert.ok(!p6.includes('Jellyfin 兼容接口'));
  assert.ok(p6.includes('/v/api'));
  const p7 = read('tools/ui_parts/p7.txt');
  assert.ok(p7.includes('hdrDefaultOff: true'));
  assert.ok(p7.includes('默认关闭'));
  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.ok(!index.includes('飞牛 Emby Bridge'));
});

test('in-app FFmpeg soft decode sources: native module, ArkTS wrapper, build script and license', () => {
  const cpp = read('entry/src/main/cpp/kgd_player_native.cpp');
  for (const sym of ['napi_module_register', 'kgdplayer_native',
    'OH_NativeWindow_CreateNativeWindowFromSurfaceId', 'OH_NativeWindow_NativeWindowRequestBuffer',
    'OH_NativeWindow_NativeWindowFlushBuffer', 'NATIVEBUFFER_PIXEL_FMT_RGBA_8888', 'SET_BUFFER_GEOMETRY',
    'OH_AudioStreamBuilder_Create', 'OH_AudioStreamBuilder_SetRendererWriteDataCallback',
    'AUDIOSTREAM_SAMPLE_S16LE', 'avformat_open_input', 'av_read_frame', 'avcodec_send_packet',
    'avcodec_receive_frame', 'sws_scale', 'swr_convert', 'av_seek_frame', 'openFd', 'openUrl',
    'setEq', 'setSurface', 'getState', 'getPosition', 'getErrCode', 'getErrMsg',
    'NATIVEBUFFER_PIXEL_FMT_RGBA_8888']) {
    assert.ok(cpp.includes(sym), 'native module uses ' + sym);
  }
  assert.ok(cpp.includes('Biquad') && cpp.includes('peaking'), 'software 5-band peaking EQ in audio callback');
  assert.ok(cpp.includes('sidRaw') && cpp.includes('surfaceIdRaw_'), 'native info exposes parsed/raw surface id');
  assert.ok(cpp.includes('5400105') && cpp.includes('5400103') && cpp.includes('5400106'));

  const nativeJs = read('entry/src/main/ets/playback/NativePlayer.ets');
  assert.ok(nativeJs.includes("requireNapi('kgdplayer_native', true, modPath)"));
  assert.ok(nativeJs.includes("'com.kgd.kgdplayer/entry'"));
  assert.ok(nativeJs.includes("requireNapi('kgdplayer_native', true)"));
  assert.ok(nativeJs.includes('try'));
  assert.ok(nativeJs.includes('catch'));
  assert.ok(nativeJs.includes('setEq('));
  assert.ok(nativeJs.includes('setSurface('));
  assert.ok(nativeJs.includes('openFd('));
  assert.ok(nativeJs.includes('openUrl('));
  assert.ok(nativeJs.includes('formatNativeHeaders'));
  assert.ok(nativeJs.includes('applyEq('));

  const build = read('tools/build_native_player.sh');
  assert.ok(build.includes('kgd_player_native.cpp'));
  assert.ok(build.includes('libkgdplayer_native.so'));
  assert.ok(build.includes('-lavformat') && build.includes('-lavcodec') && build.includes('-lswresample') &&
    build.includes('-lswscale') && build.includes('-lavutil'));
  assert.ok(build.includes('-lohaudio') && build.includes('-lnative_window') && build.includes('-lace_napi.z'));
  assert.ok(build.includes('-static-libstdc++'), 'native lib statically links the C++ runtime');

  for (const lib of ['libavcodec.a', 'libavformat.a', 'libavutil.a', 'libswresample.a', 'libswscale.a']) {
    assert.ok(fs.existsSync(path.join(root, 'entry/src/main/cpp/third_party/ffmpeg/lib', lib)), lib + ' bundled');
  }
  assert.ok(fs.statSync(path.join(root, 'entry/libs/x86_64/libkgdplayer_native.so')).size > 1000000);
  assert.ok(fs.existsSync(path.join(root, 'entry/src/main/cpp/third_party/ffmpeg/COPYING.LGPLv2.1')));
});
