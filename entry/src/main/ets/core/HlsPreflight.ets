// HLS (m3u8) preflight before handing a transcode / HDR stream to AVPlayer.
//
// Emby / Plex / fnOS transcode URLs return a master playlist whose variant URI may be
// relative and may omit the auth query parameter. AVPlayer cannot add custom headers in the
// classic URL mode and some system builds fail to resolve relative variant URIs, which shows up
// as HTTP 401 / HTML body / 5400103 "I/O 错误". This module fetches the playlist once with the
// provider headers, validates it with the pure helpers in playback/HlsPlaylist and resolves the
// first variant to an absolute URL (with the auth query parameter appended when known).
// Any failure keeps the original URL so playback can still be attempted.

import { httpFetch, HttpResult } from './Http';
import { AppLog } from './Log';
import { HlsProbe, HlsKinds, probeHlsPlaylist, resolveHlsPlaybackUrl } from '../playback/HlsPlaylist';

export interface HlsPreflightResult {
  ok: boolean;
  // URL to hand to AVPlayer; equals the request URL when the preflight did not change it.
  url: string;
  changed: boolean;
  note: string;
}

export function hlsAuthParamFor(provider: string): string {
  if (provider === 'emby') { return 'api_key'; }
  if (provider === 'plex') { return 'X-Plex-Token'; }
  return '';
}

// Extracts a decoded query parameter value from a URL; returns '' when absent.
export function queryParamOf(url: string, name: string): string {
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

export async function preflightHlsUrl(requestUrl: string, headers: Record<string, string>,
  provider: string): Promise<HlsPreflightResult> {
  const lower: string = requestUrl.toLowerCase();
  const base: HlsPreflightResult = { ok: false, url: requestUrl, changed: false, note: '' };
  if (lower.indexOf('.m3u8') < 0) {
    base.note = '非 m3u8 地址，跳过 HLS 预检';
    return base;
  }
  const authParam: string = hlsAuthParamFor(provider);
  let authValue: string = authParam.length > 0 ? queryParamOf(requestUrl, authParam) : '';
  if (authValue.length === 0 && authParam.length > 0 && headers[authParam] !== undefined) {
    authValue = headers[authParam];
  }
  let res: HttpResult;
  try {
    res = await httpFetch(requestUrl, { headers: headers, timeoutMs: 8000, connectTimeoutMs: 5000 });
  } catch (e) {
    const msg: string = e instanceof Error ? e.message : '网络错误';
    AppLog.warn('HLS', 'HLS 预检请求失败，仍将原始地址交给系统播放器：' + msg);
    const failed: HlsPreflightResult = { ok: false, url: requestUrl, changed: false, note: '预检请求失败：' + msg };
    return failed;
  }
  if (res.status < 200 || res.status >= 300) {
    AppLog.warn('HLS', 'HLS 预检返回 HTTP ' + res.status + '（可能鉴权失败或服务端未开始转码），仍尝试原始地址');
    const bad: HlsPreflightResult = { ok: false, url: requestUrl, changed: false, note: 'HTTP ' + res.status };
    return bad;
  }
  const probe: HlsProbe = probeHlsPlaylist(res.text);
  if (probe.kind === HlsKinds.INVALID) {
    AppLog.warn('HLS', 'HLS 预检失败：' + probe.reason + '（返回 ' + res.text.length + ' 字符，已隐藏内容）');
    const invalid: HlsPreflightResult = { ok: false, url: requestUrl, changed: false, note: probe.reason };
    return invalid;
  }
  const resolved: string = resolveHlsPlaybackUrl(res.text, requestUrl, authParam, authValue);
  if (resolved.length === 0) {
    const empty: HlsPreflightResult = { ok: false, url: requestUrl, changed: false, note: '播放列表无法解析' };
    return empty;
  }
  const changed: boolean = resolved !== requestUrl;
  if (probe.kind === HlsKinds.MASTER) {
    AppLog.info('HLS', 'HLS 预检通过：主播放列表（' + probe.segmentCount + ' 个分片标记）→ 已解析首个变体为绝对地址' +
      (changed ? '，并补齐鉴权参数' : ''));
  } else {
    AppLog.info('HLS', 'HLS 预检通过：媒体播放列表（' + probe.segmentCount + ' 个分片' +
      (probe.hasEndList ? '，含结束标记' : '') + '）');
  }
  const ok: HlsPreflightResult = { ok: true, url: resolved, changed: changed, note: probe.kind };
  return ok;
}
