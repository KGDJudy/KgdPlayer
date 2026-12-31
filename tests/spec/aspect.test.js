'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const base = process.env.KGD_JS_DIR;
const A = require(path.join(base, 'core/VideoAspect.js'));
const types = require(path.join(base, 'model/Types.js'));

test('video aspect ids, default and labels', () => {
  assert.deepEqual(A.VIDEO_ASPECT_IDS, ['original', 'fill', 'tile', 'stretch']);
  assert.equal(A.DEFAULT_VIDEO_ASPECT, 'original');
  assert.equal(A.VideoAspects.ORIGINAL, 'original');
  assert.equal(A.VideoAspects.FILL, 'fill');
  assert.equal(A.VideoAspects.TILE, 'tile');
  assert.equal(A.VideoAspects.STRETCH, 'stretch');
  assert.equal(A.videoAspectLabel('original'), '原始等比例');
  assert.equal(A.videoAspectShortLabel('original'), '原始');
  assert.equal(A.videoAspectLabel('fill'), '铺满');
  assert.equal(A.videoAspectLabel('tile'), '平铺');
  assert.equal(A.videoAspectLabel('stretch'), '拉伸');
  for (const id of A.VIDEO_ASPECT_IDS) {
    const info = A.videoAspectInfo(id);
    assert.equal(info.id, id);
    assert.ok(info.label.length > 0 && info.detail.length > 0, id + ' has label and detail');
    assert.equal(A.videoAspectLabel(id), info.label);
    assert.equal(A.videoAspectDetail(id), info.detail);
  }
});

test('normalizeVideoAspect falls back to original for unknown / missing values', () => {
  assert.equal(A.normalizeVideoAspect(undefined), 'original');
  assert.equal(A.normalizeVideoAspect(''), 'original');
  assert.equal(A.normalizeVideoAspect('cover'), 'original');
  assert.equal(A.normalizeVideoAspect('ORIGINAL'), 'original');
  for (const id of A.VIDEO_ASPECT_IDS) {
    assert.equal(A.normalizeVideoAspect(id), id);
  }
});

test('nextVideoAspect cycles through all modes and returns to original', () => {
  let cur = A.DEFAULT_VIDEO_ASPECT;
  const seen = [cur];
  for (let i = 0; i < A.VIDEO_ASPECT_IDS.length - 1; i++) {
    cur = A.nextVideoAspect(cur);
    seen.push(cur);
  }
  assert.deepEqual(seen, A.VIDEO_ASPECT_IDS);
  assert.equal(A.nextVideoAspect(cur), 'original');
  assert.equal(A.nextVideoAspect('bogus'), 'fill');
});

test('original keeps the video aspect ratio and letterboxes inside a 1280x720 viewport', () => {
  // 4:3 video inside a 16:9 viewport -> full height 720, width 960, centred horizontally.
  const l = A.computeAspectLayout('original', 1280, 720, 1440, 1080);
  assert.equal(l.mode, 'original');
  assert.equal(l.scaledH, 720);
  assert.equal(l.scaledW, 960);
  assert.equal(l.x, 160);
  assert.equal(l.y, 0);

  // 16:9 video in a 16:9 viewport -> exactly fills it.
  const full = A.computeAspectLayout('original', 1280, 720, 1920, 1080);
  assert.equal(full.scaledW, 1280);
  assert.equal(full.scaledH, 720);
  assert.equal(full.x, 0);
  assert.equal(full.y, 0);

  // Portrait video inside a landscape viewport -> black bars left and right.
  const portrait = A.computeAspectLayout('original', 1280, 720, 720, 1280);
  assert.equal(portrait.scaledH, 720);
  assert.equal(portrait.scaledW, 405);
  assert.equal(portrait.y, 0);
  assert.ok(portrait.x > 0);
  assert.equal(portrait.x, Math.trunc((1280 - 405) / 2));
});

test('fill scales up to cover the viewport and crops the overflow with negative offsets', () => {
  // 4:3 video in 16:9 viewport -> width 1280, height 960, vertically cropped by 120px each side.
  const l = A.computeAspectLayout('fill', 1280, 720, 1440, 1080);
  assert.equal(l.mode, 'fill');
  assert.equal(l.scaledW, 1280);
  assert.equal(l.scaledH, 960);
  assert.equal(l.x, 0);
  assert.equal(l.y, -120);
  // Fills or overflows the viewport in both directions.
  assert.ok(l.scaledW >= 1280 && l.scaledH >= 720);

  // Portrait video in a landscape viewport -> width covers, height overflows.
  const p = A.computeAspectLayout('fill', 1280, 720, 720, 1280);
  assert.equal(p.scaledW, 1280);
  assert.equal(p.scaledH, 2276);
  assert.equal(p.x, 0);
  assert.equal(p.y, -778);
});

test('tile shows 1:1 pixels centred without scaling, cropping or padding as needed', () => {
  // Video larger than the viewport -> negative offset, cropped.
  const big = A.computeAspectLayout('tile', 1280, 720, 1920, 1080);
  assert.equal(big.mode, 'tile');
  assert.equal(big.scaledW, 1920);
  assert.equal(big.scaledH, 1080);
  assert.equal(big.x, -320);
  assert.equal(big.y, -180);

  // Video smaller than the viewport -> positive offset, black around it.
  const small = A.computeAspectLayout('tile', 1280, 720, 640, 360);
  assert.equal(small.scaledW, 640);
  assert.equal(small.scaledH, 360);
  assert.equal(small.x, 320);
  assert.equal(small.y, 180);

  // Exact match.
  const exact = A.computeAspectLayout('tile', 1280, 720, 1280, 720);
  assert.equal(exact.scaledW, 1280);
  assert.equal(exact.x, 0);
  assert.equal(exact.y, 0);
});

test('stretch ignores the aspect ratio and fills the whole viewport', () => {
  const l = A.computeAspectLayout('stretch', 1280, 720, 1440, 1080);
  assert.equal(l.mode, 'stretch');
  assert.equal(l.scaledW, 1280);
  assert.equal(l.scaledH, 720);
  assert.equal(l.x, 0);
  assert.equal(l.y, 0);
});

test('computeAspectLayout normalizes unknown modes to original and handles zero sizes', () => {
  const bogus = A.computeAspectLayout('zoom', 1280, 720, 1920, 1080);
  assert.equal(bogus.mode, 'original');
  assert.equal(bogus.scaledW, 1280);

  const zeroViewport = A.computeAspectLayout('original', 0, 0, 1920, 1080);
  assert.equal(zeroViewport.scaledW, 1920);
  assert.equal(zeroViewport.scaledH, 1080);

  const zeroVideo = A.computeAspectLayout('fill', 1280, 720, 0, 0);
  assert.equal(zeroVideo.scaledW, 1280);
  assert.equal(zeroVideo.scaledH, 720);
});

test('AppSettings defaults to original aspect and normalizes legacy settings', () => {
  const def = types.createDefaultSettings();
  assert.equal(def.videoAspect, 'original');

  const legacy = types.createDefaultSettings();
  delete legacy.videoAspect;
  const migrated = types.normalizeSettings(legacy);
  assert.equal(migrated.videoAspect, 'original');

  const chosen = types.createDefaultSettings();
  chosen.videoAspect = 'stretch';
  assert.equal(types.normalizeSettings(chosen).videoAspect, 'stretch');

  const bad = types.createDefaultSettings();
  bad.videoAspect = 'unknown-mode';
  assert.equal(types.normalizeSettings(bad).videoAspect, 'original');
});
