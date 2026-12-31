// KgdPlayer main page: navigation shell, library / music / local / sources / settings views,
// detail & add-source overlays, and the video / music playback overlays.

import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { window, display } from '@kit.ArkUI';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  MediaItem, LibraryInfo, HomeFeed, SourceConfig, AppSettings, PlaybackDescriptor, PlaybackReport,
  SourceKindInfo, SOURCE_KIND_LIST, Kinds, Providers, SourceKinds, PlayModes, kindInfo, kindLabel, providerOfKind,
  createDefaultSettings, normalizeSettings, isPlayableKind, kindBadge, formatTime, formatRuntime,
  normalizeBaseUrl, normalizeFnosBaseUrl, withQuery, strOf, firstStr, asRecord, objOf, field,
  playModeLabel, playModeGlyph, nextPlayMode, normalizePlayMode, nextQueueIndex, prevQueueIndex
} from '../model/Types';
import { LyricLine, parseLrc, lyricIndexAt, hasSyncedLyrics } from '../core/Lrc';
import { buildTemplateUrl, stripTrailingSlash } from '../core/TextCodec';
import { AppStore } from '../core/Store';
import { MediaClient } from '../core/Provider';
import { createClient } from '../core/ProviderFactory';
import { SourceRegistry } from '../core/Registry';
import { httpFetch, HttpResult } from '../core/Http';
import { RemoteImage } from '../components/RemoteImage';
import { MediaCard } from '../components/MediaCard';
import { LibraryCard } from '../components/LibraryCard';
import { HomePosterCard } from '../components/HomePosterCard';
import { ResumeCard } from '../components/ResumeCard';
import { PlayerEngine, PlayerCallbacks, PlayRequest, TrackInfo, SPEED_STEPS, SURFACE_UNAVAILABLE_CODE } from '../playback/PlayerEngine';
import { pickLocalFiles, inspectManyLocalFiles } from '../core/LocalMedia';
import { AppLog } from '../core/Log';
import { installLogSink, exportLogsToUserFile, LogExportResult } from '../core/LogExport';
import {
  APP_VERSION_NAME, APP_VERSION_CODE, RELEASE_NOTES, ReleaseNote, versionLabel, shortVersionLabel
} from '../model/ReleaseNotes';
import {
  FloatBarSnapshot, DesktopLyricSnapshot, VideoMiniSnapshot, PersistedWindowState, FloatCommands, FloatModes,
  WindowPoint, createDefaultWindowState, createDefaultVideoMiniSnapshot, barModeFor, wantDesktopLyrics,
  clampFloatOpacity, clampWindowPosition, DEFAULT_FLOAT_OPACITY, FLOAT_OPACITY_MIN, FLOAT_OPACITY_MAX,
  VIDEO_MINI_WINDOW_W, VIDEO_MINI_WINDOW_H, VIDEO_MINI_MIN_W, VIDEO_MINI_MIN_H, VIDEO_MINI_MAX_W, VIDEO_MINI_MAX_H,
  VIDEO_MINI_RADIUS, defaultVideoPosition
} from '../floating/FloatingProtocol';
import { preflightHlsUrl, HlsPreflightResult } from '../core/HlsPreflight';
import { isSelfAuthenticatedUrl } from '../playback/PlaybackAttempts';
import { FloatingHost, FloatHostHooks } from '../floating/FloatingHost';
import { MainWindowHolder } from '../floating/WindowHolder';
import {
  FallbackStages, FallbackTriggers, FallbackActions, FallbackInput, FallbackDecision,
  decideFallback, buildPlaybackFailureMessage, isDecodeRelatedError, fallbackStageLabel
} from '../playback/FallbackPolicy';
import { LocalSoftDecoder, LocalSoftProbe, LocalSoftProvider } from '../playback/LocalSoftDecoder';
import { nativePlayerAvailable, nativePlayerVersion, nativeLoadError, nativeHwProbe } from '../playback/NativePlayer';
import {
  EqBands, EqPreset, EQ_PRESETS, eqPresetIds, eqPresetLabel, eqPresetInfo, eqPresetGains, eqPresetSummary, eqGainText,
  eqActiveGains, eqIsFlat, clampEqDb, normalizeEqPreset, normalizeEqGains, EQ_MIN_DB, EQ_MAX_DB,
  EQ_DEFAULT_PRESET, EQ_DEFAULT_CUSTOM
} from '../core/AudioEq';
import {
  VIDEO_QUALITY_IDS, DEFAULT_VIDEO_QUALITY, normalizeVideoQuality, videoQualityLabel, videoQualityDetail,
  videoQualityInfo, setActiveVideoQuality, VideoQualityInfo, videoQualityMenuIds
} from '../core/PlaybackQuality';
import {
  VIDEO_ASPECT_IDS, DEFAULT_VIDEO_ASPECT, VideoAspects, normalizeVideoAspect, videoAspectLabel,
  videoAspectShortLabel, videoAspectDetail, videoAspectInfo, nextVideoAspect, VideoAspectInfo
} from '../core/VideoAspect';
import {
  DECODE_MODE_IDS, DEFAULT_DECODE_MODE, normalizeDecodeMode, decodeModeLabel, decodeModeDetail
} from '../core/DecodeMode';
import {
  VideoCacheModes, VIDEO_CACHE_MODE_IDS, DEFAULT_VIDEO_CACHE_MODE, DEFAULT_VIDEO_CACHE_LIMIT_MB,
  normalizeVideoCacheMode, normalizeVideoCacheLimitMB, videoCacheModeLabel, videoCacheModeDetail,
  videoCacheLimitLabel, videoCacheUsageLabel, stepVideoCacheLimitMB
} from '../core/VideoCache';
import { videoCacheUsedBytes, clearVideoCache } from '../core/VideoCacheStore';
import { buildPlayInfoLines } from '../core/PlayInfo';
import {
  DEFAULT_MUSIC_CACHE_ENABLED, DEFAULT_MUSIC_CACHE_LIMIT_MB, MIN_MUSIC_CACHE_LIMIT_MB, MAX_MUSIC_CACHE_LIMIT_MB,
  normalizeMusicCacheEnabled, normalizeMusicCacheLimitMB, musicCacheLimitLabel, musicCacheUsageLabel, stepMusicCacheLimitMB
} from '../core/MusicCache';
import { musicCacheUsedBytes, clearMusicCache } from '../core/MusicCacheStore';
import { CastDevice, isCastableUrl } from '../core/LanCast';
import { discoverCastDevices, castPlay, castControl } from '../core/LanCastClient';
import {
  HomeShelf, HOME_WALL_ROTATE_MS, HOME_HERO_ROTATE_MS, HOME_HERO_MAX, HOME_SHELF_MAX_LIBS, HOME_SHELF_LIMIT,
  HOME_LATEST_ROW_MAX, HOME_RESUME_ROW_MAX, PAGE_STEP, MUSIC_PAGE_SIZE, homePool, pickHeroItems, nextWallIndex, shelfRowItems,
  visibleWindow, initialPageVisible, nextPageVisible, moreRemaining, ratingText, pageCount, clampPage, pageSlice, pageOffset
} from '../core/HomeModel';

const BG: string = '#080B14';
const SIDEBAR_BG: string = '#0B1020';
const CARD: string = '#121A2C';
const CARD_2: string = '#1A2440';
const LINE: string = '#222D48';
const TEXT: string = '#F2F5FF';
const MUTED: string = '#8E9AB8';
const DIM: string = '#5F6B8A';
const ACCENT: string = '#6C8CFF';
const ACCENT_2: string = '#9B6CFF';
const CYAN: string = '#5EE6FF';
const PINK: string = '#FF6B9A';
const GOLD: string = '#FFC46B';
const OK: string = '#4ADE80';
const DANGER: string = '#FF7A7A';
const CUSTOM_API_ID: string = '__custom__';
const FLOAT_BAR_W: number = 640;
const FLOAT_BAR_H: number = 84;
const LYRIC_W: number = 620;
const LYRIC_H: number = 118;
const EDGE_PAD: number = 8;

interface NavCrumb {
  title: string;
  item: MediaItem;
}

interface NavEntry {
  key: string;
  label: string;
  glyph: string;
}

const NAV_ENTRIES: NavEntry[] = [
  { key: 'home', label: '首页', glyph: '⌂' },
  { key: 'libraries', label: '影视库', glyph: '▦' },
  { key: 'music', label: '音乐', glyph: '♫' },
  { key: 'local', label: '本地媒体', glyph: '▶' },
  { key: 'sources', label: '媒体源', glyph: '◎' },
  { key: 'settings', label: '设置', glyph: '⚙' }
];

function makeLibraryItem(lib: LibraryInfo, sourceId: string): MediaItem {
  const item: MediaItem = {
    id: lib.id,
    sourceId: sourceId,
    kind: Kinds.LIBRARY,
    title: lib.title,
    subtitle: lib.itemCount !== undefined && lib.itemCount > 0 ? lib.itemCount + ' 项' : '媒体库',
    extra: lib.type,
    poster: '',
    backdrop: ''
  };
  return item;
}

function normalizeProgress(p: number | undefined): number {
  if (p === undefined || !(p > 0)) { return 0; }
  const v: number = p > 1 ? p / 100 : p;
  if (v > 0.985) { return 0; }
  return v;
}

// XComponentController subclass that reports the created surface directly. For a pure
// SURFACE XComponent the component's onLoad callback is not guaranteed to fire on every
// system version, whereas onSurfaceCreated() is the documented surface-creation hook.
// Without this the AVPlayer could wait for a surface forever and video never started.
class VideoSurfaceController extends XComponentController {
  handler: ((surfaceId: string) => void) | null = null;

  onSurfaceCreated(surfaceId: string): void {
    const h: ((surfaceId: string) => void) | null = this.handler;
    if (h !== null && surfaceId !== undefined && surfaceId.length > 0) {
      h(surfaceId);
    }
  }
}

// Reports the real availability of the bundled in-app FFmpeg software decoder to the
// fallback policy (pure logic) for this build. A class is used instead of an object
// literal because ArkTS object literals cannot carry method members.
class NativeSoftProvider implements LocalSoftProvider {
  probe(): LocalSoftProbe {
    if (nativePlayerAvailable()) {
      const ok: LocalSoftProbe = {
        available: true,
        decoder: '应用内 FFmpeg ' + nativePlayerVersion() + ' 软解',
        reason: ''
      };
      return ok;
    }
    const le: string = nativeLoadError();
    const miss: LocalSoftProbe = {
      available: false,
      decoder: '',
      reason: '应用内 FFmpeg 软解模块不可用' + (le.length > 0 ? '：' + le : '')
    };
    return miss;
  }
}

@Entry
@Component
struct Index {
  // ------------------------------------------------------------------ persisted state
  @State settings: AppSettings = createDefaultSettings();
  @State sources: SourceConfig[] = [];
  @State activeSourceId: string = '';
  @State activeSourceName: string = '';
  @State connectionText: string = '未连接';
  @State connected: boolean = false;
  @State connectedIds: string[] = [];
  @State connectingIds: string[] = [];
  @State sourceErrors: Record<string, string> = {};

  // ------------------------------------------------------------------ navigation & feed
  @State nav: string = 'home';
  @State feed: HomeFeed = { resume: [], latest: [], libraries: [] };
  @State feedLoading: boolean = false;
  @State feedError: string = '';
  @State pageTitle: string = '';
  @State pageItems: MediaItem[] = [];
  @State pageLoading: boolean = false;
  @State pageError: string = '';
  @State crumbs: NavCrumb[] = [];
  // How many items of the current browse page are mounted (the rest load in PAGE_STEP batches,
  // so huge lists such as "全部歌曲" / "全部艺人" never mount hundreds of rows at once).
  @State pageVisible: number = PAGE_STEP;
  // Music lists (songs / artists) show MUSIC_PAGE_SIZE rows per page with prev/next paging.
  @State pageIndex: number = 0;

  // ------------------------------------------------------------------ home recommendations
  @State recItems: MediaItem[] = [];
  @State heroIndex: number = 0;
  @State homeShelves: HomeShelf[] = [];
  @State shelfLoading: boolean = false;
  @State wallUrl: string = '';
  @State wallSourceId: string = '';
  @State wallTitle: string = '';

  // ------------------------------------------------------------------ search
  @State searchQuery: string = '';
  @State submittedQuery: string = '';
  @State searchResults: MediaItem[] = [];
  @State searchLoading: boolean = false;
  @State searchError: string = '';

  // ------------------------------------------------------------------ local media
  @State localVideos: MediaItem[] = [];
  @State localAudio: MediaItem[] = [];
  @State localTab: string = 'video';
  @State localBusy: boolean = false;

  // ------------------------------------------------------------------ add / edit source form
  @State formOpen: boolean = false;
  @State formEditingId: string = '';
  @State formKind: string = SourceKinds.EMBY;
  @State formName: string = '';
  @State formUrl: string = '';
  @State formUser: string = '';
  @State formPass: string = '';
  @State formToken: string = '';
  @State formBusy: boolean = false;
  @State formError: string = '';

  // ------------------------------------------------------------------ confirm overlay
  @State confirmOpen: boolean = false;
  @State confirmType: string = '';
  @State confirmId: string = '';
  @State confirmTitle: string = '';
  @State confirmBody: string = '';

  // ------------------------------------------------------------------ detail overlay
  @State detailOpen: boolean = false;
  @State detailItem: MediaItem | null = null;
  @State detailItems: MediaItem[] = [];
  @State detailLoading: boolean = false;

  // ------------------------------------------------------------------ player state
  @State playerOpen: boolean = false;
  @State playingItem: MediaItem | null = null;
  @State playingDesc: PlaybackDescriptor | null = null;
  @State playState: string = 'idle';
  @State posMs: number = 0;
  @State durMs: number = 0;
  @State buffering: number = 100;
  @State videoW: number = 0;
  @State videoH: number = 0;
  @State playbackError: string = '';
  @State tracks: TrackInfo[] = [];
  @State subtitleText: string = '';
  @State showTrackPanel: boolean = false;
  @State showPlaylistPanel: boolean = false;
  @State episodeList: MediaItem[] = [];
  @State playlistLoading: boolean = false;
  @State speedRate: number = 1;
  @State showControls: boolean = true;
  @State showDebug: boolean = false;
  @State sliderValue: number = 0;
  @State sliderDragging: boolean = false;
  @State nowLyrics: LyricLine[] = [];
  @State lyricIndex: number = -1;
  @State lyricsLoading: boolean = false;
  @State lyricsNote: string = '';

  // ------------------------------------------------------------------ mini video window ("小窗口化")
  @State miniMode: boolean = false;
  @State miniTopmost: boolean = true;
  @State miniX: number = 48;
  @State miniY: number = 48;
  @State miniW: number = 480;
  @State miniH: number = 270;
  // True while the desktop-level video mini window (TYPE_FLOAT, independent from this window)
  // is showing the video; the main window is minimized at the same time.
  @State videoMiniFloat: boolean = false;
  // True while the video is playing in a non-topmost desktop mini window: the main window
  // itself is resized to the compact player frame (normal application-window stacking, so
  // clicking any other window brings it to front like a regular app window).
  @State desktopMiniNormal: boolean = false;
  // Fullscreen playback of the main video player (icon button / double click / Enter key).
  @State videoFullscreen: boolean = false;
  // Hover tip key of the video player icon buttons (desktop mouse hover shows a Chinese tip).
  @State hoverKey: string = '';

  // ------------------------------------------------------------------ LAN casting ("视频投放")
  @State showCastPanel: boolean = false;
  @State castDevices: CastDevice[] = [];
  @State castScanning: boolean = false;
  @State castStatus: string = '';
  @State castDeviceName: string = '';

  // ------------------------------------------------------------------ music queue
  @State playQueue: MediaItem[] = [];
  @State queueIndex: number = -1;
  @State playMode: string = PlayModes.SEQUENTIAL;

  // ------------------------------------------------------------------ floating player & desktop lyrics
  @State playerMinimized: boolean = false;
  @State floatX: number = 0;
  @State floatY: number = 0;
  @State floatLocked: boolean = false;
  @State lyricX: number = 0;
  @State lyricY: number = 0;
  @State lyricLocked: boolean = false;
  @State rootW: number = 1280;
  @State rootH: number = 860;
  // True when the system-level TYPE_FLOAT window could not be created, so the in-app
  // overlay fallback is rendered instead.
  @State floatFallbackActive: boolean = false;
  @State lyricFallbackActive: boolean = false;

  // ------------------------------------------------------------------ playback fallback stage & log export
  @State playStage: string = FallbackStages.DIRECT;
  @State logExporting: boolean = false;
  @State logExportStatus: string = '';

  // ------------------------------------------------------------------ settings drafts
  @State setHdr: boolean = true;
  @State setAutoFallback: boolean = true;
  @State setBuffer: number = 20;
  @State setDebug: boolean = true;
  @State setDesktopLyrics: boolean = false;
  @State setFloatOpacity: number = DEFAULT_FLOAT_OPACITY;
  @State setVideoQuality: string = DEFAULT_VIDEO_QUALITY;
  @State showQualityPanel: boolean = false;
  @State setVideoAspect: string = DEFAULT_VIDEO_ASPECT;
  @State showAspectPanel: boolean = false;
  @State setDecodeMode: string = DEFAULT_DECODE_MODE;
  @State setCacheMode: string = DEFAULT_VIDEO_CACHE_MODE;
  @State setCacheLimit: number = DEFAULT_VIDEO_CACHE_LIMIT_MB;
  @State videoCacheUsed: number = 0;
  @State setMusicCacheEnabled: boolean = DEFAULT_MUSIC_CACHE_ENABLED;
  @State setMusicCacheLimit: number = DEFAULT_MUSIC_CACHE_LIMIT_MB;
  @State musicCacheUsed: number = 0;
  @State draftCover: string = '';
  @State draftLyrics: string = '';
  @State draftHeader: string = 'X-API-Key';
  @State draftKey: string = '';
  // Music EQ drafts (5-band peaking EQ applied by the in-app FFmpeg audio pipeline)
  @State setEqEnabled: boolean = false;
  @State setEqPreset: string = EQ_DEFAULT_PRESET;
  @State setEqCustom: number[] = [0, 0, 0, 0, 0];
  @State eqCustomEditing: boolean = false;

  // ------------------------------------------------------------------ non-reactive fields
  private store: AppStore = new AppStore();
  private clients: Map<string, MediaClient> = new Map<string, MediaClient>();
  private preferredSourceId: string = '';
  private engine: PlayerEngine | null = null;
  private xController: VideoSurfaceController = new VideoSurfaceController();
  private lyricScroller: Scroller = new Scroller();
  private serverTried: boolean = false;
  private localSoftTried: boolean = false;
  private pendingStart: boolean = false;
  private startReported: boolean = false;
  private lastReportAt: number = 0;
  private hideToken: number = 0;
  private browseToken: number = 0;
  private searchToken: number = 0;
  private feedToken: number = 0;
  private shelfToken: number = 0;
  private wallIndex: number = -1;
  private wallUrlShown: string = '';
  private heroTimer: number = -1;
  private wallTimer: number = -1;
  private layoutInit: boolean = false;
  private floatDragX: number = 0;
  private floatDragY: number = 0;
  private playlistToken: number = 0;
  private miniDragX: number = 0;
  private miniDragY: number = 0;
  private miniResizeW: number = 480;
  private miniResizeH: number = 270;
  private videoMiniWanted: boolean = false;
  private videoMiniNotified: string = '';
  // Non-topmost desktop mini window (main window resized to the compact player frame).
  private normalMiniToken: number = 0;
  private normalRestoreRect: window.Rect | null = null;
  private normalMiniX: number = 0;
  private normalMiniY: number = 0;
  private normalMiniW: number = 0;
  private normalMiniH: number = 0;
  private normalDragX: number = 0;
  private normalDragY: number = 0;
  private normalResizeW: number = 0;
  private normalResizeH: number = 0;
  // Window geometry captured right before entering fullscreen playback so exiting fullscreen
  // can restore the exact pre-fullscreen size / position: v2.7 implements fullscreen by
  // resizing the floating main window to the screen (decor / system bars hidden) instead of
  // the maximize API, because on this desktop resize() / moveWindowTo() are refused while the
  // window stays in the maximized state after recover() (error 1300002 "window state abnormal").
  private fullscreenRestoreRect: window.Rect | null = null;
  private fullscreenRestoreSeq: number = 0;
  private miniExpandToken: number = 0;
  // Main window geometry captured before it is minimized (desktop mini window / floating bar)
  // so restoring can resize it back explicitly when Window.restore() is not supported.
  private minimizedMainRect: window.Rect | null = null;
  // Token guarded geometry restoration (resize / moveWindowTo verification loops).
  private windowRectToken: number = 0;
  // Emby / Jellyfin server-side transcode: media position (ms) at which the stream returned by
  // the server starts (PlaybackInfo StartTimeTicks). The stream itself starts at 0, so the UI
  // position and duration are offset by this value.
  private transcodeOffsetMs: number = 0;
  private mainSurfaceId: string = '';
  private miniSurfaceId: string = '';
  private miniSurfacePxW: number = 0;
  private miniSurfacePxH: number = 0;
  private castDeviceId: string = '';
  private lyricDragX: number = 0;
  private lyricDragY: number = 0;
  private floatPlaced: boolean = false;
  private lyricPlaced: boolean = false;
  private floating: FloatingHost = new FloatingHost();
  private floatHostReady: boolean = false;
  private windowState: PersistedWindowState = createDefaultWindowState();
  private surfaceRetryCount: number = 0;
  private attachedSurfaceId: string = '';
  private videoSurfacePxW: number = 0;
  private videoSurfacePxH: number = 0;
  private floatCmdBusy: boolean = false;
  private keepAliveOn: boolean = false;
  private keepAliveBusy: boolean = false;
  private mainWinHandler: ((event: window.WindowEventType) => void) | null = null;
  // True after the main window was minimized by the player's "最小化" action so that only
  // the system floating bar stays visible; cleared when the main window is restored.
  private mainWindowMinimized: boolean = false;
  private mainMinToken: number = 0;
  private syncRunning: boolean = false;
  private syncAgain: boolean = false;
  private floatFallbackNotified: string = '';
  private lyricFallbackNotified: string = '';
  private appDisappearing: boolean = false;
  // App cache dir (context.cacheDir), used by the native decoder for disk video cache files.
  private cacheDir: string = '';

  aboutToAppear(): void {
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    installLogSink();
    this.store.init(ctx);
    this.cacheDir = ctx.cacheDir === undefined ? '' : ctx.cacheDir;
    this.settings = this.store.loadSettings();
    this.sources = this.store.loadSources();
    this.localVideos = this.store.loadLocal('local_videos');
    this.localAudio = this.store.loadLocal('local_audio');
    this.preferredSourceId = this.store.loadActiveSourceId();
    this.loadSettingsDrafts();
    // Register the in-app FFmpeg software decoder capability so the fallback chain and the
    // UI report the real availability of libkgdplayer_native.so for this build.
    LocalSoftDecoder.register(new NativeSoftProvider());
    setActiveVideoQuality(this.settings.videoQuality);
    this.xController.handler = (surfaceId: string): void => {
      this.onSurfaceReady(surfaceId);
    };
    this.playMode = normalizePlayMode(this.settings.playMode);
    this.applyCustomHeaders();
    this.windowState = this.store.loadWindowState();
    this.floatLocked = this.windowState.barLocked;
    this.lyricLocked = this.windowState.lyricLocked;
    AppLog.info('UI', 'KgdPlayer ' + APP_VERSION_NAME + '（' + APP_VERSION_CODE + '）启动：已配置 ' + this.sources.length +
      ' 个媒体源，本机软解 ' + (LocalSoftDecoder.isAvailable() ? '可用（' + LocalSoftDecoder.probe().decoder + '）' :
        '不可用（' + LocalSoftDecoder.reason() + '）') +
      '，解码器选择 ' + decodeModeLabel(this.settings.decodeMode) +
      '，视频缓存 ' + videoCacheModeLabel(this.settings.videoCacheMode) +
      (this.settings.videoCacheMode === VideoCacheModes.DISK ? '（上限 ' + videoCacheLimitLabel(this.settings.videoCacheLimitMB) + '）' : '') +
      '，音乐 EQ ' + eqPresetSummary(this.settings.eqEnabled, this.settings.eqPreset, this.settings.eqCustom));
    this.initFloatingWindows(ctx);
    const callbacks: PlayerCallbacks = {
      onStateChange: (state: string) => {
        this.onEngineState(state);
      },
      onProgress: (positionMs: number, durationMs: number, buffer: number) => {
        this.onEngineProgress(positionMs, durationMs, buffer);
      },
      onTracks: (list: TrackInfo[]) => {
        this.tracks = list;
      },
      onVideoSize: (width: number, height: number) => {
        this.videoW = width;
        this.videoH = height;
      },
      onError: (code: number, message: string) => {
        this.onEngineError(code, message);
      }
    };
    this.engine = new PlayerEngine(callbacks);
    this.engine.configure(this.settings.preferHdr, this.settings.bufferSeconds);
    this.engine.configureEq(this.settings.eqEnabled, this.settings.eqPreset, this.settings.eqCustom);
    this.engine.configureAspect(this.settings.videoAspect);
    this.engine.configureDecodeMode(this.settings.decodeMode);
    this.engine.configureCache(this.settings.videoCacheMode, this.settings.videoCacheLimitMB, this.cacheDir);
    AppLog.info('Decode', '视频解码策略：' + decodeModeLabel(this.settings.decodeMode) +
      '（服务端转码 HLS 优先系统 AVPlayer，直连/本地优先 AVCodec 同步+异步多候选与 FFmpeg 软解，失败自动互换）；' +
      nativeHwProbe() + '；默认画面比例=' + videoAspectLabel(this.settings.videoAspect));
    if (this.sources.length > 0) {
      // Start every configured source at once; each connection is independent, so a
      // failed source never cancels the others. Connected sources stay connected and
      // their home feeds are aggregated.
      this.bootstrapSources();
    } else {
      this.connectionText = '未连接';
      this.nav = 'home';
    }
    this.startHomeTimers();
  }

  private bootstrapSources(): void {
    // Start every saved source at once; each connection is independent, so a slow or
    // failing server never blocks or disconnects the other sources.
    const list: SourceConfig[] = this.sources.slice();
    const jobs: Promise<void>[] = [];
    for (let i = 0; i < list.length; i++) {
      jobs.push(this.connectSource(list[i], false, true));
    }
    Promise.all(jobs).then(() => {
      this.syncConnectionSummary();
    }).catch(() => {
      this.syncConnectionSummary();
    });
  }

  aboutToDisappear(): void {
    this.appDisappearing = true;
    this.stopHomeTimers();
    this.stopPlaybackKeepAlive();
    this.reportPlayback(true, false, false, false);
    this.persistWindowState();
    const mw: window.Window | null = this.mainWindow();
    const handler: ((event: window.WindowEventType) => void) | null = this.mainWinHandler;
    if (mw !== null && handler !== null) {
      try {
        mw.off('windowEvent', handler);
      } catch (e) {
        // ignore
      }
    }
    this.mainWinHandler = null;
    this.floatHostReady = false;
    this.floating.dispose();
    this.xController.handler = null;
    const e: PlayerEngine | null = this.engine;
    if (e !== null) {
      e.release();
    }
    AppLog.info('UI', 'KgdPlayer 主页面退出');
  }

  // ------------------------------------------------------------------ helpers

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message, duration: 2000 });
    } catch (e) {
      // ignore
    }
  }

  private applyCustomHeaders(): void {
    const h: Record<string, string> = {};
    const name: string = this.settings.customApiHeader.trim();
    if (name.length > 0 && this.settings.customApiKey.length > 0) {
      h[name] = this.settings.customApiKey;
    }
    SourceRegistry.set(CUSTOM_API_ID, h);
  }

  private persistSources(): void {
    this.store.saveSources(this.sources);
  }

  private templateValues(item: MediaItem): Record<string, string> {
    const sub: string = item.subtitle === undefined ? '' : item.subtitle;
    let artist: string = sub;
    const sep: number = sub.indexOf(' · ');
    if (sep >= 0) { artist = sub.substring(0, sep); }
    const values: Record<string, string> = {
      'title': item.title,
      'artist': artist,
      'album': '',
      'id': item.id
    };
    return values;
  }

  private artUrlFor(item: MediaItem): string {
    const tpl: string = this.settings.coverTemplate.trim();
    if (tpl.length > 0) {
      return buildTemplateUrl(tpl, this.templateValues(item));
    }
    return item.poster === undefined ? '' : item.poster;
  }

  private artSourceFor(item: MediaItem): string {
    const tpl: string = this.settings.coverTemplate.trim();
    if (tpl.length > 0) { return CUSTOM_API_ID; }
    return item.sourceId;
  }

  private backdropFor(item: MediaItem): string {
    const b: string = item.backdrop === undefined ? '' : item.backdrop;
    if (b.length > 0) { return b; }
    return this.artUrlFor(item);
  }

  private backdropSourceFor(item: MediaItem): string {
    const b: string = item.backdrop === undefined ? '' : item.backdrop;
    if (b.length > 0) { return item.sourceId; }
    return this.artSourceFor(item);
  }

  private resumePosition(item: MediaItem): number {
    const p: number = normalizeProgress(item.progress);
    const d: number = item.durationMs === undefined ? 0 : item.durationMs;
    if (p > 0 && d > 0) { return Math.floor(d * p); }
    return 0;
  }

  private engineIsAudio(): boolean {
    const d: PlaybackDescriptor | null = this.playingDesc;
    return d !== null && d.isAudio;
  }

  private playPauseLabel(): string {
    if (this.playState === 'playing') { return '暂停'; }
    if (this.playState === 'completed') { return '重播'; }
    if (this.playState === 'preparing' || this.playState === 'ready') { return '加载中'; }
    return '播放';
  }

  private errText(e: Object): string {
    const err: Error = e as Error;
    if (err.message !== undefined && err.message.length > 0) { return err.message; }
    return '操作失败，请稍后重试';
  }

  private activeConfig(): SourceConfig | null {
    return this.sourceById(this.activeSourceId);
  }

  private sourceById(id: string): SourceConfig | null {
    for (let i = 0; i < this.sources.length; i++) {
      if (this.sources[i].id === id) { return this.sources[i]; }
    }
    return null;
  }

  private clientForSource(sourceId: string): MediaClient | null {
    const c: MediaClient | undefined = this.clients.get(sourceId);
    return c === undefined ? null : c;
  }

  private isSourceConnected(id: string): boolean {
    return this.connectedIds.indexOf(id) >= 0;
  }

  private isSourceConnecting(id: string): boolean {
    return this.connectingIds.indexOf(id) >= 0;
  }

  private sourceNameOf(sourceId: string): string {
    if (sourceId === 'local') { return '本地媒体'; }
    const cfg: SourceConfig | null = this.sourceById(sourceId);
    return cfg === null ? '媒体源' : cfg.name;
  }

  private sourceKindOf(sourceId: string): string {
    const cfg: SourceConfig | null = this.sourceById(sourceId);
    return cfg === null ? SourceKinds.EMBY : cfg.kind;
  }

  private appendUnique(list: string[], id: string): string[] {
    const out: string[] = list.slice();
    if (out.indexOf(id) < 0) { out.push(id); }
    return out;
  }

  private withoutId(list: string[], id: string): string[] {
    const out: string[] = [];
    for (let i = 0; i < list.length; i++) {
      if (list[i] !== id) { out.push(list[i]); }
    }
    return out;
  }

  private setSourceError(id: string, message: string): void {
    const next: Record<string, string> = {};
    const keys: string[] = Object.keys(this.sourceErrors);
    for (let i = 0; i < keys.length; i++) {
      const k: string = keys[i];
      if (k === id) { continue; }
      next[k] = this.sourceErrors[k];
    }
    if (message.length > 0) {
      next[id] = message;
    }
    this.sourceErrors = next;
  }

  private sourceErrorText(id: string): string {
    const v: string | undefined = this.sourceErrors[id];
    return v === undefined ? '' : v;
  }

  private sourceErrorSummary(): string {
    const parts: string[] = [];
    for (let i = 0; i < this.sources.length; i++) {
      const err: string = this.sourceErrorText(this.sources[i].id);
      if (err.length > 0) { parts.push(this.sources[i].name + '：' + err); }
    }
    return parts.join('；');
  }

  private connectedKindSummary(): string {
    const labels: string[] = [];
    for (let i = 0; i < this.connectedIds.length; i++) {
      const cfg: SourceConfig | null = this.sourceById(this.connectedIds[i]);
      if (cfg === null) { continue; }
      const label: string = kindLabel(cfg.kind);
      if (labels.indexOf(label) < 0) { labels.push(label); }
    }
    return labels.join(' · ');
  }

  private connectedNames(): string {
    const names: string[] = [];
    for (let i = 0; i < this.connectedIds.length; i++) {
      const cfg: SourceConfig | null = this.sourceById(this.connectedIds[i]);
      if (cfg !== null) { names.push(cfg.name); }
    }
    return names.join('、');
  }

  private syncConnectionSummary(): void {
    const conn: string[] = this.connectedIds;
    const busy: string[] = this.connectingIds;
    this.connected = conn.length > 0;
    if (conn.length === 0) {
      this.activeSourceId = '';
      this.activeSourceName = '';
      this.connectionText = busy.length > 0 ? '连接中…' : '未连接';
      return;
    }
    let primaryId: string = conn[0];
    if (this.preferredSourceId.length > 0 && conn.indexOf(this.preferredSourceId) >= 0) {
      primaryId = this.preferredSourceId;
    }
    const primary: SourceConfig | null = this.sourceById(primaryId);
    this.activeSourceId = primaryId;
    this.activeSourceName = primary === null ? '媒体源' : primary.name;
    this.connectionText = busy.length > 0 ? '已连接 ' + conn.length + ' 个源 · 连接中…' : '已连接 ' + conn.length + ' 个源';
  }

  private replaceSource(cfg: SourceConfig): void {
    const next: SourceConfig[] = [];
    let found: boolean = false;
    for (let i = 0; i < this.sources.length; i++) {
      if (this.sources[i].id === cfg.id) {
        next.push(cfg);
        found = true;
      } else {
        next.push(this.sources[i]);
      }
    }
    if (!found) { next.push(cfg); }
    this.sources = next;
    this.persistSources();
  }

  private appendItems(target: MediaItem[], items: MediaItem[], cap: number): void {
    for (let i = 0; i < items.length && target.length < cap; i++) {
      target.push(items[i]);
    }
  }

  private appendLibraries(target: LibraryInfo[], libs: LibraryInfo[], sourceId: string, sourceName: string): void {
    for (let i = 0; i < libs.length; i++) {
      const lib: LibraryInfo = libs[i];
      if (lib.sourceId === undefined || lib.sourceId.length === 0) { lib.sourceId = sourceId; }
      if (lib.sourceName === undefined || lib.sourceName.length === 0) { lib.sourceName = sourceName; }
      target.push(lib);
    }
  }

  // Connect one source without disconnecting the others. Existing connections stay alive;
  // the home feed is rebuilt from every connected source after this succeeds.
  private async connectSource(cfg: SourceConfig, force: boolean, silent: boolean = false,
    preloaded: MediaClient | null = null): Promise<void> {
    if (this.isSourceConnecting(cfg.id)) { return; }
    this.setSourceError(cfg.id, '');
    this.connectingIds = this.appendUnique(this.connectingIds, cfg.id);
    this.syncConnectionSummary();
    let c: MediaClient;
    let updated: SourceConfig;
    try {
      if (preloaded !== null) {
        c = preloaded;
      } else {
        c = createClient(cfg);
        await c.login(force);
      }
      updated = c.source;
      AppLog.info('Provider', '媒体源连接成功：' + updated.kind + ' · ' + updated.name + ' @ ' + updated.url);
      this.clients.set(updated.id, c);
      this.replaceSource(updated);
      const wasFirst: boolean = this.connectedIds.length === 0;
      this.connectedIds = this.appendUnique(this.connectedIds, updated.id);
      if (!silent) {
        this.preferredSourceId = updated.id;
        this.store.saveActiveSourceId(updated.id);
      }
      this.setSourceError(updated.id, '');
      this.syncConnectionSummary();
      if (!silent) { this.toast('已连接：' + updated.name); }
      if (wasFirst) {
        this.crumbs = [];
        this.nav = 'home';
      }
    } catch (e) {
      const message: string = this.errText(e as Object);
      AppLog.warn('Provider', '媒体源连接失败：' + cfg.kind + ' · ' + cfg.name + ' @ ' + cfg.url + '：' + message);
      this.setSourceError(cfg.id, message);
      if (!this.isSourceConnected(cfg.id)) {
        this.feedError = message;
      }
      if (!silent) { this.toast('连接失败：' + message); }
    } finally {
      this.connectingIds = this.withoutId(this.connectingIds, cfg.id);
      this.syncConnectionSummary();
    }
    if (this.isSourceConnected(cfg.id)) {
      await this.loadFeed();
    }
  }

  private async connectSequential(list: SourceConfig[]): Promise<void> {
    for (let i = 0; i < list.length; i++) {
      await this.connectSource(list[i], false, false);
    }
  }

  private reconnectAll(): void {
    this.connectSequential(this.sources.slice());
  }

  private emptyFeed(): HomeFeed {
    const f: HomeFeed = { resume: [], latest: [], libraries: [] };
    return f;
  }

  // Aggregate the home feeds of every currently connected source. One failing source
  // never hides the content of the other sources.
  private async loadFeed(): Promise<void> {
    const ids: string[] = this.connectedIds.slice();
    if (ids.length === 0) {
      this.feedToken++;
      this.feed = this.emptyFeed();
      this.feedError = '';
      this.feedLoading = false;
      this.shelfToken++;
      this.homeShelves = [];
      this.recItems = [];
      this.heroIndex = 0;
      this.wallUrl = '';
      this.wallSourceId = '';
      this.wallTitle = '';
      this.wallIndex = -1;
      this.wallUrlShown = '';
      return;
    }
    this.feedToken++;
    const token: number = this.feedToken;
    this.feedLoading = true;
    const resume: MediaItem[] = [];
    const latest: MediaItem[] = [];
    const libraries: LibraryInfo[] = [];
    const errors: string[] = [];
    for (let i = 0; i < ids.length; i++) {
      const id: string = ids[i];
      const c: MediaClient | null = this.clientForSource(id);
      const cfg: SourceConfig | null = this.sourceById(id);
      const name: string = cfg === null ? id : cfg.name;
      if (c === null) { continue; }
      try {
        const f: HomeFeed = await c.home();
        this.appendItems(resume, f.resume, 30);
        this.appendItems(latest, f.latest, 60);
        this.appendLibraries(libraries, f.libraries, id, name);
      } catch (e) {
        errors.push(name + '：' + this.errText(e as Object));
        try {
          const libs: LibraryInfo[] = await c.libraries();
          this.appendLibraries(libraries, libs, id, name);
        } catch (e2) {
          // no libraries from this source either
        }
      }
    }
    if (token !== this.feedToken) { return; }
    this.feed = { resume: resume, latest: latest, libraries: libraries };
    this.feedError = errors.join('；');
    this.feedLoading = false;
    AppLog.info('Home', '首页聚合完成：继续观看 ' + resume.length + ' 项，最近更新 ' + latest.length + ' 项，媒体库 ' +
      libraries.length + ' 个');
    this.rebuildHomePicks();
    this.loadHomeShelves();
  }

  // ------------------------------------------------------------------ home picks / shelves / wall

  private startHomeTimers(): void {
    this.stopHomeTimers();
    this.heroTimer = setInterval(() => {
      const showingHome: boolean = this.nav === 'home' || (this.nav === 'libraries' && this.crumbs.length === 0);
      if (!showingHome || this.recItems.length < 2) { return; }
      this.heroIndex = (this.heroIndex + 1) % this.recItems.length;
    }, HOME_HERO_ROTATE_MS);
    this.wallTimer = setInterval(() => {
      this.rotateWall(true);
    }, HOME_WALL_ROTATE_MS);
  }

  private stopHomeTimers(): void {
    if (this.heroTimer >= 0) {
      clearInterval(this.heroTimer);
      this.heroTimer = -1;
    }
    if (this.wallTimer >= 0) {
      clearInterval(this.wallTimer);
      this.wallTimer = -1;
    }
  }

  private rebuildHomePicks(): void {
    const pool: MediaItem[] = homePool(this.homeShelves, this.videoLatest(), this.videoResume());
    const rec: MediaItem[] = pickHeroItems(pool, HOME_HERO_MAX);
    this.recItems = rec;
    if (this.heroIndex >= rec.length) { this.heroIndex = 0; }
    if (this.wallUrl.length === 0) {
      this.rotateWall(false);
    }
  }

  // First fill or 30-minute rotation of the home background wall: pick a random video item
  // from any library (shelf / resume / latest pool) and use its backdrop (or poster) as the
  // full-page background. Never repeats the exact same artwork twice in a row when possible.
  private rotateWall(force: boolean): void {
    if (!force && this.wallUrl.length > 0) { return; }
    const pool: MediaItem[] = homePool(this.homeShelves, this.videoLatest(), this.videoResume());
    if (pool.length === 0) { return; }
    const start: number = nextWallIndex(pool.length, this.wallIndex, Math.random());
    if (start < 0) { return; }
    let picked: number = -1;
    for (let off = 0; off < pool.length; off++) {
      const idx: number = (start + off) % pool.length;
      const url: string = this.backdropFor(pool[idx]);
      if (url.length === 0) { continue; }
      if (this.wallUrlShown.length > 0 && url === this.wallUrlShown && pool.length > 1 && off < pool.length - 1) {
        continue;
      }
      picked = idx;
      break;
    }
    if (picked < 0) {
      for (let i = 0; i < pool.length; i++) {
        if (this.backdropFor(pool[i]).length > 0) {
          picked = i;
          break;
        }
      }
    }
    if (picked < 0) { return; }
    const item: MediaItem = pool[picked];
    const url: string = this.backdropFor(item);
    this.wallIndex = picked;
    this.wallUrl = url;
    this.wallSourceId = this.backdropSourceFor(item);
    this.wallTitle = item.title;
    this.wallUrlShown = url;
    AppLog.info('Home', '背景墙切换：' + item.title + '（' + this.sourceNameOf(item.sourceId) + '，' +
      (picked + 1) + '/' + pool.length + '）');
  }

  // Load a small newest-first preview for each video library (capped), one request per library.
  private async loadHomeShelves(): Promise<void> {
    const libs: LibraryInfo[] = this.videoLibraries().slice(0, HOME_SHELF_MAX_LIBS);
    this.shelfToken++;
    const token: number = this.shelfToken;
    if (libs.length === 0) {
      this.homeShelves = [];
      this.shelfLoading = false;
      this.rebuildHomePicks();
      return;
    }
    this.shelfLoading = true;
    const shelves: HomeShelf[] = [];
    let total: number = 0;
    for (let i = 0; i < libs.length; i++) {
      const lib: LibraryInfo = libs[i];
      const sid: string = lib.sourceId === undefined ? '' : lib.sourceId;
      const c: MediaClient | null = this.clientForSource(sid);
      if (c === null) { continue; }
      try {
        const items: MediaItem[] = await c.preview(lib, HOME_SHELF_LIMIT);
        const row: MediaItem[] = shelfRowItems(items, HOME_SHELF_LIMIT);
        if (row.length > 0) {
          const shelf: HomeShelf = { library: lib, items: row };
          shelves.push(shelf);
          total += row.length;
        }
      } catch (e) {
        AppLog.warn('Home', '加载「' + lib.title + '」预览失败：' + this.errText(e as Object));
      }
    }
    if (token !== this.shelfToken) { return; }
    this.homeShelves = shelves;
    this.shelfLoading = false;
    this.rebuildHomePicks();
    AppLog.info('Home', '首页分类推荐：' + shelves.length + ' 个媒体库，' + total + ' 个条目');
  }

  private refreshCurrent(): void {
    if (this.nav === 'home') {
      if (this.connected) { this.loadFeed(); }
    } else if (this.nav === 'search') {
      this.doSearch();
    } else if (this.nav === 'libraries' || this.nav === 'music') {
      if (this.crumbs.length > 0) {
        const top: NavCrumb = this.crumbs[this.crumbs.length - 1];
        if (top.item.id === '__all_songs__') {
          this.openAllSongs();
        } else {
          this.loadItemPage(top.item, top.title, false);
        }
      } else {
        this.loadFeed();
      }
    } else if (this.nav === 'sources' && this.connected) {
      this.loadFeed();
    }
  }

  private goNav(target: string): void {
    if (target === 'home') {
      this.nav = 'home';
      this.crumbs = [];
      if (this.connected && this.feed.libraries.length === 0 && !this.feedLoading) {
        this.loadFeed();
      }
    } else if (target === 'libraries') {
      this.nav = 'libraries';
      this.crumbs = [];
      this.pageItems = [];
      if (this.connected && this.feed.libraries.length === 0 && !this.feedLoading) {
        this.loadFeed();
      }
    } else if (target === 'music') {
      this.nav = 'music';
      this.crumbs = [];
      this.pageItems = [];
      if (this.connected && this.feed.libraries.length === 0 && !this.feedLoading) {
        this.loadFeed();
      }
    } else {
      this.nav = target;
      this.crumbs = [];
    }
  }

  private async loadItemPage(item: MediaItem, title: string, push: boolean): Promise<void> {
    const c: MediaClient | null = this.clientForSource(item.sourceId);
    if (c === null) {
      this.toast('该条目的媒体源尚未连接，请到「媒体源」重新连接');
      this.pageError = '该条目的媒体源尚未连接或连接已失效。';
      this.pageItems = [];
      return;
    }
    this.browseToken++;
    const token: number = this.browseToken;
    if (push) {
      this.crumbs = this.crumbs.concat([{ title: title.length > 0 ? title : item.title, item: item }]);
    }
    this.pageTitle = title.length > 0 ? title : item.title;
    this.pageItems = [];
    this.pageError = '';
    this.pageLoading = true;
    this.pageVisible = PAGE_STEP;
    this.pageIndex = 0;
    try {
      const items: MediaItem[] = await c.children(item);
      if (token === this.browseToken) {
        this.pageItems = items;
        this.pageVisible = initialPageVisible(items.length);
        this.pageIndex = 0;
        AppLog.info('Browse', '打开「' + this.pageTitle + '」：' + items.length + ' 项');
        this.fillVisibleArtistCovers(token);
      }
    } catch (e) {
      if (token === this.browseToken) {
        this.pageError = this.errText(e as Object);
      }
    }
    if (token === this.browseToken) {
      this.pageLoading = false;
    }
  }

  private visiblePageItems(): MediaItem[] {
    // Music song / artist lists: 20 rows per page, switched with prev/next pager controls.
    if (this.pageUsesPager()) {
      return pageSlice(this.pageItems, this.pageIndex, MUSIC_PAGE_SIZE);
    }
    return visibleWindow(this.pageItems, this.pageVisible);
  }

  private morePageItems(): number {
    if (this.pageUsesPager()) { return 0; }
    return moreRemaining(this.pageItems.length, this.pageVisible);
  }

  private loadMorePageItems(): void {
    if (this.pageVisible >= this.pageItems.length) { return; }
    this.pageVisible = nextPageVisible(this.pageVisible, this.pageItems.length);
    AppLog.info('Browse', '分页加载：显示 ' + this.pageVisible + '/' + this.pageItems.length + ' 项');
  }

  private pagerPageCount(): number {
    return pageCount(this.pageItems.length, MUSIC_PAGE_SIZE);
  }

  private pagerSafeIndex(): number {
    return clampPage(this.pageIndex, this.pageItems.length, MUSIC_PAGE_SIZE);
  }

  private pagerOffset(): number {
    return pageOffset(this.pageIndex, this.pageItems.length, MUSIC_PAGE_SIZE);
  }

  private pagerGo(index: number): void {
    const next: number = clampPage(index, this.pageItems.length, MUSIC_PAGE_SIZE);
    if (next === this.pagerSafeIndex()) { return; }
    this.pageIndex = next;
    AppLog.info('Music', '翻页：第 ' + (next + 1) + '/' + this.pagerPageCount() + ' 页（' +
      (next * MUSIC_PAGE_SIZE + 1) + '–' + Math.min((next + 1) * MUSIC_PAGE_SIZE, this.pageItems.length) +
      ' / ' + this.pageItems.length + '）');
    this.fillVisibleArtistCovers(this.browseToken);
  }

  private artistNeedsCover(items: MediaItem[]): boolean {
    for (let i = 0; i < items.length; i++) {
      const it: MediaItem = items[i];
      if (it.kind === Kinds.ARTIST && (it.poster === undefined || it.poster.length === 0)) { return true; }
    }
    return false;
  }

  // Resolve fallback covers only for the artists currently on screen (<= 20 per page), so
  // servers with hundreds of image-less artists never get a burst of getArtist lookups.
  private async fillArtistCovers(items: MediaItem[]): Promise<MediaItem[]> {
    const out: MediaItem[] = items.slice();
    const seen: string[] = [];
    for (let i = 0; i < out.length; i++) {
      const it: MediaItem = out[i];
      if (it.kind !== Kinds.ARTIST || (it.poster !== undefined && it.poster.length > 0)) { continue; }
      if (seen.indexOf(it.sourceId) >= 0) { continue; }
      seen.push(it.sourceId);
      const c: MediaClient | null = this.clientForSource(it.sourceId);
      if (c === null) { continue; }
      const subset: MediaItem[] = [];
      for (let j = 0; j < out.length; j++) {
        const x: MediaItem = out[j];
        if (x.sourceId === it.sourceId && x.kind === Kinds.ARTIST &&
          (x.poster === undefined || x.poster.length === 0)) {
          subset.push(x);
        }
      }
      try {
        const res: MediaItem[] = await c.fillArtistCovers(subset);
        for (let k = 0; k < res.length && k < subset.length; k++) {
          for (let j = 0; j < out.length; j++) {
            if (out[j].sourceId === subset[k].sourceId && out[j].id === subset[k].id) {
              out[j] = res[k];
              break;
            }
          }
        }
      } catch (e) {
        // Keep the fallback letter when the cover lookup fails.
      }
    }
    return out;
  }

  private async fillVisibleArtistCovers(token: number): Promise<void> {
    if (!this.pageIsArtistList()) { return; }
    const shown: MediaItem[] = this.visiblePageItems();
    if (!this.artistNeedsCover(shown)) { return; }
    const pageNo: number = this.pagerSafeIndex() + 1;
    const filled: MediaItem[] = await this.fillArtistCovers(shown);
    if (token !== this.browseToken) { return; }
    let added: number = 0;
    const next: MediaItem[] = this.pageItems.slice();
    for (let i = 0; i < filled.length && i < shown.length; i++) {
      const fit: MediaItem = filled[i];
      const sit: MediaItem = shown[i];
      const after: string = fit.poster === undefined ? '' : fit.poster;
      const before: string = sit.poster === undefined ? '' : sit.poster;
      if (after.length === 0 || before.length > 0) { continue; }
      for (let j = 0; j < next.length; j++) {
        if (next[j].sourceId === fit.sourceId && next[j].id === fit.id) {
          next[j] = fit;
          added++;
          break;
        }
      }
    }
    if (added > 0) {
      this.pageItems = next;
      AppLog.info('Music', '艺人封面补齐：第 ' + pageNo + ' 页 ' + added + ' 项（专辑封面回退）');
    }
  }

  private openLibrary(lib: LibraryInfo): void {
    let sid: string = lib.sourceId === undefined ? '' : lib.sourceId;
    if (sid.length === 0) { sid = this.activeSourceId; }
    const item: MediaItem = makeLibraryItem(lib, sid);
    this.crumbs = [];
    const musicMode: boolean = this.nav === 'music' || lib.type === 'music';
    this.nav = musicMode ? 'music' : 'libraries';
    this.loadItemPage(item, lib.title, true);
  }

  // "全部歌曲" aggregates every connected source that can enumerate audio tracks.
  private async openAllSongs(): Promise<void> {
    const ids: string[] = this.connectedIds.slice();
    this.nav = 'music';
    const pseudo: MediaItem = {
      id: '__all_songs__', sourceId: ids.length > 0 ? ids[0] : '', kind: Kinds.LIBRARY,
      title: '全部歌曲', subtitle: '聚合全部已连接音乐源', extra: 'music'
    };
    this.crumbs = [{ title: '全部歌曲', item: pseudo }];
    this.pageTitle = '全部歌曲';
    this.pageItems = [];
    this.pageError = '';
    this.pageLoading = true;
    this.pageVisible = PAGE_STEP;
    this.pageIndex = 0;
    this.browseToken++;
    const token: number = this.browseToken;
    const out: MediaItem[] = [];
    const errors: string[] = [];
    AppLog.info('Music', '全部歌曲：开始从 ' + ids.length + ' 个源加载');
    for (let i = 0; i < ids.length; i++) {
      const c: MediaClient | null = this.clientForSource(ids[i]);
      if (c === null) { continue; }
      try {
        const songs: MediaItem[] = await c.allSongs();
        for (let j = 0; j < songs.length; j++) {
          if (songs[j].kind === Kinds.SONG) { out.push(songs[j]); }
        }
      } catch (e) {
        errors.push(this.sourceNameOf(ids[i]) + '：' + this.errText(e as Object));
      }
    }
    if (token !== this.browseToken) { return; }
    this.pageItems = out;
    this.pageVisible = initialPageVisible(out.length);
    this.pageIndex = 0;
    this.pageError = out.length === 0 && errors.length > 0 ? errors.join('；') : '';
    this.pageLoading = false;
    AppLog.info('Music', '全部歌曲：共 ' + out.length + ' 首，每页 ' + MUSIC_PAGE_SIZE + ' 首（' +
      (errors.length > 0 ? errors.length + ' 个源失败' : '全部来源成功') + '）');
  }

  private onCrumb(index: number): void {
    if (index < 0 || index >= this.crumbs.length) { return; }
    const target: NavCrumb = this.crumbs[index];
    const next: NavCrumb[] = [];
    for (let i = 0; i <= index; i++) { next.push(this.crumbs[i]); }
    this.crumbs = next;
    if (target.item.id === '__all_songs__') {
      this.openAllSongs();
      return;
    }
    if (index === 0) {
      this.pageTitle = target.title;
    }
    this.loadItemPage(target.item, target.title, false);
  }

  private onCrumbBack(): void {
    if (this.crumbs.length > 1) {
      this.onCrumb(this.crumbs.length - 2);
    } else {
      this.crumbs = [];
      this.pageItems = [];
    }
  }

  private onItemTap(item: MediaItem): void {
    const k: string = item.kind;
    if (k === Kinds.LIBRARY || k === Kinds.SERIES || k === Kinds.SEASON || k === Kinds.ALBUM || k === Kinds.ARTIST) {
      const browseNav: string = (k === Kinds.ALBUM || k === Kinds.ARTIST) ? 'music' : this.nav;
      if (browseNav === 'music') { this.nav = 'music'; } else if (this.nav !== 'libraries') { this.nav = 'libraries'; }
      this.loadItemPage(item, item.title, true);
      return;
    }
    if (k === Kinds.SONG) {
      let ctx: MediaItem[] = [item];
      if (this.nav === 'search' && this.searchResults.length > 0) {
        ctx = this.searchResults;
      } else if (this.crumbs.length > 0 && this.pageItems.length > 0) {
        ctx = this.pageItems;
      }
      this.playSongFromItems(item, ctx);
      return;
    }
    if (isPlayableKind(k)) {
      this.openDetail(item);
    }
  }

  private openDetail(item: MediaItem): void {
    this.detailItem = item;
    this.detailItems = [];
    this.detailLoading = false;
    this.detailOpen = true;
  }

  private closeDetail(): void {
    this.detailOpen = false;
    this.detailItem = null;
    this.detailItems = [];
  }

  private async runSearch(q: string, ids: string[], token: number): Promise<void> {
    const out: MediaItem[] = [];
    const errors: string[] = [];
    for (let i = 0; i < ids.length; i++) {
      const c: MediaClient | null = this.clientForSource(ids[i]);
      if (c === null) { continue; }
      try {
        const items: MediaItem[] = await c.search(q);
        for (let j = 0; j < items.length; j++) { out.push(items[j]); }
      } catch (e) {
        errors.push(this.sourceNameOf(ids[i]) + '：' + this.errText(e as Object));
      }
    }
    if (token !== this.searchToken) { return; }
    const dedup: MediaItem[] = [];
    for (let i = 0; i < out.length; i++) {
      let dup: boolean = false;
      for (let j = 0; j < dedup.length; j++) {
        if (dedup[j].sourceId === out[i].sourceId && dedup[j].id === out[i].id && dedup[j].kind === out[i].kind) {
          dup = true;
          break;
        }
      }
      if (!dup) { dedup.push(out[i]); }
    }
    this.searchResults = dedup;
    this.searchError = dedup.length === 0 && errors.length > 0 ? errors.join('；') : '';
    this.searchLoading = false;
  }

  private doSearch(): void {
    const q: string = this.submittedQuery.trim();
    this.searchError = '';
    if (q.length === 0) { return; }
    const ids: string[] = this.connectedIds.slice();
    this.nav = 'search';
    if (ids.length === 0) {
      this.searchResults = [];
      this.searchError = '请先连接媒体源';
      return;
    }
    this.searchToken++;
    const token: number = this.searchToken;
    this.searchLoading = true;
    this.searchResults = [];
    this.runSearch(q, ids, token);
  }

  private onItemFromAnywhere(item: MediaItem): void {
    if (this.nav === 'search' && (item.kind === Kinds.SERIES || item.kind === Kinds.ALBUM || item.kind === Kinds.ARTIST)) {
      // Drill-down from search results starts a fresh breadcrumb trail.
      this.browseToken++;
      this.crumbs = [];
      this.nav = item.kind === Kinds.ALBUM || item.kind === Kinds.ARTIST ? 'music' : 'libraries';
      this.loadItemPage(item, item.title, true);
      return;
    }
    this.onItemTap(item);
  }

  // ------------------------------------------------------------------ local media

  private async addLocalFiles(wantAudio: boolean): Promise<void> {
    if (this.localBusy) { return; }
    this.localBusy = true;
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    try {
      const uris: string[] = await pickLocalFiles(ctx, wantAudio);
      if (uris.length > 0) {
        const hint: string = wantAudio ? Kinds.SONG : Kinds.VIDEO;
        const found: MediaItem[] = await inspectManyLocalFiles(uris, hint);
        if (wantAudio) {
          const next: MediaItem[] = this.localAudio.slice();
          for (let i = 0; i < found.length; i++) {
            let dup: boolean = false;
            for (let j = 0; j < next.length; j++) {
              if (next[j].localUri === found[i].localUri) { dup = true; }
            }
            if (!dup) { next.push(found[i]); }
          }
          this.localAudio = next;
          this.store.saveLocalAudio(next);
          this.localTab = 'audio';
        } else {
          const next: MediaItem[] = this.localVideos.slice();
          for (let i = 0; i < found.length; i++) {
            let dup: boolean = false;
            for (let j = 0; j < next.length; j++) {
              if (next[j].localUri === found[i].localUri) { dup = true; }
            }
            if (!dup) { next.push(found[i]); }
          }
          this.localVideos = next;
          this.store.saveLocalVideos(next);
          this.localTab = 'video';
        }
        this.toast('已添加 ' + found.length + ' 个本地文件');
      }
    } catch (e) {
      this.toast('选择文件失败：' + this.errText(e as Object));
    }
    this.localBusy = false;
  }

  private removeLocal(id: string): void {
    const vids: MediaItem[] = [];
    for (let i = 0; i < this.localVideos.length; i++) {
      if (this.localVideos[i].id !== id) { vids.push(this.localVideos[i]); }
    }
    this.localVideos = vids;
    this.store.saveLocalVideos(vids);
    const auds: MediaItem[] = [];
    for (let i = 0; i < this.localAudio.length; i++) {
      if (this.localAudio[i].id !== id) { auds.push(this.localAudio[i]); }
    }
    this.localAudio = auds;
    this.store.saveLocalAudio(auds);
  }

  // ------------------------------------------------------------------ source form

  private openAddSource(): void {
    this.formEditingId = '';
    this.formKind = SourceKinds.EMBY;
    this.formName = '';
    this.formUrl = '';
    this.formUser = '';
    this.formPass = '';
    this.formToken = '';
    this.formError = '';
    this.formBusy = false;
    this.formOpen = true;
  }

  private openEditSource(cfg: SourceConfig): void {
    this.formEditingId = cfg.id;
    this.formKind = cfg.kind;
    this.formName = cfg.name;
    this.formUrl = cfg.url;
    this.formUser = cfg.username;
    this.formPass = cfg.password;
    this.formToken = cfg.token;
    this.formError = '';
    this.formBusy = false;
    this.formOpen = true;
  }

  private closeForm(): void {
    if (this.formBusy) { return; }
    this.formOpen = false;
  }

  private formKindInfo(): SourceKindInfo {
    return kindInfo(this.formKind);
  }

  private async saveSourceForm(): Promise<void> {
    if (this.formBusy) { return; }
    const info: SourceKindInfo = kindInfo(this.formKind);
    const url: string = this.formKind === SourceKinds.FNOS
      ? normalizeFnosBaseUrl(this.formUrl) : normalizeBaseUrl(this.formUrl);
    const user: string = this.formUser.trim();
    const pass: string = this.formPass;
    const token: string = this.formToken.trim();
    this.formError = '';
    if (url.length === 0) {
      this.formError = '请填写服务器地址';
      return;
    }
    if (info.authMode === 'token') {
      if (token.length === 0) {
        this.formError = '请填写 X-Plex-Token';
        return;
      }
    } else if (this.formKind === SourceKinds.NAVIDROME || this.formKind === SourceKinds.FNOS) {
      if (user.length === 0 || pass.length === 0) {
        this.formError = '请填写用户名和密码';
        return;
      }
    } else if (info.authMode === 'password') {
      if (token.length === 0 && (user.length === 0 || pass.length === 0)) {
        this.formError = '请填写用户名和密码，或填写 API Key / Token';
        return;
      }
    }
    let existing: SourceConfig | null = null;
    for (let i = 0; i < this.sources.length; i++) {
      if (this.sources[i].id === this.formEditingId) { existing = this.sources[i]; }
    }
    const cfg: SourceConfig = {
      id: existing !== null ? existing.id : 'src-' + Date.now(),
      kind: this.formKind,
      name: this.formName.trim().length > 0 ? this.formName.trim() : info.label,
      url: url,
      username: user,
      password: pass,
      token: token,
      userId: existing !== null ? existing.userId : '',
      deviceId: existing !== null && existing.deviceId.length > 0 ? existing.deviceId :
        'kgdplayer-' + Math.floor(Math.random() * 899999 + 100000),
      extra: ''
    };
    this.formBusy = true;
    const c: MediaClient = createClient(cfg);
    try {
      await c.login(true);
      const saved: SourceConfig = {
        id: cfg.id,
        kind: cfg.kind,
        name: cfg.name,
        // Use the URL the client actually logged in with: probing may have added a default
        // port or switched to a working port (e.g. 5666 -> 8005 / 5667).
        url: c.source.url.length > 0 ? c.source.url : cfg.url,
        username: cfg.username,
        password: cfg.password,
        token: c.source.token,
        userId: c.source.userId,
        deviceId: cfg.deviceId,
        extra: cfg.extra
      };
      this.formBusy = false;
      this.formOpen = false;
      await this.connectSource(saved, false, false, c);
    } catch (e) {
      this.formError = this.errText(e as Object);
      this.formBusy = false;
    }
  }

  private async deleteSource(id: string): Promise<void> {
    const next: SourceConfig[] = [];
    for (let i = 0; i < this.sources.length; i++) {
      if (this.sources[i].id !== id) { next.push(this.sources[i]); }
    }
    this.sources = next;
    this.persistSources();
    this.clients.delete(id);
    this.connectedIds = this.withoutId(this.connectedIds, id);
    this.connectingIds = this.withoutId(this.connectingIds, id);
    this.setSourceError(id, '');
    SourceRegistry.remove(id);
    if (this.preferredSourceId === id) {
      this.preferredSourceId = '';
      this.store.saveActiveSourceId('');
    }
    const d: PlaybackDescriptor | null = this.playingDesc;
    if (d !== null && d.sourceId === id) {
      this.stopAndClosePlayer();
    } else {
      this.pruneQueueForSource(id);
    }
    if (this.detailItem !== null && this.detailItem.sourceId === id) {
      this.closeDetail();
    }
    if (this.crumbs.length > 0 && this.crumbs[this.crumbs.length - 1].item.sourceId === id) {
      this.crumbs = [];
      this.pageItems = [];
      this.pageError = '';
    }
    this.syncConnectionSummary();
    if (this.connectedIds.length > 0) {
      await this.loadFeed();
    } else {
      this.feedToken++;
      this.feed = this.emptyFeed();
      this.feedError = '';
      this.feedLoading = false;
    }
    this.nav = 'sources';
    this.toast('已删除媒体源');
  }

  private askConfirm(type: string, id: string, title: string, body: string): void {
    this.confirmType = type;
    this.confirmId = id;
    this.confirmTitle = title;
    this.confirmBody = body;
    this.confirmOpen = true;
  }

  private closeConfirm(): void {
    this.confirmOpen = false;
    this.confirmType = '';
    this.confirmId = '';
  }

  private confirmYes(): void {
    const type: string = this.confirmType;
    const id: string = this.confirmId;
    this.closeConfirm();
    if (type === 'source') {
      this.deleteSource(id);
    } else if (type === 'local') {
      this.removeLocal(id);
      this.toast('已从列表移除');
    }
  }

  // ------------------------------------------------------------------ playback

  private localDescriptor(item: MediaItem): PlaybackDescriptor {
    const isAudio: boolean = item.kind === Kinds.SONG;
    const desc: PlaybackDescriptor = {
      sourceId: 'local',
      itemId: item.id,
      provider: Providers.LOCAL,
      title: item.title,
      subtitle: item.subtitle === undefined ? '' : item.subtitle,
      url: '',
      headers: {},
      isAudio: isAudio,
      isHls: false,
      transcoded: false,
      canTranscode: false,
      resumable: false,
      mediaId: item.id,
      extra: 'local',
      badge: isAudio ? '本地音频 · 系统解码' : '本地文件 · 系统解码',
      durationMs: item.durationMs === undefined ? 0 : item.durationMs
    };
    return desc;
  }

  private provisionalDescriptor(item: MediaItem): PlaybackDescriptor {
    const isAudio: boolean = item.kind === Kinds.SONG;
    const desc: PlaybackDescriptor = {
      sourceId: item.sourceId,
      itemId: item.id,
      provider: providerOfKind(this.sourceKindOf(item.sourceId)),
      title: item.title,
      subtitle: item.subtitle === undefined ? '' : item.subtitle,
      url: '',
      headers: {},
      isAudio: isAudio,
      isHls: false,
      transcoded: false,
      canTranscode: item.transcodable === true && !isAudio,
      resumable: !isAudio,
      mediaId: item.id,
      extra: '',
      badge: '正在解析播放地址…',
      durationMs: item.durationMs === undefined ? 0 : item.durationMs
    };
    return desc;
  }

  private activeKind(): string {
    const cfg: SourceConfig | null = this.activeConfig();
    return cfg === null ? SourceKinds.EMBY : cfg.kind;
  }

  // ------------------------------------------------------------------ music queue helpers

  private songsOnly(items: MediaItem[]): MediaItem[] {
    const out: MediaItem[] = [];
    for (let i = 0; i < items.length; i++) {
      if (items[i].kind === Kinds.SONG) { out.push(items[i]); }
    }
    return out;
  }

  private playSongFromItems(item: MediaItem, items: MediaItem[]): void {
    const songs: MediaItem[] = this.songsOnly(items);
    let idx: number = -1;
    for (let i = 0; i < songs.length; i++) {
      if (songs[i].id === item.id && songs[i].sourceId === item.sourceId) { idx = i; break; }
    }
    if (idx < 0) {
      songs.unshift(item);
      idx = 0;
    }
    this.playQueue = songs;
    this.queueIndex = idx;
    this.startPlayback(item, false, false);
  }

  private playQueueIndex(index: number): void {
    if (index < 0 || index >= this.playQueue.length) { return; }
    const item: MediaItem = this.playQueue[index];
    this.queueIndex = index;
    this.startPlayback(item, false, false);
  }

  private replayCurrentTrack(): void {
    const e: PlayerEngine | null = this.engine;
    const d: PlaybackDescriptor | null = this.playingDesc;
    if (e === null || d === null) { return; }
    this.startReported = false;
    this.lastReportAt = 0;
    this.posMs = 0;
    this.sliderValue = 0;
    e.seek(0);
    e.resume();
  }

  // Auto-advance on completion (manual = false) or skip via the next button (manual = true).
  private advanceTrack(manual: boolean): boolean {
    const len: number = this.playQueue.length;
    if (len === 0 || this.queueIndex < 0) { return false; }
    if (!manual && this.playMode === PlayModes.REPEAT_ONE) {
      this.replayCurrentTrack();
      return true;
    }
    const next: number = nextQueueIndex(this.playMode, this.queueIndex, len);
    if (next < 0) {
      if (manual) { this.toast('已经是最后一首'); }
      return false;
    }
    this.playQueueIndex(next);
    return true;
  }

  private previousTrack(): boolean {
    const len: number = this.playQueue.length;
    if (len === 0 || this.queueIndex < 0) { return false; }
    const prev: number = prevQueueIndex(this.playMode, this.queueIndex, len);
    if (prev < 0) {
      this.toast('已经是第一首');
      return false;
    }
    this.playQueueIndex(prev);
    return true;
  }

  private cyclePlayMode(): void {
    this.playMode = nextPlayMode(this.playMode);
    this.pushSettings();
    this.toast('播放方式：' + playModeLabel(this.playMode));
  }

  private pruneQueueForSource(sourceId: string): void {
    if (this.playQueue.length === 0) { return; }
    const cur: MediaItem | null = this.queueIndex >= 0 && this.queueIndex < this.playQueue.length ?
      this.playQueue[this.queueIndex] : null;
    const next: MediaItem[] = [];
    let curIdx: number = -1;
    for (let i = 0; i < this.playQueue.length; i++) {
      if (this.playQueue[i].sourceId === sourceId) { continue; }
      if (cur !== null && this.playQueue[i].id === cur.id && this.playQueue[i].sourceId === cur.sourceId) {
        curIdx = next.length;
      }
      next.push(this.playQueue[i]);
    }
    this.playQueue = next;
    this.queueIndex = curIdx;
  }

  // ------------------------------------------------------------------ playback

  // startOverrideMs >= 0 asks for playback to start at that media position (server transcode
  // re-negotiation on seek / quality change) instead of the saved resume position.
  private async startPlayback(item: MediaItem, transcode: boolean, fromFallback: boolean,
    startOverrideMs: number = -1): Promise<void> {
    const e: PlayerEngine | null = this.engine;
    if (e === null) { return; }
    const current: PlaybackDescriptor | null = this.playingDesc;
    if (current !== null && current.itemId === item.id && current.sourceId === item.sourceId && !fromFallback) {
      // Tapping the item that is already loaded simply reveals the player (restoring the
      // main window and hiding the system floating bar when it is minimized).
      this.expandPlayer();
      if (this.playState === 'paused') {
        e.resume();
      }
      return;
    }
    // Track changes started from the floating bar keep the minimized state.
    const keepMinimized: boolean = this.playerMinimized && this.playingDesc !== null;
    const isLocal: boolean = item.sourceId === 'local' || (item.localUri !== undefined && item.localUri.length > 0);
    let remote: MediaClient | null = null;
    if (!isLocal) {
      remote = this.clientForSource(item.sourceId);
      if (remote === null) {
        this.toast('该条目的媒体源尚未连接，请先到「媒体源」重新连接');
        return;
      }
    }
    if (!fromFallback) {
      if (item.kind === Kinds.SONG) {
        if (this.videoMiniWanted || this.videoMiniFloat) {
          this.videoMiniWanted = false;
          this.videoMiniFloat = false;
        }
        if (this.desktopMiniNormal) {
          this.leaveNormalMiniWindow();
        }
        if (this.videoFullscreen) {
          this.setVideoFullscreen(false);
        }
        const qcur: MediaItem | null = this.queueIndex >= 0 && this.queueIndex < this.playQueue.length ?
          this.playQueue[this.queueIndex] : null;
        if (qcur === null || qcur.id !== item.id || qcur.sourceId !== item.sourceId) {
          this.playQueue = [item];
          this.queueIndex = 0;
        }
      } else {
        this.playQueue = [];
        this.queueIndex = -1;
      }
    }
    this.pendingStart = true;
    if (current !== null) {
      this.reportPlayback(true, false, false, false);
      try {
        await e.stop();
      } catch (err) {
        // ignore
      }
    }
    if (!fromFallback) {
      this.serverTried = false;
      this.localSoftTried = false;
    }
    // Stage of the attempt that is about to start: DIRECT (local hard decode / direct stream)
    // or SERVER (server-side transcode / hardware transcode).
    this.playStage = isLocal ? FallbackStages.DIRECT : (transcode ? FallbackStages.SERVER : FallbackStages.DIRECT);
    if (transcode && !isLocal) { this.serverTried = true; }
    this.startReported = false;
    this.lastReportAt = 0;
    this.speedRate = 1;
    this.tracks = [];
    this.subtitleText = '';
    this.showTrackPanel = false;
    this.showDebug = false;
    this.showAspectPanel = false;
    this.showPlaylistPanel = false;
    this.showCastPanel = false;
    this.playbackError = '';
    this.nowLyrics = [];
    this.lyricIndex = -1;
    this.lyricsNote = '';
    this.lyricsLoading = false;
    this.videoW = 0;
    this.videoH = 0;
    this.transcodeOffsetMs = 0;
    this.buffering = 1;
    this.playingItem = item;
    const temp: PlaybackDescriptor = isLocal ? this.localDescriptor(item) : this.provisionalDescriptor(item);
    this.playingDesc = temp;
    this.posMs = 0;
    this.sliderValue = 0;
    this.durMs = temp.durationMs;
    this.playState = 'preparing';
    this.showControls = true;
    this.playerOpen = true;
    this.playerMinimized = keepMinimized;
    this.showQualityPanel = false;
    this.hideToken++;
    this.focusPlaybackRoot();
    this.startPlaybackKeepAlive();
    this.loadEpisodePlaylist(item);
    this.pushFloatSnapshots();
    this.syncFloats();
    let desc: PlaybackDescriptor = temp;
    const startHintMs: number = startOverrideMs >= 0 ? startOverrideMs : this.resumePosition(item);
    if (!isLocal && remote !== null) {
      try {
        desc = await remote.playback(item, transcode, startHintMs);
      } catch (err) {
        if (this.playingItem !== null && this.playingItem.id === item.id && this.playingItem.sourceId === item.sourceId) {
          const errMsg: string = this.errText(err as Object);
          // Resolving the direct stream failed: apply the same three-stage fallback policy
          // (server transcode / hardware transcode next, local software decode last).
          const input: FallbackInput = {
            stage: this.playStage,
            trigger: FallbackTriggers.RESOLVE_ERROR,
            errorCode: 0,
            isAudio: temp.isAudio,
            isLocal: false,
            canTranscode: item.transcodable === true && !temp.isAudio,
            autoFallback: this.settings.autoTranscodeFallback,
            serverTried: this.serverTried,
            localSoftTried: this.localSoftTried,
            localSoftAvailable: LocalSoftDecoder.isAvailable()
          };
          const decision: FallbackDecision = decideFallback(input);
          AppLog.warn('Playback', '获取播放地址失败：' + errMsg + '；' + decision.log);
          if (decision.action === FallbackActions.RETRY_SERVER) {
            this.serverTried = true;
            this.toast(decision.toast);
            this.startPlayback(item, true, true);
            return;
          }
          this.pendingStart = false;
          this.playState = 'error';
          this.playbackError = buildPlaybackFailureMessage(input, 0, '获取播放地址失败：' + errMsg);
          this.showControls = true;
          this.syncFloats();
        }
        return;
      }
      const now: PlaybackDescriptor | null = this.playingDesc;
      if (this.playingItem === null || this.playingItem.id !== item.id ||
        this.playingItem.sourceId !== item.sourceId || now === null) {
        this.pendingStart = false;
        return;
      }
      this.playingDesc = desc;
    }
    const resumeMs: number = startOverrideMs >= 0 ? startOverrideMs : this.resumePosition(item);
    let startPos: number = desc.resumable && !desc.isAudio ? resumeMs : 0;
    let reqStartPos: number = startPos;
    this.transcodeOffsetMs = 0;
    if (desc.transcoded && !desc.isAudio) {
      const off: number = desc.startOffsetMs === undefined ? 0 : desc.startOffsetMs;
      if (off > 0) {
        // Emby / Jellyfin server-side transcode: the server starts the HLS stream at the
        // requested StartTimeTicks (see EmbyClient.playback) and produces segments from there.
        // The player must start at 0 of that stream — seeking inside a fresh transcode HLS
        // blocks on a segment the server has not generated yet (that was the v2.6 "16 s no
        // frames" failure). UI position = offset + player position.
        this.transcodeOffsetMs = off;
        startPos = off;
        reqStartPos = 0;
        AppLog.info('Playback', '服务端转码从 ' + off + ' ms 开始：播放器从流起点 0 播放，界面进度叠加偏移');
      }
    }
    if (desc.durationMs > 0) { this.durMs = desc.durationMs; }
    this.posMs = startPos;
    this.sliderValue = startPos;
    // HLS preflight: fetch the m3u8 once with provider headers, validate it and resolve the
    // first master-playlist variant to an absolute URL with its auth query parameter so
    // AVPlayer (especially in classic URL mode) receives a directly playable address.
    let playUrl: string = desc.url;
    if (desc.isHls && !isLocal) {
      const pre: HlsPreflightResult = await preflightHlsUrl(desc.url, desc.headers, desc.provider);
      if (this.playingItem === null || this.playingItem.id !== item.id ||
        this.playingItem.sourceId !== item.sourceId) {
        this.pendingStart = false;
        return;
      }
      if (pre.ok && pre.url.length > 0) {
        playUrl = pre.url;
      } else if (pre.note.length > 0) {
        AppLog.warn('Playback', 'HLS 预检未通过（' + pre.note + '），仍使用原始转码地址尝试播放');
      }
    }
    const req: PlayRequest = {
      url: playUrl,
      headers: desc.headers,
      localUri: isLocal ? (item.localUri === undefined ? '' : item.localUri) : '',
      isAudio: desc.isAudio,
      isHls: desc.isHls,
      queryAuth: isSelfAuthenticatedUrl(playUrl),
      startPositionMs: reqStartPos,
      itemId: item.id,
      title: desc.title,
      subtitle: desc.subtitle,
      musicCacheEnabled: this.settings.musicCacheEnabled,
      musicCacheLimitMB: this.settings.musicCacheLimitMB
    };
    try {
      await e.start(req);
    } catch (err) {
      this.pendingStart = false;
      this.onEngineError(0, this.errText(err as Object));
      return;
    }
    if (desc.isAudio) {
      this.loadLyrics(item, remote);
    }
    this.pushFloatSnapshots();
  }

  private onEngineState(state: string): void {
    if (state === 'stopped' && this.pendingStart) {
      // 'stopped' emitted while the previous player is being torn down for a new track:
      // do not let it flicker the UI / floating windows.
      return;
    }
    if (state === 'preparing') {
      this.pendingStart = false;
    }
    this.playState = state;
    if (state === 'playing') {
      if (!this.startReported) {
        this.startReported = true;
        this.lastReportAt = Date.now();
        this.reportPlayback(false, false, false, true);
      }
      this.scheduleHideControls();
    } else if (state === 'paused') {
      this.showControls = true;
      if (this.startReported) {
        this.reportPlayback(false, true, false, false);
        this.lastReportAt = Date.now();
      }
      this.hideToken++;
    } else if (state === 'completed') {
      this.showControls = true;
      this.hideToken++;
      if (this.startReported) {
        this.reportPlayback(true, false, true, false);
        this.startReported = false;
      }
      // Music queue: auto-advance according to the selected play mode.
      if (this.engineIsAudio() && this.playQueue.length > 0) {
        this.advanceTrack(false);
      } else if (!this.engineIsAudio() && this.hasNextEpisode()) {
        // Series / playlist: continue with the next episode automatically.
        this.playNextEpisode();
      }
    } else if (state === 'preparing' || state === 'ready') {
      this.showControls = true;
    }
    this.pushFloatSnapshots();
    this.syncFloats();
  }

  private onEngineProgress(positionMs: number, durationMs: number, buffer: number): void {
    // Server-side transcode streams start at 0 while the UI position includes the offset that
    // was requested from Emby (StartTimeTicks); keep the full item duration in that case.
    const off: number = this.transcodeOffsetMs;
    if (off > 0) {
      this.posMs = off + positionMs;
      if (this.durMs <= 0 && durationMs > 0) { this.durMs = off + durationMs; }
    } else {
      this.posMs = positionMs;
      if (durationMs > 0) { this.durMs = durationMs; }
    }
    this.buffering = buffer;
    if (!this.sliderDragging) { this.sliderValue = this.posMs; }
    if (this.engineIsAudio()) {
      this.updateLyricIndex(positionMs);
    } else {
      const eng: PlayerEngine | null = this.engine;
      if (eng !== null) {
        const st: string = eng.getSubtitleText();
        if (st !== this.subtitleText) { this.subtitleText = st; }
      }
    }
    if (this.playState === 'playing' && Date.now() - this.lastReportAt >= 10000) {
      this.lastReportAt = Date.now();
      this.reportPlayback(false, false, false, false);
    }
    this.pushFloatSnapshots();
  }

  private onEngineError(code: number, message: string): void {
    const desc: PlaybackDescriptor | null = this.playingDesc;
    const item: MediaItem | null = this.playingItem;
    if (desc === null || item === null) { return; }
    if (code === SURFACE_UNAVAILABLE_CODE) {
      // Missing XComponent surface is not a decode failure: show it directly without
      // triggering the server-transcode fallback chain.
      this.playState = 'error';
      this.showControls = true;
      this.hideToken++;
      this.playbackError = message + '\n请点击「重试播放」重新创建视频画面后再试；若仍失败，请查看「解码信息」中的视频画面状态。';
      AppLog.error('Playback', '视频画面不可用：' + message);
      this.syncFloats();
      return;
    }
    const isLocal: boolean = desc.provider === Providers.LOCAL || desc.sourceId === 'local' || desc.url.length === 0;
    const input: FallbackInput = {
      stage: this.playStage,
      trigger: FallbackTriggers.ENGINE_ERROR,
      errorCode: code,
      isAudio: desc.isAudio,
      isLocal: isLocal,
      canTranscode: desc.canTranscode,
      autoFallback: this.settings.autoTranscodeFallback,
      serverTried: this.serverTried,
      localSoftTried: this.localSoftTried,
      localSoftAvailable: LocalSoftDecoder.isAvailable()
    };
    AppLog.error('Playback', '播放失败：stage=' + fallbackStageLabel(this.playStage) + ' code=' + code + ' message=' + message +
      ' provider=' + desc.provider + ' item=' + desc.itemId + ' audio=' + desc.isAudio + ' transcode=' + desc.transcoded +
      ' canTranscode=' + desc.canTranscode + ' badge=' + desc.badge +
      ' attempt=' + (this.engine !== null ? this.engine.getAttemptInfo() : '—') +
      ' engine=' + (this.engine !== null ? this.engine.getEngineInfo() : '—') +
      ' nativeTried=' + (this.engine !== null ? this.engine.wasNativeTried() : false) +
      ' nativeErr=' + (this.engine !== null && this.engine.getNativeError().length > 0 ? this.engine.getNativeError() : '—') +
      ' surface=' + (this.engine !== null ? this.engine.getSurfaceInfo() : '—'));
    const decision: FallbackDecision = decideFallback(input);
    if (decision.action === FallbackActions.RETRY_SERVER) {
      // Stage 1 (local hard decode / direct) failed -> stage 2 (server transcode / hardware transcode).
      this.serverTried = true;
      AppLog.warn('Playback', decision.log);
      this.toast(decision.toast);
      this.startPlayback(item, true, true);
      return;
    }
    if (decision.action === FallbackActions.RETRY_LOCAL_SOFT) {
      // Stage 2 failed / unavailable -> stage 3 (application-local software decoding).
      this.localSoftTried = true;
      this.playStage = FallbackStages.LOCAL_SOFT;
      AppLog.warn('Playback', decision.log);
      this.toast(decision.toast);
      this.startLocalSoftFallback(desc, input, code, message);
      return;
    }
    this.playState = 'error';
    this.showControls = true;
    this.hideToken++;
    this.playbackError = buildPlaybackFailureMessage(input, code, message);
    AppLog.error('Playback', decision.log + '；最终错误：' + this.playbackError);
    this.syncFloats();
  }

  // Stage 3 hook: application-local software decoding. Since v1.0.4 the build bundles an
  // in-app FFmpeg decoder (libkgdplayer_native.so) that PlayerEngine.start() already tries
  // first for every request; when the fallback chain reaches this stage the native session
  // has therefore already been attempted and failed, so we report the recorded error
  // honestly instead of pretending software decoding happened.
  private startLocalSoftFallback(desc: PlaybackDescriptor, input: FallbackInput, code: number, message: string): void {
    const probe: LocalSoftProbe = LocalSoftDecoder.probe();
    const nativeTried: boolean = this.engine !== null && this.engine.wasNativeTried();
    const nativeErr: string = this.engine !== null ? this.engine.getNativeError() : '';
    AppLog.warn('Playback', '本机软解阶段：' + (probe.available ? '可用 ' + probe.decoder : '不可用 - ' + probe.reason) +
      (nativeTried ? '；本次播放已优先尝试应用内软解，结果：' + (nativeErr.length > 0 ? nativeErr : '启动失败') : ''));
    const finalInput: FallbackInput = {
      stage: FallbackStages.LOCAL_SOFT,
      trigger: FallbackTriggers.ENGINE_ERROR,
      errorCode: code,
      isAudio: desc.isAudio,
      isLocal: input.isLocal,
      canTranscode: desc.canTranscode,
      autoFallback: input.autoFallback,
      serverTried: input.serverTried,
      localSoftTried: true,
      localSoftAvailable: probe.available
    };
    this.playState = 'error';
    this.showControls = true;
    this.hideToken++;
    this.playbackError = buildPlaybackFailureMessage(finalInput, code, message);
    this.syncFloats();
  }

  private reportPlayback(stopped: boolean, paused: boolean, completed: boolean, starting: boolean): void {
    const d: PlaybackDescriptor | null = this.playingDesc;
    if (d === null || d.provider === Providers.LOCAL || d.sourceId === 'local') { return; }
    const c: MediaClient | null = this.clientForSource(d.sourceId);
    if (c === null) { return; }
    const r: PlaybackReport = {
      sourceId: d.sourceId,
      itemId: d.itemId,
      provider: d.provider,
      mediaId: d.mediaId,
      extra: d.extra,
      positionMs: this.posMs,
      durationMs: this.durMs > 0 ? this.durMs : d.durationMs,
      paused: paused,
      stopped: stopped,
      completed: completed,
      transcoded: d.transcoded,
      start: starting
    };
    c.report(r).catch(() => {
      // Progress reporting is best-effort.
    });
  }

  private async loadLyrics(item: MediaItem, c: MediaClient | null): Promise<void> {
    this.lyricsLoading = true;
    this.lyricsNote = '';
    let lines: LyricLine[] = [];
    let sourceLabel: string = '';
    const tpl: string = this.settings.lyricsTemplate.trim();
    if (tpl.length > 0) {
      try {
        const url: string = buildTemplateUrl(tpl, this.templateValues(item));
        const res: HttpResult = await httpFetch(url, {
          headers: SourceRegistry.get(CUSTOM_API_ID),
          timeoutMs: 12000
        });
        if (res.status >= 200 && res.status < 300 && res.text.length > 0) {
          const parsed: LyricLine[] = this.parseCustomLyricsText(res.text);
          if (parsed.length > 0) {
            lines = parsed;
            sourceLabel = '自定义歌词 API';
          }
        }
      } catch (e) {
        // fall back to the provider
      }
    }
    if (lines.length === 0 && c !== null && item.sourceId !== 'local') {
      try {
        const providerLines: LyricLine[] = await c.lyrics(item);
        if (providerLines.length > 0) {
          lines = providerLines;
          sourceLabel = '服务端歌词';
        }
      } catch (e) {
        // no lyrics available
      }
    }
    if (this.playingItem === null || this.playingItem.id !== item.id || this.playingItem.sourceId !== item.sourceId) { return; }
    this.nowLyrics = lines;
    this.lyricsLoading = false;
    this.lyricsNote = sourceLabel.length > 0 ? sourceLabel : '暂无歌词（可在设置中配置自定义歌词 API）';
    this.lyricIndex = -1;
    this.updateLyricIndex(this.posMs);
    AppLog.info('Playback', '歌词加载完成：' + lines.length + ' 行，来源 ' + (sourceLabel.length > 0 ? sourceLabel : '无'));
    this.pushFloatSnapshots();
  }

  private parseCustomLyricsText(text: string): LyricLine[] {
    let raw: string = text;
    const trimmed: string = text.trim();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        const json: Record<string, Object> | null = asRecord(JSON.parse(trimmed) as Object);
        if (json !== null) {
          const keys: string[] = ['lrc', 'lyrics', 'lyric', 'data', 'content'];
          for (let i = 0; i < keys.length; i++) {
            const v: string = strOf(json, keys[i], '');
            if (v.length > 0) {
              raw = v;
              break;
            }
          }
        }
      } catch (e) {
        // raw LRC text or a JSON array of lines: parseLrc handles plain text too
      }
    }
    return parseLrc(raw).lines;
  }

  private updateLyricIndex(positionMs: number): void {
    if (this.nowLyrics.length === 0) {
      this.lyricIndex = -1;
      return;
    }
    let idx: number = -1;
    if (hasSyncedLyrics(this.nowLyrics)) {
      idx = lyricIndexAt(this.nowLyrics, positionMs);
    }
    if (idx !== this.lyricIndex) {
      this.lyricIndex = idx;
      if (idx >= 0) {
        try {
          this.lyricScroller.scrollToIndex(idx, true, ScrollAlign.CENTER);
        } catch (e) {
          // ignore scroll failures
        }
      }
    }
  }

  private scheduleHideControls(): void {
    if (this.engineIsAudio() || !this.playerOpen || this.playerMinimized) { return; }
    this.hideToken++;
    const token: number = this.hideToken;
    setTimeout(() => {
      if (token === this.hideToken && this.playState === 'playing' && !this.showTrackPanel && !this.showDebug &&
        !this.showAspectPanel && !this.showQualityPanel && !this.sliderDragging && !this.playerMinimized) {
        this.showControls = false;
      }
    }, 3500);
  }

  private tapVideo(): void {
    if (this.engineIsAudio()) {
      this.showControls = true;
      return;
    }
    if (this.showTrackPanel || this.showDebug || this.showAspectPanel || this.showQualityPanel ||
      this.showPlaylistPanel || this.showCastPanel) {
      // Tapping the video area (outside a translucent panel) closes the open panel only.
      this.showTrackPanel = false;
      this.showDebug = false;
      this.showAspectPanel = false;
      this.showQualityPanel = false;
      this.showPlaylistPanel = false;
      this.showCastPanel = false;
      this.showControls = true;
      this.scheduleHideControls();
      return;
    }
    if (this.showControls) {
      if (this.playState === 'playing' && !this.showTrackPanel && !this.showDebug && !this.showAspectPanel &&
        !this.showQualityPanel) {
        this.showControls = false;
        this.hideToken++;
      }
    } else {
      this.showControls = true;
      this.scheduleHideControls();
    }
  }

  private togglePlay(): void {
    const e: PlayerEngine | null = this.engine;
    if (e === null) { return; }
    if (this.playState === 'playing') {
      e.pause();
      this.showControls = true;
      this.hideToken++;
    } else if (this.playState === 'preparing' || this.playState === 'ready') {
      return;
    } else if (this.playState === 'completed') {
      this.startReported = false;
      this.seekPlaybackTo(0);
      const e2: PlayerEngine | null = this.engine;
      if (e2 !== null && !this.isTranscodeRestartSeek()) { e2.resume(); }
    } else {
      e.resume();
    }
    this.scheduleHideControls();
  }

  // Emby / Jellyfin server-side transcode: seeking inside the running transcode HLS is not
  // possible (the server produces segments sequentially from the requested StartTimeTicks),
  // so a seek asks for a new transcode starting at the target position instead.
  private isTranscodeRestartSeek(): boolean {
    const d: PlaybackDescriptor | null = this.playingDesc;
    return d !== null && d.transcoded && !d.isAudio && d.provider === Providers.EMBY &&
      this.playingItem !== null;
  }

  private seekPlaybackTo(targetMs: number): void {
    let target: number = targetMs;
    if (target < 0) { target = 0; }
    if (this.durMs > 0 && target > this.durMs) { target = this.durMs; }
    this.posMs = target;
    this.sliderValue = target;
    this.lastReportAt = 0;
    this.showControls = true;
    this.scheduleHideControls();
    if (this.isTranscodeRestartSeek()) {
      const item: MediaItem | null = this.playingItem;
      if (item === null) { return; }
      AppLog.info('Playback', '服务端转码定位：从 ' + Math.round(target) + ' ms 重新请求服务端转码');
      this.startPlayback(item, true, true, target);
      return;
    }
    const e: PlayerEngine | null = this.engine;
    if (e !== null) { e.seek(target); }
  }

  private seekRelative(deltaMs: number): void {
    let target: number = this.posMs + deltaMs;
    if (target < 0) { target = 0; }
    if (this.durMs > 0 && target > this.durMs) { target = this.durMs; }
    this.seekPlaybackTo(target);
  }

  private onSeekSlider(value: number, mode: SliderChangeMode): void {
    if (mode === SliderChangeMode.Begin) {
      this.sliderDragging = true;
      this.sliderValue = value;
      this.hideToken++;
    } else if (mode === SliderChangeMode.Moving) {
      this.sliderValue = value;
    } else {
      this.sliderDragging = false;
      this.sliderValue = value;
      this.seekPlaybackTo(value);
    }
  }

  private cycleSpeed(): void {
    let idx: number = 0;
    for (let i = 0; i < SPEED_STEPS.length; i++) {
      if (SPEED_STEPS[i] === this.speedRate) { idx = i; }
    }
    const next: number = SPEED_STEPS[(idx + 1) % SPEED_STEPS.length];
    this.speedRate = next;
    const e: PlayerEngine | null = this.engine;
    if (e !== null) { e.setSpeed(next); }
    this.showControls = true;
    this.scheduleHideControls();
  }

  private toggleTrackPanel(): void {
    this.showTrackPanel = !this.showTrackPanel;
    if (this.showTrackPanel) {
      this.showDebug = false;
      this.showAspectPanel = false;
      this.showQualityPanel = false;
      this.showPlaylistPanel = false;
      this.showCastPanel = false;
      this.hideToken++;
      this.showControls = true;
    } else {
      this.scheduleHideControls();
    }
  }

  private toggleDebugPanel(): void {
    this.showDebug = !this.showDebug;
    if (this.showDebug) {
      this.showTrackPanel = false;
      this.showAspectPanel = false;
      this.showQualityPanel = false;
      this.showPlaylistPanel = false;
      this.showCastPanel = false;
      this.hideToken++;
      this.showControls = true;
    } else {
      this.scheduleHideControls();
    }
  }

  private togglePlaylistPanel(): void {
    this.showPlaylistPanel = !this.showPlaylistPanel;
    if (this.showPlaylistPanel) {
      this.showTrackPanel = false;
      this.showDebug = false;
      this.showAspectPanel = false;
      this.showQualityPanel = false;
      this.showCastPanel = false;
      this.hideToken++;
      this.showControls = true;
    } else {
      this.scheduleHideControls();
    }
  }

  // ---- playlist / previous & next episode ----

  private async loadEpisodePlaylist(item: MediaItem): Promise<void> {
    this.playlistToken++;
    const token: number = this.playlistToken;
    this.episodeList = [];
    this.playlistLoading = false;
    const k: string = item.kind;
    if (k === Kinds.SONG || k === Kinds.ALBUM || k === Kinds.ARTIST || k === Kinds.LIBRARY) { return; }
    const isLocal: boolean = item.sourceId === 'local' || (item.localUri !== undefined && item.localUri.length > 0);
    if (isLocal) {
      if (k === Kinds.VIDEO || k === Kinds.MOVIE || k === Kinds.EPISODE) {
        const list: MediaItem[] = [];
        for (let i = 0; i < this.localVideos.length; i++) { list.push(this.localVideos[i]); }
        this.episodeList = list;
      }
      return;
    }
    if (k !== Kinds.EPISODE) { return; }
    const seasonId: string = item.seasonId === undefined ? '' : item.seasonId;
    const seriesId: string = item.seriesId === undefined ? '' : item.seriesId;
    const parentId: string = seasonId.length > 0 ? seasonId : seriesId;
    if (parentId.length === 0) { return; }
    const client: MediaClient | null = this.clientForSource(item.sourceId);
    if (client === null) { return; }
    this.playlistLoading = true;
    try {
      const season: MediaItem = {
        id: parentId,
        sourceId: item.sourceId,
        kind: Kinds.SEASON,
        title: item.title,
        subtitle: '',
        overview: '',
        poster: '',
        backdrop: '',
        extra: '',
        parentId: seriesId
      };
      const list: MediaItem[] = await client.children(season);
      if (token !== this.playlistToken) { return; }
      this.episodeList = list;
      AppLog.info('Playlist', '播放列表：已加载 ' + list.length + ' 集（当前 ' + item.title + '）');
    } catch (e) {
      if (token === this.playlistToken) { this.episodeList = []; }
    }
    if (token === this.playlistToken) { this.playlistLoading = false; }
  }

  private playlistIndex(): number {
    const cur: MediaItem | null = this.playingItem;
    if (cur === null) { return -1; }
    for (let i = 0; i < this.episodeList.length; i++) {
      if (this.episodeList[i].id === cur.id && this.episodeList[i].sourceId === cur.sourceId) { return i; }
    }
    return -1;
  }

  private hasPrevEpisode(): boolean {
    return this.playlistIndex() > 0;
  }

  private hasNextEpisode(): boolean {
    const i: number = this.playlistIndex();
    return i >= 0 && i < this.episodeList.length - 1;
  }

  private playPrevEpisode(): void {
    const i: number = this.playlistIndex();
    if (i <= 0) { return; }
    this.playEpisodeAt(i - 1);
  }

  private playNextEpisode(): void {
    const i: number = this.playlistIndex();
    if (i < 0 || i >= this.episodeList.length - 1) { return; }
    this.playEpisodeAt(i + 1);
  }

  private playEpisodeAt(index: number): void {
    if (index < 0 || index >= this.episodeList.length) { return; }
    const ep: MediaItem = this.episodeList[index];
    this.showPlaylistPanel = false;
    AppLog.info('Playlist', '切换剧集：' + ep.title);
    this.startPlayback(ep, false, false);
  }

  // ---- mini video window (小窗口化) ----

  private miniVideoActive(): boolean {
    return this.miniMode && !this.engineIsAudio();
  }

  private windowDensity(): number {
    if (this.floatHostReady) {
      const d: number = this.floating.getDensity();
      if (d > 0) { return d; }
    }
    try {
      const d: number = display.getDefaultDisplaySync().densityPixels;
      if (d !== undefined && d > 0) { return d; }
    } catch (e) {
      // ignore
    }
    return 1;
  }

  private screenWpx(): number {
    if (this.floatHostReady) {
      const w: number = this.floating.getScreenWidth();
      if (w > 0) { return w; }
    }
    try {
      const d: display.Display = display.getDefaultDisplaySync();
      if (d.width !== undefined && d.width > 0) { return d.width; }
    } catch (e) {
      // ignore
    }
    return 1280;
  }

  private screenHpx(): number {
    if (this.floatHostReady) {
      const h: number = this.floating.getScreenHeight();
      if (h > 0) { return h; }
    }
    try {
      const d: display.Display = display.getDefaultDisplaySync();
      if (d.height !== undefined && d.height > 0) { return d.height; }
    } catch (e) {
      // ignore
    }
    return 860;
  }

  private enterMiniWindow(): void {
    const d: PlaybackDescriptor | null = this.playingDesc;
    if (d === null || this.engineIsAudio()) { return; }
    this.miniExpandToken++;
    if (this.videoFullscreen) {
      // Leave fullscreen first so the window can be resized to the compact mini frame.
      this.setVideoFullscreen(false);
      setTimeout(() => {
        if (!this.appDisappearing && this.playingDesc !== null) { this.enterMiniWindow(); }
      }, 380);
      return;
    }
    this.showControls = true;
    this.showTrackPanel = false;
    this.showDebug = false;
    this.showQualityPanel = false;
    this.showAspectPanel = false;
    this.showPlaylistPanel = false;
    this.showCastPanel = false;
    this.hideToken++;
    if (!this.miniTopmost) {
      // Non-topmost desktop mini window: the main window itself becomes the compact player
      // window so it stacks with other application windows like a regular window.
      this.enterNormalMiniWindow();
      return;
    }
    if (this.floatHostReady) {
      // Desktop-level mini window first: a TYPE_FLOAT window independent from the app
      // window, top-most on the desktop; the main window is minimized automatically so the
      // desktop only keeps this video mini window.
      this.videoMiniWanted = true;
      this.videoMiniNotified = '';
      this.floating.resetVideoFailure();
      AppLog.info('Playback', '进入桌面级视频小窗（系统悬浮窗，主窗口将自动最小化）：置顶=' + this.miniTopmost);
      this.pushFloatSnapshots();
      this.syncFloats();
      return;
    }
    this.enterInAppMiniWindow();
  }

  // Non-topmost desktop mini window: shrink the main window itself to the compact 16:9
  // player frame (no TYPE_FLOAT, ordinary window stacking with other apps).
  private enterNormalMiniWindow(): void {
    const d: number = this.windowDensity();
    const sw: number = this.screenWpx();
    const sh: number = this.screenHpx();
    let wpx: number = Math.round(VIDEO_MINI_WINDOW_W * d);
    let hpx: number = Math.round(VIDEO_MINI_WINDOW_H * d);
    let x: number = 0;
    let y: number = 0;
    if (this.windowState.hasVideo && this.windowState.videoW > 0 && this.windowState.videoH > 0) {
      wpx = this.windowState.videoW;
      hpx = this.windowState.videoH;
      x = this.windowState.videoX;
      y = this.windowState.videoY;
    } else {
      const def: WindowPoint = defaultVideoPosition(sw, sh, wpx, hpx);
      x = def.x;
      y = def.y;
    }
    this.beginNormalMiniState();
    this.applyNormalMiniFrame(x, y, wpx, hpx);
    AppLog.info('Playback', '进入未置顶桌面小窗（普通窗口层叠，主窗口缩小为小窗）：' + wpx + '×' + hpx +
      ' px，位置 ' + x + ',' + y);
  }

  private beginNormalMiniState(): void {
    this.normalMiniToken++;
    this.windowRectToken++;
    if (!this.desktopMiniNormal) {
      const mw: window.Window | null = this.mainWindow();
      if (mw !== null) {
        try {
          const r: window.Rect = mw.getWindowProperties().windowRect;
          if (r.width > 0 && r.height > 0) {
            const saved: window.Rect = { left: r.left, top: r.top, width: r.width, height: r.height };
            this.normalRestoreRect = saved;
          }
        } catch (e) {
          // keep the default restore rect
        }
      }
    }
    this.desktopMiniNormal = true;
    this.miniMode = true;
    this.miniX = 0;
    this.miniY = 0;
  }

  private applyNormalMiniFrame(x: number, y: number, wpx: number, hpx: number): void {
    const mw: window.Window | null = this.mainWindow();
    const d: number = this.windowDensity();
    const sw: number = this.screenWpx();
    const sh: number = this.screenHpx();
    let w: number = wpx;
    const minW: number = Math.round(VIDEO_MINI_MIN_W * d);
    const maxW: number = Math.max(minW, Math.min(Math.round(VIDEO_MINI_MAX_W * d), sw - 16));
    if (w < minW) { w = minW; }
    if (w > maxW) { w = maxW; }
    let h: number = Math.round(w * 9 / 16);
    const minH: number = Math.round(VIDEO_MINI_MIN_H * d);
    if (h < minH) {
      h = minH;
      w = Math.round(h * 16 / 9);
    }
    let px: number = Math.round(x);
    let py: number = Math.round(y);
    const maxX: number = Math.max(0, sw - w);
    const maxY: number = Math.max(0, sh - h);
    if (px < 0) { px = 0; }
    if (px > maxX) { px = maxX; }
    if (py < 0) { py = 0; }
    if (py > maxY) { py = maxY; }
    this.normalMiniX = px;
    this.normalMiniY = py;
    this.normalMiniW = w;
    this.normalMiniH = h;
    this.miniW = Math.round(w / d);
    this.miniH = Math.round(h / d);
    this.miniX = 0;
    this.miniY = 0;
    this.windowState.videoX = px;
    this.windowState.videoY = py;
    this.windowState.videoW = w;
    this.windowState.videoH = h;
    this.windowState.hasVideo = true;
    if (mw === null) { return; }
    try {
      const tp: Promise<void> = mw.setWindowTopmost(false);
      if (tp !== undefined && tp !== null) {
        tp.catch((err: BusinessError) => {
          // not fatal: the main window is already a normal stacking window
        });
      }
    } catch (e) {
      // ignore
    }
    try {
      mw.setWindowDecorVisible(false);
    } catch (e) {
      AppLog.warn('Playback', '隐藏主窗口标题栏失败：' + this.errText(e as Object));
    }
    try {
      mw.setWindowBackgroundColor('#000000');
    } catch (e) {
      // ignore
    }
    try {
      const cr: Promise<void> = mw.setWindowCornerRadius(VIDEO_MINI_RADIUS);
      if (cr !== undefined && cr !== null) {
        cr.catch((err: BusinessError) => {
          // rounded corners are cosmetic
        });
      }
    } catch (e) {
      // ignore
    }
    try {
      mw.resize(w, h).then(() => {
        return mw.moveWindowTo(px, py);
      }).then(() => {
        this.persistWindowState();
        AppLog.info('Playback', '未置顶桌面小窗窗口已调整为 ' + w + '×' + h + ' px，位置 ' + px + ',' + py);
      }).catch((err: BusinessError) => {
        AppLog.warn('Playback', '调整未置顶桌面小窗失败：' + this.errText(err as Object));
      });
    } catch (e) {
      AppLog.warn('Playback', '调用窗口调整接口异常：' + this.errText(e as Object));
    }
  }

  private restoreMainWindowFromNormalMini(after?: () => void): void {
    const mw: window.Window | null = this.mainWindow();
    if (mw === null) {
      if (after !== undefined) { after(); }
      return;
    }
    try {
      mw.setWindowDecorVisible(true);
    } catch (e) {
      // ignore
    }
    try {
      const cr: Promise<void> = mw.setWindowCornerRadius(0);
      if (cr !== undefined && cr !== null) {
        cr.catch((err: BusinessError) => {
          // cosmetic
        });
      }
    } catch (e) {
      // ignore
    }
    try {
      mw.setWindowBackgroundColor('#080B14');
    } catch (e) {
      // ignore
    }
    try {
      const tp: Promise<void> = mw.setWindowTopmost(false);
      if (tp !== undefined && tp !== null) {
        tp.catch((err: BusinessError) => {
          // not fatal
        });
      }
    } catch (e) {
      // ignore
    }
    const r: window.Rect | null = this.normalRestoreRect;
    this.normalRestoreRect = null;
    if (r !== null && r.width > 0 && r.height > 0) {
      const token: number = ++this.windowRectToken;
      this.applyRestoredMainRect(mw, r, token, 0, after);
    } else if (after !== undefined) {
      after();
    }
    this.normalMiniX = 0;
    this.normalMiniY = 0;
    this.normalMiniW = 0;
    this.normalMiniH = 0;
  }

  // Leaves the non-topmost desktop mini window (main window back to the full player UI).
  private leaveNormalMiniWindow(after?: () => void): void {
    if (!this.desktopMiniNormal) {
      if (after !== undefined) { after(); }
      return;
    }
    this.normalMiniToken++;
    this.desktopMiniNormal = false;
    this.miniMode = false;
    this.restoreMainWindowFromNormalMini(after);
    AppLog.info('Playback', '退出未置顶桌面小窗，恢复主窗口完整播放界面');
  }

  // User toggled 置顶 OFF in the TYPE_FLOAT mini window: a TYPE_FLOAT window lives on the
  // system floating layer and cannot join normal window stacking, so playback moves to the
  // non-topmost mini window (the main window shrunk to the same frame) without interruption.
  private switchFloatMiniToNormalWindow(): void {
    const d: number = this.windowDensity();
    const sw: number = this.screenWpx();
    const sh: number = this.screenHpx();
    let wpx: number = Math.round(VIDEO_MINI_WINDOW_W * d);
    let hpx: number = Math.round(VIDEO_MINI_WINDOW_H * d);
    let x: number = 0;
    let y: number = 0;
    if (this.windowState.hasVideo && this.windowState.videoW > 0 && this.windowState.videoH > 0) {
      wpx = this.windowState.videoW;
      hpx = this.windowState.videoH;
      x = this.windowState.videoX;
      y = this.windowState.videoY;
    } else {
      const def: WindowPoint = defaultVideoPosition(sw, sh, wpx, hpx);
      x = def.x;
      y = def.y;
    }
    this.videoMiniWanted = false;
    this.videoMiniFloat = false;
    this.beginNormalMiniState();
    const token: number = this.normalMiniToken;
    this.syncFloats();
    setTimeout(() => {
      if (token !== this.normalMiniToken || this.appDisappearing || !this.desktopMiniNormal) { return; }
      this.applyNormalMiniFrame(x, y, wpx, hpx);
      this.scheduleRebindMainSurface();
    }, 300);
    AppLog.info('Playback', '取消置顶：由系统悬浮小窗切换为普通窗口层叠小窗（继续播放）');
  }

  // User toggled 置顶 ON while in the non-topmost mini window: restore the main window and
  // hand playback back to the top-most TYPE_FLOAT mini window.
  private switchNormalMiniToFloatWindow(): void {
    if (this.normalMiniW > 0 && this.normalMiniH > 0) {
      this.windowState.videoX = this.normalMiniX;
      this.windowState.videoY = this.normalMiniY;
      this.windowState.videoW = this.normalMiniW;
      this.windowState.videoH = this.normalMiniH;
      this.windowState.hasVideo = true;
    }
    this.normalMiniToken++;
    this.desktopMiniNormal = false;
    this.miniMode = false;
    this.restoreMainWindowFromNormalMini();
    if (this.playingDesc === null || this.engineIsAudio()) { return; }
    if (!this.floatHostReady) {
      this.enterInAppMiniWindow();
      return;
    }
    this.videoMiniWanted = true;
    this.videoMiniNotified = '';
    this.floating.resetVideoFailure();
    this.pushFloatSnapshots();
    this.syncFloats();
    AppLog.info('Playback', '置顶小窗：切换回系统悬浮小窗（TYPE_FLOAT）');
  }

  // Fallback when the desktop float window cannot be created (or the float host is not ready):
  // the in-app mini overlay stays inside the app window.
  private enterInAppMiniWindow(): void {
    if (this.engineIsAudio()) { return; }
    const w: number = Math.max(320, Math.min(520, Math.round(this.rootW * 0.4)));
    const h: number = Math.round(w * 9 / 16);
    this.miniW = w;
    this.miniH = h;
    this.miniX = Math.max(16, this.rootW - w - 28);
    this.miniY = Math.max(16, Math.round((this.rootH - h) / 2));
    this.miniMode = true;
    this.videoMiniFloat = false;
    this.showControls = true;
    AppLog.info('Playback', '进入应用内小窗口播放：' + w + '×' + h + '，置顶=' + this.miniTopmost);
    this.applyMiniTopmost(this.miniTopmost);
  }

  // Closing the mini video window returns to the default player view and keeps playback
  // running (no stop / no interruption).
  private closeVideoMiniToPlayer(): void {
    AppLog.info('Playback', '关闭视频小窗：返回默认播放界面并继续播放');
    this.exitMiniWindow();
    if (this.playingDesc !== null) {
      this.expandPlayer();
    }
  }

  // afterRestore (optional) runs once the main window is shown again (after the minimized
  // window has been restored); used by expandMiniToFullscreen to enter fullscreen only after
  // the pre-mini geometry is back.
  private exitMiniWindow(afterRestore?: () => void): void {
    if (this.desktopMiniNormal) {
      // leaveNormalMiniWindow restores the pre-mini rect first and then runs afterRestore.
      this.leaveNormalMiniWindow(afterRestore);
      this.showControls = true;
      this.scheduleRebindMainSurface();
      this.scheduleHideControls();
      return;
    }
    if (this.videoMiniFloat || this.videoMiniWanted) {
      this.videoMiniWanted = false;
      this.videoMiniFloat = false;
      this.showControls = true;
      AppLog.info('Playback', '退出桌面级视频小窗，恢复主窗口播放画面');
      this.syncFloats();
      this.restoreMainWindowIfMinimized(afterRestore);
      this.scheduleRebindMainSurface();
      this.scheduleHideControls();
      return;
    }
    if (!this.miniMode) {
      if (afterRestore !== undefined) { afterRestore(); }
      return;
    }
    this.miniMode = false;
    this.applyMiniTopmost(false);
    this.showControls = true;
    this.scheduleHideControls();
    AppLog.info('Playback', '退出小窗口，恢复全屏播放画面');
    if (afterRestore !== undefined) { afterRestore(); }
  }

  private toggleMiniTopmost(): void {
    this.miniTopmost = !this.miniTopmost;
    if (this.videoMiniFloat || this.videoMiniWanted) {
      if (!this.miniTopmost) {
        this.switchFloatMiniToNormalWindow();
      } else {
        this.pushFloatSnapshots();
      }
    } else if (this.desktopMiniNormal) {
      if (this.miniTopmost) {
        this.switchNormalMiniToFloatWindow();
      }
    } else {
      this.applyMiniTopmost(this.miniTopmost);
    }
    this.toast(this.miniTopmost ? '小窗已置顶：保持在其他窗口之上' : '已取消小窗置顶：按普通窗口层叠，不再始终置顶');
  }

  private applyMiniTopmost(on: boolean): void {
    const w: window.Window | null = this.mainWindow();
    if (w === null) { return; }
    try {
      w.setWindowTopmost(on).then(() => {
        AppLog.info('Playback', '主窗口置顶状态：' + (on ? '已置顶' : '已取消置顶'));
      }).catch((err: BusinessError) => {
        AppLog.warn('Playback', '设置窗口置顶失败（code=' + (err.code === undefined ? 0 : err.code) + '）：' +
          (err.message === undefined ? '' : err.message));
      });
    } catch (e) {
      AppLog.warn('Playback', '调用窗口置顶接口异常');
    }
  }

  private beginMiniDrag(): void {
    this.miniDragX = this.miniX;
    this.miniDragY = this.miniY;
    this.hideToken++;
    if (this.desktopMiniNormal) {
      this.normalDragX = this.normalMiniX;
      this.normalDragY = this.normalMiniY;
    }
  }

  private updateMiniDrag(dx: number, dy: number): void {
    if (this.desktopMiniNormal) {
      const d: number = this.windowDensity();
      const sw: number = this.screenWpx();
      const sh: number = this.screenHpx();
      let x: number = Math.round(this.normalDragX + dx * d);
      let y: number = Math.round(this.normalDragY + dy * d);
      const maxX: number = Math.max(0, sw - this.normalMiniW);
      const maxY: number = Math.max(0, sh - this.normalMiniH);
      if (x < 0) { x = 0; }
      if (x > maxX) { x = maxX; }
      if (y < 0) { y = 0; }
      if (y > maxY) { y = maxY; }
      if (x === this.normalMiniX && y === this.normalMiniY) { return; }
      this.normalMiniX = x;
      this.normalMiniY = y;
      const mw: window.Window | null = this.mainWindow();
      if (mw !== null) {
        try {
          const mp: Promise<void> = mw.moveWindowTo(x, y);
          if (mp !== undefined && mp !== null) {
            mp.catch((err: BusinessError) => {
              // ignore transient move failures while dragging
            });
          }
        } catch (e) {
          // ignore
        }
      }
      return;
    }
    let x: number = this.miniDragX + dx;
    let y: number = this.miniDragY + dy;
    const maxX: number = Math.max(0, this.rootW - this.miniW);
    const maxY: number = Math.max(0, this.rootH - this.miniH);
    if (x < 0) { x = 0; }
    if (x > maxX) { x = maxX; }
    if (y < 0) { y = 0; }
    if (y > maxY) { y = maxY; }
    this.miniX = Math.round(x);
    this.miniY = Math.round(y);
  }

  private beginMiniResize(): void {
    this.miniResizeW = this.miniW;
    this.miniResizeH = this.miniH;
    this.hideToken++;
    if (this.desktopMiniNormal) {
      this.normalResizeW = this.normalMiniW;
      this.normalResizeH = this.normalMiniH;
    }
  }

  private updateMiniResize(dx: number, dy: number): void {
    if (this.desktopMiniNormal) {
      const d: number = this.windowDensity();
      const sw: number = this.screenWpx();
      const sh: number = this.screenHpx();
      const minW: number = Math.round(VIDEO_MINI_MIN_W * d);
      const maxW: number = Math.max(minW, Math.min(Math.round(VIDEO_MINI_MAX_W * d), sw - 16,
        sw - this.normalMiniX));
      const maxH: number = Math.max(Math.round(VIDEO_MINI_MIN_H * d), sh - this.normalMiniY);
      let w: number = this.normalResizeW + dx * d;
      if (Math.abs(dy) > Math.abs(dx)) {
        w = (this.normalResizeH + dy * d) * 16 / 9;
      }
      if (w < minW) { w = minW; }
      if (w > maxW) { w = maxW; }
      let h: number = Math.round(w * 9 / 16);
      if (h > maxH) {
        h = maxH;
        w = Math.round(h * 16 / 9);
      }
      w = Math.round(w);
      h = Math.round(h);
      if (w === this.normalMiniW && h === this.normalMiniH) { return; }
      this.normalMiniW = w;
      this.normalMiniH = h;
      this.miniW = Math.round(w / d);
      this.miniH = Math.round(h / d);
      const mw: window.Window | null = this.mainWindow();
      if (mw !== null) {
        try {
          const rp: Promise<void> = mw.resize(w, h);
          if (rp !== undefined && rp !== null) {
            rp.catch((err: BusinessError) => {
              // ignore transient resize failures while dragging
            });
          }
        } catch (e) {
          // ignore
        }
      }
      return;
    }
    const maxW: number = Math.max(240, this.rootW - this.miniX);
    const maxH: number = Math.max(135, this.rootH - this.miniY);
    let w: number = this.miniResizeW + dx;
    let h: number = w * 9 / 16;
    if (Math.abs(dy) > Math.abs(dx)) {
      h = this.miniResizeH + dy;
      w = h * 16 / 9;
    }
    if (w < 240) { w = 240; h = w * 9 / 16; }
    if (h < 135) { h = 135; w = h * 16 / 9; }
    if (w > maxW) { w = maxW; h = w * 9 / 16; }
    if (h > maxH) { h = maxH; w = h * 16 / 9; }
    this.miniW = Math.round(w);
    this.miniH = Math.round(h);
  }

  // Persists the geometry of the non-topmost mini window after a drag / resize gesture ended.
  private finishMiniDragResize(): void {
    if (!this.desktopMiniNormal) { return; }
    const mw: window.Window | null = this.mainWindow();
    if (mw !== null) {
      try {
        const r: window.Rect = mw.getWindowProperties().windowRect;
        if (r.width > 0 && r.height > 0) {
          this.normalMiniX = Math.round(r.left);
          this.normalMiniY = Math.round(r.top);
          this.normalMiniW = Math.round(r.width);
          this.normalMiniH = Math.round(r.height);
        }
      } catch (e) {
        // keep the tracked geometry
      }
    }
    this.windowState.videoX = this.normalMiniX;
    this.windowState.videoY = this.normalMiniY;
    this.windowState.videoW = this.normalMiniW;
    this.windowState.videoH = this.normalMiniH;
    this.windowState.hasVideo = true;
    this.persistWindowState();
  }

  // ---- fullscreen playback (icon button / double click / Enter key) ----

  private toggleFullscreen(): void {
    if (this.engineIsAudio() || this.playingDesc === null || !this.playerOpen || this.playerMinimized) { return; }
    if (this.miniMode || this.desktopMiniNormal || this.videoMiniFloat) { return; }
    this.setVideoFullscreen(!this.videoFullscreen);
  }

  private captureWindowRect(w: window.Window): window.Rect | null {
    try {
      const r: window.Rect = w.getWindowProperties().windowRect;
      if (r !== undefined && r !== null && r.width > 0 && r.height > 0) {
        const copy: window.Rect = { left: r.left, top: r.top, width: r.width, height: r.height };
        return copy;
      }
    } catch (e) {
      // window rect unavailable on this build
    }
    return null;
  }

  private setVideoFullscreen(on: boolean): void {
    if (this.videoFullscreen === on) { return; }
    const valid: boolean = this.playingDesc !== null && !this.engineIsAudio();
    this.videoFullscreen = on && valid;
    this.fullscreenRestoreSeq++;
    if (!valid) { return; }
    const w: window.Window | null = this.mainWindow();
    if (w === null) {
      AppLog.warn('Playback', '全屏切换跳过：未取得主窗口引用');
      return;
    }
    const seq: number = this.fullscreenRestoreSeq;
    if (on) {
      // Remember the pre-fullscreen window geometry so exiting fullscreen restores the exact
      // size / position.
      if (this.fullscreenRestoreRect === null) {
        this.fullscreenRestoreRect = this.captureWindowRect(w);
        if (this.fullscreenRestoreRect !== null) {
          AppLog.info('Playback', '记录全屏前窗口尺寸：' + this.fullscreenRestoreRect.width + '×' +
            this.fullscreenRestoreRect.height + '，位置 ' + this.fullscreenRestoreRect.left + ',' +
            this.fullscreenRestoreRect.top + '，状态 ' + this.windowStatusLabel(w));
        } else {
          AppLog.warn('Playback', '记录全屏前窗口尺寸失败：windowRect 不可用，退出全屏将无法还原尺寸');
        }
      }
      this.applyFullscreenChrome(w, true);
      this.applyFullscreenFrame(w, seq, 0);
      this.showControls = true;
      this.scheduleHideControls();
      this.focusPlaybackRoot();
      this.toast('已进入全屏播放：双击画面或按 Enter / Esc 退出');
      AppLog.info('Playback', '进入全屏播放');
    } else {
      const saved: window.Rect | null = this.fullscreenRestoreRect;
      this.fullscreenRestoreRect = null;
      AppLog.info('Playback', '退出全屏播放：目标尺寸 ' + (saved === null ? '未记录' : saved.width + '×' +
        saved.height + '，位置 ' + saved.left + ',' + saved.top) + '，当前状态 ' + this.windowStatusLabel(w));
      this.restoreAfterFullscreen(w, saved, seq);
      this.showControls = true;
      this.toast('已退出全屏播放');
    }
  }

  private windowStatusOf(w: window.Window): window.WindowStatusType | null {
    try {
      return w.getWindowStatus();
    } catch (e) {
      return null;
    }
  }

  private windowStatusLabel(w: window.Window): string {
    const st: window.WindowStatusType | null = this.windowStatusOf(w);
    if (st === null) { return '未知'; }
    return '' + st;
  }

  // Fullscreen only toggles the window decoration (title bar). v2.8: setWindowLayoutFullScreen
  // and setWindowSystemBarEnable are no longer called — on this desktop the former could
  // leave the window in a non-floating state, after which resize() / moveWindowTo() are
  // rejected (1300002) and recover() is unsupported (801), so exiting fullscreen could not
  // restore the pre-fullscreen size. The window itself is resized in applyFullscreenFrame.
  private applyFullscreenChrome(w: window.Window, on: boolean): void {
    try {
      w.setWindowDecorVisible(!on);
    } catch (e) {
      AppLog.warn('Playback', '切换窗口标题栏失败（' + (on ? '隐藏' : '显示') + '）：' + this.errText(e as Object));
    }
  }

  // Fullscreen geometry is applied explicitly on the floating window: move to (0,0) first and
  // then resize to the display size (kept within the window size limits reported by the
  // system). The maximize() / recover() APIs are never used because recover() is unsupported
  // on this desktop. Each failure is logged and retried up to 3 times.
  private applyFullscreenFrame(w: window.Window, seq: number, attempt: number): void {
    if (seq !== this.fullscreenRestoreSeq || this.appDisappearing) { return; }
    const sw: number = this.screenWpx();
    const sh: number = this.screenHpx();
    if (sw <= 0 || sh <= 0) { return; }
    const st0: window.WindowStatusType | null = this.windowStatusOf(w);
    if ((st0 === window.WindowStatusType.MAXIMIZE || st0 === window.WindowStatusType.FULL_SCREEN) && attempt === 0) {
      AppLog.info('Playback', '全屏前窗口处于最大化 / 全屏状态（' + st0 + '），先尝试恢复悬浮状态');
      try {
        const rp: Promise<void> = w.recover();
        if (rp !== undefined && rp !== null) {
          rp.then(() => {
            this.applyFullscreenFrame(w, seq, 1);
          }).catch((err: BusinessError) => {
            AppLog.warn('Playback', '恢复悬浮状态不可用（' + this.errText(err as Object) + '），继续显式调整窗口尺寸');
            this.applyFullscreenFrame(w, seq, 1);
          });
          return;
        }
      } catch (e) {
        AppLog.warn('Playback', '调用恢复悬浮状态异常：' + this.errText(e as Object));
      }
    }
    let tw: number = sw;
    let th: number = sh;
    try {
      const lim: window.WindowLimits = w.getWindowLimits();
      if (lim !== undefined && lim !== null) {
        if (lim.maxWidth !== undefined && lim.maxWidth > 0 && lim.maxWidth < tw) { tw = lim.maxWidth; }
        if (lim.maxHeight !== undefined && lim.maxHeight > 0 && lim.maxHeight < th) { th = lim.maxHeight; }
        if (attempt === 0) {
          AppLog.info('Playback', '全屏窗口尺寸：系统上限 ' + (lim.maxWidth === undefined ? 0 : lim.maxWidth) + '×' +
            (lim.maxHeight === undefined ? 0 : lim.maxHeight) + '，屏幕 ' + sw + '×' + sh + '，使用 ' + tw + '×' + th);
        }
      }
    } catch (e) {
      // window limits unavailable: use the display size
    }
    try {
      const mp: Promise<void> = w.moveWindowTo(0, 0);
      if (mp === undefined || mp === null) { return; }
      mp.then(() => {
        return w.resize(tw, th);
      }).then(() => {
        if (seq !== this.fullscreenRestoreSeq) { return; }
        const r: window.Rect | null = this.captureWindowRect(w);
        AppLog.info('Playback', '全屏播放：窗口已铺满屏幕 ' + tw + '×' + th + ' px' +
          (r !== null ? '（实际 ' + r.width + '×' + r.height + '，位置 ' + r.left + ',' + r.top + '）' : '') +
          '，状态 ' + this.windowStatusLabel(w));
      }).catch((err: BusinessError) => {
        AppLog.warn('Playback', '设置全屏窗口尺寸失败（第 ' + (attempt + 1) + ' 次）：' + this.errText(err as Object));
        if (attempt < 2) {
          setTimeout(() => {
            this.applyFullscreenFrame(w, seq, attempt + 1);
          }, 240);
        }
      });
    } catch (e) {
      AppLog.warn('Playback', '调用全屏窗口尺寸接口异常：' + this.errText(e as Object));
    }
  }

  private rectsNear(a: window.Rect | null, b: window.Rect): boolean {
    if (a === null) { return false; }
    return Math.abs(a.left - b.left) <= 2 && Math.abs(a.top - b.top) <= 2 &&
      Math.abs(a.width - b.width) <= 2 && Math.abs(a.height - b.height) <= 2;
  }

  // Restores the windowed chrome, verifies that the window really returned to the
  // pre-fullscreen geometry and explicitly resizes / moves it back if the desktop kept the
  // fullscreen frame. Retries a few times and gives up as soon as the window entered a mini
  // window or another fullscreen transition (fullscreenRestoreSeq changes).
  private restoreAfterFullscreen(w: window.Window, saved: window.Rect | null, seq: number): void {
    this.applyFullscreenChrome(w, false);
    if (saved !== null && saved.width > 0 && saved.height > 0) {
      this.applyFullscreenRestoreRect(w, saved, seq, 0);
    } else {
      AppLog.warn('Playback', '退出全屏：未记录全屏前尺寸，跳过窗口矩形还原');
    }
    this.scheduleRebindMainSurface();
  }

  private applyFullscreenRestoreRect(w: window.Window, saved: window.Rect, seq: number, attempt: number): void {
    setTimeout(() => {
      if (seq !== this.fullscreenRestoreSeq || this.appDisappearing) { return; }
      if (this.miniMode || this.desktopMiniNormal || this.videoMiniFloat || this.videoMiniWanted) { return; }
      const cur: window.Rect | null = this.captureWindowRect(w);
      if (this.rectsNear(cur, saved)) {
        if (attempt === 0) {
          AppLog.info('Playback', '退出全屏：窗口已回到全屏前尺寸 ' + saved.width + '×' + saved.height +
            '，位置 ' + saved.left + ',' + saved.top);
        }
        return;
      }
      const st: window.WindowStatusType | null = this.windowStatusOf(w);
      if (attempt === 0) {
        AppLog.info('Playback', '退出全屏：当前窗口 ' +
          (cur === null ? '未知' : cur.width + '×' + cur.height + ' @' + cur.left + ',' + cur.top) +
          '，状态 ' + (st === null ? '未知' : st) + ' → 恢复为 ' + saved.width + '×' + saved.height +
          ' @' + saved.left + ',' + saved.top);
      }
      if (st === window.WindowStatusType.MAXIMIZE || st === window.WindowStatusType.FULL_SCREEN) {
        try {
          const rp: Promise<void> = w.recover();
          if (rp !== undefined && rp !== null) {
            rp.catch((err: BusinessError) => {
              // ignore: the explicit resize below still retries
            });
          }
        } catch (e) {
          // ignore
        }
      }
      try {
        const rp: Promise<void> = w.resize(saved.width, saved.height);
        if (rp !== undefined && rp !== null) {
          rp.then(() => {
            return w.moveWindowTo(saved.left, saved.top);
          }).then(() => {
            AppLog.info('Playback', '退出全屏：已恢复全屏前窗口尺寸 ' + saved.width + '×' + saved.height +
              '，位置 ' + saved.left + ',' + saved.top);
          }).catch((err: BusinessError) => {
            AppLog.warn('Playback', '恢复全屏前窗口尺寸失败（第 ' + (attempt + 1) + ' 次）：' + this.errText(err as Object));
          });
        }
      } catch (e) {
        // ignore
      }
      if (attempt < 4) {
        const next: number = attempt + 1;
        setTimeout(() => {
          this.applyFullscreenRestoreRect(w, saved, seq, next);
        }, 260);
      }
    }, attempt === 0 ? 200 : 0);
  }

  // Expanding a mini window (expand icon, double click or Enter while a mini window is active)
  // returns to the main player window and enters fullscreen playback without stopping playback.
  private expandMiniToFullscreen(): void {
    if (this.playingDesc === null || this.engineIsAudio()) { return; }
    const fromFloat: boolean = this.videoMiniFloat || this.videoMiniWanted;
    const fromNormal: boolean = this.desktopMiniNormal;
    const fromInApp: boolean = this.miniMode && !fromNormal;
    if (!fromFloat && !fromNormal && !fromInApp) { return; }
    this.miniExpandToken++;
    const token: number = this.miniExpandToken;
    AppLog.info('Playback', '小窗展开：返回主窗口并进入全屏播放');
    const enterFullscreen: (delayMs: number) => void = (delayMs: number): void => {
      setTimeout(() => {
        if (token !== this.miniExpandToken || this.appDisappearing || this.playingDesc === null) { return; }
        if (this.miniMode || this.desktopMiniNormal || this.videoMiniFloat || this.videoMiniWanted) { return; }
        if (!this.playerOpen || this.playerMinimized) { return; }
        this.setVideoFullscreen(true);
      }, delayMs);
    };
    if (fromFloat) {
      // The TYPE_FLOAT mini window minimized the main window: exitMiniWindow runs the callback
      // only after the main window is shown and its pre-mini rect is restored, so the saved
      // fullscreen rect is the normal window size (exiting fullscreen returns to it).
      this.exitMiniWindow(() => {
        if (token === this.miniExpandToken) { enterFullscreen(160); }
      });
      this.expandPlayer();
      return;
    }
    if (fromNormal) {
      // Non-topmost mini window: wait until the main window rect is restored, then fullscreen.
      this.exitMiniWindow(() => {
        if (token === this.miniExpandToken) { enterFullscreen(160); }
      });
      return;
    }
    this.exitMiniWindow();
    enterFullscreen(160);
  }

  private focusPlaybackRoot(): void {
    setTimeout(() => {
      try {
        focusControl.requestFocus('kgdPlayerRoot');
      } catch (e) {
        // focus request is best-effort
      }
    }, 80);
  }

  // Enter (main keyboard / numpad) toggles fullscreen playback while the video player is open;
  // in a mini window it expands to fullscreen. Esc exits fullscreen playback.
  private onRootKeyEvent(event: KeyEvent): void {
    if (event.type !== KeyType.Down) { return; }
    if (!this.playerOpen || this.playingDesc === null || this.engineIsAudio() || this.playerMinimized) { return; }
    const code: number = event.keyCode;
    const isEnter: boolean = code === 2054 || code === 2119;
    if (this.miniMode || this.desktopMiniNormal || this.videoMiniFloat) {
      if (isEnter) {
        this.expandMiniToFullscreen();
        try {
          event.stopPropagation();
        } catch (e) {
          // ignore
        }
      }
      return;
    }
    if (isEnter) {
      this.toggleFullscreen();
      try {
        event.stopPropagation();
      } catch (e) {
        // ignore
      }
      return;
    }
    if (code === 2070 && this.videoFullscreen) {
      this.setVideoFullscreen(false);
      try {
        event.stopPropagation();
      } catch (e) {
        // ignore
      }
    }
  }

  // ---- LAN casting (视频投放) ----

  private toggleCastPanel(): void {
    this.showCastPanel = !this.showCastPanel;
    if (this.showCastPanel) {
      this.showTrackPanel = false;
      this.showDebug = false;
      this.showQualityPanel = false;
      this.showAspectPanel = false;
      this.showPlaylistPanel = false;
      this.showControls = true;
      this.hideToken++;
      this.scanCastDevices();
    } else {
      this.scheduleHideControls();
    }
  }

  private async scanCastDevices(): Promise<void> {
    if (this.castScanning) { return; }
    this.castScanning = true;
    this.castStatus = '正在局域网内搜索支持投放的设备…';
    try {
      const list: CastDevice[] = await discoverCastDevices(3000);
      this.castDevices = list;
      this.castStatus = list.length > 0 ? '发现 ' + list.length + ' 台设备，点击「投放」发送当前视频' :
        '未发现支持 DLNA 投放的设备：请确认电视 / 手机 / 平板 / 电脑与设备在同一局域网，并已开启投屏或 DLNA 接收功能';
    } catch (e) {
      this.castDevices = [];
      this.castStatus = '搜索投放设备失败';
    }
    this.castScanning = false;
  }

  private activeCastDevice(): CastDevice | null {
    for (let i = 0; i < this.castDevices.length; i++) {
      if (this.castDevices[i].id === this.castDeviceId) { return this.castDevices[i]; }
    }
    return null;
  }

  private async castCurrentTo(dev: CastDevice): Promise<void> {
    const d: PlaybackDescriptor | null = this.playingDesc;
    if (d === null) {
      this.toast('当前没有正在播放的视频');
      return;
    }
    if (d.isAudio) {
      this.toast('投放仅支持视频');
      return;
    }
    if (!isCastableUrl(d.url)) {
      this.castStatus = '当前视频为本地文件或地址无法被局域网设备访问，无法直接投放';
      return;
    }
    this.castStatus = '正在投放到「' + dev.name + '」…';
    const ok: boolean = await castPlay(dev, d.url, d.title, d.isHls);
    if (ok) {
      this.castDeviceId = dev.id;
      this.castDeviceName = dev.name;
      this.castStatus = '已投放到「' + dev.name + '」，视频已在设备上播放（本机已暂停）';
      AppLog.info('Cast', '投放成功：' + dev.name + ' · ' + dev.controlUrl);
      const e: PlayerEngine | null = this.engine;
      if (e !== null && this.playState === 'playing') { e.pause(); }
    } else {
      this.castStatus = '投放到「' + dev.name + '」失败：设备未接受该播放地址（可能不支持此格式或 AVTransport 控制）';
      AppLog.warn('Cast', '投放失败：' + dev.name);
    }
  }

  private async stopCasting(): Promise<void> {
    if (this.castDeviceId.length === 0) { return; }
    const dev: CastDevice | null = this.activeCastDevice();
    if (dev !== null) {
      try {
        await castControl(dev, 'Stop');
      } catch (e) {
        // ignore
      }
    }
    this.castDeviceId = '';
    this.castDeviceName = '';
    this.castStatus = '已停止投放';
    AppLog.info('Cast', '已停止投放');
  }

  private onTrackTap(t: TrackInfo): void {
    const e: PlayerEngine | null = this.engine;
    if (e === null) { return; }
    if (t.type === 2) {
      if (t.selected) {
        e.deselectSubtitle(t.index);
      } else {
        e.selectTrack(t.index);
      }
    } else {
      e.selectTrack(t.index);
    }
    this.showTrackPanel = false;
    this.scheduleHideControls();
  }

  // ------------------------------------------------------------------ minimize / floating bar

  private minimizePlayer(): void {
    if (this.playingDesc === null) { return; }
    if (this.videoFullscreen) {
      this.setVideoFullscreen(false);
    }
    if (this.desktopMiniNormal) {
      this.leaveNormalMiniWindow();
    }
    this.ensureFloatingPositions();
    this.playerMinimized = true;
    if (this.videoMiniWanted || this.videoMiniFloat) {
      this.videoMiniWanted = false;
      this.videoMiniFloat = false;
    }
    if (this.miniMode) {
      this.miniMode = false;
      this.applyMiniTopmost(false);
    }
    this.showTrackPanel = false;
    this.showDebug = false;
    this.showQualityPanel = false;
    this.showAspectPanel = false;
    this.showControls = true;
    this.hideToken++;
    this.floating.resetBarFailure();
    AppLog.info('Playback', '最小化播放器：显示系统级悬浮小条并最小化主窗口（桌面仅保留悬浮窗与桌面歌词）');
    this.pushFloatSnapshots();
    this.syncFloats();
  }

  private expandPlayer(): void {
    if (this.playingDesc === null) { return; }
    this.playerOpen = true;
    this.playerMinimized = false;
    this.floatFallbackActive = false;
    if (this.videoMiniWanted || this.videoMiniFloat) {
      this.videoMiniWanted = false;
      this.videoMiniFloat = false;
      this.scheduleRebindMainSurface();
    }
    if (this.desktopMiniNormal) {
      this.leaveNormalMiniWindow();
    }
    if (this.miniMode) {
      this.miniMode = false;
      this.applyMiniTopmost(false);
    }
    this.showControls = true;
    this.showTrackPanel = false;
    this.showDebug = false;
    this.showQualityPanel = false;
    this.showAspectPanel = false;
    AppLog.info('Playback', '展开播放器：收起系统悬浮小条并回到主窗口画面');
    this.focusPlaybackRoot();
    this.syncFloats();
    this.scheduleHideControls();
  }

  private closeOverlay(): void {
    this.minimizePlayer();
  }

  // "收起" on the now-playing (audio) page: collapses the player page back to the previous
  // page (the page the user came from — library / list / etc.) WITHOUT minimizing the player
  // into the floating bar. Playback keeps running in the background; a compact "正在播放" bar
  // at the bottom of the main page (and tapping the playing item again) reopens the player.
  private collapsePlayer(): void {
    if (this.playingDesc === null) { return; }
    if (!this.playingDesc.isAudio) {
      // Video needs its XComponent surface while playing; keep the existing minimize path.
      this.minimizePlayer();
      return;
    }
    if (this.desktopMiniNormal) {
      this.leaveNormalMiniWindow();
    }
    this.playerOpen = false;
    this.playerMinimized = false;
    this.floatFallbackActive = false;
    this.showTrackPanel = false;
    this.showDebug = false;
    this.showQualityPanel = false;
    this.showAspectPanel = false;
    this.hideToken++;
    this.showControls = true;
    AppLog.info('Playback', '收起播放器：回到上一级界面（后台继续播放，不触发最小化悬浮条）');
    this.syncFloats();
  }

  private reopenPlayer(): void {
    if (this.playingDesc === null) { return; }
    this.expandPlayer();
  }

  private stopAndClosePlayer(): void {
    const d: PlaybackDescriptor | null = this.playingDesc;
    if (d !== null) {
      this.reportPlayback(true, false, false, false);
      AppLog.info('Playback', '停止播放：item=' + d.itemId + ' provider=' + d.provider);
    }
    if (this.videoFullscreen) {
      this.setVideoFullscreen(false);
    }
    if (this.desktopMiniNormal) {
      this.leaveNormalMiniWindow();
    }
    const e: PlayerEngine | null = this.engine;
    if (e !== null) {
      e.stop().catch(() => {
        // ignore stop failures
      });
      e.clearSurface();
    }
    this.playerOpen = false;
    this.playerMinimized = false;
    this.floatFallbackActive = false;
    this.lyricFallbackActive = false;
    this.videoMiniWanted = false;
    this.videoMiniFloat = false;
    this.miniSurfaceId = '';
    this.miniSurfacePxW = 0;
    this.miniSurfacePxH = 0;
    this.playingDesc = null;
    this.playingItem = null;
    this.transcodeOffsetMs = 0;
    this.playState = 'idle';
    this.playStage = FallbackStages.DIRECT;
    this.playbackError = '';
    this.tracks = [];
    this.subtitleText = '';
    this.showTrackPanel = false;
    this.showDebug = false;
    this.showAspectPanel = false;
    this.showPlaylistPanel = false;
    this.showCastPanel = false;
    this.episodeList = [];
    this.playlistLoading = false;
    this.playlistToken++;
    this.castDeviceId = '';
    this.castDeviceName = '';
    this.castDevices = [];
    this.castStatus = '';
    if (this.miniMode) {
      this.miniMode = false;
      this.applyMiniTopmost(false);
    }
    this.nowLyrics = [];
    this.lyricIndex = -1;
    this.lyricsNote = '';
    this.lyricsLoading = false;
    this.speedRate = 1;
    this.posMs = 0;
    this.durMs = 0;
    this.sliderValue = 0;
    this.showControls = true;
    this.playQueue = [];
    this.queueIndex = -1;
    this.startReported = false;
    this.serverTried = false;
    this.localSoftTried = false;
    this.pendingStart = false;
    this.showQualityPanel = false;
    this.attachedSurfaceId = '';
    this.mainSurfaceId = '';
    this.videoSurfacePxW = 0;
    this.videoSurfacePxH = 0;
    this.hideToken++;
    this.stopPlaybackKeepAlive();
    AppLog.info('Playback', '已停止并关闭播放器');
    this.syncFloats();
  }

  // ---- background keep-alive: keeps the process alive (and the system float windows owned
  // and destroyable) while audio / video plays, even if the main window is minimized. ----
  private startPlaybackKeepAlive(): void {
    if (this.keepAliveOn || this.keepAliveBusy || this.appDisappearing) { return; }
    this.keepAliveBusy = true;
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    const info: wantAgent.WantAgentInfo = {
      wants: [{ bundleName: 'com.kgd.kgdplayer', abilityName: 'EntryAbility' }],
      operationType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    wantAgent.getWantAgent(info).then((agent: WantAgent) => {
      return backgroundTaskManager.startBackgroundRunning(ctx, backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK, agent);
    }).then(() => {
      this.keepAliveOn = true;
      this.keepAliveBusy = false;
      AppLog.info('Playback', '已启动后台播放长时任务（音频播放保活）');
    }).catch((err: BusinessError) => {
      this.keepAliveBusy = false;
      AppLog.warn('Playback', '启动后台保活失败（不影响播放）：' + (err.message === undefined ? '' : err.message) +
        '（' + (err.code === undefined ? 0 : err.code) + '）');
    });
  }

  private stopPlaybackKeepAlive(): void {
    if (!this.keepAliveOn) { return; }
    this.keepAliveOn = false;
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      backgroundTaskManager.stopBackgroundRunning(ctx).then(() => {
        AppLog.info('Playback', '已停止后台播放长时任务');
      }).catch((err: BusinessError) => {
        AppLog.warn('Playback', '停止后台保活失败：' + (err.message === undefined ? '' : err.message));
      });
    } catch (e) {
      // ignore
    }
  }

  // ---- video quality (server-side transcode caps) ----
  private pickVideoQuality(id: string): void {
    const next: string = normalizeVideoQuality(id);
    const item: MediaItem | null = this.playingItem;
    const d: PlaybackDescriptor | null = this.playingDesc;
    AppLog.info('Playback', '选择视频画质：' + videoQualityLabel(next) + '（' + videoQualityDetail(next) + '）');
    this.setVideoQuality = next;
    this.pushSettings();
    this.showQualityPanel = false;
    if (d === null || item === null || d.isAudio) {
      this.toast('画质已设为 ' + videoQualityLabel(next) + '，将在下次服务端转码时生效');
      return;
    }
    const isLocal: boolean = d.provider === Providers.LOCAL || d.sourceId === 'local' || d.url.length === 0;
    if (isLocal) {
      this.toast('本地文件由系统直接解码，画质设置仅作用于在线视频的服务端转码');
      return;
    }
    if (!d.canTranscode) {
      this.toast('画质已设为 ' + videoQualityLabel(next) + '，当前条目不支持服务端转码');
      return;
    }
    // Restart through the server transcode path so the new resolution / bitrate caps apply
    // (server-side hardware transcode when the server has hardware encoding enabled). Keep
    // the current playback position: Emby starts the new transcode there (StartTimeTicks).
    this.toast('正在按 ' + videoQualityLabel(next) + ' 重新请求服务端转码…');
    this.startPlayback(item, true, true, Math.round(this.posMs));
  }

  private playFromDetail(transcode: boolean): void {
    const item: MediaItem | null = this.detailItem;
    this.closeDetail();
    if (item === null) { return; }
    this.startPlayback(item, transcode, transcode);
  }

  // ---- video aspect ratio (original / fill / tile / stretch) ----
  private toggleAspectPanel(): void {
    this.showAspectPanel = !this.showAspectPanel;
    if (this.showAspectPanel) {
      this.showTrackPanel = false;
      this.showDebug = false;
      this.showQualityPanel = false;
      this.showPlaylistPanel = false;
      this.showCastPanel = false;
      this.hideToken++;
      this.showControls = true;
    } else {
      this.scheduleHideControls();
    }
  }

  private pickVideoAspect(id: string): void {
    const next: string = normalizeVideoAspect(id);
    this.setVideoAspect = next;
    this.pushSettings();
    this.showAspectPanel = false;
    const e: PlayerEngine | null = this.engine;
    if (e !== null) {
      e.configureAspect(next);
    }
    AppLog.info('Playback', '视频画面比例切换为：' + videoAspectLabel(next) + '（' + videoAspectDetail(next) + '）');
    const info: VideoAspectInfo = videoAspectInfo(next);
    this.toast('画面比例：' + info.label);
    this.scheduleHideControls();
  }

  // XComponent area changed (vp -> px): remember the real surface size so the in-app
  // renderer can compute the original/fill/tile/stretch geometry and re-attach the surface
  // when the window is resized.
  private onVideoSurfaceArea(wVp: number, hVp: number): void {
    let wPx: number = Math.round(vp2px(wVp));
    let hPx: number = Math.round(vp2px(hVp));
    if (wPx <= 0 || hPx <= 0) { return; }
    if (wPx === this.videoSurfacePxW && hPx === this.videoSurfacePxH) { return; }
    this.videoSurfacePxW = wPx;
    this.videoSurfacePxH = hPx;
    if (this.videoMiniFloat) { return; }
    const e: PlayerEngine | null = this.engine;
    if (e !== null && this.attachedSurfaceId.length > 0) {
      e.attachSurface(this.attachedSurfaceId, wPx, hPx);
    }
  }

  // Surface reported directly by XComponentController.onSurfaceCreated().
  private onSurfaceReady(surfaceId: string): void {
    if (surfaceId === undefined || surfaceId.length === 0) { return; }
    this.mainSurfaceId = surfaceId;
    if (this.videoMiniFloat && this.miniSurfaceId.length > 0) {
      // The desktop mini window owns the video output; only remember the main surface.
      return;
    }
    if (surfaceId === this.attachedSurfaceId) { return; }
    const e: PlayerEngine | null = this.engine;
    if (e === null) { return; }
    this.attachedSurfaceId = surfaceId;
    try {
      // wPx / hPx = the real XComponent pixel size when known; the in-app renderer uses it
      // to lay out the frame according to the selected aspect mode (original / fill / tile /
      // stretch). 0 lets the native renderer fall back to the video frame size.
      e.attachSurface(surfaceId, this.videoSurfacePxW, this.videoSurfacePxH);
      AppLog.info('Playback', 'XComponent onSurfaceCreated 已取得视频 Surface 并交给播放引擎（' +
        this.videoSurfacePxW + '×' + this.videoSurfacePxH + ' px）');
    } catch (err) {
      AppLog.warn('Playback', '绑定视频 Surface 失败：' + this.errText(err as Object));
    }
  }

  // Surface of the desktop video mini window (reported by pages/VideoMini).
  private onVideoMiniSurface(sid: string, wPx: number, hPx: number): void {
    if (sid === undefined || sid.length === 0) { return; }
    if (!this.videoMiniWanted && !this.videoMiniFloat) { return; }
    const changed: boolean = sid !== this.miniSurfaceId || wPx !== this.miniSurfacePxW || hPx !== this.miniSurfacePxH;
    this.miniSurfaceId = sid;
    this.miniSurfacePxW = wPx;
    this.miniSurfacePxH = hPx;
    const e: PlayerEngine | null = this.engine;
    if (e === null || this.engineIsAudio()) { return; }
    if (!changed && sid === this.attachedSurfaceId) { return; }
    this.attachedSurfaceId = sid;
    try {
      e.attachSurface(sid, wPx, hPx);
      AppLog.info('Playback', '桌面级视频小窗 Surface 已绑定（' + sid + '，' + wPx + '×' + hPx + ' px）');
    } catch (err) {
      AppLog.warn('Playback', '绑定桌面级视频小窗 Surface 失败：' + this.errText(err as Object));
    }
  }

  // Geometry report of the desktop video mini window after a drag / resize (global px).
  private onVideoGeometryReport(cmd: string, x: number, y: number, w: number, h: number): void {
    if (w <= 0 || h <= 0) { return; }
    this.windowState.videoX = Math.round(x);
    this.windowState.videoY = Math.round(y);
    this.windowState.videoW = Math.round(w);
    this.windowState.videoH = Math.round(h);
    this.windowState.hasVideo = true;
    this.store.saveWindowState(this.windowState);
    if (cmd === FloatCommands.VIDEO_RESIZE_END) {
      AppLog.info('Float', '视频小窗尺寸已保存：' + Math.round(w) + '×' + Math.round(h) + ' px，位置 ' +
        Math.round(x) + ',' + Math.round(y));
    } else {
      AppLog.info('Float', '视频小窗位置已保存：' + Math.round(x) + ',' + Math.round(y) + ' px');
    }
  }

  private scheduleRebindMainSurface(): void {
    setTimeout(() => {
      if (this.appDisappearing || this.videoMiniFloat) { return; }
      this.rebindMainSurface();
    }, 220);
  }

  private rebindMainSurface(): void {
    const e: PlayerEngine | null = this.engine;
    if (e === null) { return; }
    let sid: string = this.mainSurfaceId;
    try {
      const cur: string = this.xController.getXComponentSurfaceId();
      if (cur !== undefined && cur !== null && cur.length > 0) { sid = cur; }
    } catch (err) {
      // keep the last known main surface id
    }
    if (sid.length === 0) {
      this.surfaceRetryCount = 0;
      this.tryAttachSurface();
      return;
    }
    this.mainSurfaceId = sid;
    this.attachedSurfaceId = sid;
    try {
      e.attachSurface(sid, this.videoSurfacePxW, this.videoSurfacePxH);
      AppLog.info('Playback', '视频画面已重新绑定回主窗口 Surface（' + sid + '，' +
        this.videoSurfacePxW + '×' + this.videoSurfacePxH + ' px）');
    } catch (err) {
      AppLog.warn('Playback', '重新绑定主窗口视频 Surface 失败：' + this.errText(err as Object));
    }
  }

  // Called from XComponent onLoad / onAreaChange: polls the surface id for a short while
  // because the XComponent may report load before its surface is laid out.
  private onVideoSurfaceLoaded(): void {
    this.surfaceRetryCount = 0;
    this.tryAttachSurface();
  }

  private tryAttachSurface(): void {
    let id: string = '';
    try {
      id = this.xController.getXComponentSurfaceId();
    } catch (e) {
      id = '';
    }
    if (id.length > 0) {
      this.onSurfaceReady(id);
      return;
    }
    if (this.surfaceRetryCount < 40) {
      this.surfaceRetryCount++;
      setTimeout(() => {
        this.tryAttachSurface();
      }, 120);
    } else {
      AppLog.warn('Playback', '等待 XComponent Surface ID 超时（视频画面可能尚未创建）');
    }
  }

  private toggleMiniPlay(): void {
    if (this.playState === 'playing') {
      const e: PlayerEngine | null = this.engine;
      if (e !== null) { e.pause(); }
    } else {
      this.togglePlay();
    }
  }

  private switchTranscode(): void {
    const item: MediaItem | null = this.playingItem;
    const d: PlaybackDescriptor | null = this.playingDesc;
    if (item === null || d === null || !d.canTranscode) { return; }
    AppLog.info('Playback', '手动切换播放方式：' + (d.transcoded ? '服务端转码 -> 直连' : '直连 -> 服务端转码/硬解'));
    this.startPlayback(item, !d.transcoded, true, Math.round(this.posMs));
  }

  // ------------------------------------------------------------------ floating geometry & dragging (in-app fallback)

  private lengthToNumber(v: Length): number {
    if (typeof v === 'number') {
      return v as number;
    }
    const n: number = parseFloat(`${v}`);
    return isNaN(n) ? 0 : n;
  }

  private clampIn(v: number, lo: number, hi: number): number {
    if (hi < lo) { return lo; }
    if (v < lo) { return lo; }
    if (v > hi) { return hi; }
    return v;
  }

  private onRootResize(width: number, height: number): void {
    if (width <= 0 || height <= 0) { return; }
    this.rootW = width;
    this.rootH = height;
    if (this.desktopMiniNormal) {
      // The main window itself is the mini frame: the player fills the whole window.
      this.miniX = 0;
      this.miniY = 0;
    } else if (this.miniMode) {
      this.miniX = this.clampIn(this.miniX, 0, Math.max(0, width - this.miniW));
      this.miniY = this.clampIn(this.miniY, 0, Math.max(0, height - this.miniH));
    }
    if (this.floatPlaced) {
      this.floatX = this.clampIn(this.floatX, EDGE_PAD, width - FLOAT_BAR_W - EDGE_PAD);
      this.floatY = this.clampIn(this.floatY, EDGE_PAD, height - FLOAT_BAR_H - EDGE_PAD);
    }
    if (this.lyricPlaced) {
      this.lyricX = this.clampIn(this.lyricX, EDGE_PAD, width - LYRIC_W - EDGE_PAD);
      this.lyricY = this.clampIn(this.lyricY, EDGE_PAD, height - LYRIC_H - EDGE_PAD);
    }
  }

  private ensureFloatingPositions(): void {
    if (!this.floatPlaced) {
      this.floatX = Math.max(EDGE_PAD + 8, this.rootW - FLOAT_BAR_W - 24);
      this.floatY = Math.max(EDGE_PAD + 8, this.rootH - FLOAT_BAR_H - 24);
      this.floatPlaced = true;
    }
    if (!this.lyricPlaced) {
      this.lyricX = Math.max(EDGE_PAD + 8, Math.round((this.rootW - LYRIC_W) / 2));
      this.lyricY = 64;
      this.lyricPlaced = true;
    }
    this.floatX = this.clampIn(this.floatX, EDGE_PAD, this.rootW - FLOAT_BAR_W - EDGE_PAD);
    this.floatY = this.clampIn(this.floatY, EDGE_PAD, this.rootH - FLOAT_BAR_H - EDGE_PAD);
    this.lyricX = this.clampIn(this.lyricX, EDGE_PAD, this.rootW - LYRIC_W - EDGE_PAD);
    this.lyricY = this.clampIn(this.lyricY, EDGE_PAD, this.rootH - LYRIC_H - EDGE_PAD);
  }

  private beginFloatDrag(): void {
    this.floatDragX = this.floatX;
    this.floatDragY = this.floatY;
  }

  private updateFloatDrag(dx: number, dy: number): void {
    if (this.floatLocked) { return; }
    this.floatX = this.clampIn(this.floatDragX + dx, EDGE_PAD, this.rootW - FLOAT_BAR_W - EDGE_PAD);
    this.floatY = this.clampIn(this.floatDragY + dy, EDGE_PAD, this.rootH - FLOAT_BAR_H - EDGE_PAD);
  }

  private toggleFloatLock(): void {
    this.floatLocked = !this.floatLocked;
    this.windowState.barLocked = this.floatLocked;
    this.store.saveWindowState(this.windowState);
    this.pushFloatSnapshots();
    this.toast(this.floatLocked ? '悬浮小条已锁定位置' : '悬浮小条已解锁，可拖动');
  }

  private beginLyricDrag(): void {
    this.lyricDragX = this.lyricX;
    this.lyricDragY = this.lyricY;
  }

  private updateLyricDrag(dx: number, dy: number): void {
    if (this.lyricLocked) { return; }
    this.lyricX = this.clampIn(this.lyricDragX + dx, EDGE_PAD, this.rootW - LYRIC_W - EDGE_PAD);
    this.lyricY = this.clampIn(this.lyricDragY + dy, EDGE_PAD, this.rootH - LYRIC_H - EDGE_PAD);
  }

  private toggleLyricLock(): void {
    this.lyricLocked = !this.lyricLocked;
    this.windowState.lyricLocked = this.lyricLocked;
    this.store.saveWindowState(this.windowState);
    this.pushFloatSnapshots();
    this.toast(this.lyricLocked ? '桌面歌词已锁定位置' : '桌面歌词已解锁，可拖动');
  }

  private disableDesktopLyrics(): void {
    if (!this.setDesktopLyrics && !this.settings.desktopLyrics) {
      this.syncFloats();
      return;
    }
    this.setDesktopLyrics = false;
    this.pushSettings();
    this.toast('已关闭桌面歌词');
  }

  private toggleDesktopLyrics(): void {
    this.setDesktopLyrics = !this.setDesktopLyrics;
    this.pushSettings();
    if (this.setDesktopLyrics) {
      this.ensureFloatingPositions();
      this.toast('已开启音乐桌面歌词：播放音乐时将在系统桌面置顶显示');
    } else {
      this.toast('已关闭音乐桌面歌词');
    }
  }

  // ------------------------------------------------------------------ system-level floating windows (TYPE_FLOAT)

  private mainWindow(): window.Window | null {
    return MainWindowHolder.get();
  }

  // ---- main window minimize / restore (v1.0.7) --------------------------------------
  // Minimizing music playback now hides the whole main window so only the system floating
  // bar (and desktop lyrics) remains on the desktop. Both calls are deferred past the
  // floating-window touch dispatch / destroy and guarded by a token, because driving the
  // main window state synchronously inside a TYPE_FLOAT touch callback previously froze the
  // window service (v1.0.2 incident). If the system bar could not be created (in-app
  // fallback), the main window is never minimized so the fallback stays visible.
  private scheduleMinimizeMainWindow(): void {
    if (this.mainWindowMinimized) { return; }
    const token: number = ++this.mainMinToken;
    setTimeout(() => {
      if (token !== this.mainMinToken || this.appDisappearing) { return; }
      if (!this.playerMinimized || this.playingDesc === null) { return; }
      if (this.floatFallbackActive || !this.floating.isBarShown()) { return; }
      this.doMinimizeMainWindow();
    }, 120);
  }

  // Desktop video mini window: once the TYPE_FLOAT mini window is visible, minimize the main
  // window so the desktop only shows the mini window (top-most).
  private scheduleMinimizeForVideoMini(): void {
    if (this.mainWindowMinimized) { return; }
    const token: number = ++this.mainMinToken;
    setTimeout(() => {
      if (token !== this.mainMinToken || this.appDisappearing) { return; }
      if (!this.videoMiniFloat) { return; }
      if (!this.floating.isVideoMiniShown()) { return; }
      this.doMinimizeMainWindow();
    }, 160);
  }

  private doMinimizeMainWindow(): void {
    if (this.mainWindowMinimized) { return; }
    const mw: window.Window | null = this.mainWindow();
    if (mw === null) {
      AppLog.warn('Float', '最小化主窗口跳过：未取得主窗口引用');
      return;
    }
    this.mainWindowMinimized = true;
    // Remember the normal window geometry: Window.restore() is not supported on this desktop
    // (showWindow is used instead), so the size / position is restored explicitly when the
    // main window comes back — e.g. a desktop mini window expanded to fullscreen and then
    // leaving fullscreen returns to this rect instead of a stale fullscreen frame.
    if (this.minimizedMainRect === null) {
      const r: window.Rect | null = this.captureWindowRect(mw);
      if (r !== null) { this.minimizedMainRect = r; }
    }
    AppLog.info('Float', '最小化主窗口：仅保留系统悬浮窗（悬浮小条 / 视频小窗 / 桌面歌词）');
    try {
      mw.minimize().then(() => {
        AppLog.info('Float', '主窗口已最小化，桌面仅显示系统悬浮窗');
        this.verifyMainWindowMinimized(mw, 0);
      }).catch((err: BusinessError) => {
        this.mainWindowMinimized = false;
        AppLog.warn('Float', '最小化主窗口失败（已保持主窗口显示）：' + this.errText(err as Object));
      });
    } catch (e) {
      this.mainWindowMinimized = false;
      AppLog.warn('Float', '最小化主窗口异常（已保持主窗口显示）：' + this.errText(e as Object));
    }
  }

  // Some desktop builds resolve minimize() without actually minimizing the main window. Verify
  // the real window status shortly after and retry once.
  private verifyMainWindowMinimized(mw: window.Window, attempt: number): void {
    setTimeout(() => {
      if (this.appDisappearing || !this.mainWindowMinimized) { return; }
      let st: window.WindowStatusType = window.WindowStatusType.MINIMIZE;
      try {
        st = mw.getWindowStatus();
      } catch (e) {
        // Status API unavailable on this build: trust the minimize() promise.
        return;
      }
      if (st === window.WindowStatusType.MINIMIZE) { return; }
      if (attempt < 1) {
        AppLog.warn('Float', '主窗口尚未最小化（状态 ' + st + '），重试最小化');
        try {
          mw.minimize().then(() => {
            this.verifyMainWindowMinimized(mw, attempt + 1);
          }).catch((err: BusinessError) => {
            AppLog.warn('Float', '重试最小化失败：' + this.errText(err as Object));
          });
        } catch (e) {
          AppLog.warn('Float', '重试最小化异常');
        }
        return;
      }
      AppLog.warn('Float', '主窗口最小化重试后仍未生效（状态 ' + st + '），停止重试');
    }, 480);
  }

  private restoreMainWindowIfMinimized(after?: () => void): void {
    this.mainMinToken++;
    if (!this.mainWindowMinimized) {
      if (after !== undefined) { after(); }
      return;
    }
    const mw: window.Window | null = this.mainWindow();
    this.mainWindowMinimized = false;
    if (mw === null) {
      if (after !== undefined) { after(); }
      return;
    }
    const saved: window.Rect | null = this.minimizedMainRect;
    this.minimizedMainRect = null;
    const token: number = ++this.windowRectToken;
    // Defer past the floating-window destroy (hideBar) that just finished before restoring.
    setTimeout(() => {
      if (this.appDisappearing) { return; }
      const shown: () => void = (): void => {
        if (saved !== null && saved.width > 0 && saved.height > 0) {
          // after() runs once the pre-minimize rect is back (see applyRestoredMainRect), so
          // callers such as expandMiniToFullscreen enter fullscreen with the right rect.
          this.applyRestoredMainRect(mw, saved, token, 0, after);
        } else if (after !== undefined) {
          after();
        }
      };
      try {
        mw.restore().then(() => {
          AppLog.info('Float', '已恢复主窗口显示');
          shown();
        }).catch((err: BusinessError) => {
          AppLog.warn('Float', 'restore 恢复主窗口失败，改用 showWindow：' + this.errText(err as Object));
          try {
            mw.showWindow().then(() => {
              AppLog.info('Float', '已通过 showWindow 重新显示主窗口');
              shown();
            }).catch((err2: BusinessError) => {
              AppLog.warn('Float', 'showWindow 重新显示主窗口失败：' + this.errText(err2 as Object));
              shown();
            });
          } catch (e2) {
            AppLog.warn('Float', 'showWindow 重新显示主窗口异常：' + this.errText(e2 as Object));
            shown();
          }
        });
      } catch (e) {
        AppLog.warn('Float', '恢复主窗口异常：' + this.errText(e as Object));
        shown();
      }
    }, 140);
  }

  // Verifies the main window returned to the geometry captured before it was minimized and
  // explicitly resizes / moves it back when the desktop shows it with a different frame (e.g.
  // the size of an earlier fullscreen state). Token guarded; gives up if the window is
  // minimized again or a mini / fullscreen transition took over. done (optional) runs after
  // the rect was verified / the last retry finished.
  private applyRestoredMainRect(w: window.Window, saved: window.Rect, token: number, attempt: number,
    done?: () => void): void {
    setTimeout(() => {
      if (token !== this.windowRectToken || this.appDisappearing) { return; }
      if (this.desktopMiniNormal || this.mainWindowMinimized) { return; }
      const cur: window.Rect | null = this.captureWindowRect(w);
      if (this.rectsNear(cur, saved)) {
        if (attempt === 0) {
          AppLog.info('Float', '主窗口已恢复为最小化前的尺寸 ' + saved.width + '×' + saved.height +
            '，位置 ' + saved.left + ',' + saved.top);
        }
        if (done !== undefined) { done(); }
        return;
      }
      const st: window.WindowStatusType | null = this.windowStatusOf(w);
      if (st === window.WindowStatusType.MINIMIZE) { return; }
      if (attempt === 0) {
        AppLog.info('Float', '恢复主窗口最小化前尺寸：当前 ' +
          (cur === null ? '未知' : cur.width + '×' + cur.height + ' @' + cur.left + ',' + cur.top) +
          '，状态 ' + (st === null ? '未知' : st) + '，目标 ' + saved.width + '×' + saved.height +
          ' @' + saved.left + ',' + saved.top);
      }
      if (st === window.WindowStatusType.MAXIMIZE || st === window.WindowStatusType.FULL_SCREEN) {
        try {
          const rp: Promise<void> = w.recover();
          if (rp !== undefined && rp !== null) {
            rp.catch((err: BusinessError) => {
              // ignore: recover is unsupported on some desktops; the explicit resize below retries
            });
          }
        } catch (e) {
          // ignore
        }
      }
      try {
        const rp: Promise<void> = w.resize(saved.width, saved.height);
        if (rp !== undefined && rp !== null) {
          rp.then(() => {
            return w.moveWindowTo(saved.left, saved.top);
          }).then(() => {
            AppLog.info('Float', '主窗口已恢复为最小化前的尺寸 ' + saved.width + '×' + saved.height +
              '，位置 ' + saved.left + ',' + saved.top);
          }).catch((err: BusinessError) => {
            AppLog.warn('Float', '恢复主窗口最小化前尺寸失败（第 ' + (attempt + 1) + ' 次）：' + this.errText(err as Object));
          });
        }
      } catch (e) {
        // ignore
      }
      if (attempt < 4) {
        const next: number = attempt + 1;
        setTimeout(() => {
          this.applyRestoredMainRect(w, saved, token, next, done);
        }, 260);
      } else if (done !== undefined) {
        done();
      }
    }, 0);
  }

  private initFloatingWindows(ctx: common.UIAbilityContext): void {
    const hooks: FloatHostHooks = {
      onCommand: (cmd: string): void => {
        this.onFloatCommand(cmd);
      },
      onDragEnd: (cmd: string, x: number, y: number): void => {
        this.onFloatDragEnd(cmd, x, y);
      },
      onVideoSurface: (sid: string, w: number, h: number): void => {
        this.onVideoMiniSurface(sid, w, h);
      },
      onVideoGeometry: (cmd: string, x: number, y: number, w: number, h: number): void => {
        this.onVideoGeometryReport(cmd, x, y, w, h);
      }
    };
    this.floating.init(ctx, hooks);
    this.floatHostReady = true;
    const mw: window.Window | null = this.mainWindow();
    if (mw !== null) {
      const handler: (event: window.WindowEventType) => void = (event: window.WindowEventType): void => {
        this.onMainWindowEvent(event);
      };
      this.mainWinHandler = handler;
      try {
        mw.on('windowEvent', handler);
      } catch (e) {
        AppLog.warn('Float', '订阅主窗口事件失败');
      }
    } else {
      AppLog.warn('Float', '未取得主窗口引用，悬浮小条展开时无法自动恢复主窗口');
    }
  }

  private onMainWindowEvent(event: window.WindowEventType): void {
    if (this.appDisappearing) { return; }
    // Only a real (re)show of the main window counts as "展开". WINDOW_ACTIVE fires on every
    // focus change (including clicks on the float bar) and must not be treated as expand,
    // otherwise the bar would vanish on the first tap of any button.
    if (event === window.WindowEventType.WINDOW_SHOWN) {
      // The main window came back (user tapped the dock / taskbar or restore succeeded).
      // Cancel any pending minimize and clear the minimized flag before deciding to expand.
      if (this.mainWindowMinimized) {
        this.mainWindowMinimized = false;
        this.mainMinToken++;
        this.minimizedMainRect = null;
        this.windowRectToken++;
        AppLog.info('Float', '主窗口已由系统恢复显示');
      }
      if (this.videoMiniFloat && this.videoMiniWanted) {
        // The user brought the main window back: leave the desktop video mini window and
        // continue on the main window's video surface.
        AppLog.info('Float', '主窗口重新显示，退出桌面级视频小窗并回到主画面');
        this.videoMiniWanted = false;
        this.videoMiniFloat = false;
        this.syncFloats();
        this.scheduleRebindMainSurface();
      }
      if (this.playerMinimized && this.playingDesc !== null) {
        AppLog.info('Float', '主窗口重新显示，自动展开播放器');
        setTimeout(() => {
          if (this.playerMinimized && !this.appDisappearing) {
            this.expandPlayer();
          }
        }, 60);
      }
    }
  }

  // The float page emits a command from inside its own touch handler. Handling is deferred
  // so the touch dispatch has returned before any window is destroyed or any playback is
  // restarted, and a second command arriving meanwhile is ignored.
  private onFloatCommand(cmd: string): void {
    if (this.appDisappearing) { return; }
    if (this.floatCmdBusy) {
      AppLog.warn('Float', '忽略并发悬浮窗命令：' + cmd);
      return;
    }
    this.floatCmdBusy = true;
    AppLog.info('Float', '收到悬浮窗命令：' + cmd);
    setTimeout(() => {
      try {
        this.handleFloatCommand(cmd);
      } catch (e) {
        AppLog.error('Float', '处理悬浮窗命令异常：' + cmd + ' ' + this.errText(e as Object));
      }
      this.floatCmdBusy = false;
    }, 40);
  }

  private handleFloatCommand(cmd: string): void {
    if (this.appDisappearing) { return; }
    if (cmd === FloatCommands.TOGGLE_PLAY) {
      this.toggleMiniPlay();
      this.pushFloatSnapshots();
    } else if (cmd === FloatCommands.PREVIOUS) {
      this.previousTrack();
    } else if (cmd === FloatCommands.NEXT) {
      this.advanceTrack(true);
    } else if (cmd === FloatCommands.SEEK_BACK) {
      this.seekRelative(-10000);
      this.pushFloatSnapshots();
    } else if (cmd === FloatCommands.SEEK_FORWARD) {
      this.seekRelative(10000);
      this.pushFloatSnapshots();
    } else if (cmd === FloatCommands.TOGGLE_LOCK) {
      this.toggleFloatLock();
    } else if (cmd === FloatCommands.EXPAND) {
      this.expandPlayer();
    } else if (cmd === FloatCommands.CLOSE) {
      this.stopAndClosePlayer();
    } else if (cmd === FloatCommands.TOGGLE_LYRIC_LOCK) {
      this.toggleLyricLock();
    } else if (cmd === FloatCommands.DISABLE_LYRICS) {
      this.disableDesktopLyrics();
    } else if (cmd === FloatCommands.VIDEO_TOGGLE_PLAY) {
      this.toggleMiniPlay();
      this.pushFloatSnapshots();
    } else if (cmd === FloatCommands.VIDEO_PREV) {
      this.playPrevEpisode();
    } else if (cmd === FloatCommands.VIDEO_NEXT) {
      this.playNextEpisode();
    } else if (cmd === FloatCommands.VIDEO_SEEK_BACK) {
      this.seekRelative(-10000);
      this.pushFloatSnapshots();
    } else if (cmd === FloatCommands.VIDEO_SEEK_FORWARD) {
      this.seekRelative(10000);
      this.pushFloatSnapshots();
    } else if (cmd === FloatCommands.VIDEO_TOPMOST) {
      this.toggleMiniTopmost();
    } else if (cmd === FloatCommands.VIDEO_EXPAND) {
      this.expandMiniToFullscreen();
    } else if (cmd === FloatCommands.VIDEO_CLOSE) {
      this.closeVideoMiniToPlayer();
    } else {
      AppLog.warn('Float', '未知悬浮窗命令：' + cmd);
    }
  }

  // Called after a floating page finished a manual drag: clamps the reported global-px
  // position to the screen, stores it in the persisted window state and saves immediately.
  private onFloatDragEnd(cmd: string, x: number, y: number): void {
    if (cmd === FloatCommands.BAR_DRAG_END) {
      const size: WindowPoint = this.floating.getBarWindowSizePx();
      const pos: WindowPoint = clampWindowPosition(x, y, size.x, size.y,
        this.floating.getScreenWidth(), this.floating.getScreenHeight());
      this.windowState.barX = pos.x;
      this.windowState.barY = pos.y;
      this.windowState.hasBar = true;
      this.store.saveWindowState(this.windowState);
      AppLog.info('Float', '悬浮小条拖动结束，位置已保存：' + pos.x + ',' + pos.y + ' px');
    } else if (cmd === FloatCommands.LYRIC_DRAG_END) {
      const size: WindowPoint = this.floating.getLyricWindowSizePx();
      const pos: WindowPoint = clampWindowPosition(x, y, size.x, size.y,
        this.floating.getScreenWidth(), this.floating.getScreenHeight());
      this.windowState.lyricX = pos.x;
      this.windowState.lyricY = pos.y;
      this.windowState.hasLyric = true;
      this.store.saveWindowState(this.windowState);
      AppLog.info('Float', '桌面歌词拖动结束，位置已保存：' + pos.x + ',' + pos.y + ' px');
    }
  }

  private wantLyricsVisible(): boolean {
    const d: PlaybackDescriptor | null = this.playingDesc;
    return wantDesktopLyrics(this.settings.desktopLyrics, d !== null && d.isAudio, this.playState);
  }

  private artHeadersJson(): string {
    const item: MediaItem | null = this.playingItem;
    if (item === null) { return ''; }
    try {
      const h: Record<string, string> = SourceRegistry.get(this.artSourceFor(item));
      return JSON.stringify(h);
    } catch (e) {
      return '';
    }
  }

  private buildBarSnapshot(): FloatBarSnapshot {
    return {
      mode: barModeFor(this.engineIsAudio()),
      title: this.miniTitle(),
      subtitle: this.miniSubtitle(),
      artUrl: this.miniArtUrl(),
      artHeaders: this.artHeadersJson(),
      queueText: this.queuePositionText(),
      glyph: this.playPauseGlyph(),
      locked: this.floatLocked,
      progress: Math.round(this.playProgressPercent() * 10) / 10,
      stateText: this.playState === 'playing' ? '正在播放' : this.playPauseLabel(),
      opacity: this.settings.floatOpacity
    };
  }

  private buildLyricSnapshot(): DesktopLyricSnapshot {
    return {
      text: this.desktopLyricText(),
      nextText: this.desktopLyricSubText(),
      sourceText: this.desktopSourceName(),
      locked: this.lyricLocked,
      hintText: this.lyricLocked ? '位置已锁定' : '按住卡片拖动 · 可锁定位置',
      opacity: this.settings.floatOpacity
    };
  }

  private buildVideoMiniSnapshot(): VideoMiniSnapshot {
    return {
      title: this.playerTitleText(),
      subtitle: this.playerSubtitleText(),
      glyph: this.playPauseGlyph(),
      progress: Math.round(this.playProgressPercent() * 10) / 10,
      stateText: this.playState === 'playing' ? '正在播放' : this.playPauseLabel(),
      topmost: this.miniTopmost,
      canPrev: this.hasPrevEpisode(),
      canNext: this.hasNextEpisode()
    };
  }

  private pushFloatSnapshots(): void {
    if (!this.floatHostReady) { return; }
    if (this.playerMinimized && this.playingDesc !== null) {
      this.floating.pushBar(this.buildBarSnapshot());
    }
    if (this.videoMiniWanted && this.playingDesc !== null && !this.engineIsAudio()) {
      this.floating.pushVideoMini(this.buildVideoMiniSnapshot());
    }
    if (this.wantLyricsVisible()) {
      this.floating.pushLyrics(this.buildLyricSnapshot());
    }
  }

  // Coalesces visibility reconciliation requests: only one applyFloatVisibility() runs at a
  // time; calls received meanwhile trigger exactly one more pass afterwards.
  private syncFloats(): void {
    if (!this.floatHostReady) { return; }
    this.pushFloatSnapshots();
    if (this.syncRunning) {
      this.syncAgain = true;
      return;
    }
    this.runFloatSync();
  }

  private async runFloatSync(): Promise<void> {
    this.syncRunning = true;
    try {
      do {
        this.syncAgain = false;
        await this.applyFloatVisibility();
      } while (this.syncAgain && !this.appDisappearing);
    } catch (e) {
      AppLog.warn('Float', '同步悬浮窗可见性异常：' + this.errText(e as Object));
    }
    this.syncRunning = false;
  }

  private async applyFloatVisibility(): Promise<void> {
    if (!this.floatHostReady || this.appDisappearing) { return; }
    // ---- desktop-level video mini window (TYPE_FLOAT, independent from the app window) ----
    const wantVideo: boolean = this.videoMiniWanted && this.playingDesc !== null && !this.engineIsAudio() &&
      this.playerOpen && !this.playerMinimized;
    if (wantVideo) {
      const okVideo: boolean = await this.floating.showVideoMini(this.buildVideoMiniSnapshot(), this.windowState);
      if (this.appDisappearing) { return; }
      if (okVideo) {
        if (!this.videoMiniFloat) {
          this.videoMiniFloat = true;
          this.miniMode = false;
          AppLog.info('Float', '桌面级视频小窗已显示，主窗口即将自动最小化');
          this.scheduleMinimizeForVideoMini();
        }
      } else if (this.videoMiniWanted) {
        this.videoMiniWanted = false;
        this.videoMiniFloat = false;
        const reason: string = this.floating.videoFailureReason();
        if (this.videoMiniNotified !== reason) {
          this.videoMiniNotified = reason;
          AppLog.warn('Float', '桌面级视频小窗不可用，已降级为应用内小窗：' + reason);
          this.toast('桌面级小窗不可用（' + reason + '），已改用应用内小窗');
        }
        this.enterInAppMiniWindow();
      }
    } else {
      const hadVideo: boolean = this.floating.isVideoMiniShown() || this.videoMiniFloat;
      this.videoMiniFloat = false;
      await this.floating.hideVideoMini(this.windowState);
      if (this.appDisappearing) { return; }
      if (hadVideo) {
        this.persistWindowState();
        this.restoreMainWindowIfMinimized();
      }
    }
    if (this.appDisappearing) { return; }
    // ---- minimized floating bar: system window first, in-app overlay as fallback ----
    const wantBar: boolean = this.playerMinimized && this.playingDesc !== null;
    if (wantBar) {
      const ok: boolean = await this.floating.showBar(this.buildBarSnapshot(), this.windowState);
      if (this.appDisappearing) { return; }
      if (ok) {
        this.floatFallbackActive = false;
        this.floatFallbackNotified = '';
        // System floating bar is visible: minimize the main window so the desktop only
        // shows the bar (and desktop lyrics). Skipped when using the in-app fallback.
        this.scheduleMinimizeMainWindow();
      } else if (this.playerMinimized) {
        this.floatFallbackActive = true;
        const reason: string = this.floating.barFailureReason();
        if (this.floatFallbackNotified !== reason) {
          this.floatFallbackNotified = reason;
          AppLog.warn('Float', '系统悬浮小条不可用，已降级为应用内悬浮小条：' + reason);
          this.toast('系统悬浮小条不可用（' + reason + '），已降级为应用内悬浮小条');
        }
      }
    } else {
      const wasFallback: boolean = this.floatFallbackActive;
      const hadSystemBar: boolean = this.floating.isBarShown();
      this.floatFallbackActive = false;
      this.floatFallbackNotified = '';
      await this.floating.hideBar(this.windowState);
      if (hadSystemBar || wasFallback) { this.persistWindowState(); }
      // Bar hidden (expand / stop / close / external restore): bring the main window back.
      // Skipped while the desktop video mini window is active: otherwise this cancels the
      // pending video-mini minimize (token bump) or restores the main window right after the
      // video mini window minimized it, leaving both windows on the desktop.
      if (!this.videoMiniFloat && !this.videoMiniWanted) {
        this.restoreMainWindowIfMinimized();
      }
    }
    if (this.appDisappearing) { return; }
    // ---- desktop lyrics: system window first, in-app overlay as fallback ----
    const wantLyric: boolean = this.wantLyricsVisible();
    if (wantLyric) {
      const ok: boolean = await this.floating.showLyrics(this.buildLyricSnapshot(), this.windowState);
      if (this.appDisappearing) { return; }
      if (ok) {
        this.lyricFallbackActive = false;
        this.lyricFallbackNotified = '';
      } else if (this.wantLyricsVisible()) {
        this.lyricFallbackActive = true;
        const reason: string = this.floating.lyricFailureReason();
        if (this.lyricFallbackNotified !== reason) {
          this.lyricFallbackNotified = reason;
          AppLog.warn('Float', '系统桌面歌词窗口不可用，已降级为应用内歌词浮层：' + reason);
          this.toast('系统桌面歌词不可用（' + reason + '），已降级为应用内歌词浮层');
        }
      }
    } else {
      const hadSystemLyric: boolean = this.floating.isLyricShown();
      this.lyricFallbackActive = false;
      this.lyricFallbackNotified = '';
      await this.floating.hideLyrics(this.windowState);
      if (hadSystemLyric) { this.persistWindowState(); }
    }
  }

  private persistWindowState(): void {
    this.floating.captureInto(this.windowState);
    this.windowState.barLocked = this.floatLocked;
    this.windowState.lyricLocked = this.lyricLocked;
    this.store.saveWindowState(this.windowState);
  }

  private playProgressPercent(): number {
    if (!(this.durMs > 0)) { return 0; }
    const p: number = (this.posMs / this.durMs) * 100;
    if (!(p > 0)) { return 0; }
    return p > 100 ? 100 : p;
  }

  private queuePositionText(): string {
    if (!this.engineIsAudio() || this.playQueue.length === 0 || this.queueIndex < 0) { return ''; }
    return (this.queueIndex + 1) + ' / ' + this.playQueue.length;
  }

  private desktopSourceName(): string {
    const d: PlaybackDescriptor | null = this.playingDesc;
    if (d === null) { return ''; }
    const src: string = this.sourceNameOf(d.sourceId);
    const mode: string = playModeLabel(this.playMode);
    return src + ' · ' + mode + ' · ' + (this.playState === 'playing' ? '正在播放' : this.playPauseLabel());
  }

  // ------------------------------------------------------------------ desktop lyrics overlay

  private showDesktopLyrics(): boolean {
    // The in-app overlay is only rendered when the system desktop lyric window is unavailable.
    return this.lyricFallbackActive && this.wantLyricsVisible();
  }

  private desktopLyricText(): string {
    if (this.lyricsLoading) { return '正在获取歌词…'; }
    const n: number = this.nowLyrics.length;
    if (n === 0) {
      return this.lyricsNote.length > 0 ? this.lyricsNote : '♪ 暂无歌词';
    }
    if (this.lyricIndex >= 0 && this.lyricIndex < n) {
      const t: string = this.nowLyrics[this.lyricIndex].text;
      return t.length > 0 ? t : '♪';
    }
    if (!hasSyncedLyrics(this.nowLyrics)) {
      const first: string = this.nowLyrics[0].text;
      return first.length > 0 ? first : '♪';
    }
    return '♪';
  }

  private desktopLyricNext(): string {
    const n: number = this.nowLyrics.length;
    if (n === 0 || !hasSyncedLyrics(this.nowLyrics)) { return ''; }
    // Before the first synced line, preview the opening lyric as the next line.
    const next: number = this.lyricIndex < 0 ? 0 : this.lyricIndex + 1;
    return next < n ? this.nowLyrics[next].text : '';
  }

  // ------------------------------------------------------------------ shell

  private navEntries(): NavEntry[] {
    return NAV_ENTRIES;
  }

  private sectionTitle(): string {
    if (this.nav === 'home') { return '首页'; }
    if (this.nav === 'libraries') { return '影视库'; }
    if (this.nav === 'music') { return '音乐'; }
    if (this.nav === 'local') { return '本地媒体'; }
    if (this.nav === 'sources') { return '媒体源'; }
    if (this.nav === 'settings') { return '设置'; }
    if (this.nav === 'search') { return '搜索'; }
    return 'KgdPlayer';
  }

  private libraryAccent(index: number): string {
    const palette: string[] = ['#4F6BFF', '#8B5CF6', '#0EA5E9', '#EC4899', '#F59E0B', '#10B981'];
    return palette[index % palette.length];
  }

  private videoLatest(): MediaItem[] {
    const out: MediaItem[] = [];
    for (let i = 0; i < this.feed.latest.length; i++) {
      const k: string = this.feed.latest[i].kind;
      if (k === Kinds.MOVIE || k === Kinds.SERIES || k === Kinds.EPISODE || k === Kinds.VIDEO) {
        out.push(this.feed.latest[i]);
      }
    }
    return out;
  }

  private videoResume(): MediaItem[] {
    const out: MediaItem[] = [];
    for (let i = 0; i < this.feed.resume.length; i++) {
      if (this.feed.resume[i].kind !== Kinds.SONG && this.feed.resume[i].kind !== Kinds.ALBUM) {
        out.push(this.feed.resume[i]);
      }
    }
    return out;
  }

  private videoLibraries(): LibraryInfo[] {
    const out: LibraryInfo[] = [];
    for (let i = 0; i < this.feed.libraries.length; i++) {
      if (this.feed.libraries[i].type !== 'music') { out.push(this.feed.libraries[i]); }
    }
    return out;
  }

  private heroSafeIndex(): number {
    const n: number = this.recItems.length;
    if (n <= 0) { return -1; }
    let i: number = this.heroIndex % n;
    if (i < 0) { i += n; }
    return i;
  }

  private heroItem(): MediaItem | null {
    const i: number = this.heroSafeIndex();
    if (i < 0) { return null; }
    return this.recItems[i];
  }

  private heroSelect(index: number): void {
    if (index < 0 || index >= this.recItems.length) { return; }
    this.heroIndex = index;
  }

  private heroTitle(): string {
    const h: MediaItem | null = this.heroItem();
    return h === null ? '' : h.title;
  }

  private heroSubtitle(): string {
    const h: MediaItem | null = this.heroItem();
    if (h === null) { return ''; }
    return h.subtitle === undefined ? '' : h.subtitle;
  }

  private heroSourceName(): string {
    const h: MediaItem | null = this.heroItem();
    return h === null ? '' : this.sourceNameOf(h.sourceId);
  }

  private heroOverview(): string {
    const h: MediaItem | null = this.heroItem();
    if (h === null) { return ''; }
    const o: string = h.overview === undefined ? '' : h.overview;
    if (o.length > 0) { return o; }
    return this.heroSubtitle().length > 0 ? this.heroSubtitle() : '来自 ' + this.heroSourceName() + ' 的推荐内容';
  }

  private heroMeta(): string {
    const h: MediaItem | null = this.heroItem();
    if (h === null) { return ''; }
    const bits: string[] = [];
    const r: string = ratingText(h.rating);
    if (r.length > 0) { bits.push(r); }
    if (h.year !== undefined && h.year.length > 0) { bits.push(h.year); }
    const kb: string = kindBadge(h.kind);
    if (kb.length > 0) { bits.push(kb); }
    if (h.durationMs !== undefined && h.durationMs > 0) {
      const rt: string = formatRuntime(h.durationMs);
      if (rt.length > 0) { bits.push(rt); }
    }
    if (h.sourceId.length > 0) { bits.push(this.sourceNameOf(h.sourceId)); }
    return bits.join('  ·  ');
  }

  // True when the hero item has no wide backdrop and would fall back to its portrait poster.
  private heroPosterOnly(): boolean {
    const h: MediaItem | null = this.heroItem();
    if (h === null) { return false; }
    if (this.settings.coverTemplate.trim().length > 0) { return false; }
    const b: string = h.backdrop === undefined ? '' : h.backdrop;
    return b.length === 0;
  }

  private heroBackdropUrl(): string {
    const h: MediaItem | null = this.heroItem();
    if (h === null) { return ''; }
    const u: string = this.backdropFor(h);
    // Poster fallback: ask fnOS for a larger rendition so the hero poster is not blurry.
    if (this.heroPosterOnly()) {
      return u.split('w=500').join('w=1280');
    }
    return u;
  }

  private heroBackdropSource(): string {
    const h: MediaItem | null = this.heroItem();
    return h === null ? '' : this.backdropSourceFor(h);
  }

  private heroPlayLabel(): string {
    const h: MediaItem | null = this.heroItem();
    if (h === null) { return '立即播放'; }
    if (isPlayableKind(h.kind) && h.kind !== Kinds.SERIES && h.kind !== Kinds.SEASON) {
      const n: number = normalizeProgress(h.progress);
      return n > 0 ? '继续播放 · ' + Math.round(n * 100) + '%' : '立即播放';
    }
    if (h.kind === Kinds.SERIES) { return '查看剧集'; }
    return '浏览内容';
  }

  private heroOnPlay(): void {
    const h: MediaItem | null = this.heroItem();
    if (h === null) { return; }
    if (isPlayableKind(h.kind) && h.kind !== Kinds.SERIES && h.kind !== Kinds.SEASON) {
      this.startPlayback(h, false, false);
    } else {
      this.onItemTap(h);
    }
  }

  private videoResumeRow(): MediaItem[] {
    const out: MediaItem[] = [];
    const seen: string[] = [];
    const src: MediaItem[] = this.videoResume();
    for (let i = 0; i < src.length && out.length < HOME_RESUME_ROW_MAX; i++) {
      const k: string = src[i].sourceId + ':' + src[i].id;
      if (seen.indexOf(k) >= 0) { continue; }
      seen.push(k);
      out.push(src[i]);
    }
    return out;
  }

  private videoLatestRow(): MediaItem[] {
    const out: MediaItem[] = [];
    const seen: string[] = [];
    const src: MediaItem[] = this.videoLatest();
    for (let i = 0; i < src.length && out.length < HOME_LATEST_ROW_MAX; i++) {
      const k: string = src[i].sourceId + ':' + src[i].id;
      if (seen.indexOf(k) >= 0) { continue; }
      seen.push(k);
      out.push(src[i]);
    }
    return out;
  }

  private progressPercent(item: MediaItem): number {
    const p: number = item.progress === undefined ? 0 : item.progress;
    const v: number = p > 1 ? p / 100 : p;
    if (!(v > 0)) { return 0; }
    if (v >= 1) { return 100; }
    return Math.round(v * 100);
  }

  private resumeInfo(item: MediaItem): string {
    const pct: number = this.progressPercent(item);
    const d: number = item.durationMs === undefined ? 0 : item.durationMs;
    if (d > 0 && pct > 0 && pct < 100) {
      const remain: number = Math.max(0, Math.round(d * (1 - pct / 100)));
      return '已看 ' + pct + '% · 剩余 ' + formatTime(remain);
    }
    if (pct >= 100) { return '已看完'; }
    return pct > 0 ? '已看 ' + pct + '%' : '继续观看';
  }

  private posterBadge(item: MediaItem): string {
    const r: string = ratingText(item.rating);
    if (r.length > 0) { return r; }
    return kindBadge(item.kind);
  }

  private posterSub(item: MediaItem): string {
    const bits: string[] = [];
    if (item.year !== undefined && item.year.length > 0) { bits.push(item.year); }
    const sub: string = item.subtitle === undefined ? '' : item.subtitle;
    if (sub.length > 0) {
      bits.push(sub);
    } else {
      const kb: string = kindBadge(item.kind);
      if (kb.length > 0) { bits.push(kb); }
    }
    return bits.join(' · ');
  }

  private musicLatest(): MediaItem[] {
    const out: MediaItem[] = [];
    for (let i = 0; i < this.feed.latest.length; i++) {
      const k: string = this.feed.latest[i].kind;
      if (k === Kinds.ALBUM || k === Kinds.SONG || k === Kinds.ARTIST) {
        out.push(this.feed.latest[i]);
      }
    }
    return out;
  }

  private musicLibraries(): LibraryInfo[] {
    const out: LibraryInfo[] = [];
    for (let i = 0; i < this.feed.libraries.length; i++) {
      if (this.feed.libraries[i].type === 'music') { out.push(this.feed.libraries[i]); }
    }
    return out;
  }

  @Builder
  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Row() {
        this.buildSidebar()
        Column() {
          this.buildTopBar()
          this.buildMain()
        }
        .layoutWeight(1)
        .height('100%')
        .backgroundColor(BG)
      }
      .width('100%')
      .height('100%')

      if (this.detailOpen && this.detailItem !== null) {
        this.buildDetailOverlay()
      }
      if (this.formOpen) {
        this.buildFormOverlay()
      }
      if (this.confirmOpen) {
        this.buildConfirmOverlay()
      }
      // The player host stays mounted even when minimized so the XComponent surface
      // remains alive for video. The floating bar / desktop lyrics are system-level
      // TYPE_FLOAT windows; the in-app overlays below are fallbacks rendered only when the
      // system window could not be created (missing permission / unsupported device).
      if (this.playerOpen && this.playingDesc !== null) {
        this.buildPlayerHost()
      }
      // Compact "now playing" bar shown after the user collapses the player page back to the
      // previous page ("收起"): playback continues and one tap reopens the full player.
      if (this.playingDesc !== null && !this.playerOpen && !this.playerMinimized) {
        Row() {
          this.buildNowPlayingMiniBar()
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Bottom)
        .padding({ bottom: 18 })
        .hitTestBehavior(HitTestMode.Transparent)
      }
      if (this.showDesktopLyrics()) {
        this.buildDesktopLyrics()
      }
      if (this.playerMinimized && this.playingDesc !== null && this.floatFallbackActive) {
        this.buildFloatingBar()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(BG)
    .id('kgdPlayerRoot')
    .focusable(true)
    .onAreaChange((oldValue: Area, newValue: Area) => {
      this.onRootResize(this.lengthToNumber(newValue.width), this.lengthToNumber(newValue.height));
    })
    .onKeyEvent((event: KeyEvent) => {
      this.onRootKeyEvent(event);
    })
  }

  @Builder
  buildSidebar() {
    Column() {
      Row() {
        Image($r('app.media.app_icon'))
          .width(38)
          .height(38)
          .borderRadius(11)
        Column() {
          Text('KgdPlayer')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(TEXT)
          Text('KaihongOS 影音')
            .fontSize(11)
            .fontColor(DIM)
            .margin({ top: 1 })
        }
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 11 })
      }
      .width('100%')
      .padding({ left: 6, top: 6, bottom: 26 })

      ForEach(this.navEntries(), (entry: NavEntry) => {
        Row() {
          Text(entry.glyph)
            .fontSize(15)
            .fontColor(this.nav === entry.key ? '#FFFFFF' : MUTED)
            .width(26)
            .textAlign(TextAlign.Center)
          Text(entry.label)
            .fontSize(15)
            .fontWeight(this.nav === entry.key ? FontWeight.Bold : FontWeight.Medium)
            .fontColor(this.nav === entry.key ? '#FFFFFF' : MUTED)
            .margin({ left: 8 })
          Blank()
          if (this.nav === entry.key) {
            Row()
              .width(4)
              .height(18)
              .borderRadius(2)
              .backgroundColor(CYAN)
          }
        }
        .width('100%')
        .height(46)
        .padding({ left: 12, right: 10 })
        .borderRadius(13)
        .backgroundColor(this.nav === entry.key ? '#1B2542' : '#00000000')
        .margin({ bottom: 6 })
        .onClick(() => {
          this.goNav(entry.key);
        })
      }, (entry: NavEntry) => entry.key)

      Blank()

      Column() {
        Row() {
          Row()
            .width(8)
            .height(8)
            .borderRadius(4)
            .backgroundColor(this.connected ? OK : (this.connectingIds.length > 0 ? GOLD : DIM))
          Text(this.connected ? '已连接 ' + this.connectedIds.length + ' 个源' :
            (this.connectingIds.length > 0 ? '连接中…' : '未连接'))
            .fontSize(11)
            .fontColor(this.connected ? OK : MUTED)
            .margin({ left: 7 })
          Blank()
        }
        .width('100%')
        Text(this.connected ? this.activeSourceName + (this.connectedIds.length > 1 ? ' 等 ' + this.connectedIds.length + ' 个源' : '') :
          '尚未连接媒体源')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 8 })
          .width('100%')
        Text(this.connected ? this.connectedKindSummary() + ' · 同时在线' : '添加 Emby、Navidrome 等')
          .fontSize(11)
          .fontColor(DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 4 })
          .width('100%')
      }
      .width('100%')
      .padding(14)
      .borderRadius(16)
      .backgroundColor('#111A2D')
      .border({ width: 1, color: LINE })
      .onClick(() => {
        this.goNav('sources');
      })

      Text(shortVersionLabel() + ' · 系统 AVPlayer 解码')
        .fontSize(10)
        .fontColor(DIM)
        .margin({ top: 14, bottom: 2 })
    }
    .width(226)
    .height('100%')
    .padding({ left: 16, right: 16, top: 22, bottom: 16 })
    .backgroundColor(SIDEBAR_BG)
    .border({ width: { right: 1 }, color: '#18223A' })
  }

  @Builder
  buildTopBar() {
    Row() {
      Column() {
        Text(this.nav === 'search' ? '搜索' : this.sectionTitle())
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(TEXT)
        Text(this.nav === 'home' ? '同时连接 ' + this.connectedIds.length + ' 个媒体源 · 影视与音乐内容聚合展示' :
          (this.nav === 'search' ? '搜索全部已连接媒体源中的影片、剧集与音乐' :
            'KgdPlayer · ' + (this.connected ? this.connectedNames() : '未连接')))
          .fontSize(11)
          .fontColor(DIM)
          .margin({ top: 3 })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: 430 })
      }
      .alignItems(HorizontalAlign.Start)

      Blank()

      Row() {
        Text('⌕')
          .fontSize(18)
          .fontColor(DIM)
          .margin({ left: 12 })
        TextInput({ placeholder: '搜索全部已连接媒体源…', text: this.searchQuery })
          .layoutWeight(1)
          .height(38)
          .fontSize(13)
          .fontColor(TEXT)
          .placeholderColor(DIM)
          .placeholderFont({ size: 13 })
          .backgroundColor('#00000000')
          .padding({ left: 6, right: 6 })
          .onChange((value: string) => {
            this.searchQuery = value;
          })
          .onSubmit((key: EnterKeyType) => {
            this.submittedQuery = this.searchQuery;
            this.doSearch();
          })
        Text('搜索')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .padding({ left: 12, right: 12, top: 7, bottom: 7 })
          .borderRadius(10)
          .backgroundColor('#2A3A68')
          .margin({ right: 6 })
          .onClick(() => {
            this.submittedQuery = this.searchQuery;
            this.doSearch();
          })
      }
      .width(350)
      .height(42)
      .borderRadius(14)
      .backgroundColor('#111A2D')
      .border({ width: 1, color: LINE })

      Row() {
        Text('↻')
          .fontSize(18)
          .fontColor(MUTED)
      }
      .width(42)
      .height(42)
      .justifyContent(FlexAlign.Center)
      .borderRadius(14)
      .backgroundColor('#111A2D')
      .border({ width: 1, color: LINE })
      .margin({ left: 12 })
      .onClick(() => {
        this.refreshCurrent();
      })
    }
    .width('100%')
    .height(76)
    .padding({ left: 28, right: 28, top: 10 })
  }

  @Builder
  buildWelcome() {
    Column() {
      Row() {
        Image($r('app.media.app_icon'))
          .width(64)
          .height(64)
          .borderRadius(18)
        Column() {
          Text('欢迎使用 KgdPlayer')
            .fontSize(30)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
          Text('为 KaihongOS 桌面打造的沉浸式影音播放器')
            .fontSize(14)
            .fontColor('#C7D2F0')
            .margin({ top: 6 })
        }
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 18 })
      }
      .alignItems(VerticalAlign.Center)

      Text('一个应用，汇聚你的全部影音。同时连接 Emby、Navidrome、Plex、飞牛影视等多个媒体源，首页聚合展示影视库、最近观看与音乐最近添加，电影、剧集、音乐与歌词尽在掌握。')
        .fontSize(14)
        .fontColor('#C7D2F0')
        .lineHeight(23)
        .margin({ top: 22 })
        .width('72%')

      Row() {
        Text('＋  添加媒体源')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .padding({ left: 22, right: 22, top: 12, bottom: 12 })
          .borderRadius(13)
          .linearGradient({ angle: 110, colors: [['#5B7CFF', 0.0], ['#A05CFF', 1.0]] })
          .onClick(() => {
            this.openAddSource();
          })
        Text('浏览本地媒体')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(TEXT)
          .padding({ left: 22, right: 22, top: 12, bottom: 12 })
          .borderRadius(13)
          .backgroundColor('#1A2440')
          .border({ width: 1, color: LINE })
          .margin({ left: 14 })
          .onClick(() => {
            this.goNav('local');
          })
        Text('设置自定义封面 / 歌词 API')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(MUTED)
          .padding({ left: 18, right: 18, top: 12, bottom: 12 })
          .borderRadius(13)
          .backgroundColor('#00000000')
          .margin({ left: 10 })
          .onClick(() => {
            this.goNav('settings');
          })
      }
      .margin({ top: 26 })

      Row() {
        Column() {
          Text('多源同时连接')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(TEXT)
          Text('Emby 与 Navidrome 等可同时在线，内容按来源聚合')
            .fontSize(12)
            .fontColor(MUTED)
            .margin({ top: 4 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .padding(16)
        .borderRadius(16)
        .backgroundColor('#990D1426')
        Column() {
          Text('智能转码回退')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(TEXT)
          Text('直连解码失败时自动切换 H.264 / AAC 服务端转码')
            .fontSize(12)
            .fontColor(MUTED)
            .margin({ top: 4 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .padding(16)
        .borderRadius(16)
        .backgroundColor('#990D1426')
        .margin({ left: 14 })
        Column() {
          Text('悬浮小条与桌面歌词')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(TEXT)
          Text('播放界面可缩成可拖动悬浮条并锁定，音乐歌词可置顶显示')
            .fontSize(12)
            .fontColor(MUTED)
            .margin({ top: 4 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .padding(16)
        .borderRadius(16)
        .backgroundColor('#990D1426')
        .margin({ left: 14 })
      }
      .width('100%')
      .margin({ top: 28 })
    }
    .width('100%')
    .padding(38)
    .borderRadius(28)
    .alignItems(HorizontalAlign.Start)
    .linearGradient({ angle: 140, colors: [['#1B2455', 0.0], ['#2B1D55', 0.55], ['#141A30', 1.0]] })
    .border({ width: 1, color: '#2A3766' })
    .margin({ top: 8 })
  }

  @Builder
  buildFeedLoading() {
    Column() {
      Text('◌')
        .fontSize(34)
        .fontColor(CYAN)
      Text(this.connectedIds.length === 0 ? '正在连接媒体服务器…' : '正在加载全部媒体源内容…')
        .fontSize(15)
        .fontColor(TEXT)
        .margin({ top: 12 })
      Text((this.connectedIds.length > 0 ? '已连接 ' + this.connectedIds.length + ' 个源 · ' : '') +
        (this.connectingIds.length > 0 ? '正在连接 ' + this.connectingIds.length + ' 个源' : this.connectionText))
        .fontSize(12)
        .fontColor(MUTED)
        .margin({ top: 6 })
    }
    .width('100%')
    .padding(46)
    .borderRadius(24)
    .backgroundColor(CARD)
    .border({ width: 1, color: LINE })
    .margin({ top: 8 })
  }

  @Builder
  buildConnectError() {
    Column() {
      Text('无法连接媒体源')
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor(TEXT)
      Text(this.sourceErrorSummary().length > 0 ? this.sourceErrorSummary() :
        (this.feedError.length > 0 ? this.feedError : '无法连接到媒体服务器，请检查地址、账号与网络'))
        .fontSize(14)
        .fontColor(DANGER)
        .margin({ top: 10 })
        .lineHeight(22)
      if (this.sources.length > 0) {
        Row() {
          Text('重新连接全部')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .padding({ left: 20, right: 20, top: 11, bottom: 11 })
            .borderRadius(12)
            .backgroundColor('#3A4E92')
            .onClick(() => {
              this.reconnectAll();
            })
          Text('管理媒体源')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(TEXT)
            .padding({ left: 20, right: 20, top: 11, bottom: 11 })
            .borderRadius(12)
            .backgroundColor(CARD_2)
            .margin({ left: 12 })
            .onClick(() => {
              this.goNav('sources');
            })
        }
        .margin({ top: 20 })
      } else {
        Text('添加媒体源')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .padding({ left: 22, right: 22, top: 12, bottom: 12 })
          .borderRadius(12)
          .backgroundColor('#3A4E92')
          .margin({ top: 20 })
          .onClick(() => {
            this.openAddSource();
          })
      }
    }
    .width('100%')
    .padding(40)
    .borderRadius(24)
    .backgroundColor(CARD)
    .border({ width: 1, color: LINE })
    .alignItems(HorizontalAlign.Start)
    .margin({ top: 8 })
  }

  @Builder
  buildHomeEmpty(text: string) {
    Row() {
      Text('∅')
        .fontSize(16)
        .fontColor(DIM)
      Text(text)
        .fontSize(13)
        .fontColor(MUTED)
        .margin({ left: 10 })
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 16, bottom: 16 })
    .borderRadius(16)
    .backgroundColor('#0E1527')
    .border({ width: 1, color: LINE })
    .margin({ bottom: 26 })
  }

  @Builder
  buildHomeWall() {
    if (this.wallUrl.length > 0) {
      Stack() {
        Stack() {
          RemoteImage({
            url: this.wallUrl,
            sourceId: this.wallSourceId,
            radius: 0,
            wide: true,
            fallbackText: ''
          })
            .width('100%')
            .height('100%')
        }
        .width('100%')
        .height('100%')
        .opacity(0.62)

        Column()
          .width('100%')
          .height('100%')
          .linearGradient({
            angle: 180,
            colors: [['#99080B14', 0.0], ['#CC080B14', 0.42], ['#EE080B14', 0.78], ['#FF080B14', 1.0]]
          })
      }
      .width('100%')
      .height('100%')
    }
  }

  // ---- shared home / 影视库 sections (首页与影视库主页共用同一套推荐布局)----

  @Builder
  buildHeroSection() {
    if (this.heroItem() !== null) {
      Stack({ alignContent: Alignment.BottomStart }) {
        RemoteImage({
          url: this.heroBackdropUrl(),
          sourceId: this.heroBackdropSource(),
          radius: 24,
          wide: true,
          posterMode: this.heroPosterOnly(),
          fallbackText: this.heroTitle()
        })
          .width('100%')
          .height('100%')
        Column() {
          Row() {
            Text('为你推荐')
              .fontSize(11)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(8)
              .backgroundColor('#44FFFFFF')
            Text(this.heroSourceName())
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor('#E6ECFF')
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(8)
              .backgroundColor('#33000000')
              .margin({ left: 8 })
            if (this.recItems.length > 1) {
              Text((this.heroSafeIndex() + 1) + ' / ' + this.recItems.length)
                .fontSize(11)
                .fontColor('#CFE0FF')
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .borderRadius(8)
                .backgroundColor('#22000000')
                .margin({ left: 8 })
            }
          }
          Text(this.heroMeta())
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFD98A')
            .margin({ top: 12 })
            .width('100%')
          Text(this.heroTitle())
            .fontSize(34)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 10 })
            .width(this.heroPosterOnly() ? '54%' : '100%')
          Text(this.heroOverview())
            .fontSize(13)
            .fontColor('#C3CEEA')
            .lineHeight(21)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 8 })
            .width(this.heroPosterOnly() ? '54%' : '68%')
          Row() {
            Text('▶  ' + this.heroPlayLabel())
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .padding({ left: 22, right: 22, top: 11, bottom: 11 })
              .borderRadius(12)
              .linearGradient({ angle: 110, colors: [['#5B7CFF', 0.0], ['#A05CFF', 1.0]] })
              .onClick(() => {
                this.heroOnPlay();
              })
            Text('查看详情')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .padding({ left: 20, right: 20, top: 11, bottom: 11 })
              .borderRadius(12)
              .backgroundColor('#33FFFFFF')
              .margin({ left: 12 })
              .onClick(() => {
                const h: MediaItem | null = this.heroItem();
                if (h !== null) { this.openDetail(h); }
              })
          }
          .margin({ top: 16 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.End)
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 30, right: 30, top: 24, bottom: 46 })
        .linearGradient({
          angle: 180,
          colors: [['#00080B14', 0.0], ['#99080B14', 0.4], ['#F5080B14', 1.0]]
        })

        if (this.recItems.length > 1) {
          Row() {
            ForEach(this.recItems, (it: MediaItem, index: number) => {
              Row()
                .width(index === this.heroSafeIndex() ? 22 : 8)
                .height(8)
                .borderRadius(4)
                .backgroundColor(index === this.heroSafeIndex() ? '#FFFFFF' : '#66FFFFFF')
                .margin({ left: 4, right: 4 })
                .onClick(() => {
                  this.heroSelect(index);
                })
            }, (it: MediaItem, index: number) => it.sourceId + ':' + it.id + ':' + index)
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .margin({ bottom: 16 })
        }
      }
      .width('100%')
      .aspectRatio(16 / 9)
      .borderRadius(26)
      .clip(true)
      .margin({ top: 6, bottom: 26 })
    }
  }

  @Builder
  buildResumeSection() {
    Row() {
      Text('继续观看')
        .fontSize(19)
        .fontWeight(FontWeight.Bold)
        .fontColor(TEXT)
      Text(this.videoResumeRow().length + ' 项')
        .fontSize(12)
        .fontColor(DIM)
        .margin({ left: 10 })
      Blank()
      Text('最近观看记录')
        .fontSize(12)
        .fontColor(MUTED)
    }
    .width('100%')
    .margin({ bottom: 14 })
    if (this.videoResumeRow().length > 0) {
      Scroll() {
        Row() {
          ForEach(this.videoResumeRow(), (it: MediaItem) => {
            Column() {
              ResumeCard({
                item: it,
                artUrl: this.backdropFor(it),
                artSourceId: this.backdropSourceFor(it),
                cardWidth: 236,
                progressPct: this.progressPercent(it),
                infoText: this.resumeInfo(it),
                onTap: (x: MediaItem) => {
                  this.onItemFromAnywhere(x);
                }
              })
            }
            .margin({ right: 16, bottom: 4 })
          }, (it: MediaItem) => it.sourceId + ':' + it.id + ':' + (it.progress === undefined ? 0 : it.progress))
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .margin({ bottom: 22 })
    } else {
      this.buildHomeEmpty('暂无观看记录。播放影片或剧集后，支持记录进度的媒体源会在这里显示续播位置。')
    }
  }

  @Builder
  buildLatestSection() {
    Row() {
      Text('最近更新')
        .fontSize(19)
        .fontWeight(FontWeight.Bold)
        .fontColor(TEXT)
      Text(this.videoLatestRow().length + ' 项')
        .fontSize(12)
        .fontColor(DIM)
        .margin({ left: 10 })
      Blank()
      Text('查看全部  ›')
        .fontSize(12)
        .fontColor(MUTED)
        .onClick(() => {
          this.goNav('libraries');
        })
    }
    .width('100%')
    .margin({ bottom: 14 })
    if (this.videoLatestRow().length > 0) {
      Scroll() {
        Row() {
          ForEach(this.videoLatestRow(), (it: MediaItem) => {
            Column() {
              HomePosterCard({
                item: it,
                artUrl: this.artUrlFor(it),
                artSourceId: this.artSourceFor(it),
                cardWidth: 156,
                badge: this.posterBadge(it),
                subText: this.posterSub(it),
                onTap: (x: MediaItem) => {
                  this.onItemFromAnywhere(x);
                }
              })
            }
            .margin({ right: 16, bottom: 4 })
          }, (it: MediaItem) => it.sourceId + ':' + it.id + ':' + (it.progress === undefined ? 0 : it.progress))
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .margin({ bottom: 22 })
    } else {
      this.buildHomeEmpty('暂无最近更新的影视内容。播放或刷新媒体库后会在这里显示。')
    }
  }

  @Builder
  buildShelvesSection() {
    if (this.homeShelves.length > 0) {
      ForEach(this.homeShelves, (shelf: HomeShelf) => {
        Column() {
          Row() {
            Text(shelf.library.title)
              .fontSize(19)
              .fontWeight(FontWeight.Bold)
              .fontColor(TEXT)
            Text(shelf.items.length + ' 部')
              .fontSize(12)
              .fontColor(DIM)
              .margin({ left: 10 })
            Blank()
            Text('查看全部  ›')
              .fontSize(12)
              .fontColor(MUTED)
              .onClick(() => {
                this.openLibrary(shelf.library);
              })
          }
          .width('100%')
          .margin({ bottom: 14 })
          Scroll() {
            Row() {
              ForEach(shelf.items, (it: MediaItem) => {
                Column() {
                  HomePosterCard({
                    item: it,
                    artUrl: this.artUrlFor(it),
                    artSourceId: this.artSourceFor(it),
                    cardWidth: 156,
                    badge: this.posterBadge(it),
                    subText: this.posterSub(it),
                    onTap: (x: MediaItem) => {
                      this.onItemFromAnywhere(x);
                    }
                  })
                }
                .margin({ right: 16, bottom: 4 })
              }, (it: MediaItem) => it.sourceId + ':' + it.id)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .margin({ bottom: 10 })
      }, (shelf: HomeShelf) => (shelf.library.sourceId === undefined ? '' : shelf.library.sourceId) + ':' + shelf.library.id)
    } else if (this.shelfLoading) {
      Row() {
        Text('◌')
          .fontSize(15)
          .fontColor(CYAN)
        Text('正在整理各媒体库的最新内容…')
          .fontSize(12)
          .fontColor(MUTED)
          .margin({ left: 8 })
      }
      .width('100%')
      .margin({ bottom: 18 })
    }
  }

  @Builder
  buildHome() {
    Stack({ alignContent: Alignment.TopStart }) {
      this.buildHomeWall()
      Scroll() {
        Column() {
          if (this.sources.length === 0) {
            this.buildWelcome()
          } else if (this.connectedIds.length === 0 && (this.connectingIds.length > 0 || this.feedLoading)) {
            this.buildFeedLoading()
          } else if (this.connectedIds.length === 0) {
            this.buildConnectError()
          } else {
            if (this.feedError.length > 0) {
              Row() {
                Text('!')
                  .fontSize(13)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(GOLD)
                  .width(24)
                  .height(24)
                  .textAlign(TextAlign.Center)
                  .borderRadius(12)
                  .backgroundColor('#33FFC46B')
                Text(this.feedError)
                  .fontSize(13)
                  .fontColor(GOLD)
                  .margin({ left: 10 })
                  .layoutWeight(1)
                Text('重试')
                  .fontSize(13)
                  .fontColor(TEXT)
                  .padding({ left: 14, right: 14, top: 6, bottom: 6 })
                  .borderRadius(9)
                  .backgroundColor('#2A3558')
                  .onClick(() => {
                    this.loadFeed();
                  })
              }
              .width('100%')
              .padding(12)
              .borderRadius(14)
              .backgroundColor('#22FFC46B')
              .margin({ bottom: 16 })
            }
            if (this.connectingIds.length > 0) {
              Row() {
                Text('◌')
                  .fontSize(13)
                  .fontColor(CYAN)
                Text('仍有 ' + this.connectingIds.length + ' 个媒体源正在连接，已显示的内容来自已连接源。')
                  .fontSize(12)
                  .fontColor(MUTED)
                  .margin({ left: 8 })
                  .layoutWeight(1)
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .borderRadius(12)
              .backgroundColor('#101B33')
              .border({ width: 1, color: LINE })
              .margin({ bottom: 16 })
            }

            // ---- 推荐（轮播 Hero + 圆点指示器）----
            this.buildHeroSection()

            // ---- 继续观看（最近观看记录，所有已连接源聚合）----
            this.buildResumeSection()

            // ---- 我的媒体（来自全部已连接源的影视库）----
            Row() {
              Text('我的媒体')
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(TEXT)
              Text(this.videoLibraries().length + ' 个')
                .fontSize(12)
                .fontColor(DIM)
                .margin({ left: 10 })
              Blank()
              Text('全部媒体库  ›')
                .fontSize(12)
                .fontColor(MUTED)
                .onClick(() => {
                  this.goNav('libraries');
                })
            }
            .width('100%')
            .margin({ bottom: 16 })
            if (this.videoLibraries().length > 0) {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.videoLibraries(), (lib: LibraryInfo, index: number) => {
                  Column() {
                    LibraryCard({
                      lib: lib,
                      accent: this.libraryAccent(index),
                      onTap: (x: LibraryInfo) => {
                        this.openLibrary(x);
                      }
                    })
                  }
                  .width('25%')
                  .padding({ right: 16, bottom: 20 })
                }, (lib: LibraryInfo, index: number) => (lib.sourceId === undefined ? '' : lib.sourceId) + ':' + lib.id + ':' + index)
              }
              .width('100%')
            } else {
              this.buildHomeEmpty('已连接的媒体源暂未提供影视库。')
            }

            // ---- 最近更新（影视，横向海报栏）----
            this.buildLatestSection()

            // ---- 各影视库推荐栏（电视剧 / 电影 / 动漫 ...）----
            this.buildShelvesSection()

            // ---- 音乐最近添加（Navidrome / Emby / Plex 聚合）----
            Row() {
              Text('音乐最近添加')
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(TEXT)
              Text(this.musicLatest().length + ' 项')
                .fontSize(12)
                .fontColor(DIM)
                .margin({ left: 10 })
              Blank()
              Text('进入音乐  ›')
                .fontSize(12)
                .fontColor(MUTED)
                .onClick(() => {
                  this.goNav('music');
                })
            }
            .width('100%')
            .margin({ bottom: 16 })
            if (this.musicLatest().length > 0) {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.musicLatest(), (it: MediaItem) => {
                  Column() {
                    MediaCard({
                      item: it,
                      artUrl: this.artUrlFor(it),
                      artSourceId: this.artSourceFor(it),
                      onTap: (x: MediaItem) => {
                        this.onItemFromAnywhere(x);
                      }
                    })
                    Text(this.sourceNameOf(it.sourceId))
                      .fontSize(10)
                      .fontColor(DIM)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .margin({ top: 4 })
                      .width('100%')
                  }
                  .width('20%')
                  .padding({ right: 16, bottom: 22 })
                }, (it: MediaItem) => it.sourceId + ':' + it.id)
              }
              .width('100%')
            } else {
              this.buildHomeEmpty('暂无音乐最近添加。连接 Navidrome，或带音乐库的 Emby / Plex 后，这里会显示最近添加的音乐。')
            }
          }
        }
        .width('100%')
        .padding({ left: 28, right: 28, top: 8, bottom: 40 })
        .alignItems(HorizontalAlign.Start)
      }
      .scrollBar(BarState.Off)
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .layoutWeight(1)
    .alignContent(Alignment.TopStart)
  }

  // ------------------------------------------------------------------ main content switch

  @Builder
  buildMain() {
    if (this.nav === 'home') {
      this.buildHome()
    } else if (this.nav === 'libraries') {
      this.buildLibraries()
    } else if (this.nav === 'music') {
      this.buildMusic()
    } else if (this.nav === 'local') {
      this.buildLocal()
    } else if (this.nav === 'sources') {
      this.buildSources()
    } else if (this.nav === 'settings') {
      this.buildSettings()
    } else if (this.nav === 'search') {
      this.buildSearch()
    }
  }

  // ------------------------------------------------------------------ browse helpers

  private pageIsSongList(): boolean {
    if (this.pageItems.length === 0) { return false; }
    for (let i = 0; i < this.pageItems.length; i++) {
      if (this.pageItems[i].kind !== Kinds.SONG) { return false; }
    }
    return true;
  }

  private pageIsEpisodeList(): boolean {
    if (this.pageItems.length === 0) { return false; }
    for (let i = 0; i < this.pageItems.length; i++) {
      if (this.pageItems[i].kind !== Kinds.EPISODE) { return false; }
    }
    return true;
  }

  private pageIsArtistList(): boolean {
    if (this.pageItems.length === 0) { return false; }
    for (let i = 0; i < this.pageItems.length; i++) {
      if (this.pageItems[i].kind !== Kinds.ARTIST) { return false; }
    }
    return true;
  }

  // Song and artist lists are paged 20 rows at a time (prev / next pager); other browse
  // pages keep the "加载更多" batch mounting.
  private pageUsesPager(): boolean {
    return this.pageIsSongList() || this.pageIsArtistList();
  }

  private isCurrentItem(id: string): boolean {
    const d: PlaybackDescriptor | null = this.playingDesc;
    return d !== null && d.itemId === id;
  }

  private isCurrentEntry(item: MediaItem): boolean {
    const d: PlaybackDescriptor | null = this.playingDesc;
    return d !== null && d.itemId === item.id && d.sourceId === item.sourceId;
  }

  private pageEmptyHint(): string {
    if (this.crumbs.length === 0) { return '这里还没有内容'; }
    const top: NavCrumb = this.crumbs[this.crumbs.length - 1];
    if (top.item.id === '__all_songs__') { return '已连接的媒体源中没有可枚举的歌曲，或音乐库尚未完成扫描'; }
    const k: string = top.item.kind;
    if (k === Kinds.LIBRARY) { return '该媒体库为空，或服务器尚未完成扫描'; }
    if (k === Kinds.SERIES || k === Kinds.SEASON) { return '没有找到可播放的剧集'; }
    if (k === Kinds.ARTIST) { return '该艺人下没有专辑'; }
    if (k === Kinds.ALBUM) { return '该专辑下没有歌曲'; }
    return '没有找到内容';
  }

  private retryBrowse(): void {
    if (this.crumbs.length === 0) { return; }
    const top: NavCrumb = this.crumbs[this.crumbs.length - 1];
    if (top.item.id === '__all_songs__') {
      this.openAllSongs();
      return;
    }
    this.loadItemPage(top.item, top.title, false);
  }

  @Builder
  buildPageMore() {
    Row() {
      Text('加载更多（还有 ' + this.morePageItems() + ' 项）')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(TEXT)
        .padding({ left: 20, right: 20, top: 10, bottom: 10 })
        .borderRadius(11)
        .backgroundColor(CARD_2)
        .border({ width: 1, color: LINE })
        .onClick(() => {
          this.loadMorePageItems();
        })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .margin({ top: 6, bottom: 10 })
  }

  @Builder
  buildMusicPager() {
    Row() {
      Text('‹ 上一页')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.pagerSafeIndex() > 0 ? TEXT : DIM)
        .padding({ left: 18, right: 18, top: 9, bottom: 9 })
        .borderRadius(11)
        .backgroundColor(this.pagerSafeIndex() > 0 ? CARD_2 : CARD)
        .border({ width: 1, color: LINE })
        .onClick(() => {
          this.pagerGo(this.pagerSafeIndex() - 1);
        })
      Text('第 ' + (this.pagerSafeIndex() + 1) + ' / ' + this.pagerPageCount() + ' 页')
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor(TEXT)
        .margin({ left: 16, right: 16 })
      Text('下一页 ›')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.pagerSafeIndex() < this.pagerPageCount() - 1 ? TEXT : DIM)
        .padding({ left: 18, right: 18, top: 9, bottom: 9 })
        .borderRadius(11)
        .backgroundColor(this.pagerSafeIndex() < this.pagerPageCount() - 1 ? CARD_2 : CARD)
        .border({ width: 1, color: LINE })
        .onClick(() => {
          this.pagerGo(this.pagerSafeIndex() + 1);
        })
      Text('共 ' + this.pageItems.length + ' 项 · 每页 ' + MUSIC_PAGE_SIZE + ' 项')
        .fontSize(12)
        .fontColor(DIM)
        .margin({ left: 16 })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .margin({ top: 8, bottom: 12 })
  }

  // ------------------------------------------------------------------ 影视库

  @Builder
  buildLibraries() {
    Stack({ alignContent: Alignment.TopStart }) {
      this.buildHomeWall()
      Scroll() {
        Column() {
        if (this.crumbs.length > 0) {
          Row() {
            Text('‹ 返回')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(TEXT)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(9)
              .backgroundColor(CARD_2)
              .onClick(() => {
                this.onCrumbBack();
              })
            ForEach(this.crumbs, (c: NavCrumb, index: number) => {
              Text('›')
                .fontSize(14)
                .fontColor(DIM)
                .margin({ left: 8, right: 8 })
              Text(c.title)
                .fontSize(13)
                .fontColor(index === this.crumbs.length - 1 ? TEXT : MUTED)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 190 })
                .onClick(() => {
                  this.onCrumb(index);
                })
            }, (c: NavCrumb, index: number) => index + ':' + c.title)
            Blank()
            Text('刷新')
              .fontSize(12)
              .fontColor(MUTED)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(9)
              .backgroundColor(CARD)
              .onClick(() => {
                this.retryBrowse();
              })
          }
          .width('100%')
          .margin({ bottom: 16 })

          Text(this.pageTitle)
            .fontSize(25)
            .fontWeight(FontWeight.Bold)
            .fontColor(TEXT)
            .margin({ bottom: 6 })
          Text(!this.pageLoading && this.pageError.length === 0 ? this.pageItems.length + ' 项内容' : ' ')
            .fontSize(12)
            .fontColor(DIM)
            .margin({ bottom: 18 })

          if (this.pageLoading) {
            Column() {
              Text('◌')
                .fontSize(30)
                .fontColor(CYAN)
              Text('正在加载…')
                .fontSize(14)
                .fontColor(MUTED)
                .margin({ top: 10 })
            }
            .width('100%')
            .padding(44)
            .borderRadius(20)
            .backgroundColor(CARD)
            .border({ width: 1, color: LINE })
          } else if (this.pageError.length > 0) {
            Column() {
              Text('加载失败')
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(TEXT)
              Text(this.pageError)
                .fontSize(13)
                .fontColor(DANGER)
                .margin({ top: 8 })
              Text('重试')
                .fontSize(13)
                .fontColor('#FFFFFF')
                .padding({ left: 18, right: 18, top: 8, bottom: 8 })
                .borderRadius(10)
                .backgroundColor('#3A4E92')
                .margin({ top: 16 })
                .onClick(() => {
                  this.retryBrowse();
                })
            }
            .width('100%')
            .padding(34)
            .borderRadius(20)
            .backgroundColor(CARD)
            .border({ width: 1, color: LINE })
            .alignItems(HorizontalAlign.Start)
          } else if (this.pageItems.length === 0) {
            Column() {
              Text('∅')
                .fontSize(30)
                .fontColor(DIM)
              Text(this.pageEmptyHint())
                .fontSize(14)
                .fontColor(MUTED)
                .margin({ top: 10 })
            }
            .width('100%')
            .padding(44)
            .borderRadius(20)
            .backgroundColor(CARD)
            .border({ width: 1, color: LINE })
          } else if (this.pageIsSongList()) {
            Column() {
              ForEach(this.visiblePageItems(), (it: MediaItem, index: number) => {
                Row() {
                  Text(`${this.pagerOffset() + index + 1}`)
                    .fontSize(12)
                    .fontColor(DIM)
                    .width(28)
                    .textAlign(TextAlign.Center)
                  Stack() {
                    RemoteImage({
                      url: this.artUrlFor(it),
                      sourceId: this.artSourceFor(it),
                      radius: 9,
                      fallbackText: it.title
                    })
                  }
                  .width(46)
                  .height(46)
                  Text(it.title)
                    .fontSize(14)
                    .fontWeight(this.isCurrentEntry(it) ? FontWeight.Bold : FontWeight.Medium)
                    .fontColor(this.isCurrentEntry(it) ? CYAN : TEXT)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                    .margin({ left: 14 })
                  Text(it.subtitle === undefined ? '' : it.subtitle)
                    .fontSize(12)
                    .fontColor(MUTED)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width(220)
                    .margin({ left: 14 })
                  Text(it.extra === undefined ? '' : it.extra.toUpperCase())
                    .fontSize(10)
                    .fontColor(DIM)
                    .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                    .borderRadius(6)
                    .backgroundColor('#00000000')
                    .border({ width: 1, color: LINE })
                    .width(56)
                    .textAlign(TextAlign.Center)
                  Text(this.sourceNameOf(it.sourceId))
                    .fontSize(11)
                    .fontColor(DIM)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width(112)
                    .margin({ left: 10 })
                  Text(formatTime(it.durationMs === undefined ? 0 : it.durationMs))
                    .fontSize(12)
                    .fontColor(MUTED)
                    .width(64)
                    .textAlign(TextAlign.End)
                  Text(this.isCurrentEntry(it) && this.playState === 'playing' ? '❚❚' : '▶')
                    .fontSize(12)
                    .fontColor('#FFFFFF')
                    .width(34)
                    .height(34)
                    .textAlign(TextAlign.Center)
                    .borderRadius(17)
                    .backgroundColor('#2C3C72')
                    .margin({ left: 14 })
                }
                .width('100%')
                .padding({ left: 8, right: 12, top: 8, bottom: 8 })
                .borderRadius(14)
                .backgroundColor(this.isCurrentEntry(it) ? '#17233F' : CARD)
                .margin({ bottom: 8 })
                .onClick(() => {
                  this.playSongFromItems(it, this.pageItems);
                })
              }, (it: MediaItem, index: number) => it.sourceId + ':' + it.id + ':' + index)
            }
            .width('100%')
          } else if (this.pageIsEpisodeList()) {
            Column() {
              ForEach(this.visiblePageItems(), (it: MediaItem) => {
                Row() {
                  Stack() {
                    RemoteImage({
                      url: this.artUrlFor(it),
                      sourceId: this.artSourceFor(it),
                      radius: 12,
                      wide: true,
                      fallbackText: it.title
                    })
                  }
                  .width(132)
                  .height(76)
                  Column() {
                    Row() {
                      Text(it.title)
                        .fontSize(15)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(this.isCurrentEntry(it) ? CYAN : TEXT)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                      Text(formatTime(it.durationMs === undefined ? 0 : it.durationMs))
                        .fontSize(12)
                        .fontColor(MUTED)
                        .margin({ left: 10 })
                    }
                    .width('100%')
                    Text(it.subtitle === undefined || it.subtitle.length === 0 ? '第 ' + (it.index === undefined ? 1 : it.index) + ' 集' : it.subtitle)
                      .fontSize(12)
                      .fontColor(MUTED)
                      .margin({ top: 4 })
                      .width('100%')
                    if (it.overview !== undefined && it.overview.length > 0) {
                      Text(it.overview)
                        .fontSize(12)
                        .fontColor(DIM)
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .lineHeight(18)
                        .margin({ top: 6 })
                        .width('100%')
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  .margin({ left: 16 })
                  Text('▶')
                    .fontSize(13)
                    .fontColor('#FFFFFF')
                    .width(36)
                    .height(36)
                    .textAlign(TextAlign.Center)
                    .borderRadius(18)
                    .backgroundColor('#2C3C72')
                    .margin({ left: 12 })
                }
                .width('100%')
                .padding(12)
                .borderRadius(16)
                .backgroundColor(this.isCurrentEntry(it) ? '#17233F' : CARD)
                .margin({ bottom: 10 })
                .onClick(() => {
                  this.startPlayback(it, false, false);
                })
              }, (it: MediaItem) => it.sourceId + ':' + it.id)
            }
            .width('100%')
          } else {
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.visiblePageItems(), (it: MediaItem) => {
                Column() {
                  MediaCard({
                    item: it,
                    artUrl: this.artUrlFor(it),
                    artSourceId: this.artSourceFor(it),
                    showProgress: true,
                    onTap: (x: MediaItem) => {
                      this.onItemTap(x);
                    }
                  })
                }
                .width('20%')
                .padding({ right: 16, bottom: 22 })
              }, (it: MediaItem) => it.sourceId + ':' + it.id + ':' + (it.progress === undefined ? 0 : it.progress) + ':' + (it.poster === undefined ? 0 : it.poster.length))
            }
            .width('100%')
          }
          if (this.pageUsesPager() && this.pageItems.length > MUSIC_PAGE_SIZE) {
            this.buildMusicPager()
          }
          if (this.morePageItems() > 0) {
            this.buildPageMore()
          }
        } else {
          Row() {
            Column() {
              Text('影视库')
                .fontSize(25)
                .fontWeight(FontWeight.Bold)
                .fontColor(TEXT)
              Text(this.connectedIds.length > 0 ? '已连接 ' + this.connectedIds.length + ' 个源 · 共 ' + this.videoLibraries().length + ' 个影视库' : '连接媒体源后在这里浏览全部媒体库')
                .fontSize(12)
                .fontColor(DIM)
                .margin({ top: 5 })
            }
            .alignItems(HorizontalAlign.Start)
            Blank()
            Text('＋ 添加媒体源')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(TEXT)
              .padding({ left: 16, right: 16, top: 9, bottom: 9 })
              .borderRadius(11)
              .backgroundColor(CARD_2)
              .border({ width: 1, color: LINE })
              .onClick(() => {
                this.openAddSource();
              })
          }
          .width('100%')
          .margin({ bottom: 22 })

          if (this.connectedIds.length === 0) {
            Column() {
              Text('还没有连接媒体源')
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor(TEXT)
              Text('添加 Emby、Jellyfin、Plex、飞牛影视等媒体服务器后，即可在这里按媒体库浏览电影、剧集与音乐。')
                .fontSize(13)
                .fontColor(MUTED)
                .lineHeight(21)
                .margin({ top: 8 })
                .width('72%')
              Text('添加媒体源')
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
                .padding({ left: 22, right: 22, top: 11, bottom: 11 })
                .borderRadius(12)
                .linearGradient({ angle: 110, colors: [['#5B7CFF', 0.0], ['#A05CFF', 1.0]] })
                .margin({ top: 18 })
                .onClick(() => {
                  this.openAddSource();
                })
            }
            .width('100%')
            .padding(38)
            .borderRadius(22)
            .backgroundColor(CARD)
            .border({ width: 1, color: LINE })
            .alignItems(HorizontalAlign.Start)
          } else if (this.feedLoading && this.videoLibraries().length === 0) {
            this.buildFeedLoading()
          } else if (this.videoLibraries().length === 0) {
            Column() {
              Text('没有发现媒体库')
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(TEXT)
              Text(this.feedError.length > 0 ? this.feedError : '服务器上没有可用的媒体库，请先在服务器端创建并扫描媒体库。')
                .fontSize(13)
                .fontColor(MUTED)
                .margin({ top: 8 })
                .lineHeight(20)
              Text('刷新媒体库')
                .fontSize(13)
                .fontColor('#FFFFFF')
                .padding({ left: 18, right: 18, top: 9, bottom: 9 })
                .borderRadius(10)
                .backgroundColor('#3A4E92')
                .margin({ top: 16 })
                .onClick(() => {
                  this.loadFeed();
                })
            }
            .width('100%')
            .padding(34)
            .borderRadius(20)
            .backgroundColor(CARD)
            .border({ width: 1, color: LINE })
            .alignItems(HorizontalAlign.Start)
          } else {
            this.buildHeroSection()
            this.buildResumeSection()
            Row() {
              Text('媒体库')
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(TEXT)
              Text(this.videoLibraries().length + ' 个')
                .fontSize(12)
                .fontColor(DIM)
                .margin({ left: 10 })
              Blank()
              Text('＋ 添加媒体源')
                .fontSize(12)
                .fontColor(MUTED)
                .onClick(() => {
                  this.openAddSource();
                })
            }
            .width('100%')
            .margin({ bottom: 16 })
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.videoLibraries(), (lib: LibraryInfo, index: number) => {
                Column() {
                  LibraryCard({
                    lib: lib,
                    accent: this.libraryAccent(index),
                    onTap: (x: LibraryInfo) => {
                      this.openLibrary(x);
                    }
                  })
                }
                .width('25%')
                .padding({ right: 18, bottom: 20 })
              }, (lib: LibraryInfo, index: number) => (lib.sourceId === undefined ? '' : lib.sourceId) + ':' + lib.id + ':' + index)
            }
            .width('100%')
            this.buildLatestSection()
            this.buildShelvesSection()
          }
        }
      }
      .width('100%')
      .padding({ left: 28, right: 28, top: 8, bottom: 40 })
      .alignItems(HorizontalAlign.Start)
    }
    .scrollBar(BarState.Off)
    .width('100%')
    .height('100%')
    }
    .width('100%')
    .layoutWeight(1)
    .alignContent(Alignment.TopStart)
  }

  // ------------------------------------------------------------------ 音乐

  @Builder
  buildMusic() {
    Scroll() {
      Column() {
        if (this.crumbs.length > 0) {
          Row() {
            Text('‹ 返回')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(TEXT)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(9)
              .backgroundColor(CARD_2)
              .onClick(() => {
                this.onCrumbBack();
              })
            ForEach(this.crumbs, (c: NavCrumb, index: number) => {
              Text('›')
                .fontSize(14)
                .fontColor(DIM)
                .margin({ left: 8, right: 8 })
              Text(c.title)
                .fontSize(13)
                .fontColor(index === this.crumbs.length - 1 ? TEXT : MUTED)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 190 })
                .onClick(() => {
                  this.onCrumb(index);
                })
            }, (c: NavCrumb, index: number) => index + ':' + c.title)
            Blank()
            Text('刷新')
              .fontSize(12)
              .fontColor(MUTED)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(9)
              .backgroundColor(CARD)
              .onClick(() => {
                this.retryBrowse();
              })
          }
          .width('100%')
          .margin({ bottom: 16 })

          Text(this.pageTitle)
            .fontSize(25)
            .fontWeight(FontWeight.Bold)
            .fontColor(TEXT)
            .margin({ bottom: 6 })
          Text(!this.pageLoading && this.pageError.length === 0 ? this.pageItems.length + ' 项内容' : ' ')
            .fontSize(12)
            .fontColor(DIM)
            .margin({ bottom: 18 })

          if (this.pageLoading) {
            Column() {
              Text('◌')
                .fontSize(30)
                .fontColor(CYAN)
              Text('正在加载…')
                .fontSize(14)
                .fontColor(MUTED)
                .margin({ top: 10 })
            }
            .width('100%')
            .padding(44)
            .borderRadius(20)
            .backgroundColor(CARD)
            .border({ width: 1, color: LINE })
          } else if (this.pageError.length > 0) {
            Column() {
              Text('加载失败')
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(TEXT)
              Text(this.pageError)
                .fontSize(13)
                .fontColor(DANGER)
                .margin({ top: 8 })
              Text('重试')
                .fontSize(13)
                .fontColor('#FFFFFF')
                .padding({ left: 18, right: 18, top: 8, bottom: 8 })
                .borderRadius(10)
                .backgroundColor('#3A4E92')
                .margin({ top: 16 })
                .onClick(() => {
                  this.retryBrowse();
                })
            }
            .width('100%')
            .padding(34)
            .borderRadius(20)
            .backgroundColor(CARD)
            .border({ width: 1, color: LINE })
            .alignItems(HorizontalAlign.Start)
          } else if (this.pageItems.length === 0) {
            Column() {
              Text('∅')
                .fontSize(30)
                .fontColor(DIM)
              Text(this.pageEmptyHint())
                .fontSize(14)
                .fontColor(MUTED)
                .margin({ top: 10 })
            }
            .width('100%')
            .padding(44)
            .borderRadius(20)
            .backgroundColor(CARD)
            .border({ width: 1, color: LINE })
          } else if (this.pageIsSongList()) {
            Column() {
              ForEach(this.visiblePageItems(), (it: MediaItem, index: number) => {
                Row() {
                  Text(`${this.pagerOffset() + index + 1}`)
                    .fontSize(12)
                    .fontColor(DIM)
                    .width(28)
                    .textAlign(TextAlign.Center)
                  Stack() {
                    RemoteImage({
                      url: this.artUrlFor(it),
                      sourceId: this.artSourceFor(it),
                      radius: 9,
                      fallbackText: it.title
                    })
                  }
                  .width(46)
                  .height(46)
                  Text(it.title)
                    .fontSize(14)
                    .fontWeight(this.isCurrentEntry(it) ? FontWeight.Bold : FontWeight.Medium)
                    .fontColor(this.isCurrentEntry(it) ? CYAN : TEXT)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                    .margin({ left: 14 })
                  Text(it.subtitle === undefined ? '' : it.subtitle)
                    .fontSize(12)
                    .fontColor(MUTED)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width(220)
                    .margin({ left: 14 })
                  Text(it.extra === undefined ? '' : it.extra.toUpperCase())
                    .fontSize(10)
                    .fontColor(DIM)
                    .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                    .borderRadius(6)
                    .border({ width: 1, color: LINE })
                    .width(56)
                    .textAlign(TextAlign.Center)
                  Text(formatTime(it.durationMs === undefined ? 0 : it.durationMs))
                    .fontSize(12)
                    .fontColor(MUTED)
                    .width(64)
                    .textAlign(TextAlign.End)
                  Text(this.isCurrentEntry(it) && this.playState === 'playing' ? '❚❚' : '▶')
                    .fontSize(12)
                    .fontColor('#FFFFFF')
                    .width(34)
                    .height(34)
                    .textAlign(TextAlign.Center)
                    .borderRadius(17)
                    .backgroundColor('#2C3C72')
                    .margin({ left: 14 })
                }
                .width('100%')
                .padding({ left: 8, right: 12, top: 8, bottom: 8 })
                .borderRadius(14)
                .backgroundColor(this.isCurrentEntry(it) ? '#17233F' : CARD)
                .margin({ bottom: 8 })
                .onClick(() => {
                  this.playSongFromItems(it, this.pageItems);
                })
              }, (it: MediaItem, index: number) => it.sourceId + ':' + it.id + ':' + index)
            }
            .width('100%')
          } else {
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.visiblePageItems(), (it: MediaItem) => {
                Column() {
                  MediaCard({
                    item: it,
                    artUrl: this.artUrlFor(it),
                    artSourceId: this.artSourceFor(it),
                    onTap: (x: MediaItem) => {
                      this.onItemTap(x);
                    }
                  })
                }
                .width('20%')
                .padding({ right: 16, bottom: 22 })
              }, (it: MediaItem) => it.sourceId + ':' + it.id + ':' + (it.poster === undefined ? 0 : it.poster.length))
            }
            .width('100%')
          }
          if (this.pageUsesPager() && this.pageItems.length > MUSIC_PAGE_SIZE) {
            this.buildMusicPager()
          }
        } else {
          Row() {
            Column() {
              Text('音乐')
                .fontSize(25)
                .fontWeight(FontWeight.Bold)
                .fontColor(TEXT)
              Text('专辑、歌曲与同步歌词')
                .fontSize(12)
                .fontColor(DIM)
                .margin({ top: 5 })
            }
            .alignItems(HorizontalAlign.Start)
            Blank()
            Text('刷新')
              .fontSize(12)
              .fontColor(MUTED)
              .padding({ left: 14, right: 14, top: 8, bottom: 8 })
              .borderRadius(10)
              .backgroundColor(CARD)
              .onClick(() => {
                if (this.connected) { this.loadFeed(); }
              })
          }
          .width('100%')
          .margin({ bottom: 22 })

          if (this.connectedIds.length === 0) {
            Column() {
              Text('先连接一个音乐媒体源')
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor(TEXT)
              Text('支持 Navidrome / Subsonic、Emby / Jellyfin 音乐库与 Plex 音乐库，也可以直接播放本地音乐。')
                .fontSize(13)
                .fontColor(MUTED)
                .lineHeight(21)
                .margin({ top: 8 })
                .width('76%')
              Row() {
                Text('添加媒体源')
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#FFFFFF')
                  .padding({ left: 20, right: 20, top: 11, bottom: 11 })
                  .borderRadius(12)
                  .linearGradient({ angle: 110, colors: [['#5B7CFF', 0.0], ['#A05CFF', 1.0]] })
                  .onClick(() => {
                    this.openAddSource();
                  })
                Text('本地音乐')
                  .fontSize(14)
                  .fontColor(TEXT)
                  .padding({ left: 20, right: 20, top: 11, bottom: 11 })
                  .borderRadius(12)
                  .backgroundColor(CARD_2)
                  .margin({ left: 12 })
                  .onClick(() => {
                    this.localTab = 'audio';
                    this.goNav('local');
                  })
              }
              .margin({ top: 18 })
            }
            .width('100%')
            .padding(36)
            .borderRadius(22)
            .backgroundColor(CARD)
            .border({ width: 1, color: LINE })
            .alignItems(HorizontalAlign.Start)
          } else if (this.feedLoading && this.feed.libraries.length === 0 && this.feed.latest.length === 0) {
            this.buildFeedLoading()
          } else if (this.musicLibraries().length === 0 && this.musicLatest().length === 0) {
            Column() {
              Text('已连接的媒体源没有音乐内容')
                .fontSize(17)
                .fontWeight(FontWeight.Bold)
                .fontColor(TEXT)
              Text('在「' + this.connectedNames() + '」中没有发现音乐库。你可以连接 Navidrome 等音乐源，或使用「全部歌曲」尝试枚举，或在本地媒体中添加音乐文件。')
                .fontSize(13)
                .fontColor(MUTED)
                .lineHeight(21)
                .margin({ top: 8 })
                .width('80%')
              Row() {
                Text('浏览全部歌曲')
                  .fontSize(13)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#FFFFFF')
                  .padding({ left: 18, right: 18, top: 9, bottom: 9 })
                  .borderRadius(10)
                  .linearGradient({ angle: 110, colors: [['#5B7CFF', 0.0], ['#A05CFF', 1.0]] })
                  .onClick(() => {
                    this.openAllSongs();
                  })
                Text('浏览全部媒体库')
                  .fontSize(13)
                  .fontColor('#FFFFFF')
                  .padding({ left: 18, right: 18, top: 9, bottom: 9 })
                  .borderRadius(10)
                  .backgroundColor('#3A4E92')
                  .margin({ left: 12 })
                  .onClick(() => {
                    this.goNav('libraries');
                  })
                Text('添加本地音乐')
                  .fontSize(13)
                  .fontColor(TEXT)
                  .padding({ left: 18, right: 18, top: 9, bottom: 9 })
                  .borderRadius(10)
                  .backgroundColor(CARD_2)
                  .margin({ left: 12 })
                  .onClick(() => {
                    this.localTab = 'audio';
                    this.goNav('local');
                  })
              }
              .margin({ top: 18 })
            }
            .width('100%')
            .padding(36)
            .borderRadius(22)
            .backgroundColor(CARD)
            .border({ width: 1, color: LINE })
            .alignItems(HorizontalAlign.Start)
          } else {
            Row() {
              Row() {
                Text('♫')
                  .fontSize(24)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#FFFFFF')
                  .width(56)
                  .height(56)
                  .textAlign(TextAlign.Center)
                  .borderRadius(16)
                  .linearGradient({ angle: 140, colors: [['#5B7CFF', 0.0], ['#8A4DFF', 1.0]] })
                Column() {
                  Text('全部歌曲')
                    .fontSize(18)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(TEXT)
                  Text('聚合全部已连接音乐源的歌曲 · 支持上一首 / 下一首与播放模式')
                    .fontSize(12)
                    .fontColor(MUTED)
                    .margin({ top: 5 })
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                .margin({ left: 16 })
                Text('进入  ›')
                  .fontSize(13)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#FFFFFF')
                  .padding({ left: 16, right: 16, top: 9, bottom: 9 })
                  .borderRadius(11)
                  .backgroundColor('#2C3C72')
              }
              .layoutWeight(1)
              .padding(16)
              .borderRadius(18)
              .backgroundColor('#131D38')
              .border({ width: 1, color: '#314884' })
              .onClick(() => {
                this.openAllSongs();
              })
            }
            .width('100%')
            .margin({ bottom: 22 })

            if (this.musicLibraries().length > 0) {
              Text('音乐库')
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(TEXT)
                .margin({ bottom: 16 })
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.musicLibraries(), (lib: LibraryInfo, index: number) => {
                  Column() {
                    LibraryCard({
                      lib: lib,
                      accent: this.libraryAccent(index + 1),
                      onTap: (x: LibraryInfo) => {
                        this.openLibrary(x);
                      }
                    })
                  }
                  .width('25%')
                  .padding({ right: 18, bottom: 20 })
                }, (lib: LibraryInfo, index: number) => (lib.sourceId === undefined ? '' : lib.sourceId) + ':' + lib.id + ':' + index)
              }
              .width('100%')
              .margin({ bottom: 12 })
            }
            if (this.musicLatest().length > 0) {
              Text('最近添加')
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(TEXT)
                .margin({ bottom: 16 })
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.musicLatest(), (it: MediaItem) => {
                  Column() {
                    MediaCard({
                      item: it,
                      artUrl: this.artUrlFor(it),
                      artSourceId: this.artSourceFor(it),
                      onTap: (x: MediaItem) => {
                        this.onItemTap(x);
                      }
                    })
                    Text(this.sourceNameOf(it.sourceId))
                      .fontSize(10)
                      .fontColor(DIM)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .margin({ top: 4 })
                      .width('100%')
                  }
                  .width('20%')
                  .padding({ right: 16, bottom: 22 })
                }, (it: MediaItem) => it.sourceId + ':' + it.id)
              }
              .width('100%')
            }
          }
          if (this.morePageItems() > 0) {
            this.buildPageMore()
          }
        }
      }
      .width('100%')
      .padding({ left: 28, right: 28, top: 14, bottom: 40 })
      .alignItems(HorizontalAlign.Start)
    }
    .scrollBar(BarState.Off)
    .width('100%')
    .layoutWeight(1)
  }

  // ------------------------------------------------------------------ 本地媒体

  private localCount(): number {
    return this.localTab === 'video' ? this.localVideos.length : this.localAudio.length;
  }

  private localEmptyTitle(): string {
    return this.localTab === 'video' ? '还没有本地视频' : '还没有本地音乐';
  }

  private localEmptyHint(): string {
    if (this.localTab === 'video') {
      return '支持选择 MP4、MKV、MOV、AVI、TS、WebM 等常见视频文件。能否播放取决于系统 AVPlayer 对该封装与编码的支持。';
    }
    return '支持选择 MP3、FLAC、WAV、AAC、M4A、OGG、OPUS 等常见音频文件，本地音乐将显示歌名、歌手与专辑信息。';
  }

  @Builder
  buildLocal() {
    Column() {
      Row() {
        Column() {
          Text('本地媒体')
            .fontSize(25)
            .fontWeight(FontWeight.Bold)
            .fontColor(TEXT)
          Text('无需媒体服务器，直接播放设备上的视频与音乐')
            .fontSize(12)
            .fontColor(DIM)
            .margin({ top: 5 })
        }
        .alignItems(HorizontalAlign.Start)
        Blank()
        if (this.localBusy) {
          Text('正在读取文件信息…')
            .fontSize(12)
            .fontColor(GOLD)
            .margin({ right: 14 })
        }
        Text('＋ 添加视频')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(TEXT)
          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
          .borderRadius(11)
          .backgroundColor(CARD_2)
          .border({ width: 1, color: LINE })
          .onClick(() => {
            this.addLocalFiles(false);
          })
        Text('＋ 添加音乐')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
          .borderRadius(11)
          .linearGradient({ angle: 110, colors: [['#5B7CFF', 0.0], ['#A05CFF', 1.0]] })
          .margin({ left: 10 })
          .onClick(() => {
            this.addLocalFiles(true);
          })
      }
      .width('100%')
      .margin({ bottom: 20 })

      Row() {
        Text('本地视频  ' + this.localVideos.length)
          .fontSize(13)
          .fontWeight(this.localTab === 'video' ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(this.localTab === 'video' ? '#FFFFFF' : MUTED)
          .padding({ left: 18, right: 18, top: 9, bottom: 9 })
          .borderRadius(11)
          .backgroundColor(this.localTab === 'video' ? '#2C3C72' : CARD)
          .onClick(() => {
            this.localTab = 'video';
          })
        Text('本地音乐  ' + this.localAudio.length)
          .fontSize(13)
          .fontWeight(this.localTab === 'audio' ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(this.localTab === 'audio' ? '#FFFFFF' : MUTED)
          .padding({ left: 18, right: 18, top: 9, bottom: 9 })
          .borderRadius(11)
          .backgroundColor(this.localTab === 'audio' ? '#2C3C72' : CARD)
          .margin({ left: 10 })
          .onClick(() => {
            this.localTab = 'audio';
          })
      }
      .width('100%')
      .margin({ bottom: 18 })

      Scroll() {
        Column() {
          if (this.localCount() === 0) {
            Column() {
              Text(this.localTab === 'video' ? '▶' : '♫')
                .fontSize(36)
                .fontColor('#FFFFFF')
                .width(76)
                .height(76)
                .textAlign(TextAlign.Center)
                .borderRadius(22)
                .linearGradient({ angle: 140, colors: [['#2B3A78', 0.0], ['#3C256B', 1.0]] })
              Text(this.localEmptyTitle())
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(TEXT)
                .margin({ top: 18 })
              Text(this.localEmptyHint())
                .fontSize(13)
                .fontColor(MUTED)
                .lineHeight(21)
                .margin({ top: 8 })
                .width('72%')
              Text(this.localTab === 'video' ? '选择本地视频' : '选择本地音乐')
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
                .padding({ left: 22, right: 22, top: 11, bottom: 11 })
                .borderRadius(12)
                .linearGradient({ angle: 110, colors: [['#5B7CFF', 0.0], ['#A05CFF', 1.0]] })
                .margin({ top: 20 })
                .onClick(() => {
                  this.addLocalFiles(this.localTab === 'audio');
                })
              Text('提示：受系统沙箱限制，应用重启后可能需要重新选择文件。')
                .fontSize(11)
                .fontColor(DIM)
                .margin({ top: 16 })
            }
            .width('100%')
            .padding(40)
            .borderRadius(22)
            .backgroundColor(CARD)
            .border({ width: 1, color: LINE })
            .alignItems(HorizontalAlign.Center)
          } else if (this.localTab === 'video') {
            ForEach(this.localVideos, (it: MediaItem) => {
              Row() {
                Stack() {
                  Text('▶')
                    .fontSize(20)
                    .fontColor('#FFFFFF')
                }
                .width(62)
                .height(62)
                .borderRadius(15)
                .linearGradient({ angle: 140, colors: [['#2B3A78', 0.0], ['#3C256B', 1.0]] })
                Column() {
                  Row() {
                    Text(it.title)
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.isCurrentEntry(it) ? CYAN : TEXT)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                    if (this.isCurrentEntry(it) && this.playState === 'playing') {
                      Text('播放中')
                        .fontSize(10)
                        .fontColor(CYAN)
                        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                        .borderRadius(7)
                        .backgroundColor('#1F3D55')
                        .margin({ left: 10 })
                    }
                  }
                  .width('100%')
                  Text((it.fileName === undefined ? '' : it.fileName) + '  ·  ' +
                    (it.durationMs === undefined || it.durationMs <= 0 ? '时长未知' : formatTime(it.durationMs)))
                    .fontSize(12)
                    .fontColor(MUTED)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .margin({ top: 5 })
                    .width('100%')
                  Text(it.tag === undefined ? '' : it.tag)
                    .fontSize(10)
                    .fontColor(DIM)
                    .margin({ top: 4 })
                    .width('100%')
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                .margin({ left: 16 })
                Text('▶ 播放')
                  .fontSize(13)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#FFFFFF')
                  .padding({ left: 18, right: 18, top: 9, bottom: 9 })
                  .borderRadius(10)
                  .backgroundColor('#354A8C')
                  .margin({ left: 12 })
                Text('移除')
                  .fontSize(13)
                  .fontColor(MUTED)
                  .padding({ left: 14, right: 14, top: 9, bottom: 9 })
                  .borderRadius(10)
                  .backgroundColor(CARD_2)
                  .margin({ left: 8 })
                  .onClick(() => {
                    this.askConfirm('local', it.id, '移除本地文件', '从列表中移除「' + it.title + '」？这不会删除磁盘上的文件。');
                  })
              }
              .width('100%')
              .padding(13)
              .borderRadius(16)
              .backgroundColor(CARD)
              .border({ width: 1, color: this.isCurrentEntry(it) ? '#35529A' : LINE })
              .margin({ bottom: 10 })
              .onClick(() => {
                this.startPlayback(it, false, false);
              })
            }, (it: MediaItem) => it.sourceId + ':' + it.id)
          } else {
            ForEach(this.localAudio, (it: MediaItem) => {
              Row() {
                Stack() {
                  Text('♫')
                    .fontSize(24)
                    .fontColor('#FFFFFF')
                }
                .width(62)
                .height(62)
                .borderRadius(15)
                .linearGradient({ angle: 140, colors: [['#1E3F66', 0.0], ['#3A2468', 1.0]] })
                Column() {
                  Row() {
                    Text(it.title)
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.isCurrentEntry(it) ? CYAN : TEXT)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                    if (this.isCurrentEntry(it) && this.playState === 'playing') {
                      Text('播放中')
                        .fontSize(10)
                        .fontColor(CYAN)
                        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                        .borderRadius(7)
                        .backgroundColor('#1F3D55')
                        .margin({ left: 10 })
                    }
                  }
                  .width('100%')
                  Text(it.subtitle === undefined || it.subtitle.length === 0 ? (it.fileName === undefined ? '本地音乐' : it.fileName) : it.subtitle)
                    .fontSize(12)
                    .fontColor(MUTED)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .margin({ top: 5 })
                    .width('100%')
                  Text((it.fileName === undefined ? '' : it.fileName) + '  ·  ' +
                    (it.durationMs === undefined || it.durationMs <= 0 ? '时长未知' : formatTime(it.durationMs)))
                    .fontSize(11)
                    .fontColor(DIM)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .margin({ top: 4 })
                    .width('100%')
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                .margin({ left: 16 })
                Text(this.isCurrentEntry(it) && this.playState === 'playing' ? '❚❚ 暂停' : '▶ 播放')
                  .fontSize(13)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#FFFFFF')
                  .padding({ left: 18, right: 18, top: 9, bottom: 9 })
                  .borderRadius(10)
                  .backgroundColor('#354A8C')
                  .margin({ left: 12 })
                  .onClick(() => {
                    this.playSongFromItems(it, this.localAudio);
                  })
                Text('移除')
                  .fontSize(13)
                  .fontColor(MUTED)
                  .padding({ left: 14, right: 14, top: 9, bottom: 9 })
                  .borderRadius(10)
                  .backgroundColor(CARD_2)
                  .margin({ left: 8 })
                  .onClick(() => {
                    this.askConfirm('local', it.id, '移除本地文件', '从列表中移除「' + it.title + '」？这不会删除磁盘上的文件。');
                  })
              }
              .width('100%')
              .padding(13)
              .borderRadius(16)
              .backgroundColor(CARD)
              .border({ width: 1, color: this.isCurrentEntry(it) ? '#35529A' : LINE })
              .margin({ bottom: 10 })
            }, (it: MediaItem) => it.sourceId + ':' + it.id)
          }
        }
        .width('100%')
      }
      .scrollBar(BarState.Off)
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .layoutWeight(1)
    .padding({ left: 28, right: 28, top: 14, bottom: 16 })
    .alignItems(HorizontalAlign.Start)
  }

  // ------------------------------------------------------------------ 媒体源

  private sourceStatusText(cfg: SourceConfig): string {
    if (this.isSourceConnecting(cfg.id)) { return '连接中…'; }
    if (this.isSourceConnected(cfg.id)) { return '已连接'; }
    if (this.sourceErrorText(cfg.id).length > 0) { return '连接失败'; }
    return '未连接';
  }

  private sourceStatusColor(cfg: SourceConfig): string {
    if (this.isSourceConnecting(cfg.id)) { return GOLD; }
    if (this.isSourceConnected(cfg.id)) { return OK; }
    if (this.sourceErrorText(cfg.id).length > 0) { return DANGER; }
    return DIM;
  }

  private sourceConnectLabel(cfg: SourceConfig): string {
    if (this.isSourceConnecting(cfg.id)) { return '连接中…'; }
    if (this.isSourceConnected(cfg.id)) { return '重新连接'; }
    if (this.sourceErrorText(cfg.id).length > 0) { return '重试连接'; }
    return '连接';
  }

  private sourceConnectColor(cfg: SourceConfig): string {
    if (this.isSourceConnected(cfg.id)) { return '#24345E'; }
    return '#354A8C';
  }

  @Builder
  buildSources() {
    Scroll() {
      Column() {
        Row() {
          Column() {
            Text('媒体源')
              .fontSize(25)
              .fontWeight(FontWeight.Bold)
              .fontColor(TEXT)
            Text('同时连接 Emby、Navidrome、Plex、飞牛影视等多个媒体源，已连接的源不会因新增连接而断开')
              .fontSize(12)
              .fontColor(DIM)
              .margin({ top: 5 })
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          Text('＋ 添加媒体源')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .padding({ left: 18, right: 18, top: 10, bottom: 10 })
            .borderRadius(11)
            .linearGradient({ angle: 110, colors: [['#5B7CFF', 0.0], ['#A05CFF', 1.0]] })
            .onClick(() => {
              this.openAddSource();
            })
        }
        .width('100%')
        .margin({ bottom: 22 })

        if (this.sources.length > 0) {
          Column() {
            Row() {
              Column() {
                Text('连接概览')
                  .fontSize(13)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(CYAN)
                Text('已连接 ' + this.connectedIds.length + ' / ' + this.sources.length + ' 个媒体源' +
                  (this.connectingIds.length > 0 ? ' · ' + this.connectingIds.length + ' 个连接中' : ''))
                  .fontSize(22)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(TEXT)
                  .margin({ top: 8 })
                Text(this.connectedIds.length > 0 ? '同时在线：' + this.connectedNames() : '尚未连接任何媒体源')
                  .fontSize(12)
                  .fontColor(MUTED)
                  .margin({ top: 6 })
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              Text('全部重连')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
                .padding({ left: 16, right: 16, top: 9, bottom: 9 })
                .borderRadius(10)
                .backgroundColor('#354A8C')
                .margin({ left: 14 })
                .onClick(() => {
                  this.reconnectAll();
                })
            }
            .width('100%')

            if (this.sourceErrorSummary().length > 0) {
              Text('部分连接失败：' + this.sourceErrorSummary())
                .fontSize(12)
                .fontColor(DANGER)
                .lineHeight(19)
                .margin({ top: 12 })
                .width('100%')
            } else if (this.connected && this.feed.libraries.length > 0) {
              Text('首页已聚合 ' + this.feed.libraries.length + ' 个媒体库 · ' +
                (this.feed.latest.length + this.feed.resume.length) + ' 条内容')
                .fontSize(12)
                .fontColor(MUTED)
                .margin({ top: 12 })
                .width('100%')
            } else if (this.connected) {
              Text('正在加载已连接媒体源的内容…')
                .fontSize(12)
                .fontColor(MUTED)
                .margin({ top: 12 })
                .width('100%')
            }
          }
          .width('100%')
          .padding(20)
          .borderRadius(20)
          .linearGradient({ angle: 135, colors: [['#182449', 0.0], ['#121A2E', 0.7], ['#151428', 1.0]] })
          .border({ width: 1, color: '#2B3A6B' })
          .margin({ bottom: 24 })
        }

        Row() {
          Text('全部媒体源')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(TEXT)
          Text('  ' + this.sources.length + ' 个')
            .fontSize(12)
            .fontColor(DIM)
          Blank()
        }
        .width('100%')
        .margin({ bottom: 12 })

        if (this.sources.length === 0) {
          Column() {
            Text('◎')
              .fontSize(34)
              .fontColor(MUTED)
            Text('还没有添加媒体源')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(TEXT)
              .margin({ top: 12 })
            Text('点击右上角「添加媒体源」，选择协议并填写服务器地址与账号即可开始使用。之后添加的媒体源会与已连接的源同时在线。')
              .fontSize(13)
              .fontColor(MUTED)
              .margin({ top: 8 })
              .lineHeight(21)
          }
          .width('100%')
          .padding(34)
          .borderRadius(20)
          .backgroundColor(CARD)
          .border({ width: 1, color: LINE })
          .alignItems(HorizontalAlign.Start)
          .margin({ bottom: 16 })
        } else {
          ForEach(this.sources, (cfg: SourceConfig) => {
            Column() {
              Row() {
                Text(kindInfo(cfg.kind).glyph)
                  .fontSize(20)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#FFFFFF')
                  .width(48)
                  .height(48)
                  .textAlign(TextAlign.Center)
                  .borderRadius(14)
                  .linearGradient({ angle: 140, colors: [[kindInfo(cfg.kind).accent, 0.0], ['#1D2540', 1.0]] })
                Column() {
                  Row() {
                    Text(cfg.name)
                      .fontSize(16)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(TEXT)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .constraintSize({ maxWidth: 300 })
                    Row()
                      .width(8)
                      .height(8)
                      .borderRadius(4)
                      .backgroundColor(this.sourceStatusColor(cfg))
                      .margin({ left: 10 })
                    Text(this.sourceStatusText(cfg))
                      .fontSize(11)
                      .fontColor(this.sourceStatusColor(cfg))
                      .margin({ left: 6 })
                    if (cfg.id === this.activeSourceId && this.isSourceConnected(cfg.id)) {
                      Text('主源')
                        .fontSize(10)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(CYAN)
                        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                        .borderRadius(7)
                        .backgroundColor('#1C3A55')
                        .margin({ left: 10 })
                    }
                  }
                  Text(kindLabel(cfg.kind) + ' · ' + cfg.url)
                    .fontSize(12)
                    .fontColor(MUTED)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .margin({ top: 5 })
                    .width('100%')
                  Text((cfg.username.length > 0 ? '账号：' + cfg.username : '未保存账号') + '  ·  ' + kindInfo(cfg.kind).tagline)
                    .fontSize(11)
                    .fontColor(DIM)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .margin({ top: 4 })
                    .width('100%')
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                .margin({ left: 14 })
              }
              .width('100%')

              if (this.sourceErrorText(cfg.id).length > 0) {
                Text('错误：' + this.sourceErrorText(cfg.id))
                  .fontSize(12)
                  .fontColor(DANGER)
                  .lineHeight(19)
                  .margin({ top: 10 })
                  .width('100%')
              }

              Row() {
                Text(this.sourceConnectLabel(cfg))
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#FFFFFF')
                  .padding({ left: 16, right: 16, top: 8, bottom: 8 })
                  .borderRadius(10)
                  .backgroundColor(this.sourceConnectColor(cfg))
                  .opacity(this.isSourceConnecting(cfg.id) ? 0.6 : 1)
                  .onClick(() => {
                    if (!this.isSourceConnecting(cfg.id)) {
                      this.connectSource(cfg, true);
                    }
                  })
                Text('编辑')
                  .fontSize(13)
                  .fontColor(TEXT)
                  .padding({ left: 16, right: 16, top: 8, bottom: 8 })
                  .borderRadius(10)
                  .backgroundColor(CARD_2)
                  .margin({ left: 8 })
                  .onClick(() => {
                    this.openEditSource(cfg);
                  })
                Blank()
                Text('删除')
                  .fontSize(13)
                  .fontColor(DANGER)
                  .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                  .borderRadius(10)
                  .backgroundColor('#2A1B26')
                  .onClick(() => {
                    this.askConfirm('source', cfg.id, '删除媒体源', '确定删除「' + cfg.name + '」？删除后仅移除该源的连接与已保存登录信息，其他媒体源保持在线。');
                  })
              }
              .width('100%')
              .margin({ top: 14 })
            }
            .width('100%')
            .padding(16)
            .borderRadius(18)
            .backgroundColor(CARD)
            .border({ width: 1, color: cfg.id === this.activeSourceId ? '#35529A' : (this.isSourceConnected(cfg.id) ? '#2A4A46' : LINE) })
            .margin({ bottom: 12 })
          }, (cfg: SourceConfig) => cfg.id)
        }

        Column() {
          Text('支持协议与边界说明')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(TEXT)
          Text('• Emby / Jellyfin / Kinoflow / 极空间影视 / 绿联云影视（仅 Emby 兼容地址）：使用 Emby 协议，支持服务端转码回退。\n• Plex：使用 X-Plex-Token 连接，不支持 plex.tv OAuth 登录。\n• 飞牛影视：使用飞牛影视自有的 /v/api 接口（与飞牛 Web 端、飞牛播放器一致；填 NAS 网页端口 5666 或影视服务端口 8005 均可，自动尝试），支持原画直连 media/range 与网盘直连 play/play。\n• Navidrome：Subsonic API 1.16.1，支持同步歌词与 OpenSubsonic 结构化歌词。\n• 多源同时连接：每个媒体源保持独立会话与连接状态，首页、搜索与「全部歌曲」聚合所有已连接源；单个源失败不会影响其他源。\n• 绿联云影视：9443「媒体库服务」为未公开私有加密协议，本应用不提供原生直连；请使用 Emby 兼容地址、本地挂载或自定义 API。')
            .fontSize(12)
            .fontColor(MUTED)
            .lineHeight(21)
            .margin({ top: 10 })
            .width('100%')
        }
        .width('100%')
        .padding(18)
        .borderRadius(16)
        .backgroundColor('#0E1527')
        .border({ width: 1, color: LINE })
        .alignItems(HorizontalAlign.Start)
        .margin({ top: 8 })
      }
      .width('100%')
      .padding({ left: 28, right: 28, top: 14, bottom: 40 })
      .alignItems(HorizontalAlign.Start)
    }
    .scrollBar(BarState.Off)
    .width('100%')
    .layoutWeight(1)
  }

  // ------------------------------------------------------------------ 搜索

  @Builder
  buildSearch() {
    Scroll() {
      Column() {
        Text(this.submittedQuery.length > 0 ? '“' + this.submittedQuery + '” 的搜索结果' : '搜索')
          .fontSize(25)
          .fontWeight(FontWeight.Bold)
          .fontColor(TEXT)
        Text(this.searchLoading ? '正在搜索…' :
          (this.searchError.length > 0 ? '搜索失败' :
            (this.submittedQuery.length > 0 ? '在已连接的 ' + this.connectedIds.length + ' 个媒体源中找到 ' + this.searchResults.length + ' 个结果' : '在顶部输入关键词，搜索全部已连接媒体源中的影片、剧集、专辑与歌曲')))
          .fontSize(12)
          .fontColor(DIM)
          .margin({ top: 6, bottom: 20 })

        if (this.submittedQuery.length === 0) {
          Column() {
            Text('⌕')
              .fontSize(42)
              .fontColor(DIM)
            Text('输入关键词开始搜索')
              .fontSize(15)
              .fontColor(MUTED)
              .margin({ top: 10 })
          }
          .width('100%')
          .padding(46)
          .borderRadius(22)
          .backgroundColor(CARD)
          .border({ width: 1, color: LINE })
        } else if (this.searchLoading) {
          Column() {
            Text('◌')
              .fontSize(30)
              .fontColor(CYAN)
            Text('正在搜索…')
              .fontSize(14)
              .fontColor(MUTED)
              .margin({ top: 10 })
          }
          .width('100%')
          .padding(44)
          .borderRadius(20)
          .backgroundColor(CARD)
          .border({ width: 1, color: LINE })
        } else if (this.searchError.length > 0) {
          Column() {
            Text(this.searchError)
              .fontSize(13)
              .fontColor(DANGER)
            Text('重试')
              .fontSize(13)
              .fontColor('#FFFFFF')
              .padding({ left: 18, right: 18, top: 8, bottom: 8 })
              .borderRadius(10)
              .backgroundColor('#3A4E92')
              .margin({ top: 14 })
              .onClick(() => {
                this.doSearch();
              })
          }
          .width('100%')
          .padding(34)
          .borderRadius(20)
          .backgroundColor(CARD)
          .border({ width: 1, color: LINE })
          .alignItems(HorizontalAlign.Start)
        } else if (this.searchResults.length === 0) {
          Column() {
            Text('∅')
              .fontSize(32)
              .fontColor(DIM)
            Text('未找到相关内容')
              .fontSize(15)
              .fontColor(MUTED)
              .margin({ top: 10 })
            Text('换个关键词试试，或检查已连接的媒体源是否已索引该内容。')
              .fontSize(12)
              .fontColor(DIM)
              .margin({ top: 6 })
          }
          .width('100%')
          .padding(42)
          .borderRadius(20)
          .backgroundColor(CARD)
          .border({ width: 1, color: LINE })
          .alignItems(HorizontalAlign.Start)
        } else {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.searchResults, (it: MediaItem) => {
              Column() {
                MediaCard({
                  item: it,
                  artUrl: this.artUrlFor(it),
                  artSourceId: this.artSourceFor(it),
                  onTap: (x: MediaItem) => {
                    this.onItemFromAnywhere(x);
                  }
                })
              }
              .width('20%')
              .padding({ right: 16, bottom: 22 })
            }, (it: MediaItem) => it.sourceId + ':' + it.id + ':' + it.kind)
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 28, right: 28, top: 14, bottom: 40 })
      .alignItems(HorizontalAlign.Start)
    }
    .scrollBar(BarState.Off)
    .width('100%')
    .layoutWeight(1)
  }

  // ------------------------------------------------------------------ 设置

  private loadSettingsDrafts(): void {
    this.setHdr = this.settings.preferHdr;
    this.setAutoFallback = this.settings.autoTranscodeFallback;
    this.setBuffer = this.settings.bufferSeconds;
    this.setDebug = this.settings.showDebugInfo;
    this.setDesktopLyrics = this.settings.desktopLyrics;
    this.setFloatOpacity = clampFloatOpacity(this.settings.floatOpacity, DEFAULT_FLOAT_OPACITY);
    this.setVideoQuality = normalizeVideoQuality(this.settings.videoQuality);
    this.setVideoAspect = normalizeVideoAspect(this.settings.videoAspect);
    this.setDecodeMode = normalizeDecodeMode(this.settings.decodeMode);
    this.setCacheMode = normalizeVideoCacheMode(this.settings.videoCacheMode);
    this.setCacheLimit = normalizeVideoCacheLimitMB(this.settings.videoCacheLimitMB);
    this.setMusicCacheEnabled = normalizeMusicCacheEnabled(this.settings.musicCacheEnabled);
    this.setMusicCacheLimit = normalizeMusicCacheLimitMB(this.settings.musicCacheLimitMB);
    this.musicCacheUsed = musicCacheUsedBytes(this.cacheDir);
    this.videoCacheUsed = videoCacheUsedBytes(this.cacheDir);
    this.draftCover = this.settings.coverTemplate;
    this.draftLyrics = this.settings.lyricsTemplate;
    this.draftHeader = this.settings.customApiHeader;
    this.draftKey = this.settings.customApiKey;
    this.setEqEnabled = this.settings.eqEnabled === true;
    this.setEqPreset = normalizeEqPreset(this.settings.eqPreset);
    this.setEqCustom = normalizeEqGains(this.settings.eqCustom, EQ_DEFAULT_CUSTOM);
  }

  // ---- Music EQ helpers (5-band peaking EQ applied by the in-app FFmpeg audio pipeline) ----

  private selectEqPreset(id: string): void {
    const norm: string = normalizeEqPreset(id);
    this.setEqPreset = norm;
    if (norm !== 'custom') {
      // Keep the custom curve as an editable copy of the chosen preset.
      this.setEqCustom = eqPresetGains(norm, this.setEqCustom);
    }
    this.setEqEnabled = true;
    this.pushSettings();
    this.toast('音乐 EQ：' + eqPresetSummary(this.setEqEnabled, this.setEqPreset, this.setEqCustom));
  }

  private updateEqBand(index: number, value: number, commit: boolean): void {
    const next: number[] = normalizeEqGains(this.setEqCustom, EQ_DEFAULT_CUSTOM);
    if (index >= 0 && index < EqBands.COUNT) {
      next[index] = clampEqDb(Math.round(value));
    }
    this.setEqCustom = next;
    this.setEqPreset = 'custom';
    this.setEqEnabled = true;
    if (commit) {
      this.pushSettings();
    }
  }

  private resetEqCustom(): void {
    this.setEqCustom = normalizeEqGains(EQ_DEFAULT_CUSTOM, EQ_DEFAULT_CUSTOM);
    this.setEqPreset = 'custom';
    this.setEqEnabled = true;
    this.pushSettings();
    this.toast('自定义 EQ 已重置为平直曲线');
  }

  private eqPresetSelected(id: string): boolean {
    return normalizeEqPreset(this.setEqPreset) === id;
  }

  // ---- music cache ("音乐缓存") settings helpers ----

  private toggleMusicCacheEnabled(on: boolean): void {
    this.setMusicCacheEnabled = on;
    this.pushSettings();
    this.musicCacheUsed = musicCacheUsedBytes(this.cacheDir);
    this.toast(on ? '音乐缓存已开启' : '音乐缓存已关闭');
  }

  private stepMusicCacheLimit(delta: number): void {
    const next: number = stepMusicCacheLimitMB(this.setMusicCacheLimit, delta);
    if (next === this.setMusicCacheLimit) { return; }
    this.setMusicCacheLimit = next;
    this.pushSettings();
    this.toast('音乐缓存容量：' + musicCacheLimitLabel(next));
  }

  private clearMusicCacheNow(): void {
    const removed: number = clearMusicCache(this.cacheDir);
    this.musicCacheUsed = musicCacheUsedBytes(this.cacheDir);
    this.toast(removed > 0 ? '已清空音乐缓存（' + removed + ' 个缓存文件）' : '音乐缓存已是空的');
    AppLog.info('MusicCache', '手动清空音乐缓存：删除 ' + removed + ' 个缓存文件');
  }

  // ---- video disk cache ("缓冲/预加载" → 清空缓存) helpers ----

  private refreshVideoCacheUsed(): void {
    this.videoCacheUsed = videoCacheUsedBytes(this.cacheDir);
  }

  private clearVideoCacheNow(): void {
    const before: number = videoCacheUsedBytes(this.cacheDir);
    const removed: number = clearVideoCache(this.cacheDir);
    this.refreshVideoCacheUsed();
    if (removed > 0) {
      this.toast('已清空视频缓存（释放 ' + videoCacheUsageLabel(before) + '，删除 ' + removed + ' 个缓存文件）');
    } else {
      this.toast('视频缓存已是空的' + (this.playState === 'playing' ? '；正在播放的缓冲占用会在停止播放后自动释放' : ''));
    }
    AppLog.info('VideoCache', '手动清空视频缓存：删除 ' + removed + ' 个文件，释放 ' + before + ' 字节');
  }

  private pushSettings(): void {
    const header: string = this.draftHeader.trim().length > 0 ? this.draftHeader.trim() : 'X-API-Key';
    const s: AppSettings = {
      preferHdr: this.setHdr,
      hdrDefaultOff: true,
      autoTranscodeFallback: this.setAutoFallback,
      bufferSeconds: this.setBuffer,
      coverTemplate: this.draftCover.trim(),
      lyricsTemplate: this.draftLyrics.trim(),
      customApiHeader: header,
      customApiKey: this.draftKey.trim(),
      showDebugInfo: this.setDebug,
      desktopLyrics: this.setDesktopLyrics,
      playMode: this.playMode,
      floatOpacity: clampFloatOpacity(this.setFloatOpacity, DEFAULT_FLOAT_OPACITY),
      videoQuality: normalizeVideoQuality(this.setVideoQuality),
      qualityAutoResetV28: true,
      videoAspect: normalizeVideoAspect(this.setVideoAspect),
      decodeMode: normalizeDecodeMode(this.setDecodeMode),
      videoCacheMode: normalizeVideoCacheMode(this.setCacheMode),
      videoCacheLimitMB: normalizeVideoCacheLimitMB(this.setCacheLimit),
      videoCacheDefaultDisk: true,
      musicCacheEnabled: normalizeMusicCacheEnabled(this.setMusicCacheEnabled),
      musicCacheLimitMB: normalizeMusicCacheLimitMB(this.setMusicCacheLimit),
      eqEnabled: this.setEqEnabled === true,
      eqPreset: normalizeEqPreset(this.setEqPreset),
      eqCustom: normalizeEqGains(this.setEqCustom, EQ_DEFAULT_CUSTOM)
    };
    this.settings = s;
    setActiveVideoQuality(s.videoQuality);
    this.draftHeader = header;
    this.draftKey = s.customApiKey;
    this.store.saveSettings(s);
    this.applyCustomHeaders();
    const e: PlayerEngine | null = this.engine;
    if (e !== null) {
      e.configure(s.preferHdr, s.bufferSeconds);
      e.configureEq(s.eqEnabled, s.eqPreset, s.eqCustom);
      e.configureAspect(s.videoAspect);
      e.configureDecodeMode(s.decodeMode);
      e.configureCache(s.videoCacheMode, s.videoCacheLimitMB, this.cacheDir);
    }
    // Settings such as desktop lyrics change floating window visibility immediately.
    this.floating.resetLyricFailure();
    this.syncFloats();
  }

  private saveSettingsWithToast(): void {
    this.pushSettings();
    this.toast('设置已保存');
  }

  private customApiStatus(): string {
    const cover: string = this.settings.coverTemplate.length > 0 ? '封面模板已启用' : '封面模板未启用';
    const lyr: string = this.settings.lyricsTemplate.length > 0 ? '歌词模板已启用' : '歌词模板未启用';
    return cover + ' · ' + lyr + (this.settings.customApiKey.length > 0 ? ' · 请求头已配置' : '');
  }

  private templateHint(): string {
    return '占位符：{title} 标题、{artist} 歌手/作者、{album} 专辑、{id} 条目 ID，发送前会自动 URL 编码。';
  }

  private async exportDiagnosticLogs(): Promise<void> {
    if (this.logExporting) { return; }
    this.logExporting = true;
    this.logExportStatus = '正在打开保存位置选择…';
    AppLog.info('Export', '开始导出脱敏日志（当前 ' + AppLog.count() + ' 条）');
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const result: LogExportResult = await exportLogsToUserFile(ctx);
      this.logExportStatus = result.message;
      if (result.ok) {
        AppLog.info('Export', '脱敏日志导出成功：' + result.fileName + '（' + AppLog.count() + ' 条）');
      }
      this.toast(result.message);
    } catch (e) {
      const msg: string = this.errText(e as Object);
      this.logExportStatus = '导出失败：' + msg;
      AppLog.error('Export', '导出脱敏日志异常：' + msg);
      this.toast(this.logExportStatus);
    } finally {
      this.logExporting = false;
    }
  }

  @Builder
  buildSettings() {
    Scroll() {
      Column() {
        Row() {
          Column() {
            Text('设置')
              .fontSize(25)
              .fontWeight(FontWeight.Bold)
              .fontColor(TEXT)
            Text('播放行为、自定义封面与歌词 API、关于 KgdPlayer')
              .fontSize(12)
              .fontColor(DIM)
              .margin({ top: 5 })
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          Text('保存自定义 API 设置')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .padding({ left: 18, right: 18, top: 10, bottom: 10 })
            .borderRadius(11)
            .linearGradient({ angle: 110, colors: [['#5B7CFF', 0.0], ['#A05CFF', 1.0]] })
            .onClick(() => {
              this.saveSettingsWithToast();
            })
        }
        .width('100%')
        .margin({ bottom: 22 })

        Text('播放设置')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(MUTED)
          .margin({ bottom: 10 })
        Column() {
          Row() {
            Column() {
              Text('优先请求 HDR 输出')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
              Text('默认关闭；开启后在播放请求中附带 HDR 偏好（PlaybackStrategy.preferredHdr），实际输出仍由系统与显示设备决定。')
                .fontSize(12)
                .fontColor(MUTED)
                .margin({ top: 4 })
                .lineHeight(18)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Toggle({ type: ToggleType.Switch, isOn: this.setHdr })
              .selectedColor(ACCENT)
              .onChange((isOn: boolean) => {
                this.setHdr = isOn;
                this.pushSettings();
              })
          }
          .width('100%')
          .padding({ top: 14, bottom: 14 })

          Divider().color(LINE)

          Row() {
            Column() {
              Text('直连失败时自动切换服务端转码 / 硬解')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
              Text('播放回退链：应用内解码（按本机能力自动选硬解：NVDEC / 系统 AVCodec，不支持 / 失败时自动回退 FFmpeg 软解）→ 系统 AVPlayer 直连 / 本地硬解 → 服务端转码 / 硬解（由服务器转为 H.264 / AAC 的 HLS 流，可使用服务端硬件转码）。开启后，当应用内解码与系统解码器都无法播放直连流（如部分 HEVC、杜比视界、DTS 内容）时会自动切换到服务端转码。')
                .fontSize(12)
                .fontColor(MUTED)
                .margin({ top: 4 })
                .lineHeight(18)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Toggle({ type: ToggleType.Switch, isOn: this.setAutoFallback })
              .selectedColor(ACCENT)
              .margin({ left: 16 })
              .onChange((isOn: boolean) => {
                this.setAutoFallback = isOn;
                this.pushSettings();
              })
          }
          .width('100%')
          .padding({ top: 14, bottom: 14 })

          Divider().color(LINE)

          Column() {
            Row() {
              Text('解码器选择')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
              Blank()
              Text(decodeModeLabel(this.setDecodeMode))
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor(CYAN)
            }
            .width('100%')
            Text('决定应用内解码与系统 AVPlayer 的优先级。默认「自动」：服务端转码 HLS 优先系统 AVPlayer（与浏览器一致），直连/本地优先应用内 AVCodec（同步 + 异步回调）与 FFmpeg 软解；如需强制先系统解码可选「系统解码器优先」，跳过硬解探测可选「应用内软解优先」。')
              .fontSize(12)
              .fontColor(MUTED)
              .margin({ top: 4 })
              .lineHeight(18)
              .width('100%')
            Row() {
              ForEach(DECODE_MODE_IDS, (id: string) => {
                Text(decodeModeLabel(id))
                  .fontSize(12)
                  .fontWeight(this.setDecodeMode === id ? FontWeight.Bold : FontWeight.Medium)
                  .fontColor(this.setDecodeMode === id ? '#FFFFFF' : '#C7D2F0')
                  .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                  .borderRadius(10)
                  .backgroundColor(this.setDecodeMode === id ? '#3A4FA8' : '#1A2440')
                  .border({ width: 1, color: this.setDecodeMode === id ? '#6C8CFF' : LINE })
                  .margin({ right: 8 })
                  .onClick(() => {
                    this.setDecodeMode = normalizeDecodeMode(id);
                    this.pushSettings();
                    this.toast('解码器选择：' + decodeModeLabel(id) + ' · ' + decodeModeDetail(id));
                  })
              }, (id: string) => id)
            }
            .width('100%')
            .margin({ top: 10 })
          }
          .width('100%')
          .padding({ top: 14, bottom: 14 })

          Divider().color(LINE)

          Column() {
            Row() {
              Text('网络缓冲时长')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
              Blank()
              Text(this.setBuffer + ' 秒')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor(CYAN)
            }
            .width('100%')
            Text('网络流首选缓冲时长（5–120 秒）。网络较慢或高码率影片卡顿时可适当调大。')
              .fontSize(12)
              .fontColor(MUTED)
              .margin({ top: 4 })
              .lineHeight(18)
              .width('100%')
            Slider({ value: this.setBuffer, min: 5, max: 120, step: 5 })
              .width('100%')
              .trackColor('#27324F')
              .selectedColor(ACCENT)
              .blockColor('#FFFFFF')
              .trackThickness(5)
              .margin({ top: 10 })
              .onChange((value: number, mode: SliderChangeMode) => {
                this.setBuffer = Math.round(value);
                if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                  this.pushSettings();
                }
              })
            Row() {
              Text('5 秒').fontSize(10).fontColor(DIM)
              Blank()
              Text('120 秒').fontSize(10).fontColor(DIM)
            }
            .width('100%')
          }
          .width('100%')
          .padding({ top: 14, bottom: 8 })

          Divider().color(LINE)

          Column() {
            Row() {
              Text('缓冲/预加载')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
              Blank()
              Text(videoCacheModeLabel(this.setCacheMode))
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor(CYAN)
            }
            .width('100%')
            Text('视频本地缓存方式（默认磁盘）。关闭：不使用缓存；内存：预读数据缓存在内存中（约 64 MB）；磁盘：预读数据缓存到应用缓存目录的临时文件（退出播放自动删除，也可点下方「清空视频缓存」立即释放空间），容量默认 1.0 GB，受下方磁盘缓存限制约束。仅对应用内解码的 HTTP 直连视频（MP4 / MKV 等）生效；HLS / 服务端转码流按分片传输，不占用本地缓存。')
              .fontSize(12)
              .fontColor(MUTED)
              .margin({ top: 4 })
              .lineHeight(18)
              .width('100%')
            Row() {
              ForEach(VIDEO_CACHE_MODE_IDS, (id: string) => {
                Text(videoCacheModeLabel(id))
                  .fontSize(12)
                  .fontWeight(this.setCacheMode === id ? FontWeight.Bold : FontWeight.Medium)
                  .fontColor(this.setCacheMode === id ? '#FFFFFF' : '#C7D2F0')
                  .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                  .borderRadius(10)
                  .backgroundColor(this.setCacheMode === id ? '#3A4FA8' : '#1A2440')
                  .border({ width: 1, color: this.setCacheMode === id ? '#6C8CFF' : LINE })
                  .margin({ right: 8 })
                  .onClick(() => {
                    this.setCacheMode = normalizeVideoCacheMode(id);
                    this.pushSettings();
                    this.toast('缓冲/预加载：' + videoCacheModeLabel(id) + ' · ' + videoCacheModeDetail(id));
                  })
              }, (id: string) => id)
            }
            .width('100%')
            .margin({ top: 10 })
            if (this.setCacheMode === VideoCacheModes.DISK) {
              Row() {
                Text('磁盘缓存限制')
                  .fontSize(14)
                  .fontColor(TEXT)
                Blank()
                Text('−')
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.setCacheLimit > 512 ? TEXT : DIM)
                  .width(34)
                  .height(30)
                  .textAlign(TextAlign.Center)
                  .borderRadius(8)
                  .backgroundColor(CARD_2)
                  .border({ width: 1, color: LINE })
                  .onClick(() => {
                    const next: number = stepVideoCacheLimitMB(this.setCacheLimit, -1);
                    if (next !== this.setCacheLimit) {
                      this.setCacheLimit = next;
                      this.pushSettings();
                      this.toast('磁盘缓存限制：' + videoCacheLimitLabel(next));
                    }
                  })
                Text(videoCacheLimitLabel(this.setCacheLimit))
                  .fontSize(13)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(CYAN)
                  .margin({ left: 10, right: 10 })
                Text('+')
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.setCacheLimit < 2048 ? TEXT : DIM)
                  .width(34)
                  .height(30)
                  .textAlign(TextAlign.Center)
                  .borderRadius(8)
                  .backgroundColor(CARD_2)
                  .border({ width: 1, color: LINE })
                  .onClick(() => {
                    const next: number = stepVideoCacheLimitMB(this.setCacheLimit, 1);
                    if (next !== this.setCacheLimit) {
                      this.setCacheLimit = next;
                      this.pushSettings();
                      this.toast('磁盘缓存限制：' + videoCacheLimitLabel(next));
                    }
                  })
              }
              .width('100%')
              .margin({ top: 12 })
              Text('磁盘缓存上限范围 512 MB – 2 GB（默认 1.0 GB）。仅限制单次播放使用的磁盘缓存临时文件大小，退出播放后自动删除。')
                .fontSize(12)
                .fontColor(MUTED)
                .margin({ top: 4 })
                .lineHeight(18)
                .width('100%')
            }
            Row() {
              Text('已缓存 ' + videoCacheUsageLabel(this.videoCacheUsed) + (this.setCacheMode === VideoCacheModes.DISK ? ' / 上限 ' + videoCacheLimitLabel(this.setCacheLimit) : ''))
                .fontSize(12)
                .fontColor(MUTED)
              Blank()
              Text('清空视频缓存')
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFD9D9')
                .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                .borderRadius(9)
                .backgroundColor('#33FF7A7A')
                .onClick(() => {
                  this.clearVideoCacheNow();
                })
            }
            .width('100%')
            .margin({ top: 12 })
          }
          .width('100%')
          .padding({ top: 14, bottom: 14 })

          Divider().color(LINE)

          Column() {
            Row() {
              Text('音乐缓存')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
              Blank()
              Text((this.setMusicCacheEnabled ? '已开启 · ' : '已关闭 · ') + musicCacheLimitLabel(this.setMusicCacheLimit))
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor(CYAN)
            }
            .width('100%')
            Text('在线音乐播放时自动把已播放的内容写入本地缓存文件；下次播放同一曲目优先读取缓存，网络不好或断网时也能直接播放已缓存的内容（已缓存部分可离线起播，未缓存部分待网络恢复后续传）。默认开启，容量默认 1.0 GB，可在 512 MB – 2 GB 间调节；容量用满时自动清除最早缓存的曲目，为最新曲目腾出空间。')
              .fontSize(12)
              .fontColor(MUTED)
              .margin({ top: 4 })
              .lineHeight(18)
              .width('100%')
            Row() {
              Text('启用音乐本地缓存')
                .fontSize(14)
                .fontColor(TEXT)
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.setMusicCacheEnabled })
                .selectedColor(ACCENT)
                .onChange((isOn: boolean) => {
                  if (isOn !== this.setMusicCacheEnabled) {
                    this.toggleMusicCacheEnabled(isOn);
                  }
                })
            }
            .width('100%')
            .margin({ top: 12 })
            Row() {
              Text('缓存容量上限')
                .fontSize(14)
                .fontColor(TEXT)
              Blank()
              Text('−')
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.setMusicCacheLimit > MIN_MUSIC_CACHE_LIMIT_MB ? TEXT : DIM)
                .width(34)
                .height(30)
                .textAlign(TextAlign.Center)
                .borderRadius(8)
                .backgroundColor(CARD_2)
                .border({ width: 1, color: LINE })
                .onClick(() => {
                  this.stepMusicCacheLimit(-1);
                })
              Text(musicCacheLimitLabel(this.setMusicCacheLimit))
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor(CYAN)
                .margin({ left: 10, right: 10 })
              Text('+')
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.setMusicCacheLimit < MAX_MUSIC_CACHE_LIMIT_MB ? TEXT : DIM)
                .width(34)
                .height(30)
                .textAlign(TextAlign.Center)
                .borderRadius(8)
                .backgroundColor(CARD_2)
                .border({ width: 1, color: LINE })
                .onClick(() => {
                  this.stepMusicCacheLimit(1);
                })
            }
            .width('100%')
            .margin({ top: 12 })
            Row() {
              Text('已缓存 ' + musicCacheUsageLabel(this.musicCacheUsed) + ' / 上限 ' + musicCacheLimitLabel(this.setMusicCacheLimit))
                .fontSize(12)
                .fontColor(MUTED)
              Blank()
              Text('清空音乐缓存')
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFD9D9')
                .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                .borderRadius(9)
                .backgroundColor('#33FF7A7A')
                .onClick(() => {
                  this.clearMusicCacheNow();
                })
            }
            .width('100%')
            .margin({ top: 12 })
          }
          .width('100%')
          .padding({ top: 14, bottom: 14 })

          Divider().color(LINE)

          Column() {
            Row() {
              Text('视频画面比例')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
              Blank()
              Text(videoAspectLabel(this.setVideoAspect) + ' · ' + this.setVideoAspect)
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor(CYAN)
            }
            .width('100%')
            Text('默认「原始等比例」：完整显示视频原始画面，不足部分以黑边补齐。也可选择铺满（等比放大铺满并裁切超界）、平铺（按原始像素 1:1 居中显示，不缩放）或拉伸（非等比拉满整个画面）。播放器内可随时切换。')
              .fontSize(12)
              .fontColor(MUTED)
              .margin({ top: 4 })
              .lineHeight(18)
              .width('100%')
            Row() {
              ForEach(VIDEO_ASPECT_IDS, (id: string) => {
                Text(videoAspectLabel(id))
                  .fontSize(12)
                  .fontWeight(this.setVideoAspect === id ? FontWeight.Bold : FontWeight.Medium)
                  .fontColor(this.setVideoAspect === id ? '#FFFFFF' : '#C7D2F0')
                  .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                  .borderRadius(10)
                  .backgroundColor(this.setVideoAspect === id ? '#3A4FA8' : '#1A2440')
                  .border({ width: 1, color: this.setVideoAspect === id ? '#6C8CFF' : LINE })
                  .margin({ right: 8 })
                  .onClick(() => {
                    const next: string = normalizeVideoAspect(id);
                    this.setVideoAspect = next;
                    this.pushSettings();
                    this.toast('画面比例已设为 ' + videoAspectLabel(next));
                  })
              }, (id: string) => id)
            }
            .width('100%')
            .margin({ top: 10 })
          }
          .width('100%')
          .padding({ top: 14, bottom: 14 })

          Divider().color(LINE)

          Row() {
            Column() {
              Text('播放器显示解码信息入口')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
              Text('在播放器中显示「解码信息」按钮，可查看播放地址、转码状态、视频分辨率与轨道编码。')
                .fontSize(12)
                .fontColor(MUTED)
                .margin({ top: 4 })
                .lineHeight(18)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Toggle({ type: ToggleType.Switch, isOn: this.setDebug })
              .selectedColor(ACCENT)
              .margin({ left: 16 })
              .onChange((isOn: boolean) => {
                this.setDebug = isOn;
                this.pushSettings();
              })
          }
          .width('100%')
          .padding({ top: 14, bottom: 14 })

          Divider().color(LINE)

          Row() {
            Column() {
              Text('音乐桌面歌词（系统级悬浮窗）')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
              Text('播放音乐时在系统桌面置顶显示独立歌词悬浮窗（WindowType.TYPE_FLOAT），按住卡片即可拖动并锁定位置，不随播放器窗口最小化而消失。需要系统悬浮窗权限（ohos.permission.SYSTEM_FLOAT_WINDOW）；若系统拒绝或设备不支持，会自动降级为应用内歌词浮层并提示原因。')
                .fontSize(12)
                .fontColor(MUTED)
                .margin({ top: 4 })
                .lineHeight(18)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Toggle({ type: ToggleType.Switch, isOn: this.setDesktopLyrics })
              .selectedColor(ACCENT)
              .margin({ left: 16 })
              .onChange((isOn: boolean) => {
                this.setDesktopLyrics = isOn;
                this.pushSettings();
                this.ensureFloatingPositions();
              })
          }
          .width('100%')
          .padding({ top: 14, bottom: 14 })

          Divider().color(LINE)

          Column() {
            Row() {
              Text('悬浮窗透明度')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
              Blank()
              Text(Math.round(this.setFloatOpacity * 100) + '%')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor(CYAN)
            }
            .width('100%')
            Text('调节播放器最小化后的悬浮小条与音乐桌面歌词悬浮窗的不透明度，默认 50%（可调范围 20%–100%，100% 为完全不透明）。按住悬浮小条或歌词卡片任意位置即可拖动，松手后自动保存位置。')
              .fontSize(12)
              .fontColor(MUTED)
              .margin({ top: 4 })
              .lineHeight(18)
              .width('100%')
            Slider({ value: Math.round(this.setFloatOpacity * 100), min: Math.round(FLOAT_OPACITY_MIN * 100), max: Math.round(FLOAT_OPACITY_MAX * 100), step: 5 })
              .width('100%')
              .trackColor('#27324F')
              .selectedColor(ACCENT)
              .blockColor('#FFFFFF')
              .trackThickness(5)
              .margin({ top: 10 })
              .onChange((value: number, mode: SliderChangeMode) => {
                this.setFloatOpacity = clampFloatOpacity(Math.round(value) / 100, DEFAULT_FLOAT_OPACITY);
                if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                  this.pushSettings();
                }
              })
            Row() {
              Text(Math.round(FLOAT_OPACITY_MIN * 100) + '%').fontSize(10).fontColor(DIM)
              Blank()
              Text('默认 50%').fontSize(10).fontColor(DIM)
              Blank()
              Text(Math.round(FLOAT_OPACITY_MAX * 100) + '%').fontSize(10).fontColor(DIM)
            }
            .width('100%')
          }
          .width('100%')
          .padding({ top: 14, bottom: 8 })
        }
        .width('100%')
        .padding({ left: 20, right: 20 })
        .borderRadius(20)
        .backgroundColor(CARD)
        .border({ width: 1, color: LINE })
        .margin({ bottom: 24 })

        Text('音乐 EQ')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(MUTED)
          .margin({ bottom: 10 })
        Column() {
          Row() {
            Column() {
              Text('启用音乐 EQ（5 段均衡器）')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
              Text('内置 5 段峰值均衡器（60 / 230 / 910 / 3600 / 14000 Hz，±12 dB），由应用内 FFmpeg 软解音频管线实时处理，作用于应用内软解输出的音乐与视频声音；回退到系统 AVPlayer 播放时暂不生效。')
                .fontSize(12)
                .fontColor(MUTED)
                .margin({ top: 4 })
                .lineHeight(18)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Toggle({ type: ToggleType.Switch, isOn: this.setEqEnabled })
              .selectedColor(ACCENT)
              .margin({ left: 16 })
              .onChange((isOn: boolean) => {
                this.setEqEnabled = isOn;
                this.pushSettings();
              })
          }
          .width('100%')
          .padding({ top: 14, bottom: 14 })

          Divider().color(LINE)

          Column() {
            Row() {
              Text('音效预设')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
              Blank()
              Text(eqPresetSummary(this.setEqEnabled, this.setEqPreset, this.setEqCustom))
                .fontSize(11)
                .fontColor(CYAN)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ left: 12 })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(EQ_PRESETS, (preset: EqPreset) => {
                Text(preset.label)
                  .fontSize(12)
                  .fontWeight(this.eqPresetSelected(preset.id) ? FontWeight.Bold : FontWeight.Medium)
                  .fontColor(this.eqPresetSelected(preset.id) ? '#FFFFFF' : '#C7D2F0')
                  .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                  .borderRadius(10)
                  .backgroundColor(this.eqPresetSelected(preset.id) ? '#3A4FA8' : '#1A2440')
                  .border({ width: 1, color: this.eqPresetSelected(preset.id) ? '#6C8CFF' : LINE })
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => {
                    this.selectEqPreset(preset.id);
                  })
              }, (preset: EqPreset) => preset.id)
            }
            .width('100%')
            .margin({ top: 10 })
            Text(eqPresetInfo(this.setEqPreset).detail + '；点击预设会同时开启 EQ，并同步到下方自定义滑块。')
              .fontSize(11)
              .fontColor(DIM)
              .lineHeight(16)
              .width('100%')
          }
          .width('100%')
          .padding({ top: 14, bottom: 12 })

          Divider().color(LINE)

          Column() {
            Row() {
              Text('自定义音效（5 段调节）')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
              Blank()
              Text('恢复平直')
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor(CYAN)
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .borderRadius(8)
                .backgroundColor('#1A2440')
                .onClick(() => {
                  this.resetEqCustom();
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            ForEach(EqBands.LABELS, (label: string, idx: number) => {
              Row() {
                Text(label)
                  .fontSize(12)
                  .fontColor(MUTED)
                  .width(58)
                Slider({ value: this.setEqCustom[idx], min: EQ_MIN_DB, max: EQ_MAX_DB, step: 1 })
                  .layoutWeight(1)
                  .trackColor('#27324F')
                  .selectedColor(ACCENT)
                  .blockColor('#FFFFFF')
                  .trackThickness(4)
                  .onChange((value: number, mode: SliderChangeMode) => {
                    const commit: boolean = mode === SliderChangeMode.End || mode === SliderChangeMode.Click;
                    this.updateEqBand(idx, value, commit);
                  })
                Text(eqGainText(this.setEqCustom[idx]))
                  .fontSize(11)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(CYAN)
                  .width(54)
                  .textAlign(TextAlign.End)
              }
              .width('100%')
              .margin({ top: 4 })
              .alignItems(VerticalAlign.Center)
            }, (label: string) => label)
            Text('当前：' + eqPresetLabel(this.setEqPreset) + ' · 拖动任意频段滑块会自动切换到「自定义」预设并实时作用于正在播放的应用内软解音频。')
              .fontSize(11)
              .fontColor(DIM)
              .lineHeight(16)
              .width('100%')
              .margin({ top: 8 })
          }
          .width('100%')
          .padding({ top: 14, bottom: 12 })
        }
        .width('100%')
        .padding({ left: 20, right: 20 })
        .borderRadius(20)
        .backgroundColor(CARD)
        .border({ width: 1, color: LINE })
        .margin({ bottom: 24 })

        Text('自定义封面与歌词 API')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(MUTED)
          .margin({ bottom: 10 })
        Column() {
          Text('自定义封面 URL 模板')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(TEXT)
            .width('100%')
          Text('配置后优先从此地址加载封面（留空则使用媒体源自带封面）。')
            .fontSize(11)
            .fontColor(DIM)
            .margin({ top: 3, bottom: 8 })
            .width('100%')
          TextInput({ placeholder: 'https://example.com/cover?title={title}&artist={artist}', text: this.draftCover })
            .width('100%')
            .height(44)
            .fontSize(13)
            .fontColor(TEXT)
            .placeholderColor(DIM)
            .backgroundColor('#0B1222')
            .borderRadius(12)
            .border({ width: 1, color: LINE })
            .padding({ left: 14, right: 14 })
            .onChange((value: string) => {
              this.draftCover = value;
            })
            .onSubmit((key: EnterKeyType) => {
              this.pushSettings();
            })

          Text('自定义歌词 URL 模板')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(TEXT)
            .margin({ top: 16 })
            .width('100%')
          Text('响应可为 LRC 文本，或包含 lrc / lyrics / lyric / data / content 字段的 JSON。')
            .fontSize(11)
            .fontColor(DIM)
            .margin({ top: 3, bottom: 8 })
            .width('100%')
          TextInput({ placeholder: 'https://example.com/lyric?id={id}&title={title}', text: this.draftLyrics })
            .width('100%')
            .height(44)
            .fontSize(13)
            .fontColor(TEXT)
            .placeholderColor(DIM)
            .backgroundColor('#0B1222')
            .borderRadius(12)
            .border({ width: 1, color: LINE })
            .padding({ left: 14, right: 14 })
            .onChange((value: string) => {
              this.draftLyrics = value;
            })
            .onSubmit((key: EnterKeyType) => {
              this.pushSettings();
            })

          Text(this.templateHint())
            .fontSize(11)
            .fontColor(DIM)
            .lineHeight(18)
            .margin({ top: 8 })
            .width('100%')

          Row() {
            Column() {
              Text('自定义请求头名称')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
                .width('100%')
              TextInput({ placeholder: 'X-API-Key', text: this.draftHeader })
                .width('100%')
                .height(44)
                .fontSize(13)
                .fontColor(TEXT)
                .placeholderColor(DIM)
                .backgroundColor('#0B1222')
                .borderRadius(12)
                .border({ width: 1, color: LINE })
                .padding({ left: 14, right: 14 })
                .margin({ top: 8 })
                .onChange((value: string) => {
                  this.draftHeader = value;
                })
                .onSubmit((key: EnterKeyType) => {
                  this.pushSettings();
                })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Column() {
              Text('自定义请求头值（API Key）')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
                .width('100%')
              TextInput({ placeholder: '可选，填写后随自定义请求发送', text: this.draftKey })
                .width('100%')
                .height(44)
                .fontSize(13)
                .fontColor(TEXT)
                .placeholderColor(DIM)
                .backgroundColor('#0B1222')
                .borderRadius(12)
                .border({ width: 1, color: LINE })
                .padding({ left: 14, right: 14 })
                .margin({ top: 8 })
                .onChange((value: string) => {
                  this.draftKey = value;
                })
                .onSubmit((key: EnterKeyType) => {
                  this.pushSettings();
                })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            .margin({ left: 14 })
          }
          .width('100%')
          .margin({ top: 16 })
          .alignItems(VerticalAlign.Bottom)

          Row() {
            Text(this.customApiStatus())
              .fontSize(12)
              .fontColor(this.settings.coverTemplate.length > 0 || this.settings.lyricsTemplate.length > 0 ? OK : MUTED)
              .layoutWeight(1)
            Text('保存设置')
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .padding({ left: 18, right: 18, top: 9, bottom: 9 })
              .borderRadius(10)
              .backgroundColor('#354A8C')
              .onClick(() => {
                this.saveSettingsWithToast();
              })
          }
          .width('100%')
          .margin({ top: 18 })
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .padding(20)
        .borderRadius(20)
        .backgroundColor(CARD)
        .border({ width: 1, color: LINE })
        .alignItems(HorizontalAlign.Start)
        .margin({ bottom: 24 })

        Text('诊断日志')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(MUTED)
          .margin({ bottom: 10 })
        Column() {
          Row() {
            Column() {
              Text('导出脱敏日志')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
              Text('记录连接、网络请求、播放与回退、悬浮窗与导出等事件，便于排查「影视无法播放」等问题。导出前自动脱敏：API Key、Token、密码、Authorization 等认证请求头、服务器地址 / 主机名与查询参数均以 *** 或 <server> 替代。点击后弹出系统保存对话框，可自选保存路径与文件名。')
                .fontSize(12)
                .fontColor(MUTED)
                .margin({ top: 4 })
                .lineHeight(18)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Text(this.logExporting ? '导出中…' : '选择位置并导出')
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .padding({ left: 16, right: 16, top: 10, bottom: 10 })
              .borderRadius(10)
              .backgroundColor(this.logExporting ? '#3A4668' : '#354A8C')
              .margin({ left: 16 })
              .onClick(() => {
                this.exportDiagnosticLogs();
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Row() {
            Text('当前缓冲：' + AppLog.count() + ' 条（内存环形缓冲，上限 600 条）')
              .fontSize(11)
              .fontColor(DIM)
            Blank()
            if (this.logExportStatus.length > 0) {
              Text(this.logExportStatus)
                .fontSize(11)
                .fontColor(OK)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ left: 12 })
            }
          }
          .width('100%')
          .margin({ top: 12 })
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .padding(20)
        .borderRadius(20)
        .backgroundColor(CARD)
        .border({ width: 1, color: LINE })
        .margin({ bottom: 24 })

        Text('关于 KgdPlayer')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(MUTED)
          .margin({ bottom: 10 })
        Column() {
          Row() {
            Image($r('app.media.app_icon'))
              .width(58)
              .height(58)
              .borderRadius(16)
            Column() {
              Text('KgdPlayer')
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(TEXT)
              Text(versionLabel() + ' · 包名 com.kgd.kgdplayer')
                .fontSize(12)
                .fontColor(MUTED)
                .margin({ top: 4 })
              Text('OpenHarmony Stage 模型 · ArkTS / ArkUI · 面向 KaihongOS 桌面 x86_64')
                .fontSize(12)
                .fontColor(DIM)
                .margin({ top: 3 })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            .margin({ left: 14 })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Divider().color(LINE).margin({ top: 16, bottom: 14 })

          Text('能力与边界')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(TEXT)
            .width('100%')
          Text('• 解码：应用内自动选本机硬解（NVDEC / 系统 AVCodec 仅使用通过能力校验的真正硬件解码器），不支持或失败回退 FFmpeg 9.0.3 软解（AV1 用内置 dav1d 1.6.0）；Emby / Jellyfin 视频统一直连原文件（与本机硬解 / FFmpeg 软解配合，不再使用服务端转码）；飞牛影视 / Plex 保留手动「转码播放」时由服务器返回 H.264 / AAC 的 HLS 流（硬解 / 硬编由其硬件加速设置决定）；整体失败再回退系统 AVPlayer。\n• 本地缓存：视频缓冲可选 关闭 / 内存（64 MB）/ 磁盘（默认 1.0 GB，512 MB – 2 GB），仅对应用内解码的 HTTP 直连视频生效，可在设置中一键「清空视频缓存」；音乐缓存默认开启、默认 1.0 GB（512 MB – 2 GB），边播边缓存、已缓存内容可离线起播，满时自动清除最早缓存；在线视频默认直连播放，画质自动。\n• 画面与音效：画面比例 原始等比例 / 铺满 / 平铺 / 拉伸；5 段音乐 EQ 仅作用于应用内解码音频。\n• 播放增强：上一集 / 下一集与剧集播放列表、原片音轨 / 字幕切换（subrip / ASS / mov_text / WebVTT 文本字幕叠加显示）、小窗口化（桌面级独立悬浮小窗：自动最小化主窗口、置于桌面最顶层、可拖动、可调大小、可置顶）、视频投放（SSDP 发现局域网 DLNA 设备并 AVTransport 投送，取决于设备兼容性）；播放控制按钮为图标按钮，鼠标悬停显示中文提示；解码信息仅显示解码引擎 / 码率 / 播放方式。\n• 格式：应用内支持 MP4 / MKV / MOV / AVI / TS / FLV / OGG / MP3 / WAV / FLAC / HLS 等封装，视频 H.264 / HEVC / AV1（dav1d）/ VP8 / VP9 / VC-1 / WMV3 / ProRes / MJPEG 等，音频 AAC / MP3 / FLAC / ALAC / OPUS / Vorbis / AC-3 / E-AC-3 / DTS / TrueHD / PCM 等；HDR、杜比视界 / 全景声与 DTS 直通取决于引擎与设备。\n• 其它：多源同时连接（Emby / Jellyfin / Plex / 飞牛影视 / Navidrome）、桌面歌词与悬浮小条（需悬浮窗权限）、脱敏日志导出；内置 FFmpeg 9.0.3（LGPL v2.1）+ dav1d 1.6.0（BSD）。\n• 当前为本地签名开发包（' + APP_VERSION_NAME + '），尚未在 KaihongOS 真机上完成安装与联调验证。').fontSize(12)
            .fontColor(MUTED)
            .lineHeight(21)
            .margin({ top: 8 })
            .width('100%')

          Divider().color(LINE).margin({ top: 16, bottom: 14 })

          Text('版本更新日志')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(TEXT)
            .width('100%')
          ForEach(RELEASE_NOTES, (note: ReleaseNote) => {
            Column() {
              Row() {
                Text('v' + note.version)
                  .fontSize(12)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(CYAN)
                Text('（' + note.code + '） · ' + note.date)
                  .fontSize(11)
                  .fontColor(DIM)
                  .margin({ left: 6 })
              }
              .width('100%')
              .margin({ top: 10 })

              ForEach(note.items, (line: string) => {
                Text('• ' + line)
                  .fontSize(12)
                  .fontColor(MUTED)
                  .lineHeight(20)
                  .margin({ top: 4 })
                  .width('100%')
              }, (line: string) => line)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }, (note: ReleaseNote) => note.version)
        }
        .width('100%')
        .padding(20)
        .borderRadius(20)
        .backgroundColor(CARD)
        .border({ width: 1, color: LINE })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 28, right: 28, top: 14, bottom: 40 })
      .alignItems(HorizontalAlign.Start)
    }
    .scrollBar(BarState.Off)
    .width('100%')
    .layoutWeight(1)
  }

  // ------------------------------------------------------------------ 详情浮层

  private detailTitle(): string {
    const i: MediaItem | null = this.detailItem;
    return i === null ? '' : i.title;
  }

  private detailSubtitle(): string {
    const i: MediaItem | null = this.detailItem;
    if (i === null || i.subtitle === undefined) { return ''; }
    return i.subtitle;
  }

  private detailOverview(): string {
    const i: MediaItem | null = this.detailItem;
    if (i === null) { return ''; }
    const o: string = i.overview === undefined ? '' : i.overview;
    return o.length > 0 ? o : '暂无简介。';
  }

  private detailBackdropUrl(): string {
    const i: MediaItem | null = this.detailItem;
    return i === null ? '' : this.backdropFor(i);
  }

  private detailBackdropSource(): string {
    const i: MediaItem | null = this.detailItem;
    return i === null ? '' : this.backdropSourceFor(i);
  }

  private detailMeta(): string {
    const i: MediaItem | null = this.detailItem;
    if (i === null) { return ''; }
    const bits: string[] = [];
    const badge: string = kindBadge(i.kind);
    if (badge.length > 0) { bits.push(badge); }
    if (i.subtitle !== undefined && i.subtitle.length > 0) { bits.push(i.subtitle); }
    if (i.year !== undefined && i.year.length > 0) { bits.push(i.year); }
    if (i.rating !== undefined && i.rating > 0) { bits.push('★ ' + (Math.round(i.rating * 10) / 10)); }
    if (i.durationMs !== undefined && i.durationMs > 0) {
      const rt: string = formatRuntime(i.durationMs);
      if (rt.length > 0) { bits.push(rt); }
    }
    return bits.join('  ·  ');
  }

  private detailActionLabel(): string {
    const i: MediaItem | null = this.detailItem;
    if (i === null) { return '播放'; }
    const p: number = normalizeProgress(i.progress);
    if (p > 0) { return '▶  继续播放 · ' + Math.round(p * 100) + '%'; }
    return '▶  立即播放';
  }

  private detailCanTranscode(): boolean {
    const i: MediaItem | null = this.detailItem;
    return i !== null && i.transcodable === true && i.kind !== Kinds.SONG;
  }

  private detailProgressText(): string {
    const i: MediaItem | null = this.detailItem;
    if (i === null) { return ''; }
    const p: number = normalizeProgress(i.progress);
    if (p > 0 && i.durationMs !== undefined && i.durationMs > 0) {
      return '上次观看至 ' + formatTime(Math.floor(i.durationMs * p)) + ' / ' + formatTime(i.durationMs);
    }
    return '';
  }

  @Builder
  buildDetailOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#D903060E')
        .onClick(() => {
          this.closeDetail();
        })

      Column() {
        Stack({ alignContent: Alignment.TopEnd }) {
          RemoteImage({
            url: this.detailBackdropUrl(),
            sourceId: this.detailBackdropSource(),
            radius: 0,
            wide: true,
            fallbackText: this.detailTitle()
          })
            .width('100%')
            .height(250)
          Column() {
            Text('✕')
              .fontSize(16)
              .fontColor('#FFFFFF')
              .width(36)
              .height(36)
              .textAlign(TextAlign.Center)
              .borderRadius(18)
              .backgroundColor('#77000000')
              .onClick(() => {
                this.closeDetail();
              })
          }
          .padding(14)
        }
        .width('100%')
        .height(250)

        Column() {
          Text(this.detailTitle())
            .fontSize(27)
            .fontWeight(FontWeight.Bold)
            .fontColor(TEXT)
            .width('100%')
          if (this.detailMeta().length > 0) {
            Text(this.detailMeta())
              .fontSize(13)
              .fontColor(CYAN)
              .margin({ top: 8 })
              .width('100%')
          }
          if (this.detailProgressText().length > 0) {
            Text(this.detailProgressText())
              .fontSize(12)
              .fontColor(GOLD)
              .margin({ top: 6 })
              .width('100%')
          }
          Text(this.detailOverview())
            .fontSize(14)
            .fontColor('#C7D2F0')
            .lineHeight(23)
            .maxLines(6)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 14 })
            .width('100%')

          Row() {
            Text(this.detailActionLabel())
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .padding({ left: 24, right: 24, top: 12, bottom: 12 })
              .borderRadius(13)
              .linearGradient({ angle: 110, colors: [['#5B7CFF', 0.0], ['#A05CFF', 1.0]] })
              .onClick(() => {
                this.playFromDetail(false);
              })
            if (this.detailCanTranscode()) {
              Text('⚡ 转码播放')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(TEXT)
                .padding({ left: 20, right: 20, top: 12, bottom: 12 })
                .borderRadius(13)
                .backgroundColor('#263560')
                .border({ width: 1, color: '#3B55A8' })
                .margin({ left: 12 })
                .onClick(() => {
                  this.playFromDetail(true);
                })
            }
            Blank()
            Text('关闭')
              .fontSize(14)
              .fontColor(MUTED)
              .padding({ left: 16, right: 16, top: 12, bottom: 12 })
              .borderRadius(13)
              .backgroundColor(CARD_2)
              .onClick(() => {
                this.closeDetail();
              })
          }
          .width('100%')
          .margin({ top: 22 })
        }
        .width('100%')
        .padding({ left: 26, right: 26, top: 22, bottom: 24 })
        .alignItems(HorizontalAlign.Start)
      }
      .width(740)
      .borderRadius(24)
      .clip(true)
      .backgroundColor('#101829')
      .border({ width: 1, color: '#2E3C66' })
      .shadow({ radius: 40, color: '#99000000', offsetX: 0, offsetY: 18 })
    }
    .width('100%')
    .height('100%')
  }

  // ------------------------------------------------------------------ 添加 / 编辑媒体源浮层

  private formIsEditing(): boolean {
    return this.formEditingId.length > 0;
  }

  private formShowsTokenField(): boolean {
    const info: SourceKindInfo = kindInfo(this.formKind);
    if (info.authMode === 'token') { return true; }
    return info.provider === Providers.EMBY;
  }

  @Builder
  buildFormOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#D903060E')
        .onClick(() => {
          this.closeForm();
        })

      Column() {
        Row() {
          Column() {
            Text(this.formIsEditing() ? '编辑媒体源' : '添加媒体源')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor(TEXT)
            Text('选择协议类型并填写连接信息，保存前会立即测试连接')
              .fontSize(12)
              .fontColor(MUTED)
              .margin({ top: 4 })
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          Text('✕')
            .fontSize(16)
            .fontColor(MUTED)
            .width(36)
            .height(36)
            .textAlign(TextAlign.Center)
            .borderRadius(18)
            .backgroundColor(CARD_2)
            .onClick(() => {
              this.closeForm();
            })
        }
        .width('100%')
        .padding({ left: 26, right: 22, top: 20, bottom: 14 })

        Scroll() {
          Column() {
            Text('协议类型')
              .fontSize(12)
              .fontWeight(FontWeight.Bold)
              .fontColor(MUTED)
              .margin({ bottom: 10 })
              .width('100%')

            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(SOURCE_KIND_LIST, (info: SourceKindInfo) => {
                Column() {
                  Row() {
                    Text(info.glyph)
                      .fontSize(14)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#FFFFFF')
                      .width(30)
                      .height(30)
                      .textAlign(TextAlign.Center)
                      .borderRadius(9)
                      .backgroundColor(info.accent)
                    Column() {
                      Text(info.label)
                        .fontSize(13)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(this.formKind === info.kind ? '#FFFFFF' : TEXT)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                      Text(info.tagline)
                        .fontSize(10)
                        .fontColor(this.formKind === info.kind ? '#CFE0FF' : DIM)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .margin({ top: 2 })
                        .width('100%')
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)
                    .margin({ left: 8 })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)
                }
                .width('100%')
                .padding(9)
                .borderRadius(12)
                .backgroundColor(this.formKind === info.kind ? '#22335F' : CARD)
                .border({ width: 1, color: this.formKind === info.kind ? info.accent : LINE })
                .onClick(() => {
                  if (this.formKind !== info.kind) {
                    this.formKind = info.kind;
                    this.formToken = '';
                    this.formError = '';
                  }
                })
              }, (info: SourceKindInfo) => info.kind)
            }
            .width('100%')
            .margin({ left: -4, right: -4 })

            Text(this.formKindInfo().notice)
              .fontSize(12)
              .fontColor(this.formKind === SourceKinds.UGREEN ? GOLD : '#AAB8DD')
              .lineHeight(19)
              .padding(12)
              .borderRadius(12)
              .backgroundColor(this.formKind === SourceKinds.UGREEN ? '#22FFC46B' : '#101B33')
              .border({ width: 1, color: this.formKind === SourceKinds.UGREEN ? '#55FFC46B' : LINE })
              .margin({ top: 10, bottom: 16 })
              .width('100%')

            Text('服务器地址')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(MUTED)
              .width('100%')
            TextInput({ placeholder: this.formKindInfo().urlHint, text: this.formUrl })
              .width('100%')
              .height(44)
              .fontSize(14)
              .fontColor(TEXT)
              .placeholderColor(DIM)
              .backgroundColor('#0B1222')
              .borderRadius(12)
              .border({ width: 1, color: LINE })
              .padding({ left: 14, right: 14 })
              .margin({ top: 7, bottom: 14 })
              .onChange((value: string) => {
                this.formUrl = value;
              })

            Text('显示名称（可选）')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(MUTED)
              .width('100%')
            TextInput({ placeholder: '例如：客厅 Emby（留空则使用 ' + this.formKindInfo().label + '）', text: this.formName })
              .width('100%')
              .height(44)
              .fontSize(14)
              .fontColor(TEXT)
              .placeholderColor(DIM)
              .backgroundColor('#0B1222')
              .borderRadius(12)
              .border({ width: 1, color: LINE })
              .padding({ left: 14, right: 14 })
              .margin({ top: 7, bottom: 14 })
              .onChange((value: string) => {
                this.formName = value;
              })

            if (this.formKindInfo().authMode !== 'token') {
              Text(this.formKind === SourceKinds.NAVIDROME ? 'Navidrome 用户名' : '用户名')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(MUTED)
                .width('100%')
              TextInput({ placeholder: '登录账号', text: this.formUser })
                .width('100%')
                .height(44)
                .fontSize(14)
                .fontColor(TEXT)
                .placeholderColor(DIM)
                .backgroundColor('#0B1222')
                .borderRadius(12)
                .border({ width: 1, color: LINE })
                .padding({ left: 14, right: 14 })
                .margin({ top: 7, bottom: 14 })
                .onChange((value: string) => {
                  this.formUser = value;
                })

              Text('密码')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(MUTED)
                .width('100%')
              TextInput({ placeholder: '登录密码', text: this.formPass })
                .type(InputType.Password)
                .width('100%')
                .height(44)
                .fontSize(14)
                .fontColor(TEXT)
                .placeholderColor(DIM)
                .backgroundColor('#0B1222')
                .borderRadius(12)
                .border({ width: 1, color: LINE })
                .padding({ left: 14, right: 14 })
                .margin({ top: 7, bottom: 14 })
                .onChange((value: string) => {
                  this.formPass = value;
                })
            }

            if (this.formShowsTokenField()) {
              Text(this.formKindInfo().authMode === 'token' ? 'X-Plex-Token' : 'API Key / Token（可选，填写后可免密码登录）')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(MUTED)
                .width('100%')
              TextInput({ placeholder: this.formKindInfo().authMode === 'token' ? 'Plex 服务器访问令牌' : '留空则使用上方账号密码登录', text: this.formToken })
                .type(InputType.Password)
                .width('100%')
                .height(44)
                .fontSize(14)
                .fontColor(TEXT)
                .placeholderColor(DIM)
                .backgroundColor('#0B1222')
                .borderRadius(12)
                .border({ width: 1, color: LINE })
                .padding({ left: 14, right: 14 })
                .margin({ top: 7, bottom: 6 })
                .onChange((value: string) => {
                  this.formToken = value;
                })
            }

            if (this.formError.length > 0) {
              Row() {
                Text('!')
                  .fontSize(12)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(DANGER)
                  .width(22)
                  .height(22)
                  .textAlign(TextAlign.Center)
                  .borderRadius(11)
                  .backgroundColor('#33FF7A7A')
                Text(this.formError)
                  .fontSize(13)
                  .fontColor(DANGER)
                  .lineHeight(19)
                  .layoutWeight(1)
                  .margin({ left: 10 })
              }
              .width('100%')
              .padding(12)
              .borderRadius(12)
              .backgroundColor('#22FF7A7A')
              .margin({ top: 10 })
            }
          }
          .width('100%')
          .padding({ left: 26, right: 26, top: 4, bottom: 12 })
          .alignItems(HorizontalAlign.Start)
        }
        .scrollBar(BarState.Off)
        .width('100%')
        .layoutWeight(1)

        Row() {
          Text('取消')
            .fontSize(14)
            .fontColor(MUTED)
            .padding({ left: 20, right: 20, top: 11, bottom: 11 })
            .borderRadius(12)
            .backgroundColor(CARD_2)
            .onClick(() => {
              this.closeForm();
            })
          Blank()
          Text(this.formBusy ? '正在验证并连接…' : (this.formIsEditing() ? '保存并连接' : '测试并添加'))
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .padding({ left: 26, right: 26, top: 12, bottom: 12 })
            .borderRadius(12)
            .linearGradient({ angle: 110, colors: [['#5B7CFF', 0.0], ['#A05CFF', 1.0]] })
            .opacity(this.formBusy ? 0.6 : 1)
            .onClick(() => {
              this.saveSourceForm();
            })
        }
        .width('100%')
        .padding({ left: 26, right: 26, top: 12, bottom: 18 })
        .border({ width: { top: 1 }, color: LINE })
      }
      .width(720)
      .height('90%')
      .borderRadius(24)
      .clip(true)
      .backgroundColor('#0F1729')
      .border({ width: 1, color: '#2E3C66' })
      .shadow({ radius: 40, color: '#99000000', offsetX: 0, offsetY: 18 })
    }
    .width('100%')
    .height('100%')
  }

  // ------------------------------------------------------------------ 确认浮层

  @Builder
  buildConfirmOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#B303060E')
        .onClick(() => {
          this.closeConfirm();
        })
      Column() {
        Text(this.confirmTitle)
          .fontSize(19)
          .fontWeight(FontWeight.Bold)
          .fontColor(TEXT)
          .width('100%')
        Text(this.confirmBody)
          .fontSize(14)
          .fontColor(MUTED)
          .lineHeight(22)
          .margin({ top: 10 })
          .width('100%')
        Row() {
          Text('取消')
            .fontSize(14)
            .fontColor(TEXT)
            .padding({ left: 22, right: 22, top: 10, bottom: 10 })
            .borderRadius(11)
            .backgroundColor(CARD_2)
            .onClick(() => {
              this.closeConfirm();
            })
          Blank()
          Text(this.confirmType === 'source' ? '删除媒体源' : '确认移除')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .padding({ left: 22, right: 22, top: 10, bottom: 10 })
            .borderRadius(11)
            .backgroundColor(this.confirmType === 'source' ? '#B93A4A' : '#354A8C')
            .onClick(() => {
              this.confirmYes();
            })
        }
        .width('100%')
        .margin({ top: 22 })
      }
      .width(430)
      .padding(24)
      .borderRadius(22)
      .backgroundColor('#101829')
      .border({ width: 1, color: '#2E3C66' })
      .shadow({ radius: 36, color: '#99000000', offsetX: 0, offsetY: 14 })
    }
    .width('100%')
    .height('100%')
  }

  // ------------------------------------------------------------------ 播放器宿主、悬浮小条与桌面歌词

  private miniTitle(): string {
    const d: PlaybackDescriptor | null = this.playingDesc;
    return d === null ? '' : d.title;
  }

  private miniSubtitle(): string {
    const d: PlaybackDescriptor | null = this.playingDesc;
    if (d === null) { return ''; }
    return d.subtitle.length > 0 ? d.subtitle : (d.badge.length > 0 ? d.badge : '正在播放');
  }

  private miniArtUrl(): string {
    const i: MediaItem | null = this.playingItem;
    return i === null ? '' : this.artUrlFor(i);
  }

  private miniArtSource(): string {
    const i: MediaItem | null = this.playingItem;
    return i === null ? '' : this.artSourceFor(i);
  }

  private miniBadge(): string {
    const d: PlaybackDescriptor | null = this.playingDesc;
    if (d === null) { return '正在播放'; }
    if (d.transcoded) { return '服务端转码'; }
    return d.badge.length > 0 ? d.badge : '正在播放';
  }

  private desktopLyricSubText(): string {
    const next: string = this.desktopLyricNext();
    if (next.length > 0) { return next; }
    return this.miniTitle() + ' — ' + this.miniSubtitle();
  }

  @Builder
  buildNowPlayingMiniBar() {
    Row() {
      Text(this.playState === 'playing' ? '⏸' : '▶')
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')
        .width(36)
        .height(36)
        .textAlign(TextAlign.Center)
        .borderRadius(18)
        .backgroundColor('#3D5B8CFF')
        .onClick(() => {
          this.toggleMiniPlay();
        })
      Column() {
        Text(this.miniTitle())
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.miniSubtitle() + ' · ' + (this.playState === 'playing' ? '正在播放' : this.playPauseLabel()))
          .fontSize(10)
          .fontColor(MUTED)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 2 })
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 10 })
      Text('展开播放器 ›')
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor('#CFE0FF')
        .padding({ left: 12, right: 12, top: 7, bottom: 7 })
        .borderRadius(10)
        .backgroundColor('#22FFFFFF')
        .margin({ left: 10 })
    }
    .width(430)
    .height(58)
    .padding({ left: 12, right: 12 })
    .borderRadius(18)
    .backgroundColor('#F2121C33')
    .border({ width: 1, color: '#33456F' })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.reopenPlayer();
    })
  }

  @Builder
  buildPlayerHost() {
    Stack() {
      if (this.engineIsAudio()) {
        this.buildAudioOverlay()
      } else {
        this.buildVideoOverlay()
      }
    }
    .width(this.desktopMiniNormal ? '100%' : (this.miniVideoActive() ? this.miniW : '100%'))
    .height(this.desktopMiniNormal ? '100%' : (this.miniVideoActive() ? this.miniH : '100%'))
    .position(this.desktopMiniNormal ? { x: 0, y: 0 } :
      (this.miniVideoActive() ? { x: this.miniX, y: this.miniY } : { x: 0, y: 0 }))
    .borderRadius(this.desktopMiniNormal ? 0 : (this.miniVideoActive() ? 16 : 0))
    .clip(this.desktopMiniNormal ? false : this.miniVideoActive())
    .border({ width: this.miniVideoActive() && !this.desktopMiniNormal ? 1 : 0, color: '#4A63B8' })
    .shadow(this.miniVideoActive() && !this.desktopMiniNormal ?
      { radius: 28, color: '#AA000000', offsetX: 0, offsetY: 10 } :
      { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 })
    .zIndex(this.miniVideoActive() || this.desktopMiniNormal ? 40 : 0)
    .opacity(this.playerMinimized ? 0 : 1)
    .hitTestBehavior(this.playerMinimized ? HitTestMode.None : HitTestMode.Default)
  }

  @Builder
  buildFloatingBar() {
    Column() {
      Row() {
        // Drag handle + title area: press and drag anywhere here to move the floating bar.
        Row() {
          Text('⠿')
            .fontSize(17)
            .fontColor(this.floatLocked ? GOLD : MUTED)
            .width(18)
            .textAlign(TextAlign.Center)
          Stack() {
            RemoteImage({
              url: this.miniArtUrl(),
              sourceId: this.miniArtSource(),
              radius: 10,
              fallbackText: this.miniTitle()
            })
          }
          .width(46)
          .height(46)
          .margin({ left: 6 })
          Column() {
            Row() {
              Text(this.miniTitle())
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor(TEXT)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 190 })
              if (this.queuePositionText().length > 0) {
                Text(this.queuePositionText())
                  .fontSize(10)
                  .fontColor(DIM)
                  .margin({ left: 8 })
              }
            }
            .width('100%')
            Text(this.miniSubtitle())
              .fontSize(11)
              .fontColor(MUTED)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ top: 3 })
              .width('100%')
            Text(this.floatLocked ? '位置已锁定' : '按住拖动 · 可锁定位置')
              .fontSize(10)
              .fontColor(this.floatLocked ? GOLD : DIM)
              .margin({ top: 3 })
              .width('100%')
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          .margin({ left: 10 })
        }
        .layoutWeight(1)
        .height('100%')
        .alignItems(VerticalAlign.Center)
        .gesture(
          PanGesture({ direction: PanDirection.All, distance: 1 })
            .onActionStart((event: GestureEvent) => {
              this.beginFloatDrag();
            })
            .onActionUpdate((event: GestureEvent) => {
              this.updateFloatDrag(event.offsetX, event.offsetY);
            })
        )

        if (this.engineIsAudio()) {
          Text('⏮')
            .fontSize(16)
            .fontColor(TEXT)
            .width(34)
            .height(34)
            .textAlign(TextAlign.Center)
            .borderRadius(10)
            .backgroundColor('rgba(255, 255, 255, 0.12)')
            .margin({ left: 6 })
            .onClick(() => {
              this.previousTrack();
            })
        } else {
          Text('−10')
            .fontSize(11)
            .fontColor(TEXT)
            .width(38)
            .height(34)
            .textAlign(TextAlign.Center)
            .borderRadius(10)
            .backgroundColor('rgba(255, 255, 255, 0.12)')
            .margin({ left: 6 })
            .onClick(() => {
              this.seekRelative(-10000);
            })
        }

        Text(this.playPauseGlyph())
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .width(40)
          .height(40)
          .textAlign(TextAlign.Center)
          .borderRadius(20)
          .linearGradient({ angle: 110, colors: [['#5B7CFF', 0.0], ['#A05CFF', 1.0]] })
          .margin({ left: 6 })
          .onClick(() => {
            this.toggleMiniPlay();
          })

        if (this.engineIsAudio()) {
          Text('⏭')
            .fontSize(16)
            .fontColor(TEXT)
            .width(34)
            .height(34)
            .textAlign(TextAlign.Center)
            .borderRadius(10)
            .backgroundColor('rgba(255, 255, 255, 0.12)')
            .margin({ left: 6 })
            .onClick(() => {
              this.advanceTrack(true);
            })
        } else {
          Text('+10')
            .fontSize(11)
            .fontColor(TEXT)
            .width(38)
            .height(34)
            .textAlign(TextAlign.Center)
            .borderRadius(10)
            .backgroundColor('rgba(255, 255, 255, 0.12)')
            .margin({ left: 6 })
            .onClick(() => {
              this.seekRelative(10000);
            })
        }

        Text(this.floatLocked ? '已锁' : '锁定')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.floatLocked ? GOLD : TEXT)
          .width(48)
          .height(34)
          .textAlign(TextAlign.Center)
          .borderRadius(10)
          .backgroundColor(this.floatLocked ? 'rgba(255, 196, 107, 0.22)' : 'rgba(255, 255, 255, 0.12)')
          .margin({ left: 8 })
          .onClick(() => {
            this.toggleFloatLock();
          })

        Text('展开')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(TEXT)
          .width(46)
          .height(34)
          .textAlign(TextAlign.Center)
          .borderRadius(10)
          .backgroundColor('#2A3A68')
          .margin({ left: 6 })
          .onClick(() => {
            this.expandPlayer();
          })

        Text('✕')
          .fontSize(13)
          .fontColor('#FFD9D9')
          .width(34)
          .height(34)
          .textAlign(TextAlign.Center)
          .borderRadius(10)
          .backgroundColor('#33203038')
          .margin({ left: 6 })
          .onClick(() => {
            this.stopAndClosePlayer();
          })
      }
      .width('100%')
      .height(80)
      .padding({ left: 12, right: 12 })
      .alignItems(VerticalAlign.Center)

      Row() {
        Row()
          .width(`${this.playProgressPercent()}%`)
          .height(4)
          .backgroundColor(CYAN)
      }
      .width('100%')
      .height(4)
      .backgroundColor('#1E2944')
      .alignItems(VerticalAlign.Center)
    }
    .width(FLOAT_BAR_W)
    .height(FLOAT_BAR_H)
    .borderRadius(20)
    .clip(true)
    .backgroundColor(`rgba(16, 24, 43, ${clampFloatOpacity(this.settings.floatOpacity, DEFAULT_FLOAT_OPACITY)})`)
    .border({ width: 1, color: this.floatLocked ? '#66FFC46B' : '#3D538E' })
    .shadow({ radius: 28, color: '#AA000000', offsetX: 0, offsetY: 12 })
    .position({ x: this.floatX, y: this.floatY })
  }

  @Builder
  buildDesktopLyrics() {
    Column() {
      Row() {
        // Drag handle for the lyrics overlay; lock freezes its position.
        Row() {
          Text('⠿')
            .fontSize(14)
            .fontColor(this.lyricLocked ? GOLD : MUTED)
          Text('桌面歌词')
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor(CYAN)
            .margin({ left: 6 })
          Text('· ' + this.desktopSourceName())
            .fontSize(10)
            .fontColor(DIM)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ left: 6 })
            .layoutWeight(1)
        }
        .layoutWeight(1)
        .height(26)
        .alignItems(VerticalAlign.Center)
        .gesture(
          PanGesture({ direction: PanDirection.All, distance: 1 })
            .onActionStart((event: GestureEvent) => {
              this.beginLyricDrag();
            })
            .onActionUpdate((event: GestureEvent) => {
              this.updateLyricDrag(event.offsetX, event.offsetY);
            })
        )
        Text(this.lyricLocked ? '已锁定' : '锁定')
          .fontSize(10)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.lyricLocked ? GOLD : TEXT)
          .padding({ left: 9, right: 9, top: 4, bottom: 4 })
          .borderRadius(8)
          .backgroundColor(this.lyricLocked ? '#332B1B' : '#223052')
          .onClick(() => {
            this.toggleLyricLock();
          })
        Text('关闭')
          .fontSize(10)
          .fontColor(MUTED)
          .padding({ left: 9, right: 9, top: 4, bottom: 4 })
          .borderRadius(8)
          .backgroundColor('#223052')
          .margin({ left: 6 })
          .onClick(() => {
            this.disableDesktopLyrics();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(this.desktopLyricText())
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
        .width('100%')
        .margin({ top: 8 })

      Text(this.desktopLyricSubText())
        .fontSize(12)
        .fontColor('#AEBDE4')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
        .width('100%')
        .margin({ top: 5 })
    }
    .width(LYRIC_W)
    .constraintSize({ minHeight: LYRIC_H })
    .padding({ left: 20, right: 16, top: 12, bottom: 14 })
    .borderRadius(22)
    .backgroundColor(`rgba(16, 26, 48, ${clampFloatOpacity(this.settings.floatOpacity, DEFAULT_FLOAT_OPACITY)})`)
    .border({ width: 1, color: this.lyricLocked ? '#66FFC46B' : '#4C6DE0' })
    .shadow({ radius: 26, color: '#99000000', offsetX: 0, offsetY: 10 })
    .position({ x: this.lyricX, y: this.lyricY })
  }

  // ------------------------------------------------------------------ 播放器浮层

  private playerTitleText(): string {
    const d: PlaybackDescriptor | null = this.playingDesc;
    return d === null ? '' : d.title;
  }

  private playerSubtitleText(): string {
    const d: PlaybackDescriptor | null = this.playingDesc;
    if (d === null) { return ''; }
    if (d.subtitle.length > 0) { return d.subtitle; }
    return this.sourceNameOf(d.sourceId);
  }

  private playerBadgeText(): string {
    const d: PlaybackDescriptor | null = this.playingDesc;
    if (d === null) { return ''; }
    if (d.badge.length > 0) { return d.badge; }
    return d.transcoded ? '服务端转码 / 硬解 · H.264 / AAC' : '直连播放';
  }

  private playPauseGlyph(): string {
    if (this.playState === 'playing') { return '❚❚'; }
    if (this.playState === 'completed') { return '↻'; }
    if (this.playState === 'preparing' || this.playState === 'ready') { return '…'; }
    return '▶';
  }

  private isPreparing(): boolean {
    return this.playState === 'preparing' || this.playState === 'ready';
  }

  private isPlaybackError(): boolean {
    return this.playState === 'error' && this.playbackError.length > 0;
  }

  private canSwitchMode(): boolean {
    const d: PlaybackDescriptor | null = this.playingDesc;
    const i: MediaItem | null = this.playingItem;
    return d !== null && i !== null && d.canTranscode;
  }

  private retryCurrent(): void {
    const item: MediaItem | null = this.playingItem;
    const d: PlaybackDescriptor | null = this.playingDesc;
    if (item === null || d === null) { return; }
    // Retry the current mode as a fresh chain: stage 1 starts over, while a retried server
    // transcode already counts as the attempted stage 2.
    this.serverTried = d.transcoded;
    this.localSoftTried = false;
    AppLog.info('Playback', '重试播放：' + (d.transcoded ? '服务端转码/硬解' : '直连/本地硬解') + ' item=' + d.itemId);
    this.startPlayback(item, d.transcoded, true);
  }

  private debugUrl(): string {
    const d: PlaybackDescriptor | null = this.playingDesc;
    if (d === null) { return ''; }
    const q: number = d.url.indexOf('?');
    let base: string = q >= 0 ? d.url.substring(0, q) : d.url;
    const scheme: number = base.indexOf('://');
    if (scheme >= 0) {
      base = base.substring(0, scheme + 3) + base.substring(scheme + 3);
    }
    if (base.length > 96) { base = base.substring(0, 96) + '…'; }
    return base.length > 0 ? base + (q >= 0 ? '?…（参数已隐藏）' : '') : '（本地文件描述符 fdSrc）';
  }

  private debugHeaderNames(): string {
    const d: PlaybackDescriptor | null = this.playingDesc;
    if (d === null) { return ''; }
    const names: string[] = Object.keys(d.headers);
    return names.length > 0 ? names.join('、') + '（值已隐藏）' : '无';
  }

  private debugLines(): string[] {
    const d: PlaybackDescriptor | null = this.playingDesc;
    return buildPlayInfoLines({
      transcoded: d !== null && d.transcoded,
      bitrateBps: d === null || d.bitrate === undefined ? 0 : d.bitrate,
      available: d !== null
    });
  }

  private playlistSummary(): string {
    if (this.playlistLoading) { return '正在加载剧集列表…'; }
    if (this.episodeList.length === 0) { return '暂无可切换的剧集'; }
    const i: number = this.playlistIndex();
    return '共 ' + this.episodeList.length + ' 项' + (i >= 0 ? ' · 当前第 ' + (i + 1) + ' 项' : '');
  }

  private playlistItemActive(ep: MediaItem): boolean {
    const cur: MediaItem | null = this.playingItem;
    if (cur === null) { return false; }
    return cur.id === ep.id && cur.sourceId === ep.sourceId;
  }

  private trackTypeName(t: TrackInfo): string {
    if (t.type === 0) { return '音频'; }
    if (t.type === 1) { return '视频'; }
    if (t.type === 2) { return '字幕'; }
    return '轨道';
  }

  private trackLine(t: TrackInfo): string {
    const bits: string[] = [];
    bits.push(this.trackTypeName(t));
    if (t.codec.length > 0) { bits.push(t.codec); }
    if (t.language.length > 0) { bits.push(t.language); }
    if (t.detail.length > 0) { bits.push(t.detail); }
    return bits.join(' · ');
  }

  @Builder
  buildPlayerOverlay() {
    Stack() {
      if (this.engineIsAudio()) {
        this.buildAudioOverlay()
      } else {
        this.buildVideoOverlay()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#03060E')
  }

  @Builder
  buildVideoOverlay() {
    Stack() {
      XComponent({ id: 'kgdVideoSurface', type: XComponentType.SURFACE, controller: this.xController })
        .width('100%')
        .height('100%')
        .backgroundColor('#000000')
        .onLoad(() => {
          this.onVideoSurfaceLoaded();
        })
        .onAreaChange((oldValue: Area, newValue: Area) => {
          this.onVideoSurfaceArea(this.lengthToNumber(newValue.width), this.lengthToNumber(newValue.height));
        })

      Column()
        .width('100%')
        .height('100%')
        .gesture(
          GestureGroup(GestureMode.Exclusive,
            TapGesture({ count: 2, fingers: 1 })
              .onAction((event: GestureEvent) => {
                // Mouse left-button double click on the video picture toggles fullscreen; in a
                // mini window it expands the mini window straight into fullscreen playback.
                if (this.miniMode || this.desktopMiniNormal) {
                  this.expandMiniToFullscreen();
                } else {
                  this.toggleFullscreen();
                }
              }),
            TapGesture({ count: 1, fingers: 1 })
              .onAction((event: GestureEvent) => {
                this.tapVideo();
              })
          )
        )

      if (this.miniMode) {
        // ---- mini window chrome (小窗口化): drag bar, compact controls, resize handle ----
        this.buildMiniVideoChrome()
      } else if (!this.isPlaybackError() && this.isPreparing()) {
        Column() {
          Text('◌')
            .fontSize(42)
            .fontColor('#FFFFFF')
          Text(this.playState === 'preparing' ? '正在准备播放…' : '正在缓冲…')
            .fontSize(15)
            .fontColor('#FFFFFF')
            .margin({ top: 12 })
          Text(this.playerBadgeText())
            .fontSize(12)
            .fontColor('#B9C7EA')
            .margin({ top: 6 })
          Text(this.playerTitleText())
            .fontSize(12)
            .fontColor('#8FA0C8')
            .margin({ top: 4 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .hitTestBehavior(HitTestMode.None)
      }

      if (!this.miniMode) {
        if (this.isPlaybackError()) {
          this.buildErrorOverlay()
        }

        if (this.showControls && !this.isPlaybackError()) {
          Column() {
            this.buildVideoTopBar()
            Blank()
            this.buildVideoBottomBar()
          }
          .width('100%')
          .height('100%')
        }

        // Panel wrappers are transparent to hit testing so that the player controls (play / pause,
        // seek bar, ...) stay clickable while a panel is open; only the panel card itself
        // captures touches.
        if (this.showTrackPanel) {
          Column() {
            this.buildTrackPanel()
          }
          .width('100%')
          .height('100%')
          .alignItems(HorizontalAlign.End)
          .justifyContent(FlexAlign.Center)
          .padding({ right: 28 })
          .hitTestBehavior(HitTestMode.Transparent)
        }

        if (this.showQualityPanel) {
          Column() {
            this.buildQualityPanel()
          }
          .width('100%')
          .height('100%')
          .alignItems(HorizontalAlign.End)
          .justifyContent(FlexAlign.Center)
          .padding({ right: 28 })
          .hitTestBehavior(HitTestMode.Transparent)
        }

        if (this.showAspectPanel) {
          Column() {
            this.buildAspectPanel()
          }
          .width('100%')
          .height('100%')
          .alignItems(HorizontalAlign.End)
          .justifyContent(FlexAlign.Center)
          .padding({ right: 28 })
          .hitTestBehavior(HitTestMode.Transparent)
        }

        if (this.showDebug) {
          Column() {
            this.buildDebugPanel()
          }
          .width('100%')
          .height('100%')
          .alignItems(HorizontalAlign.End)
          .justifyContent(FlexAlign.Center)
          .padding({ right: 28 })
          .hitTestBehavior(HitTestMode.Transparent)
        }

        if (this.showPlaylistPanel) {
          Column() {
            this.buildPlaylistPanel()
          }
          .width('100%')
          .height('100%')
          .alignItems(HorizontalAlign.End)
          .justifyContent(FlexAlign.Center)
          .padding({ right: 28 })
          .hitTestBehavior(HitTestMode.Transparent)
        }

        if (this.showCastPanel) {
          Column() {
            this.buildCastPanel()
          }
          .width('100%')
          .height('100%')
          .alignItems(HorizontalAlign.End)
          .justifyContent(FlexAlign.Center)
          .padding({ right: 28 })
          .hitTestBehavior(HitTestMode.Transparent)
        }
      }

      // Subtitle text layer (text subtitles decoded by the in-app engine); never intercepts touches.
      if (this.subtitleText.length > 0) {
        Column() {
          Text(this.subtitleText)
            .fontSize(this.miniMode ? 13 : 24)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .textAlign(TextAlign.Center)
            .lineHeight(this.miniMode ? 16 : 30)
            .padding({ left: 12, right: 12, top: 4, bottom: 4 })
            .borderRadius(6)
            .backgroundColor('#99000000')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.End)
        .alignItems(HorizontalAlign.Center)
        .padding({ left: 24, right: 24, bottom: this.miniMode ? 44 : 116 })
        .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
  }

  // Compact chrome for the mini video window: title bar (drag to move), topmost toggle,
  // expand / close buttons and a bottom control row plus a bottom-right resize handle.
  @Builder
  buildMiniVideoChrome() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
        Row() {
          Text('⠿')
            .fontSize(14)
            .fontColor('#CFE0FF')
            .margin({ left: 2, right: 6 })
          Text(this.playerTitleText())
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(this.miniTopmost ? '置顶' : '未置顶')
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.miniTopmost ? '#FFE2B8' : '#CFE0FF')
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .borderRadius(7)
            .backgroundColor(this.miniTopmost ? '#66573A1F' : '#33FFFFFF')
            .margin({ left: 6 })
            .onClick(() => {
              this.toggleMiniTopmost();
            })
          Text('⛶ 全屏')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .borderRadius(7)
            .backgroundColor('#33FFFFFF')
            .margin({ left: 6 })
            .onClick(() => {
              this.expandMiniToFullscreen();
            })
          Text('✕')
            .fontSize(12)
            .fontColor('#FFD9D9')
            .width(26)
            .height(26)
            .textAlign(TextAlign.Center)
            .borderRadius(13)
            .backgroundColor('#33FF7A7A')
            .margin({ left: 6 })
            .onClick(() => {
              // Closing the mini window returns to the default player view; playback continues.
              this.exitMiniWindow();
            })
        }
        .width('100%')
        .height(34)
        .padding({ left: 8, right: 6 })
        .alignItems(VerticalAlign.Center)
        .linearGradient({
          angle: 180,
          colors: [['#CC000000', 0.0], ['#00000000', 1.0]]
        })
        .gesture(
          PanGesture({ direction: PanDirection.All, distance: 1 })
            .onActionStart((event: GestureEvent) => {
              this.beginMiniDrag();
            })
            .onActionUpdate((event: GestureEvent) => {
              this.updateMiniDrag(event.offsetX, event.offsetY);
            })
            .onActionEnd((event: GestureEvent) => {
              this.finishMiniDragResize();
            })
        )

        Blank()

        if (this.showControls) {
          Row() {
            if (this.hasPrevEpisode()) {
              Text('⏮')
                .fontSize(13)
                .fontColor('#FFFFFF')
                .width(30)
                .height(30)
                .textAlign(TextAlign.Center)
                .borderRadius(15)
                .backgroundColor('#55FFFFFF')
                .margin({ right: 6 })
                .onClick(() => {
                  this.playPrevEpisode();
                })
            }
            Text('−10')
              .fontSize(11)
              .fontColor('#FFFFFF')
              .width(34)
              .height(30)
              .textAlign(TextAlign.Center)
              .borderRadius(10)
              .backgroundColor('#55FFFFFF')
              .onClick(() => {
                this.seekRelative(-10000);
              })
            Text(this.playPauseGlyph())
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .width(38)
              .height(38)
              .textAlign(TextAlign.Center)
              .borderRadius(19)
              .linearGradient({ angle: 110, colors: [['#5B7CFF', 0.0], ['#A05CFF', 1.0]] })
              .margin({ left: 6, right: 6 })
              .onClick(() => {
                this.togglePlay();
              })
            Text('+10')
              .fontSize(11)
              .fontColor('#FFFFFF')
              .width(34)
              .height(30)
              .textAlign(TextAlign.Center)
              .borderRadius(10)
              .backgroundColor('#55FFFFFF')
              .onClick(() => {
                this.seekRelative(10000);
              })
            if (this.hasNextEpisode()) {
              Text('⏭')
                .fontSize(13)
                .fontColor('#FFFFFF')
                .width(30)
                .height(30)
                .textAlign(TextAlign.Center)
                .borderRadius(15)
                .backgroundColor('#55FFFFFF')
                .margin({ left: 6 })
                .onClick(() => {
                  this.playNextEpisode();
                })
            }
          }
          .width('100%')
          .height(50)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .linearGradient({
            angle: 0,
            colors: [['#00000000', 0.0], ['#99000000', 1.0]]
          })
        }
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Transparent)

      // Resize handle: drag to change the mini window size (keeps 16:9).
      Text('◢')
        .fontSize(15)
        .fontColor('#FFFFFF')
        .width(28)
        .height(28)
        .textAlign(TextAlign.Center)
        .borderRadius(8)
        .backgroundColor('#66000000')
        .margin({ right: 4, bottom: 4 })
        .gesture(
          PanGesture({ direction: PanDirection.All, distance: 1 })
            .onActionStart((event: GestureEvent) => {
              this.beginMiniResize();
            })
            .onActionUpdate((event: GestureEvent) => {
              this.updateMiniResize(event.offsetX, event.offsetY);
            })
            .onActionEnd((event: GestureEvent) => {
              this.finishMiniDragResize();
            })
        )
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  buildVideoTopBar() {
    Row() {
      this.buildIconBtn('closeplay', $r('app.media.ic_close_play'), '关闭播放', '#33FF7A7A', '#FFD9D9')
      Column() {
        Text(this.playerTitleText())
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.playerSubtitleText())
          .fontSize(12)
          .fontColor('#C7D2F0')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 3 })
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 16, right: 16 })

      if (this.castDeviceName.length > 0) {
        Text('投放中 · ' + this.castDeviceName)
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFE2B8')
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(8)
          .backgroundColor('#66FF8A3D')
          .margin({ left: 8 })
      }
      if (this.playingDesc !== null && this.playingDesc.transcoded) {
        Text('服务端转码/硬解')
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFE2B8')
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(8)
          .backgroundColor('#66FF8A3D')
          .margin({ left: 8 })
      } else {
        Text('直连播放')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor('#CFE0FF')
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(8)
          .backgroundColor('#553B55A8')
          .margin({ left: 8 })
      }
      if (this.settings.preferHdr) {
        Text('HDR 偏好')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor('#E6D9FF')
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(8)
          .backgroundColor('#559B6CFF')
          .margin({ left: 8 })
      }
      if (this.videoW > 0 && this.videoH > 0) {
        Text(this.videoW + '×' + this.videoH)
          .fontSize(11)
          .fontColor('#FFFFFF')
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(8)
          .backgroundColor('#33FFFFFF')
          .margin({ left: 8 })
      }
      if (this.speedRate !== 1) {
        Text(this.speedRate + '×')
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(8)
          .backgroundColor('#556C8CFF')
          .margin({ left: 8 })
      }
    }
    .width('100%')
    .height(92)
    .padding({ left: 24, right: 24, top: 16 })
    .alignItems(VerticalAlign.Top)
    .linearGradient({
      angle: 180,
      colors: [['#E6000000', 0.0], ['#77000000', 0.6], ['#00000000', 1.0]]
    })
  }

  @Builder
  buildIconBtn(key: string, icon: Resource, tip: string, bg: string, tint: string) {
    Stack() {
      Image(icon)
        .width(18)
        .height(18)
        .fillColor(tint)
    }
    .width(40)
    .height(40)
    .borderRadius(12)
    .backgroundColor(bg)
    .margin({ left: 8 })
    .onClick(() => {
      this.onIconTap(key);
    })
    .onHover((isHover: boolean) => {
      if (isHover) {
        this.hoverKey = key;
      } else if (this.hoverKey === key) {
        this.hoverKey = '';
      }
    })
    .bindPopup(this.hoverKey === key, {
      message: tip,
      placement: Placement.Top,
      popupColor: '#F21A2440',
      enableArrow: true,
      autoCancel: false,
      radius: 8,
      mask: false
    })
  }

  private onIconTap(key: string): void {
    if (key === 'prev') {
      this.playPrevEpisode();
    } else if (key === 'next') {
      this.playNextEpisode();
    } else if (key === 'rew') {
      this.seekRelative(-10000);
    } else if (key === 'fwd') {
      this.seekRelative(10000);
    } else if (key === 'play') {
      this.togglePlay();
    } else if (key === 'speed') {
      this.cycleSpeed();
    } else if (key === 'playlist') {
      this.togglePlaylistPanel();
    } else if (key === 'mini') {
      this.enterMiniWindow();
    } else if (key === 'cast') {
      this.toggleCastPanel();
    } else if (key === 'debug') {
      this.toggleDebugPanel();
    } else if (key === 'quality') {
      this.showQualityPanel = !this.showQualityPanel;
      if (this.showQualityPanel) {
        this.showTrackPanel = false;
        this.showDebug = false;
        this.showAspectPanel = false;
        this.showPlaylistPanel = false;
        this.showCastPanel = false;
        this.showControls = true;
        this.hideToken++;
      } else {
        this.scheduleHideControls();
      }
    } else if (key === 'aspect') {
      this.toggleAspectPanel();
    } else if (key === 'tracks') {
      this.showQualityPanel = false;
      this.showAspectPanel = false;
      this.toggleTrackPanel();
    } else if (key === 'switch') {
      this.switchTranscode();
    } else if (key === 'fullscreen') {
      this.toggleFullscreen();
    } else if (key === 'closeplay') {
      this.stopAndClosePlayer();
    }
  }

  private playTipText(): string {
    return this.playState === 'playing' ? '暂停' : '播放';
  }

  private playlistTipText(): string {
    if (this.episodeList.length === 0) { return '播放列表'; }
    const i: number = this.playlistIndex();
    return '播放列表（' + (i >= 0 ? (i + 1) : '-') + '/' + this.episodeList.length + '）';
  }

  private castTipText(): string {
    return this.castDeviceName.length > 0 ? '投放中：' + this.castDeviceName : '投放到局域网设备';
  }

  @Builder
  buildVideoBottomBar() {
    Column() {
      Row() {
        Text(formatTime(this.sliderValue))
          .fontSize(12)
          .fontColor('#E6EAF5')
          .width(66)
        Slider({ value: this.sliderValue, min: 0, max: this.durMs > 0 ? this.durMs : 1, step: 500 })
          .layoutWeight(1)
          .trackColor('#55FFFFFF')
          .selectedColor('#6C8CFF')
          .blockColor('#FFFFFF')
          .trackThickness(4)
          .onChange((value: number, mode: SliderChangeMode) => {
            this.onSeekSlider(value, mode);
          })
        Text(formatTime(this.durMs))
          .fontSize(12)
          .fontColor('#E6EAF5')
          .width(66)
          .textAlign(TextAlign.End)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row() {
        this.buildIconBtn('rew', $r('app.media.ic_rew'), '后退 10 秒', '#33FFFFFF', '#FFFFFF')
        Stack() {
          Text(this.playPauseGlyph())
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .textAlign(TextAlign.Center)
        }
        .width(50)
        .height(50)
        .borderRadius(25)
        .linearGradient({ angle: 110, colors: [['#5B7CFF', 0.0], ['#A05CFF', 1.0]] })
        .margin({ left: 8, right: 8 })
        .onClick(() => {
          this.togglePlay();
        })
        .onHover((isHover: boolean) => {
          if (isHover) {
            this.hoverKey = 'play';
          } else if (this.hoverKey === 'play') {
            this.hoverKey = '';
          }
        })
        .bindPopup(this.hoverKey === 'play', {
          message: this.playTipText(),
          placement: Placement.Top,
          popupColor: '#F21A2440',
          enableArrow: true,
          autoCancel: false,
          radius: 8,
          mask: false
        })
        this.buildIconBtn('fwd', $r('app.media.ic_fwd'), '前进 10 秒', '#33FFFFFF', '#FFFFFF')
        if (this.hasPrevEpisode()) {
          this.buildIconBtn('prev', $r('app.media.ic_prev_ep'), '上一集', '#33FFFFFF', '#FFFFFF')
        }
        if (this.hasNextEpisode()) {
          this.buildIconBtn('next', $r('app.media.ic_next_ep'), '下一集', '#33FFFFFF', '#FFFFFF')
        }
        this.buildIconBtn('speed', $r('app.media.ic_speed'), '播放速度：' + this.speedRate + '×', '#33FFFFFF', '#FFFFFF')
        if (this.playState === 'playing' && this.buffering > 1 && this.buffering < 100) {
          Text('缓冲 ' + Math.round(this.buffering) + '%')
            .fontSize(12)
            .fontColor(GOLD)
            .margin({ left: 12 })
        }
        Blank()
        this.buildIconBtn('playlist', $r('app.media.ic_playlist'), this.playlistTipText(),
          this.showPlaylistPanel ? '#4A63B8' : '#33FFFFFF', this.showPlaylistPanel ? '#FFFFFF' : '#D6DEF5')
        this.buildIconBtn('mini', $r('app.media.ic_pip'), '小窗播放（桌面级悬浮窗）', '#223A55', '#D6F0FF')
        this.buildIconBtn('cast', $r('app.media.ic_cast'), this.castTipText(),
          this.showCastPanel ? '#4A63B8' : (this.castDeviceName.length > 0 ? '#664A2A' : '#33FFFFFF'), '#FFE2B8')
        if (this.settings.showDebugInfo) {
          this.buildIconBtn('debug', $r('app.media.ic_info'), '解码信息',
            this.showDebug ? '#4A63B8' : '#33FFFFFF', this.showDebug ? '#FFFFFF' : '#D6DEF5')
        }
        if (this.canSwitchMode()) {
          this.buildIconBtn('quality', $r('app.media.ic_quality'), '画质：' + videoQualityLabel(this.settings.videoQuality),
            this.showQualityPanel ? '#4A63B8' : '#4A3A22', '#FFE2B8')
        }
        this.buildIconBtn('aspect', $r('app.media.ic_aspect'), '画面比例：' + videoAspectShortLabel(this.setVideoAspect),
          this.showAspectPanel ? '#4A63B8' : '#223A55', '#D6F0FF')
        this.buildIconBtn('tracks', $r('app.media.ic_tracks'), '音轨 / 字幕',
          this.showTrackPanel ? '#4A63B8' : '#33FFFFFF', this.showTrackPanel ? '#FFFFFF' : '#D6DEF5')
        if (this.canSwitchMode()) {
          this.buildIconBtn('switch', $r('app.media.ic_switch'),
            this.playingDesc !== null && this.playingDesc.transcoded ? '改用直连' : '转码播放',
            this.playingDesc !== null && this.playingDesc.transcoded ? '#664A2A' : '#3A4FA8', '#FFFFFF')
        }
        this.buildIconBtn('fullscreen',
          this.videoFullscreen ? $r('app.media.ic_fullscreen_exit') : $r('app.media.ic_fullscreen'),
          this.videoFullscreen ? '退出全屏' : '全屏',
          this.videoFullscreen ? '#4A63B8' : '#223A55', '#D6F0FF')
      }
      .width('100%')
      .margin({ top: 10 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ left: 28, right: 28, top: 30, bottom: 22 })
    .linearGradient({
      angle: 180,
      colors: [['#00000000', 0.0], ['#99000000', 0.5], ['#F2000000', 1.0]]
    })
  }

  @Builder
  buildQualityPanel() {
    Column() {
      Row() {
        Column() {
          Text('视频画质')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
          Text('服务端转码的分辨率与码率（飞牛影视 / Plex；Emby / Jellyfin 为直连播放）')
            .fontSize(11)
            .fontColor(MUTED)
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        Blank()
        Text('✕')
          .fontSize(14)
          .fontColor(MUTED)
          .width(30)
          .height(30)
          .textAlign(TextAlign.Center)
          .borderRadius(15)
          .backgroundColor('#22FFFFFF')
          .onClick(() => {
            this.showQualityPanel = false;
            this.scheduleHideControls();
          })
      }
      .width('100%')
      .margin({ bottom: 12 })

      Scroll() {
        Column() {
          ForEach(videoQualityMenuIds(this.videoH, this.settings.videoQuality), (id: string) => {
            Row() {
              Column() {
                Text(videoQualityLabel(id))
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#FFFFFF')
                Text(videoQualityDetail(id))
                  .fontSize(11)
                  .fontColor(MUTED)
                  .margin({ top: 3 })
              }
              .alignItems(HorizontalAlign.Start)
              Blank()
              if (this.settings.videoQuality === id) {
                Text('当前')
                  .fontSize(11)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(CYAN)
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(8)
                  .backgroundColor('#173A55')
              } else {
                Text('切换')
                  .fontSize(11)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#FFFFFF')
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(8)
                  .backgroundColor('#2A3A68')
              }
            }
            .width('100%')
            .padding(12)
            .borderRadius(12)
            .backgroundColor(this.settings.videoQuality === id ? '#1A2A4C' : '#111A2E')
            .border({ width: 1, color: this.settings.videoQuality === id ? '#3C5CA8' : LINE })
            .margin({ bottom: 8 })
            .onClick(() => {
              this.pickVideoQuality(id);
            })
          }, (id: string) => id)
        }
        .width('100%')
      }
      .width('100%')
      .constraintSize({ maxHeight: 430 })
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.None)

      Text('列表按当前片源分辨率给出：4K 片源列出 4K / 1080p 码率档，1080p 片源列出 1080p 码率档。切换画质会立即按新档位重新请求服务端转码（仅对支持服务端转码的媒体源显示；Emby / Jellyfin 为直连播放 + 应用内解码，不再使用服务端转码）。')
        .fontSize(11)
        .fontColor(MUTED)
        .lineHeight(17)
        .width('100%')
        .margin({ top: 4 })
    }
    .width(460)
    .padding(20)
    .borderRadius(20)
    .backgroundColor('#B3131C30')
    .border({ width: 1, color: '#3A4A77' })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  buildAspectPanel() {
    Column() {
      Row() {
        Column() {
          Text('画面比例')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
          Text('默认：原始等比例（保持视频原本画面比例）')
            .fontSize(11)
            .fontColor(MUTED)
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        Blank()
        Text('✕')
          .fontSize(14)
          .fontColor(MUTED)
          .width(30)
          .height(30)
          .textAlign(TextAlign.Center)
          .borderRadius(15)
          .backgroundColor('#22FFFFFF')
          .onClick(() => {
            this.showAspectPanel = false;
            this.scheduleHideControls();
          })
      }
      .width('100%')
      .margin({ bottom: 12 })

      ForEach(VIDEO_ASPECT_IDS, (id: string) => {
        Row() {
          Column() {
            Text(videoAspectLabel(id))
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
            Text(videoAspectDetail(id))
              .fontSize(11)
              .fontColor(MUTED)
              .margin({ top: 3 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Blank()
          if (this.setVideoAspect === id) {
            Text('当前')
              .fontSize(11)
              .fontWeight(FontWeight.Bold)
              .fontColor(CYAN)
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .borderRadius(8)
              .backgroundColor('#173A55')
          } else {
            Text('切换')
              .fontSize(11)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .borderRadius(8)
              .backgroundColor('#2A3A68')
          }
        }
        .width('100%')
        .padding(12)
        .borderRadius(12)
        .backgroundColor(this.setVideoAspect === id ? '#1A2A4C' : '#111A2E')
        .border({ width: 1, color: this.setVideoAspect === id ? '#3C5CA8' : LINE })
        .margin({ bottom: 8 })
        .onClick(() => {
          this.pickVideoAspect(id);
        })
      }, (id: string) => id)

      Text('原始等比例：完整显示原始画面并以黑边补齐；铺满：等比放大铺满画面并裁掉超界部分；平铺：按原始像素 1:1 居中显示、不缩放；拉伸：非等比拉满整个画面。切换立即生效并自动保存。')
        .fontSize(11)
        .fontColor(MUTED)
        .lineHeight(17)
        .width('100%')
        .margin({ top: 4 })
    }
    .width(460)
    .padding(20)
    .borderRadius(20)
    .backgroundColor('#B3131C30')
    .border({ width: 1, color: '#3A4A77' })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  buildErrorOverlay() {
    Column() {
      Column() {
        Text('⚠')
          .fontSize(40)
          .fontColor(GOLD)
        Text('无法播放此内容')
          .fontSize(21)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .margin({ top: 12 })
        Text(this.playbackError)
          .fontSize(13)
          .fontColor('#FFD9D9')
          .lineHeight(22)
          .textAlign(TextAlign.Center)
          .margin({ top: 10 })
          .width('100%')
        Row() {
          Text(this.playingDesc !== null && this.playingDesc.transcoded ? '重试转码播放' : '重试')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .padding({ left: 20, right: 20, top: 11, bottom: 11 })
            .borderRadius(12)
            .backgroundColor('#3A4FA8')
            .onClick(() => {
              this.retryCurrent();
            })
          if (this.canSwitchMode()) {
            Text(this.playingDesc !== null && this.playingDesc.transcoded ? '改用直连播放' : '⚡ 切换转码播放')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .padding({ left: 20, right: 20, top: 11, bottom: 11 })
              .borderRadius(12)
              .backgroundColor('#5A3E86')
              .margin({ left: 12 })
              .onClick(() => {
                this.switchTranscode();
              })
          }
          Text('退出播放')
            .fontSize(14)
            .fontColor(MUTED)
            .padding({ left: 20, right: 20, top: 11, bottom: 11 })
            .borderRadius(12)
            .backgroundColor('#1A2440')
            .margin({ left: 12 })
            .onClick(() => {
              this.stopAndClosePlayer();
            })
        }
        .margin({ top: 22 })
        .alignItems(VerticalAlign.Center)
      }
      .width(640)
      .padding(28)
      .borderRadius(22)
      .backgroundColor('#D9131C30')
      .border({ width: 1, color: '#3A4A77' })
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .backgroundColor('#99000000')
  }

  @Builder
  buildTrackPanel() {
    Column() {
      Row() {
        Column() {
          Text('音轨与字幕')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
          Text('选择音频轨或切换 / 关闭字幕')
            .fontSize(11)
            .fontColor(MUTED)
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        Blank()
        Text('✕')
          .fontSize(14)
          .fontColor(MUTED)
          .width(30)
          .height(30)
          .textAlign(TextAlign.Center)
          .borderRadius(15)
          .backgroundColor('#22FFFFFF')
          .onClick(() => {
            this.showTrackPanel = false;
            this.scheduleHideControls();
          })
      }
      .width('100%')
      .margin({ bottom: 12 })

      if (this.tracks.length === 0) {
        Text('未获取到轨道信息。部分直播流或单轨文件不提供轨道列表。')
          .fontSize(13)
          .fontColor(MUTED)
          .lineHeight(20)
          .width('100%')
      } else {
        Scroll() {
          Column() {
            ForEach(this.tracks, (t: TrackInfo) => {
              Row() {
                Column() {
                  Text(this.trackTypeName(t) + ' ' + (t.index + 1) + '  ' + t.title)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#FFFFFF')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                  Text(this.trackLine(t))
                    .fontSize(11)
                    .fontColor(MUTED)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .margin({ top: 3 })
                    .width('100%')
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                Text(t.selected ? '已选' : (t.type === 2 ? '关闭' : '选择'))
                  .fontSize(11)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(t.selected ? CYAN : '#FFFFFF')
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(8)
                  .backgroundColor(t.selected ? '#173A55' : '#2A3A68')
                  .margin({ left: 10 })
              }
              .width('100%')
              .padding(11)
              .borderRadius(12)
              .backgroundColor(t.selected ? '#1A2A4C' : '#111A2E')
              .border({ width: 1, color: t.selected ? '#3C5CA8' : LINE })
              .margin({ bottom: 8 })
              .onClick(() => {
                this.onTrackTap(t);
              })
            }, (t: TrackInfo) => '' + t.index + ':' + (t.selected ? '1' : '0'))
          }
          .width('100%')
        }
        .width('100%')
        .constraintSize({ maxHeight: 380 })
        .scrollBar(BarState.Off)
      }
    }
    .width(380)
    .padding(18)
    .borderRadius(20)
    .backgroundColor('#B30E1628')
    .border({ width: 1, color: '#33456F' })
    .shadow({ radius: 30, color: '#99000000', offsetX: 0, offsetY: 10 })
  }

  @Builder
  buildPlaylistPanel() {
    Column() {
      Row() {
        Column() {
          Text('播放列表')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
          Text(this.playlistSummary())
            .fontSize(11)
            .fontColor(MUTED)
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        Blank()
        Text('✕')
          .fontSize(14)
          .fontColor(MUTED)
          .width(30)
          .height(30)
          .textAlign(TextAlign.Center)
          .borderRadius(15)
          .backgroundColor('#22FFFFFF')
          .onClick(() => {
            this.showPlaylistPanel = false;
            this.scheduleHideControls();
          })
      }
      .width('100%')
      .margin({ bottom: 12 })

      if (this.playlistLoading) {
        Text('正在加载剧集列表…')
          .fontSize(12)
          .fontColor(MUTED)
          .width('100%')
      } else if (this.episodeList.length === 0) {
        Text('当前内容没有可用的剧集列表。播放电视剧 / 动漫的任意单集时会自动识别并加载所属季的剧集，本地视频则列出本地媒体列表。')
          .fontSize(12)
          .fontColor(MUTED)
          .lineHeight(18)
          .width('100%')
      } else {
        Scroll() {
          Column() {
            ForEach(this.episodeList, (ep: MediaItem, index: number) => {
              Row() {
                Text('' + (ep.index !== undefined && ep.index > 0 ? ep.index : (index + 1)))
                  .fontSize(12)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.playlistItemActive(ep) ? CYAN : MUTED)
                  .width(30)
                  .textAlign(TextAlign.Center)
                Column() {
                  Text(ep.title)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#FFFFFF')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                  if (ep.subtitle !== undefined && ep.subtitle.length > 0) {
                    Text(ep.subtitle)
                      .fontSize(11)
                      .fontColor(MUTED)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .margin({ top: 2 })
                      .width('100%')
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                .margin({ left: 8 })
                if (this.playlistItemActive(ep)) {
                  Text('正在播放')
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(CYAN)
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    .borderRadius(8)
                    .backgroundColor('#173A55')
                    .margin({ left: 8 })
                }
              }
              .width('100%')
              .padding(10)
              .borderRadius(10)
              .backgroundColor(this.playlistItemActive(ep) ? '#1A2A4C' : '#111A2E')
              .border({ width: 1, color: this.playlistItemActive(ep) ? '#3C5CA8' : LINE })
              .margin({ bottom: 6 })
              .onClick(() => {
                this.playEpisodeAt(index);
              })
            }, (ep: MediaItem, index: number) => ep.sourceId + ':' + ep.id + ':' + index)
          }
          .width('100%')
        }
        .width('100%')
        .constraintSize({ maxHeight: 420 })
        .scrollBar(BarState.Off)
      }
    }
    .width(420)
    .padding(18)
    .borderRadius(20)
    .backgroundColor('#B30E1628')
    .border({ width: 1, color: '#33456F' })
    .shadow({ radius: 30, color: '#99000000', offsetX: 0, offsetY: 10 })
  }

  @Builder
  buildCastPanel() {
    Column() {
      Row() {
        Column() {
          Text('视频投放')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
          Text('投送到局域网内的电视、手机、平板或电脑（DLNA）')
            .fontSize(11)
            .fontColor(MUTED)
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        Blank()
        Text('↻ 搜索')
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .borderRadius(8)
          .backgroundColor('#334A6A')
          .margin({ right: 8 })
          .onClick(() => {
            this.scanCastDevices();
          })
        Text('✕')
          .fontSize(14)
          .fontColor(MUTED)
          .width(30)
          .height(30)
          .textAlign(TextAlign.Center)
          .borderRadius(15)
          .backgroundColor('#22FFFFFF')
          .onClick(() => {
            this.showCastPanel = false;
            this.scheduleHideControls();
          })
      }
      .width('100%')
      .margin({ bottom: 12 })

      Text(this.castStatus.length > 0 ? this.castStatus : '点击「搜索」查找局域网内支持投放的设备')
        .fontSize(12)
        .fontColor(this.castDevices.length > 0 ? CYAN : MUTED)
        .lineHeight(18)
        .width('100%')

      if (this.castScanning) {
        Row() {
          Text('◌')
            .fontSize(16)
            .fontColor('#FFFFFF')
          Text('正在搜索局域网设备…')
            .fontSize(12)
            .fontColor(MUTED)
            .margin({ left: 8 })
        }
        .margin({ top: 10 })
      }

      if (this.castDevices.length > 0) {
        Scroll() {
          Column() {
            ForEach(this.castDevices, (dev: CastDevice) => {
              Row() {
                Column() {
                  Text(dev.name)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#FFFFFF')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                  Text((dev.model.length > 0 ? dev.model + ' · ' : '') + dev.host)
                    .fontSize(11)
                    .fontColor(MUTED)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .margin({ top: 2 })
                    .width('100%')
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                Text(this.castDeviceName === dev.name ? '投放中' : '投放')
                  .fontSize(11)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.castDeviceName === dev.name ? CYAN : '#FFFFFF')
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(8)
                  .backgroundColor(this.castDeviceName === dev.name ? '#173A55' : '#2A3A68')
                  .margin({ left: 10 })
                  .onClick(() => {
                    this.castCurrentTo(dev);
                  })
              }
              .width('100%')
              .padding(11)
              .borderRadius(12)
              .backgroundColor(this.castDeviceName === dev.name ? '#1A2A4C' : '#111A2E')
              .border({ width: 1, color: this.castDeviceName === dev.name ? '#3C5CA8' : LINE })
              .margin({ bottom: 6 })
            }, (dev: CastDevice) => dev.id)
          }
          .width('100%')
        }
        .width('100%')
        .constraintSize({ maxHeight: 260 })
        .scrollBar(BarState.Off)
        .margin({ top: 8 })
      }

      if (this.castDeviceName.length > 0) {
        Row() {
          Text('当前投放设备：' + this.castDeviceName)
            .fontSize(12)
            .fontColor('#FFE2B8')
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text('停止投放')
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFD9D9')
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .borderRadius(8)
            .backgroundColor('#33FF7A7A')
            .margin({ left: 8 })
            .onClick(() => {
              this.stopCasting();
            })
        }
        .width('100%')
        .margin({ top: 12 })
        .alignItems(VerticalAlign.Center)
      }

      Text('提示：投放会把当前视频的播放地址发送给接收设备播放，请确保设备与播放器处于同一局域网，且接收设备支持 DLNA / AVTransport；本地文件与仅本机可访问的地址无法投放。投放成功后本机暂停播放。')
        .fontSize(11)
        .fontColor(DIM)
        .lineHeight(17)
        .width('100%')
        .margin({ top: 10 })
    }
    .width(420)
    .padding(18)
    .borderRadius(20)
    .backgroundColor('#B30E1628')
    .border({ width: 1, color: '#33456F' })
    .shadow({ radius: 30, color: '#99000000', offsetX: 0, offsetY: 10 })
  }

  @Builder
  buildDebugPanel() {
    Column() {
      Row() {
        Column() {
          Text('解码信息')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
        }
        .alignItems(HorizontalAlign.Start)
        Blank()
        Text('✕')
          .fontSize(14)
          .fontColor(MUTED)
          .width(30)
          .height(30)
          .textAlign(TextAlign.Center)
          .borderRadius(15)
          .backgroundColor('#22FFFFFF')
          .onClick(() => {
            this.showDebug = false;
            this.scheduleHideControls();
          })
      }
      .width('100%')
      .margin({ bottom: 12 })

      Column() {
        ForEach(this.debugLines(), (line: string, index: number) => {
          Text(line)
            .fontSize(13)
            .fontColor('#CFE0FF')
            .lineHeight(22)
            .margin({ bottom: 6 })
            .width('100%')
        }, (line: string, index: number) => index + ':' + line)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width(300)
    .padding(18)
    .borderRadius(20)
    .backgroundColor('#B30E1628')
    .border({ width: 1, color: '#33456F' })
    .shadow({ radius: 30, color: '#99000000', offsetX: 0, offsetY: 10 })
  }

  @Builder
  buildAudioOverlay() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: 150,
          colors: [['#182454', 0.0], ['#251A48', 0.5], ['#090E1C', 1.0]]
        })

      Column() {
        Row() {
          Text('⌄  收起')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .padding({ left: 14, right: 14, top: 8, bottom: 8 })
            .borderRadius(11)
            .backgroundColor('#22FFFFFF')
            .onClick(() => {
              // 收起：回到上一级界面（播放继续），不再最小化到悬浮小条。
              this.collapsePlayer();
            })
          Blank()
          Text(playModeGlyph(this.playMode) + ' ' + playModeLabel(this.playMode))
            .fontSize(12)
            .fontColor('#FFE2B8')
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(9)
            .backgroundColor('#33FFC46B')
            .margin({ right: 10 })
            .onClick(() => {
              this.cyclePlayMode();
            })
          Text(this.playerBadgeText())
            .fontSize(12)
            .fontColor('#CFE0FF')
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(9)
            .backgroundColor('#22FFFFFF')
          Text('停止播放')
            .fontSize(13)
            .fontColor('#FFD9D9')
            .padding({ left: 14, right: 14, top: 8, bottom: 8 })
            .borderRadius(11)
            .backgroundColor('#33FF7A7A')
            .margin({ left: 10 })
            .onClick(() => {
              this.stopAndClosePlayer();
            })
        }
        .width('100%')
        .padding({ left: 32, right: 32, top: 24, bottom: 8 })

        Row() {
          Column() {
            Stack() {
              RemoteImage({
                url: this.miniArtUrl(),
                sourceId: this.miniArtSource(),
                radius: 26,
                fallbackText: this.miniTitle()
              })
            }
            .width(310)
            .height(310)
            .borderRadius(26)
            .shadow({ radius: 44, color: '#99000000', offsetX: 0, offsetY: 20 })

            Text(this.miniTitle())
              .fontSize(26)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .textAlign(TextAlign.Center)
              .margin({ top: 26 })
              .width('92%')
            Text(this.miniSubtitle())
              .fontSize(14)
              .fontColor('#C7D2F0')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .textAlign(TextAlign.Center)
              .margin({ top: 8 })
              .width('90%')

            if (this.isPreparing()) {
              Text('正在加载音频流…')
                .fontSize(12)
                .fontColor(GOLD)
                .margin({ top: 10 })
            } else if (this.playState === 'completed') {
              Text('播放完成')
                .fontSize(12)
                .fontColor(OK)
                .margin({ top: 10 })
            }

            Slider({ value: this.sliderValue, min: 0, max: this.durMs > 0 ? this.durMs : 1, step: 500 })
              .width('100%')
              .trackColor('#44FFFFFF')
              .selectedColor('#B08CFF')
              .blockColor('#FFFFFF')
              .trackThickness(4)
              .margin({ top: 22 })
              .onChange((value: number, mode: SliderChangeMode) => {
                this.onSeekSlider(value, mode);
              })
            Row() {
              Text(formatTime(this.sliderValue))
                .fontSize(12)
                .fontColor('#CFE0FF')
              Blank()
              Text(formatTime(this.durMs))
                .fontSize(12)
                .fontColor('#CFE0FF')
            }
            .width('100%')

            Row() {
              Text('⏮')
                .fontSize(17)
                .fontColor('#FFFFFF')
                .width(44)
                .height(44)
                .textAlign(TextAlign.Center)
                .borderRadius(13)
                .backgroundColor('#22FFFFFF')
                .onClick(() => {
                  this.previousTrack();
                })
              Text('−10')
                .fontSize(13)
                .fontColor('#FFFFFF')
                .padding({ left: 12, right: 12, top: 10, bottom: 10 })
                .borderRadius(11)
                .backgroundColor('#22FFFFFF')
                .margin({ left: 10 })
                .onClick(() => {
                  this.seekRelative(-10000);
                })
              Text(this.playPauseGlyph())
                .fontSize(20)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
                .width(62)
                .height(62)
                .textAlign(TextAlign.Center)
                .borderRadius(31)
                .linearGradient({ angle: 110, colors: [['#5B7CFF', 0.0], ['#A05CFF', 1.0]] })
                .margin({ left: 12, right: 12 })
                .onClick(() => {
                  this.togglePlay();
                })
              Text('+10')
                .fontSize(13)
                .fontColor('#FFFFFF')
                .padding({ left: 12, right: 12, top: 10, bottom: 10 })
                .borderRadius(11)
                .backgroundColor('#22FFFFFF')
                .onClick(() => {
                  this.seekRelative(10000);
                })
              Text('⏭')
                .fontSize(17)
                .fontColor('#FFFFFF')
                .width(44)
                .height(44)
                .textAlign(TextAlign.Center)
                .borderRadius(13)
                .backgroundColor('#22FFFFFF')
                .margin({ left: 10 })
                .onClick(() => {
                  this.advanceTrack(true);
                })
            }
            .margin({ top: 16 })
            .alignItems(VerticalAlign.Center)

            Row() {
              Text(playModeGlyph(this.playMode) + '  ' + playModeLabel(this.playMode))
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFE2B8')
                .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                .borderRadius(11)
                .backgroundColor('#33FFC46B')
                .onClick(() => {
                  this.cyclePlayMode();
                })
              Text(this.speedRate + '×')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                .borderRadius(11)
                .backgroundColor('#22FFFFFF')
                .margin({ left: 10 })
                .onClick(() => {
                  this.cycleSpeed();
                })
              if (this.queuePositionText().length > 0) {
                Text('播放队列 ' + this.queuePositionText())
                  .fontSize(12)
                  .fontColor('#AEBDE4')
                  .margin({ left: 12 })
              }
              Blank()
              Text(this.setDesktopLyrics ? '桌面歌词：开' : '桌面歌词：关')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.setDesktopLyrics ? '#FFE2B8' : '#CFE0FF')
                .padding({ left: 12, right: 12, top: 9, bottom: 9 })
                .borderRadius(10)
                .backgroundColor(this.setDesktopLyrics ? '#33FFC46B' : '#22FFFFFF')
                .onClick(() => {
                  this.toggleDesktopLyrics();
                })
              Text('最小化')
                .fontSize(12)
                .fontColor('#CFE0FF')
                .padding({ left: 12, right: 12, top: 9, bottom: 9 })
                .borderRadius(10)
                .backgroundColor('#22FFFFFF')
                .margin({ left: 8 })
                .onClick(() => {
                  this.minimizePlayer();
                })
            }
            .width('100%')
            .margin({ top: 12 })
            .alignItems(VerticalAlign.Center)
          }
          .width('43%')
          .alignItems(HorizontalAlign.Center)

          Column() {
            Row() {
              Text('歌词')
                .fontSize(20)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
              Blank()
              Text(this.lyricsLoading ? '正在获取歌词…' : this.lyricsNote)
                .fontSize(11)
                .fontColor(MUTED)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 260 })
                .margin({ left: 12 })
            }
            .width('100%')
            .padding({ bottom: 12 })
            .alignItems(VerticalAlign.Center)

            if (this.lyricsLoading) {
              Column() {
                Text('◌')
                  .fontSize(30)
                  .fontColor('#B08CFF')
                Text('正在获取歌词…')
                  .fontSize(13)
                  .fontColor(MUTED)
                  .margin({ top: 10 })
              }
              .layoutWeight(1)
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.Center)
            } else if (this.nowLyrics.length === 0) {
              Column() {
                Text('♫')
                  .fontSize(42)
                  .fontColor('#44FFFFFF')
                Text('暂无歌词')
                  .fontSize(16)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#C7D2F0')
                  .margin({ top: 12 })
                Text(this.lyricsNote.length > 0 ? this.lyricsNote : '可在设置中配置自定义歌词 API')
                  .fontSize(12)
                  .fontColor(MUTED)
                  .margin({ top: 8 })
                  .textAlign(TextAlign.Center)
              }
              .layoutWeight(1)
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.Center)
            } else {
              List({ scroller: this.lyricScroller }) {
                ForEach(this.nowLyrics, (line: LyricLine, index: number) => {
                  ListItem() {
                    Text(line.text.length > 0 ? line.text : '♪')
                      .fontSize(index === this.lyricIndex ? 21 : 16)
                      .fontWeight(index === this.lyricIndex ? FontWeight.Bold : FontWeight.Regular)
                      .fontColor(index === this.lyricIndex ? '#FFFFFF' : '#93A0C0')
                      .lineHeight(29)
                      .textAlign(TextAlign.Center)
                      .width('100%')
                      .padding({ top: 10, bottom: 10 })
                  }
                }, (line: LyricLine, index: number) => index + ':' + line.timeMs + ':' + line.text)
              }
              .width('100%')
              .layoutWeight(1)
              .scrollBar(BarState.Off)
            }
          }
          .layoutWeight(1)
          .height('100%')
          .padding({ left: 40, right: 12, top: 8, bottom: 10 })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 52, right: 52, bottom: 36 })
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
  }
}
