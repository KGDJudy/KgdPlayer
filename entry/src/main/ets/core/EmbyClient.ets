// Emby / Jellyfin family client. Also backs the KinoFlow, 极空间影视 and
// 绿联云影视（Emby 兼容地址）presets. 飞牛影视 reuses it through FnosClient (fnOS exposes a
// Jellyfin-compatible API on port 8005).

import {
  MediaItem, HomeFeed, SourceConfig, PlaybackDescriptor, PlaybackReport, LibraryInfo,
  Kinds, Providers, SourceKinds, withQuery, asRecord, strOf, numOf, arrOf, objOf
} from '../model/Types';
import { LyricLine } from './Lrc';
import { MediaClient } from './Provider';
import { httpFetch, HttpResult, httpStatusMessage } from './Http';
import {
  embyAuthHeader, embyItemsFromAny, embyTicks, parseEmbyViews, plexContainer
} from './ApiParsing';
import { SourceRegistry } from './Registry';
import { AppLog } from './Log';

const ITEM_FIELDS: string = 'Overview,ProductionYear,Genres,MediaSources,PrimaryImageAspectRatio,Path';

interface EmbyPlaybackBody {
  ItemId: string;
  MediaSourceId: string;
  PositionTicks: number;
  PlaySessionId: string;
  IsPaused?: boolean;
  CanSeek?: boolean;
  PlayMethod?: string;
  EventName?: string;
}

export class EmbyClient implements MediaClient {
  source: SourceConfig;
  private base: string;
  private token: string = '';
  private userId: string = '';
  private ready: boolean = false;
  private connectTimeoutMs: number;
  private readTimeoutMs: number;

  constructor(source: SourceConfig, connectTimeoutMs: number = 8000, readTimeoutMs: number = 20000) {
    this.source = source;
    this.base = source.url;
    this.connectTimeoutMs = connectTimeoutMs;
    this.readTimeoutMs = readTimeoutMs;
  }

  private isJellyfin(): boolean {
    return this.source.kind === SourceKinds.JELLYFIN;
  }

  private headers(includeToken: boolean): Record<string, string> {
    const h: Record<string, string> = { 'Accept': 'application/json' };
    const auth: string = embyAuthHeader(this.source.deviceId, includeToken ? this.token : '');
    if (this.isJellyfin()) {
      h['Authorization'] = auth;
    } else {
      h['X-Emby-Authorization'] = auth;
    }
    if (includeToken && this.token.length > 0) {
      h['X-Emby-Token'] = this.token;
    }
    return h;
  }

  private applySession(token: string, userId: string): void {
    this.token = token;
    this.userId = userId;
    this.source.token = token;
    this.source.userId = userId;
    SourceRegistry.set(this.source.id, { 'X-Emby-Token': token });
    this.ready = true;
  }

  async login(force: boolean): Promise<void> {
    if (this.ready && !force) { return; }
    if (force) {
      this.ready = false;
    }
    let token: string = force ? '' : this.source.token;
    let userId: string = force ? '' : this.source.userId;
    const hasCredentials: boolean = this.source.username.length > 0 && this.source.password.length > 0;
    if (token.length > 0 && userId.length > 0) {
      this.applySession(token, userId);
      return;
    }
    if ((token.length > 0 || hasCredentials) && this.source.username.length > 0) {
      // A token without a cached user id: ask the server who we are, otherwise log in again.
      if (token.length > 0) {
        this.token = token;
        try {
          const me: Record<string, Object> | null = asRecord(await this.requestJson('GET', '/Users/Me', {}, '', false));
          const id: string = strOf(me, 'Id', '');
          if (id.length > 0) {
            this.applySession(token, id);
            return;
          }
        } catch (e) {
          // fall through to password login
        }
        this.token = '';
      }
      await this.authenticate();
      return;
    }
    if (token.length > 0) {
      // API key mode without a user id: still try /Users/Me.
      this.token = token;
      try {
        const me: Record<string, Object> | null = asRecord(await this.requestJson('GET', '/Users/Me', {}, '', false));
        const id: string = strOf(me, 'Id', '');
        if (id.length > 0) {
          this.applySession(token, id);
          return;
        }
      } catch (e) {
        // handled below
      }
      this.token = '';
      throw new Error('API Key 无法获取用户信息，请同时填写用户名和密码');
    }
    throw new Error('请填写用户名和密码，或填写 API Key / Token');
  }

  private async authenticate(): Promise<void> {
    if (this.source.username.length === 0 || this.source.password.length === 0) {
      throw new Error('请填写用户名和密码，或填写 API Key / Token');
    }
    const body: string = JSON.stringify({ Username: this.source.username, Pw: this.source.password });
    const res: HttpResult = await httpFetch(this.base + '/Users/AuthenticateByName', {
      method: 'POST',
      headers: this.headers(false),
      body: body,
      connectTimeoutMs: this.connectTimeoutMs,
      timeoutMs: this.readTimeoutMs
    });
    if (res.status === 401 || res.status === 400 || res.status === 403) {
      throw new Error('登录失败：用户名或密码错误');
    }
    if (res.status < 200 || res.status >= 300) {
      throw new Error(httpStatusMessage(res.status, res.text));
    }
    let root: Record<string, Object> | null = null;
    try {
      root = asRecord(JSON.parse(res.text) as Object);
    } catch (e) {
      throw new Error('服务器返回了无法解析的登录响应');
    }
    const token: string = strOf(root, 'AccessToken', '');
    const user: Record<string, Object> | null = objOf(root, 'User');
    const userId: string = strOf(user, 'Id', '');
    if (token.length === 0) {
      throw new Error('登录失败：服务器未返回访问令牌');
    }
    this.applySession(token, userId);
  }

  private async requestJson(method: string, path: string, query: Record<string, string>, body: string,
    withRetry: boolean = true): Promise<Object | null> {
    const url: string = withQuery(this.base + path, query);
    const res: HttpResult = await httpFetch(url, {
      method: method,
      headers: this.headers(true),
      body: body.length > 0 ? body : undefined,
      connectTimeoutMs: this.connectTimeoutMs,
      timeoutMs: this.readTimeoutMs
    });
    if (res.status === 401 && withRetry && this.source.username.length > 0 && this.source.password.length > 0) {
      await this.authenticate();
      return this.requestJson(method, path, query, body, false);
    }
    if (res.status < 200 || res.status >= 300) {
      throw new Error(httpStatusMessage(res.status, res.text));
    }
    if (res.text.length === 0) { return null; }
    try {
      return JSON.parse(res.text) as Object;
    } catch (e) {
      throw new Error('服务器返回了无法解析的数据，请确认这是 Emby / Jellyfin 服务');
    }
  }

  private async get(path: string, query: Record<string, string>): Promise<Object | null> {
    return this.requestJson('GET', path, query, '');
  }

  private async post(path: string, body: Object, query: Record<string, string>): Promise<Object | null> {
    return this.requestJson('POST', path, query, JSON.stringify(body));
  }

  private tagLibraries(libs: LibraryInfo[]): LibraryInfo[] {
    for (let i = 0; i < libs.length; i++) {
      libs[i].sourceId = this.source.id;
      libs[i].sourceName = this.source.name;
    }
    return libs;
  }

  async libraries(): Promise<LibraryInfo[]> {
    const json: Object | null = await this.get('/Users/' + encodeURIComponent(this.userId) + '/Views', {});
    return this.tagLibraries(parseEmbyViews(json));
  }

  async allSongs(): Promise<MediaItem[]> {
    const uid: string = encodeURIComponent(this.userId);
    const out: MediaItem[] = [];
    const pageSize: number = 500;
    // Single-source cap: 5000 songs (10 pages of 500); the music list pages 20 rows at a time.
    for (let page = 0; page < 10; page++) {
      const json: Object | null = await this.get('/Users/' + uid + '/Items', {
        'IncludeItemTypes': 'Audio',
        'Recursive': 'true',
        'SortBy': 'SortName',
        'SortOrder': 'Ascending',
        'StartIndex': `${page * pageSize}`,
        'Limit': `${pageSize}`,
        'Fields': ITEM_FIELDS,
        'ImageTypeLimit': '1',
        'EnableImageTypes': 'Primary'
      });
      const items: MediaItem[] = this.directItems(json);
      for (let i = 0; i < items.length; i++) { out.push(items[i]); }
      if (items.length < pageSize || out.length >= 5000) { break; }
    }
    return out;
  }

  // v2.8: Emby / Jellyfin video playback is direct play only (same transport as fnOS: the
  // original file over HTTP with the local disk stream cache; the app decodes it with the
  // system decoder / FFmpeg). Server-side transcoding was removed for the Emby family: its
  // HLS transcode on the server took 5-8 s to produce the first segment and could not keep
  // up on the NAS CPU, making playback far less smooth than fnOS direct play.
  private directItems(json: Object | null): MediaItem[] {
    const items: MediaItem[] = embyItemsFromAny(json, this.source.id, this.base, this.token);
    for (let i = 0; i < items.length; i++) {
      if (items[i].transcodable === true) {
        items[i].transcodable = false;
      }
    }
    return items;
  }

  async home(): Promise<HomeFeed> {
    const uid: string = encodeURIComponent(this.userId);
    const libs: LibraryInfo[] = await this.libraries();
    let resume: MediaItem[] = [];
    let latest: MediaItem[] = [];
    try {
      const resumeJson: Object | null = await this.get('/Users/' + uid + '/Items/Resume', {
        'IncludeItemTypes': 'Movie,Episode,Audio',
        'Recursive': 'true',
        'Limit': '14',
        'Fields': ITEM_FIELDS,
        'ImageTypeLimit': '1',
        'EnableImageTypes': 'Primary,Backdrop',
        'MediaTypes': 'Video,Audio'
      });
      resume = this.directItems(resumeJson);
    } catch (e) {
      resume = [];
    }
    try {
      const latestJson: Object | null = await this.get('/Users/' + uid + '/Items/Latest', {
        'IncludeItemTypes': 'Movie,Series,Episode,MusicAlbum',
        'Limit': '20',
        'Fields': ITEM_FIELDS,
        'ImageTypeLimit': '1',
        'EnableImageTypes': 'Primary,Backdrop'
      });
      latest = this.directItems(latestJson);
    } catch (e) {
      latest = [];
    }
    const feed: HomeFeed = { resume: resume, latest: latest, libraries: libs };
    return feed;
  }

  private itemTypesForLibrary(item: MediaItem): string {
    const type: string = item.extra === undefined ? 'mixed' : item.extra;
    return this.itemTypesForLibraryType(type);
  }

  private itemTypesForLibraryType(type: string): string {
    if (type === 'music') { return 'MusicAlbum'; }
    if (type === 'tvshows') { return 'Series'; }
    if (type === 'movies') { return 'Movie,Video'; }
    return 'Movie,Series,Video';
  }

  // Newest-first preview for the home page category rows (never fetches a whole library).
  async preview(lib: LibraryInfo, limit: number): Promise<MediaItem[]> {
    if (lib.type === 'music') { return []; }
    const uid: string = encodeURIComponent(this.userId);
    const cap: number = limit > 0 ? limit : 12;
    const json: Object | null = await this.get('/Users/' + uid + '/Items', {
      'ParentId': lib.id,
      'IncludeItemTypes': this.itemTypesForLibraryType(lib.type),
      'Recursive': 'true',
      'SortBy': 'DateCreated,SortName',
      'SortOrder': 'Descending',
      'Limit': `${cap}`,
      'Fields': ITEM_FIELDS,
      'ImageTypeLimit': '1',
      'EnableImageTypes': 'Primary,Backdrop'
    });
    return this.directItems(json);
  }

  // Emby already returns artist images through parseEmbyItem; nothing to backfill.
  async fillArtistCovers(items: MediaItem[]): Promise<MediaItem[]> {
    return items;
  }

  async children(item: MediaItem): Promise<MediaItem[]> {
    const uid: string = encodeURIComponent(this.userId);
    const common: Record<string, string> = {
      'Fields': ITEM_FIELDS,
      'ImageTypeLimit': '1',
      'EnableImageTypes': 'Primary,Backdrop',
      'Limit': '200'
    };
    if (item.kind === Kinds.LIBRARY) {
      common['ParentId'] = item.id;
      common['IncludeItemTypes'] = this.itemTypesForLibrary(item);
      common['Recursive'] = 'true';
      common['SortBy'] = item.extra === 'music' ? 'SortName' : 'SortName,ProductionYear';
      common['SortOrder'] = 'Ascending';
    } else if (item.kind === Kinds.SERIES) {
      common['ParentId'] = item.id;
      common['IncludeItemTypes'] = 'Season';
      common['Recursive'] = 'false';
      common['SortBy'] = 'IndexNumber';
      common['SortOrder'] = 'Ascending';
    } else if (item.kind === Kinds.SEASON) {
      common['ParentId'] = item.id;
      common['IncludeItemTypes'] = 'Episode';
      common['Recursive'] = 'false';
      common['SortBy'] = 'IndexNumber';
      common['SortOrder'] = 'Ascending';
    } else if (item.kind === Kinds.ARTIST) {
      common['ParentId'] = item.id;
      common['IncludeItemTypes'] = 'MusicAlbum';
      common['Recursive'] = 'false';
      common['SortBy'] = 'ProductionYear,SortName';
      common['SortOrder'] = 'Ascending';
    } else if (item.kind === Kinds.ALBUM) {
      common['ParentId'] = item.id;
      common['IncludeItemTypes'] = 'Audio';
      common['Recursive'] = 'false';
      common['SortBy'] = 'IndexNumber,SortName';
      common['SortOrder'] = 'Ascending';
    } else {
      return [];
    }
    const json: Object | null = await this.get('/Users/' + uid + '/Items', common);
    let items: MediaItem[] = this.directItems(json);
    if (item.kind === Kinds.SERIES && items.length === 0) {
      // A series without season metadata: list the episodes directly.
      const fallback: Record<string, string> = {
        'ParentId': item.id,
        'IncludeItemTypes': 'Episode',
        'Recursive': 'true',
        'Fields': ITEM_FIELDS,
        'SortBy': 'IndexNumber',
        'SortOrder': 'Ascending',
        'Limit': '500'
      };
      items = this.directItems(await this.get('/Users/' + uid + '/Items', fallback));
    }
    return items;
  }

  async search(query: string): Promise<MediaItem[]> {
    if (query.trim().length === 0) { return []; }
    const uid: string = encodeURIComponent(this.userId);
    const json: Object | null = await this.get('/Users/' + uid + '/Items', {
      'searchTerm': query.trim(),
      'Recursive': 'true',
      'IncludeItemTypes': 'Movie,Series,Episode,MusicAlbum,Audio',
      'Limit': '40',
      'Fields': ITEM_FIELDS,
      'ImageTypeLimit': '1',
      'EnableImageTypes': 'Primary,Backdrop'
    });
    return this.directItems(json);
  }

  // v2.8: video is always direct-played from the original file. The transcode argument is
  // kept for interface compatibility but ignored (Emby server-side transcode was removed).
  async playback(item: MediaItem, transcode: boolean, startMs?: number): Promise<PlaybackDescriptor> {
    const isAudio: boolean = item.kind === Kinds.SONG;
    const itemId: string = encodeURIComponent(item.id);
    const token: string = this.token;
    const mediaSourceId: string = item.extra !== undefined && item.extra.length > 0 ? item.extra : item.id;
    const headers: Record<string, string> = { 'Accept': '*/*' };
    if (token.length > 0) {
      headers['X-Emby-Token'] = token;
    }
    let url: string = '';
    let badge: string = '直连播放';
    if (isAudio) {
      url = withQuery(this.base + '/Audio/' + itemId + '/stream', {
        'static': 'true',
        'DeviceId': this.source.deviceId,
        'api_key': token
      });
      badge = '音频直连' + (item.extra !== undefined && item.extra.length > 0 ? ' · ' + item.extra.toUpperCase() : '');
    } else {
      url = withQuery(this.base + '/Videos/' + itemId + '/stream', {
        'static': 'true',
        'MediaSourceId': mediaSourceId,
        'DeviceId': this.source.deviceId,
        'PlaySessionId': 'kgdplayer-' + this.source.deviceId,
        'api_key': token
      });
    }
    AppLog.info('Emby', '解析播放地址：item=' + item.id + ' kind=' + item.kind + ' transcode=false' +
      ' audio=' + isAudio + ' hls=false canTranscode=false url=' + url);
    const desc: PlaybackDescriptor = {
      sourceId: this.source.id,
      itemId: item.id,
      provider: Providers.EMBY,
      title: item.title,
      subtitle: item.subtitle === undefined ? '' : item.subtitle,
      url: url,
      headers: headers,
      isAudio: isAudio,
      isHls: false,
      transcoded: false,
      canTranscode: false,
      resumable: true,
      mediaId: item.id,
      extra: mediaSourceId,
      badge: badge,
      durationMs: item.durationMs === undefined ? 0 : item.durationMs,
      bitrate: item.bitrate === undefined ? 0 : item.bitrate,
      startOffsetMs: 0
    };
    return desc;
  }

  async lyrics(item: MediaItem): Promise<LyricLine[]> {
    return [];
  }

  async report(r: PlaybackReport): Promise<void> {
    try {
      const ticks: number = embyTicks(r.positionMs);
      const mediaSourceId: string = r.extra.length > 0 ? r.extra : r.itemId;
      const sessionId: string = 'kgdplayer-' + this.source.deviceId;
      const noQuery: Record<string, string> = {};
      if (r.stopped) {
        const stoppedBody: EmbyPlaybackBody = {
          ItemId: r.itemId,
          MediaSourceId: mediaSourceId,
          PositionTicks: ticks,
          PlaySessionId: sessionId
        };
        await this.post('/Sessions/Playing/Stopped', stoppedBody, noQuery);
        return;
      }
      const body: EmbyPlaybackBody = {
        ItemId: r.itemId,
        MediaSourceId: mediaSourceId,
        PositionTicks: ticks,
        IsPaused: r.paused,
        CanSeek: true,
        PlayMethod: r.transcoded ? 'Transcode' : 'DirectPlay',
        PlaySessionId: sessionId
      };
      if (r.start === true) {
        await this.post('/Sessions/Playing', body, noQuery);
      } else {
        body.EventName = r.paused ? 'Pause' : 'TimeUpdate';
        await this.post('/Sessions/Playing/Progress', body, noQuery);
      }
    } catch (e) {
      // Progress reporting must never interrupt playback.
    }
  }
}
