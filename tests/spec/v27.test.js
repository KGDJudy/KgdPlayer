'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = process.env.KGD_ROOT;
const base = process.env.KGD_JS_DIR;
const Q = require(path.join(base, 'core/PlaybackQuality.js'));
const hp = require(path.join(base, 'playback/HlsPlaylist.js'));

function read(relPath) {
  return fs.readFileSync(path.join(root, relPath), 'utf8');
}

function between(text, startMarker, key) {
  const i = text.indexOf(startMarker);
  assert.ok(i >= 0, 'found ' + startMarker);
  // Slice until the next top-level member that starts with two spaces + 'private ' / '//' comment.
  const rest = text.slice(i + startMarker.length);
  const m = rest.search(/\n  (private |\/\/ ----)/);
  return m > 0 ? rest.slice(0, m) : rest;
}

test('2.7: fullscreen uses explicit window geometry (no maximize) and restores the captured rect', () => {
  const p1 = read('tools/ui_parts/p1.txt');
  const p3 = read('tools/ui_parts/p3.txt');
  for (const sym of ['fullscreenRestoreRect', 'fullscreenRestoreSeq', 'minimizedMainRect', 'windowRectToken']) {
    assert.ok(p1.includes(sym), 'p1 has ' + sym);
  }
  // maximize() is gone: it left the window in a state where resize()/moveWindowTo() fail.
  assert.ok(!p3.includes('MaximizePresentation.ENTER_IMMERSIVE'), 'no immersive maximize');
  assert.ok(!p3.includes('.maximize('), 'no window.maximize() call');
  for (const sym of ['applyFullscreenChrome(', 'applyFullscreenFrame(', 'w.resize(tw, th)', 'w.moveWindowTo(0, 0)',
    'getWindowLimits()', 'applyFullscreenRestoreRect(', 'rectsNear(', 'w.resize(saved.width, saved.height)',
    'w.moveWindowTo(saved.left, saved.top)', 'if (attempt < 4)', 'getWindowStatus()',
    'windowStatusLabel(', '记录全屏前窗口尺寸', 'fullscreenRestoreRect = this.captureWindowRect(w)',
    '退出全屏：已恢复全屏前窗口尺寸', '退出全屏：窗口已回到全屏前尺寸', '退出全屏播放：目标尺寸 ',
    '设置全屏窗口尺寸失败（第 ', '全屏窗口尺寸：系统上限 ']) {
    assert.ok(p3.includes(sym), 'p3 has ' + sym);
  }
  // Entering fullscreen applies chrome then geometry; leaving restores chrome + verified rect.
  const fullscreenFn = between(p3, '  private setVideoFullscreen(on: boolean): void {');
  assert.ok(fullscreenFn.includes('this.applyFullscreenChrome(w, true);'));
  assert.ok(fullscreenFn.includes('this.applyFullscreenFrame(w, seq, 0);'));
  assert.ok(fullscreenFn.includes('this.restoreAfterFullscreen(w, saved, seq);'));
  const frameFn = between(p3, '  private applyFullscreenFrame(w: window.Window, seq: number, attempt: number): void {');
  assert.ok(frameFn.includes('window.WindowStatusType.MAXIMIZE'));
  assert.ok(frameFn.includes('window.WindowStatusType.FULL_SCREEN'));
  assert.ok(frameFn.includes('w.recover()'));
  assert.ok(frameFn.includes('seq !== this.fullscreenRestoreSeq'));
  assert.ok(frameFn.includes('w.getWindowLimits()'));
  assert.ok(frameFn.includes('w.moveWindowTo(0, 0)'));
  assert.ok(frameFn.includes('w.resize(tw, th)'));
  assert.ok(frameFn.includes('if (attempt < 2)'));
  const restoreFn = between(p3, '  private restoreAfterFullscreen(w: window.Window, saved: window.Rect | null, seq: number): void {');
  assert.ok(restoreFn.includes('this.applyFullscreenChrome(w, false);'));
  assert.ok(restoreFn.includes('this.applyFullscreenRestoreRect(w, saved, seq, 0);'));
  // v2.8: the chrome toggle only hides / shows the window decoration. setWindowLayoutFullScreen and
  // setWindowSystemBarEnable are no longer called (they could leave the window non-floating so
  // resize() / moveWindowTo() were rejected and the pre-fullscreen rect could not be restored).
  const chromeFn = between(p3, '  private applyFullscreenChrome(w: window.Window, on: boolean): void {');
  assert.ok(chromeFn.includes('w.setWindowDecorVisible(!on)'));
  assert.ok(chromeFn.includes('切换窗口标题栏失败（'));
  assert.ok(!chromeFn.includes('setWindowLayoutFullScreen'));
  assert.ok(!chromeFn.includes('setWindowSystemBarEnable'));
  assert.ok(!p3.includes('setWindowLayoutFullScreen('), 'no layout-fullscreen API');
  assert.ok(!p3.includes('setWindowSystemBarEnable('), 'no system-bar API');
});

test('2.7: main window rect is captured before minimize and restored when a mini window expands / exits', () => {
  const p3 = read('tools/ui_parts/p3.txt');
  const doMin = between(p3, '  private doMinimizeMainWindow(): void {');
  assert.ok(doMin.includes('this.minimizedMainRect = r;'), 'captures the main window rect before minimize');
  assert.ok(doMin.includes('this.captureWindowRect(mw)'));
  const restoreMini = between(p3, '  private restoreMainWindowIfMinimized(after?: () => void): void {');
  assert.ok(restoreMini.includes('if (after !== undefined) { after(); }'));
  assert.ok(restoreMini.includes('const saved: window.Rect | null = this.minimizedMainRect;'));
  assert.ok(restoreMini.includes('this.applyRestoredMainRect(mw, saved, token, 0, after);'));
  assert.ok(restoreMini.includes('showWindow()'));
  const applyRect = between(p3, '  private applyRestoredMainRect(w: window.Window, saved: window.Rect, token: number, attempt: number,');
  assert.ok(applyRect.includes('done?: () => void): void {'));
  assert.ok(applyRect.includes('token !== this.windowRectToken'));
  assert.ok(applyRect.includes('w.resize(saved.width, saved.height)'));
  assert.ok(applyRect.includes('w.moveWindowTo(saved.left, saved.top)'));
  assert.ok(applyRect.includes('主窗口已恢复为最小化前的尺寸'));
  assert.ok(applyRect.includes('if (done !== undefined) { done(); }'));
  assert.ok(applyRect.includes('} else if (done !== undefined) {'));
  // exitMiniWindow passes the restore callback through; expandMiniToFullscreen enters fullscreen
  // only after the main window is shown again (so the pre-mini geometry is the restore target).
  const exitMini = between(p3, '  private exitMiniWindow(afterRestore?: () => void): void {');
  assert.ok(exitMini.includes('this.restoreMainWindowIfMinimized(afterRestore);'));
  assert.ok(exitMini.includes('this.leaveNormalMiniWindow(afterRestore);'));
  assert.ok(exitMini.includes('if (afterRestore !== undefined) { afterRestore(); }'));
  const expandFn = between(p3, '  private expandMiniToFullscreen(): void {');
  assert.ok(expandFn.includes('this.exitMiniWindow(() => {'));
  assert.ok(expandFn.includes('if (token === this.miniExpandToken) { enterFullscreen(160); }'));
  assert.ok(expandFn.includes('enterFullscreen(160);'));
  assert.ok(expandFn.includes('this.expandPlayer();'));
  // Non-topmost mini window restore uses the same verified restore path and waits for it.
  assert.ok(p3.includes('this.applyRestoredMainRect(mw, r, token, 0, after);'));
  assert.ok(p3.includes('private restoreMainWindowFromNormalMini(after?: () => void): void {'));
  assert.ok(p3.includes('private leaveNormalMiniWindow(after?: () => void): void {'));
  const beginMini = between(p3, '  private beginNormalMiniState(): void {');
  assert.ok(beginMini.includes('this.windowRectToken++;'));
});

test('2.8: Emby / Jellyfin playback is direct play only (server-side transcode removed)', () => {
  const emby = read('entry/src/main/ets/core/EmbyClient.ets');
  const types = read('entry/src/main/ets/model/Types.ets');
  const provider = read('entry/src/main/ets/core/Provider.ets');
  const p3 = read('tools/ui_parts/p3.txt');
  const index = read('entry/src/main/ets/pages/Index.ets');
  // Interface stays compatible (PlayerEngine still passes a start hint), descriptor carries offset.
  assert.ok(types.includes('startOffsetMs?: number;'));
  assert.ok(provider.includes('playback(item: MediaItem, transcode: boolean, startMs?: number): Promise<PlaybackDescriptor>;'));
  assert.ok(emby.includes('async playback(item: MediaItem, transcode: boolean, startMs?: number): Promise<PlaybackDescriptor>'));
  // Client: no PlaybackInfo / master.m3u8 negotiation, no transcode quality params, no StartTimeTicks.
  for (const gone of ['negotiateTranscode', 'PlaybackInfo', 'StartTimeTicks', 'master.m3u8',
    'embyQualityParams', 'transcodeStartMs', 'transcode/m3u8']) {
    assert.ok(!emby.includes(gone), 'EmbyClient no longer has ' + gone);
  }
  // Every listed item is marked non-transcodable so the UI hides quality / transcode entries.
  assert.ok(emby.includes('private directItems(json: Object | null): MediaItem[] {'));
  assert.ok(emby.includes('items[i].transcodable = false;'));
  assert.ok(emby.includes("'static': 'true'"));
  assert.ok(emby.includes("'/Videos/' + itemId + '/stream'"));
  assert.ok(emby.includes("'/Audio/' + itemId + '/stream'"));
  assert.ok(emby.includes('isHls: false,'));
  assert.ok(emby.includes('transcoded: false,'));
  assert.ok(emby.includes('canTranscode: false,'));
  assert.ok(emby.includes('startOffsetMs: 0'));
  assert.ok(emby.includes('transcode=false'));
  assert.ok(emby.includes('bitrate: item.bitrate === undefined ? 0 : item.bitrate'));
  // Generic player transcode / offset machinery stays for fnOS / Plex (unaffected by Emby).
  assert.ok(p3.includes('startOverrideMs: number = -1'));
  assert.ok(p3.includes('desc = await remote.playback(item, transcode, startHintMs);'));
  assert.ok(p3.includes('this.transcodeOffsetMs = off;'));
  assert.ok(p3.includes('private isTranscodeRestartSeek(): boolean {'));
  assert.ok(p3.includes('private seekPlaybackTo(targetMs: number): void {'));
  for (const sym of ['transcodeOffsetMs', 'seekPlaybackTo', 'isTranscodeRestartSeek', 'startOverrideMs']) {
    assert.ok(index.includes(sym), 'Index.ets has ' + sym);
  }
  // Player quality button is only shown for sources that still support server transcode.
  const p8 = read('tools/ui_parts/p8.txt');
  assert.ok(p8.includes('private canSwitchMode(): boolean {'));
  assert.ok(p8.includes('if (this.canSwitchMode()) {'));
  assert.ok(p8.includes("this.buildIconBtn('quality',"));
  // HLS preflight keeps session / position params when resolving the variant playlist.
  const master = '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\nhls1/main/0.m3u8\n';
  const reqUrl = 'http://h:8096/videos/5/master.m3u8?MediaSourceId=ms&PlaySessionId=ps&DeviceId=d&StartTimeTicks=3390000&api_key=k';
  assert.equal(hp.resolveHlsPlaybackUrl(master, reqUrl, 'api_key', 'k'),
    'http://h:8096/videos/5/hls1/main/0.m3u8?PlaySessionId=ps&MediaSourceId=ms&DeviceId=d&StartTimeTicks=3390000&api_key=k');
});

test('2.7: Emby Web style bitrate quality ladder (4K / 1080p) with a source-aware menu', () => {
  // Presets and labels.
  for (const id of ['2160p-200', '2160p-160', '2160p-140', '2160p-120', '2160p-100', '2160p-80',
    '2160p-60', '2160p-40', '1080p-60', '1080p-50', '1080p-40', '1080p-30', '1080p-25', '1080p-20',
    '1080p-15', '1080p-12', '1080p-10', '1080p-8', '1080p-6', '1080p-5']) {
    assert.ok(Q.VIDEO_QUALITY_IDS.includes(id), 'ladder has ' + id);
    assert.equal(Q.normalizeVideoQuality(id), id);
  }
  assert.equal(Q.videoQualityLabel('2160p-200'), '4K - 200 Mbps');
  assert.equal(Q.videoQualityLabel('1080p-5'), '1080p - 5 Mbps');
  const q4k = Q.videoQualityInfo('2160p-100');
  assert.equal(q4k.maxWidth, 3840);
  assert.equal(q4k.maxHeight, 2160);
  assert.equal(q4k.videoBitrate, 100000000);
  assert.equal(q4k.maxStreamingBitrate, 100000000);
  const qfhd = Q.videoQualityInfo('1080p-8');
  assert.equal(qfhd.maxWidth, 1920);
  assert.equal(qfhd.maxHeight, 1080);
  assert.equal(qfhd.videoBitrate, 8000000);
  assert.deepEqual(Q.embyQualityParams('1080p-20'), {
    MaxWidth: '1920', MaxHeight: '1080', VideoBitRate: '20000000', MaxStreamingBitrate: '20000000'
  });

  // Menu depends on the source height (like the Emby Web player).
  const uhd = Q.videoQualityMenuIds(2160, 'auto');
  assert.equal(uhd[0], 'auto');
  assert.ok(uhd.includes('2160p-200') && uhd.includes('2160p-40'));
  assert.ok(uhd.includes('1080p-60') && uhd.includes('1080p-5'));
  const fhd = Q.videoQualityMenuIds(1080, 'auto');
  assert.ok(!fhd.includes('2160p-200'), '1080p source has no 4K presets');
  assert.ok(fhd.includes('1080p-60') && fhd.includes('1080p-5'));
  assert.ok(fhd.includes('720p') && fhd.includes('360p'));
  const hd = Q.videoQualityMenuIds(720, 'auto');
  assert.ok(!hd.includes('1080p-60'), '720p source has no 1080p ladder');
  assert.deepEqual(hd, ['auto', '720p', '480p', '360p']);
  // A legacy / active preset that is not part of the list stays selectable.
  const legacy = Q.videoQualityMenuIds(1080, '2160p');
  assert.equal(legacy[legacy.length - 1], '2160p');

  // UI: scrollable menu built from videoQualityMenuIds + hint text.
  const p8 = read('tools/ui_parts/p8.txt');
  const p1 = read('tools/ui_parts/p1.txt');
  assert.ok(p1.includes('videoQualityMenuIds'));
  assert.ok(p8.includes('ForEach(videoQualityMenuIds(this.videoH, this.settings.videoQuality), (id: string) => {'));
  assert.ok(p8.includes('Scroll() {'));
  assert.ok(p8.includes('constraintSize({ maxHeight: 430 })'));
  // v2.8: the panel is only reachable for sources that keep server transcode (fnOS / Plex);
  // Emby / Jellyfin are direct play only.
  assert.ok(p8.includes('服务端转码的分辨率与码率'));
  assert.ok(p8.includes('Emby / Jellyfin 为直连播放'));
});

