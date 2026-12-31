'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const base = process.env.KGD_JS_DIR;
const root = process.env.KGD_ROOT;
const FP = require(path.join(base, 'floating/FloatingProtocol.js'));
const VC = require(path.join(base, 'core/VideoCache.js'));

function read(relPath) {
  return fs.readFileSync(path.join(root, relPath), 'utf8');
}

test('2.3: desktop video mini window protocol constants and commands', () => {
  assert.equal(FP.FloatWindows.VIDEO_NAME, 'kgdplayer_video_mini');
  assert.equal(FP.FloatWindows.VIDEO_PAGE, 'pages/VideoMini');
  assert.equal(FP.FloatEvents.VIDEO_STATE, 'kgd.float.video.state');
  const cmds = [
    FP.FloatCommands.REQUEST_VIDEO_STATE,
    FP.FloatCommands.VIDEO_TOGGLE_PLAY,
    FP.FloatCommands.VIDEO_PREV,
    FP.FloatCommands.VIDEO_NEXT,
    FP.FloatCommands.VIDEO_SEEK_BACK,
    FP.FloatCommands.VIDEO_SEEK_FORWARD,
    FP.FloatCommands.VIDEO_TOPMOST,
    FP.FloatCommands.VIDEO_EXPAND,
    FP.FloatCommands.VIDEO_CLOSE,
    FP.FloatCommands.VIDEO_DRAG_END,
    FP.FloatCommands.VIDEO_RESIZE_END,
    FP.FloatCommands.VIDEO_SURFACE
  ];
  assert.equal(new Set(cmds).size, cmds.length);
  for (const c of cmds) {
    assert.equal(typeof c, 'string');
    assert.ok(c.length > 0);
  }
  assert.equal(FP.VIDEO_MINI_WINDOW_W, 480);
  assert.equal(FP.VIDEO_MINI_WINDOW_H, 270);
  assert.equal(FP.VIDEO_MINI_MIN_W, 240);
  assert.equal(FP.VIDEO_MINI_MIN_H, 135);
  assert.equal(FP.VIDEO_MINI_MAX_W, 960);
  assert.equal(FP.VIDEO_MINI_MAX_H, 540);
  assert.equal(FP.VIDEO_MINI_RADIUS, 14);
});

test('2.3: default video mini snapshot and persisted geometry fields', () => {
  const snap = FP.createDefaultVideoMiniSnapshot();
  assert.equal(snap.glyph, '▶');
  assert.equal(snap.topmost, true);
  assert.equal(snap.canPrev, false);
  assert.equal(snap.canNext, false);
  assert.equal(typeof snap.title, 'string');
  assert.equal(typeof snap.subtitle, 'string');
  assert.equal(typeof snap.stateText, 'string');
  const st = FP.createDefaultWindowState();
  assert.equal(st.hasVideo, false);
  assert.equal(st.videoX, 0);
  assert.equal(st.videoY, 0);
  assert.equal(st.videoW, 0);
  assert.equal(st.videoH, 0);
  // default position sits near the bottom-right of the desktop and stays inside the screen.
  const p = FP.defaultVideoPosition(1920, 1080, 960, 540);
  assert.ok(p.x >= 0 && p.y >= 0);
  assert.ok(p.x + 960 <= 1920 && p.y + 540 <= 1080);
  assert.equal(p.x, 1920 - 960 - FP.VIDEO_MINI_MARGIN_RIGHT);
  assert.equal(p.y, 1080 - 540 - FP.VIDEO_MINI_MARGIN_BOTTOM);
  // tiny screens clamp back to 0.
  const q = FP.defaultVideoPosition(300, 200, 960, 540);
  assert.equal(q.x, FP.FLOAT_EDGE_PAD);
  assert.equal(q.y, FP.FLOAT_EDGE_PAD);
});

test('2.3: surface and geometry reports serialize and parse round-trip', () => {
  const s = FP.serializeVideoSurface('12345', 960.4, 540.6);
  const sp = FP.parseVideoSurface(s);
  assert.ok(sp !== null);
  assert.equal(sp.cmd, FP.FloatCommands.VIDEO_SURFACE);
  assert.equal(sp.sid, '12345');
  assert.equal(sp.w, 960);
  assert.equal(sp.h, 541);
  assert.equal(FP.parseVideoSurface(''), null);
  assert.equal(FP.parseVideoSurface('{"cmd":"video.surface","sid":"","w":10,"h":10}'), null);
  assert.equal(FP.parseVideoSurface('{"cmd":"video.surface","sid":"1","w":0,"h":10}'), null);
  assert.equal(FP.parseVideoSurface('not json'), null);

  const g = FP.serializeVideoGeometry(FP.FloatCommands.VIDEO_RESIZE_END, 100.2, 80.8, 960, 540);
  const gp = FP.parseVideoGeometry(g);
  assert.ok(gp !== null);
  assert.equal(gp.cmd, FP.FloatCommands.VIDEO_RESIZE_END);
  assert.equal(gp.x, 100);
  assert.equal(gp.y, 81);
  assert.equal(gp.w, 960);
  assert.equal(gp.h, 540);
  const d = FP.parseVideoGeometry(FP.serializeVideoGeometry(FP.FloatCommands.VIDEO_DRAG_END, 12, 34, 480, 270));
  assert.ok(d !== null && d.cmd === FP.FloatCommands.VIDEO_DRAG_END);
  assert.equal(FP.parseVideoGeometry('{"cmd":"bar.dragEnd","x":1,"y":2,"w":3,"h":4}'), null);
  assert.equal(FP.parseVideoGeometry('{"cmd":"video.dragEnd","x":1,"y":2,"w":0,"h":4}'), null);
  // drag reports (2-field) are not confused with video geometry reports.
  assert.equal(FP.parseFloatDrag(g), null);
});

test('2.3: FloatingHost owns a TYPE_FLOAT video mini window with hooks and topmost control', () => {
  const host = read('entry/src/main/ets/floating/FloatingHost.ets');
  for (const sym of ['onVideoSurface?', 'onVideoGeometry?', 'parseVideoSurface(', 'parseVideoGeometry(',
    'REQUEST_VIDEO_STATE', 'createVideoFloatWindow(', 'applyVideoWindowShape(',
    'showVideoMini(', 'hideVideoMini(', 'pushVideoMini(', 'setVideoTopmost(', 'isVideoMiniShown()',
    'videoFailureReason(', 'resetVideoFailure(', 'FloatWindows.VIDEO_PAGE', 'FloatWindows.VIDEO_NAME',
    'VIDEO_MINI_RADIUS']) {
    assert.ok(host.includes(sym), 'FloatingHost has ' + sym);
  }
  assert.ok(!host.includes('.minimize('), 'FloatingHost must not minimize the main window itself');
  const proto = read('entry/src/main/ets/floating/FloatingProtocol.ets');
  for (const sym of ['VIDEO_MINI_WINDOW_W', 'VIDEO_MINI_MIN_H', 'VIDEO_MINI_MAX_H', 'VIDEO_MINI_RADIUS',
    'defaultVideoPosition(', 'serializeVideoSurface(', 'parseVideoSurface(', 'serializeVideoGeometry(',
    'parseVideoGeometry(', 'createDefaultVideoMiniSnapshot(']) {
    assert.ok(proto.includes(sym), 'FloatingProtocol has ' + sym);
  }
});

test('2.3: desktop video mini page renders the native surface, drags and resizes', () => {
  const src = read('entry/src/main/ets/pages/VideoMini.ets');
  for (const sym of ['XComponentController', 'onSurfaceCreated', 'onSurface(', 'reportSurface(',
    'tryPollSurface(', 'onSurfaceArea(', 'XComponent(', 'emitter.on<', 'FloatEvents.VIDEO_STATE',
    'FloatEvents.COMMAND', 'serializeVideoSurface(', 'serializeVideoGeometry(',
    'FloatCommands.VIDEO_DRAG_END', 'FloatCommands.VIDEO_RESIZE_END', 'moveWindowToGlobal',
    '.resize(', 'VIDEO_MINI_MIN_W', 'VIDEO_MINI_MAX_W', 'VIDEO_MINI_RADIUS',
    'onHeaderTouch(', 'onResizeTouch(', 'applyResizeSize(',
    'app.media.ic_topmost', 'app.media.ic_expand', 'app.media.ic_close', 'app.media.ic_resize',
    'app.media.ic_prev_ep', 'app.media.ic_next_ep', 'app.media.ic_rew', 'app.media.ic_fwd',
    'serializeFloatCommand(', 'FloatCommands.VIDEO_TOGGLE_PLAY', 'FloatCommands.VIDEO_EXPAND',
    'FloatCommands.VIDEO_CLOSE', 'FloatCommands.REQUEST_VIDEO_STATE',
    'FloatCommands.VIDEO_TOPMOST']) {
    assert.ok(src.includes(sym), 'VideoMini.ets has ' + sym);
  }
  const pages = JSON.parse(read('entry/src/main/resources/base/profile/main_pages.json'));
  assert.ok(pages.src.includes('pages/VideoMini'));
});

test('2.3: main page enters the desktop mini window, minimizes itself and rebinds surfaces', () => {
  const p1 = read('tools/ui_parts/p1.txt');
  const p3 = read('tools/ui_parts/p3.txt');
  for (const sym of ['videoMiniFloat', 'videoMiniWanted', 'hoverKey', 'videoCacheUsed',
    'videoCacheUsedBytes', 'clearVideoCache', 'videoCacheUsageLabel', 'VideoMiniSnapshot']) {
    assert.ok(p1.includes(sym), 'p1 has ' + sym);
  }
  for (const sym of ['enterMiniWindow(', 'enterInAppMiniWindow(', 'exitMiniWindow(',
    'toggleMiniTopmost(', 'onVideoMiniSurface(', 'onVideoGeometryReport(',
    'scheduleMinimizeForVideoMini(', 'doMinimizeMainWindow(', 'scheduleRebindMainSurface(',
    'rebindMainSurface(', 'buildVideoMiniSnapshot(', 'FloatCommands.VIDEO_TOGGLE_PLAY',
    'FloatCommands.VIDEO_PREV', 'FloatCommands.VIDEO_NEXT', 'FloatCommands.VIDEO_SEEK_BACK',
    'FloatCommands.VIDEO_SEEK_FORWARD', 'FloatCommands.VIDEO_TOPMOST', 'FloatCommands.VIDEO_EXPAND',
    'FloatCommands.VIDEO_CLOSE', 'closeVideoMiniToPlayer(', 'switchFloatMiniToNormalWindow(', 'floating.showVideoMini(',
    'floating.hideVideoMini(', 'floating.pushVideoMini(', 'restoreMainWindowIfMinimized(',
    'getXComponentSurfaceId(']) {
    assert.ok(p3.includes(sym), 'p3 has ' + sym);
  }
  // entering the mini window minimizes the main window only after the float window is actually shown.
  const idx = p3.indexOf('private scheduleMinimizeForVideoMini');
  assert.ok(idx > 0);
  const body = p3.slice(idx, idx + 700);
  assert.ok(body.includes('this.floating.isVideoMiniShown()'));
  assert.ok(body.includes('doMinimizeMainWindow()'));
  // main surface must not steal the native surface while the mini window is active.
  assert.ok(p3.includes('if (this.videoMiniFloat) { return; }'));
});

test('2.3: debug panel drops the track list and long description', () => {
  const p8 = read('tools/ui_parts/p8.txt');
  const start = p8.indexOf('buildDebugPanel() {');
  assert.ok(start > 0);
  const end = p8.indexOf('buildIconBtn(', start);
  const panel = p8.slice(start, end > start ? end : start + 4000);
  assert.ok(panel.includes('debugLines()'));
  assert.ok(!panel.includes('轨道列表'));
  assert.ok(!panel.includes('说明：'));
  assert.ok(!panel.includes('Scroll('));
});

test('2.3: video control bar uses icon buttons with hover tooltips', () => {
  const p8 = read('tools/ui_parts/p8.txt');
  for (const sym of ['buildIconBtn(', 'onIconTap(', '.onHover(', '.bindPopup(', 'this.hoverKey === key',
    "placement: Placement.Top", 'ic_rew', 'ic_fwd', 'ic_prev_ep', 'ic_next_ep', 'ic_speed',
    'ic_playlist', 'ic_pip', 'ic_cast', 'ic_info', 'ic_quality', 'ic_aspect', 'ic_tracks',
    'ic_switch', 'ic_close_play', '后退 10 秒', '前进 10 秒', '上一集', '下一集',
    '播放速度', '播放列表', '小窗播放（桌面级悬浮窗）', '解码信息', '画质：', '画面比例：',
    '音轨 / 字幕']) {
    assert.ok(p8.includes(sym), 'p8 has ' + sym);
  }
  // The bottom bar must no longer print long Chinese labels for these actions.
  const barStart = p8.indexOf('buildVideoBottomBar');
  assert.ok(barStart > 0);
  const bar = p8.slice(barStart, barStart + 9000);
  for (const label of ["'上一集'", "'下一集'", "'播放列表'", "'小窗'", "'投放'", "'解码信息'",
    "'画质'", "'比例'", "'音轨'", "'字幕'", "'+10 秒'", "'-10 秒'"]) {
    assert.ok(!bar.includes('Text(' + label + ')'), 'bottom bar should not render text button ' + label);
  }
  const mediaDir = path.join(root, 'entry/src/main/resources/base/media');
  const icons = ['ic_prev_ep', 'ic_next_ep', 'ic_rew', 'ic_fwd', 'ic_playlist', 'ic_pip', 'ic_cast',
    'ic_info', 'ic_quality', 'ic_aspect', 'ic_tracks', 'ic_speed', 'ic_minimize', 'ic_stop',
    'ic_expand', 'ic_topmost', 'ic_close', 'ic_switch', 'ic_resize'];
  for (const name of icons) {
    const f = path.join(mediaDir, name + '.svg');
    assert.ok(fs.existsSync(f), name + '.svg exists');
    const svg = fs.readFileSync(f, 'utf8');
    assert.ok(svg.includes('<svg') && svg.includes('viewBox="0 0 24 24"'), name + ' is a 24x24 svg');
  }
});

test('2.3: settings expose video cache usage and a clear-cache action', () => {
  const p7 = read('tools/ui_parts/p7.txt');
  for (const sym of ['refreshVideoCacheUsed(', 'clearVideoCacheNow(', 'videoCacheUsageLabel(',
    'videoCacheUsedBytes(', 'clearVideoCache(', '清空视频缓存', '已缓存 ']) {
    assert.ok(p7.includes(sym), 'p7 has ' + sym);
  }
  const store = read('entry/src/main/ets/core/VideoCacheStore.ets');
  for (const sym of ['export interface VideoCacheScan', 'export function scanVideoCache(',
    'export function videoCacheUsedBytes(', 'export function clearVideoCache(',
    'kgd_vcache_', 'fileIo.listFileSync', 'fileIo.unlinkSync']) {
    assert.ok(store.includes(sym), 'VideoCacheStore has ' + sym);
  }
  assert.ok(typeof VC.videoCacheUsageLabel === 'function');
  assert.equal(VC.videoCacheUsageLabel(0), '0 KB');
  assert.equal(VC.videoCacheUsageLabel(undefined), '0 KB');
  assert.ok(VC.videoCacheUsageLabel(512 * 1024).includes('KB'));
  assert.ok(VC.videoCacheUsageLabel(512 * 1024 * 1024).includes('MB'));
  assert.ok(VC.videoCacheUsageLabel(2 * 1024 * 1024 * 1024).includes('GB'));
  assert.ok(VC.videoCacheUsageLabel(undefined).length > 0);
});

test('2.3: native music cache persists partial prefixes for offline playback and resumes later', () => {
  const cpp = read('entry/src/main/cpp/kgd_player_native.cpp');
  for (const sym of ['metaPathOf(', 'writeCacheMeta(', 'readCacheMeta(', 'persistHave_', 'localPartial_',
    'vcachePath_', 'music-cached', 'music-offline', 'music-partial', 'cached=', 'ftruncate(',
    '::unlink(vcachePath_.c_str())', 'avio_open2']) {
    assert.ok(cpp.includes(sym), 'native has ' + sym);
  }
  // mode 2 (video disk cache) no longer unlinks immediately: the file is removed on close.
  assert.ok(cpp.includes('vcachePath_ = path;'));
});

test('2.3: docs keep the v2.3 feature record', () => {
  const readme = read('README.md');
  assert.ok(readme.includes('v2.3'));
  assert.ok(readme.includes('清空视频缓存'));
  assert.ok(read('docs/TESTING.md').includes('v2.3'));
});
