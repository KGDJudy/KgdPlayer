// Navidrome / Subsonic API 1.16.1 client (token auth: t = md5(password + salt)).

import {
  MediaItem, HomeFeed, SourceConfig, PlaybackDescriptor, PlaybackReport, LibraryInfo,
  Kinds, Providers, withQuery, asRecord, strOf, objOf, arrOf, field
} from '../model/Types';
import { LyricLine } from './Lrc';
import { MediaClient } from './Provider';
import { httpFetch, HttpResult, httpStatusMessage } from './Http';
import {
  subsonicQuery, subsonicError, subsonicEnvelope, subsonicStreamUrl, parseSubsonicAlbums, parseSubsonicArtists,
  parseSubsonicSongs, parseSubsonicSearch, parseSubsonicStructuredLyrics, parseSubsonicPlainLyrics,
  parseSubsonicArtistCover
} from './ApiParsing';
import { randomSalt } from './TextCodec';

// Shallow copy with a filled poster, so a new array/object drives the UI refresh.
function withPoster(item: MediaItem, poster: string): MediaItem {
  const copy: MediaItem = {
    id: item.id,
    sourceId: item.sourceId,
    kind: item.kind,
    title: item.title,
    subtitle: item.subtitle,
    overview: item.overview,
    poster: poster,
    backdrop: item.backdrop,
    rating: item.rating,
    year: item.year,
    durationMs: item.durationMs,
    extra: item.extra,
    parentId: item.parentId,
    index: item.index,
    progress: item.progress,
    transcodable: item.transcodable,
    localUri: item.localUri,
    fileName: item.fileName,
    tag: item.tag
  };
  return copy;
}

export class NavidromeClient implements MediaClient {
  source: SourceConfig;
  private base: string;
  private authQuery: string = '';
  private ready: boolean = false;

  constructor(source: SourceConfig) {
    this.source = source;
    this.base = source.url;
  }

  async login(force: boolean): Promise<void> {
    if (this.ready && !force) { return; }
    if (this.source.username.length === 0 || this.source.password.length === 0) {
      throw new Error('请填写 Navidrome 用户名与密码');
    }
    this.authQuery = subsonicQuery(this.source.username, this.source.password, randomSalt(8));
    const json: Object | null = await this.call('ping', {});
    if (this.authQuery.length === 0) {
      throw new Error('无法建立 Subsonic 会话');
    }
    this.ready = true;
  }

  private buildUrl(endpoint: string, params: Record<string, string>): string {
    return withQuery(this.base + '/rest/' + endpoint + '.view?' + this.authQuery, params);
  }

  private async call(endpoint: string, params: Record<string, string>): Promise<Object | null> {
    const url: string = this.buildUrl(endpoint, params);
    const res: HttpResult = await httpFetch(url, { headers: { 'Accept': 'application/json' } });
    if (res.status < 200 || res.status >= 300) {
      throw new Error(httpStatusMessage(res.status, res.text));
    }
    let json: Object | null = null;
    try {
      json = JSON.parse(res.text) as Object;
    } catch (e) {
      throw new Error('服务器返回了无法解析的数据，请确认这是 Navidrome / Subsonic 服务');
    }
    const err: string = subsonicError(json);
    if (err.length > 0) {
      throw new Error(err);
    }
    return json;
  }

  private env(json: Object | null): Record<string, Object> | null {
    return subsonicEnvelope(json);
  }

  async libraries(): Promise<LibraryInfo[]> {
    const libs: LibraryInfo[] = [
      { id: 'albums', title: '最近添加', type: 'music', sourceId: this.source.id, sourceName: this.source.name },
      { id: 'artists', title: '全部艺人', type: 'music', sourceId: this.source.id, sourceName: this.source.name }
    ];
    return libs;
  }

  async allSongs(): Promise<MediaItem[]> {
    const out: MediaItem[] = [];
    try {
      const pageSize: number = 500;
      // Single-source cap: 5000 songs (10 pages of 500); the music list pages 20 rows at a time.
      for (let page = 0; page < 10; page++) {
        const json: Object | null = await this.call('search3', {
          'query': '',
          'songCount': `${pageSize}`,
          'songOffset': `${page * pageSize}`,
          'albumCount': '0',
          'artistCount': '0'
        });
        const result: Record<string, Object> | null = objOf(this.env(json), 'searchResult3');
        const songs: MediaItem[] = parseSubsonicSongs(arrOf(result, 'song'), this.source.id, this.base, this.authQuery);
        for (let i = 0; i < songs.length; i++) { out.push(songs[i]); }
        // A short page means the server has no more matching songs; single-source cap is 5000.
        if (songs.length < pageSize || out.length >= 5000) { break; }
      }
      if (out.length > 0) { return out; }
    } catch (e) {
      // Empty-query search3 may be unsupported by some servers; fall through to getRandomSongs.
    }
    const json: Object | null = await this.call('getRandomSongs', { 'size': '500' });
    const rec: Record<string, Object> | null = objOf(this.env(json), 'randomSongs');
    return parseSubsonicSongs(arrOf(rec, 'song'), this.source.id, this.base, this.authQuery);
  }

  async home(): Promise<HomeFeed> {
    const json: Object | null = await this.call('getAlbumList2', { 'type': 'recent', 'size': '24' });
    const listRec: Record<string, Object> | null = objOf(this.env(json), 'albumList2');
    const albums: MediaItem[] = parseSubsonicAlbums(arrOf(listRec, 'album'), this.source.id, this.base, this.authQuery);
    const libs: LibraryInfo[] = await this.libraries();
    const feed: HomeFeed = { resume: [], latest: albums, libraries: libs };
    return feed;
  }

  // Music-only source: the home page video shelves stay empty; music has its own tab.
  async preview(lib: LibraryInfo, limit: number): Promise<MediaItem[]> {
    return [];
  }

  // Artists without their own image (no coverArt / artistImageUrl in getArtists) fall back to
  // the cover of their first album via getArtist. Only the visible page slice is passed in
  // (<= 20 items), so this stays cheap; lookups run in small batches.
  async fillArtistCovers(items: MediaItem[]): Promise<MediaItem[]> {
    const out: MediaItem[] = [];
    const pending: number[] = [];
    for (let i = 0; i < items.length; i++) {
      out.push(items[i]);
      const it: MediaItem = items[i];
      if (it.kind === Kinds.ARTIST && (it.poster === undefined || it.poster.length === 0)) {
        pending.push(i);
      }
    }
    for (let start = 0; start < pending.length; start += 4) {
      const batch: number[] = pending.slice(start, start + 4);
      const jobs: Promise<MediaItem>[] = [];
      for (let k = 0; k < batch.length; k++) {
        jobs.push(this.resolveArtistCover(out[batch[k]]));
      }
      const resolved: MediaItem[] = await Promise.all(jobs);
      for (let k = 0; k < resolved.length && k < batch.length; k++) {
        out[batch[k]] = resolved[k];
      }
    }
    return out;
  }

  private async resolveArtistCover(item: MediaItem): Promise<MediaItem> {
    try {
      const json: Object | null = await this.call('getArtist', { 'id': item.id });
      const poster: string = parseSubsonicArtistCover(json, this.source.id, this.base, this.authQuery);
      if (poster.length > 0) { return withPoster(item, poster); }
    } catch (e) {
      // Keep the placeholder when the fallback lookup fails.
    }
    return item;
  }

  async children(item: MediaItem): Promise<MediaItem[]> {
    const libs: LibraryInfo[] = await this.libraries();
    if (item.kind === Kinds.LIBRARY) {
      if (item.id === 'artists') {
        const json: Object | null = await this.call('getArtists', {});
        const artistsRec: Record<string, Object> | null = objOf(this.env(json), 'artists');
        return parseSubsonicArtists(arrOf(artistsRec, 'index'), this.source.id, this.base, this.authQuery);
      }
      const json: Object | null = await this.call('getAlbumList2', { 'type': 'recent', 'size': '60' });
      const listRec: Record<string, Object> | null = objOf(this.env(json), 'albumList2');
      return parseSubsonicAlbums(arrOf(listRec, 'album'), this.source.id, this.base, this.authQuery);
    }
    if (item.kind === Kinds.ARTIST) {
      const json: Object | null = await this.call('getArtist', { 'id': item.id });
      const artistRec: Record<string, Object> | null = objOf(this.env(json), 'artist');
      return parseSubsonicAlbums(arrOf(artistRec, 'album'), this.source.id, this.base, this.authQuery);
    }
    if (item.kind === Kinds.ALBUM) {
      const json: Object | null = await this.call('getAlbum', { 'id': item.id });
      const albumRec: Record<string, Object> | null = objOf(this.env(json), 'album');
      return parseSubsonicSongs(arrOf(albumRec, 'song'), this.source.id, this.base, this.authQuery);
    }
    return [];
  }

  async search(query: string): Promise<MediaItem[]> {
    const q: string = query.trim();
    if (q.length === 0) { return []; }
    const json: Object | null = await this.call('search3', {
      'query': q,
      'artistCount': '10',
      'albumCount': '15',
      'songCount': '20'
    });
    return parseSubsonicSearch(json, this.source.id, this.base, this.authQuery);
  }

  async playback(item: MediaItem, transcode: boolean): Promise<PlaybackDescriptor> {
    if (item.kind !== Kinds.SONG) {
      throw new Error('该条目不是可播放的歌曲');
    }
    const url: string = subsonicStreamUrl(this.base, item.id, this.authQuery);
    const suffix: string = item.extra === undefined ? '' : item.extra.toUpperCase();
    const desc: PlaybackDescriptor = {
      sourceId: this.source.id,
      itemId: item.id,
      provider: Providers.SUBONIC,
      title: item.title,
      subtitle: item.subtitle === undefined ? '' : item.subtitle,
      url: url,
      headers: {},
      isAudio: true,
      isHls: false,
      transcoded: false,
      canTranscode: false,
      resumable: false,
      mediaId: item.id,
      extra: item.extra === undefined ? '' : item.extra,
      badge: suffix.length > 0 ? '音频直连 · ' + suffix : '音频直连',
      durationMs: item.durationMs === undefined ? 0 : item.durationMs
    };
    return desc;
  }

  async lyrics(item: MediaItem): Promise<LyricLine[]> {
    if (item.kind !== Kinds.SONG) { return []; }
    // OpenSubsonic structured lyrics first (synced where available).
    try {
      const json: Object | null = await this.call('getLyricsBySongId', { 'id': item.id });
      const lines: LyricLine[] = parseSubsonicStructuredLyrics(json);
      if (lines.length > 0) { return lines; }
    } catch (e) {
      // fall through to classic getLyrics
    }
    try {
      const artistName: string = item.subtitle === undefined ? '' : item.subtitle.split(' · ')[0];
      const json: Object | null = await this.call('getLyrics', { 'artist': artistName, 'title': item.title });
      return parseSubsonicPlainLyrics(json);
    } catch (e) {
      return [];
    }
  }

  async report(r: PlaybackReport): Promise<void> {
    try {
      if (r.stopped && r.completed) {
        await this.call('scrobble', { 'id': r.itemId, 'submission': 'true' });
      }
    } catch (e) {
      // best effort
    }
  }
}
