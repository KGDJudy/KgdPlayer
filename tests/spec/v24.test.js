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

test('2.4: main window is no longer restored while the desktop video mini window is active', () => {
  const p3 = read('tools/ui_parts/p3.txt');
  // The bar branch must only restore the main window when no video mini window owns playback.
  assert.ok(p3.includes("if (!this.videoMiniFloat && !this.videoMiniWanted) {"));
  const barIdx = p3.indexOf('await this.floating.hideBar(this.windowState);');
  assert.ok(barIdx > 0);
  const tail = p3.slice(barIdx, barIdx + 700);
  assert.ok(tail.includes('!this.videoMiniFloat && !this.videoMiniWanted'),
    'hideBar branch guards restoreMainWindowIfMinimized');
  assert.ok(tail.includes('this.restoreMainWindowIfMinimized()'));

  // The minimize timer must not depend on the transient videoMiniWanted flag.
  const schedIdx = p3.indexOf('private scheduleMinimizeForVideoMini');
  assert.ok(schedIdx > 0);
  const sched = p3.slice(schedIdx, schedIdx + 520);
  assert.ok(sched.includes('if (!this.videoMiniFloat) { return; }'));
  assert.ok(!sched.includes('!this.videoMiniWanted'));
  assert.ok(sched.includes('this.floating.isVideoMiniShown()'));
  assert.ok(sched.includes('this.doMinimizeMainWindow();'));
});

test('2.4: minimize is verified and retried when it did not take effect', () => {
  const p3 = read('tools/ui_parts/p3.txt');
  assert.ok(p3.includes('private verifyMainWindowMinimized(mw: window.Window, attempt: number): void'));
  assert.ok(p3.includes('mw.getWindowStatus()'));
  assert.ok(p3.includes('st === window.WindowStatusType.MINIMIZE'));
  assert.ok(p3.includes("AppLog.warn('Float', '主窗口尚未最小化（状态 ' + st + '），重试最小化')"));
  assert.ok(p3.includes("AppLog.warn('Float', '主窗口最小化重试后仍未生效（状态 ' + st + '），停止重试')"));
  assert.ok(!p3.includes('mw.hide('), 'Window.hide() is not available in this SDK');
  // doMinimizeMainWindow triggers the verification after minimize() resolves.
  const doIdx = p3.indexOf('private doMinimizeMainWindow');
  const doBody = p3.slice(doIdx, doIdx + 1800);
  assert.ok(doBody.includes('this.verifyMainWindowMinimized(mw, 0)'));
});

test('2.4: RemoteImage decodes preserving the source aspect ratio (no fixed 16:9 / 2:3 stretch)', () => {
  const ri = read('entry/src/main/ets/components/RemoteImage.ets');
  assert.ok(ri.includes('getImageInfo()'));
  assert.ok(ri.includes('const boxW: number = this.wide ? 960 : 360;'));
  assert.ok(ri.includes('Math.min(boxW / sw, boxH / sh)'));
  assert.ok(ri.includes('desiredSize: { width: tw, height: th }'));
  assert.ok(!ri.includes("this.wide ? { width: 960, height: 540 } : { width: 360, height: 540 }"),
    'fixed box decode size that distorted images is gone');
  assert.ok(ri.includes('@Prop posterMode: boolean = false'));
  assert.ok(ri.includes('.blur(38)'));
  assert.ok(ri.includes('ImageFit.Contain'));
  assert.ok(ri.includes('ImageFit.Cover'));
});

test('2.4: hero uses the blurred-poster layout when only a portrait poster exists', () => {
  const p4 = read('tools/ui_parts/p4.txt');
  assert.ok(p4.includes('private heroPosterOnly(): boolean'));
  assert.ok(p4.includes("u.split('w=500').join('w=1280')"));
  assert.ok(p4.includes('posterMode: this.heroPosterOnly(),'));
  assert.ok(p4.includes("this.heroPosterOnly() ? '54%' : '100%'"));
  assert.ok(p4.includes("this.heroPosterOnly() ? '54%' : '68%'"));
  // Resume cards are wide 16:9: prefer the wide backdrop over the portrait poster.
  const resumeIdx = p4.indexOf('ResumeCard({');
  assert.ok(resumeIdx > 0);
  const resume = p4.slice(resumeIdx, resumeIdx + 220);
  assert.ok(resume.includes('artUrl: this.backdropFor(it),'));
  assert.ok(resume.includes('artSourceId: this.backdropSourceFor(it),'));
  // The generated Index.ets is the concatenation of the parts and carries the same changes.
  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.ok(index.includes('private verifyMainWindowMinimized('));
  assert.ok(index.includes('posterMode: this.heroPosterOnly()'));
});

test('2.4: docs and index keep the v2.4 feature record', () => {
  assert.equal(rel.RELEASE_NOTES.length, 1);
  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.ok(index.includes('private verifyMainWindowMinimized('));
  assert.ok(index.includes('posterMode: this.heroPosterOnly()'));
  assert.ok(read('README.md').includes('v2.4'));
});
