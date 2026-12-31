// Pure protocol parsing for every provider. No platform imports: shared by the
// ArkTS clients and by Node unit tests (compiled with tsc).

import {
  Kinds, MediaItem, LibraryInfo, Providers, SourceKinds,
  asRecord, asArray, field, strOf, firstStr, numOf, firstNum, boolOf, objOf, arrOf, cleanText
} from '../model/Types';
import { md5Hex, sortedQueryForSign } from './TextCodec';
import { LyricLine, parseLrc } from './Lrc';
import { normalizeVideoQuality, videoQualityInfo, VideoQualityInfo } from './PlaybackQuality';

// ================================================================== shared

export function joinParts(parts: string[], sep: string): string {
  const out: string[] = [];
  for (let i = 0; i < parts.length; i++) {
    const p: string = parts[i].trim();
    if (p.length > 0) { out.push(p); }
  }
  return out.join(sep);
}

export function yearOf(text: string): string {
  if (!text) { return ''; }
  const m: string = text.trim();
  if (m.length >= 4 && /^\d{4}/.test(m)) {
    return m.substring(0, 4);
  }
  return '';
}

export function imageUrlWithToken(base: string, path: string, token: string): string {
  let u: string = base + path;
  if (token.length > 0) {
    u += (u.indexOf('?') >= 0 ? '&' : '?') + 'api_key=' + encodeURIComponent(token);
  }
  return u;
}

// ================================================================== Emby / Jellyfin (also KinoFlow / 极空间 / fnOS bridge / 绿联兼容入口)

export function embyAuthHeader(deviceId: string, token: string): string {
  let v: string = 'MediaBrowser Client="KgdPlayer", Device="KaihongOS Desktop", DeviceId="' + deviceId +
    '", Version="1.1"';
  if (token.length > 0) {
    v += ', Token="' + token + '"';
  }
  return v;
}

export function embyPrimaryUrl(base: string, itemId: string, tag: string, token: string, maxWidth: number): string {
  if (itemId.length === 0 || tag.length === 0) { return ''; }
  const path: string = '/Items/' + encodeURIComponent(itemId) + '/Images/Primary?maxWidth=' + maxWidth +
    '&quality=88&tag=' + encodeURIComponent(tag);
  return imageUrlWithToken(base, path, token);
}

export function embyBackdropUrl(base: string, itemId: string, tag: string, token: string, maxWidth: number): string {
  if (itemId.length === 0 || tag.length === 0) { return ''; }
  const path: string = '/Items/' + encodeURIComponent(itemId) + '/Images/Backdrop?maxWidth=' + maxWidth +
    '&quality=85&tag=' + encodeURIComponent(tag);
  return imageUrlWithToken(base, path, token);
}

function embyArtists(obj: Record<string, Object> | null): string {
  const arr: Object[] = arrOf(obj, 'Artists');
  const names: string[] = [];
  for (let i = 0; i < arr.length; i++) {
    if (typeof arr[i] === 'string') { names.push(arr[i] as string); }
  }
  if (names.length === 0) {
    const albumArtist: string = strOf(obj, 'AlbumArtist', '');
    if (albumArtist.length > 0) { return albumArtist; }
  }
  return names.join(' / ');
}

export function embyKindOf(type: string, collectionType: string): string {
  const t: string = type.toLowerCase();
  if (t === 'movie') { return Kinds.MOVIE; }
  if (t === 'series') { return Kinds.SERIES; }
  if (t === 'season') { return Kinds.SEASON; }
  if (t === 'episode') { return Kinds.EPISODE; }
  if (t === 'musicalbum') { return Kinds.ALBUM; }
  if (t === 'musicartist') { return Kinds.ARTIST; }
  if (t === 'audio') { return Kinds.SONG; }
  if (t === 'video') { return Kinds.VIDEO; }
  if (t === 'collectionfolder' || t === 'folder' || t === 'library') {
    return Kinds.LIBRARY;
  }
  const c: string = collectionType.toLowerCase();
  if (c === 'music') { return Kinds.ALBUM; }
  return Kinds.VIDEO;
}

export function embyLibraryType(collectionType: string, type: string): string {
  const c: string = collectionType.toLowerCase();
  if (c === 'movies' || c === 'homevideos' || c === 'musicvideos') { return 'movies'; }
  if (c === 'tvshows' || c === 'boxsets') { return 'tvshows'; }
  if (c === 'music') { return 'music'; }
  if (c === 'mixed') { return 'mixed'; }
  const t: string = type.toLowerCase();
  if (t === 'music') { return 'music'; }
  return 'mixed';
}

export function embyImageTag(obj: Record<string, Object> | null, key: string): string {
  return strOf(objOf(obj, 'ImageTags'), key, '');
}

export function parseEmbyItem(obj: Record<string, Object>, sourceId: string, base: string, token: string,
  kindHint: string = ''): MediaItem {
  const type: string = strOf(obj, 'Type', '');
  const collectionType: string = strOf(obj, 'CollectionType', '');
  let kind: string = embyKindOf(type, collectionType);
  if (kindHint.length > 0 && (kind === Kinds.VIDEO || kindHint === Kinds.LIBRARY)) {
    kind = kindHint;
  }
  const id: string = strOf(obj, 'Id', '');
  const name: string = strOf(obj, 'Name', '未命名');
  const yearNum: number = numOf(obj, 'ProductionYear', 0);
  const year: string = yearNum > 1800 ? `${yearNum}` : '';
  const overview: string = cleanText(strOf(obj, 'Overview', ''));
  const rating: number = firstNum(obj, ['CommunityRating', 'CriticRating'], 0);
  const runtimeTicks: number = numOf(obj, 'RunTimeTicks', 0);
  let durationMs: number = runtimeTicks > 0 ? Math.round(runtimeTicks / 10000) : 0;
  const userData: Record<string, Object> | null = objOf(obj, 'UserData');
  const played: boolean = boolOf(userData, 'Played', false);
  const positionTicks: number = numOf(userData, 'PlaybackPositionTicks', 0);
  let progress: number = 0;
  const pct: number = numOf(userData, 'PlayedPercentage', 0);
  if (pct > 0) {
    progress = pct / 100;
  } else if (positionTicks > 0 && runtimeTicks > 0) {
    progress = positionTicks / runtimeTicks;
  }
  if (played) { progress = 1; }
  if (progress > 1) { progress = 1; }
  if (progress > 0 && progress < 0.02) { progress = 0; }

  const genres: Object[] = arrOf(obj, 'Genres');
  const genreText: string = genres.length > 0 && typeof genres[0] === 'string' ? (genres[0] as string) : '';
  const artists: string = embyArtists(obj);
  const album: string = strOf(obj, 'Album', '');
  const seriesName: string = strOf(obj, 'SeriesName', '');
  const seasonNum: number = numOf(obj, 'ParentIndexNumber', 0);
  const episodeNum: number = numOf(obj, 'IndexNumber', 0);

  let subtitle: string = '';
  if (kind === Kinds.SONG) {
    subtitle = joinParts([artists, album], ' · ');
  } else if (kind === Kinds.ALBUM) {
    subtitle = joinParts([artists, year], ' · ');
  } else if (kind === Kinds.ARTIST) {
    subtitle = year.length > 0 ? year : '艺人';
  } else if (kind === Kinds.EPISODE) {
    const sn: string = seasonNum > 0 ? 'S' + seasonNum : '';
    const en: string = episodeNum > 0 ? 'E' + episodeNum : '';
    subtitle = joinParts([sn + en, seriesName, year], ' · ');
  } else if (kind === Kinds.SEASON) {
    subtitle = joinParts([seriesName, year], ' · ');
  } else {
    subtitle = joinParts([year, genreText], ' · ');
  }

  // Artwork
  let poster: string = '';
  let backdrop: string = '';
  const primaryTag: string = embyImageTag(obj, 'Primary');
  const seriesTag: string = strOf(obj, 'SeriesPrimaryImageTag', '');
  const seriesId: string = strOf(obj, 'SeriesId', '');
  const albumId: string = strOf(obj, 'AlbumId', '');
  const albumTag: string = strOf(obj, 'AlbumPrimaryImageTag', '');
  if (kind === Kinds.SONG) {
    if (albumId.length > 0 && albumTag.length > 0) {
      poster = embyPrimaryUrl(base, albumId, albumTag, token, 500);
    } else if (primaryTag.length > 0) {
      poster = embyPrimaryUrl(base, id, primaryTag, token, 500);
    }
  } else if (kind === Kinds.EPISODE || kind === Kinds.SEASON) {
    if (seriesId.length > 0 && seriesTag.length > 0) {
      poster = embyPrimaryUrl(base, seriesId, seriesTag, token, 500);
    } else if (primaryTag.length > 0) {
      poster = embyPrimaryUrl(base, id, primaryTag, token, 500);
    }
  } else if (primaryTag.length > 0) {
    poster = embyPrimaryUrl(base, id, primaryTag, token, 500);
  }

  const backdropTags: Object[] = arrOf(obj, 'BackdropImageTags');
  if (backdropTags.length > 0 && typeof backdropTags[0] === 'string') {
    backdrop = embyBackdropUrl(base, id, backdropTags[0] as string, token, 1600);
  } else {
    const parentBackdropId: string = strOf(obj, 'ParentBackdropItemId', '');
    const parentBackdropTag: string = strOf(obj, 'ParentBackdropImageTag', '');
    if (parentBackdropId.length > 0 && parentBackdropTag.length > 0) {
      backdrop = embyBackdropUrl(base, parentBackdropId, parentBackdropTag, token, 1600);
    } else if (kind === Kinds.EPISODE && seriesId.length > 0) {
      // fall back to the series primary image as a wide hero
      const st: string = seriesTag;
      if (st.length > 0) {
        backdrop = embyPrimaryUrl(base, seriesId, st, token, 1600);
      }
    }
  }

  let extraValue: string = '';
  let sourceBitrate: number = 0;
  if (kind === Kinds.LIBRARY) {
    extraValue = embyLibraryType(collectionType, type);
  } else if (kind === Kinds.EPISODE || kind === Kinds.MOVIE) {
    const sources: Object[] = arrOf(obj, 'MediaSources');
    if (sources.length > 0) {
      const firstSource: Record<string, Object> | null = asRecord(sources[0]);
      extraValue = strOf(firstSource, 'Id', '');
      sourceBitrate = numOf(firstSource, 'Bitrate', 0);
    }
  }

  const playable: boolean = kind === Kinds.MOVIE || kind === Kinds.EPISODE || kind === Kinds.VIDEO || kind === Kinds.SONG;
  const item: MediaItem = {
    id: id,
    sourceId: sourceId,
    kind: kind,
    title: name,
    subtitle: subtitle,
    overview: overview,
    poster: poster,
    backdrop: backdrop,
    rating: rating,
    year: year,
    durationMs: durationMs,
    extra: extraValue,
    bitrate: sourceBitrate,
    parentId: strOf(obj, 'SeriesId', strOf(obj, 'SeasonId', strOf(obj, 'AlbumId', ''))),
    seriesId: strOf(obj, 'SeriesId', ''),
    seasonId: strOf(obj, 'SeasonId', ''),
    seasonNumber: numOf(obj, 'ParentIndexNumber', 0),
    index: episodeNum,
    progress: progress,
    transcodable: playable,
    tag: primaryTag
  };
  return item;
}

export function parseEmbyItems(json: Object | null, sourceId: string, base: string, token: string,
  kindHint: string = ''): MediaItem[] {
  const root: Record<string, Object> | null = asRecord(json);
  const items: Object[] = arrOf(root, 'Items');
  const out: MediaItem[] = [];
  for (let i = 0; i < items.length; i++) {
    const rec: Record<string, Object> | null = asRecord(items[i]);
    if (rec !== null) {
      out.push(parseEmbyItem(rec, sourceId, base, token, kindHint));
    }
  }
  return out;
}

// Some endpoints (e.g. /Items/Latest) return a bare array instead of {Items:[...]}.
export function embyItemsFromAny(json: Object | null, sourceId: string, base: string, token: string,
  kindHint: string = ''): MediaItem[] {
  if (json !== null && Array.isArray(json)) {
    const arr: Object[] = json as Object[];
    const out: MediaItem[] = [];
    for (let i = 0; i < arr.length; i++) {
      const rec: Record<string, Object> | null = asRecord(arr[i]);
      if (rec !== null) {
        out.push(parseEmbyItem(rec, sourceId, base, token, kindHint));
      }
    }
    return out;
  }
  return parseEmbyItems(json, sourceId, base, token, kindHint);
}

export function parseEmbyViews(json: Object | null): LibraryInfo[] {
  const root: Record<string, Object> | null = asRecord(json);
  const items: Object[] = arrOf(root, 'Items');
  const out: LibraryInfo[] = [];
  for (let i = 0; i < items.length; i++) {
    const rec: Record<string, Object> | null = asRecord(items[i]);
    if (rec === null) { continue; }
    const id: string = strOf(rec, 'Id', '');
    if (id.length === 0) { continue; }
    const collectionType: string = strOf(rec, 'CollectionType', '');
    const type: string = strOf(rec, 'Type', '');
    const lib: LibraryInfo = {
      id: id,
      title: strOf(rec, 'Name', '媒体库'),
      type: embyLibraryType(collectionType, type)
    };
    out.push(lib);
  }
  return out;
}

export function embyTicks(ms: number): number {
  return Math.max(0, Math.round(ms * 10000));
}

// ================================================================== Plex

export function plexContainer(json: Object | null): Record<string, Object> | null {
  return objOf(asRecord(json), 'MediaContainer');
}

function plexImage(base: string, path: string, width: number, height: number): string {
  if (path.length === 0) { return ''; }
  let u: string = path;
  if (!u.startsWith('http://') && !u.startsWith('https://')) {
    u = base + (u.startsWith('/') ? u : '/' + u);
  }
  const sep: string = u.indexOf('?') >= 0 ? '&' : '?';
  return u + sep + 'width=' + width + '&height=' + height + '&fit=crop';
}

export function plexKindOf(type: string): string {
  const t: string = type.toLowerCase();
  if (t === 'movie') { return Kinds.MOVIE; }
  if (t === 'show' || t === 'series') { return Kinds.SERIES; }
  if (t === 'season') { return Kinds.SEASON; }
  if (t === 'episode') { return Kinds.EPISODE; }
  if (t === 'artist') { return Kinds.ARTIST; }
  if (t === 'album') { return Kinds.ALBUM; }
  if (t === 'track') { return Kinds.SONG; }
  if (t === 'video' || t === 'clip') { return Kinds.VIDEO; }
  return '';
}

export function parsePlexItem(obj: Record<string, Object>, sourceId: string, base: string): MediaItem {
  const type: string = strOf(obj, 'type', '');
  const kind: string = plexKindOf(type);
  const ratingKey: string = strOf(obj, 'ratingKey', strOf(obj, 'key', ''));
  const title: string = strOf(obj, 'title', '未命名');
  const yearNum: number = numOf(obj, 'year', 0);
  const year: string = yearNum > 1800 ? `${yearNum}` : '';
  const durationMs: number = numOf(obj, 'duration', 0);
  const viewOffset: number = numOf(obj, 'viewOffset', 0);
  let progress: number = 0;
  if (viewOffset > 0 && durationMs > 0) {
    progress = viewOffset / durationMs;
    if (progress > 0.98) { progress = 1; }
  }
  const thumb: string = strOf(obj, 'thumb', '');
  const art: string = strOf(obj, 'art', strOf(obj, 'grandparentThumb', strOf(obj, 'parentThumb', '')));
  let poster: string = plexImage(base, thumb, 500, 750);
  if (poster.length === 0 && kind === Kinds.EPISODE) {
    poster = plexImage(base, strOf(obj, 'grandparentThumb', strOf(obj, 'parentThumb', '')), 500, 750);
  }
  const backdrop: string = plexImage(base, art, 1600, 900);
  const parentIndex: number = numOf(obj, 'parentIndex', 0);
  const indexNum: number = numOf(obj, 'index', 0);
  const grandparentTitle: string = strOf(obj, 'grandparentTitle', '');
  const parentTitle: string = strOf(obj, 'parentTitle', '');
  const originalTitle: string = strOf(obj, 'originalTitle', '');

  let subtitle: string = '';
  if (kind === Kinds.SONG) {
    subtitle = joinParts([grandparentTitle, parentTitle], ' · ');
  } else if (kind === Kinds.ALBUM) {
    subtitle = joinParts([grandparentTitle.length > 0 ? grandparentTitle : strOf(obj, 'parentTitle', ''), year], ' · ');
  } else if (kind === Kinds.ARTIST) {
    subtitle = year.length > 0 ? year : '艺人';
  } else if (kind === Kinds.EPISODE) {
    const code: string = (parentIndex > 0 ? 'S' + parentIndex : '') + (indexNum > 0 ? 'E' + indexNum : '');
    subtitle = joinParts([code, grandparentTitle, year], ' · ');
  } else if (kind === Kinds.SEASON) {
    subtitle = joinParts([parentTitle, year], ' · ');
  } else {
    subtitle = year;
  }

  const playable: boolean = kind === Kinds.MOVIE || kind === Kinds.EPISODE || kind === Kinds.VIDEO || kind === Kinds.SONG;
  const item: MediaItem = {
    id: ratingKey,
    sourceId: sourceId,
    kind: kind,
    title: title,
    subtitle: subtitle,
    overview: cleanText(strOf(obj, 'summary', strOf(obj, 'tagline', ''))),
    poster: poster,
    backdrop: backdrop,
    rating: numOf(obj, 'rating', 0),
    year: year,
    durationMs: durationMs,
    extra: strOf(obj, 'key', ''),
    parentId: strOf(obj, 'parentRatingKey', strOf(obj, 'grandparentRatingKey', '')),
    seriesId: strOf(obj, 'grandparentRatingKey', ''),
    seasonId: strOf(obj, 'parentRatingKey', ''),
    seasonNumber: parentIndex,
    index: indexNum,
    progress: progress,
    transcodable: playable,
    fileName: originalTitle,
    tag: type
  };
  return item;
}

export function parsePlexItems(json: Object | null, sourceId: string, base: string, arrayKey: string): MediaItem[] {
  const container: Record<string, Object> | null = plexContainer(json);
  let arr: Object[] = arrOf(container, arrayKey);
  if (arr.length === 0) {
    arr = arrOf(container, 'Metadata');
  }
  if (arr.length === 0) {
    arr = arrOf(container, 'Directory');
  }
  if (arr.length === 0) {
    // Hub-style responses (/search, some recentlyAdded variants): flatten Hub[].Metadata
    const hubs: Object[] = arrOf(container, 'Hub');
    const flat: Object[] = [];
    for (let h = 0; h < hubs.length; h++) {
      const hub: Record<string, Object> | null = asRecord(hubs[h]);
      const metas: Object[] = arrOf(hub, 'Metadata');
      for (let m = 0; m < metas.length; m++) {
        flat.push(metas[m]);
      }
      const dirs: Object[] = arrOf(hub, 'Directory');
      for (let d = 0; d < dirs.length; d++) {
        flat.push(dirs[d]);
      }
    }
    arr = flat;
  }
  const out: MediaItem[] = [];
  for (let i = 0; i < arr.length; i++) {
    const rec: Record<string, Object> | null = asRecord(arr[i]);
    if (rec === null) { continue; }
    const kind: string = plexKindOf(strOf(rec, 'type', ''));
    if (kind.length === 0) { continue; }
    out.push(parsePlexItem(rec, sourceId, base));
  }
  return out;
}

export function parsePlexSections(json: Object | null): LibraryInfo[] {
  const container: Record<string, Object> | null = plexContainer(json);
  const dirs: Object[] = arrOf(container, 'Directory');
  const out: LibraryInfo[] = [];
  for (let i = 0; i < dirs.length; i++) {
    const rec: Record<string, Object> | null = asRecord(dirs[i]);
    if (rec === null) { continue; }
    const type: string = strOf(rec, 'type', '').toLowerCase();
    let libType: string = '';
    if (type === 'movie') { libType = 'movies'; }
    else if (type === 'show') { libType = 'tvshows'; }
    else if (type === 'artist') { libType = 'music'; }
    else { continue; }
    const lib: LibraryInfo = {
      id: strOf(rec, 'key', ''),
      title: strOf(rec, 'title', '媒体库'),
      type: libType
    };
    out.push(lib);
  }
  return out;
}

export interface PlexPlayTarget {
  partKey: string;
  container: string;
  videoCodec: string;
  audioCodec: string;
  width: number;
  height: number;
  durationMs: number;
  bitrate: number;
}

export function parsePlexPlayTarget(json: Object | null): PlexPlayTarget | null {
  const container: Record<string, Object> | null = plexContainer(json);
  const metas: Object[] = arrOf(container, 'Metadata');
  if (metas.length === 0) { return null; }
  const meta: Record<string, Object> | null = asRecord(metas[0]);
  const mediaList: Object[] = arrOf(meta, 'Media');
  if (mediaList.length === 0) { return null; }
  const media: Record<string, Object> | null = asRecord(mediaList[0]);
  const parts: Object[] = arrOf(media, 'Part');
  if (parts.length === 0) { return null; }
  const part: Record<string, Object> | null = asRecord(parts[0]);
  const partKey: string = strOf(part, 'key', '');
  if (partKey.length === 0) { return null; }
  const target: PlexPlayTarget = {
    partKey: partKey,
    container: strOf(media, 'container', strOf(part, 'container', '')),
    videoCodec: strOf(media, 'videoCodec', ''),
    audioCodec: strOf(media, 'audioCodec', ''),
    width: numOf(media, 'width', 0),
    height: numOf(media, 'height', 0),
    durationMs: numOf(media, 'duration', 0),
    bitrate: numOf(media, 'bitrate', 0)
  };
  return target;
}

// ================================================================== fnOS (飞牛影视)

export class FnosConst {
  static readonly API_KEY: string = 'NDzZTVxnRKP8Z0jXg1VAMonaG8akvh';
  static readonly API_SECRET: string = '16CCEB3D-AB42-077D-36A1-F355324E4237';
  static readonly PLAYER_UA: string = '1.12.0 (com.trim.media; build:1120009; Android 16) Flutter/3.11.5';
  static readonly APP_NAME: string = 'trimemedia-web';
  static readonly IP_FINGERPRINT: string = '16a9d43e38a5f992b3f1c44d68940523';
}

export function buildFnosAuthx(signedPath: string, signData: string, nonce: string, ts: number): string {
  const bodyHash: string = md5Hex(signData);
  const sign: string = md5Hex(FnosConst.API_KEY + '_' + signedPath + '_' + nonce + '_' + ts + '_' + bodyHash + '_' +
  FnosConst.API_SECRET);
  return 'nonce=' + nonce + '&timestamp=' + ts + '&sign=' + sign;
}

export function fnosQuerySignData(pairs: Record<string, string>): string {
  return sortedQueryForSign(pairs);
}

export function fnosImageUrl(base: string, path: string): string {
  const p: string = path.trim();
  if (p.length === 0) { return ''; }
  if (p.startsWith('http://') || p.startsWith('https://')) { return p; }
  if (p.startsWith('/v/api')) {
    return base + p + (p.indexOf('?') >= 0 ? '&' : '?') + 'w=500';
  }
  if (p.startsWith('/')) {
    return base + '/v/api/v1/sys/img' + p + '?w=500';
  }
  return base + '/v/api/v1/sys/img/' + p + '?w=500';
}

export function fnosBackdropUrl(base: string, path: string): string {
  const u: string = fnosImageUrl(base, path);
  if (u.length === 0) { return ''; }
  return u.split('w=500').join('w=1280');
}

function flexStringFirst(value: Object | null): string {
  if (value === null) { return ''; }
  if (typeof value === 'string') {
    const s: string = value as string;
    const rows: string[] = s.split('\n');
    for (let i = 0; i < rows.length; i++) {
      const t: string = rows[i].trim();
      if (t.length > 0) {
        const comma: number = t.indexOf(',');
        return comma > 0 ? t.substring(0, comma).trim() : t;
      }
    }
    return '';
  }
  if (Array.isArray(value)) {
    const arr: Object[] = value as Object[];
    for (let i = 0; i < arr.length; i++) {
      const one: string = flexStringFirst(arr[i]);
      if (one.length > 0) { return one; }
    }
  }
  return '';
}

function flexStrField(obj: Record<string, Object> | null, keys: string[]): string {
  for (let i = 0; i < keys.length; i++) {
    const one: string = flexStringFirst(field(obj, keys[i]));
    if (one.length > 0) { return one; }
  }
  return '';
}

export function fnosKindOf(type: string): string {
  const t: string = type.toLowerCase();
  if (t === 'movie') { return Kinds.MOVIE; }
  if (t === 'tv' || t === 'series') { return Kinds.SERIES; }
  if (t === 'season') { return Kinds.SEASON; }
  if (t === 'episode') { return Kinds.EPISODE; }
  if (t === 'directory') { return Kinds.SERIES; }
  if (t === 'video') { return Kinds.VIDEO; }
  return '';
}

export function fnosLibraryType(category: string): string {
  const c: string = category.toLowerCase();
  if (c === 'movie') { return 'movies'; }
  if (c === 'tv') { return 'tvshows'; }
  return 'mixed';
}

export function parseFnosLibraries(data: Object | null): LibraryInfo[] {
  const arr: Object[] = asArray(data);
  const out: LibraryInfo[] = [];
  for (let i = 0; i < arr.length; i++) {
    const rec: Record<string, Object> | null = asRecord(arr[i]);
    if (rec === null) { continue; }
    const guid: string = firstStr(rec, ['guid', 'item_guid', 'id'], '');
    if (guid.length === 0) { continue; }
    const lib: LibraryInfo = {
      id: guid,
      title: firstStr(rec, ['title', 'name'], '媒体库'),
      type: fnosLibraryType(firstStr(rec, ['category', 'type'], ''))
    };
    out.push(lib);
  }
  return out;
}

export function parseFnosItem(obj: Record<string, Object>, sourceId: string, base: string): MediaItem {
  const type: string = firstStr(obj, ['type', 'item_type'], '');
  let kind: string = fnosKindOf(type);
  const guid: string = firstStr(obj, ['guid', 'item_guid', 'id'], '');
  if (kind.length === 0 && guid.length > 0) { kind = Kinds.VIDEO; }
  const title: string = firstStr(obj, ['title', 'name', 'tv_title', 'original_title'], '未命名');
  const yearSource: string = firstStr(obj, ['release_date', 'first_air_date', 'air_date', 'premiere_date'], '');
  const year: string = yearOf(yearSource);
  const overview: string = cleanText(firstStr(obj, ['overview', 'description', 'intro'], ''));
  const rating: number = firstNum(obj, ['vote_average', 'rating'], 0);
  const runtimeMin: number = firstNum(obj, ['runtime'], 0);
  const durationSec: number = firstNum(obj, ['duration'], 0);
  let durationMs: number = 0;
  if (durationSec > 0) { durationMs = Math.round(durationSec * 1000); }
  else if (runtimeMin > 0) { durationMs = Math.round(runtimeMin * 60000); }
  const tsSec: number = firstNum(obj, ['ts'], 0);
  const watched: boolean = firstNum(obj, ['is_watched', 'watched'], 0) !== 0;
  let progress: number = 0;
  if (watched) {
    progress = 1;
  } else if (tsSec > 0 && durationSec > 0) {
    progress = tsSec / durationSec;
    if (progress > 1) { progress = 1; }
  }
  const posterPath: string = flexStrField(obj, ['poster', 'posters', 'poster_list', 'cover', 'cover_url']);
  const backdropPath: string = flexStrField(obj, ['backdrops', 'backdrop', 'backdrop_url']);
  const seriesGuid: string = firstStr(obj, ['series_guid', 'tv_guid', 'parent_guid'], '');
  const parentTitle: string = firstStr(obj, ['parent_title', 'tv_title'], '');
  const seasonNum: number = firstNum(obj, ['season_number', 'season_num'], 0);
  const episodeNum: number = firstNum(obj, ['episode_number', 'episode_num'], 0);
  const seasons: number = firstNum(obj, ['number_of_seasons'], 0);
  const fallbackPoster: string = firstStr(obj, ['poster'], '');
  const fPoster: string = flexStringFirst(field(obj, 'posters'));
  const posterSource: string = posterPath.length > 0 ? posterPath : (fallbackPoster.length > 0 ? fallbackPoster : fPoster);

  let subtitle: string = '';
  if (kind === Kinds.EPISODE) {
    const code: string = (seasonNum > 0 ? 'S' + seasonNum : '') + (episodeNum > 0 ? 'E' + episodeNum : '');
    subtitle = joinParts([code, parentTitle, year], ' · ');
  } else if (kind === Kinds.SERIES) {
    subtitle = joinParts([year, seasons > 0 ? '共 ' + seasons + ' 季' : ''], ' · ');
  } else {
    subtitle = year;
  }

  const playable: boolean = kind === Kinds.MOVIE || kind === Kinds.EPISODE || kind === Kinds.VIDEO;
  const item: MediaItem = {
    id: guid,
    sourceId: sourceId,
    kind: kind,
    title: title,
    subtitle: subtitle,
    overview: overview,
    poster: fnosImageUrl(base, posterSource),
    backdrop: fnosBackdropUrl(base, backdropPath),
    rating: rating,
    year: year,
    durationMs: durationMs,
    extra: type,
    parentId: seriesGuid,
    seriesId: seriesGuid,
    seasonId: firstStr(obj, ['season_guid'], ''),
    seasonNumber: seasonNum,
    index: episodeNum,
    progress: progress,
    transcodable: false,
    fileName: firstStr(obj, ['file_name', 'filename'], ''),
    tag: type
  };
  return item;
}

export function parseFnosItems(data: Object | null, sourceId: string, base: string): MediaItem[] {
  let arr: Object[] = asArray(data);
  if (arr.length === 0) {
    const rec: Record<string, Object> | null = asRecord(data);
    arr = arrOf(rec, 'list');
  }
  const out: MediaItem[] = [];
  for (let i = 0; i < arr.length; i++) {
    const rec: Record<string, Object> | null = asRecord(arr[i]);
    if (rec === null) { continue; }
    const item: MediaItem = parseFnosItem(rec, sourceId, base);
    if (item.id.length > 0) {
      out.push(item);
    }
  }
  return out;
}

export interface FnosStreamChoice {
  directUrl: string;
  isM3u8: boolean;
  cloud: boolean;
  cookies: string[];
  userAgents: string[];
}

export function parseFnosStreamChoice(data: Object | null): FnosStreamChoice {
  const rec: Record<string, Object> | null = asRecord(data);
  const qualities: Object[] = arrOf(rec, 'direct_link_qualities');
  let directUrl: string = '';
  let isM3u8: boolean = false;
  if (qualities.length > 0) {
    const q: Record<string, Object> | null = asRecord(qualities[0]);
    directUrl = strOf(q, 'url', '');
    isM3u8 = boolOf(q, 'is_m3u8', false);
  }
  const cloudInfo: Object | null = field(rec, 'cloud_storage_info');
  const cloud: boolean = cloudInfo !== null && typeof cloudInfo === 'object' && !Array.isArray(cloudInfo) &&
    directUrl.length > 0;
  const header: Record<string, Object> | null = objOf(rec, 'header');
  const cookies: string[] = [];
  const uas: string[] = [];
  const rawCookies: Object[] = arrOf(header, 'Cookie');
  for (let i = 0; i < rawCookies.length; i++) {
    if (typeof rawCookies[i] === 'string') { cookies.push(rawCookies[i] as string); }
  }
  const rawUas: Object[] = arrOf(header, 'User-Agent');
  for (let i = 0; i < rawUas.length; i++) {
    if (typeof rawUas[i] === 'string') { uas.push(rawUas[i] as string); }
  }
  const out: FnosStreamChoice = {
    directUrl: directUrl,
    isM3u8: isM3u8,
    cloud: cloud,
    cookies: cookies,
    userAgents: uas
  };
  return out;
}

// ---- fnOS native API (/v/api/v1, 飞牛影视 Web / App 使用的接口) ----

export interface FnosEnvelope {
  code: number;
  message: string;
  data: Object | null;
}

// Every fnOS native API response is wrapped as { code, msg, data }; code 0 = success.
export function parseFnosEnvelope(json: Object | null): FnosEnvelope {
  const rec: Record<string, Object> | null = asRecord(json);
  if (rec === null) {
    return { code: -1, message: '返回内容无法解析', data: null };
  }
  return {
    code: numOf(rec, 'code', -1),
    message: strOf(rec, 'msg', ''),
    data: field(rec, 'data')
  };
}

export interface FnosPlayInfo {
  itemGuid: string;
  mediaGuid: string;
  videoGuid: string;
  audioGuid: string;
  subtitleGuid: string;
  tsSec: number;
}

// POST /v/api/v1/play/info -> { media_guid, video_guid, audio_guid, subtitle_guid, ts, item }
export function parseFnosPlayInfo(data: Object | null): FnosPlayInfo | null {
  const rec: Record<string, Object> | null = asRecord(data);
  if (rec === null) { return null; }
  const mediaGuid: string = strOf(rec, 'media_guid', '');
  if (mediaGuid.length === 0) { return null; }
  const item: Record<string, Object> | null = objOf(rec, 'item');
  return {
    itemGuid: item !== null ? strOf(item, 'guid', '') : strOf(rec, 'item_guid', ''),
    mediaGuid: mediaGuid,
    videoGuid: strOf(rec, 'video_guid', ''),
    audioGuid: strOf(rec, 'audio_guid', ''),
    subtitleGuid: strOf(rec, 'subtitle_guid', ''),
    tsSec: numOf(rec, 'ts', 0)
  };
}

export interface FnosQuality {
  resolution: string;
  bitrate: number;
}

export interface FnosStreamDetail {
  hasCloudDirect: boolean;
  directUrl: string;
  isM3u8: boolean;
  cookies: string[];
  userAgents: string[];
  videoGuid: string;
  videoCodec: string;
  resolution: string;
  bitrate: number;
  audioGuid: string;
  audioCodec: string;
  audioChannels: number;
  fileName: string;
  // Server-side transcode targets reported by /v/api/v1/stream (qualities: [{resolution, bitrate}]).
  qualities: FnosQuality[];
}

// Parses the "qualities" array returned by /v/api/v1/stream. Each entry is a resolution label
// accepted by play/play (e.g. "1080", "720", "4k") and its target bitrate in bit/s.
export function parseFnosQualities(data: Object | null): FnosQuality[] {
  const rec: Record<string, Object> | null = asRecord(data);
  const arr: Object[] = arrOf(rec, 'qualities');
  const out: FnosQuality[] = [];
  for (let i = 0; i < arr.length; i++) {
    const q: Record<string, Object> | null = asRecord(arr[i]);
    if (q === null) { continue; }
    const resolution: string = strOf(q, 'resolution', '');
    const bps: number = numOf(q, 'bitrate', 0);
    if (resolution.length > 0 && bps > 0) {
      out.push({ resolution: resolution, bitrate: bps });
    }
  }
  return out;
}

export function fnosResolutionHeight(resolution: string): number {
  const r: string = resolution.trim().toLowerCase();
  if (r === '8k') { return 4320; }
  if (r === '4k') { return 2160; }
  const trimmed: string = r.endsWith('p') ? r.substring(0, r.length - 1) : r;
  const n: number = parseInt(trimmed, 10);
  return isNaN(n) ? 0 : n;
}

function pickFnosQuality(qualities: FnosQuality[], maxHeight: number, maxBitrate: number): FnosQuality | null {
  let best: FnosQuality | null = null;
  let bestH: number = -1;
  let bestBr: number = -1;
  for (let i = 0; i < qualities.length; i++) {
    const q: FnosQuality = qualities[i];
    const h: number = fnosResolutionHeight(q.resolution);
    if (h <= 0) { continue; }
    if (maxHeight > 0 && h > maxHeight) { continue; }
    if (maxBitrate > 0 && q.bitrate > maxBitrate) { continue; }
    if (h > bestH || (h === bestH && q.bitrate > bestBr)) {
      best = q;
      bestH = h;
      bestBr = q.bitrate;
    }
  }
  return best;
}

// Maps the active online-quality preset ("auto", "1080p", ...) to a fnOS transcode target.
// "auto" (and any preset with no cap) picks the highest resolution / bitrate available; a
// capped preset picks the highest quality within the cap and relaxes the bitrate cap (then the
// resolution cap) only when no exact match exists, so playback still starts.
export function selectFnosQuality(qualities: FnosQuality[], qualityId: string): FnosQuality | null {
  if (qualities.length === 0) { return null; }
  const info: VideoQualityInfo = videoQualityInfo(normalizeVideoQuality(qualityId));
  let pick: FnosQuality | null = pickFnosQuality(qualities, info.maxHeight, info.videoBitrate);
  if (pick === null) { pick = pickFnosQuality(qualities, info.maxHeight, 0); }
  if (pick !== null) { return pick; }
  // No quality is within the requested resolution cap (e.g. 360P on a 480P+ source):
  // choose the smallest available target so the stream stays as light as possible.
  let smallest: FnosQuality | null = null;
  let smallestH: number = 999999;
  let smallestBr: number = 999999999;
  for (let i = 0; i < qualities.length; i++) {
    const q: FnosQuality = qualities[i];
    const h: number = fnosResolutionHeight(q.resolution);
    if (h <= 0) { continue; }
    if (h < smallestH || (h === smallestH && q.bitrate < smallestBr)) {
      smallest = q;
      smallestH = h;
      smallestBr = q.bitrate;
    }
  }
  return smallest;
}

// POST /v/api/v1/stream -> track list, direct link (cloud media) and file info.
export function parseFnosStreamDetail(data: Object | null): FnosStreamDetail {
  const rec: Record<string, Object> | null = asRecord(data);
  const base: FnosStreamChoice = parseFnosStreamChoice(data);
  const qualities: Object[] = arrOf(rec, 'direct_link_qualities');
  const video: Record<string, Object> | null = objOf(rec, 'video_stream');
  const audios: Object[] = arrOf(rec, 'audio_streams');
  const audio: Record<string, Object> | null = audios.length > 0 ? asRecord(audios[0]) : null;
  const file: Record<string, Object> | null = objOf(rec, 'file_stream');
  const width: number = numOf(video, 'width', 0);
  const height: number = numOf(video, 'height', 0);
  let resolution: string = strOf(video, 'resolution_type', '');
  if (resolution.length === 0 && width > 0 && height > 0) { resolution = width + 'x' + height; }
  return {
    hasCloudDirect: qualities.length > 0,
    directUrl: base.directUrl,
    isM3u8: base.isM3u8,
    cookies: base.cookies,
    userAgents: base.userAgents,
    videoGuid: strOf(video, 'guid', ''),
    videoCodec: strOf(video, 'codec_name', ''),
    resolution: resolution,
    bitrate: numOf(video, 'bps', 0),
    audioGuid: strOf(audio, 'guid', ''),
    audioCodec: strOf(audio, 'codec_name', 'acodec'),
    audioChannels: numOf(audio, 'channels', 2),
    fileName: strOf(file, 'file_name', ''),
    qualities: parseFnosQualities(data)
  };
}

// ================================================================== Navidrome / Subsonic

export function subsonicQuery(user: string, password: string, salt: string): string {
  const token: string = md5Hex(password + salt);
  return 'u=' + encodeURIComponent(user) + '&t=' + token + '&s=' + encodeURIComponent(salt) +
    '&v=1.16.1&c=KgdPlayer&f=json';
}

export function subsonicEnvelope(json: Object | null): Record<string, Object> | null {
  return objOf(asRecord(json), 'subsonic-response');
}

export function subsonicError(json: Object | null): string {
  const env: Record<string, Object> | null = subsonicEnvelope(json);
  if (env === null) { return '服务器返回了无效的 Subsonic 响应'; }
  const status: string = strOf(env, 'status', '');
  if (status === 'ok' || status === '') { return ''; }
  const err: Record<string, Object> | null = objOf(env, 'error');
  const code: number = numOf(err, 'code', 0);
  const msg: string = strOf(err, 'message', '未知错误');
  if (code === 40) { return '账号或密码错误'; }
  if (code === 41) { return '服务器不支持 Token 认证'; }
  if (code === 50) { return '当前账号无权限执行此操作'; }
  if (code === 60) { return '服务器试用期已过'; }
  return msg + '（Subsonic ' + code + '）';
}

export function subsonicCoverUrl(base: string, coverArtId: string, authQuery: string, size: number): string {
  if (coverArtId.length === 0) { return ''; }
  return base + '/rest/getCoverArt?id=' + encodeURIComponent(coverArtId) + '&size=' + size + '&' + authQuery;
}

export function subsonicStreamUrl(base: string, songId: string, authQuery: string): string {
  return base + '/rest/stream?id=' + encodeURIComponent(songId) + '&format=raw&' + authQuery;
}

export function parseSubsonicAlbum(obj: Record<string, Object>, sourceId: string, base: string, authQuery: string): MediaItem {
  const id: string = strOf(obj, 'id', '');
  const artist: string = strOf(obj, 'artist', '');
  const yearNum: number = numOf(obj, 'year', 0);
  const year: string = yearNum > 0 ? `${yearNum}` : '';
  const songCount: number = numOf(obj, 'songCount', 0);
  const durationSec: number = numOf(obj, 'duration', 0);
  const coverArt: string = strOf(obj, 'coverArt', id);
  const item: MediaItem = {
    id: id,
    sourceId: sourceId,
    kind: Kinds.ALBUM,
    title: strOf(obj, 'name', '未命名专辑'),
    subtitle: joinParts([artist, year, songCount > 0 ? songCount + ' 首' : ''], ' · '),
    overview: '',
    poster: subsonicCoverUrl(base, coverArt, authQuery, 500),
    backdrop: subsonicCoverUrl(base, coverArt, authQuery, 1000),
    rating: numOf(obj, 'userRating', 0),
    year: year,
    durationMs: Math.round(durationSec * 1000),
    extra: '',
    parentId: strOf(obj, 'artistId', ''),
    index: 0,
    progress: 0,
    transcodable: false,
    tag: 'album'
  };
  return item;
}

export function parseSubsonicAlbums(albums: Object[], sourceId: string, base: string, authQuery: string): MediaItem[] {
  const out: MediaItem[] = [];
  for (let i = 0; i < albums.length; i++) {
    const rec: Record<string, Object> | null = asRecord(albums[i]);
    if (rec !== null && strOf(rec, 'id', '').length > 0) {
      out.push(parseSubsonicAlbum(rec, sourceId, base, authQuery));
    }
  }
  return out;
}

export function parseSubsonicArtist(obj: Record<string, Object>, sourceId: string, base: string,
  authQuery: string): MediaItem {
  const id: string = strOf(obj, 'id', '');
  const albumCount: number = numOf(obj, 'albumCount', 0);
  const coverArt: string = strOf(obj, 'coverArt', '');
  // Artist artwork has to be requested through getCoverArt like albums/songs; using the bare
  // coverArt id as the poster URL made every cover in "全部艺人" fail and show a fallback letter.
  let poster: string = subsonicCoverUrl(base, coverArt, authQuery, 500);
  if (poster.length === 0) {
    const ext: string = strOf(obj, 'artistImageUrl', '');
    if (ext.indexOf('http://') === 0 || ext.indexOf('https://') === 0) { poster = ext; }
  }
  const item: MediaItem = {
    id: id,
    sourceId: sourceId,
    kind: Kinds.ARTIST,
    title: strOf(obj, 'name', '未知艺人'),
    subtitle: albumCount > 0 ? albumCount + ' 张专辑' : '艺人',
    overview: '',
    poster: poster,
    backdrop: '',
    rating: 0,
    year: '',
    durationMs: 0,
    extra: '',
    parentId: '',
    index: 0,
    progress: 0,
    transcodable: false,
    tag: 'artist'
  };
  return item;
}

export function parseSubsonicArtists(indexes: Object[], sourceId: string, base: string,
  authQuery: string): MediaItem[] {
  const out: MediaItem[] = [];
  for (let i = 0; i < indexes.length; i++) {
    const idx: Record<string, Object> | null = asRecord(indexes[i]);
    const artists: Object[] = arrOf(idx, 'artist');
    for (let j = 0; j < artists.length; j++) {
      const rec: Record<string, Object> | null = asRecord(artists[j]);
      if (rec !== null) {
        out.push(parseSubsonicArtist(rec, sourceId, base, authQuery));
      }
    }
  }
  return out;
}

// Fallback artwork for an artist without an artist image: the cover of the first album in
// the getArtist response. Returns '' when the artist has no album with artwork.
export function parseSubsonicArtistCover(json: Object | null, sourceId: string, base: string,
  authQuery: string): string {
  const env: Record<string, Object> | null = subsonicEnvelope(json);
  const artistRec: Record<string, Object> | null = objOf(env, 'artist');
  if (artistRec === null) { return ''; }
  const albums: MediaItem[] = parseSubsonicAlbums(arrOf(artistRec, 'album'), sourceId, base, authQuery);
  for (let i = 0; i < albums.length; i++) {
    const album: MediaItem = albums[i];
    const poster: string = album.poster === undefined ? '' : album.poster;
    if (poster.length > 0) { return poster; }
  }
  return '';
}

export function parseSubsonicSong(obj: Record<string, Object>, sourceId: string, base: string, authQuery: string): MediaItem {
  const id: string = strOf(obj, 'id', '');
  const title: string = strOf(obj, 'title', '未命名曲目');
  const artist: string = strOf(obj, 'artist', '未知艺人');
  const album: string = strOf(obj, 'album', '');
  const albumId: string = strOf(obj, 'albumId', '');
  let coverArt: string = strOf(obj, 'coverArt', '');
  if (coverArt.length === 0 && albumId.length > 0) { coverArt = albumId; }
  const durationSec: number = numOf(obj, 'duration', 0);
  const track: number = numOf(obj, 'track', 0);
  const yearNum: number = numOf(obj, 'year', 0);
  const suffix: string = strOf(obj, 'suffix', strOf(obj, 'contentType', ''));
  const item: MediaItem = {
    id: id,
    sourceId: sourceId,
    kind: Kinds.SONG,
    title: title,
    subtitle: joinParts([artist, album], ' · '),
    overview: '',
    poster: subsonicCoverUrl(base, coverArt, authQuery, 500),
    backdrop: '',
    rating: numOf(obj, 'userRating', 0),
    year: yearNum > 0 ? `${yearNum}` : '',
    durationMs: Math.round(durationSec * 1000),
    extra: suffix,
    parentId: albumId,
    index: track,
    progress: 0,
    transcodable: false,
    fileName: strOf(obj, 'path', ''),
    tag: suffix
  };
  return item;
}

export function parseSubsonicSongs(songs: Object[], sourceId: string, base: string, authQuery: string): MediaItem[] {
  const out: MediaItem[] = [];
  for (let i = 0; i < songs.length; i++) {
    const rec: Record<string, Object> | null = asRecord(songs[i]);
    if (rec !== null && strOf(rec, 'id', '').length > 0) {
      out.push(parseSubsonicSong(rec, sourceId, base, authQuery));
    }
  }
  return out;
}

export function parseSubsonicSearch(json: Object | null, sourceId: string, base: string, authQuery: string): MediaItem[] {
  const env: Record<string, Object> | null = subsonicEnvelope(json);
  const result: Record<string, Object> | null = objOf(env, 'searchResult3');
  const out: MediaItem[] = [];
  const songs: MediaItem[] = parseSubsonicSongs(arrOf(result, 'song'), sourceId, base, authQuery);
  const albums: MediaItem[] = parseSubsonicAlbums(arrOf(result, 'album'), sourceId, base, authQuery);
  const artistObjs: Object[] = arrOf(result, 'artist');
  for (let i = 0; i < artistObjs.length; i++) {
    const rec: Record<string, Object> | null = asRecord(artistObjs[i]);
    if (rec !== null) { out.push(parseSubsonicArtist(rec, sourceId, base, authQuery)); }
  }
  for (let i = 0; i < albums.length; i++) { out.push(albums[i]); }
  for (let i = 0; i < songs.length; i++) { out.push(songs[i]); }
  return out;
}

// Structured OpenSubsonic lyrics: lyricsList.structuredLyrics[].line[] = {start, value}
export function parseSubsonicStructuredLyrics(json: Object | null): LyricLine[] {
  const env: Record<string, Object> | null = subsonicEnvelope(json);
  const list: Record<string, Object> | null = objOf(env, 'lyricsList');
  const structured: Object[] = arrOf(list, 'structuredLyrics');
  if (structured.length === 0) { return []; }
  // Prefer the first synced entry, otherwise the first entry.
  let chosen: Record<string, Object> | null = null;
  for (let i = 0; i < structured.length; i++) {
    const rec: Record<string, Object> | null = asRecord(structured[i]);
    if (rec !== null && boolOf(rec, 'synced', false)) {
      chosen = rec;
      break;
    }
  }
  if (chosen === null) { chosen = asRecord(structured[0]); }
  if (chosen === null) { return []; }
  const rawLines: Object[] = arrOf(chosen, 'line');
  const out: LyricLine[] = [];
  const synced: boolean = boolOf(chosen, 'synced', false);
  for (let i = 0; i < rawLines.length; i++) {
    const rec: Record<string, Object> | null = asRecord(rawLines[i]);
    if (rec === null) { continue; }
    const value: string = strOf(rec, 'value', '');
    if (value.trim().length === 0) { continue; }
    const start: number = numOf(rec, 'start', -1);
    out.push({ timeMs: synced && start >= 0 ? start : -1, text: value });
  }
  return out;
}

export function parseSubsonicPlainLyrics(json: Object | null): LyricLine[] {
  const env: Record<string, Object> | null = subsonicEnvelope(json);
  let raw: string = strOf(env, 'lyrics', '');
  if (raw.length === 0) {
    const list: Record<string, Object> | null = objOf(env, 'lyricsList');
    const simple: Object[] = arrOf(list, 'lyrics');
    if (simple.length > 0) {
      raw = strOf(asRecord(simple[0]), 'value', '');
    }
  }
  if (raw.length === 0) { return []; }
  const parsed: LyricLine[] = parseLrc(raw).lines;
  return parsed;
}

// ================================================================== Local files

export function localUriTail(uri: string): string {
  let p: string = uri;
  const hash: number = p.indexOf('#');
  if (hash >= 0) { p = p.substring(0, hash); }
  const q: number = p.indexOf('?');
  if (q >= 0) { p = p.substring(0, q); }
  const slash: number = p.lastIndexOf('/');
  if (slash >= 0) { p = p.substring(slash + 1); }
  try {
    return decodeURIComponent(p);
  } catch (e) {
    return p;
  }
}

export function titleFromFileName(fileName: string): string {
  let name: string = fileName.trim();
  const dot: number = name.lastIndexOf('.');
  if (dot > 0) { name = name.substring(0, dot); }
  name = name.split('_').join(' ').trim();
  if (name.length === 0) { return '未命名媒体'; }
  return name;
}

export function guessKindFromName(fileName: string): string {
  const lower: string = fileName.toLowerCase();
  const dot: number = lower.lastIndexOf('.');
  const ext: string = dot >= 0 ? lower.substring(dot + 1) : '';
  const audio: string[] = ['mp3', 'flac', 'wav', 'aac', 'm4a', 'ogg', 'oga', 'opus', 'ape', 'wv', 'dsf', 'dff', 'aiff', 'aif', 'alac', 'wma', 'amr', 'mka', 'mp4a'];
  for (let i = 0; i < audio.length; i++) {
    if (ext === audio[i]) { return Kinds.SONG; }
  }
  return Kinds.VIDEO;
}
