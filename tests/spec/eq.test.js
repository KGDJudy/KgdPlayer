'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const base = process.env.KGD_JS_DIR;
const eq = require(path.join(base, 'core/AudioEq.js'));
const types = require(path.join(base, 'model/Types.js'));

test('EQ constants and presets: 5 bands, ±12 dB and the common preset set', () => {
  assert.deepEqual(eq.EqBands.FREQS, [60, 230, 910, 3600, 14000]);
  assert.equal(eq.EqBands.LABELS.length, 5);
  assert.equal(eq.EqBands.COUNT, 5);
  assert.equal(eq.EQ_MIN_DB, -12);
  assert.equal(eq.EQ_MAX_DB, 12);
  assert.equal(eq.EQ_DEFAULT_PRESET, 'flat');
  assert.deepEqual(eq.EQ_DEFAULT_CUSTOM, [0, 0, 0, 0, 0]);

  const ids = eq.eqPresetIds();
  for (const id of ['flat', 'pop', 'rock', 'classical', 'jazz', 'vocal', 'bass', 'electronic', 'custom']) {
    assert.ok(ids.includes(id), 'preset ' + id + ' exists');
  }
  assert.equal(new Set(ids).size, ids.length, 'preset ids are unique');
  for (const p of eq.EQ_PRESETS) {
    assert.equal(p.gains.length, 5, p.id + ' has 5 gains');
    assert.ok(p.label.length > 0 && p.detail.length > 0);
    for (const g of p.gains) {
      assert.ok(typeof g === 'number' && g >= eq.EQ_MIN_DB && g <= eq.EQ_MAX_DB, p.id + ' gains within range');
    }
  }
  assert.deepEqual(eq.eqPresetInfo('flat').gains, [0, 0, 0, 0, 0]);
  assert.equal(eq.eqPresetLabel('rock'), '摇滚');
  assert.equal(eq.eqPresetLabel('unknown'), '默认');
});

test('normalizeEqPreset falls back to flat and eqPresetGains resolves custom curves', () => {
  assert.equal(eq.normalizeEqPreset(undefined), 'flat');
  assert.equal(eq.normalizeEqPreset(''), 'flat');
  assert.equal(eq.normalizeEqPreset('bass'), 'bass');
  assert.equal(eq.normalizeEqPreset('nope'), 'flat');
  assert.deepEqual(eq.eqPresetGains('pop', [9, 9, 9, 9, 9]), [-1, 2, 4, 2, -1]);
  assert.deepEqual(eq.eqPresetGains('custom', [1, 2, 3, 4, 5]), [1, 2, 3, 4, 5]);
  assert.deepEqual(eq.eqPresetGains('custom', [99, -99]), [12, -12, 0, 0, 0]);
});

test('clampEqDb and normalizeEqGains keep values finite, in range and rounded to 0.1 dB', () => {
  assert.equal(eq.clampEqDb(20), 12);
  assert.equal(eq.clampEqDb(-30), -12);
  assert.equal(eq.clampEqDb(NaN), 0);
  assert.equal(eq.clampEqDb(2.34), 2.3);
  assert.equal(eq.clampEqDb(2.36), 2.4);

  const fixed = eq.normalizeEqGains([1, NaN, 30, -30], [0, 1, 2, 3]);
  assert.deepEqual(fixed, [1, 1, 12, -12, 0]);
  const empty = eq.normalizeEqGains(undefined, [5, 5, 5, 5, 5]);
  assert.deepEqual(empty, [5, 5, 5, 5, 5]);
  // The returned array is always fresh.
  const a = eq.normalizeEqGains([0, 0, 0, 0, 0], eq.EQ_DEFAULT_CUSTOM);
  a[0] = 9;
  assert.deepEqual(eq.EQ_DEFAULT_CUSTOM, [0, 0, 0, 0, 0]);
});

test('eqActiveGains, eqIsFlat, eqPreamp, eqGainText and eqPresetSummary', () => {
  assert.deepEqual(eq.eqActiveGains(false, 'rock', [0, 0, 0, 0, 0]), [0, 0, 0, 0, 0]);
  assert.deepEqual(eq.eqActiveGains(true, 'rock', [0, 0, 0, 0, 0]), [4, 2, -1, 2, 4]);
  assert.equal(eq.eqIsFlat([0, 0, 0, 0, 0]), true);
  assert.equal(eq.eqIsFlat([0.1, 0, 0, 0, 0]), false);
  assert.equal(eq.eqIsFlat([0, 0, 0, 0, -2]), false);

  assert.equal(eq.eqPreamp([0, 0, 0, 0, 0]), 1);
  assert.equal(eq.eqPreamp([-3, -2, 0, 0, 0]), 1);
  // +12 dB peak -> 10^(-12/40) = 0.501 -> 0.501 head-room preamp.
  assert.equal(eq.eqPreamp([12, 0, 0, 0, 0]), 0.501);
  assert.ok(eq.eqPreamp([4, 2, -1, 2, 4]) < 1 && eq.eqPreamp([4, 2, -1, 2, 4]) > 0.5);

  assert.equal(eq.eqGainText(0), '0 dB');
  assert.equal(eq.eqGainText(3), '+3 dB');
  assert.equal(eq.eqGainText(-2), '-2 dB');
  assert.equal(eq.eqGainText(30), '+12 dB');

  assert.equal(eq.eqPresetSummary(false, 'rock', [0, 0, 0, 0, 0]), 'EQ 关闭');
  assert.equal(eq.eqPresetSummary(true, 'flat', [0, 0, 0, 0, 0]), '默认 · 0 dB / 0 dB / 0 dB / 0 dB / 0 dB');
  assert.ok(eq.eqPresetSummary(true, 'bass', [0, 0, 0, 0, 0]).startsWith('重低音 · +7 dB / +3 dB'));
  assert.ok(eq.eqPresetSummary(true, 'custom', [1, 2, 3, 4, 5]).startsWith('自定义 · +1 dB / +2 dB'));
});

test('settings defaults keep EQ off/flat and normalise persisted EQ fields', () => {
  const def = types.createDefaultSettings();
  assert.equal(def.eqEnabled, false);
  assert.equal(def.eqPreset, 'flat');
  assert.deepEqual(def.eqCustom, [0, 0, 0, 0, 0]);

  const s = types.normalizeSettings({
    eqEnabled: true, eqPreset: 'vocal', eqCustom: [30, -1, 2.26, 'x']
  });
  assert.equal(s.eqEnabled, true);
  assert.equal(s.eqPreset, 'vocal');
  assert.deepEqual(s.eqCustom, [12, -1, 2.3, 0, 0]);

  const bad = types.normalizeSettings({ eqEnabled: 'yes', eqPreset: 'unknown', eqCustom: null });
  assert.equal(bad.eqEnabled, false);
  assert.equal(bad.eqPreset, 'flat');
  assert.deepEqual(bad.eqCustom, [0, 0, 0, 0, 0]);
});
