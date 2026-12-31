// Compact playback summary shown in the player's "解码信息" panel.
// v2.1: only three lines are displayed — decode engine (local vs server), bitrate and
// playback mode (local direct play vs server). Pure ArkTS: no platform imports so it can
// be compiled by tsc and exercised from Node unit tests.

export interface PlayInfoSummaryInput {
  // True when the playback descriptor points at a server-transcoded stream.
  transcoded: boolean;
  // Stream bitrate in bit/s; 0 / undefined when the server or metadata did not provide one.
  bitrateBps?: number;
  // False when there is no active playback descriptor yet.
  available?: boolean;
}

export interface PlayInfoSummary {
  engine: string;
  bitrate: string;
  mode: string;
}

export function playInfoEngineLabel(transcoded: boolean): string {
  return transcoded ? '服务端解码' : '本地解码引擎';
}

export function playInfoModeLabel(transcoded: boolean): string {
  return transcoded ? '服务端' : '本地直连';
}

export function playInfoBitrateLabel(bps: number | undefined): string {
  if (bps === undefined || !(bps > 0)) { return '—'; }
  if (bps >= 1000000) { return (Math.round(bps / 100000) / 10) + ' Mbps'; }
  return Math.round(bps / 1000) + ' Kbps';
}

export function buildPlayInfoSummary(input: PlayInfoSummaryInput): PlayInfoSummary {
  if (input.available === false) {
    return { engine: '—', bitrate: '—', mode: '—' };
  }
  return {
    engine: playInfoEngineLabel(input.transcoded),
    bitrate: playInfoBitrateLabel(input.bitrateBps),
    mode: playInfoModeLabel(input.transcoded)
  };
}

export function buildPlayInfoLines(input: PlayInfoSummaryInput): string[] {
  const s: PlayInfoSummary = buildPlayInfoSummary(input);
  return ['解码引擎：' + s.engine, '码率：' + s.bitrate, '播放方式：' + s.mode];
}
