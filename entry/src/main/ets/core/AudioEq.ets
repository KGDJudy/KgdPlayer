// Music equalizer (EQ) model: 5-band peaking EQ presets plus a user-defined "custom" curve.
// Pure ArkTS/TS with no platform imports so Node unit tests can verify presets, clamping and
// normalization. The gains are applied by the in-app FFmpeg audio pipeline (native module
// libkgdplayer_native.so, biquad peaking filters in the audio callback with the same band
// frequencies: 60 / 230 / 910 / 3600 / 14000 Hz, Q = 1.0).

export class EqBands {
  static readonly FREQS: number[] = [60, 230, 910, 3600, 14000];
  static readonly LABELS: string[] = ['60 Hz', '230 Hz', '910 Hz', '3.6 kHz', '14 kHz'];
  static readonly COUNT: number = 5;
}

export const EQ_MIN_DB: number = -12;
export const EQ_MAX_DB: number = 12;
export const EQ_DEFAULT_PRESET: string = 'flat';
export const EQ_DEFAULT_CUSTOM: number[] = [0, 0, 0, 0, 0];

export interface EqPreset {
  id: string;
  label: string;
  detail: string;
  gains: number[];
}

// Presets use static literals only (no shared array references) so callers cannot mutate them.
export const EQ_PRESETS: EqPreset[] = [
  { id: 'flat', label: '默认', detail: '不调整任何频段（直通）', gains: [0, 0, 0, 0, 0] },
  { id: 'pop', label: '流行', detail: '人声与节奏更明亮', gains: [-1, 2, 4, 2, -1] },
  { id: 'rock', label: '摇滚', detail: '强化低频冲击与高频亮度', gains: [4, 2, -1, 2, 4] },
  { id: 'classical', label: '古典', detail: '均衡舒展的厅堂感', gains: [3, 1, -1, 2, 3] },
  { id: 'jazz', label: '爵士', detail: '温暖低频与通透高频', gains: [2, 1, 0, 1, 3] },
  { id: 'vocal', label: '人声', detail: '中频人声更清晰靠前', gains: [-2, 1, 4, 3, 0] },
  { id: 'bass', label: '重低音', detail: '增强低频量感与下潜', gains: [7, 3, 0, 0, 1] },
  { id: 'electronic', label: '电子', detail: '低频与高频同时提升', gains: [4, 2, 0, 1, 4] },
  { id: 'custom', label: '自定义', detail: '手动调节 5 个频段', gains: [0, 0, 0, 0, 0] }
];

export function eqPresetIds(): string[] {
  const out: string[] = [];
  for (let i = 0; i < EQ_PRESETS.length; i++) {
    out.push(EQ_PRESETS[i].id);
  }
  return out;
}

export function normalizeEqPreset(id: string | undefined): string {
  if (id === undefined || id.length === 0) { return EQ_DEFAULT_PRESET; }
  for (let i = 0; i < EQ_PRESETS.length; i++) {
    if (EQ_PRESETS[i].id === id) { return id; }
  }
  return EQ_DEFAULT_PRESET;
}

export function eqPresetInfo(id: string): EqPreset {
  const norm: string = normalizeEqPreset(id);
  for (let i = 0; i < EQ_PRESETS.length; i++) {
    if (EQ_PRESETS[i].id === norm) { return EQ_PRESETS[i]; }
  }
  return EQ_PRESETS[0];
}

export function eqPresetLabel(id: string): string {
  return eqPresetInfo(id).label;
}

export function clampEqDb(value: number): number {
  if (typeof value !== 'number' || isNaN(value)) { return 0; }
  if (value < EQ_MIN_DB) { return EQ_MIN_DB; }
  if (value > EQ_MAX_DB) { return EQ_MAX_DB; }
  // Keep one decimal at most so persisted values stay tidy.
  return Math.round(value * 10) / 10;
}

// Always returns a fresh 5-element array clamped to [EQ_MIN_DB, EQ_MAX_DB]; missing or
// non-numeric entries fall back to the matching entry of `fallback` (or 0).
export function normalizeEqGains(input: number[] | undefined, fallback: number[]): number[] {
  const out: number[] = [];
  for (let i = 0; i < EqBands.COUNT; i++) {
    let v: number = NaN;
    if (input !== undefined && input !== null && i < input.length && typeof input[i] === 'number') {
      v = input[i];
    }
    if (isNaN(v)) {
      v = fallback !== undefined && fallback !== null && i < fallback.length && typeof fallback[i] === 'number' ?
        fallback[i] : 0;
    }
    out.push(clampEqDb(v));
  }
  return out;
}

// Effective 5-band gains for a preset id; "custom" resolves to the normalized custom curve.
export function eqPresetGains(presetId: string, custom: number[]): number[] {
  const norm: string = normalizeEqPreset(presetId);
  if (norm === 'custom') {
    return normalizeEqGains(custom, EQ_DEFAULT_CUSTOM);
  }
  const gains: number[] = eqPresetInfo(norm).gains;
  return normalizeEqGains(gains, EQ_DEFAULT_CUSTOM);
}

// Gains actually sent to the audio pipeline: all zero when the EQ is disabled.
export function eqActiveGains(enabled: boolean, presetId: string, custom: number[]): number[] {
  if (!enabled) { return [0, 0, 0, 0, 0]; }
  return eqPresetGains(presetId, custom);
}

export function eqIsFlat(gains: number[]): boolean {
  for (let i = 0; i < EqBands.COUNT; i++) {
    const v: number = i < gains.length ? gains[i] : 0;
    if (Math.abs(v) > 0.05) { return false; }
  }
  return true;
}

// Head-room compensation (linear) for positive boosts: halves the loudest boost in dB so
// strong presets do not clip on the int16 output. Flat curves return exactly 1.0.
export function eqPreamp(gains: number[]): number {
  let maxGain: number = 0;
  for (let i = 0; i < gains.length; i++) {
    if (gains[i] > maxGain) { maxGain = gains[i]; }
  }
  if (maxGain <= 0) { return 1; }
  return Math.round(Math.pow(10, -maxGain / 40) * 1000) / 1000;
}

export function eqGainText(value: number): string {
  const v: number = clampEqDb(value);
  const rounded: number = Math.round(v);
  if (rounded === 0) { return '0 dB'; }
  return (rounded > 0 ? '+' : '') + rounded + ' dB';
}

export function eqPresetSummary(enabled: boolean, presetId: string, custom: number[]): string {
  if (!enabled) { return 'EQ 关闭'; }
  const gains: number[] = eqActiveGains(true, presetId, custom);
  const parts: string[] = [];
  for (let i = 0; i < gains.length; i++) {
    parts.push(eqGainText(gains[i]));
  }
  return eqPresetLabel(presetId) + ' · ' + parts.join(' / ');
}
