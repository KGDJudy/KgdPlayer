'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const base = process.env.KGD_JS_DIR;
const fp = require(path.join(base, 'floating/FloatingProtocol.js'));

test('floating window names, pages, events and commands are well-formed and unique', () => {
  assert.equal(fp.FloatWindows.BAR_NAME, 'kgdplayer_float_bar');
  assert.equal(fp.FloatWindows.LYRIC_NAME, 'kgdplayer_desktop_lyrics');
  assert.equal(fp.FloatWindows.BAR_PAGE, 'pages/FloatBar');
  assert.equal(fp.FloatWindows.LYRIC_PAGE, 'pages/DesktopLyrics');
  const events = Object.values(fp.FloatEvents);
  assert.equal(new Set(events).size, events.length);
  assert.equal(new Set(events).size, 4);
  const cmds = Object.values(fp.FloatCommands);
  assert.equal(new Set(cmds).size, cmds.length);
  assert.ok(cmds.length >= 12);
  for (const c of cmds) { assert.ok(c.length > 0); }
});

test('window sizes equal the card size (v1.0.4: no outer shadow ring / frame)', () => {
  assert.equal(fp.FLOAT_CARD_PAD, 0);
  assert.equal(fp.FLOAT_BAR_WINDOW_W, fp.FLOAT_BAR_CONTENT_W + 2 * fp.FLOAT_CARD_PAD);
  assert.equal(fp.FLOAT_BAR_WINDOW_H, fp.FLOAT_BAR_CONTENT_H + 2 * fp.FLOAT_CARD_PAD);
  assert.equal(fp.LYRIC_WINDOW_W, fp.LYRIC_CONTENT_W + 2 * fp.FLOAT_CARD_PAD);
  assert.equal(fp.LYRIC_WINDOW_H, fp.LYRIC_CONTENT_H + 2 * fp.FLOAT_CARD_PAD);
  assert.equal(fp.FLOAT_BAR_WINDOW_W, 640);
  assert.equal(fp.FLOAT_BAR_WINDOW_H, 84);
  assert.equal(fp.LYRIC_WINDOW_W, 620);
  assert.equal(fp.LYRIC_WINDOW_H, 118);
  assert.equal(fp.FLOAT_BAR_RADIUS, 20);
  assert.equal(fp.LYRIC_RADIUS, 22);
});

test('clampCoord and clampWindowPosition keep windows inside the screen', () => {
  assert.equal(fp.clampCoord(5, 8, 100), 8);
  assert.equal(fp.clampCoord(150, 8, 100), 100);
  assert.equal(fp.clampCoord(50, 8, 100), 50);
  assert.equal(fp.clampCoord(50, 100, 50), 100, 'degenerate range keeps the lower bound');

  const p = fp.clampWindowPosition(-500, -500, 640, 84, 1920, 1080);
  assert.equal(p.x, fp.FLOAT_EDGE_PAD);
  assert.equal(p.y, fp.FLOAT_EDGE_PAD);
  const q = fp.clampWindowPosition(99999, 99999, 640, 84, 1920, 1080);
  assert.equal(q.x, 1920 - 640 - fp.FLOAT_EDGE_PAD);
  assert.equal(q.y, 1080 - 84 - fp.FLOAT_EDGE_PAD);
  assert.ok(fp.clampWindowPosition(400.4, 300.6, 640, 84, 1920, 1080).x === 400);
  assert.ok(fp.clampWindowPosition(400.4, 300.6, 640, 84, 1920, 1080).y === 301);
});

test('default positions: bar bottom-right, lyrics top-center, both clamped on small screens', () => {
  const bar = fp.defaultBarPosition(1920, 1080, 640, 84);
  assert.equal(bar.x, 1920 - 640 - fp.FLOAT_BAR_MARGIN_RIGHT);
  assert.equal(bar.y, 1080 - 84 - fp.FLOAT_BAR_MARGIN_BOTTOM);
  const lyric = fp.defaultLyricPosition(1920, 1080, 620, 118);
  assert.equal(lyric.x, Math.round((1920 - 620) / 2));
  assert.equal(lyric.y, fp.LYRIC_DEFAULT_TOP);

  const tinyBar = fp.defaultBarPosition(640, 400, 640, 84);
  assert.equal(tinyBar.x, fp.FLOAT_EDGE_PAD, 'wider than the screen: pinned to the left edge');
  assert.equal(tinyBar.y, 400 - 84 - fp.FLOAT_BAR_MARGIN_BOTTOM);
  const tinyLyric = fp.defaultLyricPosition(600, 100, 620, 118);
  assert.ok(tinyLyric.x >= fp.FLOAT_EDGE_PAD);
  assert.ok(tinyLyric.y >= fp.FLOAT_EDGE_PAD);
});

test('resolveWindowPosition prefers the saved position but clamps it back on screen', () => {
  const def = { x: 100, y: 200 };
  const fresh = fp.resolveWindowPosition(false, 900, 900, def, 640, 84, 1920, 1080);
  assert.deepEqual(fresh, { x: 100, y: 200 });
  const saved = fp.resolveWindowPosition(true, 300, 400, def, 640, 84, 1920, 1080);
  assert.deepEqual(saved, { x: 300, y: 400 });
  const off = fp.resolveWindowPosition(true, 5000, -80, def, 640, 84, 1920, 1080);
  assert.deepEqual(off, { x: 1920 - 640 - fp.FLOAT_EDGE_PAD, y: fp.FLOAT_EDGE_PAD });
});

test('wantDesktopLyrics: only while music is active and the setting is on', () => {
  assert.equal(fp.wantDesktopLyrics(true, true, 'playing'), true);
  assert.equal(fp.wantDesktopLyrics(true, true, 'paused'), true);
  assert.equal(fp.wantDesktopLyrics(true, true, 'preparing'), true);
  assert.equal(fp.wantDesktopLyrics(true, true, 'ready'), true);
  assert.equal(fp.wantDesktopLyrics(true, true, 'completed'), true);
  assert.equal(fp.wantDesktopLyrics(true, true, 'idle'), false);
  assert.equal(fp.wantDesktopLyrics(true, true, 'stopped'), false);
  assert.equal(fp.wantDesktopLyrics(true, true, 'error'), false);
  assert.equal(fp.wantDesktopLyrics(true, false, 'playing'), false, 'video never shows desktop lyrics');
  assert.equal(fp.wantDesktopLyrics(false, true, 'playing'), false);
});

test('barModeFor, defaults and command (de)serialisation', () => {
  assert.equal(fp.barModeFor(true), fp.FloatModes.AUDIO);
  assert.equal(fp.barModeFor(false), fp.FloatModes.VIDEO);

  const bar = fp.createDefaultBarSnapshot();
  assert.equal(bar.locked, false);
  assert.equal(bar.progress, 0);
  assert.equal(bar.squareCorners, false);
  assert.ok(bar.title.length > 0);
  const lyr = fp.createDefaultLyricSnapshot();
  assert.equal(lyr.locked, false);
  assert.equal(lyr.squareCorners, false);
  assert.ok(lyr.text.length > 0);

  const st = fp.createDefaultWindowState();
  assert.equal(st.hasBar, false);
  assert.equal(st.hasLyric, false);
  assert.equal(st.barLocked, false);
  assert.equal(st.lyricLocked, false);

  const raw = fp.serializeFloatCommand(fp.FloatCommands.TOGGLE_PLAY);
  assert.equal(raw, '{"cmd":"bar.togglePlay"}');
  assert.equal(fp.parseFloatCommand(raw), 'bar.togglePlay');
  assert.equal(fp.parseFloatCommand('  {"cmd":"  bar.expand  "}  '), 'bar.expand');
  assert.equal(fp.parseFloatCommand(''), '');
  assert.equal(fp.parseFloatCommand('not json'), '');
  assert.equal(fp.parseFloatCommand('[1,2,3]'), '');
  assert.equal(fp.parseFloatCommand('"just a string"'), '');
  assert.equal(fp.parseFloatCommand('{"other":1}'), '');
});

test('floating opacity: defaults to 50%, clamps to 20%-100% and handles invalid values', () => {
  assert.equal(fp.DEFAULT_FLOAT_OPACITY, 0.5);
  assert.equal(fp.FLOAT_OPACITY_MIN, 0.2);
  assert.equal(fp.FLOAT_OPACITY_MAX, 1.0);
  assert.equal(fp.clampFloatOpacity(0.5, fp.DEFAULT_FLOAT_OPACITY), 0.5);
  assert.equal(fp.clampFloatOpacity(0.8, fp.DEFAULT_FLOAT_OPACITY), 0.8);
  assert.equal(fp.clampFloatOpacity(0.05, fp.DEFAULT_FLOAT_OPACITY), 0.2);
  assert.equal(fp.clampFloatOpacity(0.2, fp.DEFAULT_FLOAT_OPACITY), 0.2);
  assert.equal(fp.clampFloatOpacity(1.5, fp.DEFAULT_FLOAT_OPACITY), 1.0);
  assert.equal(fp.clampFloatOpacity(NaN, fp.DEFAULT_FLOAT_OPACITY), 0.5);
  assert.equal(fp.clampFloatOpacity(0, fp.DEFAULT_FLOAT_OPACITY), 0.5, '0 / missing means unset');
  assert.equal(fp.clampFloatOpacity(-1, fp.DEFAULT_FLOAT_OPACITY), 0.5);
  assert.equal(fp.clampFloatOpacity(undefined, fp.DEFAULT_FLOAT_OPACITY), 0.5, 'legacy snapshots without opacity');

  const bar = fp.createDefaultBarSnapshot();
  assert.equal(bar.opacity, 0.5);
  const lyr = fp.createDefaultLyricSnapshot();
  assert.equal(lyr.opacity, 0.5);
  assert.ok(JSON.parse(JSON.stringify(bar)).opacity === 0.5);
});

test('manual drag helpers: dragWindowTo keeps the window inside the screen and rounds', () => {
  const moved = fp.dragWindowTo(300, 200, 100, -50, 640, 84, 1920, 1080);
  assert.deepEqual(moved, { x: 400, y: 150 });
  const leftTop = fp.dragWindowTo(300, 200, -9999, -9999, 640, 84, 1920, 1080);
  assert.equal(leftTop.x, fp.FLOAT_EDGE_PAD);
  assert.equal(leftTop.y, fp.FLOAT_EDGE_PAD);
  const rightBottom = fp.dragWindowTo(300, 200, 9999, 9999, 640, 84, 1920, 1080);
  assert.equal(rightBottom.x, 1920 - 640 - fp.FLOAT_EDGE_PAD);
  assert.equal(rightBottom.y, 1080 - 84 - fp.FLOAT_EDGE_PAD);
  const bad = fp.dragWindowTo(300, 200, NaN, NaN, 640, 84, 1920, 1080);
  assert.deepEqual(bad, { x: 300, y: 200 });
  const fr = fp.dragWindowTo(10.4, 20.6, 5.2, 5.2, 640, 84, 1920, 1080);
  assert.deepEqual(fr, { x: 16, y: 26 });
});

test('drag-end reports serialize/parse and new drag commands are registered', () => {
  assert.equal(fp.FloatCommands.BAR_DRAG_END, 'bar.dragEnd');
  assert.equal(fp.FloatCommands.LYRIC_DRAG_END, 'lyric.dragEnd');
  const raw = fp.serializeFloatDrag(fp.FloatCommands.BAR_DRAG_END, 1234.4, 567.6);
  assert.equal(raw, '{"cmd":"bar.dragEnd","x":1234,"y":568}');
  const rep = fp.parseFloatDrag(raw);
  assert.deepEqual(rep, { cmd: 'bar.dragEnd', x: 1234, y: 568 });
  // parseFloatCommand still extracts the command for non-drag dispatch.
  assert.equal(fp.parseFloatCommand(raw), 'bar.dragEnd');
  const lyr = fp.parseFloatDrag(fp.serializeFloatDrag(fp.FloatCommands.LYRIC_DRAG_END, 10, 20));
  assert.deepEqual(lyr, { cmd: 'lyric.dragEnd', x: 10, y: 20 });
  assert.equal(fp.parseFloatDrag('{"cmd":"bar.togglePlay","x":1,"y":2}'), null, 'non-drag commands are not drag reports');
  assert.equal(fp.parseFloatDrag('{"cmd":"bar.dragEnd","x":"1","y":2}'), null);
  assert.equal(fp.parseFloatDrag('{"cmd":"bar.dragEnd"}'), null);
  assert.equal(fp.parseFloatDrag('not json'), null);
  assert.equal(fp.parseFloatDrag(''), null);
});
