// Pure attempt planner for PlayerEngine. No platform imports so Node tests can verify it.
//
// The AVPlayer wrapper tries several source-setup strategies for one playback request before
// reporting a failure to the three-stage fallback chain:
//   - media : AVMediaSource + PlaybackStrategy (supports custom headers, buffer duration, HDR)
//   - url   : classic AVPlayer.url assignment (no headers; only when the URL carries its own
//             credentials in the query string, e.g. Emby api_key / Plex X-Plex-Token)
//   - fd    : local file descriptor (fdSrc)
//
// Videos are tried with HDR disabled first because requesting HDR on an SDR-only display or
// virtual machine can make prepare() stall or fail; audio never needs HDR.

export class SourceModes {
  static readonly FD: string = 'fd';
  static readonly URL: string = 'url';
  static readonly MEDIA: string = 'media';
}

export interface AttemptSpec {
  mode: string;
  hdr: boolean;
  label: string;
}

export function isSelfAuthenticatedUrl(url: string): boolean {
  if (url.length === 0) { return false; }
  const lower: string = url.toLowerCase();
  const keys: string[] = [
    'api_key=', 'apikey=', 'x-plex-token=', 'access_token=', 'token=', 'auth='
  ];
  for (let i = 0; i < keys.length; i++) {
    if (lower.indexOf(keys[i]) >= 0) { return true; }
  }
  return false;
}

export function buildPlaybackAttempts(isLocal: boolean, isAudio: boolean, isHls: boolean,
  queryAuth: boolean, preferHdr: boolean): AttemptSpec[] {
  const out: AttemptSpec[] = [];
  if (isLocal) {
    out.push({ mode: SourceModes.FD, hdr: false, label: '本地文件描述符' });
    return out;
  }
  const mediaStd: AttemptSpec = { mode: SourceModes.MEDIA, hdr: false, label: '系统媒体源 · 标准模式' };
  const mediaHdr: AttemptSpec = { mode: SourceModes.MEDIA, hdr: true, label: '系统媒体源 · 请求 HDR' };
  const urlStd: AttemptSpec = { mode: SourceModes.URL, hdr: false, label: '系统 URL 兼容模式' };
  if (isAudio) {
    out.push(mediaStd);
    if (queryAuth) { out.push(urlStd); }
    return out;
  }
  if (queryAuth && isHls) {
    // HLS transcode streams: prefer the classic URL path first (no MediaSource pre-download).
    out.push(urlStd);
    out.push(mediaStd);
  } else if (queryAuth) {
    // Direct stream with credentials in the query: MediaSource first, URL as the compatibility retry.
    out.push(mediaStd);
    out.push(urlStd);
  } else {
    out.push(mediaStd);
  }
  if (preferHdr) { out.push(mediaHdr); }
  return out;
}

export function attemptLabel(spec: AttemptSpec): string {
  return spec.label + '（' + spec.mode + (spec.hdr ? ' · HDR' : '') + '）';
}
