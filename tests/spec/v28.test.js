'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = process.env.KGD_ROOT;
const base = process.env.KGD_JS_DIR;
const types = require(path.join(base, 'model/Types.js'));

function read(relPath) {
  return fs.readFileSync(path.join(root, relPath), 'utf8');
}

function between(text, startMarker, endMarker) {
  const i = text.indexOf(startMarker);
  assert.ok(i >= 0, 'found ' + startMarker);
  const rest = text.slice(i + startMarker.length);
  const m = endMarker !== undefined
    ? rest.indexOf(endMarker)
    : rest.search(/\n  (private |\/\/ ----)/);
  assert.ok(m >= 0, 'found end of ' + startMarker);
  return rest.slice(0, m);
}

test('2.8: Emby / Jellyfin is direct play only — server transcode code removed', () => {
  const emby = read('entry/src/main/ets/core/EmbyClient.ets');
  for (const gone of ['negotiateTranscode', 'PlaybackInfo', 'StartTimeTicks', 'master.m3u8',
    'embyQualityParams', 'transcodeStartMs']) {
    assert.ok(!emby.includes(gone), 'EmbyClient no longer contains ' + gone);
  }
  // Every Emby / Jellyfin item is marked non-transcodable, so the player hides quality / transcode UI.
  assert.ok(emby.includes('private directItems(json: Object | null): MediaItem[] {'));
  assert.ok(emby.includes('items[i].transcodable = false;'));
  const playback = between(emby, '  async playback(item: MediaItem, transcode: boolean, startMs?: number): Promise<PlaybackDescriptor> {',
    '\n  async lyrics(');
  assert.ok(playback.includes("'static': 'true'"));
  assert.ok(playback.includes("'/Videos/' + itemId + '/stream'"));
  assert.ok(playback.includes("'/Audio/' + itemId + '/stream'"));
  assert.ok(playback.includes("'MediaSourceId': mediaSourceId"));
  assert.ok(playback.includes("'PlaySessionId': 'kgdplayer-' + this.source.deviceId"));
  assert.ok(playback.includes('isHls: false'));
  assert.ok(playback.includes('transcoded: false'));
  assert.ok(playback.includes('canTranscode: false'));
  assert.ok(playback.includes('startOffsetMs: 0'));
  assert.ok(playback.includes("transcode=false"));
  assert.ok(!playback.includes('startMs'), 'playback ignores the transcode start hint');
  assert.ok(!playback.includes('quality'), 'playback has no quality parameter');
  // Player quality / transcode switch buttons only appear for sources that can transcode.
  const p8 = read('tools/ui_parts/p8.txt');
  assert.ok(p8.includes('private canSwitchMode(): boolean {'));
  assert.ok(p8.includes('return d !== null && i !== null && d.canTranscode;'));
  const qIdx = p8.indexOf("this.buildIconBtn('quality',");
  assert.ok(qIdx > 0);
  assert.ok(p8.slice(qIdx - 120, qIdx).includes('if (this.canSwitchMode()) {'));
  const swIdx = p8.indexOf("this.buildIconBtn('switch',");
  assert.ok(swIdx > 0);
  assert.ok(p8.slice(swIdx - 120, swIdx).includes('if (this.canSwitchMode()) {'));
});

test('2.8: settings video quality block removed, quality defaults to auto with one-time reset', () => {
  const p7 = read('tools/ui_parts/p7.txt');
  assert.ok(!p7.includes('在线视频画质'));
  assert.ok(!p7.includes('VIDEO_QUALITY_IDS'));
  assert.ok(!p7.includes('setVideoQuality('), 'settings page no longer edits the quality preset');
  assert.ok(p7.includes('qualityAutoResetV28: true'));

  const def = types.createDefaultSettings();
  assert.equal(def.videoQuality, 'auto');
  assert.equal(def.qualityAutoResetV28, true);
  // Old persisted settings (without the v2.8 marker) reset a previously chosen preset to auto once.
  const old = types.normalizeSettings({ videoQuality: '1080p-40', qualityDefaultAuto: true });
  assert.equal(old.videoQuality, 'auto');
  assert.equal(old.qualityAutoResetV28, true);
  // After the marker is saved the value persists (fnOS / Plex keep manual transcode presets).
  const kept = types.normalizeSettings({ videoQuality: '1080p-40', qualityAutoResetV28: true });
  assert.equal(kept.videoQuality, '1080p-40');
});

test('2.8: fullscreen only toggles window decoration, applies explicit geometry and logs every step', () => {
  const p3 = read('tools/ui_parts/p3.txt');
  assert.ok(!p3.includes('setWindowLayoutFullScreen('), 'no layout-fullscreen API');
  assert.ok(!p3.includes('setWindowSystemBarEnable('), 'no system-bar API');
  assert.ok(!p3.includes('.maximize('), 'no window.maximize()');
  assert.ok(!p3.includes('MaximizePresentation.ENTER_IMMERSIVE'));

  const chrome = between(p3, '  private applyFullscreenChrome(w: window.Window, on: boolean): void {',
    '\n  // Fullscreen geometry is applied explicitly');
  assert.ok(chrome.includes('w.setWindowDecorVisible(!on);'));
  assert.ok(chrome.includes('切换窗口标题栏失败（'));
  assert.ok(!chrome.includes('setWindowLayoutFullScreen'));
  assert.ok(!chrome.includes('setWindowSystemBarEnable'));

  const frame = between(p3, '  private applyFullscreenFrame(w: window.Window, seq: number, attempt: number): void {',
    '\n  private rectsNear(');
  assert.ok(frame.includes('w.getWindowLimits()'));
  assert.ok(frame.includes('lim.maxWidth'));
  assert.ok(frame.includes('lim.maxHeight'));
  assert.ok(frame.includes('w.moveWindowTo(0, 0)'));
  assert.ok(frame.includes('w.resize(tw, th)'));
  assert.ok(frame.includes('if (attempt < 2)'));
  assert.ok(frame.includes('}, 240);'));
  assert.ok(frame.includes('全屏窗口尺寸：系统上限 '));
  assert.ok(frame.includes('全屏播放：窗口已铺满屏幕 '));
  assert.ok(frame.includes('设置全屏窗口尺寸失败（第 '));

  const fsFn = between(p3, '  private setVideoFullscreen(on: boolean): void {',
    '\n  private windowStatusOf(');
  assert.ok(fsFn.includes('全屏切换跳过：未取得主窗口引用'));
  assert.ok(fsFn.includes('记录全屏前窗口尺寸：'));
  assert.ok(fsFn.includes('记录全屏前窗口尺寸失败：windowRect 不可用'));
  assert.ok(fsFn.includes('退出全屏播放：目标尺寸 '));
  assert.ok(fsFn.includes('this.applyFullscreenChrome(w, true);'));
  assert.ok(fsFn.includes('this.applyFullscreenFrame(w, seq, 0);'));
  assert.ok(fsFn.includes('this.restoreAfterFullscreen(w, saved, seq);'));

  const restore = between(p3, '  private restoreAfterFullscreen(w: window.Window, saved: window.Rect | null, seq: number): void {',
    '\n  private applyFullscreenRestoreRect(');
  assert.ok(restore.includes('this.applyFullscreenChrome(w, false);'));
  assert.ok(restore.includes('this.applyFullscreenRestoreRect(w, saved, seq, 0);'));
  assert.ok(restore.includes('退出全屏：未记录全屏前尺寸，跳过窗口矩形还原'));

  const restoreRect = between(p3, '  private applyFullscreenRestoreRect(w: window.Window, saved: window.Rect, seq: number, attempt: number): void {',
    '\n  // Expanding a mini window');
  assert.ok(restoreRect.includes('this.rectsNear(cur, saved)'));
  assert.ok(restoreRect.includes('退出全屏：当前窗口 '));
  assert.ok(restoreRect.includes('w.resize(saved.width, saved.height)'));
  assert.ok(restoreRect.includes('w.moveWindowTo(saved.left, saved.top)'));
  assert.ok(restoreRect.includes('退出全屏：已恢复全屏前窗口尺寸 '));
  assert.ok(restoreRect.includes('恢复全屏前窗口尺寸失败（第 '));
  assert.ok(restoreRect.includes('退出全屏：窗口已回到全屏前尺寸 '));
  assert.ok(restoreRect.includes('if (attempt < 4)'));
  assert.ok(restoreRect.includes('}, 260);'));
});

test('2.8: mini window expands to fullscreen only after the main window rect is restored', () => {
  const p3 = read('tools/ui_parts/p3.txt');
  assert.ok(p3.includes('private restoreMainWindowIfMinimized(after?: () => void): void {'));
  assert.ok(p3.includes('private restoreMainWindowFromNormalMini(after?: () => void): void {'));
  assert.ok(p3.includes('private leaveNormalMiniWindow(after?: () => void): void {'));
  assert.ok(p3.includes('private applyRestoredMainRect(w: window.Window, saved: window.Rect, token: number, attempt: number,'));
  assert.ok(p3.includes('done?: () => void): void {'));

  const min = between(p3, '  private restoreMainWindowIfMinimized(after?: () => void): void {',
    '\n  // Verifies the main window returned');
  assert.ok(min.includes('this.applyRestoredMainRect(mw, saved, token, 0, after);'));

  const normal = between(p3, '  private restoreMainWindowFromNormalMini(after?: () => void): void {',
    '\n  // Leaves the non-topmost desktop mini window');
  assert.ok(normal.includes('this.applyRestoredMainRect(mw, r, token, 0, after);'));
  assert.ok(normal.includes('if (after !== undefined) { after(); }'));

  const leave = between(p3, '  private leaveNormalMiniWindow(after?: () => void): void {',
    '\n  // User toggled 置顶 OFF');
  assert.ok(leave.includes('this.restoreMainWindowFromNormalMini(after);'));

  const exitMini = between(p3, '  private exitMiniWindow(afterRestore?: () => void): void {',
    '\n  private toggleMiniTopmost(');
  assert.ok(exitMini.includes('this.leaveNormalMiniWindow(afterRestore);'));
  assert.ok(exitMini.includes('this.restoreMainWindowIfMinimized(afterRestore);'));

  const applyRect = between(p3, '  private applyRestoredMainRect(w: window.Window, saved: window.Rect, token: number, attempt: number,',
    '\n  private initFloatingWindows(');
  assert.ok(applyRect.includes('if (done !== undefined) { done(); }'));
  assert.ok(applyRect.includes('} else if (done !== undefined) {'));
  assert.ok(applyRect.includes('this.applyRestoredMainRect(w, saved, token, next, done);'));
  assert.ok(applyRect.includes('恢复主窗口最小化前尺寸：当前 '));
  assert.ok(applyRect.includes('恢复主窗口最小化前尺寸失败（第 '));

  const expand = between(p3, '  private expandMiniToFullscreen(): void {',
    '\n  private focusPlaybackRoot(');
  assert.ok(expand.includes('if (token === this.miniExpandToken) { enterFullscreen(160); }'));
  assert.ok(expand.includes('this.exitMiniWindow(() => {'));
  assert.ok(expand.includes('this.expandPlayer();'));
  assert.ok(!expand.includes('enterFullscreen(220)'));
});
