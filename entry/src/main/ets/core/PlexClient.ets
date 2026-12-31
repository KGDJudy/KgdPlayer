// Plex Media Server client (JSON API with X-Plex-Token).

import {
  MediaItem, HomeFeed, SourceConfig, PlaybackDescriptor, PlaybackReport, LibraryInfo,
  Kinds, Providers, withQuery, asRecord, strOf, numOf
} from '../model/Types';
import { LyricLine } from './Lrc';
import { MediaClient } from './Provider';
import { httpFetch, HttpResult, httpStatusMessage } from './Http';
import {
  parsePlexSections, parsePlexItems, parsePlexPlayTarget, PlexPlayTarget
} from './ApiParsing';
import { SourceRegistry } from './Registry';
import { AppLog } from './Log';
import { activeVideoQuality, plexQualityParams, videoQualityLabel, videoQualityDetail, videoQualityInfo } from './PlaybackQuality';

export class PlexClient implements MediaClient {
  source: SourceConfig;
  private base: string;
  private ready: boolean = false;

  constructor(source: SourceConfig) {
    this.source = source;
    this.base = source.url;
  }

  private headers(): Record<string, string> {
    const h: Record<string, string> = {
      'Accept': 'application/json',
      'X-Plex-Product': 'KgdPlayer',
      'X-Plex-Version': '1.1',
      'X-Plex-Client-Identifier': this.source.deviceId,
      'X-Plex-Device': 'KaihongOS Desktop',
      'X-Plex-Device-Name': 'KgdPlayer',
      'X-Plex-Platform': 'KaihongOS',
      'X-Plex-Language': 'zh-CN'
    };
    if (this.source.token.length > 0) {
      h['X-Plex-Token'] = this.source.token;
    }
    return h;
  }

  async login(force: boolean): Promise<void> {
    if (this.ready && !force) { return; }
    if (this.source.token.trim().length === 0) {
      throw new Error('Plex 需要填写 X-Plex-Token');
    }
    const res: HttpResult = await httpFetch(this.base + '/library/sections', { headers: this.headers() });
    if (res.status === 401 || res.status === 403) {
      throw new Error('Plex Token 无效或没有访问权限（HTTP ' + res.status + '）');
    }
    if (res.status < 200 || res.status >= 300) {
      throw new Error(httpStatusMessage(res.status, res.text));
    }
    try {
      JSON.parse(res.text);
    } catch (e) {
      throw new Error('Plex 返回了非 JSON 响应，请确认服务器地址与 Token');
    }
    SourceRegistry.set(this.source.id, { 'X-Plex-Token': this.source.token });
    this.ready = true;
  }

  private async getJson(pathWithQuery: string): Promise<Object | null> {
    const res: HttpResult = await httpFetch(this.base + pathWithQuery, { headers: this.headers() });
    if (res.status === 401 || res.status === 403) {
      this.ready = false;
      throw new Error('Plex 认证失败（HTTP ' + res.status + '），请检查 X-Plex-Token');
    }
    if (res.status < 200 || res.status >= 300) {
      throw new Error(httpStatusMessage(res.status, res.text));
    }
    if (res.text.length === 0) { return null; }
    try {
      return JSON.parse(res.text) as Object;
    } catch (e) {
      throw new Error('Plex 返回了无法解析的数据');
    }
  }

  private tagLibraries(libs: LibraryInfo[]): LibraryInfo[] {
    for (let i = 0; i < libs.length; i++) {
      libs[i].sourceId = this.source.id;
      libs[i].sourceName = this.source.name;
    }
    return libs;
  }

  async libraries(): Promise<LibraryInfo[]> {
    return this.tagLibraries(parsePlexSections(await this.getJson('/library/sections')));
  }

  async allSongs(): Promise<MediaItem[]> {
    const libs: LibraryInfo[] = await this.libraries();
    const out: MediaItem[] = [];
    for (let i = 0; i < libs.length && out.length < 500; i++) {
      if (libs[i].type !== 'music') { continue; }
      try {
        const items: MediaItem[] = parsePlexItems(
          await this.getJson('/library/sections/' + encodeURIComponent(libs[i].id) + '/all?type=9'),
          this.source.id, this.base, 'Metadata');
        for (let j = 0; j < items.length && out.length < 500; j++) {
          if (items[j].kind === Kinds.SONG) { out.push(items[j]); }
        }
      } catch (e) {
        // skip a music section that failed to enumerate
      }
    }
    return out;
  }

  async home(): Promise<HomeFeed> {
    const libs: LibraryInfo[] = await this.libraries();
    let resume: MediaItem[] = [];
    let latest: MediaItem[] = [];
    try {
      resume = parsePlexItems(await this.getJson('/library/onDeck'), this.source.id, this.base, 'Metadata');
    } catch (e) {
      resume = [];
    }
    try {
      const recent: Object | null = await this.getJson(
        '/library/recentlyAdded?X-Plex-Container-Start=0&X-Plex-Container-Size=20');
      latest = parsePlexItems(recent, this.source.id, this.base, 'Metadata');
    } catch (e) {
      latest = [];
    }
    const feed: HomeFeed = { resume: resume, latest: latest, libraries: libs };
    return feed;
  }

  // Newest-first preview for the home page category rows (container-limited page).
  async preview(lib: LibraryInfo, limit: number): Promise<MediaItem[]> {
    if (lib.type === 'music') { return []; }
    const cap: number = limit > 0 ? limit : 12;
    let path: string = '/library/sections/' + encodeURIComponent(lib.id) + '/all?X-Plex-Container-Start=0' +
      '&X-Plex-Container-Size=' + cap + '&sort=addedAt%3Adesc';
    if (lib.type === 'movies') { path += '&type=1'; }
    if (lib.type === 'tvshows') { path += '&type=2'; }
    return parsePlexItems(await this.getJson(path), this.source.id, this.base, 'Metadata');
  }

  // Plex artist artwork is already resolved from the thumb path; nothing to backfill.
  async fillArtistCovers(items: MediaItem[]): Promise<MediaItem[]> {
    return items;
  }

  async children(item: MediaItem): Promise<MediaItem[]> {
    const key: string = encodeURIComponent(item.id);
    if (item.kind === Kinds.LIBRARY) {
      let path: string = '/library/sections/' + key + '/all';
      if (item.extra === 'music') {
        path += '?type=9';
      }
      return parsePlexItems(await this.getJson(path), this.source.id, this.base, 'Metadata');
    }
    if (item.kind === Kinds.SERIES || item.kind === Kinds.SEASON || item.kind === Kinds.ALBUM ||
      item.kind === Kinds.ARTIST) {
      const items: MediaItem[] = parsePlexItems(
        await this.getJson('/library/metadata/' + key + '/children'), this.source.id, this.base, 'Metadata');
      return items;
    }
    return [];
  }

  async search(query: string): Promise<MediaItem[]> {
    if (query.trim().length === 0) { return []; }
    const url: string = withQuery('/search', { 'query': query.trim(), 'limit': '40' });
    const items: MediaItem[] = parsePlexItems(await this.getJson(url), this.source.id, this.base, 'Metadata');
    const out: MediaItem[] = [];
    for (let i = 0; i < items.length; i++) {
      const k: string = items[i].kind;
      if (k === Kinds.MOVIE || k === Kinds.SERIES || k === Kinds.ARTIST || k === Kinds.ALBUM || k === Kinds.EPISODE) {
        out.push(items[i]);
      }
    }
    return out;
  }

  private transcodeUrl(item: MediaItem): string {
    const path: string = item.extra !== undefined && item.extra.startsWith('/library/metadata') ?
      item.extra : '/library/metadata/' + item.id;
    const session: string = 'kgdplayer-' + this.source.deviceId + '-' + Date.now();
    const quality: string = activeVideoQuality();
    const params: Record<string, string> = {
      'path': path,
      'mediaIndex': '0',
      'partIndex': '0',
      'protocol': 'hls',
      'directPlay': '0',
      'directStream': '0',
      'fastSeek': '1',
      'copyts': '1',
      'offset': '0',
      'videoQuality': '100',
      'videoCodec': 'h264',
      'audioCodec': 'aac',
      'audioChannels': '2',
      'X-Plex-Token': this.source.token,
      'X-Plex-Client-Identifier': this.source.deviceId,
      'X-Plex-Product': 'KgdPlayer',
      'X-Plex-Version': '1.1',
      'X-Plex-Platform': 'KaihongOS',
      'X-Plex-Device': 'KaihongOS Desktop',
      'X-Plex-Device-Name': 'KgdPlayer',
      'X-Plex-Session-Identifier': session
    };
    const qp: Record<string, string> = plexQualityParams(quality);
    const qkeys: string[] = Object.keys(qp);
    for (let i = 0; i < qkeys.length; i++) {
      params[qkeys[i]] = qp[qkeys[i]];
    }
    AppLog.info('Plex', '服务端转码画质：' + videoQualityLabel(quality) + '（' + videoQualityDetail(quality) + '）');
    // Plex's universal transcoder lives under /video/:/transcode (not /library/transcode).
    return withQuery(this.base + '/video/:/transcode/universal/start.m3u8', params);
  }

  async playback(item: MediaItem, transcode: boolean): Promise<PlaybackDescriptor> {
    const isAudio: boolean = item.kind === Kinds.SONG;
    // Direct stream requests also carry the Plex client identity headers so servers with
    // client checks accept the AVPlayer HTTP request (it only receives these headers).
    const headers: Record<string, string> = {
      'Accept': '*/*',
      'X-Plex-Product': 'KgdPlayer',
      'X-Plex-Version': '1.1',
      'X-Plex-Client-Identifier': this.source.deviceId,
      'X-Plex-Device': 'KaihongOS Desktop',
      'X-Plex-Device-Name': 'KgdPlayer',
      'X-Plex-Platform': 'KaihongOS',
      'X-Plex-Language': 'zh-CN'
    };
    if (this.source.token.length > 0) {
      headers['X-Plex-Token'] = this.source.token;
    }
    const baseDesc: PlaybackDescriptor = {
      sourceId: this.source.id,
      itemId: item.id,
      provider: Providers.PLEX,
      title: item.title,
      subtitle: item.subtitle === undefined ? '' : item.subtitle,
      url: '',
      headers: headers,
      isAudio: isAudio,
      isHls: false,
      transcoded: false,
      canTranscode: !isAudio && item.transcodable === true,
      resumable: true,
      mediaId: item.id,
      extra: item.extra === undefined ? '' : item.extra,
      badge: '直连播放',
      durationMs: item.durationMs === undefined ? 0 : item.durationMs
    };
    if (transcode && !isAudio) {
      baseDesc.url = this.transcodeUrl(item);
      baseDesc.isHls = true;
      baseDesc.transcoded = true;
      baseDesc.badge = '服务端转码/硬解 · H.264 / AAC';
      const tq = videoQualityInfo(activeVideoQuality());
      baseDesc.bitrate = tq.videoBitrate > 0 ? tq.videoBitrate : 0;
      AppLog.info('Plex', '解析播放地址：item=' + item.id + ' transcode=true audio=false hls=true canTranscode=' +
        baseDesc.canTranscode + ' url=' + baseDesc.url);
      return baseDesc;
    }
    const detail: Object | null = await this.getJson('/library/metadata/' + encodeURIComponent(item.id));
    const target: PlexPlayTarget | null = parsePlexPlayTarget(detail);
    if (target === null) {
      throw new Error('未找到可播放的媒体文件（Plex 未返回 Part 信息）');
    }
    let partUrl: string = target.partKey;
    if (!partUrl.startsWith('http://') && !partUrl.startsWith('https://')) {
      partUrl = this.base + (partUrl.startsWith('/') ? partUrl : '/' + partUrl);
    }
    baseDesc.url = partUrl;
    baseDesc.badge = '直连播放' + (target.videoCodec.length > 0 ? ' · ' + target.videoCodec.toUpperCase() : '') +
      (target.audioCodec.length > 0 ? ' / ' + target.audioCodec.toUpperCase() : '');
    // Plex reports Media[].bitrate in Kbps; normalise to bit/s for the decode-info panel.
    baseDesc.bitrate = target.bitrate > 0 ? (target.bitrate < 100000 ? target.bitrate * 1000 : target.bitrate) : 0;
    if (baseDesc.durationMs <= 0 && target.durationMs > 0) {
      baseDesc.durationMs = target.durationMs;
    }
    AppLog.info('Plex', '解析播放地址：item=' + item.id + ' transcode=false audio=' + isAudio + ' hls=false canTranscode=' +
      baseDesc.canTranscode + ' url=' + baseDesc.url);
    return baseDesc;
  }

  async lyrics(item: MediaItem): Promise<LyricLine[]> {
    return [];
  }

  async report(r: PlaybackReport): Promise<void> {
    try {
      if (r.stopped) {
        if (r.completed) {
          await httpFetch(withQuery(this.base + '/:/scrobble', {
            'key': r.itemId,
            'identifier': 'com.kgd.kgdplayer'
          }), { headers: this.headers() });
        }
        await httpFetch(withQuery(this.base + '/:/progress', {
          'key': r.itemId,
          'identifier': 'com.kgd.kgdplayer',
          'time': `${Math.round(r.positionMs)}`,
          'state': 'stopped'
        }), { headers: this.headers() });
        return;
      }
      await httpFetch(withQuery(this.base + '/:/progress', {
        'key': r.itemId,
        'identifier': 'com.kgd.kgdplayer',
        'time': `${Math.round(r.positionMs)}`,
        'state': r.paused ? 'paused' : 'playing'
      }), { headers: this.headers() });
    } catch (e) {
      // best effort
    }
  }
}
