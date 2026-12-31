// Home page helpers: hero recommendations, per-library shelves, rotating background wall and
// list pagination. Pure ArkTS/TS so the Node unit tests can compile and exercise the logic.

import { MediaItem, LibraryInfo, Kinds } from '../model/Types';

// Background wall rotates to another random library poster every 30 minutes.
export const HOME_WALL_ROTATE_MS: number = 30 * 60 * 1000;
// Hero (推荐) carousel advances automatically every 9 seconds.
export const HOME_HERO_ROTATE_MS: number = 9000;
export const HOME_HERO_MAX: number = 6;
export const HOME_SHELF_MAX_LIBS: number = 4;
export const HOME_SHELF_LIMIT: number = 12;
export const HOME_LATEST_ROW_MAX: number = 16;
export const HOME_RESUME_ROW_MAX: number = 14;
export const PAGE_STEP = 60;
// Music lists (全部歌曲 / 全部艺人 / 专辑歌曲) show 20 rows per page with prev/next paging.
export const MUSIC_PAGE_SIZE = 20;
// Single-source song enumeration cap for Emby / Navidrome.
export const ALL_SONGS_SOURCE_MAX = 5000;

export interface HomeShelf {
  library: LibraryInfo;
  items: MediaItem[];
}

export function isVideoKind(kind: string): boolean {
  return kind === Kinds.MOVIE || kind === Kinds.SERIES || kind === Kinds.EPISODE || kind === Kinds.VIDEO;
}

export function itemKey(item: MediaItem): string {
  return item.sourceId + ':' + item.id;
}

export function posterText(item: MediaItem): string {
  return item.poster === undefined ? '' : item.poster;
}

export function backdropText(item: MediaItem): string {
  return item.backdrop === undefined ? '' : item.backdrop;
}

export function hasArtwork(item: MediaItem): boolean {
  return posterText(item).length > 0 || backdropText(item).length > 0;
}

// "★ 8.3" when the server supplied a rating, otherwise an empty string.
export function ratingText(rating: number | undefined): string {
  if (rating === undefined || !(rating > 0)) { return ''; }
  return '★ ' + (Math.round(rating * 10) / 10).toFixed(1);
}

// "2023" / "2023 · 动画" style meta line for poster tiles.
export function posterMeta(item: MediaItem): string {
  const bits: string[] = [];
  if (item.year !== undefined && item.year.length > 0) { bits.push(item.year); }
  const r: string = ratingText(item.rating);
  if (r.length > 0) { bits.push(r); }
  return bits.join('  ·  ');
}

function appendPool(out: MediaItem[], seen: string[], list: MediaItem[]): void {
  for (let i = 0; i < list.length; i++) {
    const it: MediaItem = list[i];
    if (!isVideoKind(it.kind)) { continue; }
    if (!hasArtwork(it)) { continue; }
    const k: string = itemKey(it);
    if (seen.indexOf(k) >= 0) { continue; }
    seen.push(k);
    out.push(it);
  }
}

// Pool of video items used for the hero carousel and the background wall: library shelves
// first (newest items per library), then resume entries, then the aggregated latest feed.
export function homePool(shelves: HomeShelf[], latest: MediaItem[], resume: MediaItem[]): MediaItem[] {
  const out: MediaItem[] = [];
  const seen: string[] = [];
  for (let i = 0; i < shelves.length; i++) {
    appendPool(out, seen, shelves[i].items);
  }
  appendPool(out, seen, resume);
  appendPool(out, seen, latest);
  return out;
}

function heroScore(item: MediaItem): number {
  let score: number = 0;
  if (item.rating !== undefined && item.rating > 0) {
    const r: number = item.rating > 10 ? 10 : item.rating;
    score += r;
  }
  if (backdropText(item).length > 0) { score += 4; }
  const ov: string = item.overview === undefined ? '' : item.overview;
  if (ov.length > 0) { score += 1; }
  return score;
}

// Pick up to `limit` recommended items: higher rating first, items with real backdrops
// preferred (they look best behind the hero copy), original order breaks ties.
export function pickHeroItems(pool: MediaItem[], limit: number): MediaItem[] {
  const out: MediaItem[] = [];
  if (limit <= 0 || pool.length === 0) { return out; }
  const used: boolean[] = [];
  for (let i = 0; i < pool.length; i++) { used.push(false); }
  const count: number = limit < pool.length ? limit : pool.length;
  for (let n = 0; n < count; n++) {
    let best: number = -1;
    let bestScore: number = 0;
    for (let i = 0; i < pool.length; i++) {
      if (used[i]) { continue; }
      const score: number = heroScore(pool[i]) * 1000 - i;
      if (best < 0 || score > bestScore) {
        best = i;
        bestScore = score;
      }
    }
    if (best < 0) { break; }
    used[best] = true;
    out.push(pool[best]);
  }
  return out;
}

// Deterministic random index for the background wall: always a valid index and, when the
// pool has more than one entry, never the same item as the currently shown one.
export function nextWallIndex(size: number, current: number, rnd: number): number {
  if (size <= 0) { return -1; }
  if (size === 1) { return 0; }
  let r: number = rnd;
  if (!(r >= 0) || r >= 1) { r = 0; }
  let idx: number = Math.floor(r * size);
  if (idx < 0) { idx = 0; }
  if (idx >= size) { idx = size - 1; }
  if (idx === current) { idx = (idx + 1) % size; }
  return idx;
}

// Video items of one library preview: keep video kinds only, drop duplicates, cap the row.
export function shelfRowItems(items: MediaItem[], limit: number): MediaItem[] {
  const out: MediaItem[] = [];
  const seen: string[] = [];
  for (let i = 0; i < items.length && out.length < limit; i++) {
    const it: MediaItem = items[i];
    if (!isVideoKind(it.kind)) { continue; }
    const k: string = itemKey(it);
    if (seen.indexOf(k) >= 0) { continue; }
    seen.push(k);
    out.push(it);
  }
  return out;
}

export function visibleWindow(items: MediaItem[], visible: number): MediaItem[] {
  if (visible >= items.length) { return items; }
  return items.slice(0, visible);
}

export function initialPageVisible(total: number): number {
  if (total <= 0) { return 0; }
  return total < PAGE_STEP ? total : PAGE_STEP;
}

export function nextPageVisible(current: number, total: number): number {
  const next: number = current + PAGE_STEP;
  return next > total ? total : next;
}

export function moreRemaining(total: number, visible: number): number {
  const left: number = total - visible;
  return left > 0 ? left : 0;
}

// Number of pages for a list (at least 1 so the pager can show "1 / 1").
export function pageCount(total: number, size: number): number {
  if (total <= 0 || size <= 0) { return 1; }
  return Math.ceil(total / size);
}

// Clamp a requested page index into [0, pageCount - 1].
export function clampPage(index: number, total: number, size: number): number {
  const last: number = pageCount(total, size) - 1;
  if (!(index > 0)) { return 0; }
  if (index > last) { return last; }
  return Math.floor(index);
}

// Items of one page (page index is clamped first).
export function pageSlice(items: MediaItem[], index: number, size: number): MediaItem[] {
  if (size <= 0) { return []; }
  const p: number = clampPage(index, items.length, size);
  const start: number = p * size;
  return items.slice(start, start + size);
}

// Zero-based index of the first row on the page (for continuous numbering).
export function pageOffset(index: number, total: number, size: number): number {
  return clampPage(index, total, size) * (size > 0 ? size : 0);
}
