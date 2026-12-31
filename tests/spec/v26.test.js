'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = process.env.KGD_ROOT;

function read(relPath) {
  return fs.readFileSync(path.join(root, relPath), 'utf8');
}

test('2.6: exiting fullscreen restores the pre-fullscreen window size and position', () => {
  const p1 = read('tools/ui_parts/p1.txt');
  const p3 = read('tools/ui_parts/p3.txt');
  for (const sym of ['fullscreenRestoreRect', 'fullscreenRestoreSeq', 'miniExpandToken']) {
    assert.ok(p1.includes(sym), 'p1 has ' + sym);
  }
  // Capture the window rect before maximizing; verify / restore it after recover().
  for (const sym of ['captureWindowRect(', 'windowRect', 'fullscreenRestoreRect = this.captureWindowRect(w)',
    'applyFullscreenRestoreRect(', 'w.resize(saved.width, saved.height)', 'w.moveWindowTo(saved.left, saved.top)',
    'restoreAfterFullscreen(w: window.Window, saved: window.Rect | null, seq: number)',
    '退出全屏：已恢复全屏前窗口尺寸', '记录全屏前窗口尺寸', 'fullscreenRestoreSeq']) {
    assert.ok(p3.includes(sym), 'p3 has ' + sym);
  }
  const exitIdx = p3.indexOf('const saved: window.Rect | null = this.fullscreenRestoreRect;');
  assert.ok(exitIdx > 0, 'exit path reads the saved rect');
  const exit = p3.slice(exitIdx, exitIdx + 1500);
  assert.ok(exit.includes('this.restoreAfterFullscreen(w, saved, seq)'));
  assert.ok(p3.includes('w.recover()'), 'recover() is still used for windows left maximized / full screen');
  assert.ok(p3.includes('applyFullscreenFrame('), 'v2.7: explicit fullscreen geometry');
  // Pending restore checks are invalidated when entering fullscreen again / entering a mini window.
  const enterMiniIdx = p3.indexOf('private enterMiniWindow(): void {');
  assert.ok(p3.slice(enterMiniIdx, enterMiniIdx + 400).includes('this.miniExpandToken++;'));
  const applyIdx = p3.indexOf('private applyFullscreenRestoreRect(');
  assert.ok(applyIdx > 0);
  const apply = p3.slice(applyIdx, applyIdx + 2200);
  assert.ok(apply.includes('seq !== this.fullscreenRestoreSeq'));
  assert.ok(apply.includes('if (attempt < 4)'));
});

test('2.6: mini window expand icon, double click and Enter enter fullscreen; Esc / double click exits', () => {
  const p3 = read('tools/ui_parts/p3.txt');
  const p8 = read('tools/ui_parts/p8.txt');
  const mini = read('entry/src/main/ets/pages/VideoMini.ets');
  // Expanding any mini window (float / normal / in-app) returns to the player and enters fullscreen.
  const expandIdx = p3.indexOf('private expandMiniToFullscreen(): void {');
  assert.ok(expandIdx > 0);
  const expand = p3.slice(expandIdx, expandIdx + 2400);
  assert.ok(expand.includes('this.exitMiniWindow('));
  assert.ok(expand.includes('this.setVideoFullscreen(true);'));
  assert.ok(expand.includes('小窗展开：返回主窗口并进入全屏播放'));
  // Floating mini command: VIDEO_EXPAND now goes to fullscreen.
  const cmdIdx = p3.indexOf('cmd === FloatCommands.VIDEO_EXPAND');
  assert.ok(cmdIdx > 0);
  const cmd = p3.slice(cmdIdx, cmdIdx + 130);
  assert.ok(cmd.includes('this.expandMiniToFullscreen();'));
  assert.ok(!cmd.includes('this.exitMiniWindow();'));
  // In-app / normal mini chrome expand button + double click on the mini overlay.
  const chromeIdx = p8.indexOf('buildMiniVideoChrome() {');
  const chrome = p8.slice(chromeIdx, chromeIdx + 6000);
  assert.ok(chrome.includes('⛶ 全屏'));
  assert.ok(chrome.includes('this.expandMiniToFullscreen();'));
  const overlayIdx = p8.indexOf('buildVideoOverlay() {');
  const overlay = p8.slice(overlayIdx, overlayIdx + 1400);
  assert.ok(overlay.includes('this.expandMiniToFullscreen();'));
  assert.ok(overlay.includes('if (this.miniMode || this.desktopMiniNormal) {'));
  // Enter inside a mini window expands to fullscreen; Esc exits fullscreen; double click exists.
  const keyIdx = p3.indexOf('private onRootKeyEvent(event: KeyEvent): void {');
  assert.ok(keyIdx > 0);
  const keyFn = p3.slice(keyIdx, keyIdx + 1600);
  assert.ok(keyFn.includes('if (this.miniMode || this.desktopMiniNormal || this.videoMiniFloat) {'));
  assert.ok(keyFn.includes('this.expandMiniToFullscreen();'));
  assert.ok(keyFn.includes('code === 2070 && this.videoFullscreen'));
  assert.ok(keyFn.includes('this.setVideoFullscreen(false);'));
  assert.ok(p8.includes('TapGesture({ count: 2, fingers: 1 })'));
  // Floating VideoMini page: double click / Enter -> VIDEO_EXPAND; keyboard focus is requested.
  for (const sym of ['FloatCommands.VIDEO_EXPAND', 'TapGesture({ count: 2, fingers: 1 })',
    'TapGesture({ count: 1, fingers: 1 })', "id('kgdMiniRoot')", '.focusable(true)', '.onKeyEvent(',
    "focusControl.requestFocus('kgdMiniRoot')", 'onMiniKeyEvent(', 'code === 2054 || code === 2119']) {
    assert.ok(mini.includes(sym), 'VideoMini.ets has ' + sym);
  }
});

test('2.6: smoother software playback (decode-ahead queue, threaded swscale, cached surface mmap)', () => {
  const cpp = read('entry/src/main/cpp/kgd_player_native.cpp');
  // Decode-ahead frame queue: enqueue without blocking, pump frames on the clock separately.
  for (const sym of ['QueuedVideoFrame', 'kVideoQueueAhead', 'enqueueVideoFrame(', 'pumpVideoFrames(',
    'clearVideoQueue()', 'pumpVideoFrames(false)', 'pumpVideoFrames(true)', 'pumpVideoFrames(true);',
    'av_frame_ref(qf, f)', 'clearVideoQueue();']) {
    assert.ok(cpp.includes(sym), 'native has ' + sym);
  }
  assert.ok(!cpp.includes('presentVideoFrame('), 'old blocking per-frame presentation removed');
  // Multi-threaded FFmpeg 9 swscale graph API with legacy fallback.
  for (const sym of ['scaleFrameRgba(', 'sws_alloc_context()', 'c->threads = th;', 'SWS_SCALE_POINT : SWS_SCALE_BILINEAR;',
    'sws_scale_frame(swsf_, swsDst_, f)', 'swsfFailed_', 'sws_scale_frame failed (%d); falling back to legacy swscale',
    'sws_free_context(&swsf_)', 'swsDst_ = av_frame_alloc()', 'sws-mt ']) {
    assert.ok(cpp.includes(sym), 'native has ' + sym);
  }
  assert.ok(cpp.includes('SWS_FAST_BILINEAR'), 'legacy swscale fallback kept');
  // Surface buffers keep their mmap mapping across frames (no per-frame munmap/remap).
  for (const sym of ['winMapCache_', 'WinMapEntry', 'releaseWinMaps()', 'mb.mapped = false']) {
    assert.ok(cpp.includes(sym), 'native has ' + sym);
  }
  assert.ok(!cpp.includes('if (mb.mapped) { munmap(mb.base, mb.mapSize); }'), 'no per-frame munmap');
  assert.ok(cpp.includes('releaseWinMaps();'), 'maps are released when the surface is recreated');
});

test('2.6: generated Index.ets and VideoMini carry the new behavior', () => {
  const index = read('entry/src/main/ets/pages/Index.ets');
  for (const sym of ['expandMiniToFullscreen', 'applyFullscreenRestoreRect', 'fullscreenRestoreRect']) {
    assert.ok(index.includes(sym), 'Index.ets has ' + sym);
  }
  // The packaged native library exists and is the rebuilt one (non-empty).
  const so = path.join(root, 'entry/libs/x86_64/libkgdplayer_native.so');
  assert.ok(fs.existsSync(so), 'native library exists');
  assert.ok(fs.statSync(so).size > 1024 * 1024, 'native library is not a stub');
});
