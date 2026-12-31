// In-memory diagnostic log with strict redaction. Pure ArkTS/TS: no platform imports so it
// can also be compiled by tsc and exercised from Node unit tests.
//
// Every message is sanitised BEFORE it enters the ring buffer, and again when exported,
// so API keys, tokens, passwords, authorization headers, server addresses, host names and
// query parameters never end up in an exported log file.

export class LogLevels {
  static readonly DEBUG: string = 'D';
  static readonly INFO: string = 'I';
  static readonly WARN: string = 'W';
  static readonly ERROR: string = 'E';
}

export interface LogEntry {
  seq: number;
  ts: number;
  level: string;
  tag: string;
  message: string;
}

export interface LogSink {
  write(level: string, tag: string, message: string): void;
}

export interface LogExportMeta {
  appName: string;
  version: string;
  versionCode: string;
  platform: string;
  device: string;
  note: string;
}

export const LOG_MASK: string = '***';
export const LOG_SERVER_MASK: string = '<server>';

function pad(value: number, width: number): string {
  let s: string = `${Math.floor(value)}`;
  while (s.length < width) {
    s = '0' + s;
  }
  return s;
}

export class LogSanitizer {
  // Keeps the URL shape (scheme, path) but masks the host, port, credentials and the whole query.
  static redactUrl(raw: string): string {
    let u: string = raw.trim();
    if (u.length === 0) { return u; }
    const schemeIdx: number = u.indexOf('://');
    let scheme: string = '';
    let rest: string = u;
    if (schemeIdx > 0) {
      scheme = u.substring(0, schemeIdx) + '://';
      rest = u.substring(schemeIdx + 3);
    }
    // Drop user:password@ if present.
    const atIdx: number = rest.indexOf('@');
    const slashBeforeAt: number = rest.indexOf('/');
    if (atIdx >= 0 && (slashBeforeAt < 0 || atIdx < slashBeforeAt)) {
      rest = rest.substring(atIdx + 1);
    }
    const hashIdx: number = rest.indexOf('#');
    if (hashIdx >= 0) { rest = rest.substring(0, hashIdx); }
    let hasQuery: boolean = false;
    const qIdx: number = rest.indexOf('?');
    if (qIdx >= 0) {
      hasQuery = true;
      rest = rest.substring(0, qIdx);
    }
    const slashIdx: number = rest.indexOf('/');
    let path: string = '';
    if (slashIdx >= 0) {
      path = rest.substring(slashIdx);
    }
    let out: string = scheme + LOG_SERVER_MASK + path;
    if (hasQuery) {
      out += '?<redacted>';
    }
    return out;
  }

  static redact(input: string): string {
    let s: string = input;
    if (s.length === 0) { return s; }

    // 1. Full URLs: scheme://host:port/path?query -> scheme://<server>/path?<redacted>
    s = s.replace(/https?:\/\/[^\s"'<>）)\]，。；]+/g, (m: string): string => LogSanitizer.redactUrl(m));

    // 2. Authorization bearer style values.
    s = s.replace(/\bBearer\s+[A-Za-z0-9._~+/=-]+/gi, 'Bearer ' + LOG_MASK);

    // 3. Key/value secrets: Token="x", X-Emby-Token: x, api_key=x, password=x, secret: x, ...
    s = s.replace(
      /\b(authorization|x-emby-token|x-plex-token|x-api-key|x-api-token|api[_-]?key|apikey|access[_-]?token|refresh[_-]?token|auth[_-]?token|id[_-]?token|token|password|passwd|pwd|secret|client[_-]?secret|session[_-]?id)\b["']?(\s*[:=]\s*)["']?([^\s"',;}\]&]+)/gi,
      '$1$2' + LOG_MASK
    );

    // 4. Bare IPv4 addresses with optional port.
    s = s.replace(/\b(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5})?\b/g, LOG_SERVER_MASK);

    // 5. Host names with common TLDs and optional port.
    s = s.replace(
      /\b(?:[a-zA-Z0-9-]+\.)+(?:com|cn|net|org|app|io|local|lan|tv|me|dev|cloud|top|xyz|cc|info|pro|site|online|fun|link)(?::\d{1,5})?\b/gi,
      LOG_SERVER_MASK
    );

    // 6. Long hex blobs (tokens, keys, signatures).
    s = s.replace(/\b[a-fA-F0-9]{32,}\b/g, LOG_MASK);

    return s;
  }

  static redactHeaders(headers: Record<string, string>): string {
    const names: string[] = Object.keys(headers);
    if (names.length === 0) { return '无'; }
    const parts: string[] = [];
    for (let i = 0; i < names.length; i++) {
      const name: string = names[i];
      const lower: string = name.toLowerCase();
      const isSecret: boolean = lower.indexOf('token') >= 0 || lower.indexOf('key') >= 0 ||
        lower.indexOf('auth') >= 0 || lower.indexOf('secret') >= 0 || lower.indexOf('cookie') >= 0;
      parts.push(name + ': ' + (isSecret ? LOG_MASK : LogSanitizer.redact(headers[name])));
    }
    return parts.join('; ');
  }
}

export function formatLogTime(ts: number): string {
  const d: Date = new Date(ts);
  return pad(d.getFullYear(), 4) + '-' + pad(d.getMonth() + 1, 2) + '-' + pad(d.getDate(), 2) + ' ' +
    pad(d.getHours(), 2) + ':' + pad(d.getMinutes(), 2) + ':' + pad(d.getSeconds(), 2) + '.' +
    pad(d.getMilliseconds(), 3);
}

export class AppLog {
  private static buffer: LogEntry[] = [];
  private static capacity: number = 600;
  private static seq: number = 0;
  private static sink: LogSink | null = null;

  static setCapacity(value: number): void {
    AppLog.capacity = value < 50 ? 50 : (value > 5000 ? 5000 : value);
    while (AppLog.buffer.length > AppLog.capacity) {
      AppLog.buffer.shift();
    }
  }

  static setSink(sink: LogSink | null): void {
    AppLog.sink = sink;
  }

  static write(level: string, tag: string, message: string): void {
    const safeTag: string = tag.length > 24 ? tag.substring(0, 24) : tag;
    const safeMessage: string = LogSanitizer.redact(message);
    AppLog.seq++;
    const entry: LogEntry = {
      seq: AppLog.seq,
      ts: Date.now(),
      level: level,
      tag: safeTag,
      message: safeMessage
    };
    AppLog.buffer.push(entry);
    while (AppLog.buffer.length > AppLog.capacity) {
      AppLog.buffer.shift();
    }
    const sink: LogSink | null = AppLog.sink;
    if (sink !== null) {
      try {
        sink.write(level, safeTag, safeMessage);
      } catch (e) {
        // Logging must never break playback or UI flows.
      }
    }
  }

  static debug(tag: string, message: string): void {
    AppLog.write(LogLevels.DEBUG, tag, message);
  }

  static info(tag: string, message: string): void {
    AppLog.write(LogLevels.INFO, tag, message);
  }

  static warn(tag: string, message: string): void {
    AppLog.write(LogLevels.WARN, tag, message);
  }

  static error(tag: string, message: string): void {
    AppLog.write(LogLevels.ERROR, tag, message);
  }

  static count(): number {
    return AppLog.buffer.length;
  }

  static entries(): LogEntry[] {
    return AppLog.buffer.slice();
  }

  static clear(): void {
    AppLog.buffer = [];
  }

  static formatEntry(entry: LogEntry): string {
    return '[' + formatLogTime(entry.ts) + '] ' + entry.level + '/' + entry.tag + ': ' + entry.message;
  }

  static exportText(meta: LogExportMeta): string {
    const lines: string[] = [];
    lines.push(meta.appName + ' ' + meta.version + '（' + meta.versionCode + '）脱敏诊断日志');
    lines.push('导出时间：' + formatLogTime(Date.now()));
    if (meta.platform.length > 0) { lines.push('平台：' + meta.platform); }
    if (meta.device.length > 0) { lines.push('设备：' + LogSanitizer.redact(meta.device)); }
    if (meta.note.length > 0) { lines.push('说明：' + meta.note); }
    lines.push('日志条数：' + AppLog.buffer.length + '（内存环形缓冲，仅保留最近 ' + AppLog.capacity + ' 条）');
    lines.push('----- 日志开始 -----');
    for (let i = 0; i < AppLog.buffer.length; i++) {
      const e: LogEntry = AppLog.buffer[i];
      // Redact once more defensively so even manually injected entries stay safe.
      lines.push('[' + formatLogTime(e.ts) + '] ' + e.level + '/' + e.tag + ': ' + LogSanitizer.redact(e.message));
    }
    lines.push('----- 日志结束 -----');
    return lines.join('\n') + '\n';
  }
}
