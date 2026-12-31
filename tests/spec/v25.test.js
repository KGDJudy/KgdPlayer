'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = process.env.KGD_ROOT;

function read(relPath) {
  return fs.readFileSync(path.join(root, relPath), 'utf8');
}

test('2.5: unpinned desktop mini window uses ordinary window stacking instead of TYPE_FLOAT', () => {
  const p1 = read('tools/ui_parts/p1.txt');
  const p3 = read('tools/ui_parts/p3.txt');
  const p7 = read('tools/ui_parts/p7.txt');
  for (const sym of ['desktopMiniNormal', 'videoFullscreen', 'normalRestoreRect', 'normalMiniToken',
    'VIDEO_MINI_WINDOW_W', 'defaultVideoPosition', 'display']) {
    assert.ok(p1.includes(sym), 'p1 has ' + sym);
  }
  // Entering the mini window honours the topmost preference: unpinned goes to the normal window.
  const enterIdx = p3.indexOf('private enterMiniWindow(): void {');
  assert.ok(enterIdx > 0);
  const enter = p3.slice(enterIdx, enterIdx + 1400);
  assert.ok(enter.includes('if (!this.miniTopmost) {'));
  assert.ok(enter.includes('this.enterNormalMiniWindow();'));
  // Toggling topmost off from the float window switches to the main-window mini frame.
  const toggleIdx = p3.indexOf('private toggleMiniTopmost(): void {');
  assert.ok(toggleIdx > 0);
  const toggle = p3.slice(toggleIdx, toggleIdx + 900);
  assert.ok(toggle.includes('this.switchFloatMiniToNormalWindow();'));
  assert.ok(toggle.includes('this.switchNormalMiniToFloatWindow();'));
  assert.ok(toggle.includes('普通窗口层叠'));
  // Normal mini frame: decor hidden, rounded corners, resize + move of the main window itself.
  for (const sym of ['enterNormalMiniWindow(', 'applyNormalMiniFrame(', 'restoreMainWindowFromNormalMini(',
    'leaveNormalMiniWindow(', 'switchFloatMiniToNormalWindow(', 'switchNormalMiniToFloatWindow(',
    'mw.setWindowDecorVisible(false)', 'mw.setWindowDecorVisible(true)',
    'mw.resize(w, h)', 'mw.moveWindowTo(px, py)', 'setWindowTopmost(false)',
    'setWindowCornerRadius(VIDEO_MINI_RADIUS)', "setWindowBackgroundColor('#000000')",
    "setWindowBackgroundColor('#080B14')", 'mw.moveWindowTo(x, y)', 'mw.resize(w, h)',
    'finishMiniDragResize(', 'windowRect']) {
    assert.ok(p3.includes(sym), 'p3 has ' + sym);
  }
  // Drag / resize gestures of the mini chrome move / resize the real main window.
  const dragIdx = p3.indexOf('private updateMiniDrag(');
  assert.ok(dragIdx > 0);
  const drag = p3.slice(dragIdx, dragIdx + 1600);
  assert.ok(drag.includes('if (this.desktopMiniNormal) {'));
  assert.ok(drag.includes('mw.moveWindowTo(x, y)'));
  const resizeIdx = p3.indexOf('private updateMiniResize(');
  assert.ok(resizeIdx > 0);
  const resize = p3.slice(resizeIdx, resizeIdx + 1600);
  assert.ok(resize.includes('if (this.desktopMiniNormal) {'));
  assert.ok(resize.includes('mw.resize(w, h)'));
  // The player host fills the whole shrunken main window (no in-app inset frame / border / shadow).
  assert.ok(p7.includes("this.desktopMiniNormal ? '100%'"));
  assert.ok(p7.includes('this.miniVideoActive() && !this.desktopMiniNormal ?'));
});

test('2.5: closing the mini video window returns to the player and keeps playback running', () => {
  const p3 = read('tools/ui_parts/p3.txt');
  const p8 = read('tools/ui_parts/p8.txt');
  const closeIdx = p3.indexOf('private closeVideoMiniToPlayer(): void {');
  assert.ok(closeIdx > 0);
  const closeFn = p3.slice(closeIdx, closeIdx + 420);
  assert.ok(closeFn.includes('this.exitMiniWindow();'));
  assert.ok(closeFn.includes('this.expandPlayer();'));
  assert.ok(closeFn.includes('继续播放'));
  // Floating mini close command must not stop playback.
  const cmdIdx = p3.indexOf('cmd === FloatCommands.VIDEO_CLOSE');
  assert.ok(cmdIdx > 0);
  const cmd = p3.slice(cmdIdx, cmdIdx + 160);
  assert.ok(cmd.includes('this.closeVideoMiniToPlayer();'));
  assert.ok(!cmd.includes('stopAndClosePlayer'));
  // In-app / non-topmost mini chrome close also exits the mini window instead of stopping.
  const chromeIdx = p8.indexOf('buildMiniVideoChrome() {');
  assert.ok(chromeIdx > 0);
  const chrome = p8.slice(chromeIdx, chromeIdx + 6000);
  const closeTap = chrome.indexOf('this.exitMiniWindow();');
  assert.ok(closeTap > 0, 'mini chrome close returns to the player');
  assert.ok(!chrome.includes('this.stopAndClosePlayer();'), 'mini chrome close no longer stops playback');
  // The floating VideoMini page still sends VIDEO_CLOSE for its close button.
  const miniPage = read('entry/src/main/ets/pages/VideoMini.ets');
  assert.ok(miniPage.includes('FloatCommands.VIDEO_CLOSE'));
});

test('2.5: player top bar replaces minimize/stop with a single close-playback icon', () => {
  const p8 = read('tools/ui_parts/p8.txt');
  const topIdx = p8.indexOf('buildVideoTopBar() {');
  assert.ok(topIdx > 0);
  const top = p8.slice(topIdx, topIdx + 700);
  assert.ok(top.includes("buildIconBtn('closeplay', $r('app.media.ic_close_play'), '关闭播放'"));
  assert.ok(!top.includes('ic_minimize'));
  assert.ok(!top.includes('ic_stop'));
  assert.ok(!top.includes('最小化到悬浮小条'));
  assert.ok(!top.includes('停止播放'));
  const tapIdx = p8.indexOf('private onIconTap(key: string): void {');
  assert.ok(tapIdx > 0);
  const tap = p8.slice(tapIdx, tapIdx + 4200);
  assert.ok(tap.includes("key === 'closeplay'"));
  assert.ok(tap.includes('this.stopAndClosePlayer();'));
  assert.ok(!tap.includes("key === 'stop'"));
  assert.ok(!tap.includes("key === 'minimize'"));
  const f = path.join(root, 'entry/src/main/resources/base/media/ic_close_play.svg');
  assert.ok(fs.existsSync(f), 'ic_close_play.svg exists');
  const svg = fs.readFileSync(f, 'utf8');
  assert.ok(svg.includes('<svg') && svg.includes('viewBox="0 0 24 24"'));
});

test('2.5: fullscreen icon, double click and Enter toggle fullscreen playback', () => {
  const p3 = read('tools/ui_parts/p3.txt');
  const p4 = read('tools/ui_parts/p4.txt');
  const p8 = read('tools/ui_parts/p8.txt');
  // Fullscreen icon in the control bar + tap handler.
  assert.ok(p8.includes("buildIconBtn('fullscreen',"));
  assert.ok(p8.includes("this.videoFullscreen ? $r('app.media.ic_fullscreen_exit') : $r('app.media.ic_fullscreen')"));
  assert.ok(p8.includes("this.videoFullscreen ? '退出全屏' : '全屏'"));
  const tapIdx = p8.indexOf('private onIconTap(key: string): void {');
  const tap = p8.slice(tapIdx, tapIdx + 4200);
  assert.ok(tap.includes("key === 'fullscreen'"));
  assert.ok(tap.includes('this.toggleFullscreen();'));
  // Left mouse button double click on the video picture toggles fullscreen (single click keeps chrome tap).
  assert.ok(p8.includes('GestureGroup(GestureMode.Exclusive,'));
  assert.ok(p8.includes('TapGesture({ count: 2, fingers: 1 })'));
  assert.ok(p8.includes('TapGesture({ count: 1, fingers: 1 })'));
  const overlayIdx = p8.indexOf('buildVideoOverlay() {');
  assert.ok(overlayIdx > 0);
  const overlay = p8.slice(overlayIdx, overlayIdx + 1600);
  assert.ok(overlay.includes('this.toggleFullscreen();'));
  assert.ok(overlay.includes('this.tapVideo();'));
  // Fullscreen state handling: hide decor/bars, extend the layout and toggle playback.
  // v2.7/v2.8: fullscreen geometry is applied explicitly (resize + move, see v27/v28 tests)
  // instead of window.maximize(); v2.8 drops setWindowLayoutFullScreen/setWindowSystemBarEnable
  // which could leave the window in a non-floating state where resize() is rejected.
  for (const sym of ['toggleFullscreen(', 'setVideoFullscreen(', 'restoreAfterFullscreen(',
    'applyFullscreenChrome(', 'applyFullscreenFrame(', 'w.resize(tw, th)', 'w.moveWindowTo(0, 0)',
    'getWindowLimits(', 'setWindowDecorVisible(!on)',
    'if (this.videoFullscreen === on) { return; }',
    '退出全屏播放', '已进入全屏播放']) {
    assert.ok(p3.includes(sym), 'p3 has ' + sym);
  }
  assert.ok(!p3.includes('setWindowLayoutFullScreen('), 'v2.8: layout fullscreen API no longer used');
  assert.ok(!p3.includes('setWindowSystemBarEnable('), 'v2.8: system bar API no longer used');
  assert.ok(!p3.includes('MaximizePresentation.ENTER_IMMERSIVE'), 'v2.7: maximize() is no longer used for fullscreen');
  // Enter key: handler on the root page + focusable root + focus request when opening playback.
  for (const sym of ['onRootKeyEvent(', "event.type !== KeyType.Down", 'event.keyCode',
    'code === 2054 || code === 2119', 'event.stopPropagation()', 'focusControl.requestFocus(\'kgdPlayerRoot\')',
    'focusPlaybackRoot()']) {
    assert.ok(p3.includes(sym), 'p3 has ' + sym);
  }
  assert.ok(p4.includes(".id('kgdPlayerRoot')"));
  assert.ok(p4.includes('.focusable(true)'));
  assert.ok(p4.includes('.onKeyEvent((event: KeyEvent) => {'));
  assert.ok(p4.includes('this.onRootKeyEvent(event);'));
  // Fullscreen exits when the player closes or minimizes; entering mini leaves fullscreen first.
  const stopIdx = p3.indexOf('private stopAndClosePlayer(): void {');
  assert.ok(stopIdx > 0);
  assert.ok(p3.slice(stopIdx, stopIdx + 700).includes('this.setVideoFullscreen(false);'));
  const enterIdx = p3.indexOf('private enterMiniWindow(): void {');
  const enter = p3.slice(enterIdx, enterIdx + 500);
  assert.ok(enter.includes('if (this.videoFullscreen) {'));
  assert.ok(enter.includes('this.setVideoFullscreen(false);'));
  // Icons.
  for (const name of ['ic_fullscreen', 'ic_fullscreen_exit']) {
    const f = path.join(root, 'entry/src/main/resources/base/media', name + '.svg');
    assert.ok(fs.existsSync(f), name + '.svg exists');
    const svg = fs.readFileSync(f, 'utf8');
    assert.ok(svg.includes('<svg') && svg.includes('viewBox="0 0 24 24"'), name + ' is a 24x24 svg');
  }
  // Generated Index.ets carries the changes.
  const index = read('entry/src/main/ets/pages/Index.ets');
  for (const sym of ['switchFloatMiniToNormalWindow', 'closeVideoMiniToPlayer', 'onRootKeyEvent',
    'setVideoFullscreen', "buildIconBtn('closeplay'", "buildIconBtn('fullscreen'"]) {
    assert.ok(index.includes(sym), 'Index.ets has ' + sym);
  }
});
