// Pure HLS (m3u8) playlist helpers used to validate server-side transcode streams and to
// resolve the first variant playlist URL with absolute coordinates and auth query params.
// No platform imports so Node tests can exercise them.

export class HlsKinds {
  static readonly MASTER: string = 'master';
  static readonly MEDIA: string = 'media';
  static readonly INVALID: string = 'invalid';
}

export interface HlsProbe {
  kind: string;
  variantUri: string;
  segmentCount: number;
  hasEndList: boolean;
  reason: string;
}

function stripBom(text: string): string {
  return text.length > 0 && text.charCodeAt(0) === 0xFEFF ? text.substring(1) : text;
}

export function probeHlsPlaylist(rawText: string): HlsProbe {
  const text: string = stripBom(rawText);
  if (text.indexOf('#EXTM3U') < 0) {
    const p: HlsProbe = {
      kind: HlsKinds.INVALID, variantUri: '', segmentCount: 0, hasEndList: false,
      reason: '返回内容不是 m3u8 播放列表（缺少 #EXTM3U 头）'
    };
    return p;
  }
  const lines: string[] = text.split('\n');
  let isMaster: boolean = false;
  let variantUri: string = '';
  let segmentCount: number = 0;
  let hasEndList: boolean = false;
  let hasTargetDuration: boolean = false;
  let expectVariant: boolean = false;
  for (let i = 0; i < lines.length; i++) {
    const line: string = lines[i].trim();
    if (line.length === 0) { continue; }
    if (line.startsWith('#')) {
      if (line.indexOf('#EXT-X-STREAM-INF') === 0) {
        isMaster = true;
        expectVariant = true;
      } else if (line.indexOf('#EXT-X-STREAM-INF:') === 0) {
        isMaster = true;
        expectVariant = true;
      } else if (line.indexOf('#EXTINF') === 0) {
        segmentCount++;
      } else if (line.indexOf('#EXT-X-TARGETDURATION') === 0) {
        hasTargetDuration = true;
      } else if (line.indexOf('#EXT-X-ENDLIST') === 0) {
        hasEndList = true;
      }
      continue;
    }
    if (expectVariant) {
      variantUri = line;
      expectVariant = false;
      break;
    }
  }
  if (isMaster) {
    if (variantUri.length === 0) {
      const bad: HlsProbe = {
        kind: HlsKinds.INVALID, variantUri: '', segmentCount: segmentCount, hasEndList: hasEndList,
        reason: '主播放列表缺少变体地址（#EXT-X-STREAM-INF 后没有 URI）'
      };
      return bad;
    }
    const m: HlsProbe = {
      kind: HlsKinds.MASTER, variantUri: variantUri, segmentCount: segmentCount,
      hasEndList: hasEndList, reason: ''
    };
    return m;
  }
  if (segmentCount === 0 && !hasTargetDuration) {
    const empty: HlsProbe = {
      kind: HlsKinds.INVALID, variantUri: '', segmentCount: 0, hasEndList: false,
      reason: '播放列表为空（没有媒体分片或时长信息）'
    };
    return empty;
  }
  const media: HlsProbe = {
    kind: HlsKinds.MEDIA, variantUri: '', segmentCount: segmentCount,
    hasEndList: hasEndList, reason: ''
  };
  return media;
}

function splitSuffix(path: string): string[] {
  // Returns [pathPart, suffixPart] where suffix starts with ? or # (if any).
  let cut: number = path.length;
  const q: number = path.indexOf('?');
  const h: number = path.indexOf('#');
  if (q >= 0 && q < cut) { cut = q; }
  if (h >= 0 && h < cut) { cut = h; }
  const out: string[] = [path.substring(0, cut), path.substring(cut)];
  return out;
}

function normalizePath(path: string): string {
  const leadingSlash: boolean = path.startsWith('/');
  const parts: string[] = path.split('/');
  const stack: string[] = [];
  for (let i = 0; i < parts.length; i++) {
    const seg: string = parts[i];
    if (seg === '' || seg === '.') { continue; }
    if (seg === '..') {
      if (stack.length > 0) { stack.pop(); }
      continue;
    }
    stack.push(seg);
  }
  return (leadingSlash ? '/' : '') + stack.join('/');
}

// Resolves a URI reference from an m3u8 playlist against the playlist's absolute URL.
export function resolveUrlAgainst(baseUrl: string, ref: string): string {
  const target: string = ref.trim();
  if (target.length === 0) { return baseUrl; }
  const lower: string = target.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) { return target; }
  const schemeIdx: number = baseUrl.indexOf('://');
  const scheme: string = schemeIdx >= 0 ? baseUrl.substring(0, schemeIdx) : 'http';
  if (target.startsWith('//')) { return scheme + ':' + target; }
  const afterScheme: number = schemeIdx >= 0 ? schemeIdx + 3 : 0;
  const pathStart: number = baseUrl.indexOf('/', afterScheme);
  const origin: string = pathStart >= 0 ? baseUrl.substring(0, pathStart) : baseUrl;
  if (target.startsWith('/')) {
    const t: string[] = splitSuffix(target);
    return origin + normalizePath(t[0]) + t[1];
  }
  const baseSplit: string[] = splitSuffix(pathStart >= 0 ? baseUrl.substring(pathStart) : '/');
  const basePath: string = baseSplit[0].length > 0 ? baseSplit[0] : '/';
  const slash: number = basePath.lastIndexOf('/');
  const dir: string = slash >= 0 ? basePath.substring(0, slash + 1) : '/';
  const t: string[] = splitSuffix(target);
  return origin + normalizePath(dir + t[0]) + t[1];
}

// Appends query parameters that are not already present (name match is case-sensitive).
export function appendQueryParams(url: string, params: Record<string, string>): string {
  const hashIdx: number = url.indexOf('#');
  const base: string = hashIdx >= 0 ? url.substring(0, hashIdx) : url;
  const fragment: string = hashIdx >= 0 ? url.substring(hashIdx) : '';
  const qIdx: number = base.indexOf('?');
  const path: string = qIdx >= 0 ? base.substring(0, qIdx) : base;
  const query: string = qIdx >= 0 ? base.substring(qIdx + 1) : '';
  const names: string[] = Object.keys(params);
  const existing: string[] = [];
  if (query.length > 0) {
    const pairs: string[] = query.split('&');
    for (let i = 0; i < pairs.length; i++) {
      const p: string = pairs[i];
      const eq: number = p.indexOf('=');
      const k: string = eq >= 0 ? p.substring(0, eq) : p;
      if (k.length > 0) { existing.push(k); }
    }
  }
  const parts: string[] = [];
  if (query.length > 0) { parts.push(query); }
  for (let i = 0; i < names.length; i++) {
    const name: string = names[i];
    if (existing.indexOf(name) >= 0) { continue; }
    parts.push(encodeURIComponent(name) + '=' + encodeURIComponent(params[name]));
  }
  return path + (parts.length > 0 ? '?' + parts.join('&') : '') + fragment;
}

// Decoded value of one query parameter ('' when absent).
export function hlsQueryParam(url: string, name: string): string {
  const q: number = url.indexOf('?');
  if (q < 0 || name.length === 0) { return ''; }
  const hash: number = url.indexOf('#', q + 1);
  const query: string = hash >= 0 ? url.substring(q + 1, hash) : url.substring(q + 1);
  const pairs: string[] = query.split('&');
  for (let i = 0; i < pairs.length; i++) {
    const p: string = pairs[i];
    if (p.length === 0) { continue; }
    const eq: number = p.indexOf('=');
    const k: string = eq >= 0 ? p.substring(0, eq) : p;
    if (k !== name) { continue; }
    if (eq < 0) { return ''; }
    const raw: string = p.substring(eq + 1);
    try {
      return decodeURIComponent(raw);
    } catch (e) {
      return raw;
    }
  }
  return '';
}

// Session / position parameters a master playlist URL carries for its variant playlists. A
// variant URI that is relative (or omits them) loses these on resolution — Emby's transcoder
// needs PlaySessionId / MediaSourceId / StartTimeTicks on the media playlist request, so copy
// the ones that are missing from the resolved variant URL.
const HLS_CARRIED_PARAMS: string[] = ['PlaySessionId', 'MediaSourceId', 'DeviceId', 'StartTimeTicks'];

export function carryHlsQueryParams(fromUrl: string, toUrl: string, names: string[]): string {
  const missing: Record<string, string> = {};
  for (let i = 0; i < names.length; i++) {
    const n: string = names[i];
    if (hlsQueryParam(toUrl, n).length > 0) { continue; }
    const v: string = hlsQueryParam(fromUrl, n);
    if (v.length > 0) { missing[n] = v; }
  }
  if (Object.keys(missing).length === 0) { return toUrl; }
  return appendQueryParams(toUrl, missing);
}

// Returns the URL to hand to AVPlayer for a validated HLS playlist:
//   - master playlist: the first variant resolved to an absolute URL (+ auth param when known)
//   - media playlist: the original request URL
//   - invalid playlist: ''
export function resolveHlsPlaybackUrl(rawText: string, requestUrl: string, authParam: string,
  authValue: string): string {
  const probe: HlsProbe = probeHlsPlaylist(rawText);
  if (probe.kind === HlsKinds.INVALID) { return ''; }
  if (probe.kind === HlsKinds.MEDIA) { return requestUrl; }
  let url: string = resolveUrlAgainst(requestUrl, probe.variantUri);
  url = carryHlsQueryParams(requestUrl, url, HLS_CARRIED_PARAMS);
  if (authParam.length > 0 && authValue.length > 0) {
    const p: Record<string, string> = {};
    p[authParam] = authValue;
    url = appendQueryParams(url, p);
  }
  return url;
}
