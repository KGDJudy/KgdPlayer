// Local video cache ("缓冲/预加载") settings shared by the settings UI, the settings model
// and the in-app decoder. Pure ArkTS: no platform imports so it can be compiled by tsc and
// exercised from Node unit tests.
//
//   off    关闭  — no extra caching; the decoder reads the network stream directly.
//   memory 内存  — progressive HTTP playback buffers read-ahead data in RAM (64 MiB ring).
//   disk   磁盘  — read-ahead data is cached in an unlinked temporary file under the app
//                  cache directory; the file is removed automatically when playback ends.
//                  The total cache size is bounded by the user's disk-cache limit
//                  (default 1 GiB, adjustable 512 MiB – 2 GiB). Default mode: disk.
//
// Scope: the cache sits in front of the in-app (FFmpeg) decoder for progressive HTTP direct
// play (MP4 / MKV / etc.). HLS playlists and server-transcoded streams are fetched segment by
// segment by the native demuxer and are not stored by this cache; local files are read
// directly and never cached.

export class VideoCacheModes {
  static readonly OFF: string = 'off';
  static readonly MEMORY: string = 'memory';
  static readonly DISK: string = 'disk';
}

export const VIDEO_CACHE_MODE_IDS: string[] = [
  VideoCacheModes.OFF, VideoCacheModes.MEMORY, VideoCacheModes.DISK
];

// v2.1: buffer/preload defaults to disk with the default 1.0 GB limit.
export const DEFAULT_VIDEO_CACHE_MODE: string = VideoCacheModes.DISK;
export const DEFAULT_VIDEO_CACHE_LIMIT_MB: number = 1024;
export const MIN_VIDEO_CACHE_LIMIT_MB: number = 512;
export const MAX_VIDEO_CACHE_LIMIT_MB: number = 2048;
export const VIDEO_CACHE_LIMIT_STEP_MB: number = 512;
export const VIDEO_CACHE_MEMORY_MB: number = 64;

export interface VideoCacheModeInfo {
  id: string;
  label: string;
  shortLabel: string;
  detail: string;
}

export interface VideoCachePlan {
  // True when the native decoder will cache this playback session.
  enabled: boolean;
  // Native cache mode value: 0 off, 1 memory, 2 disk.
  nativeMode: number;
  // Effective disk cache limit in MiB (512–2048).
  limitMB: number;
  // Human readable reason when disabled (empty when enabled).
  reason: string;
}

export function videoCacheModeInfo(id: string): VideoCacheModeInfo {
  if (id === VideoCacheModes.MEMORY) {
    return {
      id: VideoCacheModes.MEMORY,
      label: '内存',
      shortLabel: '内存',
      detail: '直连 HTTP 视频时预读数据缓存在内存中（约 64 MB 环形窗口），播放结束即释放'
    };
  }
  if (id === VideoCacheModes.DISK) {
    return {
      id: VideoCacheModes.DISK,
      label: '磁盘',
      shortLabel: '磁盘',
      detail: '直连 HTTP 视频时预读数据缓存到磁盘临时文件（默认，上限 1.0 GB，可在 512 MB – 2 GB 间调节），播放结束自动删除'
    };
  }
  return {
    id: VideoCacheModes.OFF,
    label: '关闭',
    shortLabel: '关闭',
    detail: '不做额外本地缓存，直接读取网络流'
  };
}

export function normalizeVideoCacheMode(value: string | undefined): string {
  if (value === undefined) { return DEFAULT_VIDEO_CACHE_MODE; }
  for (let i = 0; i < VIDEO_CACHE_MODE_IDS.length; i++) {
    if (VIDEO_CACHE_MODE_IDS[i] === value) { return value; }
  }
  return DEFAULT_VIDEO_CACHE_MODE;
}

export function videoCacheModeLabel(id: string): string {
  return videoCacheModeInfo(normalizeVideoCacheMode(id)).label;
}

export function videoCacheModeDetail(id: string): string {
  return videoCacheModeInfo(normalizeVideoCacheMode(id)).detail;
}

// Numeric cache mode passed to the native decoder: 0 off, 1 memory, 2 disk.
export function nativeVideoCacheMode(mode: string): number {
  const m: string = normalizeVideoCacheMode(mode);
  if (m === VideoCacheModes.MEMORY) { return 1; }
  if (m === VideoCacheModes.DISK) { return 2; }
  return 0;
}

// Disk cache limit: 512 MiB – 2 GiB, defaults to 1024 MiB (1.0 GB) for missing / invalid input.
export function normalizeVideoCacheLimitMB(value: number | undefined): number {
  if (value === undefined || typeof value !== 'number' || isNaN(value) || value <= 0) {
    return DEFAULT_VIDEO_CACHE_LIMIT_MB;
  }
  const v: number = Math.round(value);
  if (v < MIN_VIDEO_CACHE_LIMIT_MB) { return MIN_VIDEO_CACHE_LIMIT_MB; }
  if (v > MAX_VIDEO_CACHE_LIMIT_MB) { return MAX_VIDEO_CACHE_LIMIT_MB; }
  return v;
}

// One stepper press: move by the 512 MiB step and clamp to 512–2048 MiB.
export function stepVideoCacheLimitMB(current: number | undefined, delta: number): number {
  const base: number = normalizeVideoCacheLimitMB(current);
  const next: number = base + delta * VIDEO_CACHE_LIMIT_STEP_MB;
  if (next < MIN_VIDEO_CACHE_LIMIT_MB) { return MIN_VIDEO_CACHE_LIMIT_MB; }
  if (next > MAX_VIDEO_CACHE_LIMIT_MB) { return MAX_VIDEO_CACHE_LIMIT_MB; }
  return Math.round(next);
}

export function videoCacheLimitLabel(mb: number | undefined): string {
  const v: number = normalizeVideoCacheLimitMB(mb);
  if (v >= 1024) {
    return (v / 1024).toFixed(1) + ' GB';
  }
  return v + ' MB';
}

// Human readable usage label for the video disk cache files currently on disk.
export function videoCacheUsageLabel(bytes: number | undefined): string {
  const b: number = bytes === undefined || bytes < 0 || isNaN(bytes) ? 0 : bytes;
  if (b >= 1024 * 1024 * 1024) {
    return (Math.round(b / (1024 * 1024 * 10.24)) / 100).toFixed(2) + ' GB';
  }
  if (b >= 1024 * 1024) {
    return (Math.round(b / (1024 * 102.4)) / 10).toFixed(1) + ' MB';
  }
  return Math.round(b / 1024) + ' KB';
}

// Decides whether the cache applies to a playback request and with which parameters.
// Cache only applies to the in-app decoder reading a progressive http:// URL: local files
// are already local, https:// is not handled by the bundled FFmpeg (no TLS), and HLS /
// server-transcoded streams are segmented downloads that this cache does not store.
export function planVideoCache(mode: string, limitMB: number | undefined, url: string, isHls: boolean,
  isLocal: boolean): VideoCachePlan {
  const normMode: string = normalizeVideoCacheMode(mode);
  const limit: number = normalizeVideoCacheLimitMB(limitMB);
  const nativeMode: number = nativeVideoCacheMode(normMode);
  if (nativeMode === 0) {
    return { enabled: false, nativeMode: 0, limitMB: limit, reason: '缓存已关闭' };
  }
  if (isLocal) {
    return { enabled: false, nativeMode: 0, limitMB: limit, reason: '本地文件无需缓存' };
  }
  const lower: string = url === undefined ? '' : url.toLowerCase();
  if (isHls || lower.indexOf('.m3u8') >= 0) {
    return { enabled: false, nativeMode: 0, limitMB: limit, reason: 'HLS / 服务端转码流不占用本地缓存' };
  }
  if (lower.indexOf('http://') !== 0) {
    return { enabled: false, nativeMode: 0, limitMB: limit, reason: '仅支持应用内解码的 HTTP 直连视频' };
  }
  return { enabled: true, nativeMode, limitMB: limit, reason: '' };
}
