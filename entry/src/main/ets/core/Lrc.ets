// LRC / Subsonic structured lyric parsing and sync lookup. Pure ArkTS/TS.

export interface LyricLine {
  timeMs: number;
  text: string;
}

export interface ParsedLyrics {
  lines: LyricLine[];
  synced: boolean;
  title: string;
  artist: string;
  offsetMs: number;
}

function parseTimestamp(tag: string): number {
  // Supports mm:ss, mm:ss.x, mm:ss.xx, mm:ss.xxx, mm:ss:xx, hh:mm:ss.xx
  const parts: string[] = tag.split(':');
  if (parts.length < 2) { return -1; }
  let hours: number = 0;
  let minutes: number = 0;
  let seconds: number = 0;
  const last: string = parts[parts.length - 1];
  const dot: number = last.indexOf('.');
  const secStr: string = dot >= 0 ? last.substring(0, dot) : last;
  const fracStr: string = dot >= 0 ? last.substring(dot + 1) : '';
  if (parts.length >= 3) {
    hours = parseInt(parts[0], 10);
    minutes = parseInt(parts[1], 10);
    seconds = parseInt(secStr, 10);
  } else {
    minutes = parseInt(parts[0], 10);
    seconds = parseInt(secStr, 10);
  }
  if (isNaN(hours) || isNaN(minutes) || isNaN(seconds)) { return -1; }
  let fracMs: number = 0;
  if (fracStr.length > 0) {
    let digits: string = fracStr;
    while (digits.length < 3) { digits += '0'; }
    fracMs = parseInt(digits.substring(0, 3), 10);
    if (isNaN(fracMs)) { fracMs = 0; }
  }
  return ((hours * 3600 + minutes * 60 + seconds) * 1000) + fracMs;
}

function parseTagValue(line: string, key: string): string {
  const prefix: string = '[' + key + ':';
  if (!line.startsWith(prefix)) { return ''; }
  const close: number = line.indexOf(']', prefix.length);
  if (close < 0) { return ''; }
  return line.substring(prefix.length, close).trim();
}

export function parseLrc(raw: string): ParsedLyrics {
  const result: ParsedLyrics = { lines: [], synced: false, title: '', artist: '', offsetMs: 0 };
  if (!raw || raw.length === 0) { return result; }
  const src: string = raw.split('\r\n').join('\n').split('\r').join('\n');
  const rows: string[] = src.split('\n');
  let offset: number = 0;
  const plain: string[] = [];
  const collected: LyricLine[] = [];
  let sawTime: boolean = false;

  for (let r = 0; r < rows.length; r++) {
    const line: string = rows[r].trim();
    if (line.length === 0) { continue; }
    const t: string = parseTagValue(line, 'ti');
    if (t.length > 0) { result.title = t; continue; }
    const a: string = parseTagValue(line, 'ar');
    if (a.length > 0) { result.artist = a; continue; }
    const off: string = parseTagValue(line, 'offset');
    if (off.length > 0) {
      const n: number = parseInt(off, 10);
      if (!isNaN(n)) { offset = n; }
      continue;
    }
    // Skip other metadata tags like [by:..], [al:..], [length:..]
    if (line.startsWith('[') && line.indexOf(']') > 0) {
      const firstClose: number = line.indexOf(']');
      const inside: string = line.substring(1, firstClose);
      if (inside.indexOf(':') > 0 && inside.indexOf('.') < 0 && !/^\d+:\d+/.test(inside)) {
        continue;
      }
    }
    // A lyric line may carry several timestamps: [00:12.00][01:20.50]text
    const times: number[] = [];
    let rest: string = line;
    while (rest.startsWith('[')) {
      const close: number = rest.indexOf(']');
      if (close <= 0) { break; }
      const inside: string = rest.substring(1, close);
      if (!/^\d+:\d+/.test(inside)) { break; }
      const ms: number = parseTimestamp(inside);
      if (ms < 0) { break; }
      times.push(ms);
      rest = rest.substring(close + 1);
    }
    if (times.length > 0) {
      sawTime = true;
      const text: string = rest.replace(/<\d+:\d+(\.\d+)?>/g, '').trim();
      if (text.length > 0) {
        for (let i = 0; i < times.length; i++) {
          collected.push({ timeMs: times[i], text: text });
        }
      }
    } else if (rest.length > 0) {
      plain.push(rest.trim());
    }
  }

  if (sawTime) {
    const shift: number = offset;
    for (let i = 0; i < collected.length; i++) {
      let ms: number = collected[i].timeMs - shift;
      if (ms < 0) { ms = 0; }
      collected[i].timeMs = ms;
    }
    collected.sort((a: LyricLine, b: LyricLine): number => a.timeMs - b.timeMs);
    result.lines = collected;
    result.synced = true;
  } else {
    for (let i = 0; i < plain.length; i++) {
      result.lines.push({ timeMs: -1, text: plain[i] });
    }
    result.synced = false;
  }
  result.offsetMs = offset;
  return result;
}

export function lyricIndexAt(lines: LyricLine[], positionMs: number): number {
  if (lines.length === 0 || positionMs < 0) { return -1; }
  // Plain (unsynchronised) lyrics carry -1 timestamps and never highlight a line.
  if (lines[0].timeMs < 0) { return -1; }
  let lo: number = 0;
  let hi: number = lines.length - 1;
  let found: number = -1;
  while (lo <= hi) {
    const mid: number = (lo + hi) >> 1;
    if (lines[mid].timeMs <= positionMs) {
      found = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return found;
}

export function hasSyncedLyrics(lines: LyricLine[]): boolean {
  for (let i = 0; i < lines.length; i++) {
    if (lines[i].timeMs >= 0) { return true; }
  }
  return false;
}

export function lyricText(lines: LyricLine[]): string {
  const parts: string[] = [];
  for (let i = 0; i < lines.length; i++) {
    if (lines[i].text.length > 0) { parts.push(lines[i].text); }
  }
  return parts.join('\n');
}
