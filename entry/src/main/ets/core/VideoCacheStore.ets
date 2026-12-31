// Video disk cache file management ("缓冲/预加载" → 清空缓存).
// The native decoder (cacheMode 2) writes read-ahead data of an in-app decoded progressive
// HTTP video to a temporary file named kgd_vcache_<pid>_<seq>.tmp under the app cache
// directory and removes it when playback ends; this module scans / clears those files so the
// user can free space immediately (e.g. after an interrupted playback).
// ArkTS module using @kit.CoreFileKit; the pure formatting helpers stay in VideoCache.ets.

import { fileIo } from '@kit.CoreFileKit';

export interface VideoCacheScan {
  files: number;
  totalBytes: number;
}

function isVideoCacheName(name: string): boolean {
  return name.indexOf('kgd_vcache_') === 0 && name.endsWith('.tmp');
}

export function scanVideoCache(cacheDir: string): VideoCacheScan {
  let files: number = 0;
  let total: number = 0;
  if (cacheDir.length === 0) {
    return { files: 0, totalBytes: 0 };
  }
  const base: string = cacheDir.endsWith('/') ? cacheDir.substring(0, cacheDir.length - 1) : cacheDir;
  try {
    const names: string[] = fileIo.listFileSync(base);
    for (let i = 0; i < names.length; i++) {
      const name: string = names[i];
      if (!isVideoCacheName(name)) { continue; }
      try {
        const st: fileIo.Stat = fileIo.statSync(base + '/' + name);
        const size: number = st.size > 0 ? st.size : 0;
        files++;
        total += size;
      } catch (e) {
        // skip unreadable entry
      }
    }
  } catch (e) {
    // directory missing: empty cache
  }
  return { files: files, totalBytes: total };
}

export function videoCacheUsedBytes(cacheDir: string): number {
  return scanVideoCache(cacheDir).totalBytes;
}

// Deletes every video cache temporary file under the app cache directory. Returns the
// number of removed files.
export function clearVideoCache(cacheDir: string): number {
  if (cacheDir.length === 0) { return 0; }
  const base: string = cacheDir.endsWith('/') ? cacheDir.substring(0, cacheDir.length - 1) : cacheDir;
  let removed: number = 0;
  try {
    const names: string[] = fileIo.listFileSync(base);
    for (let i = 0; i < names.length; i++) {
      const name: string = names[i];
      if (!isVideoCacheName(name)) { continue; }
      try {
        fileIo.unlinkSync(base + '/' + name);
        removed++;
      } catch (e) {
        // ignore
      }
    }
  } catch (e) {
    // directory missing: nothing to clear
  }
  return removed;
}
