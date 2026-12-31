// Shared data types for KgdPlayer. Pure ArkTS/TS: no platform imports so this file
// can also be compiled by tsc and exercised from Node unit tests.

import { DEFAULT_VIDEO_QUALITY, normalizeVideoQuality } from '../core/PlaybackQuality';
import { normalizeVideoAspect } from '../core/VideoAspect';
import { DEFAULT_DECODE_MODE, normalizeDecodeMode } from '../core/DecodeMode';
import {
  DEFAULT_VIDEO_CACHE_MODE, DEFAULT_VIDEO_CACHE_LIMIT_MB, normalizeVideoCacheMode, normalizeVideoCacheLimitMB
} from '../core/VideoCache';
import {
  DEFAULT_MUSIC_CACHE_ENABLED, DEFAULT_MUSIC_CACHE_LIMIT_MB, normalizeMusicCacheEnabled, normalizeMusicCacheLimitMB
} from '../core/MusicCache';
import {
  EQ_DEFAULT_PRESET, EQ_DEFAULT_CUSTOM, normalizeEqPreset, normalizeEqGains
} from '../core/AudioEq';

export class Kinds {
  static readonly LIBRARY: string = 'library';
  static readonly MOVIE: string = 'movie';
  static readonly SERIES: string = 'series';
  static readonly SEASON: string = 'season';
  static readonly EPISODE: string = 'episode';
  static readonly ARTIST: string = 'artist';
  static readonly ALBUM: string = 'album';
  static readonly SONG: string = 'song';
  static readonly VIDEO: string = 'video';
}

export class Providers {
  static readonly EMBY: string = 'emby';
  static readonly PLEX: string = 'plex';
  static readonly FNOS: string = 'fnos';
  static readonly SUBONIC: string = 'subsonic';
  static readonly LOCAL: string = 'local';
}

export class SourceKinds {
  static readonly EMBY: string = 'emby';
  static readonly JELLYFIN: string = 'jellyfin';
  static readonly KINOFLOW: string = 'kinoflow';
  static readonly EXTREME: string = 'extreme';
  static readonly FNOS: string = 'fnos';
  static readonly PLEX: string = 'plex';
  static readonly NAVIDROME: string = 'navidrome';
  static readonly UGREEN: string = 'ugreen';
}

export interface MediaItem {
  id: string;
  sourceId: string;
  kind: string;
  title: string;
  subtitle?: string;
  overview?: string;
  poster?: string;
  backdrop?: string;
  rating?: number;
  year?: string;
  durationMs?: number;
  extra?: string;
  parentId?: string;
  index?: number;
  progress?: number;
  transcodable?: boolean;
  localUri?: string;
  fileName?: string;
  tag?: string;
  // Source stream bitrate in bit/s when the server reports one (Emby MediaSources.Bitrate).
  bitrate?: number;
  // Series / season linkage for episodes (playlist / previous/next episode recognition).
  seriesId?: string;
  seasonId?: string;
  seasonNumber?: number;
}

export interface LibraryInfo {
  id: string;
  title: string;
  type: string;
  itemCount?: number;
  sourceId?: string;
  sourceName?: string;
}

// Music queue playback modes.
export class PlayModes {
  static readonly SEQUENTIAL: string = 'sequential';
  static readonly REPEAT_ALL: string = 'repeat_all';
  static readonly REPEAT_ONE: string = 'repeat_one';
  static readonly SHUFFLE: string = 'shuffle';
}

export const PLAY_MODE_LIST: string[] = [
  PlayModes.SEQUENTIAL, PlayModes.REPEAT_ALL, PlayModes.REPEAT_ONE, PlayModes.SHUFFLE
];

export function normalizePlayMode(mode: string | undefined): string {
  if (mode === undefined) { return PlayModes.SEQUENTIAL; }
  for (let i = 0; i < PLAY_MODE_LIST.length; i++) {
    if (PLAY_MODE_LIST[i] === mode) { return mode; }
  }
  return PlayModes.SEQUENTIAL;
}

export function playModeLabel(mode: string): string {
  if (mode === PlayModes.REPEAT_ALL) { return '全部循环'; }
  if (mode === PlayModes.REPEAT_ONE) { return '单曲循环'; }
  if (mode === PlayModes.SHUFFLE) { return '随机播放'; }
  return '顺序播放';
}

export function playModeGlyph(mode: string): string {
  if (mode === PlayModes.REPEAT_ALL) { return '↻'; }
  if (mode === PlayModes.REPEAT_ONE) { return '↺'; }
  if (mode === PlayModes.SHUFFLE) { return '⤨'; }
  return '→';
}

export function nextPlayMode(mode: string): string {
  const cur: string = normalizePlayMode(mode);
  for (let i = 0; i < PLAY_MODE_LIST.length; i++) {
    if (PLAY_MODE_LIST[i] === cur) {
      return PLAY_MODE_LIST[(i + 1) % PLAY_MODE_LIST.length];
    }
  }
  return PlayModes.SEQUENTIAL;
}

// Index of the next track for manual next / auto-advance. Returns -1 when the queue ends
// (sequential mode at the last track). Shuffle avoids repeating the current track when possible.
export function nextQueueIndex(mode: string, current: number, length: number, randomValue: number = -1): number {
  if (length <= 0) { return -1; }
  if (current < 0 || current >= length) { return 0; }
  if (mode === PlayModes.SHUFFLE) {
    if (length === 1) { return 0; }
    const r: number = randomValue >= 0 && randomValue < 1 ? randomValue : Math.random();
    let pick: number = Math.floor(r * (length - 1));
    if (pick < 0) { pick = 0; }
    if (pick >= length - 1) { pick = length - 2; }
    return pick >= current ? pick + 1 : pick;
  }
  if (mode === PlayModes.REPEAT_ALL || mode === PlayModes.REPEAT_ONE) {
    return (current + 1) % length;
  }
  return current + 1 < length ? current + 1 : -1;
}

// Index of the previous track. Returns -1 for sequential mode at the first track.
export function prevQueueIndex(mode: string, current: number, length: number): number {
  if (length <= 0) { return -1; }
  if (current <= 0) {
    if (mode === PlayModes.SEQUENTIAL) { return -1; }
    return length - 1;
  }
  if (current >= length) { return length - 1; }
  return current - 1;
}

export interface HomeFeed {
  resume: MediaItem[];
  latest: MediaItem[];
  libraries: LibraryInfo[];
}

export interface SourceConfig {
  id: string;
  kind: string;
  name: string;
  url: string;
  username: string;
  password: string;
  token: string;
  userId: string;
  deviceId: string;
  extra: string;
}

export interface AppSettings {
  preferHdr: boolean;
  // One-time migration marker: v1.7 changed the "prefer HDR output" default from on to off.
  // Older persisted settings without this flag are migrated to preferHdr=false once.
  hdrDefaultOff: boolean;
  autoTranscodeFallback: boolean;
  bufferSeconds: number;
  coverTemplate: string;
  lyricsTemplate: string;
  customApiHeader: string;
  customApiKey: string;
  showDebugInfo: boolean;
  desktopLyrics: boolean;
  playMode: string;
  // Opacity ("透明度") of the minimized floating bar and desktop-lyrics windows, 0.2–1.0.
  // Defaults to 0.5 (50%); older persisted settings without this field load as 0.5.
  floatOpacity: number;
  // Video quality preset for server-side transcode (only used by sources that keep server
  // transcode, e.g. fnOS / Plex; Emby is direct-play only since v2.8).
  // v2.1: defaults to "auto". v2.8: the Settings block was removed; persisted values from
  // older builds are reset to auto once (qualityAutoResetV28).
  videoQuality: string;
  // One-time migration marker: the removed v2.7 Settings quality block was reset to auto.
  qualityAutoResetV28: boolean;
  // Video aspect / scaling mode: original (default, keep aspect ratio with letterbox) |
  // fill (cover + centre crop) | tile (1:1 original pixels, centred) | stretch.
  // Older persisted settings without this field load as "original".
  videoAspect: string;
  // Decoder-engine priority: auto (in-app first) | system (system AVPlayer first, recommended
  // for server HLS transcode) | soft (in-app FFmpeg software only, skip hardware probe).
  // Older persisted settings without this field load as "auto".
  decodeMode: string;
  // Local video cache / preload ("缓冲/预加载"): off | memory | disk. Applies to the in-app
  // decoder reading progressive HTTP direct-play streams. v2.1: defaults to "disk" (1.0 GB);
  // older persisted settings are migrated to disk once.
  videoCacheMode: string;
  // Disk cache limit in MiB for videoCacheMode="disk": 512–2048, default 1024 (1.0 GB).
  videoCacheLimitMB: number;
  // One-time migration marker for the v2.1 "disk" cache default.
  videoCacheDefaultDisk: boolean;
  // Music local cache (v2.2): persistent disk cache for songs, enabled by default with a
  // 1.0 GB capacity (512 MB – 2 GB, adjustable). Oldest entries are evicted when full.
  musicCacheEnabled: boolean;
  musicCacheLimitMB: number;
  // Music equalizer: enabled flag, selected preset id (flat/pop/rock/classical/jazz/vocal/
  // bass/electronic/custom) and the 5-band custom gains in dB (-12..+12) for 60/230/910/
  // 3600/14000 Hz. Applied by the in-app FFmpeg audio pipeline.
  eqEnabled: boolean;
  eqPreset: string;
  eqCustom: number[];
}

export interface PlaybackDescriptor {
  sourceId: string;
  itemId: string;
  provider: string;
  title: string;
  subtitle: string;
  url: string;
  headers: Record<string, string>;
  isAudio: boolean;
  isHls: boolean;
  transcoded: boolean;
  canTranscode: boolean;
  resumable: boolean;
  mediaId: string;
  extra: string;
  badge: string;
  durationMs: number;
  // Current stream bitrate in bit/s (source bitrate for direct play, target bitrate for
  // server transcode) when known; omitted / 0 means unknown.
  bitrate?: number;
  // Server-side transcode only (Emby / Jellyfin PlaybackInfo): the media time (ms) at which
  // the returned stream starts. The stream itself starts at 0, so the player position is
  // startOffsetMs + player time and seeking must re-request a transcode from the target.
  startOffsetMs?: number;
}

export interface PlaybackReport {
  sourceId: string;
  itemId: string;
  provider: string;
  mediaId: string;
  extra: string;
  positionMs: number;
  durationMs: number;
  paused: boolean;
  stopped: boolean;
  completed: boolean;
  transcoded: boolean;
  start?: boolean;
}

export interface SourceKindInfo {
  kind: string;
  label: string;
  tagline: string;
  urlHint: string;
  authMode: string; // 'password' | 'token'
  accent: string;
  glyph: string;
  notice: string;
  provider: string;
  defaultPort: number;
  secure: boolean;
}

export const SOURCE_KIND_LIST: SourceKindInfo[] = [
  {
    kind: SourceKinds.EMBY, label: 'Emby', tagline: '自建 Emby 媒体服务器',
    urlHint: 'http://192.168.1.10:8096', authMode: 'password', accent: '#52B788', glyph: 'E',
    notice: '使用 Emby 账号密码登录，或直接填写 API Key（Token）。', provider: Providers.EMBY,
    defaultPort: 8096, secure: false
  },
  {
    kind: SourceKinds.JELLYFIN, label: 'Jellyfin', tagline: '开源媒体服务器',
    urlHint: 'http://192.168.1.10:8096', authMode: 'password', accent: '#A78BFA', glyph: 'J',
    notice: '使用 Jellyfin 账号密码登录，或直接填写 API Key。', provider: Providers.EMBY,
    defaultPort: 8096, secure: false
  },
  {
    kind: SourceKinds.PLEX, label: 'Plex', tagline: 'Plex Media Server',
    urlHint: 'http://192.168.1.10:32400', authMode: 'token', accent: '#F5C451', glyph: 'P',
    notice: '填写服务器地址与 X-Plex-Token（可在 Plex Web 的媒体信息或第三方工具中获取）。', provider: Providers.PLEX,
    defaultPort: 32400, secure: false
  },
  {
    kind: SourceKinds.NAVIDROME, label: 'Navidrome', tagline: 'Subsonic 兼容音乐服务',
    urlHint: 'http://192.168.1.10:4533', authMode: 'password', accent: '#4CC9F0', glyph: 'N',
    notice: '通过 Subsonic API 1.16.1 连接，账号密码与 Navidrome 网页端一致。', provider: Providers.SUBONIC,
    defaultPort: 4533, secure: false
  },
  {
    kind: SourceKinds.FNOS, label: '飞牛影视', tagline: 'fnOS 影视原生接口（/v/api）',
    urlHint: 'http://192.168.1.10:5666（或 :8005）', authMode: 'password', accent: '#38BDF8', glyph: '飞',
    notice: '使用飞牛影视自有的 /v/api 接口（与飞牛 Web 端、飞牛播放器一致）：地址填 http://NAS:5666 或 http://NAS:8005 均可，会自动尝试两个端口；账号使用飞牛影视账号（与 NAS 系统账号可能不同）。', provider: Providers.FNOS,
    defaultPort: 8005, secure: false
  },
  {
    kind: SourceKinds.EXTREME, label: '极空间影视', tagline: '通过 Emby 协议接入',
    urlHint: 'http://192.168.1.10:8096', authMode: 'password', accent: '#2DD4BF', glyph: '极',
    notice: '极影视已原生开放 Emby 协议：在极空间 App 的影视设置中开启服务后，使用本入口按 Emby 方式登录。', provider: Providers.EMBY,
    defaultPort: 8096, secure: false
  },
  {
    kind: SourceKinds.KINOFLOW, label: 'KinoFlow', tagline: '云端 Emby 兼容服务器',
    urlHint: 'https://your-server.kinoflow.app', authMode: 'password', accent: '#FB7185', glyph: 'K',
    notice: 'KinoFlow 官方定位为 Emby 兼容服务器：填写 KinoFlow 提供的 Emby 地址、用户名与密码（或 Token）。', provider: Providers.EMBY,
    defaultPort: 443, secure: true
  },
  {
    kind: SourceKinds.UGREEN, label: '绿联云影视', tagline: 'UGOS Pro 影视中心兼容入口',
    urlHint: 'http://192.168.1.10:8096（Emby 兼容地址）', authMode: 'password', accent: '#C084FC', glyph: '绿',
    notice: '注意：绿联影视中心 9443「媒体库服务」是仅对 VidHub 开放的私有加密协议，未公开文档。本入口仅兼容 Emby 协议的地址，不能直接连接 9443；如无兼容地址，请使用本地挂载或自定义 API。', provider: Providers.EMBY,
    defaultPort: 8096, secure: false
  },

];

export function kindInfo(kind: string): SourceKindInfo {
  for (let i = 0; i < SOURCE_KIND_LIST.length; i++) {
    if (SOURCE_KIND_LIST[i].kind === kind) {
      return SOURCE_KIND_LIST[i];
    }
  }
  return SOURCE_KIND_LIST[0];
}

export function providerOfKind(kind: string): string {
  return kindInfo(kind).provider;
}

export function kindLabel(kind: string): string {
  return kindInfo(kind).label;
}

export function createDefaultSettings(): AppSettings {
  return {
    preferHdr: false,
    hdrDefaultOff: true,
    autoTranscodeFallback: true,
    bufferSeconds: 20,
    coverTemplate: '',
    lyricsTemplate: '',
    customApiHeader: 'X-API-Key',
    customApiKey: '',
    showDebugInfo: true,
    desktopLyrics: false,
    playMode: PlayModes.SEQUENTIAL,
    floatOpacity: 0.5,
    videoQuality: DEFAULT_VIDEO_QUALITY,
    qualityAutoResetV28: true,
    videoAspect: 'original',
    decodeMode: DEFAULT_DECODE_MODE,
    videoCacheMode: DEFAULT_VIDEO_CACHE_MODE,
    videoCacheLimitMB: DEFAULT_VIDEO_CACHE_LIMIT_MB,
    videoCacheDefaultDisk: true,
    musicCacheEnabled: DEFAULT_MUSIC_CACHE_ENABLED,
    musicCacheLimitMB: DEFAULT_MUSIC_CACHE_LIMIT_MB,
    eqEnabled: false,
    eqPreset: EQ_DEFAULT_PRESET,
    eqCustom: [0, 0, 0, 0, 0]
  };
}

export function normalizeSettings(input: AppSettings | null): AppSettings {
  const def: AppSettings = createDefaultSettings();
  if (input === null) {
    return def;
  }
  // v1.7: "prefer HDR output" now defaults to off; persisted settings from older builds
  // (no hdrDefaultOff flag) are migrated to off once, after which the user's choice sticks.
  const hdrMigrated: boolean = input.hdrDefaultOff === true;
  def.hdrDefaultOff = true;
  def.preferHdr = hdrMigrated && input.preferHdr === true;
  def.autoTranscodeFallback = input.autoTranscodeFallback === undefined ? def.autoTranscodeFallback : input.autoTranscodeFallback;
  const buf: number = input.bufferSeconds === undefined ? def.bufferSeconds : input.bufferSeconds;
  def.bufferSeconds = buf < 5 ? 5 : (buf > 120 ? 120 : buf);
  def.coverTemplate = input.coverTemplate === undefined ? '' : input.coverTemplate;
  def.lyricsTemplate = input.lyricsTemplate === undefined ? '' : input.lyricsTemplate;
  def.customApiHeader = input.customApiHeader === undefined || input.customApiHeader === '' ? 'X-API-Key' : input.customApiHeader;
  def.customApiKey = input.customApiKey === undefined ? '' : input.customApiKey;
  def.showDebugInfo = input.showDebugInfo === undefined ? true : input.showDebugInfo;
  def.desktopLyrics = input.desktopLyrics === undefined ? false : input.desktopLyrics;
  def.playMode = normalizePlayMode(input.playMode);
  def.floatOpacity = normalizeFloatOpacity(input.floatOpacity);
  // v2.8: the online video quality setting was removed from Settings; persisted values from
  // older builds (e.g. a 1080p preset chosen in the old block) are reset to auto once.
  const qualityReset: boolean = input.qualityAutoResetV28 === true;
  def.qualityAutoResetV28 = true;
  def.videoQuality = qualityReset ? normalizeVideoQuality(input.videoQuality) : DEFAULT_VIDEO_QUALITY;
  def.videoAspect = normalizeVideoAspect(input.videoAspect);
  def.decodeMode = normalizeDecodeMode(input.decodeMode);
  // v2.1: buffer/preload now defaults to disk (1.0 GB); persisted older builds are migrated once.
  const cacheMigrated: boolean = input.videoCacheDefaultDisk === true;
  def.videoCacheDefaultDisk = true;
  def.videoCacheMode = cacheMigrated ? normalizeVideoCacheMode(input.videoCacheMode) : DEFAULT_VIDEO_CACHE_MODE;
  def.videoCacheLimitMB = normalizeVideoCacheLimitMB(input.videoCacheLimitMB);
  def.musicCacheEnabled = input.musicCacheEnabled === undefined ? DEFAULT_MUSIC_CACHE_ENABLED :
    normalizeMusicCacheEnabled(input.musicCacheEnabled);
  def.musicCacheLimitMB = normalizeMusicCacheLimitMB(input.musicCacheLimitMB);
  def.eqEnabled = input.eqEnabled === undefined ? false : input.eqEnabled === true;
  def.eqPreset = normalizeEqPreset(input.eqPreset);
  def.eqCustom = normalizeEqGains(input.eqCustom, EQ_DEFAULT_CUSTOM);
  return def;
}

// Normalises the floating-window opacity: missing / NaN / <= 0 values fall back to the 50%
// default; valid values are clamped to 20%–100%.
export function normalizeFloatOpacity(value: number | undefined): number {
  if (value === undefined || typeof value !== 'number' || isNaN(value) || value <= 0) {
    return 0.5;
  }
  if (value < 0.2) { return 0.2; }
  if (value > 1.0) { return 1.0; }
  return value;
}

export function isAudioKind(kind: string): boolean {
  return kind === Kinds.SONG || kind === Kinds.ALBUM || kind === Kinds.ARTIST;
}

export function isPlayableKind(kind: string): boolean {
  return kind === Kinds.MOVIE || kind === Kinds.EPISODE || kind === Kinds.SONG ||
    kind === Kinds.VIDEO || kind === Kinds.SEASON || kind === Kinds.SERIES;
}

export function kindBadge(kind: string): string {
  if (kind === Kinds.MOVIE || kind === Kinds.VIDEO) { return ''; }
  if (kind === Kinds.SERIES) { return '剧集'; }
  if (kind === Kinds.SEASON) { return '季'; }
  if (kind === Kinds.EPISODE) { return '单集'; }
  if (kind === Kinds.ALBUM) { return '专辑'; }
  if (kind === Kinds.ARTIST) { return '艺人'; }
  if (kind === Kinds.SONG) { return '歌曲'; }
  if (kind === Kinds.LIBRARY) { return '媒体库'; }
  return '';
}

export function formatTime(ms: number): string {
  if (!(ms > 0)) { return '0:00'; }
  const total: number = Math.floor(ms / 1000);
  const h: number = Math.floor(total / 3600);
  const m: number = Math.floor((total % 3600) / 60);
  const s: number = total % 60;
  const ss: string = s < 10 ? '0' + s : '' + s;
  if (h > 0) {
    const mm: string = m < 10 ? '0' + m : '' + m;
    return h + ':' + mm + ':' + ss;
  }
  return m + ':' + ss;
}

export function formatRuntime(ms: number): string {
  if (!(ms > 0)) { return ''; }
  const minutes: number = Math.round(ms / 60000);
  if (minutes < 60) { return minutes + ' 分钟'; }
  const h: number = Math.floor(minutes / 60);
  const m: number = minutes % 60;
  return m === 0 ? h + ' 小时' : h + ' 小时 ' + m + ' 分钟';
}

export function formatBitrate(bps: number): string {
  if (!(bps > 0)) { return ''; }
  if (bps >= 1000000) { return (Math.round(bps / 100000) / 10) + ' Mbps'; }
  return Math.round(bps / 1000) + ' Kbps';
}

export function normalizeBaseUrl(input: string): string {
  let u: string = input.trim();
  if (u.length === 0) { return u; }
  if (!u.startsWith('http://') && !u.startsWith('https://')) {
    u = 'http://' + u;
  }
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  return u;
}

// 飞牛影视地址规范化：去掉首尾空白/引号、全角冒号转半角、缺协议补 http://、只保留
// scheme://host[:port]（Web 地址里的 /v、/v/login 等路径一律丢弃），未写端口时补
// 飞牛影视默认端口（http -> 8005，https -> 8006；登录时还会探测 5666/5667 等端口）。
export function normalizeFnosBaseUrl(input: string): string {
  let raw: string = input.trim();
  while (raw.length > 0 && (raw.startsWith('"') || raw.startsWith("'") || raw.startsWith(' '))) {
    raw = raw.substring(1);
  }
  while (raw.length > 0 && (raw.endsWith('"') || raw.endsWith("'") || raw.endsWith(' '))) {
    raw = raw.substring(0, raw.length - 1);
  }
  raw = raw.split('：').join(':');
  raw = raw.trim();
  if (raw.length === 0) { return raw; }
  let u: string = normalizeBaseUrl(raw);
  const https: boolean = u.startsWith('https://');
  const scheme: string = https ? 'https://' : 'http://';
  let rest: string = https ? u.substring(8) : (u.startsWith('http://') ? u.substring(7) : u);
  const slash: number = rest.indexOf('/');
  if (slash >= 0) { rest = rest.substring(0, slash); }
  if (rest.length === 0) { return u; }
  const hasPort: boolean = rest.startsWith('[')
    ? rest.indexOf(']:') >= 0 : rest.indexOf(':') >= 0;
  if (!hasPort) {
    return scheme + rest + (https ? ':8006' : ':8005');
  }
  return scheme + rest;
}

// Candidate base URLs to probe for fnOS (飞牛影视 /v/api), primary first. 飞牛影视 serves
// its own API on HTTP 8005 (trim-media) and fnOS's web UI on 5666 / 5667 (which proxies /v);
// older beta builds listen on 8000 / 8001. Users may type either port.
export function fnosCandidateBaseUrls(input: string): string[] {
  const out: string[] = [];
  const add = (cand: string): void => {
    if (cand.length > 0 && out.indexOf(cand) < 0) { out.push(cand); }
  };
  const primary: string = normalizeFnosBaseUrl(input);
  if (primary.length === 0) { return out; }
  add(primary);
  const https: boolean = primary.startsWith('https://');
  const rest: string = https ? primary.substring(8) : primary.substring(7);
  const slash: number = rest.indexOf('/');
  const hostPort: string = slash >= 0 ? rest.substring(0, slash) : rest;
  let host: string = hostPort;
  if (hostPort.startsWith('[')) {
    const close: number = hostPort.indexOf(']');
    if (close >= 0) { host = hostPort.substring(0, close + 1); }
  } else if (hostPort.indexOf(':') >= 0) {
    host = hostPort.substring(0, hostPort.lastIndexOf(':'));
  }
  if (host.length === 0) { return out; }
  // 飞牛影视 Jellyfin-compatible API port first, then the same port with the other scheme,
  // then fnOS's web / legacy ports.
  add('http://' + host + ':8005');
  add((https ? 'http://' : 'https://') + hostPort);
  add('http://' + host + ':5666');
  add('https://' + host + ':5667');
  add('http://' + host + ':8000');
  add('http://' + host + ':8001');
  // Default ports behind a reverse proxy.
  add('http://' + host);
  add('https://' + host);
  return out;
}

export function joinUrl(base: string, path: string): string {
  if (path.startsWith('http://') || path.startsWith('https://')) {
    return path;
  }
  const b: string = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
  return path.startsWith('/') ? b + path : b + '/' + path;
}

export function withQuery(url: string, params: Record<string, string>): string {
  const keys: string[] = Object.keys(params);
  const parts: string[] = [];
  for (let i = 0; i < keys.length; i++) {
    const k: string = keys[i];
    parts.push(encodeURIComponent(k) + '=' + encodeURIComponent(params[k]));
  }
  if (parts.length === 0) { return url; }
  return url + (url.indexOf('?') >= 0 ? '&' : '?') + parts.join('&');
}

// ------------------------------------------------------------------ tolerant JSON field readers

export function asRecord(value: Object | null | undefined): Record<string, Object> | null {
  if (value === null || value === undefined) { return null; }
  if (typeof value === 'object' && !Array.isArray(value)) {
    return value as Record<string, Object>;
  }
  return null;
}

export function asArray(value: Object | null | undefined): Object[] {
  if (value !== null && value !== undefined && Array.isArray(value)) {
    return value as Object[];
  }
  return [];
}

export function field(obj: Record<string, Object> | null, key: string): Object | null {
  if (obj === null) { return null; }
  const v: Object | undefined = obj[key];
  if (v === undefined || v === null) { return null; }
  return v;
}

export function strOf(obj: Record<string, Object> | null, key: string, def: string = ''): string {
  const v: Object | null = field(obj, key);
  if (v === null) { return def; }
  if (typeof v === 'string') { return v as string; }
  if (typeof v === 'number') { return `${v as number}`; }
  if (typeof v === 'boolean') { return (v as boolean) ? 'true' : 'false'; }
  return def;
}

export function firstStr(obj: Record<string, Object> | null, keys: string[], def: string = ''): string {
  for (let i = 0; i < keys.length; i++) {
    const v: string = strOf(obj, keys[i], '');
    if (v.length > 0) { return v; }
  }
  return def;
}

export function numOf(obj: Record<string, Object> | null, key: string, def: number = 0): number {
  const v: Object | null = field(obj, key);
  if (v === null) { return def; }
  if (typeof v === 'number') {
    const n: number = v as number;
    return isNaN(n) ? def : n;
  }
  if (typeof v === 'string') {
    const p: number = parseFloat(v as string);
    return isNaN(p) ? def : p;
  }
  return def;
}

export function firstNum(obj: Record<string, Object> | null, keys: string[], def: number = 0): number {
  for (let i = 0; i < keys.length; i++) {
    const v: number = numOf(obj, keys[i], Number.NaN);
    if (!isNaN(v)) { return v; }
  }
  return def;
}

export function boolOf(obj: Record<string, Object> | null, key: string, def: boolean = false): boolean {
  const v: Object | null = field(obj, key);
  if (v === null) { return def; }
  if (typeof v === 'boolean') { return v as boolean; }
  if (typeof v === 'number') { return (v as number) !== 0; }
  if (typeof v === 'string') {
    const s: string = (v as string).toLowerCase();
    return s === 'true' || s === '1';
  }
  return def;
}

export function objOf(obj: Record<string, Object> | null, key: string): Record<string, Object> | null {
  return asRecord(field(obj, key));
}

export function arrOf(obj: Record<string, Object> | null, key: string): Object[] {
  return asArray(field(obj, key));
}

export function cleanText(input: string, maxLen: number = 600): string {
  let s: string = input.split('\r').join(' ').split('\n').join(' ');
  s = s.trim();
  if (s.length > maxLen) {
    s = s.substring(0, maxLen) + '…';
  }
  return s;
}
