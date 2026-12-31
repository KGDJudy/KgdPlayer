// Music local cache ("音乐缓存"): persistent disk cache shared across sessions.
//
// Default: enabled, 1.0 GB capacity (512 MB – 2 GB, 512 MB steps). When the cache is full the
// oldest-accessed entries are evicted first to make room for the latest tracks (LRU).
// Pure ArkTS (no platform imports) so it can be compiled by tsc and unit tested in Node.

import { md5Hex } from './TextCodec';

export const DEFAULT_MUSIC_CACHE_ENABLED: boolean = true;
export const DEFAULT_MUSIC_CACHE_LIMIT_MB: number = 1024;
export const MIN_MUSIC_CACHE_LIMIT_MB: number = 512;
export const MAX_MUSIC_CACHE_LIMIT_MB: number = 2048;
export const MUSIC_CACHE_LIMIT_STEP_MB: number = 512;
// Head room kept free when evicting so the track that is about to be cached fits.
export const MUSIC_CACHE_RESERVE_BYTES: number = 16 * 1024 * 1024;

export function normalizeMusicCacheEnabled(value: boolean | undefined): boolean {
  if (value === undefined) { return DEFAULT_MUSIC_CACHE_ENABLED; }
  return value === true;
}

export function normalizeMusicCacheLimitMB(value: number | undefined): number {
  if (value === undefined || typeof value !== 'number' || isNaN(value) || value <= 0) {
    return DEFAULT_MUSIC_CACHE_LIMIT_MB;
  }
  const v: number = Math.round(value);
  if (v < MIN_MUSIC_CACHE_LIMIT_MB) { return MIN_MUSIC_CACHE_LIMIT_MB; }
  if (v > MAX_MUSIC_CACHE_LIMIT_MB) { return MAX_MUSIC_CACHE_LIMIT_MB; }
  return v;
}

export function stepMusicCacheLimitMB(current: number | undefined, delta: number): number {
  const base: number = normalizeMusicCacheLimitMB(current);
  const next: number = base + delta * MUSIC_CACHE_LIMIT_STEP_MB;
  if (next < MIN_MUSIC_CACHE_LIMIT_MB) { return MIN_MUSIC_CACHE_LIMIT_MB; }
  if (next > MAX_MUSIC_CACHE_LIMIT_MB) { return MAX_MUSIC_CACHE_LIMIT_MB; }
  return Math.round(next);
}

export function musicCacheLimitLabel(mb: number | undefined): string {
  const v: number = normalizeMusicCacheLimitMB(mb);
  if (v >= 1024) {
    return (v / 1024).toFixed(1) + ' GB';
  }
  return v + ' MB';
}

export function musicCacheUsageLabel(bytes: number | undefined): string {
  const b: number = bytes === undefined || bytes < 0 || isNaN(bytes) ? 0 : bytes;
  if (b >= 1024 * 1024 * 1024) {
    return (Math.round(b / (1024 * 1024 * 10.24)) / 100).toFixed(2) + ' GB';
  }
  if (b >= 1024 * 1024) {
    return (Math.round(b / (1024 * 102.4)) / 10).toFixed(1) + ' MB';
  }
  return Math.round(b / 1024) + ' KB';
}

export interface MusicCachePlan {
  enabled: boolean;
  limitMB: number;
  reason: string;
}

// Music cache applies to in-app decoded streaming audio (http:// progressive streams).
// Local files are already on disk, HLS segmented audio and https:// (no TLS in built-in
// FFmpeg) are not cached.
export function planMusicCache(enabled: boolean | undefined, limitMB: number | undefined,
  url: string, isAudio: boolean, isLocal: boolean, isHls: boolean): MusicCachePlan {
  const limit: number = normalizeMusicCacheLimitMB(limitMB);
  if (normalizeMusicCacheEnabled(enabled) !== true) {
    return { enabled: false, limitMB: limit, reason: '音乐缓存已关闭' };
  }
  if (!isAudio) {
    return { enabled: false, limitMB: limit, reason: '仅对音乐（音频）生效' };
  }
  if (isLocal) {
    return { enabled: false, limitMB: limit, reason: '本地文件无需缓存' };
  }
  const lower: string = url === undefined ? '' : url.toLowerCase();
  if (lower.length === 0) {
    return { enabled: false, limitMB: limit, reason: '无播放地址' };
  }
  if (isHls || lower.indexOf('.m3u8') >= 0) {
    return { enabled: false, limitMB: limit, reason: 'HLS 分片音频不占用音乐缓存' };
  }
  if (lower.indexOf('http://') !== 0) {
    return { enabled: false, limitMB: limit, reason: '仅支持应用内解码的 HTTP 直连音频' };
  }
  return { enabled: true, limitMB: limit, reason: '' };
}

// Stable cache key for a track URL (MD5 of the URL).
export function musicCacheKey(url: string): string {
  return md5Hex(url === undefined ? '' : url);
}

export function musicCacheFileName(key: string): string {
  return key + '.cache';
}

export function musicCacheFilePath(cacheDir: string, url: string): string {
  const dir: string = cacheDir.endsWith('/') ? cacheDir.substring(0, cacheDir.length - 1) : cacheDir;
  return dir + '/music/' + musicCacheFileName(musicCacheKey(url));
}

// A cached music file entry used for LRU eviction planning.
export interface MusicCacheEntry {
  name: string;
  sizeBytes: number;
  lastAccessMs: number;
}

// Returns the file names that should be deleted (oldest lastAccessMs first) so that
// total cached bytes + incoming estimate stays within the configured limit.
export function planMusicEvictions(entries: MusicCacheEntry[], limitBytes: number,
  incomingBytes: number, reserveBytes: number = MUSIC_CACHE_RESERVE_BYTES): string[] {
  const limit: number = limitBytes > 0 ? limitBytes : DEFAULT_MUSIC_CACHE_LIMIT_MB * 1024 * 1024;
  const reserve: number = incomingBytes > 0 ? incomingBytes : reserveBytes;
  let total: number = 0;
  for (let i = 0; i < entries.length; i++) {
    total += entries[i].sizeBytes > 0 ? entries[i].sizeBytes : 0;
  }
  if (total + reserve <= limit) { return []; }
  const sorted: MusicCacheEntry[] = entries.slice();
  sorted.sort((a: MusicCacheEntry, b: MusicCacheEntry) => a.lastAccessMs - b.lastAccessMs);
  const out: string[] = [];
  let remaining: number = total;
  for (let i = 0; i < sorted.length && remaining + reserve > limit; i++) {
    out.push(sorted[i].name);
    remaining -= sorted[i].sizeBytes > 0 ? sorted[i].sizeBytes : 0;
  }
  return out;
}
