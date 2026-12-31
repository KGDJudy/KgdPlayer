// Shared protocol for the system-level floating windows (desktop lyrics + minimized bar).
// Pure ArkTS/TS: no platform imports so it can be compiled by tsc and tested from Node.

import { asRecord, strOf } from '../model/Types';

// Window names (Configuration.name) used by createWindow / findWindow.
export class FloatWindows {
  static readonly BAR_NAME: string = 'kgdplayer_float_bar';
  static readonly LYRIC_NAME: string = 'kgdplayer_desktop_lyrics';
  static readonly VIDEO_NAME: string = 'kgdplayer_video_mini';
  static readonly BAR_PAGE: string = 'pages/FloatBar';
  static readonly LYRIC_PAGE: string = 'pages/DesktopLyrics';
  static readonly VIDEO_PAGE: string = 'pages/VideoMini';
}

// Emitter event IDs (same process, main thread).
export class FloatEvents {
  static readonly BAR_STATE: string = 'kgd.float.bar.state';
  static readonly LYRIC_STATE: string = 'kgd.float.lyric.state';
  static readonly VIDEO_STATE: string = 'kgd.float.video.state';
  static readonly COMMAND: string = 'kgd.float.command';
}

// Commands emitted by the floating pages and handled by the main page.
export class FloatCommands {
  static readonly REQUEST_BAR_STATE: string = 'bar.requestState';
  static readonly REQUEST_LYRIC_STATE: string = 'lyric.requestState';
  static readonly REQUEST_VIDEO_STATE: string = 'video.requestState';
  static readonly TOGGLE_PLAY: string = 'bar.togglePlay';
  static readonly PREVIOUS: string = 'bar.previous';
  static readonly NEXT: string = 'bar.next';
  static readonly SEEK_BACK: string = 'bar.seekBack';
  static readonly SEEK_FORWARD: string = 'bar.seekForward';
  static readonly TOGGLE_LOCK: string = 'bar.toggleLock';
  static readonly EXPAND: string = 'bar.expand';
  static readonly CLOSE: string = 'bar.close';
  static readonly BAR_DRAG_END: string = 'bar.dragEnd';
  static readonly TOGGLE_LYRIC_LOCK: string = 'lyric.toggleLock';
  static readonly DISABLE_LYRICS: string = 'lyric.disable';
  static readonly LYRIC_DRAG_END: string = 'lyric.dragEnd';
  // Desktop-level video mini window (TYPE_FLOAT) commands.
  static readonly VIDEO_TOGGLE_PLAY: string = 'video.togglePlay';
  static readonly VIDEO_PREV: string = 'video.prev';
  static readonly VIDEO_NEXT: string = 'video.next';
  static readonly VIDEO_SEEK_BACK: string = 'video.seekBack';
  static readonly VIDEO_SEEK_FORWARD: string = 'video.seekForward';
  static readonly VIDEO_TOPMOST: string = 'video.toggleTopmost';
  static readonly VIDEO_EXPAND: string = 'video.expand';
  static readonly VIDEO_CLOSE: string = 'video.close';
  static readonly VIDEO_DRAG_END: string = 'video.dragEnd';
  static readonly VIDEO_RESIZE_END: string = 'video.resizeEnd';
  static readonly VIDEO_SURFACE: string = 'video.surface';
}

export class FloatModes {
  static readonly AUDIO: string = 'audio';
  static readonly VIDEO: string = 'video';
}

// Floating-window opacity ("透明度") shared by the minimized bar and desktop lyrics.
export const DEFAULT_FLOAT_OPACITY: number = 0.5;
export const FLOAT_OPACITY_MIN: number = 0.2;
export const FLOAT_OPACITY_MAX: number = 1.0;

// Clamps an opacity value into [FLOAT_OPACITY_MIN, FLOAT_OPACITY_MAX]; invalid values fall
// back to the given default (normally DEFAULT_FLOAT_OPACITY = 0.5).
export function clampFloatOpacity(value: number, def: number): number {
  if (typeof value !== 'number' || isNaN(value) || value <= 0) {
    // 0 or negative is treated as "unset" so legacy/missing JSON keeps the 50% default.
    const d: number = typeof def === 'number' && !isNaN(def) ? def : DEFAULT_FLOAT_OPACITY;
    return clampCoord(d, FLOAT_OPACITY_MIN, FLOAT_OPACITY_MAX);
  }
  return clampCoord(value, FLOAT_OPACITY_MIN, FLOAT_OPACITY_MAX);
}

export interface FloatBarSnapshot {
  mode: string;
  title: string;
  subtitle: string;
  artUrl: string;
  artHeaders: string;
  queueText: string;
  glyph: string;
  locked: boolean;
  progress: number;
  stateText: string;
  opacity: number;
  // 1.0.9: true when the device rejects window shaping (setWindowMask -> 801) and the system
  // keeps painting its default light backdrop inside the rectangular float window. The card
  // then fills the window with square corners so no outer frame / corner box remains visible.
  squareCorners?: boolean;
}

export interface DesktopLyricSnapshot {
  text: string;
  nextText: string;
  sourceText: string;
  locked: boolean;
  hintText: string;
  opacity: number;
  squareCorners?: boolean;
}

// Snapshot pushed to the desktop-level video mini window (TYPE_FLOAT). The video frames
// themselves are rendered by the native player onto the mini window's XComponent surface;
// this snapshot only carries the compact chrome state.
export interface VideoMiniSnapshot {
  title: string;
  subtitle: string;
  glyph: string;
  progress: number;
  stateText: string;
  topmost: boolean;
  canPrev: boolean;
  canNext: boolean;
}

// Surface geometry report sent by the video mini page whenever its XComponent surface
// (re)appears or changes size (px).
export interface VideoSurfaceReport {
  cmd: string;
  sid: string;
  w: number;
  h: number;
}

// Geometry report sent after moving / resizing the desktop video mini window (global px).
export interface VideoGeometryReport {
  cmd: string;
  x: number;
  y: number;
  w: number;
  h: number;
}

export interface FloatCommand {
  cmd: string;
}

// Position report sent after a manual drag finishes (global px).
export interface FloatDragReport {
  cmd: string;
  x: number;
  y: number;
}

export interface PersistedWindowState {
  hasBar: boolean;
  hasLyric: boolean;
  hasVideo: boolean;
  barX: number;
  barY: number;
  lyricX: number;
  lyricY: number;
  videoX: number;
  videoY: number;
  videoW: number;
  videoH: number;
  barLocked: boolean;
  lyricLocked: boolean;
}

export interface WindowPoint {
  x: number;
  y: number;
}

// 1.0.4: the card fills the window exactly. The old design kept a 10vp transparent ring around
// the card for a drop shadow, but TYPE_FLOAT windows clip component shadows at the window bounds
// and the system also paints its own window background/shadow there — that ring showed up as an
// outer rectangle around the desktop-lyrics card (and the mini bar). The window now has the same
// size as the card, rounded window corners (FlyingHost setWindowCornerRadius) and no window
// shadow, so no frame can appear around the card.
export const FLOAT_CARD_PAD: number = 0;
export const FLOAT_BAR_CONTENT_W: number = 640;
export const FLOAT_BAR_CONTENT_H: number = 84;
export const FLOAT_BAR_WINDOW_W: number = 640;
export const FLOAT_BAR_WINDOW_H: number = 84;
export const LYRIC_CONTENT_W: number = 620;
export const LYRIC_CONTENT_H: number = 118;
export const LYRIC_WINDOW_W: number = 620;
export const LYRIC_WINDOW_H: number = 118;
export const FLOAT_BAR_RADIUS: number = 20;
export const LYRIC_RADIUS: number = 22;
export const FLOAT_EDGE_PAD: number = 8;
export const FLOAT_BAR_MARGIN_RIGHT: number = 24;
export const FLOAT_BAR_MARGIN_BOTTOM: number = 72;
export const LYRIC_DEFAULT_TOP: number = 56;
// Desktop-level video mini window: default 480x270 vp (16:9), minimum 240x135 vp.
export const VIDEO_MINI_WINDOW_W: number = 480;
export const VIDEO_MINI_WINDOW_H: number = 270;
export const VIDEO_MINI_MIN_W: number = 240;
export const VIDEO_MINI_MIN_H: number = 135;
export const VIDEO_MINI_MAX_W: number = 960;
export const VIDEO_MINI_MAX_H: number = 540;
export const VIDEO_MINI_RADIUS: number = 14;
export const VIDEO_MINI_MARGIN_RIGHT: number = 28;
export const VIDEO_MINI_MARGIN_BOTTOM: number = 76;

export function createDefaultWindowState(): PersistedWindowState {
  return {
    hasBar: false,
    hasLyric: false,
    hasVideo: false,
    barX: 0,
    barY: 0,
    lyricX: 0,
    lyricY: 0,
    videoX: 0,
    videoY: 0,
    videoW: 0,
    videoH: 0,
    barLocked: false,
    lyricLocked: false
  };
}

export function createDefaultVideoMiniSnapshot(): VideoMiniSnapshot {
  return {
    title: 'KgdPlayer',
    subtitle: '',
    glyph: '▶',
    progress: 0,
    stateText: '准备中',
    topmost: true,
    canPrev: false,
    canNext: false
  };
}

export function createDefaultBarSnapshot(): FloatBarSnapshot {
  return {
    mode: FloatModes.AUDIO,
    title: 'KgdPlayer',
    subtitle: '正在准备播放…',
    artUrl: '',
    artHeaders: '',
    queueText: '',
    glyph: '…',
    locked: false,
    progress: 0,
    stateText: '准备中',
    opacity: DEFAULT_FLOAT_OPACITY,
    squareCorners: false
  };
}

export function createDefaultLyricSnapshot(): DesktopLyricSnapshot {
  return {
    text: '♪ KgdPlayer 桌面歌词',
    nextText: '等待播放音乐…',
    sourceText: '',
    locked: false,
    hintText: '按住卡片拖动 · 可锁定位置',
    opacity: DEFAULT_FLOAT_OPACITY,
    squareCorners: false
  };
}

export function clampCoord(value: number, lo: number, hi: number): number {
  if (hi < lo) { return lo; }
  if (value < lo) { return lo; }
  if (value > hi) { return hi; }
  return value;
}

// Clamp a window rectangle (global px) so it always stays inside the desktop work area.
export function clampWindowPosition(x: number, y: number, w: number, h: number,
  screenW: number, screenH: number): WindowPoint {
  const maxX: number = screenW - w - FLOAT_EDGE_PAD;
  const maxY: number = screenH - h - FLOAT_EDGE_PAD;
  const out: WindowPoint = {
    x: clampCoord(Math.round(x), FLOAT_EDGE_PAD, maxX),
    y: clampCoord(Math.round(y), FLOAT_EDGE_PAD, maxY)
  };
  return out;
}

// Computes the new global-px window position while dragging by a touch delta (px).
// The window start position is preserved as the anchor, so the pointer keeps the same
// relative offset on the card and the window never leaves the screen.
export function dragWindowTo(startX: number, startY: number, deltaX: number, deltaY: number,
  w: number, h: number, screenW: number, screenH: number): WindowPoint {
  const dx: number = typeof deltaX === 'number' && !isNaN(deltaX) ? deltaX : 0;
  const dy: number = typeof deltaY === 'number' && !isNaN(deltaY) ? deltaY : 0;
  return clampWindowPosition(startX + dx, startY + dy, w, h, screenW, screenH);
}

// Default position for the minimized bar: bottom-right corner, above the taskbar.
export function defaultBarPosition(screenW: number, screenH: number, w: number, h: number): WindowPoint {
  return clampWindowPosition(screenW - w - FLOAT_BAR_MARGIN_RIGHT, screenH - h - FLOAT_BAR_MARGIN_BOTTOM,
    w, h, screenW, screenH);
}

// Default position for desktop lyrics: horizontally centered near the top of the desktop.
export function defaultLyricPosition(screenW: number, screenH: number, w: number, h: number): WindowPoint {
  return clampWindowPosition(Math.round((screenW - w) / 2), LYRIC_DEFAULT_TOP, w, h, screenW, screenH);
}

// Default position for the desktop video mini window: bottom-right, above the taskbar.
export function defaultVideoPosition(screenW: number, screenH: number, w: number, h: number): WindowPoint {
  return clampWindowPosition(screenW - w - VIDEO_MINI_MARGIN_RIGHT, screenH - h - VIDEO_MINI_MARGIN_BOTTOM,
    w, h, screenW, screenH);
}

// Resolve the window position to use when showing a floating window: the saved position when
// available (clamped back into the screen), otherwise the default position.
export function resolveWindowPosition(hasSaved: boolean, savedX: number, savedY: number,
  def: WindowPoint, w: number, h: number, screenW: number, screenH: number): WindowPoint {
  if (hasSaved) {
    return clampWindowPosition(savedX, savedY, w, h, screenW, screenH);
  }
  return clampWindowPosition(def.x, def.y, w, h, screenW, screenH);
}

export function barModeFor(isAudio: boolean): string {
  return isAudio ? FloatModes.AUDIO : FloatModes.VIDEO;
}

// Desktop lyrics are shown whenever music is loaded and the setting is on — independent of
// whether the main window is minimized. Stopped / errored / idle states hide them.
export function wantDesktopLyrics(settingOn: boolean, isAudio: boolean, playState: string): boolean {
  if (!settingOn || !isAudio) { return false; }
  if (playState === 'idle' || playState === 'stopped' || playState === 'error') { return false; }
  return true;
}

export function parseFloatCommand(payload: string): string {
  if (payload.length === 0) { return ''; }
  try {
    const obj: Record<string, Object> | null = asRecord(JSON.parse(payload) as Object);
    return strOf(obj, 'cmd', '').trim();
  } catch (e) {
    return '';
  }
}

export function serializeFloatCommand(cmd: string): string {
  const c: FloatCommand = { cmd: cmd };
  return JSON.stringify(c);
}

function numOf(obj: Record<string, Object> | null, key: string): number {
  if (obj === null) { return NaN; }
  const v: Object | undefined = obj[key];
  return typeof v === 'number' ? v as number : NaN;
}

// Serializes a drag-end position report: {"cmd":"bar.dragEnd","x":1234,"y":567}
export function serializeFloatDrag(cmd: string, x: number, y: number): string {
  const r: FloatDragReport = { cmd: cmd, x: Math.round(x), y: Math.round(y) };
  return JSON.stringify(r);
}

// Parses a drag-end report; returns null for malformed payloads or non-drag commands.
export function parseFloatDrag(payload: string): FloatDragReport | null {
  if (payload.length === 0) { return null; }
  try {
    const obj: Record<string, Object> | null = asRecord(JSON.parse(payload) as Object);
    const cmd: string = strOf(obj, 'cmd', '').trim();
    if (cmd !== FloatCommands.BAR_DRAG_END && cmd !== FloatCommands.LYRIC_DRAG_END) { return null; }
    const x: number = numOf(obj, 'x');
    const y: number = numOf(obj, 'y');
    if (isNaN(x) || isNaN(y)) { return null; }
    const out: FloatDragReport = { cmd: cmd, x: x, y: y };
    return out;
  } catch (e) {
    return null;
  }
}

// Serializes the video mini surface geometry report:
// {"cmd":"video.surface","sid":"12345","w":960,"h":540}
export function serializeVideoSurface(sid: string, w: number, h: number): string {
  const r: VideoSurfaceReport = {
    cmd: FloatCommands.VIDEO_SURFACE,
    sid: sid === undefined ? '' : sid,
    w: Math.round(w),
    h: Math.round(h)
  };
  return JSON.stringify(r);
}

// Parses a video mini surface report; returns null for malformed payloads.
export function parseVideoSurface(payload: string): VideoSurfaceReport | null {
  if (payload.length === 0) { return null; }
  try {
    const obj: Record<string, Object> | null = asRecord(JSON.parse(payload) as Object);
    const cmd: string = strOf(obj, 'cmd', '').trim();
    if (cmd !== FloatCommands.VIDEO_SURFACE) { return null; }
    const sid: string = strOf(obj, 'sid', '').trim();
    const w: number = numOf(obj, 'w');
    const h: number = numOf(obj, 'h');
    if (sid.length === 0 || isNaN(w) || isNaN(h) || w <= 0 || h <= 0) { return null; }
    const out: VideoSurfaceReport = { cmd: cmd, sid: sid, w: Math.round(w), h: Math.round(h) };
    return out;
  } catch (e) {
    return null;
  }
}

// Serializes a video mini window geometry report (drag / resize finished, global px):
// {"cmd":"video.dragEnd","x":100,"y":80,"w":960,"h":540}
export function serializeVideoGeometry(cmd: string, x: number, y: number, w: number, h: number): string {
  const r: VideoGeometryReport = {
    cmd: cmd,
    x: Math.round(x),
    y: Math.round(y),
    w: Math.round(w),
    h: Math.round(h)
  };
  return JSON.stringify(r);
}

// Parses a video mini geometry report; returns null for malformed payloads or other commands.
export function parseVideoGeometry(payload: string): VideoGeometryReport | null {
  if (payload.length === 0) { return null; }
  try {
    const obj: Record<string, Object> | null = asRecord(JSON.parse(payload) as Object);
    const cmd: string = strOf(obj, 'cmd', '').trim();
    if (cmd !== FloatCommands.VIDEO_DRAG_END && cmd !== FloatCommands.VIDEO_RESIZE_END) { return null; }
    const x: number = numOf(obj, 'x');
    const y: number = numOf(obj, 'y');
    const w: number = numOf(obj, 'w');
    const h: number = numOf(obj, 'h');
    if (isNaN(x) || isNaN(y) || isNaN(w) || isNaN(h) || w <= 0 || h <= 0) { return null; }
    const out: VideoGeometryReport = {
      cmd: cmd, x: Math.round(x), y: Math.round(y), w: Math.round(w), h: Math.round(h)
    };
    return out;
  } catch (e) {
    return null;
  }
}
