// Persistent music cache file management (scan / LRU eviction / clear).
// ArkTS module (uses @kit.CoreFileKit fileIo) — kept separate from the pure
// core/MusicCache.ets logic so the latter stays testable under Node.

import { fileIo } from '@kit.CoreFileKit';
import {
  MusicCacheEntry, MusicCachePlan, planMusicCache, planMusicEvictions, musicCacheFileName,
  musicCacheKey, normalizeMusicCacheLimitMB
} from './MusicCache';

export interface MusicCacheScan {
  entries: MusicCacheEntry[];
  totalBytes: number;
}

export interface MusicCachePrepare {
  enabled: boolean;
  cacheFile: string;
  cacheExisted: boolean;
  evictedCount: number;
  evictedBytes: number;
  usedBytes: number;
  limitMB: number;
  reason: string;
}

export function musicCacheDir(cacheDir: string): string {
  const base: string = cacheDir.endsWith('/') ? cacheDir.substring(0, cacheDir.length - 1) : cacheDir;
  return base + '/music';
}

function ensureMusicDir(cacheDir: string): string {
  const dir: string = musicCacheDir(cacheDir);
  try {
    fileIo.mkdirSync(dir, true);
  } catch (e) {
    // already exists
  }
  return dir;
}

export function scanMusicCache(cacheDir: string): MusicCacheScan {
  const dir: string = musicCacheDir(cacheDir);
  const entries: MusicCacheEntry[] = [];
  let total: number = 0;
  if (cacheDir.length === 0) {
    return { entries: entries, totalBytes: 0 };
  }
  try {
    const names: string[] = fileIo.listFileSync(dir);
    for (let i = 0; i < names.length; i++) {
      const name: string = names[i];
      if (!name.endsWith('.cache')) { continue; }
      try {
        const st: fileIo.Stat = fileIo.statSync(dir + '/' + name);
        const size: number = st.size > 0 ? st.size : 0;
        const ms: number = st.mtime > 0 ? st.mtime * 1000 : 0;
        entries.push({ name: name, sizeBytes: size, lastAccessMs: ms });
        total += size;
      } catch (e) {
        // skip unreadable entry
      }
    }
  } catch (e) {
    // directory missing: empty cache
  }
  return { entries: entries, totalBytes: total };
}

export function musicCacheUsedBytes(cacheDir: string): number {
  return scanMusicCache(cacheDir).totalBytes;
}

export function clearMusicCache(cacheDir: string): number {
  const scan: MusicCacheScan = scanMusicCache(cacheDir);
  const dir: string = musicCacheDir(cacheDir);
  let removed: number = 0;
  for (let i = 0; i < scan.entries.length; i++) {
    try {
      fileIo.unlinkSync(dir + '/' + scan.entries[i].name);
      removed++;
    } catch (e) {
      // ignore
    }
  }
  return removed;
}

// Updates the file mtime so recently played cached tracks survive LRU eviction.
function touchFile(path: string): void {
  try {
    const f: fileIo.File = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE);
    try {
      const first: ArrayBuffer = new ArrayBuffer(1);
      fileIo.readSync(f.fd, first, { offset: 0, length: 1 });
      fileIo.writeSync(f.fd, first, { offset: 0, length: 1 });
    } catch (e) {
      // ignore
    }
    fileIo.closeSync(f);
  } catch (e) {
    // ignore
  }
}

// Prepares the persistent cache file for a music URL: checks whether a complete cached
// file already exists (returns it for local playback), otherwise evicts the least recently
// used entries until the configured limit can hold the new track and returns its path.
export function prepareMusicCache(cacheDir: string, enabled: boolean, limitMB: number,
  url: string, isAudio: boolean, isLocal: boolean, isHls: boolean): MusicCachePrepare {
  const plan: MusicCachePlan = planMusicCache(enabled, limitMB, url, isAudio, isLocal, isHls);
  const limit: number = normalizeMusicCacheLimitMB(limitMB);
  const out: MusicCachePrepare = {
    enabled: false, cacheFile: '', cacheExisted: false, evictedCount: 0, evictedBytes: 0,
    usedBytes: 0, limitMB: limit, reason: plan.reason
  };
  if (!plan.enabled || cacheDir.length === 0) {
    if (plan.enabled && cacheDir.length === 0) { out.reason = '未取得应用缓存目录'; }
    return out;
  }
  const dir: string = ensureMusicDir(cacheDir);
  const key: string = musicCacheKey(url);
  const name: string = musicCacheFileName(key);
  const file: string = dir + '/' + name;
  let exists: boolean = false;
  try {
    exists = fileIo.accessSync(file);
  } catch (e) {
    exists = false;
  }
  const scan: MusicCacheScan = scanMusicCache(cacheDir);
  out.usedBytes = scan.totalBytes;
  if (exists) {
    touchFile(file);
    out.enabled = true;
    out.cacheFile = file;
    out.cacheExisted = true;
    out.reason = '命中本地音乐缓存';
    return out;
  }
  const others: MusicCacheEntry[] = [];
  for (let i = 0; i < scan.entries.length; i++) {
    if (scan.entries[i].name !== name) { others.push(scan.entries[i]); }
  }
  const limitBytes: number = limit * 1024 * 1024;
  const victims: string[] = planMusicEvictions(others, limitBytes, 0);
  let evictedBytes: number = 0;
  for (let i = 0; i < victims.length; i++) {
    for (let j = 0; j < others.length; j++) {
      if (others[j].name === victims[i]) {
        try {
          fileIo.unlinkSync(dir + '/' + victims[i]);
          out.evictedCount++;
          evictedBytes += others[j].sizeBytes;
        } catch (e) {
          // ignore
        }
        break;
      }
    }
  }
  out.evictedBytes = evictedBytes;
  out.enabled = true;
  out.cacheFile = file;
  out.cacheExisted = false;
  out.usedBytes = out.usedBytes - evictedBytes;
  out.reason = '将边播边写入音乐缓存';
  return out;
}
