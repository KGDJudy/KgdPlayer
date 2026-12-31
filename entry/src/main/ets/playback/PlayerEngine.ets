// AVPlayer wrapper: multi-attempt startup, watchdogs, header-aware MediaSource, classic URL
// mode, local fdSrc, robust XComponent surface binding, track discovery / selection, HDR
// preference and error mapping.
//
// Why multi-attempt: on KaihongOS x86_64 (API 23) video playback through AVPlayer can fail or
// stall depending on how the source is handed over:
//   - MediaSource + PlaybackStrategy with preferredHdr=true may never reach 'prepared' on
//     SDR-only / virtual displays;
//   - media.createMediaSourceWithUrl(...) + setMediaSource(...) is a pre-download API that can
//     stay pending for HLS streams, while the classic player.url path works;
//   - if the XComponent surface is not available when the player reaches 'initialized', prepare
//     was never called and the UI stayed on "正在准备播放…" forever with no error.
// Every request now tries the planned strategies in order (see PlaybackAttempts), each guarded
// by timeouts, logs every state / error with details, and only reports failure after all
// attempts are exhausted so the three-stage fallback chain in Index can take over.

import { media } from '@kit.MediaKit';
import { fileIo } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppLog } from '../core/Log';
import { AttemptSpec, SourceModes, buildPlaybackAttempts, attemptLabel } from './PlaybackAttempts';
import {
  NativePlayer, NativeCallbacks, NativeStartRequest, NativeTrack, nativePlayerAvailable, nativePlayerVersion, nativeLoadError,
  applySurfaceScaling
} from './NativePlayer';
import { MusicCachePrepare, prepareMusicCache } from '../core/MusicCacheStore';
import { eqActiveGains, eqPreamp as computeEqPreamp } from '../core/AudioEq';
import { DEFAULT_VIDEO_ASPECT, normalizeVideoAspect } from '../core/VideoAspect';
import { DEFAULT_DECODE_MODE, normalizeDecodeMode, preferSystemForRequest, skipHardwareProbe, decodeModeLabel } from '../core/DecodeMode';
import {
  DEFAULT_VIDEO_CACHE_MODE, DEFAULT_VIDEO_CACHE_LIMIT_MB, normalizeVideoCacheMode, normalizeVideoCacheLimitMB,
  planVideoCache, videoCacheModeLabel, videoCacheLimitLabel, VideoCachePlan
} from '../core/VideoCache';

export interface PlayRequest {
  url: string;
  headers: Record<string, string>;
  localUri: string;
  isAudio: boolean;
  isHls: boolean;
  // True when the URL carries its own credentials in the query string (api_key, X-Plex-Token,
  // token ...), which makes the classic AVPlayer.url mode usable as a compatibility attempt.
  queryAuth: boolean;
  startPositionMs: number;
  itemId: string;
  title: string;
  subtitle: string;
  // Persistent music cache ("音乐缓存"): when enabled, audio playback through the in-app
  // decoder writes a persistent cache file under cacheDir/music/<md5>.cache (native cacheMode 3).
  musicCacheEnabled?: boolean;
  musicCacheLimitMB?: number;
}

export class TrackInfo {
  index: number = 0;
  type: number = -1;
  title: string = '';
  language: string = '';
  codec: string = '';
  detail: string = '';
  width: number = 0;
  height: number = 0;
  hdr: string = '';
  channels: number = 0;
  selected: boolean = false;
}

export interface PlayerCallbacks {
  onStateChange: (state: string) => void;
  onProgress: (positionMs: number, durationMs: number, bufferingPercent: number) => void;
  onTracks: (tracks: TrackInfo[]) => void;
  onVideoSize: (width: number, height: number) => void;
  onError: (code: number, message: string) => void;
}

interface AttemptOutcome {
  ok: boolean;
  aborted: boolean;
  code: number;
  message: string;
}

// Error code used when the video surface never became available; Index shows it without
// starting the server-transcode fallback chain.
export const SURFACE_UNAVAILABLE_CODE: number = -2001;

const SOURCE_TIMEOUT_MS: number = 6000;
const PREPARE_TIMEOUT_MS: number = 10000;
const SURFACE_TIMEOUT_MS: number = 6000;
const TEARDOWN_TIMEOUT_MS: number = 1500;

function descStr(desc: media.MediaDescription, keys: string[]): string {
  for (let i = 0; i < keys.length; i++) {
    try {
      const v: Object = desc[keys[i]];
      if (v !== undefined && v !== null && typeof v === 'string') {
        const s: string = v as string;
        if (s.length > 0) { return s; }
      }
    } catch (e) {
      // key not present
    }
  }
  return '';
}

function descNum(desc: media.MediaDescription, keys: string[], def: number): number {
  for (let i = 0; i < keys.length; i++) {
    try {
      const v: Object = desc[keys[i]];
      if (v !== undefined && v !== null && typeof v === 'number') {
        return v as number;
      }
    } catch (e) {
      // key not present
    }
  }
  return def;
}

export function describePlayerError(code: number, message: string): string {
  if (code === 5400101) { return '内存不足，无法创建播放器'; }
  if (code === 5400102) { return '播放器当前状态不支持该操作'; }
  if (code === 5400103) { return 'I/O 错误：无法读取媒体数据（可能是地址失效、鉴权失败或流返回了非媒体内容）'; }
  if (code === 5400104) { return '网络超时：媒体加载超时'; }
  if (code === 5400105) { return '系统媒体服务异常，请重试'; }
  if (code === 5400106) { return '系统解码器不支持该媒体格式或编码'; }
  if (code === 5400107) { return '音频输出被占用或中断'; }
  if (code === 5400108) { return '音频焦点被其他应用占用'; }
  if (code === SURFACE_UNAVAILABLE_CODE) { return '视频画面组件（XComponent）未就绪，无法开始视频解码'; }
  return message.length > 0 ? message : '播放失败（错误码 ' + code + '）';
}

export function speedToMediaSpeed(rate: number): media.PlaybackSpeed {
  if (rate === 0.25) { return media.PlaybackSpeed.SPEED_FORWARD_0_25_X; }
  if (rate === 0.5) { return media.PlaybackSpeed.SPEED_FORWARD_0_50_X; }
  if (rate === 0.75) { return media.PlaybackSpeed.SPEED_FORWARD_0_75_X; }
  if (rate === 1.25) { return media.PlaybackSpeed.SPEED_FORWARD_1_25_X; }
  if (rate === 1.5) { return media.PlaybackSpeed.SPEED_FORWARD_1_50_X; }
  if (rate === 1.75) { return media.PlaybackSpeed.SPEED_FORWARD_1_75_X; }
  if (rate === 2) { return media.PlaybackSpeed.SPEED_FORWARD_2_00_X; }
  if (rate === 3) { return media.PlaybackSpeed.SPEED_FORWARD_3_00_X; }
  return media.PlaybackSpeed.SPEED_FORWARD_1_00_X;
}

export const SPEED_STEPS: number[] = [0.5, 0.75, 1, 1.25, 1.5, 2];

// One-shot gate that resolves exactly once: on success ('prepared'), on an explicit error,
// or on a timeout. Used per attempt so a stuck setMediaSource / prepare can never hang start().
class AttemptGate {
  done: boolean = false;
  ok: boolean = false;
  code: number = 0;
  message: string = '';
  promise: Promise<void> = new Promise<void>(() => {
    // Replaced in the constructor with the real resolvable promise.
  });
  private timer: number = -1;
  private resolveFn: (() => void) | null = null;

  constructor() {
    this.promise = new Promise<void>((resolve: () => void) => {
      this.resolveFn = resolve;
    });
  }

  succeed(): void {
    if (this.done) { return; }
    this.done = true;
    this.ok = true;
    this.disarm();
    if (this.resolveFn !== null) { this.resolveFn(); }
  }

  fail(code: number, message: string): void {
    if (this.done) { return; }
    this.done = true;
    this.ok = false;
    this.code = code;
    this.message = message;
    this.disarm();
    if (this.resolveFn !== null) { this.resolveFn(); }
  }

  arm(ms: number, code: number, message: string): void {
    this.disarm();
    if (this.done) { return; }
    this.timer = setTimeout(() => {
      this.timer = -1;
      this.fail(code, message);
    }, ms);
  }

  disarm(): void {
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }
}

export class PlayerEngine {
  private player: media.AVPlayer | null = null;
  private cb: PlayerCallbacks;
  private req: PlayRequest | null = null;
  private surfaceId: string = '';
  private awaitingSurface: boolean = false;
  private surfaceAttached: boolean = false;
  private prepareCalled: boolean = false;
  private rawState: string = 'idle';
  private fd: number = -1;
  private errorReported: boolean = false;
  private positionMs: number = 0;
  private durationMs: number = 0;
  private buffering: number = 0;
  private tracks: TrackInfo[] = [];
  private preferHdr: boolean = false;
  private bufferSeconds: number = 20;
  private volume: number = 1.0;
  private attempts: AttemptSpec[] = [];
  private attemptIndex: number = -1;
  private attemptLabelText: string = '';
  private gate: AttemptGate | null = null;
  // Incremented whenever a request is cancelled / replaced; pending async attempts check it.
  private runSeq: number = 0;
  private lastErrorCode: number = 0;
  private lastErrorText: string = '';
  // In-app FFmpeg software decoder session (native module). When active it replaces AVPlayer
  // for this request; AVPlayer attempts remain as the automatic fallback when native fails.
  private nativePlayer: NativePlayer | null = null;
  private usingNative: boolean = false;
  private nativeTriedFlag: boolean = false;
  private lastNativeError: string = '';
  private nativeGate: AttemptGate | null = null;
  private surfacePxW: number = 0;
  private surfacePxH: number = 0;
  private eqGains: number[] = [0, 0, 0, 0, 0];
  private eqPreampVal: number = 1.0;
  private aspectMode: string = DEFAULT_VIDEO_ASPECT;
  private decodeMode: string = DEFAULT_DECODE_MODE;
  private nativeDecoderInfo: string = '';
  private cacheMode: string = DEFAULT_VIDEO_CACHE_MODE;
  private cacheLimitMB: number = DEFAULT_VIDEO_CACHE_LIMIT_MB;
  private cacheDir: string = '';

  constructor(cb: PlayerCallbacks) {
    this.cb = cb;
  }

  configure(preferHdr: boolean, bufferSeconds: number): void {
    this.preferHdr = preferHdr;
    this.bufferSeconds = bufferSeconds < 5 ? 5 : bufferSeconds;
  }

  // Decoder-engine priority (auto | system | soft), persisted in AppSettings.decodeMode.
  configureDecodeMode(mode: string): void {
    this.decodeMode = normalizeDecodeMode(mode);
  }

  // Local video cache ("缓冲/预加载"): off | memory | disk, persisted in AppSettings.
  // Applies to the in-app decoder reading progressive HTTP direct-play streams only.
  configureCache(mode: string, limitMB: number, cacheDir: string): void {
    this.cacheMode = normalizeVideoCacheMode(mode);
    this.cacheLimitMB = normalizeVideoCacheLimitMB(limitMB);
    if (cacheDir !== undefined && cacheDir !== null && cacheDir.length > 0) {
      this.cacheDir = cacheDir;
    }
  }

  // Video aspect mode (original | fill | tile | stretch), persisted in AppSettings.videoAspect.
  // Applies to the next started session and immediately to the running one.
  configureAspect(mode: string): void {
    this.setAspectMode(mode);
  }

  setAspectMode(mode: string): void {
    const next: string = normalizeVideoAspect(mode);
    if (this.aspectMode === next) {
      // Still re-apply to the running session: a restart may have happened.
    }
    this.aspectMode = next;
    const np: NativePlayer | null = this.nativePlayer;
    if (np !== null) {
      np.applyAspect(next);
    }
    // System AVPlayer path: best-effort Surface scaling mode (the in-app renderer handles it itself).
    if (this.player !== null && this.surfaceId.length > 0) {
      applySurfaceScaling(this.surfaceId, next);
    }
  }

  getAspectMode(): string {
    return this.aspectMode;
  }

  // Decoder description of the active session, e.g. "NVDEC 硬解 h264 · h264 + NVDEC/CUDA",
  // "AVCodec 硬解 H.264 · OMX.xxx" or
  // "FFmpeg 软解 h264". Returns an empty string when not using the in-app engine.
  getDecoderInfo(): string {
    if (!this.usingNative) { return ''; }
    const np: NativePlayer | null = this.nativePlayer;
    if (np !== null) {
      const info: string = np.getDecoderInfo();
      if (info.length > 0) {
        this.nativeDecoderInfo = info;
      }
    }
    return this.nativeDecoderInfo;
  }

  isHardwareVideo(): boolean {
    if (!this.usingNative) { return false; }
    const info: string = this.getDecoderInfo();
    // Software decode descriptions include "硬解未生效：..." so only match the leading decoder
    // kind (NVDEC / AVCodec hardware) instead of any occurrence of "硬解".
    return info.indexOf('NVDEC 硬解') === 0 || info.indexOf('AVCodec 硬解') === 0;
  }

  // Music EQ (5-band peaking) applied by the in-app FFmpeg audio pipeline. Takes effect
  // immediately on a running native session and on every session started afterwards.
  configureEq(enabled: boolean, presetId: string, custom: number[]): void {
    const gains: number[] = eqActiveGains(enabled, presetId, custom);
    this.eqGains = gains;
    this.eqPreampVal = computeEqPreamp(gains);
    const np: NativePlayer | null = this.nativePlayer;
    if (np !== null) {
      np.applyEq(this.eqGains, this.eqPreampVal);
    }
  }

  usingNativeEngine(): boolean {
    return this.usingNative;
  }

  wasNativeTried(): boolean {
    return this.nativeTriedFlag;
  }

  getNativeError(): string {
    return this.lastNativeError;
  }

  getEngineInfo(): string {
    if (this.usingNative) {
      const dec: string = this.getDecoderInfo();
      const ver: string = nativePlayerVersion();
      return '应用内解码（' + (dec.length > 0 ? dec : '解码器信息待获取') +
        (ver.length > 0 ? ' · ' + ver : '') + '）';
    }
    if (!nativePlayerAvailable()) {
      const le: string = nativeLoadError();
      return '系统 AVPlayer（应用内解码模块不可用' + (le.length > 0 ? '：' + le : '') + '）';
    }
    return '系统 AVPlayer';
  }

  getState(): string {
    return this.rawState;
  }

  getPositionMs(): number {
    return this.positionMs;
  }

  getDurationMs(): number {
    return this.durationMs;
  }

  getTracks(): TrackInfo[] {
    return this.tracks;
  }

  // Human-readable description of the current / last startup attempt (for the debug panel).
  getAttemptInfo(): string {
    if (this.nativePlayer !== null && this.usingNative) {
      const dec: string = this.getDecoderInfo();
      return '应用内解码 · ' + (dec.length > 0 ? dec : '本机硬解优先（NVDEC / AVCodec）/ FFmpeg 软解回退');
    }
    if (this.attempts.length === 0 || this.attemptIndex < 0) { return '—'; }
    return (this.attemptIndex + 1) + '/' + this.attempts.length + ' ' + this.attemptLabelText;
  }

  getSurfaceInfo(): string {
    const r: PlayRequest | null = this.req;
    if ((r === null || r.isAudio) && (!this.usingNative || this.surfaceId.length === 0)) { return '—'; }
    if (this.surfaceId.length === 0) { return '未取得 Surface ID'; }
    if (this.nativePlayer !== null && this.usingNative) {
      const stats: string = this.nativePlayer.getRenderStats();
      return (this.isHardwareVideo() ? (this.getDecoderInfo().indexOf('NVDEC') >= 0 ? 'NVDEC 硬解（CUDA 解码后 RGBA 上屏）' : 'AVCodec 硬解 Surface 输出') : '应用内 FFmpeg 软解 RGBA 输出') +
        (stats.length > 0 ? '（' + stats + '）' : '');
    }
    if (this.surfaceAttached) { return '已绑定'; }
    return this.awaitingSurface ? '等待绑定' : '已取得，待绑定';
  }

  getLastErrorInfo(): string {
    if (this.lastErrorText.length === 0) { return '—'; }
    return '[' + this.lastErrorCode + '] ' + this.lastErrorText;
  }

  setSurface(surfaceId: string): void {
    this.surfaceId = surfaceId;
  }

  clearSurface(): void {
    this.surfaceId = '';
    this.surfaceAttached = false;
    this.awaitingSurface = false;
    const np: NativePlayer | null = this.nativePlayer;
    if (np !== null) { np.clearSurface(); }
  }

  // Called by the XComponent onLoad callback once the surface exists. Works even when the
  // player is already waiting in 'initialized', and when the surface arrives late.
  // wPx / hPx are the XComponent pixel size (0 = let the native renderer use the video size).
  attachSurface(surfaceId: string, wPx: number = 0, hPx: number = 0): void {
    if (surfaceId.length === 0) {
      AppLog.warn('Playback', 'XComponent 返回空的 Surface ID，无法绑定视频画面');
      return;
    }
    this.surfaceId = surfaceId;
    if (wPx > 0 && hPx > 0) {
      this.surfacePxW = wPx;
      this.surfacePxH = hPx;
    }
    const np: NativePlayer | null = this.nativePlayer;
    if (np !== null) {
      np.attachSurface(surfaceId, this.surfacePxW, this.surfacePxH);
    }
    const p: media.AVPlayer | null = this.player;
    const r: PlayRequest | null = this.req;
    if (p === null || r === null) { return; }
    if (r.isAudio) { return; }
    if (this.rawState === 'initialized' && !this.prepareCalled && this.gate !== null && !this.gate.done) {
      AppLog.info('Playback', '收到 XComponent Surface，绑定视频画面并准备解码');
      this.applySurfaceAndPrepare(p);
    } else {
      AppLog.info('Playback', '已记录 XComponent Surface（播放器状态 ' + this.rawState + '）');
    }
  }

  private applySurfaceAndPrepare(p: media.AVPlayer): void {
    if (this.prepareCalled || this.gate === null || this.gate.done) { return; }
    let surfaceOk: boolean = true;
    try {
      p.surfaceId = this.surfaceId;
    } catch (e) {
      surfaceOk = false;
      const be: BusinessError = e as BusinessError;
      AppLog.warn('Playback', '设置 surfaceId 失败：' + (be.message === undefined ? '' : be.message) +
        '（' + (be.code === undefined ? 0 : be.code) + '），继续尝试 prepare');
    }
    this.prepareCalled = true;
    this.awaitingSurface = false;
    this.surfaceAttached = surfaceOk;
    this.gate.arm(PREPARE_TIMEOUT_MS, 5400104, 'prepare 超时（' + (PREPARE_TIMEOUT_MS / 1000) + ' 秒内未进入 prepared）');
    AppLog.info('Playback', '视频画面已绑定（surface ' + (surfaceOk ? '已设置' : '设置失败') + '），开始 prepare');
    const prep: Promise<void> = p.prepare();
    prep.catch((err: BusinessError) => {
      this.handlePlayError(p, err);
    });
  }

  private beginPrepare(p: media.AVPlayer): void {
    if (this.prepareCalled || this.gate === null || this.gate.done) { return; }
    this.prepareCalled = true;
    this.gate.arm(PREPARE_TIMEOUT_MS, 5400104, 'prepare 超时（' + (PREPARE_TIMEOUT_MS / 1000) + ' 秒内未进入 prepared）');
    AppLog.info('Playback', '开始 prepare（音频/无需画面）');
    const prep: Promise<void> = p.prepare();
    prep.catch((err: BusinessError) => {
      this.handlePlayError(p, err);
    });
  }

  private handleState(p: media.AVPlayer, state: string): void {
    if (this.player !== p) { return; }
    this.rawState = state;
    const r: PlayRequest | null = this.req;
    AppLog.debug('Playback', '状态变化：' + state + '（尝试 ' + this.getAttemptInfo() + '）');
    if (state === 'initialized') {
      const g: AttemptGate | null = this.gate;
      if (g === null || g.done) { return; }
      if (r !== null && !r.isAudio) {
        if (this.surfaceId.length > 0) {
          this.applySurfaceAndPrepare(p);
        } else {
          this.awaitingSurface = true;
          AppLog.warn('Playback', '播放器已初始化但视频画面 Surface 尚未就绪，等待 XComponent 回调');
          g.arm(SURFACE_TIMEOUT_MS, SURFACE_UNAVAILABLE_CODE,
            '视频画面组件（XComponent）未就绪，无法开始视频解码');
        }
      } else {
        this.beginPrepare(p);
      }
    } else if (state === 'prepared') {
      const g: AttemptGate | null = this.gate;
      if (g !== null && !g.done) {
        g.succeed();
      }
      // Best-effort: ask the Surface window to scale AVPlayer frames with the chosen aspect
      // mode (same mapping as the in-app renderer / hardware decoder path).
      if (r !== null && !r.isAudio && this.surfaceId.length > 0) {
        applySurfaceScaling(this.surfaceId, this.aspectMode);
      }
      this.cb.onStateChange('ready');
      AppLog.info('Playback', 'AVPlayer 已就绪：' + this.getAttemptInfo());
      this.loadTracks(p);
      if (r !== null && r.startPositionMs > 1500) {
        try {
          p.seek(r.startPositionMs, media.SeekMode.SEEK_CLOSEST);
        } catch (e) {
          // ignore seek failure, start from the beginning
        }
      }
      const playPromise: Promise<void> = p.play();
      playPromise.catch((err: BusinessError) => {
        this.handlePlayError(p, err);
      });
    } else if (state === 'playing') {
      this.cb.onStateChange('playing');
    } else if (state === 'paused') {
      this.cb.onStateChange('paused');
    } else if (state === 'completed') {
      this.cb.onStateChange('completed');
    } else if (state === 'stopped') {
      this.cb.onStateChange('stopped');
    } else if (state === 'error') {
      const g: AttemptGate | null = this.gate;
      if (g !== null && !g.done) {
        AppLog.warn('Playback', '播放器进入 error 状态（等待错误详情）');
        g.fail(5400105, '播放器进入 error 状态（未收到错误详情）');
      } else {
        this.cb.onStateChange('error');
      }
    }
  }

  private handlePlayError(p: media.AVPlayer, err: BusinessError): void {
    if (this.player !== p) { return; }
    const code: number = err === undefined || err === null || err.code === undefined ? 5400105 : err.code;
    const msg: string = err === undefined || err === null || err.message === undefined ? '' : err.message;
    this.failOrReport(code, msg);
  }

  private failOrReport(code: number, message: string): void {
    const g: AttemptGate | null = this.gate;
    if (g !== null && !g.done) {
      AppLog.warn('Playback', '尝试失败：' + this.getAttemptInfo() + ' · code=' + code + ' message=' + message);
      g.fail(code, message);
      return;
    }
    this.reportFinalError(code, message);
  }

  private reportFinalError(code: number, message: string): void {
    if (this.errorReported) { return; }
    this.errorReported = true;
    const safeCode: number = code === undefined ? 0 : code;
    const msg: string = message === undefined ? '' : message;
    let described: string = describePlayerError(safeCode, msg);
    if (this.nativeTriedFlag && this.lastNativeError.length > 0 && (safeCode !== 0 || msg.length > 0)) {
      described = '应用内 FFmpeg 软解失败（' + this.lastNativeError + '）；系统 AVPlayer 回退也失败：' + described;
    }
    this.lastErrorCode = safeCode;
    this.lastErrorText = described;
    AppLog.error('Playback', '播放器最终失败：code=' + safeCode + ' 描述=' + described +
      ' · 尝试 ' + this.getAttemptInfo() + ' · surface=' + this.getSurfaceInfo());
    this.cb.onError(safeCode, described);
  }

  private bindPlayer(p: media.AVPlayer): void {
    p.on('stateChange', (state: string) => {
      this.handleState(p, state);
    });
    p.on('error', (err: BusinessError) => {
      if (this.player !== p) { return; }
      const code: number = err === undefined || err === null || err.code === undefined ? 5400105 : err.code;
      const msg: string = err === undefined || err === null || err.message === undefined ? '' : err.message;
      AppLog.error('Playback', 'AVPlayer 错误事件：code=' + code + ' message=' + msg + ' · 尝试 ' + this.getAttemptInfo());
      this.failOrReport(code, msg);
    });
    p.on('timeUpdate', (time: number) => {
      if (this.player !== p) { return; }
      this.positionMs = time;
      if (time > this.durationMs && this.durationMs > 0) {
        this.durationMs = time;
      }
      this.cb.onProgress(this.positionMs, this.durationMs, this.buffering);
    });
    p.on('durationUpdate', (duration: number) => {
      if (this.player !== p) { return; }
      if (duration > 0) {
        this.durationMs = duration;
        this.cb.onProgress(this.positionMs, this.durationMs, this.buffering);
      }
    });
    p.on('seekDone', (time: number) => {
      if (this.player !== p) { return; }
      this.positionMs = time;
      this.cb.onProgress(this.positionMs, this.durationMs, this.buffering);
    });
    p.on('bufferingUpdate', (infoType: media.BufferingInfoType, value: number) => {
      if (this.player !== p) { return; }
      if (infoType === media.BufferingInfoType.BUFFERING_PERCENT) {
        this.buffering = value;
        this.cb.onProgress(this.positionMs, this.durationMs, this.buffering);
      } else if (infoType === media.BufferingInfoType.BUFFERING_START) {
        this.buffering = 1;
        this.cb.onProgress(this.positionMs, this.durationMs, this.buffering);
      } else if (infoType === media.BufferingInfoType.BUFFERING_END) {
        this.buffering = 100;
        this.cb.onProgress(this.positionMs, this.durationMs, this.buffering);
      }
    });
    p.on('videoSizeChange', (width: number, height: number) => {
      if (this.player !== p) { return; }
      this.cb.onVideoSize(width, height);
    });
    p.on('subtitleUpdate', (info: media.SubtitleInfo) => {
      // Embedded text subtitles are rendered on the Surface by the system player.
    });
  }

  private async loadTracks(p: media.AVPlayer): Promise<void> {
    try {
      const descs: media.MediaDescription[] = await p.getTrackDescription();
      if (this.player !== p) { return; }
      const out: TrackInfo[] = [];
      let currentAudio: number = -1;
      let currentSub: number = -1;
      let currentVideo: number = -1;
      try {
        currentAudio = await p.getCurrentTrack(media.MediaType.MEDIA_TYPE_AUD);
      } catch (e) {
        currentAudio = -1;
      }
      try {
        currentSub = await p.getCurrentTrack(media.MediaType.MEDIA_TYPE_SUBTITLE);
      } catch (e) {
        currentSub = -1;
      }
      try {
        currentVideo = await p.getCurrentTrack(media.MediaType.MEDIA_TYPE_VID);
      } catch (e) {
        currentVideo = -1;
      }
      let audioCount: number = 0;
      let subCount: number = 0;
      for (let i = 0; i < descs.length; i++) {
        const d: media.MediaDescription = descs[i];
        // MediaDescription keys are the snake_case MediaDescriptionKey constants.
        const index: number = descNum(d, ['track_index', 'trackId', 'index'], i);
        const type: number = descNum(d, ['track_type', 'trackType', 'type'], -1);
        const codec: string = descStr(d, ['codec_mime', 'mime_type', 'codec', 'mime']);
        const lang: string = descStr(d, ['language', 'lang']);
        const text: string = descStr(d, ['track_name', 'description', 'title']);
        const width: number = descNum(d, ['width', 'original_width', 'videoWidth'], 0);
        const height: number = descNum(d, ['height', 'original_height', 'videoHeight'], 0);
        const hdr: string = descStr(d, ['hdr_type', 'hdrType']);
        const channels: number = descNum(d, ['channel_count', 'channels'], 0);
        const t: TrackInfo = new TrackInfo();
        t.index = index;
        t.type = type;
        t.codec = codec.toUpperCase();
        t.language = lang;
        t.width = width;
        t.height = height;
        t.hdr = hdr.toUpperCase();
        t.channels = channels;
        let selected: boolean = false;
        if (type === media.MediaType.MEDIA_TYPE_AUD) {
          audioCount++;
          selected = currentAudio >= 0 ? index === currentAudio : audioCount === 1;
          t.title = text.length > 0 ? text : (lang.length > 0 ? lang : '音轨 ' + audioCount);
          t.detail = '音轨 ' + audioCount + (channels > 0 ? ' · ' + channels + ' 声道' : '');
        } else if (type === media.MediaType.MEDIA_TYPE_SUBTITLE) {
          subCount++;
          selected = currentSub >= 0 ? index === currentSub : false;
          t.title = text.length > 0 ? text : (lang.length > 0 ? lang : '字幕 ' + subCount);
          t.detail = '字幕 ' + subCount;
        } else if (type === media.MediaType.MEDIA_TYPE_VID) {
          selected = currentVideo >= 0 ? index === currentVideo : true;
          t.title = text.length > 0 ? text : '视频轨';
          t.detail = (width > 0 && height > 0 ? width + '×' + height : '') + (hdr.length > 0 ? ' · ' + hdr.toUpperCase() : '');
        } else {
          t.title = '未知轨道';
        }
        t.selected = selected;
        out.push(t);
      }
      this.tracks = out;
      this.cb.onTracks(out);
    } catch (e) {
      // Track discovery is optional.
    }
  }

  // Tries one planned source setup strategy. Resolves ok=true once AVPlayer reaches 'prepared',
  // or ok=false with the explicit error / watchdog timeout. Never resolves after abort.
  private async runAttempt(req: PlayRequest, spec: AttemptSpec, run: number, index: number,
    total: number): Promise<AttemptOutcome> {
    const outcome: AttemptOutcome = { ok: false, aborted: false, code: 0, message: '' };
    let p: media.AVPlayer;
    try {
      p = await media.createAVPlayer();
    } catch (e) {
      const be: BusinessError = e as BusinessError;
      outcome.code = be.code === undefined ? 5400101 : be.code;
      outcome.message = be.message === undefined ? '创建播放器失败' : be.message;
      return outcome;
    }
    if (run !== this.runSeq) {
      outcome.aborted = true;
      try {
        await p.release();
      } catch (e) {
        // ignore
      }
      return outcome;
    }
    this.player = p;
    this.rawState = 'idle';
    this.prepareCalled = false;
    this.awaitingSurface = false;
    this.surfaceAttached = false;
    this.attemptIndex = index;
    this.attemptLabelText = attemptLabel(spec);
    const gate: AttemptGate = new AttemptGate();
    this.gate = gate;
    this.bindPlayer(p);
    AppLog.info('Playback', '解码尝试 ' + (index + 1) + '/' + total + '：' + this.attemptLabelText +
      ' · 本地=' + (req.localUri.length > 0) + ' 音频=' + req.isAudio + ' HLS=' + req.isHls +
      ' URL自带鉴权=' + req.queryAuth);
    try {
      if (spec.mode === SourceModes.FD) {
        const file: fileIo.File = fileIo.openSync(req.localUri, fileIo.OpenMode.READ_ONLY);
        this.fd = file.fd;
        const stat: fileIo.Stat = fileIo.statSync(this.fd);
        const src: media.AVFileDescriptor = { fd: this.fd, offset: 0, length: stat.size };
        gate.arm(SOURCE_TIMEOUT_MS, 5400104, '设置本地文件描述符超时');
        p.fdSrc = src;
      } else if (spec.mode === SourceModes.URL) {
        // Classic URL assignment: no MediaSource pre-download, no custom headers, relies on
        // credentials embedded in the URL query string.
        gate.arm(SOURCE_TIMEOUT_MS, 5400104, '设置播放地址超时（' + SOURCE_TIMEOUT_MS + ' ms 内未初始化）');
        p.url = req.url;
      } else {
        const ms: media.MediaSource = media.createMediaSourceWithUrl(req.url, req.headers);
        const lowerUrl: string = req.url.toLowerCase();
        if (req.isHls || lowerUrl.indexOf('.m3u8') >= 0) {
          try {
            ms.setMimeType(media.AVMimeTypes.APPLICATION_M3U8);
          } catch (e) {
            // Some system versions detect HLS from the URL extension alone.
          }
        }
        const strategy: media.PlaybackStrategy = {
          preferredBufferDuration: this.bufferSeconds,
          preferredHdr: spec.hdr
        };
        gate.arm(SOURCE_TIMEOUT_MS, 5400104, 'setMediaSource 超时（' + SOURCE_TIMEOUT_MS + ' ms 未返回）');
        try {
          // setMediaSource is a pre-download API that can stay pending forever on some streams;
          // race it against the gate so a hung call falls through to the next attempt.
          await Promise.race([p.setMediaSource(ms, strategy), gate.promise]);
        } catch (e) {
          const be: BusinessError = e as BusinessError;
          gate.fail(be.code === undefined ? 5400103 : be.code,
            be.message === undefined ? 'setMediaSource 失败' : be.message);
        }
      }
    } catch (e) {
      const be: BusinessError = e as BusinessError;
      gate.fail(be.code === undefined ? 5400103 : be.code,
        be.message === undefined ? '设置播放源失败' : be.message);
    }
    if (!gate.done) {
      await gate.promise;
    }
    if (run !== this.runSeq) {
      outcome.aborted = true;
      return outcome;
    }
    if (gate.ok) {
      outcome.ok = true;
      return outcome;
    }
    outcome.code = gate.code;
    outcome.message = gate.message;
    return outcome;
  }

  // In-app FFmpeg software decode session. Succeeds when native decode reaches PLAYING
  // (or completes); fails with the explicit native error / timeout so start() can fall
  // through to the system AVPlayer attempts. Runtime errors after success are reported
  // through failOrReport -> onError (server transcode fallback chain).
  private async runNativeAttempt(req: PlayRequest, run: number): Promise<AttemptOutcome> {
    const outcome: AttemptOutcome = { ok: false, aborted: false, code: 0, message: '' };
    const gate: AttemptGate = new AttemptGate();
    this.nativeGate = gate;
    const np: NativePlayer = new NativePlayer({
      onState: (state: string): void => {
        if (this.nativePlayer !== np) { return; }
        if ((state === 'playing' || state === 'completed') && !gate.done) {
          this.nativeDecoderInfo = np.getDecoderInfo();
          // A native session can report PLAYING while zero frames reach the XComponent
          // Surface. Wait briefly for the first rendered frame; otherwise fail this attempt
          // so the system AVPlayer path gets a chance instead of leaving a black screen.
          const stats: string = np.getRenderStats();
          const noFrame: boolean = req.isAudio === false && stats.indexOf('framesRendered=0') >= 0;
          if (noFrame && state === 'playing') {
            // Poll for the first rendered frame every 120 ms and succeed as soon as it lands.
            // The previous implementation waited a fixed 16 s before checking, which made the
            // UI report "接管播放" ~15 s late and even tripped the 28 s startup gate while
            // frames were already on screen.
            const waitStart: number = Date.now();
            let frameTimer: number = -1;
            frameTimer = setInterval(() => {
              if (gate.done || this.nativePlayer !== np) {
                clearInterval(frameTimer);
                return;
              }
              const later: string = np.getRenderStats();
              if (later.length === 0 || later.indexOf('framesRendered=0') < 0) {
                clearInterval(frameTimer);
                AppLog.info('Playback', '应用内解码首帧已上屏：' + later);
                gate.succeed();
                this.usingNative = true;
              } else if (Date.now() - waitStart >= 16000) {
                clearInterval(frameTimer);
                AppLog.warn('Playback', '应用内解码已启动但 16 秒内未渲染视频画面，改用系统 AVPlayer：' + later);
                gate.fail(5400105, '应用内解码 16 秒内未渲染视频画面（' + later + '）');
              }
            }, 120);
          } else {
            gate.succeed();
            this.usingNative = true;
          }
        }
        if (this.nativePlayer !== np) { return; }
        this.rawState = state;
        this.cb.onStateChange(state);
      },
      onProgress: (positionMs: number, durationMs: number, buffering: number): void => {
        if (this.nativePlayer !== np) { return; }
        this.positionMs = positionMs;
        if (durationMs > 0) { this.durationMs = durationMs; }
        this.buffering = buffering;
        this.cb.onProgress(this.positionMs, this.durationMs, buffering);
      },
      onVideoSize: (width: number, height: number): void => {
        if (this.nativePlayer !== np) { return; }
        this.cb.onVideoSize(width, height);
      },
      onTracks: (list: NativeTrack[]): void => {
        if (this.nativePlayer !== np) { return; }
        this.tracks = this.tracksFromNative(list);
        this.cb.onTracks(this.tracks);
      },
      onError: (code: number, message: string): void => {
        if (this.nativePlayer !== np) { return; }
        AppLog.error('Playback', '应用内解码错误：code=' + code + ' message=' + message +
          ' · 已开始播放=' + this.usingNative);
        if (!gate.done) {
          gate.fail(code, message);
          return;
        }
        if (this.usingNative || this.rawState === 'playing' || this.rawState === 'paused') {
          this.usingNative = false;
          this.rawState = 'error';
          this.failOrReport(code, message);
        }
      }
    });
    this.nativePlayer = np;
    this.usingNative = false;
    this.rawState = 'preparing';
    this.errorReported = false;
    this.tracks = [];
    this.attemptIndex = -1;
    const disableHw: boolean = skipHardwareProbe(this.decodeMode);
    this.attemptLabelText = '应用内解码（' + (disableHw ? 'FFmpeg 软解优先，跳过 NVDEC 与系统硬解' : '本机硬解优先（NVDEC / AVCodec），FFmpeg 软解回退') + '）';
    AppLog.info('Playback', '解码尝试 1/' + (this.attempts.length + 1) +
      '：应用内解码（' + (disableHw ? '按设置跳过 NVDEC 与系统硬解，直接用 FFmpeg 软解' : '按本机能力自动选硬解（NVDEC / 系统 AVCodec），不支持或失败时 FFmpeg 软解，不依赖系统 AVPlayer') +
      '）· 本地=' + (req.localUri.length > 0) + ' 音频=' + req.isAudio + ' 画面比例=' + this.aspectMode);
    const cachePlan: VideoCachePlan = planVideoCache(this.cacheMode, this.cacheLimitMB, req.url, req.isHls,
      req.localUri.length > 0);
    AppLog.info('Playback', '视频缓存：' + videoCacheModeLabel(this.cacheMode) +
      (cachePlan.enabled ? '（上限 ' + videoCacheLimitLabel(cachePlan.limitMB) + '）' : '（本次不启用：' + cachePlan.reason + '）'));
    let nativeMode: number = cachePlan.enabled ? cachePlan.nativeMode : 0;
    let cacheFile: string = '';
    if (req.isAudio && req.musicCacheEnabled === true && req.localUri.length === 0) {
      // Music cache is independent from the video buffer setting: a persistent write-through
      // file under cacheDir/music (mode 3), bounded by the user configured music cache limit.
      try {
        const prep: MusicCachePrepare = prepareMusicCache(this.cacheDir, true,
          req.musicCacheLimitMB === undefined ? 1024 : req.musicCacheLimitMB, req.url, true, false, req.isHls);
        if (prep.enabled && prep.cacheFile.length > 0) {
          nativeMode = 3;
          cacheFile = prep.cacheFile;
          AppLog.info('Playback', '音乐缓存：' + (prep.cacheExisted ? '命中已有缓存' : '写入新缓存') +
            '（' + prep.cacheFile + '，已用 ' + Math.round(prep.usedBytes / 1048576) + ' MB / 上限 ' +
            prep.limitMB + ' MB' + (prep.evictedCount > 0 ? '，已清理最早缓存 ' + prep.evictedCount + ' 个 / ' +
            Math.round(prep.evictedBytes / 1048576) + ' MB' : '') + '）');
        } else if (!prep.enabled) {
          AppLog.info('Playback', '音乐缓存未启用：' + prep.reason);
        }
      } catch (e) {
        nativeMode = cachePlan.enabled ? cachePlan.nativeMode : 0;
        AppLog.warn('Playback', '音乐缓存准备失败，按普通缓存播放');
      }
    }
    const startReq: NativeStartRequest = {
      url: req.url,
      headers: req.headers,
      localUri: req.localUri,
      isAudio: req.isAudio,
      startPositionMs: req.startPositionMs,
      aspect: this.aspectMode,
      disableHw: disableHw,
      cacheMode: nativeMode,
      cacheDir: this.cacheDir,
      cacheLimitMB: req.isAudio ? (req.musicCacheLimitMB === undefined ? cachePlan.limitMB : req.musicCacheLimitMB) : cachePlan.limitMB,
      cacheFile: cacheFile
    };
    // Re-apply the surface that XComponent already reported (surfaceId is cached on the
    // engine across playback sessions). Needed whenever playback restarts on the same
    // XComponent — e.g. switching direct play -> server transcode (HLS): the UI dedupes
    // onSurfaceCreated by surface id, so the new native session would otherwise never
    // receive the surface and time out with "未取得视频画面 Surface".
    if (this.surfaceId.length > 0) {
      np.attachSurface(this.surfaceId, this.surfacePxW, this.surfacePxH);
    }
    let started: boolean = false;
    try {
      started = np.start(startReq);
    } catch (e) {
      const err: Error = e as Error;
      outcome.code = 5400105;
      outcome.message = '启动应用内解码异常：' + (err === undefined || err.message === undefined ? '未知错误' : err.message);
      started = false;
    }
    if (!started) {
      if (outcome.code === 0) {
        outcome.code = np.getLastErrorCode();
        outcome.message = np.getLastErrorText();
      }
      try { np.teardown(); } catch (e) { /* ignore */ }
      if (this.nativePlayer === np) { this.nativePlayer = null; }
      if (this.nativeGate === gate) { this.nativeGate = null; }
      this.usingNative = false;
      this.rawState = 'idle';
      return outcome;
    }
    gate.arm(28000, 5400104, '应用内解码启动超时（28 秒内未开始播放）');
    await gate.promise;
    gate.disarm();
    if (this.nativeGate === gate) { this.nativeGate = null; }
    if (run !== this.runSeq) {
      outcome.aborted = true;
      return outcome;
    }
    if (gate.ok) {
      outcome.ok = true;
      return outcome;
    }
    outcome.code = gate.code;
    outcome.message = gate.message;
    if (this.nativePlayer === np) {
      try { np.teardown(); } catch (e) { /* ignore */ }
      this.nativePlayer = null;
    }
    this.usingNative = false;
    this.rawState = 'idle';
    return outcome;
  }

  async start(req: PlayRequest): Promise<void> {
    await this.releasePlayer();
    const run: number = this.runSeq;
    this.req = req;
    this.positionMs = req.startPositionMs > 0 ? req.startPositionMs : 0;
    this.durationMs = 0;
    this.buffering = 0;
    this.tracks = [];
    this.awaitingSurface = false;
    this.surfaceAttached = false;
    this.prepareCalled = false;
    this.errorReported = false;
    this.lastErrorCode = 0;
    this.lastErrorText = '';
    this.attemptIndex = -1;
    this.attemptLabelText = '';
    this.nativeTriedFlag = false;
    this.usingNative = false;
    this.lastNativeError = '';
    this.nativeDecoderInfo = '';
    const isLocal: boolean = req.localUri.length > 0;
    this.attempts = buildPlaybackAttempts(isLocal, req.isAudio, req.isHls, req.queryAuth, this.preferHdr);
    const total: number = this.attempts.length;
    this.cb.onStateChange('preparing');
    const nativeOk: boolean = nativePlayerAvailable();
    const sysFirst: boolean = preferSystemForRequest(this.decodeMode, req.isHls);
    AppLog.info('Playback', '开始播放：' + req.title + ' · 解码器选择=' + decodeModeLabel(this.decodeMode) +
      ' · 服务端转码=' + req.isHls +
      '（' + (sysFirst ? '系统 AVPlayer 优先（按设置），失败后应用内解码兜底' :
        '优先应用内解码（本机硬解优先：NVDEC / 系统 AVCodec，' + (nativeOk ? '模块 ' + nativePlayerVersion() : '模块不可用') +
        '；硬解不可用时 FFmpeg 软解），随后 ' + total + ' 种系统 AVPlayer 尝试') +
      '，HDR 偏好=' + this.preferHdr + '，画面比例=' + this.aspectMode + '）');
    let lastCode: number = 0;
    let lastMsg: string = '';
    let systemDone: boolean = false;
    if (sysFirst) {
      systemDone = true;
      const sysOutcome: AttemptOutcome | null = await this.trySystemAttempts(req, run, 0);
      if (run !== this.runSeq || sysOutcome === null) { return; }
      if (sysOutcome.ok) { return; }
      lastCode = sysOutcome.code;
      lastMsg = sysOutcome.message;
    }
    if (nativeOk) {
      this.nativeTriedFlag = true;
      const nativeOutcome: AttemptOutcome = await this.runNativeAttempt(req, run);
      if (run !== this.runSeq || nativeOutcome.aborted) { return; }
      if (nativeOutcome.ok) {
        AppLog.info('Playback', '应用内解码已接管播放：' + this.getAttemptInfo() + ' · surface=' + this.getSurfaceInfo() +
          ' · 画面比例=' + this.aspectMode);
        return;
      }
      lastCode = nativeOutcome.code;
      lastMsg = nativeOutcome.message;
      this.lastNativeError = '[' + lastCode + '] ' + lastMsg;
      AppLog.warn('Playback', '应用内解码失败：code=' + lastCode + ' message=' + lastMsg +
        '；回退到系统 AVPlayer 解码尝试');
      await this.teardownPlayer();
      if (run !== this.runSeq) { return; }
    } else {
      const le: string = nativeLoadError();
      this.lastNativeError = '应用内解码模块不可用' + (le.length > 0 ? '：' + le : '');
      AppLog.warn('Playback', this.lastNativeError + '；直接使用系统 AVPlayer 解码尝试');
    }
    if (!systemDone) {
      systemDone = true;
      const sysOutcome: AttemptOutcome | null = await this.trySystemAttempts(req, run, 1);
      if (run !== this.runSeq || sysOutcome === null) { return; }
      if (sysOutcome.ok) { return; }
      lastCode = sysOutcome.code;
      lastMsg = sysOutcome.message;
    }
    if (run !== this.runSeq) { return; }
    this.reportFinalError(lastCode, lastMsg);
  }

  // Runs the system AVPlayer attempt chain described in PlaybackAttempts. Returns null when the
  // request was cancelled/superseded; otherwise returns the final failed outcome.
  private async trySystemAttempts(req: PlayRequest, run: number, offset: number): Promise<AttemptOutcome | null> {
    const total: number = this.attempts.length;
    let lastCode: number = 0;
    let lastMsg: string = '';
    for (let i = 0; i < total; i++) {
      if (run !== this.runSeq) { return null; }
      const spec: AttemptSpec = this.attempts[i];
      const outcome: AttemptOutcome = await this.runAttempt(req, spec, run, i + offset, total + offset);
      if (run !== this.runSeq || outcome.aborted) { return null; }
      if (outcome.ok) {
        AppLog.info('Playback', '解码尝试成功：' + this.getAttemptInfo() + ' · surface=' + this.getSurfaceInfo());
        return { ok: true, aborted: false, code: 0, message: '' };
      }
      lastCode = outcome.code;
      lastMsg = outcome.message;
      this.lastErrorCode = lastCode;
      this.lastErrorText = outcome.message.length > 0 ? outcome.message : describePlayerError(lastCode, '');
      await this.teardownPlayer();
      if (run !== this.runSeq) { return null; }
      AppLog.warn('Playback', '解码尝试失败：' + (i + offset + 1) + '/' + (total + offset) + ' ' + attemptLabel(spec) +
        ' · code=' + lastCode + ' message=' + lastMsg +
        (i + 1 < total ? '；继续下一次尝试' : '；所有尝试均失败'));
      if (lastCode === 5400106) {
        AppLog.warn('Playback', '错误码 5400106（系统解码器不支持该格式/编码），跳过剩余兼容尝试，直接进入回退链');
        break;
      }
      if (lastCode === SURFACE_UNAVAILABLE_CODE) {
        AppLog.warn('Playback', '视频画面 Surface 不可用，跳过剩余源尝试');
        break;
      }
    }
    return { ok: false, aborted: false, code: lastCode, message: lastMsg };
  }

  private settle(work: Promise<void>, ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      let done: boolean = false;
      const timer: number = setTimeout(() => {
        if (!done) {
          done = true;
          resolve();
        }
      }, ms);
      const finish: () => void = (): void => {
        if (!done) {
          done = true;
          clearTimeout(timer);
          resolve();
        }
      };
      work.then(() => {
        finish();
      }).catch(() => {
        finish();
      });
    });
  }

  private async teardownPlayer(): Promise<void> {
    const ng: AttemptGate | null = this.nativeGate;
    this.nativeGate = null;
    if (ng !== null && !ng.done) {
      ng.fail(0, '已取消');
    }
    const np: NativePlayer | null = this.nativePlayer;
    this.nativePlayer = null;
    this.usingNative = false;
    this.nativeDecoderInfo = '';
    if (np !== null) {
      try {
        np.teardown();
      } catch (e) {
        // ignore
      }
    }
    const p: media.AVPlayer | null = this.player;
    this.player = null;
    this.gate = null;
    this.rawState = 'idle';
    this.awaitingSurface = false;
    this.surfaceAttached = false;
    this.prepareCalled = false;
    this.tracks = [];
    if (p !== null) {
      try {
        p.off('stateChange');
        p.off('error');
        p.off('timeUpdate');
        p.off('durationUpdate');
        p.off('seekDone');
        p.off('bufferingUpdate');
        p.off('videoSizeChange');
        p.off('subtitleUpdate');
      } catch (e) {
        // ignore
      }
      try {
        await this.settle(p.reset(), TEARDOWN_TIMEOUT_MS);
      } catch (e) {
        // ignore: player may already be released or idle
      }
      try {
        await this.settle(p.release(), TEARDOWN_TIMEOUT_MS);
      } catch (e) {
        // ignore
      }
    }
    if (this.fd >= 0) {
      try {
        fileIo.closeSync(this.fd);
      } catch (e) {
        // ignore
      }
      this.fd = -1;
    }
  }

  private async releasePlayer(): Promise<void> {
    this.runSeq++;
    await this.teardownPlayer();
  }

  async stop(): Promise<void> {
    await this.releasePlayer();
    this.req = null;
    this.positionMs = 0;
    this.durationMs = 0;
    this.cb.onStateChange('stopped');
  }

  pause(): void {
    const np: NativePlayer | null = this.nativePlayer;
    if (np !== null && this.usingNative) {
      np.pause();
      return;
    }
    const p: media.AVPlayer | null = this.player;
    if (p === null) { return; }
    try {
      p.pause().catch((err: BusinessError) => {
        // ignore: the player may have completed between the tap and the call
      });
    } catch (e) {
      // ignore
    }
  }

  resume(): void {
    const np: NativePlayer | null = this.nativePlayer;
    if (np !== null && this.usingNative) {
      np.resume();
      return;
    }
    const p: media.AVPlayer | null = this.player;
    if (p === null) { return; }
    try {
      if (this.rawState === 'completed' || this.rawState === 'prepared' || this.rawState === 'paused' ||
        this.rawState === 'playing') {
        p.play().catch((err: BusinessError) => {
          this.handlePlayError(p, err);
        });
      }
    } catch (e) {
      // ignore
    }
  }

  seek(ms: number): void {
    let target: number = ms < 0 ? 0 : ms;
    if (this.durationMs > 0 && target > this.durationMs) { target = this.durationMs; }
    const np: NativePlayer | null = this.nativePlayer;
    if (np !== null && this.usingNative) {
      this.positionMs = target;
      np.seek(target);
      return;
    }
    const p: media.AVPlayer | null = this.player;
    if (p === null) { return; }
    try {
      p.seek(target, media.SeekMode.SEEK_CLOSEST);
    } catch (e) {
      // ignore
    }
  }

  setSpeed(rate: number): void {
    if (this.nativePlayer !== null && this.usingNative) {
      AppLog.warn('Playback', '应用内软解暂不支持倍速切换（请求 ' + rate + 'x），保持 1.0x 播放');
      return;
    }
    const p: media.AVPlayer | null = this.player;
    if (p === null) { return; }
    try {
      p.setSpeed(speedToMediaSpeed(rate));
    } catch (e) {
      // ignore
    }
  }

  setVolume(volume: number): void {
    const v: number = volume < 0 ? 0 : (volume > 1 ? 1 : volume);
    this.volume = v;
    const np: NativePlayer | null = this.nativePlayer;
    if (np !== null) {
      np.applyVolume(v);
      if (this.usingNative) { return; }
    }
    const p: media.AVPlayer | null = this.player;
    if (p === null) { return; }
    try {
      p.setVolume(v);
    } catch (e) {
      // ignore
    }
  }

  // Maps the native track snapshot (audio 0 / video 1 / subtitle 2) into the same TrackInfo
  // shape the system AVPlayer path produces (track type uses MediaType numeric values there).
  private tracksFromNative(list: NativeTrack[]): TrackInfo[] {
    const out: TrackInfo[] = [];
    let audioCount: number = 0;
    let subCount: number = 0;
    for (let i = 0; i < list.length; i++) {
      const n: NativeTrack = list[i];
      const t: TrackInfo = new TrackInfo();
      t.index = n.index;
      t.codec = n.codec.toUpperCase();
      t.language = n.language;
      t.channels = n.channels;
      t.selected = n.selected;
      if (n.type === 0) {
        audioCount++;
        t.type = media.MediaType.MEDIA_TYPE_AUD;
        t.title = n.title.length > 0 ? n.title : (n.language.length > 0 ? n.language : '音轨 ' + audioCount);
        t.detail = '音轨 ' + audioCount + (n.channels > 0 ? ' · ' + n.channels + ' 声道' : '');
      } else if (n.type === 2) {
        subCount++;
        t.type = media.MediaType.MEDIA_TYPE_SUBTITLE;
        t.title = n.title.length > 0 ? n.title : (n.language.length > 0 ? n.language : '字幕 ' + subCount);
        t.detail = '字幕 ' + subCount + (n.codec.length > 0 ? ' · ' + n.codec.toUpperCase() : '');
      } else if (n.type === 1) {
        t.type = media.MediaType.MEDIA_TYPE_VID;
        t.title = n.title.length > 0 ? n.title : '视频轨';
        t.detail = n.codec.toUpperCase();
      } else {
        t.type = -1;
        t.title = '未知轨道';
      }
      out.push(t);
    }
    return out;
  }

  // Current subtitle text produced by the in-app text subtitle decoder (empty when none).
  getSubtitleText(): string {
    const np: NativePlayer | null = this.nativePlayer;
    if (np !== null && this.usingNative) {
      return np.getSubtitleText();
    }
    return '';
  }

  selectTrack(index: number): void {
    const np0: NativePlayer | null = this.nativePlayer;
    if (np0 !== null && (this.usingNative || this.player === null)) {
      const nt: TrackInfo | null = this.findTrack(index);
      if (nt === null) { return; }
      if (nt.type === media.MediaType.MEDIA_TYPE_AUD) {
        np0.selectAudio(index);
        this.updateSelection(nt);
      } else if (nt.type === media.MediaType.MEDIA_TYPE_SUBTITLE) {
        np0.selectSubtitle(index);
        this.updateSelection(nt);
      }
      return;
    }
    const p: media.AVPlayer | null = this.player;
    if (p === null) { return; }
    const target: TrackInfo | null = this.findTrack(index);
    if (target === null) { return; }
    try {
      p.selectTrack(index, media.SwitchMode.SMOOTH).then(() => {
        this.updateSelection(target);
      }).catch((err: BusinessError) => {
        // ignore selection failures (e.g. unsupported track)
      });
    } catch (e) {
      // ignore
    }
    // Optimistically reflect the selection; loadTracks-style refresh on the next open.
    this.updateSelection(target);
  }

  private findTrack(index: number): TrackInfo | null {
    for (let i = 0; i < this.tracks.length; i++) {
      if (this.tracks[i].index === index) { return this.tracks[i]; }
    }
    return null;
  }

  private updateSelection(target: TrackInfo): void {
    for (let i = 0; i < this.tracks.length; i++) {
      if (this.tracks[i].type === target.type) {
        this.tracks[i].selected = this.tracks[i].index === target.index;
      }
    }
    this.cb.onTracks(this.tracks);
  }

  deselectSubtitle(index: number): void {
    const np0: NativePlayer | null = this.nativePlayer;
    if (np0 !== null && (this.usingNative || this.player === null)) {
      np0.selectSubtitle(-1);
      for (let i = 0; i < this.tracks.length; i++) {
        if (this.tracks[i].type === media.MediaType.MEDIA_TYPE_SUBTITLE) {
          this.tracks[i].selected = false;
        }
      }
      this.cb.onTracks(this.tracks);
      return;
    }
    const p: media.AVPlayer | null = this.player;
    if (p === null) { return; }
    try {
      p.deselectTrack(index).catch((err: BusinessError) => {
        // ignore
      });
    } catch (e) {
      // ignore
    }
    for (let i = 0; i < this.tracks.length; i++) {
      if (this.tracks[i].index === index && this.tracks[i].type === media.MediaType.MEDIA_TYPE_SUBTITLE) {
        this.tracks[i].selected = false;
      }
    }
    this.cb.onTracks(this.tracks);
  }

  isPlaying(): boolean {
    return this.rawState === 'playing';
  }

  async release(): Promise<void> {
    await this.releasePlayer();
    this.req = null;
  }
}
