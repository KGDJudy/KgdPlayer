// 飞牛影视（fnOS）客户端 —— 使用飞牛影视自有的 /v/api 接口（与飞牛 Web 端、飞牛播放器一致）。
//
// 官方说明：飞牛应用开放平台目前只开放文件授权 / 页面路由等系统能力，飞牛影视没有公开的
// 第三方 REST 文档；8005 端口的 Jellyfin 兼容层仅对 Infuse 等做了有限的兼容处理（官方
// 帮助中心），登录后读不到飞牛影视自己的媒体库条目。因此这里按飞牛影视自身的协议实现：
//
//   Base        http://<NAS>:5666（Web）或 http://<NAS>:8005（影视服务），优先使用用户填写地址
//   统一响应    { code, msg, data }，code == 0 成功
//   鉴权        Authorization: <token>  +  Cookie: Trim-MC-token=<token>
//   客户端标识  x-trim-client: web / x-trim-client-version: 616
//   请求签名    Authx: nonce=<6位>&timestamp=<ms>&sign=<md5>
//               sign = md5(apiKey + "_" + path + "_" + nonce + "_" + timestamp + "_" +
//                          payloadMd5 + "_" + apiSecret)
//               payloadMd5：有 JSON body 用 md5(body 原始串)；GET 带 query 用 md5(参数按 key
//               升序拼接的 "k=v&k=v")；都没有用 md5("")。
//   登录        POST /v/api/v1/login { username, password, app_name: "trimemedia-web" }
//               （部分版本使用 POST /v/api/v2/user/loginByPassword，password 为 sha256）
//   媒体库      GET  /v/api/v1/mediadb/list
//   条目列表    POST /v/api/v1/item/list { ancestor_guid, page, page_size, sort_column,
//               sort_type, exclude_grouped_video, tags: { type: [...] } }
//   继续观看    GET  /v/api/v1/play/list
//   搜索        GET  /v/api/v1/search/list?q=
//   详情/季/集  GET  /v/api/v1/item/{guid} · season/list/{guid} · episode/list/{guid}
//   播放        POST /v/api/v1/play/info { item_guid }  -> media/video/audio/subtitle guid
//               POST /v/api/v1/stream  { media_guid, level: 1 } -> 轨道 + qualities 转码档位
//               本地媒体：GET /v/api/v1/media/range/{media_guid}（原画直连，需 Authorization /
//               Cookie，不需要 Authx）
//               服务端转码：POST /v/api/v1/play/play { media_guid, video_guid, video_encoder: "h264",
//               audio_encoder, resolution, bitrate（取自 stream.qualities）, ... } -> play_link
//               （/v/media/<session>/preset.m3u8），退出时 POST /v/api/v1/media/p { req: "media.quit" }
//               网盘媒体：POST /v/api/v1/play/play -> CDN play_link（不启用服务端转码）
//   进度        POST /v/api/v1/play/record
//   图片        GET  /v/api/v1/sys/img{path}（Authorization / Cookie 由 SourceRegistry 提供）

import {
  MediaItem, HomeFeed, SourceConfig, PlaybackDescriptor, PlaybackReport, LibraryInfo,
  Kinds, Providers, normalizeFnosBaseUrl, fnosCandidateBaseUrls,
  asRecord, strOf, numOf, objOf, arrOf
} from '../model/Types';
import { LyricLine } from './Lrc';
import { MediaClient } from './Provider';
import { httpFetch, HttpResult, httpStatusMessage } from './Http';
import {
  FnosConst, FnosEnvelope, FnosPlayInfo, FnosStreamDetail, FnosQuality,
  buildFnosAuthx, fnosQuerySignData, parseFnosEnvelope, parseFnosLibraries,
  parseFnosItems, parseFnosPlayInfo, parseFnosStreamDetail, selectFnosQuality
} from './ApiParsing';
import { activeVideoQuality, videoQualityLabel } from './PlaybackQuality';
import { sha256Hex } from './TextCodec';
import { SourceRegistry } from './Registry';
import { AppLog } from './Log';

function candidateScheme(cand: string): string {
  return cand.startsWith('https://') ? 'https' : 'http';
}

// Extracts the explicit port (or '' when the URL uses the scheme default) for diagnostics:
// logs show the port number only, never the host name / IP.
function candidatePort(cand: string, scheme: string): string {
  const after: string = cand.substring(cand.indexOf('://') + 3);
  const slash: number = after.indexOf('/');
  const hostPort: string = slash >= 0 ? after.substring(0, slash) : after;
  if (hostPort.startsWith('[')) {
    const close: number = hostPort.indexOf(']');
    return close >= 0 && hostPort.length > close + 2 ? hostPort.substring(close + 2) : (scheme === 'https' ? '443' : '80');
  }
  const colon: number = hostPort.lastIndexOf(':');
  if (colon >= 0 && hostPort.indexOf(':') === colon) {
    return hostPort.substring(colon + 1);
  }
  return scheme === 'https' ? '443' : '80';
}

// 登录失败是否属于账号密码问题（此时不应继续换端口重试）。
function looksLikeCredentialError(msg: string): boolean {
  const m: string = msg.toLowerCase();
  return m.indexOf('密码') >= 0 || m.indexOf('账号') >= 0 || m.indexOf('用户名') >= 0 ||
    m.indexOf('password') >= 0 || m.indexOf('credential') >= 0 || m.indexOf('unauthorized') >= 0;
}

interface FnosPlayRecord {
  itemGuid: string;
  mediaGuid: string;
  videoGuid: string;
  audioGuid: string;
  subtitleGuid: string;
  resolution: string;
  bitrate: number;
  durationMs: number;
  // Server-transcode play link returned by play/play (empty for direct play); used to end
  // the transcode session via /v/api/v1/media/p when playback stops.
  playLink: string;
}

export class FnosClient implements MediaClient {
  source: SourceConfig;
  private base: string;
  private token: string = '';
  private userId: string = '';
  private ready: boolean = false;
  private deviceName: string = 'KgdPlayer';
  private plays: Map<string, FnosPlayRecord> = new Map<string, FnosPlayRecord>();

  constructor(source: SourceConfig) {
    this.source = source;
    this.base = normalizeFnosBaseUrl(source.url);
    this.source.url = this.base;
  }

  // ---------------------------------------------------------------- HTTP / 签名

  private authHeaders(withToken: boolean): Record<string, string> {
    const h: Record<string, string> = {
      'Accept': 'application/json',
      'x-trim-client': 'web',
      'x-trim-client-version': '616',
      'User-Agent': 'KgdPlayer/' + FnosConst.APP_NAME
    };
    if (withToken && this.token.length > 0) {
      h['Authorization'] = this.token;
      h['Cookie'] = 'Trim-MC-token=' + this.token;
    }
    return h;
  }

  private encodeQuery(query: Record<string, string>): string {
    const keys: string[] = Object.keys(query);
    const parts: string[] = [];
    for (let i = 0; i < keys.length; i++) {
      parts.push(keys[i] + '=' + encodeURIComponent(query[keys[i]]));
    }
    return parts.join('&');
  }

  private async rawRequest(method: string, path: string, query: Record<string, string>, body: string,
    withAuth: boolean): Promise<HttpResult> {
    const headers: Record<string, string> = this.authHeaders(withAuth);
    const signData: string = body.length > 0 ? body : fnosQuerySignData(query);
    const nonce: string = '' + Math.floor(100000 + Math.random() * 899999);
    const ts: number = Date.now();
    headers['Authx'] = buildFnosAuthx(path, signData, nonce, ts);
    if (body.length > 0) {
      headers['Content-Type'] = 'application/json; charset=utf-8';
    }
    let url: string = this.base + path;
    const qs: string = this.encodeQuery(query);
    if (qs.length > 0) { url += '?' + qs; }
    return httpFetch(url, {
      method: method,
      headers: headers,
      body: body.length > 0 ? body : undefined,
      connectTimeoutMs: 6000,
      timeoutMs: 15000
    });
  }

  private unwrap(res: HttpResult): Object | null {
    if (res.status < 200 || res.status >= 300) {
      throw new Error(httpStatusMessage(res.status, res.text));
    }
    let json: Object | null = null;
    try {
      json = res.text.length > 0 ? JSON.parse(res.text) as Object : null;
    } catch (e) {
      throw new Error('服务器返回了无法解析的数据（不是飞牛影视接口）');
    }
    const env: FnosEnvelope = parseFnosEnvelope(json);
    if (env.code !== 0) {
      const msg: string = env.message.length > 0 ? env.message : ('错误码 ' + env.code);
      const err: Error = new Error('飞牛影视：' + msg + '（' + env.code + '）');
      err.name = env.code === -2 ? 'FnosSessionExpired' : 'FnosApiError';
      throw err;
    }
    return env.data;
  }

  private async apiData(method: string, path: string, query: Record<string, string>, body: Object | null,
    retryOnExpired: boolean = true): Promise<Object | null> {
    const bodyText: string = body === null ? '' : JSON.stringify(body);
    const res: HttpResult = await this.rawRequest(method, path, query, bodyText, true);
    try {
      return this.unwrap(res);
    } catch (e) {
      const err: Error = e as Error;
      if (retryOnExpired && err.name === 'FnosSessionExpired' && this.source.username.length > 0 &&
        this.source.password.length > 0) {
        AppLog.warn('Fnos', '飞牛影视会话已过期，使用账号密码重新登录后重试：' + path);
        await this.login(true);
        const res2: HttpResult = await this.rawRequest(method, path, query, bodyText, true);
        return this.unwrap(res2);
      }
      throw err;
    }
  }

  private async apiGet(path: string, query: Record<string, string>): Promise<Object | null> {
    return this.apiData('GET', path, query, null);
  }

  private async apiPost(path: string, body: Object): Promise<Object | null> {
    return this.apiData('POST', path, {}, body);
  }

  private registerImageHeaders(): void {
    const h: Record<string, string> = {};
    if (this.token.length > 0) {
      h['Authorization'] = this.token;
      h['Cookie'] = 'Trim-MC-token=' + this.token;
    }
    SourceRegistry.set(this.source.id, h);
  }

  // ---------------------------------------------------------------- 登录

  private tokenFromData(data: Object | null): string {
    const rec: Record<string, Object> | null = asRecord(data);
    const t: string = strOf(rec, 'token', '');
    return t.length > 0 ? t : strOf(rec, 'access_token', '');
  }

  // 飞牛影视 v1 登录：POST /v/api/v1/login { username, password, app_name: "trimemedia-web" }。
  private async loginV1(username: string, password: string): Promise<string> {
    const body: Record<string, string> = {
      'username': username,
      'password': password,
      'app_name': FnosConst.APP_NAME
    };
    const res: HttpResult = await this.rawRequest('POST', '/v/api/v1/login', {}, JSON.stringify(body), false);
    const data: Object | null = this.unwrap(res);
    const token: string = this.tokenFromData(data);
    if (token.length === 0) { throw new Error('飞牛影视登录失败：未返回 token'); }
    return token;
  }

  // 飞牛播放器使用的登录接口（较新版本）：POST /v/api/v2/user/loginByPassword，密码为 sha256。
  private async loginV2(username: string, password: string): Promise<string> {
    const body: Record<string, string> = {
      'username': username,
      'password': sha256Hex(password),
      'device': 'KaihongOS',
      'app_name': 'trimMedia-Android',
      'lan': 'zh-CN'
    };
    const res: HttpResult = await this.rawRequest('POST', '/v/api/v2/user/loginByPassword', {}, JSON.stringify(body), false);
    const data: Object | null = this.unwrap(res);
    const token: string = this.tokenFromData(data);
    if (token.length === 0) { throw new Error('飞牛影视登录失败：未返回 token'); }
    return token;
  }

  private async fetchUserId(): Promise<string> {
    try {
      const data: Object | null = await this.apiGet('/v/api/v1/user/info', {});
      return strOf(asRecord(data), 'guid', '');
    } catch (e) {
      return '';
    }
  }

  private async loginAtCurrentBase(username: string, password: string): Promise<void> {
    let token: string = '';
    let firstErr: string = '';
    try {
      token = await this.loginV1(username, password);
    } catch (e1) {
      firstErr = (e1 as Error).message;
      AppLog.warn('Fnos', '飞牛影视 v1 登录失败：' + firstErr + '；尝试 v2 登录');
      try {
        token = await this.loginV2(username, password);
      } catch (e2) {
        const second: string = (e2 as Error).message;
        if (looksLikeCredentialError(firstErr) || looksLikeCredentialError(second)) {
          throw new Error('登录失败：用户名或密码错误');
        }
        throw new Error(second);
      }
    }
    this.token = token;
    const guid: string = await this.fetchUserId();
    this.userId = guid;
    this.source.token = token;
    this.source.userId = guid;
    this.registerImageHeaders();
    this.ready = true;
  }

  // 依次探测候选地址/端口（用户填写地址优先，其次 8005 / 5666 等），直到登录成功。
  private async probeLogin(): Promise<void> {
    const candidates: string[] = fnosCandidateBaseUrls(this.base);
    if (candidates.length === 0) {
      throw new Error('请填写飞牛影视服务器地址');
    }
    const primary: string = this.base;
    AppLog.info('Fnos', '飞牛影视（fnOS /v/api 接口）登录：将依次尝试 ' + candidates.length + ' 个地址/端口');
    let lastErr: string = '';
    for (let i = 0; i < candidates.length; i++) {
      const cand: string = candidates[i];
      const scheme: string = candidateScheme(cand);
      const port: string = candidatePort(cand, scheme);
      AppLog.info('Fnos', '飞牛影视地址探测 #' + (i + 1) + '/' + candidates.length + '：' + scheme + ' 端口 ' + port);
      this.base = cand;
      const started: number = Date.now();
      try {
        await this.loginAtCurrentBase(this.source.username, this.source.password);
        this.source.url = cand;
        AppLog.info('Fnos', '飞牛影视登录成功：' + scheme + ' 端口 ' + port + '（fnOS /v/api 接口，' +
          (Date.now() - started) + 'ms）');
        return;
      } catch (e) {
        const msg: string = (e as Error).message;
        lastErr = msg;
        if (looksLikeCredentialError(msg) || msg.indexOf('用户名或密码错误') >= 0) {
          AppLog.warn('Fnos', '飞牛影视在 ' + scheme + ' 端口 ' + port + ' 拒绝了账号密码：' + msg);
          this.base = primary;
          throw new Error('飞牛影视登录失败：' + msg);
        }
        AppLog.warn('Fnos', '飞牛影视地址探测失败：' + scheme + ' 端口 ' + port + ' → ' + msg);
      }
    }
    this.base = primary;
    throw new Error('无法连接飞牛影视（已尝试 ' + candidates.length + ' 个地址/端口，最后一次：' + lastErr +
      '）。请确认 NAS 地址，以及飞牛影视服务端口（8005）或 NAS 网页端口（5666）可达');
  }

  async login(force: boolean): Promise<void> {
    if (!force && this.ready) { return; }
    this.ready = false;
    const hasCreds: boolean = this.source.username.length > 0 && this.source.password.length > 0;
    if (hasCreds) {
      if (!force && this.source.token.length > 0 && this.source.userId.length > 0) {
        this.token = this.source.token;
        this.userId = this.source.userId;
        this.registerImageHeaders();
        try {
          await this.apiGet('/v/api/v1/user/info', {});
          this.ready = true;
          return;
        } catch (e) {
          this.token = '';
          this.userId = '';
        }
      }
      await this.probeLogin();
      return;
    }
    if (this.source.token.length > 0) {
      // 只保存了 token（例如导入的配置）：直接用它访问。
      this.token = this.source.token;
      this.userId = this.source.userId;
      this.registerImageHeaders();
      await this.apiGet('/v/api/v1/user/info', {});
      this.ready = true;
      return;
    }
    throw new Error('请填写飞牛影视账号与密码');
  }

  // ---------------------------------------------------------------- 媒体库 / 首页

  private tagLibraries(libs: LibraryInfo[]): LibraryInfo[] {
    for (let i = 0; i < libs.length; i++) {
      libs[i].sourceId = this.source.id;
      libs[i].sourceName = this.source.name;
    }
    return libs;
  }

  async libraries(): Promise<LibraryInfo[]> {
    const data: Object | null = await this.apiGet('/v/api/v1/mediadb/list', {});
    return this.tagLibraries(parseFnosLibraries(data));
  }

  async allSongs(): Promise<MediaItem[]> {
    return [];
  }

  async home(): Promise<HomeFeed> {
    const libs: LibraryInfo[] = await this.libraries();
    let resume: MediaItem[] = [];
    try {
      const playData: Object | null = await this.apiGet('/v/api/v1/play/list', {});
      resume = parseFnosItems(playData, this.source.id, this.base);
    } catch (e) {
      resume = [];
    }
    // 飞牛影视没有全局「最近更新」接口：用前两个媒体库的最新条目（按创建时间倒序）填充。
    const latest: MediaItem[] = [];
    let filled: number = 0;
    for (let i = 0; i < libs.length && filled < 2; i++) {
      if (libs[i].type === 'music') { continue; }
      filled++;
      try {
        const items: MediaItem[] = await this.preview(libs[i], 12);
        for (let j = 0; j < items.length; j++) { latest.push(items[j]); }
      } catch (e) {
        // 单个媒体库失败不影响首页其余内容
      }
    }
    const feed: HomeFeed = { resume: resume, latest: latest, libraries: libs };
    return feed;
  }

  private async itemList(body: Record<string, Object>): Promise<MediaItem[]> {
    const data: Object | null = await this.apiPost('/v/api/v1/item/list', body);
    return parseFnosItems(data, this.source.id, this.base);
  }

  private libraryItemBody(libGuid: string, limit: number, excludeGrouped: number,
    parentGuid: string): Record<string, Object> {
    const tags: Record<string, Object> = {
      'type': ['Movie', 'TV', 'Directory', 'Video', 'LiveChannel']
    };
    const body: Record<string, Object> = {
      'page': 1,
      'page_size': limit,
      'sort_column': 'create_time',
      'sort_type': 'DESC',
      'exclude_grouped_video': excludeGrouped,
      'tags': tags
    };
    if (parentGuid.length > 0) {
      body['parent_guid'] = parentGuid;
    } else {
      body['ancestor_guid'] = libGuid;
    }
    return body;
  }

  // 媒体库最新条目（按创建时间倒序）。
  async preview(lib: LibraryInfo, limit: number): Promise<MediaItem[]> {
    if (lib.type === 'music') { return []; }
    const cap: number = limit > 0 ? limit : 12;
    return this.itemList(this.libraryItemBody(lib.id, cap, 1, ''));
  }

  async fillArtistCovers(items: MediaItem[]): Promise<MediaItem[]> {
    return items;
  }

  private async listByType(path: string, parentId: string, forceKind: string): Promise<MediaItem[]> {
    const data: Object | null = await this.apiGet(path, {});
    const items: MediaItem[] = parseFnosItems(data, this.source.id, this.base);
    for (let i = 0; i < items.length; i++) {
      if (forceKind.length > 0) { items[i].kind = forceKind; }
      items[i].parentId = parentId;
    }
    return items;
  }

  async children(item: MediaItem): Promise<MediaItem[]> {
    const rawType: string = item.extra === undefined ? '' : item.extra.toLowerCase();
    if (item.kind === Kinds.LIBRARY) {
      return this.itemList(this.libraryItemBody(item.id, 200, 1, ''));
    }
    if (rawType === 'directory' || rawType === 'folder') {
      // 文件夹：使用 parent_guid 查询子条目（不折叠分集）。
      return this.itemList(this.libraryItemBody('', 200, 0, item.id));
    }
    if (item.kind === Kinds.SERIES) {
      const seasons: MediaItem[] = await this.listByType(
        '/v/api/v1/season/list/' + encodeURIComponent(item.id), item.id, Kinds.SEASON);
      if (seasons.length > 0) { return seasons; }
      // 没有季信息时直接列出剧集
      return this.listByType('/v/api/v1/episode/list/' + encodeURIComponent(item.id), item.id, Kinds.EPISODE);
    }
    if (item.kind === Kinds.SEASON) {
      return this.listByType('/v/api/v1/episode/list/' + encodeURIComponent(item.id), item.id, Kinds.EPISODE);
    }
    return [];
  }

  async search(query: string): Promise<MediaItem[]> {
    const q: string = query.trim();
    if (q.length === 0) { return []; }
    const params: Record<string, string> = { 'q': q };
    const data: Object | null = await this.apiGet('/v/api/v1/search/list', params);
    return parseFnosItems(data, this.source.id, this.base);
  }

  // ---------------------------------------------------------------- 播放

  async playback(item: MediaItem, transcode: boolean): Promise<PlaybackDescriptor> {
    // 1. 播放上下文（media / video / audio guid）
    const infoBody: Record<string, string> = { 'item_guid': item.id };
    const infoData: Object | null = await this.apiPost('/v/api/v1/play/info', infoBody);
    const info: FnosPlayInfo | null = parseFnosPlayInfo(infoData);
    if (info === null) {
      throw new Error('飞牛影视未返回播放信息（play/info 缺少 media_guid）');
    }
    // 2. 流信息（轨道、网盘直链标记、服务端转码画质档位）
    let detail: FnosStreamDetail | null = null;
    try {
      const streamBody: Record<string, Object> = { 'media_guid': info.mediaGuid, 'level': 1 };
      detail = parseFnosStreamDetail(await this.apiPost('/v/api/v1/stream', streamBody));
    } catch (e) {
      detail = null;
    }
    let url: string = this.base + '/v/api/v1/media/range/' + encodeURIComponent(info.mediaGuid);
    let isHls: boolean = false;
    let badge: string = '飞牛影视原画直连';
    let resolution: string = '';
    let bitrate: number = 0;
    let videoGuid: string = info.videoGuid;
    let audioGuid: string = info.audioGuid;
    const isCloud: boolean = detail !== null && detail.hasCloudDirect;
    if (detail !== null) {
      resolution = detail.resolution;
      bitrate = detail.bitrate;
      if (videoGuid.length === 0) { videoGuid = detail.videoGuid; }
      if (audioGuid.length === 0) { audioGuid = detail.audioGuid; }
    }

    // 3. 服务端转码：飞牛 /v/api/v1/play/play 传入 video_encoder=h264 与所选档位，服务端解码/
    //    编码后返回 /v/media/<session>/preset.m3u8（HLS）。仅本地媒体支持；网盘媒体走 CDN 直链。
    const canTranscode: boolean = !isCloud && detail !== null && videoGuid.length > 0 && detail.qualities.length > 0;
    let transcoded: boolean = false;
    let playLink: string = '';
    if (transcode && canTranscode && detail !== null) {
      const preset: string = activeVideoQuality();
      const target: FnosQuality | null = selectFnosQuality(detail.qualities, preset);
      if (target === null) {
        AppLog.warn('Fnos', '飞牛影视没有匹配画质档位（画质 ' + videoQualityLabel(preset) + '），回退原画直连');
      } else {
        try {
          const playBody: Record<string, Object> = {
            'media_guid': info.mediaGuid,
            'video_guid': videoGuid,
            'video_encoder': 'h264',
            'audio_encoder': 'aac',
            'channels': 2,
            'audio_guid': audioGuid,
            'subtitle_guid': '_no_display_',
            'resolution': target.resolution,
            'bitrate': target.bitrate,
            'startTimestamp': 0,
            'forced_sdr': 0
          };
          const playData: Object | null = await this.apiPost('/v/api/v1/play/play', playBody);
          const recData: Record<string, Object> | null = asRecord(playData);
          const link: string = strOf(recData, 'play_link', '');
          if (link.length === 0) {
            throw new Error('play/play 未返回 play_link');
          }
          let resolved: string = link;
          if (!link.startsWith('http://') && !link.startsWith('https://')) {
            resolved = this.base + (link.startsWith('/') ? link : '/' + link);
          } else if (link.indexOf(this.base) !== 0) {
            throw new Error('play/play 返回了跨域地址');
          }
          const warnCode: number = numOf(recData, 'non_fatal_errno', 0);
          if (warnCode !== 0) {
            AppLog.warn('Fnos', '飞牛影视服务端转码返回非致命错误：non_fatal_errno=' + warnCode);
          }
          url = resolved;
          isHls = true;
          transcoded = true;
          playLink = resolved;
          bitrate = target.bitrate;
          resolution = target.resolution;
          badge = '飞牛影视服务端转码 · H.264 / AAC · ' + videoQualityLabel(preset);
          AppLog.info('Fnos', '飞牛影视服务端转码：画质 ' + videoQualityLabel(preset) + ' → 档位 ' +
            target.resolution + ' · ' + Math.round(target.bitrate / 1000) + ' Kbps（H.264 / AAC，HLS；' +
            '服务端硬解/硬编由飞牛影视自身的硬件加速设置决定）');
        } catch (e) {
          AppLog.warn('Fnos', '飞牛影视服务端转码失败，回退原画直连：' + (e as Error).message);
        }
      }
    } else if (transcode && isCloud) {
      AppLog.info('Fnos', '飞牛影视网盘媒体使用 CDN 直链，不启用服务端转码');
    } else if (transcode && !canTranscode) {
      AppLog.warn('Fnos', '飞牛影视未返回可转码画质档位，回退原画直连');
    }

    // 4. 网盘类媒体（夸克 / 115 等）：调用 play/play 换取 CDN 直链，失败回退 range 代理。
    if (!transcoded && isCloud && detail !== null) {
      try {
        const linkBody: Record<string, Object> = {
          'media_guid': info.mediaGuid,
          'video_guid': videoGuid.length > 0 ? videoGuid : detail.videoGuid,
          'video_encoder': detail.videoCodec.length > 0 ? detail.videoCodec : 'hevc',
          'resolution': resolution.length > 0 ? resolution : '1080p',
          'bitrate': bitrate,
          'startTimestamp': 0,
          'audio_encoder': 'aac',
          'audio_guid': audioGuid.length > 0 ? audioGuid : detail.audioGuid,
          'subtitle_guid': '',
          'channels': detail.audioChannels > 0 ? detail.audioChannels : 2,
          'forced_sdr': 0
        };
        const linkData: Object | null = await this.apiPost('/v/api/v1/play/play', linkBody);
        const link: string = strOf(asRecord(linkData), 'play_link', '');
        if (link.length > 0) {
          url = link.startsWith('http://') || link.startsWith('https://') ? link : this.base + link;
          isHls = link.toLowerCase().indexOf('.m3u8') >= 0;
          badge = '飞牛影视网盘直连' + (isHls ? ' · HLS' : '');
        }
      } catch (e) {
        AppLog.warn('Fnos', '飞牛影视网盘直链获取失败，回退 range 代理：' + (e as Error).message);
      }
    }

    const headers: Record<string, string> = {};
    if (this.token.length > 0 && url.startsWith(this.base)) {
      headers['Authorization'] = this.token;
      headers['Cookie'] = 'Trim-MC-token=' + this.token;
    }
    const durationMs: number = item.durationMs !== undefined && item.durationMs > 0 ? item.durationMs : 0;
    const rec: FnosPlayRecord = {
      itemGuid: item.id,
      mediaGuid: info.mediaGuid,
      videoGuid: videoGuid,
      audioGuid: audioGuid,
      subtitleGuid: info.subtitleGuid,
      resolution: resolution.length > 0 ? resolution : '1080p',
      bitrate: bitrate,
      durationMs: durationMs,
      playLink: playLink
    };
    this.plays.set(item.id, rec);
    AppLog.info('Fnos', '飞牛影视播放地址：item=' + item.id + ' media=' + info.mediaGuid + ' hls=' + isHls +
      ' transcode=' + transcoded + ' badge=' + badge);
    const desc: PlaybackDescriptor = {
      sourceId: this.source.id,
      itemId: item.id,
      provider: Providers.FNOS,
      title: item.title,
      subtitle: item.subtitle === undefined ? '' : item.subtitle,
      url: url,
      headers: headers,
      isAudio: false,
      isHls: isHls,
      transcoded: transcoded,
      canTranscode: canTranscode,
      resumable: true,
      mediaId: item.id,
      extra: info.mediaGuid,
      badge: badge,
      durationMs: durationMs,
      bitrate: bitrate
    };
    return desc;
  }

  async lyrics(item: MediaItem): Promise<LyricLine[]> {
    return [];
  }

  async report(r: PlaybackReport): Promise<void> {
    const ctx: FnosPlayRecord | undefined = this.plays.get(r.itemId);
    if (ctx === undefined) { return; }
    try {
      const body: Record<string, Object> = {
        'item_guid': ctx.itemGuid,
        'media_guid': ctx.mediaGuid,
        'video_guid': ctx.videoGuid,
        'audio_guid': ctx.audioGuid,
        'subtitle_guid': ctx.subtitleGuid,
        'resolution': ctx.resolution,
        'bitrate': ctx.bitrate,
        'ts': Math.floor(Math.max(0, r.positionMs) / 1000),
        'duration': Math.floor(Math.max(0, ctx.durationMs > 0 ? ctx.durationMs : r.durationMs) / 1000),
        'device_id': this.source.deviceId,
        'direct_link_audio_index': 0,
        'lan': 'zh',
        'device_name': this.deviceName
      };
      await this.apiPost('/v/api/v1/play/record', body);
    } catch (e) {
      // 进度上报失败不影响播放
    }
    if ((r.stopped || r.completed) && ctx.playLink.length > 0) {
      const link: string = ctx.playLink;
      ctx.playLink = '';
      try {
        const quitBody: Record<string, Object> = {
          'req': 'media.quit',
          'reqid': 'kgdplayer-' + ctx.itemGuid,
          'playLink': link
        };
        await this.apiPost('/v/api/v1/media/p', quitBody);
      } catch (e) {
        AppLog.warn('Fnos', '停止飞牛影视服务端转码会话失败：' + (e as Error).message);
      }
    }
  }
}
