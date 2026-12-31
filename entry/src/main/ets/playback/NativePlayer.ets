// ArkTS wrapper around the in-app FFmpeg software player native module
// (entry/src/main/cpp/kgd_player_native.cpp -> libs/x86_64/libkgdplayer_native.so).
//
// The module is loaded lazily through requireNapi() inside try/catch so that a missing /
// incompatible .so can never crash the app at startup — the player simply falls back to
// the system AVPlayer engine.
//
// Native state machine (polled every ~80 ms):
//   0 idle | 1 opening | 2 ready | 3 playing | 4 paused | 5 completed | 6 error
// Video frames are rendered by native code straight onto the XComponent surface (RGBA via
// OHNativeWindow); audio is pushed through OHAudio with the 5-band EQ applied in software.

import { fileIo } from '@kit.CoreFileKit';
import { AppLog } from '../core/Log';

// OpenHarmony runtime signature: requireNapi(moduleName, isAppModule?, modulePath?).
// isAppModule MUST be true for libraries bundled in this HAP (libs/<abi>/lib<name>.so);
// without it the runtime only searches system module paths and returns undefined.
declare function requireNapi(name: string, isAppModule?: boolean, modulePath?: string): Object;

export class NativeStates {
  static readonly IDLE: number = 0;
  static readonly OPENING: number = 1;
  static readonly READY: number = 2;
  static readonly PLAYING: number = 3;
  static readonly PAUSED: number = 4;
  static readonly COMPLETED: number = 5;
  static readonly ERROR: number = 6;
}

interface NativeApi {
  create(): number;
  release(handle: number): void;
  setSurface(handle: number, surfaceId: string, w: number, h: number): void;
  openFd(handle: number, fd: number, startMs: number, audioOnly: boolean, disableHw?: boolean): number;
  openUrl(handle: number, url: string, headers: string, startMs: number, audioOnly: boolean, disableHw?: boolean,
    cacheMode?: number, cacheDir?: string, cacheLimitMB?: number, cacheFile?: string): number;
  play(handle: number): void;
  pause(handle: number): void;
  seek(handle: number, ms: number): void;
  setVolume(handle: number, v: number): void;
  setEq(handle: number, g0: number, g1: number, g2: number, g3: number, g4: number, preamp: number): void;
  setAspect(handle: number, mode: string): void;
  getDecoderInfo(handle: number): string;
  hwProbe(): string;
  setSurfaceScaling(surfaceId: string, mode: string): number;
  getState(handle: number): number;
  getPosition(handle: number): number;
  getDuration(handle: number): number;
  getVideoW(handle: number): number;
  getVideoH(handle: number): number;
  getErrCode(handle: number): number;
  getErrMsg(handle: number): string;
  getBuffering(handle: number): number;
  getInfo(handle: number): string;
  getRenderStats(handle: number): string;
  getTracks(handle: number): string;
  getSubtitleText(handle: number): string;
  selectAudio(handle: number, index: number): void;
  selectSubtitle(handle: number, index: number): void;
  drainLogs(): string;
  version(): string;
}

export interface NativeStartRequest {
  url: string;
  headers: Record<string, string>;
  localUri: string;
  isAudio: boolean;
  startPositionMs: number;
  // Video aspect mode (original | fill | tile | stretch), see core/VideoAspect.ets.
  aspect: string;
  // Skip system AVCodec probing when the user selects software-only decode.
  disableHw?: boolean;
  // Local video cache ("缓冲/预加载"): 0 off, 1 memory (64 MiB RAM), 2 disk (temp file under
  // cacheDir, bounded by cacheLimitMB). Only used for progressive HTTP direct playback.
  cacheMode?: number;
  cacheDir?: string;
  cacheLimitMB?: number;
  // Persistent music cache file path (cacheMode 3): write-through cache kept on disk
  // between sessions, bounded / evicted by core/MusicCache + core/MusicCacheStore.
  cacheFile?: string;
}

// One track of the opened media as reported by native getTracks():
// type 0 = audio, 1 = video, 2 = subtitle.
export interface NativeTrack {
  type: number;
  index: number;
  codec: string;
  language: string;
  title: string;
  channels: number;
  selected: boolean;
}

export interface NativeCallbacks {
  // 'playing' | 'paused' | 'completed' | 'stopped'
  onState: (state: string) => void;
  onProgress: (positionMs: number, durationMs: number, buffering: number) => void;
  onVideoSize: (width: number, height: number) => void;
  onError: (code: number, message: string) => void;
  onTracks?: (tracks: NativeTrack[]) => void;
  onSubtitleText?: (text: string) => void;
}

// Parses the tab/newline separated track snapshot emitted by the native player:
//   type\tindex\tcodec\tlanguage\ttitle\tchannels\tselected\n
export function parseNativeTracks(text: string): NativeTrack[] {
  const out: NativeTrack[] = [];
  if (text === undefined || text === null || text.length === 0) { return out; }
  const lines: string[] = text.split('\n');
  for (let i = 0; i < lines.length; i++) {
    const line: string = lines[i];
    if (line.length === 0) { continue; }
    const f: string[] = line.split('\t');
    if (f.length < 7) { continue; }
    const t: NativeTrack = {
      type: parseInt(f[0], 10),
      index: parseInt(f[1], 10),
      codec: f[2],
      language: f[3],
      title: f[4],
      channels: parseInt(f[5], 10),
      selected: f[6] === '1'
    };
    if (isNaN(t.type) || isNaN(t.index)) { continue; }
    out.push(t);
  }
  return out;
}

class NativeLoader {
  private static cached: NativeApi | null = null;
  private static tried: boolean = false;
  private static loadError: string = '';

  static api(): NativeApi | null {
    if (NativeLoader.tried) { return NativeLoader.cached; }
    NativeLoader.tried = true;
    try {
      // Same variables the ArkTS compiler emits for `import x from 'libkgdplayer_native.so'`:
      // module name without lib/.so prefix, isAppModule=true and the owning bundle/module.
      const modPath: string = 'com.kgd.kgdplayer/entry';
      let mod: Object = requireNapi('kgdplayer_native', true, modPath);
      if (mod === null || mod === undefined) {
        // Older runtimes ignore the third argument; retry with the 2-argument form.
        mod = requireNapi('kgdplayer_native', true);
      }
      if (mod === null || mod === undefined) {
        NativeLoader.loadError = 'requireNapi 未找到应用内原生模块 kgdplayer_native（isAppModule=true，' + modPath + '）';
        AppLog.warn('Native', '应用内软件解码器加载失败（将使用系统 AVPlayer）：' + NativeLoader.loadError);
        return null;
      }
      const a: NativeApi = mod as NativeApi;
      if (a.version === undefined || a.create === undefined) {
        NativeLoader.loadError = 'requireNapi 返回的模块缺少播放器接口';
        AppLog.warn('Native', '应用内软件解码器加载失败（将使用系统 AVPlayer）：' + NativeLoader.loadError);
        return null;
      }
      const ver: string = a.version();
      NativeLoader.cached = a;
      AppLog.info('Native', '应用内软件解码器已加载：' + ver);
    } catch (e) {
      const err: Error = e as Error;
      NativeLoader.loadError = err === undefined || err.message === undefined ? '未知错误' : err.message;
      NativeLoader.cached = null;
      AppLog.warn('Native', '应用内软件解码器加载失败（将使用系统 AVPlayer）：' + NativeLoader.loadError);
    }
    return NativeLoader.cached;
  }

  static error(): string {
    return NativeLoader.loadError;
  }
}

export function nativePlayerAvailable(): boolean {
  return NativeLoader.api() !== null;
}

export function nativePlayerVersion(): string {
  const a: NativeApi | null = NativeLoader.api();
  if (a === null) { return ''; }
  try {
    return a.version();
  } catch (e) {
    return '';
  }
}

export function nativeLoadError(): string {
  return NativeLoader.error();
}

// Cached capability report of the system AVCodec hardware decoders (for the debug panel),
// e.g. "系统 AVCodec 硬解：H.264=可用（OMX.xxx）；...\nNVDEC（NVIDIA CUDA）硬件解码：可用/不可用...".
let hwProbeCache: string = '';
export function nativeHwProbe(): string {
  if (hwProbeCache.length > 0) { return hwProbeCache; }
  const a: NativeApi | null = NativeLoader.api();
  if (a === null) {
    hwProbeCache = '不可用（应用内解码模块未加载）';
    return hwProbeCache;
  }
  try {
    const s: string = a.hwProbe();
    hwProbeCache = s !== undefined && s !== null && s.length > 0 ? s : '未返回硬解能力信息';
  } catch (e) {
    hwProbeCache = '查询硬解能力失败';
  }
  return hwProbeCache;
}

// Best-effort scaling mode for the system AVPlayer Surface path: asks the surface's native
// window to scale the decoded frames with the same aspect rule as the in-app renderer.
export function applySurfaceScaling(surfaceId: string, aspect: string): boolean {
  if (surfaceId === undefined || surfaceId.length === 0) { return false; }
  const a: NativeApi | null = NativeLoader.api();
  if (a === null) { return false; }
  try {
    if (a.setSurfaceScaling === undefined) { return false; }
    return a.setSurfaceScaling(surfaceId, aspect) === 0;
  } catch (e) {
    return false;
  }
}

// HTTP headers -> the "K: V\r\nK2: V2\r\n" block expected by FFmpeg's http protocol.
export function formatNativeHeaders(headers: Record<string, string>): string {
  let out: string = '';
  try {
    const keys: string[] = Object.keys(headers);
    for (let i = 0; i < keys.length; i++) {
      const k: string = keys[i];
      const v: string = headers[k];
      if (k.length > 0 && v !== undefined && v.length > 0) {
        out += k + ': ' + v + '\r\n';
      }
    }
  } catch (e) {
    // ignore malformed headers
  }
  return out;
}

function nativeErrorText(e: Object): string {
  const err: Error = e as Error;
  if (err !== undefined && err !== null && err.message !== undefined) { return err.message; }
  return '未知错误';
}

export class NativePlayer {
  private api: NativeApi | null = null;
  private handle: number = -1;
  private timer: number = -1;
  private cb: NativeCallbacks;
  private runSeq: number = 0;
  private surfaceId: string = '';
  private surfaceW: number = 0;
  private surfaceH: number = 0;
  private volume: number = 1.0;
  private eqGains: number[] = [0, 0, 0, 0, 0];
  private eqPreamp: number = 1.0;
  private aspect: string = 'original';
  private openAtMs: number = 0;
  private starting: boolean = true;
  private lastNativeState: number = NativeStates.IDLE;
  private startedLogged: boolean = false;
  private lastDurMs: number = 0;
  private lastVideoW: number = 0;
  private lastVideoH: number = 0;
  private errorSent: boolean = false;
  private lastErrorCode: number = 0;
  private lastErrorMsg: string = '';
  private lastPosMs: number = 0;
  private lastBuffer: number = 0;
  private infoLogged: boolean = false;
  private lastTracksText: string = '';
  private lastSubtitleText: string = '';

  constructor(cb: NativeCallbacks) {
    this.cb = cb;
  }

  static available(): boolean {
    return NativeLoader.api() !== null;
  }

  isActive(): boolean {
    return this.handle >= 0 && this.api !== null;
  }

  getLastError(): string {
    return this.lastErrorMsg.length > 0 ? ('[' + this.lastErrorCode + '] ' + this.lastErrorMsg) : '未知错误';
  }

  getLastErrorCode(): number {
    return this.lastErrorCode > 0 ? this.lastErrorCode : 5400105;
  }

  getLastErrorText(): string {
    return this.lastErrorMsg.length > 0 ? this.lastErrorMsg : '应用内软解启动失败';
  }

  getInfoText(): string {
    const a: NativeApi | null = this.api;
    if (a === null || this.handle < 0) { return '—'; }
    try {
      return a.getInfo(this.handle);
    } catch (e) {
      return '—';
    }
  }

  // Human readable decoder description reported by the native session, e.g.
  // "NVDEC 硬解 h264 · h264 + NVDEC/CUDA", "AVCodec 硬解 H.264 · OMX.xxx" or "FFmpeg 软解 h264（硬解未生效：...）".
  getDecoderInfo(): string {
    const a: NativeApi | null = this.api;
    if (a === null || this.handle < 0) { return ''; }
    try {
      if (a.getDecoderInfo === undefined) { return ''; }
      const s: string = a.getDecoderInfo(this.handle);
      if (s === undefined || s === null || s === '—') { return ''; }
      return s;
    } catch (e) {
      return '';
    }
  }

  // Rendering diagnostics from native, e.g. "windowReady=1 framesRendered=120 blitFails=0".
  getRenderStats(): string {
    const a: NativeApi | null = this.api;
    if (a === null || this.handle < 0) { return ''; }
    try {
      if (a.getRenderStats === undefined) { return ''; }
      const s: string = a.getRenderStats(this.handle);
      return s === undefined || s === null ? '' : s;
    } catch (e) {
      return '';
    }
  }

  // Changes the video aspect mode of the running session (takes effect on the next frame /
  // decoder pump without restarting playback).
  applyAspect(mode: string): void {
    this.aspect = mode;
    const a: NativeApi | null = this.api;
    if (a !== null && this.handle >= 0) {
      try {
        if (a.setAspect !== undefined) { a.setAspect(this.handle, mode); }
      } catch (e) {
        // ignore
      }
    }
  }

  applyVolume(v: number): void {
    this.volume = v < 0 ? 0 : (v > 1 ? 1 : v);
    const a: NativeApi | null = this.api;
    if (a !== null && this.handle >= 0) {
      try { a.setVolume(this.handle, this.volume); } catch (e) { /* ignore */ }
    }
  }

  applyEq(gains: number[], preamp: number): void {
    this.eqGains = [
      gains.length > 0 ? gains[0] : 0,
      gains.length > 1 ? gains[1] : 0,
      gains.length > 2 ? gains[2] : 0,
      gains.length > 3 ? gains[3] : 0,
      gains.length > 4 ? gains[4] : 0
    ];
    this.eqPreamp = preamp > 0 ? preamp : 1.0;
    this.pushEq();
  }

  private pushEq(): void {
    const a: NativeApi | null = this.api;
    if (a === null || this.handle < 0) { return; }
    try {
      a.setEq(this.handle, this.eqGains[0], this.eqGains[1], this.eqGains[2], this.eqGains[3], this.eqGains[4],
        this.eqPreamp);
    } catch (e) {
      // ignore
    }
  }

  // Starts a native decode session. Returns false when the module is unavailable or the
  // session could not be created; errors after start() are reported through cb.onError.
  start(req: NativeStartRequest): boolean {
    const a: NativeApi | null = NativeLoader.api();
    if (a === null) { return false; }
    this.teardown();
    this.api = a;
    this.runSeq++;
    this.errorSent = false;
    this.startedLogged = false;
    this.infoLogged = false;
    this.starting = true;
    this.lastNativeState = NativeStates.IDLE;
    this.lastDurMs = 0;
    this.lastVideoW = 0;
    this.lastVideoH = 0;
    this.lastPosMs = req.startPositionMs > 0 ? req.startPositionMs : 0;
    this.lastBuffer = 1;
    this.lastErrorCode = 0;
    this.lastErrorMsg = '';
    this.lastTracksText = '';
    this.lastSubtitleText = '';
    try {
      this.handle = a.create();
    } catch (e) {
      this.handle = -1;
      this.lastErrorCode = 5400105;
      this.lastErrorMsg = '创建应用内软解会话失败：' + nativeErrorText(e as Object);
      return false;
    }
    if (this.handle < 0) {
      this.lastErrorCode = 5400105;
      this.lastErrorMsg = '创建应用内软解会话失败';
      return false;
    }
    try {
      a.setEq(this.handle, this.eqGains[0], this.eqGains[1], this.eqGains[2], this.eqGains[3], this.eqGains[4],
        this.eqPreamp);
      a.setVolume(this.handle, this.volume);
      if (req.aspect !== undefined && req.aspect.length > 0) {
        this.aspect = req.aspect;
      }
      if (a.setAspect !== undefined) {
        a.setAspect(this.handle, this.aspect);
      }
      if (this.surfaceId.length > 0) {
        a.setSurface(this.handle, this.surfaceId, this.surfaceW, this.surfaceH);
      }
    } catch (e) {
      // non-fatal
    }
    this.openAtMs = Date.now();
    try {
      if (req.localUri.length > 0) {
        let fd: number = -1;
        try {
          const file: fileIo.File = fileIo.openSync(req.localUri, fileIo.OpenMode.READ_ONLY);
          fd = file.fd;
        } catch (e) {
          this.lastErrorCode = 13900002;
          this.lastErrorMsg = '无法打开本地文件：' + nativeErrorText(e as Object);
          AppLog.warn('Native', this.lastErrorMsg);
          this.teardownHandleOnly();
          return false;
        }
        const ret: number = a.openFd(this.handle, fd, req.startPositionMs, req.isAudio, req.disableHw === true);
        try {
          fileIo.closeSync(fd);
        } catch (e) {
          // ignore
        }
        if (ret !== 0) {
          this.lastErrorCode = 5400103;
          this.lastErrorMsg = '应用内软解打开本地文件失败';
          this.teardownHandleOnly();
          return false;
        }
        AppLog.info('Native', '应用内解码会话已创建（本地文件 fd，起始 ' + Math.round(req.startPositionMs) +
          ' ms，音频=' + req.isAudio + '，硬解=' + (req.disableHw === true ? '跳过' : '优先') +
          '，画面比例=' + req.aspect + '）');
      } else {
        const headers: string = formatNativeHeaders(req.headers);
        const cmode: number = req.cacheMode === undefined ? 0 : req.cacheMode;
        const cdir: string = req.cacheDir === undefined ? '' : req.cacheDir;
        const climit: number = req.cacheLimitMB === undefined ? 1024 : req.cacheLimitMB;
        const cfile: string = req.cacheFile === undefined ? '' : req.cacheFile;
        const ret: number = a.openUrl(this.handle, req.url, headers, req.startPositionMs, req.isAudio,
          req.disableHw === true, cmode, cdir, climit, cfile);
        if (ret !== 0) {
          this.lastErrorCode = 5400103;
          this.lastErrorMsg = '应用内软解打开播放地址失败';
          this.teardownHandleOnly();
          return false;
        }
        AppLog.info('Native', '应用内解码会话已创建（HTTP 直连，起始 ' + Math.round(req.startPositionMs) +
          ' ms，音频=' + req.isAudio + '，硬解=' + (req.disableHw === true ? '跳过' : '优先') +
          '，请求头 ' + (headers.length > 0 ? '已附带' : '无') +
          '，缓存=' + (cmode === 1 ? '内存' : (cmode === 2 ? '磁盘/上限' + climit + 'MB' :
            (cmode === 3 ? '音乐持久缓存' : '关闭'))) +
          '，画面比例=' + req.aspect + '）');
      }
    } catch (e) {
      this.lastErrorCode = 5400105;
      this.lastErrorMsg = '启动应用内软解异常：' + nativeErrorText(e as Object);
      this.teardownHandleOnly();
      return false;
    }
    this.startTimer();
    return true;
  }

  private startTimer(): void {
    this.stopTimer();
    const seq: number = this.runSeq;
    this.timer = setInterval(() => {
      if (seq !== this.runSeq) { return; }
      this.poll();
    }, 80);
  }

  private stopTimer(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  // Mirrors the native decoder / surface / buffer log ring into the in-app diagnostic log,
  // so exported logs show why a native session failed (ffmpeg open, AVCodec start, window
  // buffer mapping, fence wait, flush ...). Native hilog alone is not part of the export.
  private drainNativeLogs(a: NativeApi): void {
    if (a.drainLogs === undefined) { return; }
    let s: string = '';
    try {
      s = a.drainLogs();
    } catch (e) {
      return;
    }
    if (s === undefined || s === null || s.length === 0) { return; }
    const lines: string[] = s.split('\n');
    const maxLines: number = lines.length > 200 ? 200 : lines.length;
    for (let i = 0; i < maxLines; i++) {
      const line: string = lines[i];
      if (line.length === 0) { continue; }
      const lv: string = line.substring(0, 1);
      const msg: string = line.length > 2 ? line.substring(2) : line;
      if (lv === 'E') {
        AppLog.error('Native', msg);
      } else if (lv === 'W') {
        AppLog.warn('Native', msg);
      } else {
        AppLog.info('Native', msg);
      }
    }
  }

  private poll(): void {
    const a: NativeApi | null = this.api;
    if (a === null || this.handle < 0) { return; }
    this.drainNativeLogs(a);
    let state: number = NativeStates.IDLE;
    let pos: number = 0;
    let dur: number = 0;
    let buf: number = 0;
    let vw: number = 0;
    let vh: number = 0;
    try {
      state = a.getState(this.handle);
      pos = a.getPosition(this.handle);
      dur = a.getDuration(this.handle);
      buf = a.getBuffering(this.handle);
      vw = a.getVideoW(this.handle);
      vh = a.getVideoH(this.handle);
    } catch (e) {
      this.failOnce(5400105, '读取应用内软解状态失败：' + nativeErrorText(e as Object));
      return;
    }
    this.lastPosMs = pos;
    this.lastBuffer = buf;
    if (state === NativeStates.ERROR) {
      let code: number = 5400105;
      let msg: string = '应用内软解失败';
      try {
        const nc: number = a.getErrCode(this.handle);
        const nm: string = a.getErrMsg(this.handle);
        if (nc !== 0) { code = nc; }
        if (nm !== undefined && nm !== null && nm.length > 0) { msg = nm; }
      } catch (e) {
        // keep defaults
      }
      this.failOnce(code, msg);
      return;
    }
    if (state === NativeStates.OPENING && Date.now() - this.openAtMs > 25000) {
      this.failOnce(5400104, '应用内软解启动超时（25 秒内未开始解码）');
      return;
    }
    if (dur > 0 && Math.abs(dur - this.lastDurMs) >= 1) {
      this.lastDurMs = dur;
      this.cb.onProgress(pos, dur, buf);
    }
    if (vw > 0 && vh > 0 && (vw !== this.lastVideoW || vh !== this.lastVideoH)) {
      this.lastVideoW = vw;
      this.lastVideoH = vh;
      this.cb.onVideoSize(vw, vh);
    }
    if (state === NativeStates.PLAYING || state === NativeStates.PAUSED) {
      let tt: string = '';
      try {
        tt = a.getTracks === undefined ? '' : a.getTracks(this.handle);
      } catch (e) {
        tt = '';
      }
      if (tt !== '' && tt !== this.lastTracksText) {
        this.lastTracksText = tt;
        if (this.cb.onTracks !== undefined) {
          this.cb.onTracks(parseNativeTracks(tt));
        }
      }
      let st: string = '';
      try {
        st = a.getSubtitleText === undefined ? '' : a.getSubtitleText(this.handle);
      } catch (e) {
        st = '';
      }
      if (st !== this.lastSubtitleText) {
        this.lastSubtitleText = st;
        if (this.cb.onSubtitleText !== undefined) {
          this.cb.onSubtitleText(st);
        }
      }
    }
    if (state === NativeStates.PLAYING) {
      if (this.starting || this.lastNativeState !== NativeStates.PLAYING) {
        this.starting = false;
        if (!this.startedLogged) {
          this.startedLogged = true;
          let info: string = '';
          try {
            info = a.getInfo(this.handle);
          } catch (e) {
            info = '';
          }
          const stats: string = this.getRenderStats();
          AppLog.info('Native', '应用内解码开始播放（解码器 ' + this.getDecoderInfo() + '）：' + (info.length > 0 ? info : '（无媒体信息）') +
            (stats.length > 0 ? ' · 渲染 ' + stats : ''));
        }
        this.cb.onState('playing');
      }
      this.cb.onProgress(pos, dur, buf);
    } else if (state === NativeStates.PAUSED) {
      if (this.lastNativeState !== NativeStates.PAUSED) {
        this.starting = false;
        this.cb.onState('paused');
      }
    } else if (state === NativeStates.COMPLETED) {
      if (this.lastNativeState !== NativeStates.COMPLETED) {
        this.starting = false;
        this.cb.onState('completed');
      }
    }
    this.lastNativeState = state;
  }

  private failOnce(code: number, message: string): void {
    if (this.errorSent) { return; }
    this.errorSent = true;
    this.lastErrorCode = code;
    this.lastErrorMsg = message;
    this.stopTimer();
    this.cb.onError(code, message);
  }

  getTracks(): NativeTrack[] {
    const a: NativeApi | null = this.api;
    if (a === null || this.handle < 0) { return []; }
    try {
      if (a.getTracks === undefined) { return []; }
      const t: string = a.getTracks(this.handle);
      return t === undefined || t === null ? [] : parseNativeTracks(t);
    } catch (e) {
      return [];
    }
  }

  getSubtitleText(): string {
    const a: NativeApi | null = this.api;
    if (a === null || this.handle < 0) { return ''; }
    try {
      if (a.getSubtitleText === undefined) { return ''; }
      const t: string = a.getSubtitleText(this.handle);
      return t === undefined || t === null ? '' : t;
    } catch (e) {
      return '';
    }
  }

  selectAudio(index: number): void {
    const a: NativeApi | null = this.api;
    if (a === null || this.handle < 0) { return; }
    try {
      if (a.selectAudio !== undefined) { a.selectAudio(this.handle, index); }
    } catch (e) {
      // ignore
    }
  }

  selectSubtitle(index: number): void {
    const a: NativeApi | null = this.api;
    if (a === null || this.handle < 0) { return; }
    try {
      if (a.selectSubtitle !== undefined) { a.selectSubtitle(this.handle, index); }
    } catch (e) {
      // ignore
    }
  }

  attachSurface(surfaceId: string, wPx: number, hPx: number): void {
    this.surfaceId = surfaceId;
    this.surfaceW = wPx;
    this.surfaceH = hPx;
    const a: NativeApi | null = this.api;
    if (a !== null && this.handle >= 0 && surfaceId.length > 0) {
      try {
        a.setSurface(this.handle, surfaceId, wPx, hPx);
        AppLog.info('Native', '应用内解码已绑定视频画面 Surface（sid=' + surfaceId + '，' + wPx + '×' + hPx + ' px）');
      } catch (e) {
        AppLog.warn('Native', '应用内解码绑定视频画面失败：' + nativeErrorText(e as Object));
      }
    }
  }

  clearSurface(): void {
    this.surfaceId = '';
    this.surfaceW = 0;
    this.surfaceH = 0;
  }

  pause(): void {
    const a: NativeApi | null = this.api;
    if (a !== null && this.handle >= 0) {
      try { a.pause(this.handle); } catch (e) { /* ignore */ }
    }
  }

  resume(): void {
    const a: NativeApi | null = this.api;
    if (a !== null && this.handle >= 0) {
      try { a.play(this.handle); } catch (e) { /* ignore */ }
    }
  }

  seek(ms: number): void {
    const a: NativeApi | null = this.api;
    if (a !== null && this.handle >= 0) {
      try {
        a.seek(this.handle, ms < 0 ? 0 : ms);
      } catch (e) {
        // ignore
      }
    }
  }

  setVolume(v: number): void {
    this.applyVolume(v);
  }

  // Tears the session down without invoking callbacks (used on stop / release / switch).
  teardown(): void {
    this.stopTimer();
    this.runSeq++;
    this.teardownHandleOnly();
  }

  private teardownHandleOnly(): void {
    const a: NativeApi | null = this.api;
    const h: number = this.handle;
    this.handle = -1;
    if (a !== null && h >= 0) {
      this.drainNativeLogs(a);
      try { a.release(h); } catch (e) { /* ignore */ }
    }
    this.api = null;
  }
}
