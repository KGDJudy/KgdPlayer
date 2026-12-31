// Manages the system-level top-most floating windows (WindowType.TYPE_FLOAT) for the
// desktop lyrics and the minimized playback bar.
//
// Design notes (1.0.3 rewrite, hardened after the 1.0.2 white-background / freeze incident):
// - Windows are created when shown and DESTROYED when hidden (destroyWindow), so no hidden
//   or orphan TYPE_FLOAT window lingers in the window manager. A lingering global float
//   window of a dead process is what makes the system unstable (the launcher and other
//   apps start crashing until reboot), so hiding / closing / page teardown always destroy.
// - The window background is set to '#00000000' AFTER setUIContent() takes effect. Calling
//   it before setUIContent is silently ignored and the window keeps its default
//   '#FFF0F0F0' (light) / '#FF1A1A1A' (dark) background, which showed up as the white
//   rectangle behind the card. The pages themselves are transparent too.
// - Every window mutation runs through a single promise chain (runExclusive), so a state
//   push, a show, a destroy and a teardown can never interleave window-service calls.
// - Every window call is wrapped in try/catch and logged; failures disable the system
//   float window and let the main page fall back to the in-app overlay.
// - touch events are dispatched by the page; a command is forwarded to the main page which
//   defers handling (setTimeout) so the window is never destroyed while its own touch
//   handler is still on the stack.

import { window, display } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { BusinessError, emitter } from '@kit.BasicServicesKit';
import { AppLog } from '../core/Log';
import {
  FloatBarSnapshot, DesktopLyricSnapshot, VideoMiniSnapshot, VideoSurfaceReport, PersistedWindowState,
  FloatWindows, FloatEvents,
  FloatCommands, WindowPoint, FLOAT_BAR_WINDOW_W, FLOAT_BAR_WINDOW_H, LYRIC_WINDOW_W, LYRIC_WINDOW_H,
  VIDEO_MINI_WINDOW_W, VIDEO_MINI_WINDOW_H, VIDEO_MINI_MIN_W, VIDEO_MINI_MIN_H, VIDEO_MINI_MAX_W, VIDEO_MINI_MAX_H,
  VIDEO_MINI_RADIUS,
  FLOAT_BAR_RADIUS, LYRIC_RADIUS,
  defaultBarPosition, defaultLyricPosition, defaultVideoPosition, resolveWindowPosition, parseFloatCommand,
  parseFloatDrag, parseVideoSurface, parseVideoGeometry, FloatDragReport
} from './FloatingProtocol';

export interface FloatHostHooks {
  onCommand: (cmd: string) => void;
  // Called when a floating page finished a manual drag; x/y are global px of the window.
  onDragEnd?: (cmd: string, x: number, y: number) => void;
  // Called when the video mini page created / resized its XComponent surface (px).
  onVideoSurface?: (sid: string, w: number, h: number) => void;
  // Called when the video mini window finished a drag / resize (global px).
  onVideoGeometry?: (cmd: string, x: number, y: number, w: number, h: number) => void;
}

export function describeFloatError(code: number, message: string): string {
  if (code === 201) { return '未授予系统悬浮窗权限（201）'; }
  if (code === 801) { return '当前设备不支持全局悬浮窗（801）'; }
  if (code === 1300004) { return '系统拒绝创建全局悬浮窗（1300004）'; }
  if (code === 1300002) { return '窗口状态异常（1300002）'; }
  if (code === 1300006) { return '窗口上下文异常（1300006）'; }
  const msg: string = message.length > 0 ? message : '未知错误';
  return msg + '（' + code + '）';
}

function floatErrText(e: Object): string {
  const be: BusinessError = e as BusinessError;
  const code: number = be.code === undefined ? 0 : be.code;
  const message: string = be.message === undefined ? '' : be.message;
  return describeFloatError(code, message);
}

export class FloatingHost {
  // Every TYPE_FLOAT window created by this process. EntryAbility calls destroyAll() when
  // the window stage is destroyed so that no global float window can outlive the app.
  private static liveWindows: window.Window[] = [];

  private ctx: common.UIAbilityContext | null = null;
  private hooks: FloatHostHooks | null = null;
  private barWin: window.Window | null = null;
  private lyricWin: window.Window | null = null;
  private videoWin: window.Window | null = null;
  private barShown: boolean = false;
  private lyricShown: boolean = false;
  private videoShown: boolean = false;
  private barFailed: boolean = false;
  private lyricFailed: boolean = false;
  private videoFailed: boolean = false;
  private barFailReason: string = '';
  private lyricFailReason: string = '';
  private videoFailReason: string = '';
  private density: number = 1;
  private screenW: number = 1280;
  private screenH: number = 860;
  private barSnapshot: FloatBarSnapshot | null = null;
  private lyricSnapshot: DesktopLyricSnapshot | null = null;
  private videoSnapshot: VideoMiniSnapshot | null = null;
  private lastBarJson: string = '';
  private lastLyricJson: string = '';
  private lastVideoJson: string = '';
  private disposed: boolean = false;
  private opChain: Promise<void> = Promise.resolve();
  private bgWarned: boolean = false;
  private shapeWarned: boolean = false;
  private shadowWarned: boolean = false;
  private shadowOffLogged: boolean = false;
  private maskWarned: boolean = false;
  private maskApplied: boolean = false;
  // 1.0.9: set when the device rejects setWindowMask (801 capability unsupported). KaihongOS
  // still paints a faint light backdrop over the whole rectangular float window surface, so
  // transparent rounded corners expose that rectangle (the "outer frame" / corner boxes).
  // In rect mode the pages drop the rounded corners and fill the entire window with the card,
  // covering the system backdrop completely.
  private rectMode: boolean = false;

  private cmdHandler: (ev: emitter.GenericEventData<string>) => void = (ev: emitter.GenericEventData<string>): void => {
    const payload: string | undefined = ev.data;
    if (payload === undefined || payload.length === 0) { return; }
    const vs: VideoSurfaceReport | null = parseVideoSurface(payload);
    if (vs !== null) {
      const vh: FloatHostHooks | null = this.hooks;
      if (vh !== null && vh.onVideoSurface !== undefined) {
        try {
          vh.onVideoSurface(vs.sid, vs.w, vs.h);
        } catch (e) {
          AppLog.warn('Float', '处理视频小窗 Surface 报告失败');
        }
      }
      return;
    }
    const vg = parseVideoGeometry(payload);
    if (vg !== null) {
      const gh: FloatHostHooks | null = this.hooks;
      if (gh !== null && gh.onVideoGeometry !== undefined) {
        try {
          gh.onVideoGeometry(vg.cmd, vg.x, vg.y, vg.w, vg.h);
        } catch (e) {
          AppLog.warn('Float', '处理视频小窗几何报告失败');
        }
      }
      return;
    }
    const drag: FloatDragReport | null = parseFloatDrag(payload);
    if (drag !== null) {
      const dh: FloatHostHooks | null = this.hooks;
      if (dh !== null && dh.onDragEnd !== undefined) {
        try {
          dh.onDragEnd(drag.cmd, drag.x, drag.y);
        } catch (e) {
          AppLog.warn('Float', '处理悬浮窗拖动结束事件失败');
        }
      }
      return;
    }
    const cmd: string = parseFloatCommand(payload);
    if (cmd.length === 0) { return; }
    if (cmd === FloatCommands.REQUEST_BAR_STATE) {
      this.emitBar(true);
      return;
    }
    if (cmd === FloatCommands.REQUEST_LYRIC_STATE) {
      this.emitLyric(true);
      return;
    }
    if (cmd === FloatCommands.REQUEST_VIDEO_STATE) {
      this.emitVideo(true);
      return;
    }
    const h: FloatHostHooks | null = this.hooks;
    if (h !== null) {
      try {
        h.onCommand(cmd);
      } catch (e) {
        AppLog.warn('Float', '转发悬浮窗命令失败：' + cmd);
      }
    }
  };

  // Destroys every live system float window of this process (called by EntryAbility when
  // the window stage is destroyed / the ability leaves). Safe to call repeatedly.
  static async destroyAll(): Promise<void> {
    const list: window.Window[] = FloatingHost.liveWindows;
    FloatingHost.liveWindows = [];
    for (let i = 0; i < list.length; i++) {
      try {
        await list[i].destroyWindow();
      } catch (e) {
        // window may already be gone
      }
    }
    if (list.length > 0) {
      AppLog.info('Float', '已清理全部系统悬浮窗：' + list.length + ' 个');
    }
  }

  private track(win: window.Window): void {
    FloatingHost.liveWindows.push(win);
  }

  private untrack(win: window.Window): void {
    const out: window.Window[] = [];
    for (let i = 0; i < FloatingHost.liveWindows.length; i++) {
      if (FloatingHost.liveWindows[i] !== win) { out.push(FloatingHost.liveWindows[i]); }
    }
    FloatingHost.liveWindows = out;
  }

  // Serializes all window mutations on a single promise chain.
  private runExclusive<T>(work: () => Promise<T>): Promise<T> {
    const result: Promise<T> = this.opChain.then((): Promise<T> => work(), (): Promise<T> => work());
    this.opChain = result.then((): void => {
      return;
    }, (): void => {
      return;
    });
    return result;
  }

  init(ctx: common.UIAbilityContext, hooks: FloatHostHooks): void {
    this.ctx = ctx;
    this.hooks = hooks;
    this.disposed = false;
    try {
      const d: display.Display = display.getDefaultDisplaySync();
      this.density = d.densityPixels !== undefined && d.densityPixels > 0 ? d.densityPixels : 1;
      this.screenW = d.width !== undefined && d.width > 0 ? d.width : 1280;
      this.screenH = d.height !== undefined && d.height > 0 ? d.height : 860;
    } catch (e) {
      this.density = 1;
      this.screenW = 1280;
      this.screenH = 860;
    }
    try {
      emitter.on<string>(FloatEvents.COMMAND, this.cmdHandler);
    } catch (e) {
      AppLog.warn('Float', '订阅悬浮窗命令事件失败');
    }
    AppLog.info('Float', '悬浮窗宿主初始化：屏幕 ' + this.screenW + '×' + this.screenH + ' px，密度 ' + this.density);
  }

  getDensity(): number {
    return this.density;
  }

  getScreenWidth(): number {
    return this.screenW;
  }

  getScreenHeight(): number {
    return this.screenH;
  }

  barFailureReason(): string {
    return this.barFailReason;
  }

  lyricFailureReason(): string {
    return this.lyricFailReason;
  }

  videoFailureReason(): string {
    return this.videoFailReason;
  }

  resetBarFailure(): void {
    this.barFailed = false;
    this.barFailReason = '';
  }

  resetLyricFailure(): void {
    this.lyricFailed = false;
    this.lyricFailReason = '';
  }

  resetVideoFailure(): void {
    this.videoFailed = false;
    this.videoFailReason = '';
  }

  isBarShown(): boolean {
    return this.barShown;
  }

  isLyricShown(): boolean {
    return this.lyricShown;
  }

  isVideoMiniShown(): boolean {
    return this.videoShown;
  }

  private vpToPx(vp: number): number {
    return Math.max(1, Math.round(vp * this.density));
  }

  private barSizePx(): WindowPoint {
    const out: WindowPoint = { x: this.vpToPx(FLOAT_BAR_WINDOW_W), y: this.vpToPx(FLOAT_BAR_WINDOW_H) };
    return out;
  }

  private lyricSizePx(): WindowPoint {
    const out: WindowPoint = { x: this.vpToPx(LYRIC_WINDOW_W), y: this.vpToPx(LYRIC_WINDOW_H) };
    return out;
  }

  getBarWindowSizePx(): WindowPoint {
    return this.barSizePx();
  }

  getLyricWindowSizePx(): WindowPoint {
    return this.lyricSizePx();
  }

  // Makes the window background transparent. Must run AFTER setUIContent(): before the
  // content is loaded the call is ignored and the window keeps its opaque default
  // background (#FFF0F0F0 in light mode), which is what produced the white card backdrop.
  private applyTransparentBackground(win: window.Window, when: string): void {
    try {
      win.setWindowBackgroundColor('#00000000');
      if (!this.bgWarned) {
        this.bgWarned = true;
        AppLog.info('Float', '悬浮窗背景已设为透明（' + when + '）');
      }
    } catch (e) {
      AppLog.warn('Float', '设置悬浮窗透明背景失败（' + when + '）：' + floatErrText(e as Object));
    }
  }

  // Shapes the window like the card it contains: rounded corners matching the card radius and
  // no system window shadow. The card now fills the entire window (no transparent ring), so
  // this is what makes the visible window outline equal to the rounded card outline — the old
  // clipped-shadow / default window decoration ring showed up as an outer rectangle.
  // Must run after setUIContent(); failures are non-fatal and logged once.
  private applyWindowShape(win: window.Window, radiusVp: number, when: string): void {
    try {
      const rounded: Promise<void> = win.setWindowCornerRadius(radiusVp);
      if (rounded !== undefined && rounded !== null) {
        rounded.catch((err: BusinessError) => {
          if (!this.shapeWarned) {
            this.shapeWarned = true;
            AppLog.warn('Float', '设置悬浮窗圆角失败（' + when + '）：' + floatErrText(err as Object));
          }
        });
      }
    } catch (e) {
      if (!this.shapeWarned) {
        this.shapeWarned = true;
        AppLog.warn('Float', '设置悬浮窗圆角失败（' + when + '）：' + floatErrText(e as Object));
      }
    }
    try {
      win.setWindowShadowRadius(0);
    } catch (e) {
      if (!this.shapeWarned) {
        this.shapeWarned = true;
        AppLog.warn('Float', '关闭悬浮窗阴影失败（' + when + '）：' + floatErrText(e as Object));
      }
    }
    // setWindowShadowEnabled is documented for main windows, so a rejection on a floating
    // window is expected and harmless; some desktop builds honour it for floating windows
    // while ignoring setWindowShadowRadius(0). The shadowless mask applied after showWindow
    // is the authoritative fallback.
    try {
      const noShadow: Promise<void> = win.setWindowShadowEnabled(false);
      if (noShadow !== undefined && noShadow !== null) {
        noShadow.then(() => {
          if (!this.shadowOffLogged) {
            this.shadowOffLogged = true;
            AppLog.info('Float', '已通过 setWindowShadowEnabled(false) 关闭悬浮窗阴影（' + when + '）');
          }
        }).catch((err: BusinessError) => {
          if (!this.shadowWarned) {
            this.shadowWarned = true;
            AppLog.info('Float', 'setWindowShadowEnabled(false) 不适用于悬浮窗（' + when + '）：' +
              floatErrText(err as Object) + '；使用无阴影窗口掩码');
          }
        });
      }
    } catch (e) {
      // API unavailable or unsupported on this platform version.
    }
  }

  // 1.0.8: v1.0.7 passed an all-opaque (all-1) rectangular mask, but KaihongOS still painted the
  // system window shadow (rectangular halo + corner boxes). Per the window appearance guide an
  // *irregular* window mask (containing 0 pixels) disables the window shadow and resets the
  // system corner radius to 0. This builds a mask that is exactly the rounded card outline:
  // pixels outside the rounded corners are 0 (transparent), the rest are 1. The page card fills
  // the window and uses the same corner radius, so the window's visible outline equals the card
  // outline and no rectangular shadow/frame can be drawn around it. 2x2 sub-pixel sampling keeps
  // the corner arcs smooth in a binary mask.
  private buildRoundedMask(w: number, h: number, radiusPx: number): Array<Array<number>> {
    const r: number = Math.max(0, Math.min(radiusPx, Math.min(w, h) / 2));
    const mask: Array<Array<number>> = [];
    for (let y = 0; y < h; y++) {
      const yA: number = y + 0.25;
      const yB: number = y + 0.75;
      const dyA: number = r - Math.min(yA, h - yA);
      const dyB: number = r - Math.min(yB, h - yB);
      const insetA: number = dyA > 0 ? r - Math.sqrt(Math.max(0, r * r - dyA * dyA)) : 0;
      const insetB: number = dyB > 0 ? r - Math.sqrt(Math.max(0, r * r - dyB * dyB)) : 0;
      const leftA: number = insetA;
      const rightA: number = w - insetA;
      const leftB: number = insetB;
      const rightB: number = w - insetB;
      const row: Array<number> = [];
      for (let x = 0; x < w; x++) {
        const xA: number = x + 0.25;
        const xB: number = x + 0.75;
        let inside: number = 0;
        if (xA >= leftA && xA <= rightA) { inside++; }
        if (xB >= leftA && xB <= rightA) { inside++; }
        if (xA >= leftB && xA <= rightB) { inside++; }
        if (xB >= leftB && xB <= rightB) { inside++; }
        row.push(inside >= 2 ? 1 : 0);
      }
      mask.push(row);
    }
    return mask;
  }

  private async applyRoundedWindowMask(win: window.Window, radiusVp: number, size: WindowPoint,
    when: string): Promise<boolean> {
    const radPx: number = Math.max(0, Math.round(radiusVp * this.density));
    const r: window.Rect | null = this.readRect(win);
    const rw: number = r !== null ? Math.round(r.width) : 0;
    const rh: number = r !== null ? Math.round(r.height) : 0;
    const sw: number = Math.round(size.x);
    const sh: number = Math.round(size.y);
    const cands: WindowPoint[] = [];
    if (rw > 0 && rh > 0) { cands.push({ x: rw, y: rh }); }
    if (sw > 0 && sh > 0 && (sw !== rw || sh !== rh)) { cands.push({ x: sw, y: sh }); }
    let lastErr: Object | null = null;
    for (let i = 0; i < cands.length; i++) {
      const w: number = cands[i].x;
      const h: number = cands[i].y;
      try {
        await win.setWindowMask(this.buildRoundedMask(w, h, radPx));
        // The mask already disables the shadow; radius 0 is a harmless reinforcement.
        try {
          win.setWindowShadowRadius(0);
        } catch (e) {
          // ignore
        }
        if (!this.maskApplied) {
          this.maskApplied = true;
          let cornerAfter: number = -1;
          try {
            cornerAfter = win.getWindowCornerRadius();
          } catch (e) {
            cornerAfter = -1;
          }
          AppLog.info('Float', '已应用圆角异形窗口掩码（' + when + '）：' + w + '×' + h + ' px，圆角 ' +
            radPx + ' px，请求 ' + sw + '×' + sh + ' px，系统圆角=' + cornerAfter + ' vp');
        }
        return true;
      } catch (e) {
        lastErr = e as Object;
      }
    }
    if (!this.maskWarned) {
      this.maskWarned = true;
      const msg: string = lastErr !== null ? floatErrText(lastErr) : '窗口尺寸无效';
      AppLog.warn('Float', '应用圆角异形窗口掩码失败（' + when + '）：rect=' + rw + '×' + rh + ' px，请求=' +
        sw + '×' + sh + ' px，圆角=' + radPx + ' px，错误：' + msg +
        '；设备不支持异形窗口，切换为直角铺满模式（卡片铺满整个窗口以遮住系统浅色底板）');
    }
    this.rectMode = true;
    return false;
  }

  // 1.0.9: when the window cannot be shaped (rectMode) the page fills the whole window with
  // square corners, so any system corner radius must be 0 as well; otherwise do not touch the
  // shadow APIs (they return 801 on such devices anyway).
  private applyFallbackShape(win: window.Window, radiusVp: number, when: string): void {
    if (this.rectMode) {
      try {
        const zero: Promise<void> = win.setWindowCornerRadius(0);
        if (zero !== undefined && zero !== null) {
          zero.catch((err: BusinessError) => {
            // non-fatal
          });
        }
      } catch (e) {
        // non-fatal
      }
      return;
    }
    this.applyWindowShape(win, radiusVp, when);
  }

  private async createFloatWindow(name: string, page: string, title: string, radiusVp: number): Promise<window.Window> {
    const ctx: common.UIAbilityContext | null = this.ctx;
    if (ctx === null) {
      throw new Error('悬浮窗上下文不可用');
    }
    // Remove a stale window registered under the same name (e.g. left over from an earlier
    // interrupted run of this process) before creating a new one. findWindow throws when no
    // window with that name exists, so a missing stale window simply falls through.
    try {
      const stale: window.Window = window.findWindow(name);
      AppLog.warn('Float', '发现同名悬浮窗残留，先销毁：' + name);
      await stale.destroyWindow();
    } catch (e) {
      // no stale window (or findWindow unsupported): continue
    }
    const config: window.Configuration = {
      name: name,
      windowType: window.WindowType.TYPE_FLOAT,
      ctx: ctx,
      decorEnabled: false,
      title: title
    };
    const win: window.Window = await window.createWindow(config);
    try {
      try {
        // TYPE_FLOAT windows are not guaranteed to receive touch events unless marked touchable;
        // without this the pages never get onTouch and the window cannot be dragged.
        await win.setWindowTouchable(true);
      } catch (e) {
        AppLog.warn('Float', '设置悬浮窗可触摸失败（将尝试继续）：' + floatErrText(e as Object));
      }
      try {
        await win.setWindowFocusable(false);
      } catch (e) {
        // not fatal
      }
      await win.setUIContent(page);
      // Transparent background must be applied after the content is loaded. Rounding and shadow
      // removal are applied as a rounded irregular-window mask once the final size is known
      // (after resize + show), so the system never keeps a rounded-rect shadow/outline.
      this.applyTransparentBackground(win, '创建后');
      try {
        win.setWindowShadowRadius(0);
      } catch (e) {
        // non-fatal; the irregular mask applied on show disables the shadow
      }
      this.track(win);
      return win;
    } catch (e) {
      // Do not leave an empty, unconfigured window behind when the page could not be loaded.
      try {
        await win.destroyWindow();
      } catch (e2) {
        // ignore cleanup failure
      }
      throw e as Error;
    }
  }

  // Creates the desktop-level video mini window (TYPE_FLOAT). The window is opaque black so
  // the video surface fills it without any system backdrop showing through; rounded corners
  // and no shadow are applied on a best-effort basis.
  private async createVideoFloatWindow(): Promise<window.Window> {
    const ctx: common.UIAbilityContext | null = this.ctx;
    if (ctx === null) {
      throw new Error('悬浮窗上下文不可用');
    }
    try {
      const stale: window.Window = window.findWindow(FloatWindows.VIDEO_NAME);
      AppLog.warn('Float', '发现同名视频小窗残留，先销毁：' + FloatWindows.VIDEO_NAME);
      await stale.destroyWindow();
    } catch (e) {
      // no stale window (or findWindow unsupported): continue
    }
    const config: window.Configuration = {
      name: FloatWindows.VIDEO_NAME,
      windowType: window.WindowType.TYPE_FLOAT,
      ctx: ctx,
      decorEnabled: false,
      title: 'KgdPlayer 视频小窗'
    };
    const win: window.Window = await window.createWindow(config);
    try {
      try {
        await win.setWindowTouchable(true);
      } catch (e) {
        AppLog.warn('Float', '设置视频小窗可触摸失败（将尝试继续）：' + floatErrText(e as Object));
      }
      try {
        await win.setWindowFocusable(false);
      } catch (e) {
        // not fatal
      }
      await win.setUIContent(FloatWindows.VIDEO_PAGE);
      // Opaque black background: must be applied after the content is loaded.
      try {
        win.setWindowBackgroundColor('#000000');
      } catch (e) {
        AppLog.warn('Float', '设置视频小窗黑色背景失败：' + floatErrText(e as Object));
      }
      this.applyVideoWindowShape(win);
      this.track(win);
      return win;
    } catch (e) {
      try {
        await win.destroyWindow();
      } catch (e2) {
        // ignore cleanup failure
      }
      throw e as Error;
    }
  }

  private applyVideoWindowShape(win: window.Window): void {
    try {
      const p: Promise<void> = win.setWindowCornerRadius(VIDEO_MINI_RADIUS);
      if (p !== undefined && p !== null) {
        p.catch((err: BusinessError) => {
          AppLog.warn('Float', '设置视频小窗圆角失败：' + floatErrText(err as Object));
        });
      }
    } catch (e) {
      // non-fatal
    }
    try {
      win.setWindowShadowRadius(0);
    } catch (e) {
      // non-fatal
    }
    try {
      const ns: Promise<void> = win.setWindowShadowEnabled(false);
      if (ns !== undefined && ns !== null) {
        ns.catch((err: BusinessError) => {
          // expected on platforms that only support it for the main window
        });
      }
    } catch (e) {
      // non-fatal
    }
  }

  // Current (or default) pixel size of the video mini window, clamped to the desktop.
  private videoSizePx(state: PersistedWindowState): WindowPoint {
    const minW: number = this.vpToPx(VIDEO_MINI_MIN_W);
    const minH: number = this.vpToPx(VIDEO_MINI_MIN_H);
    let w: number = this.vpToPx(VIDEO_MINI_WINDOW_W);
    let h: number = this.vpToPx(VIDEO_MINI_WINDOW_H);
    if (state.hasVideo && state.videoW >= minW && state.videoH >= minH) {
      w = state.videoW;
      h = state.videoH;
    }
    const maxW: number = Math.min(this.screenW - 2 * 8, this.vpToPx(VIDEO_MINI_MAX_W));
    const maxH: number = Math.min(this.screenH - 2 * 8, this.vpToPx(VIDEO_MINI_MAX_H));
    if (w > maxW) { w = Math.max(minW, maxW); }
    if (h > maxH) { h = Math.max(minH, maxH); }
    const out: WindowPoint = { x: Math.round(w), y: Math.round(h) };
    return out;
  }

  private async destroyFloatWindow(win: window.Window, label: string): Promise<void> {
    this.untrack(win);
    try {
      await win.destroyWindow();
    } catch (e) {
      AppLog.warn('Float', '销毁悬浮窗失败（' + label + '）：' + floatErrText(e as Object));
    }
  }

  private async resizeWindow(win: window.Window, w: number, h: number): Promise<boolean> {
    try {
      await win.resize(w, h);
      return true;
    } catch (e) {
      AppLog.warn('Float', '调整悬浮窗尺寸失败：' + floatErrText(e as Object));
      return false;
    }
  }

  private async moveWindow(win: window.Window, pt: WindowPoint): Promise<boolean> {
    try {
      await win.moveWindowToGlobal(pt.x, pt.y);
      return true;
    } catch (e) {
      // moveWindowToGlobal needs API 13+; fall back to moveWindowTo (also px based).
    }
    try {
      await win.moveWindowTo(pt.x, pt.y);
      return true;
    } catch (e) {
      AppLog.warn('Float', '移动悬浮窗失败：' + floatErrText(e as Object));
      return false;
    }
  }

  private readRect(win: window.Window): window.Rect | null {
    try {
      const props: window.WindowProperties = win.getWindowProperties();
      if (props !== undefined && props.windowRect !== undefined) {
        return props.windowRect;
      }
    } catch (e) {
      // ignore
    }
    return null;
  }

  // Captures the current on-screen rectangles into the persisted state (px).
  captureInto(state: PersistedWindowState): void {
    if (this.barWin !== null) {
      const r: window.Rect | null = this.readRect(this.barWin);
      if (r !== null && this.barShown) {
        state.barX = Math.round(r.left);
        state.barY = Math.round(r.top);
        state.hasBar = true;
      }
    }
    if (this.lyricWin !== null) {
      const r: window.Rect | null = this.readRect(this.lyricWin);
      if (r !== null && this.lyricShown) {
        state.lyricX = Math.round(r.left);
        state.lyricY = Math.round(r.top);
        state.hasLyric = true;
      }
    }
    if (this.videoWin !== null && this.videoShown) {
      const r: window.Rect | null = this.readRect(this.videoWin);
      if (r !== null) {
        state.videoX = Math.round(r.left);
        state.videoY = Math.round(r.top);
        if (r.width > 0 && r.height > 0) {
          state.videoW = Math.round(r.width);
          state.videoH = Math.round(r.height);
        }
        state.hasVideo = true;
      }
    }
  }

  showBar(snap: FloatBarSnapshot, state: PersistedWindowState): Promise<boolean> {
    this.barSnapshot = snap;
    return this.runExclusive<boolean>((): Promise<boolean> => this.doShowBar(snap, state));
  }

  private async doShowBar(snap: FloatBarSnapshot, state: PersistedWindowState): Promise<boolean> {
    if (this.disposed || this.barFailed) { return false; }
    this.barSnapshot = snap;
    if (this.barShown && this.barWin !== null) {
      this.emitBar(false);
      return true;
    }
    let win: window.Window | null = this.barWin;
    if (win === null) {
      try {
        win = await this.createFloatWindow(FloatWindows.BAR_NAME, FloatWindows.BAR_PAGE, 'KgdPlayer 悬浮小条',
          FLOAT_BAR_RADIUS);
        this.barWin = win;
        AppLog.info('Float', '已创建系统悬浮小条窗口（TYPE_FLOAT）');
      } catch (e) {
        const reason: string = floatErrText(e as Object);
        this.barFailed = true;
        this.barFailReason = reason;
        AppLog.error('Float', '创建系统悬浮小条失败：' + reason + '；将降级为应用内悬浮小条');
        return false;
      }
    }
    const size: WindowPoint = this.barSizePx();
    const def: WindowPoint = defaultBarPosition(this.screenW, this.screenH, size.x, size.y);
    const pos: WindowPoint = resolveWindowPosition(state.hasBar, state.barX, state.barY, def, size.x, size.y,
      this.screenW, this.screenH);
    try {
      await this.resizeWindow(win, size.x, size.y);
      await this.moveWindow(win, pos);
      await win.showWindow();
      // Re-assert transparency right after the window is shown.
      this.applyTransparentBackground(win, '显示后');
      // 1.0.8: apply a rounded irregular-window mask (corner pixels transparent). On KaihongOS
      // the previous all-opaque mask still left the system shadow; a genuinely irregular mask
      // makes the system disable the window shadow and drop the system corner radius (the page
      // card draws the same rounded outline on a transparent background).
      const maskedBar: boolean = await this.applyRoundedWindowMask(win, FLOAT_BAR_RADIUS, size, '显示后');
      if (!maskedBar) {
        this.applyFallbackShape(win, FLOAT_BAR_RADIUS, '显示后');
      }
      this.barShown = true;
      state.barX = pos.x;
      state.barY = pos.y;
      state.hasBar = true;
      AppLog.info('Float', '显示系统悬浮小条：' + pos.x + ',' + pos.y + ' 尺寸 ' + size.x + '×' + size.y + ' px');
      this.emitBar(true);
      return true;
    } catch (e) {
      const reason: string = floatErrText(e as Object);
      this.barFailed = true;
      this.barFailReason = reason;
      this.barShown = false;
      const bad: window.Window | null = this.barWin;
      this.barWin = null;
      if (bad !== null) {
        await this.destroyFloatWindow(bad, '小条显示失败');
      }
      AppLog.error('Float', '显示系统悬浮小条失败：' + reason);
      return false;
    }
  }

  hideBar(state: PersistedWindowState): Promise<void> {
    return this.runExclusive<void>((): Promise<void> => this.doHideBar(state));
  }

  private async doHideBar(state: PersistedWindowState): Promise<void> {
    const win: window.Window | null = this.barWin;
    if (win === null) {
      this.barShown = false;
      return;
    }
    if (this.barShown) {
      const r: window.Rect | null = this.readRect(win);
      if (r !== null) {
        state.barX = Math.round(r.left);
        state.barY = Math.round(r.top);
        state.hasBar = true;
      }
    }
    this.barShown = false;
    this.barWin = null;
    this.lastBarJson = '';
    await this.destroyFloatWindow(win, '小条');
    AppLog.info('Float', '已收起并销毁系统悬浮小条');
  }

  // ---- desktop-level video mini window (TYPE_FLOAT) ----

  showVideoMini(snap: VideoMiniSnapshot, state: PersistedWindowState): Promise<boolean> {
    this.videoSnapshot = snap;
    return this.runExclusive<boolean>((): Promise<boolean> => this.doShowVideoMini(snap, state));
  }

  private async doShowVideoMini(snap: VideoMiniSnapshot, state: PersistedWindowState): Promise<boolean> {
    if (this.disposed || this.videoFailed) { return false; }
    this.videoSnapshot = snap;
    if (this.videoShown && this.videoWin !== null) {
      this.emitVideo(false);
      return true;
    }
    let win: window.Window | null = this.videoWin;
    if (win === null) {
      try {
        win = await this.createVideoFloatWindow();
        this.videoWin = win;
        AppLog.info('Float', '已创建桌面级视频小窗窗口（TYPE_FLOAT）');
      } catch (e) {
        const reason: string = floatErrText(e as Object);
        this.videoFailed = true;
        this.videoFailReason = reason;
        AppLog.error('Float', '创建桌面级视频小窗失败：' + reason + '；将降级为应用内小窗');
        return false;
      }
    }
    const size: WindowPoint = this.videoSizePx(state);
    const def: WindowPoint = defaultVideoPosition(this.screenW, this.screenH, size.x, size.y);
    const pos: WindowPoint = resolveWindowPosition(state.hasVideo, state.videoX, state.videoY, def, size.x, size.y,
      this.screenW, this.screenH);
    try {
      await this.resizeWindow(win, size.x, size.y);
      await this.moveWindow(win, pos);
      await win.showWindow();
      try {
        win.setWindowBackgroundColor('#000000');
      } catch (e) {
        // non-fatal
      }
      this.applyVideoWindowShape(win);
      this.videoShown = true;
      state.videoX = pos.x;
      state.videoY = pos.y;
      state.videoW = size.x;
      state.videoH = size.y;
      state.hasVideo = true;
      AppLog.info('Float', '显示桌面级视频小窗：' + pos.x + ',' + pos.y + ' 尺寸 ' + size.x + '×' + size.y + ' px');
      this.emitVideo(true);
      return true;
    } catch (e) {
      const reason: string = floatErrText(e as Object);
      this.videoFailed = true;
      this.videoFailReason = reason;
      this.videoShown = false;
      const bad: window.Window | null = this.videoWin;
      this.videoWin = null;
      if (bad !== null) {
        await this.destroyFloatWindow(bad, '视频小窗显示失败');
      }
      AppLog.error('Float', '显示桌面级视频小窗失败：' + reason);
      return false;
    }
  }

  hideVideoMini(state: PersistedWindowState): Promise<void> {
    return this.runExclusive<void>((): Promise<void> => this.doHideVideoMini(state));
  }

  private async doHideVideoMini(state: PersistedWindowState): Promise<void> {
    const win: window.Window | null = this.videoWin;
    if (win === null) {
      this.videoShown = false;
      return;
    }
    if (this.videoShown) {
      const r: window.Rect | null = this.readRect(win);
      if (r !== null) {
        state.videoX = Math.round(r.left);
        state.videoY = Math.round(r.top);
        if (r.width > 0 && r.height > 0) {
          state.videoW = Math.round(r.width);
          state.videoH = Math.round(r.height);
        }
        state.hasVideo = true;
      }
    }
    this.videoShown = false;
    this.videoWin = null;
    this.lastVideoJson = '';
    await this.destroyFloatWindow(win, '视频小窗');
    AppLog.info('Float', '已收起并销毁桌面级视频小窗');
  }

  pushVideoMini(snap: VideoMiniSnapshot): void {
    this.videoSnapshot = snap;
    if (this.videoShown) {
      this.emitVideo(false);
    }
  }

  emitVideo(force: boolean): void {
    const snap: VideoMiniSnapshot | null = this.videoSnapshot;
    if (snap === null) { return; }
    let json: string = '';
    try {
      json = JSON.stringify(snap);
    } catch (e) {
      return;
    }
    if (!force && json === this.lastVideoJson) { return; }
    this.lastVideoJson = json;
    try {
      emitter.emit<string>(FloatEvents.VIDEO_STATE, { data: json });
    } catch (e) {
      // The page may not be subscribed yet; it requests the state again on appear.
    }
  }

  // TYPE_FLOAT windows are already top-most; keep the explicit toggle best-effort so devices
  // that support setWindowTopmost on floating windows can honour the switch as well.
  async setVideoTopmost(on: boolean): Promise<void> {
    const win: window.Window | null = this.videoWin;
    if (win === null) { return; }
    try {
      await win.setWindowTopmost(on);
      AppLog.info('Float', '视频小窗置顶状态：' + (on ? '已置顶' : '已取消置顶'));
    } catch (e) {
      AppLog.warn('Float', '设置视频小窗置顶状态失败（TYPE_FLOAT 本身保持置顶）：' + floatErrText(e as Object));
    }
  }

  showLyrics(snap: DesktopLyricSnapshot, state: PersistedWindowState): Promise<boolean> {
    this.lyricSnapshot = snap;
    return this.runExclusive<boolean>((): Promise<boolean> => this.doShowLyrics(snap, state));
  }

  private async doShowLyrics(snap: DesktopLyricSnapshot, state: PersistedWindowState): Promise<boolean> {
    if (this.disposed || this.lyricFailed) { return false; }
    this.lyricSnapshot = snap;
    if (this.lyricShown && this.lyricWin !== null) {
      this.emitLyric(false);
      return true;
    }
    let win: window.Window | null = this.lyricWin;
    if (win === null) {
      try {
        win = await this.createFloatWindow(FloatWindows.LYRIC_NAME, FloatWindows.LYRIC_PAGE, 'KgdPlayer 桌面歌词',
          LYRIC_RADIUS);
        this.lyricWin = win;
        AppLog.info('Float', '已创建系统桌面歌词窗口（TYPE_FLOAT）');
      } catch (e) {
        const reason: string = floatErrText(e as Object);
        this.lyricFailed = true;
        this.lyricFailReason = reason;
        AppLog.error('Float', '创建系统桌面歌词窗口失败：' + reason + '；将降级为应用内歌词浮层');
        return false;
      }
    }
    const size: WindowPoint = this.lyricSizePx();
    const def: WindowPoint = defaultLyricPosition(this.screenW, this.screenH, size.x, size.y);
    const pos: WindowPoint = resolveWindowPosition(state.hasLyric, state.lyricX, state.lyricY, def, size.x, size.y,
      this.screenW, this.screenH);
    try {
      await this.resizeWindow(win, size.x, size.y);
      await this.moveWindow(win, pos);
      await win.showWindow();
      this.applyTransparentBackground(win, '显示后');
      // 1.0.8: rounded irregular-window mask disables the system window shadow (see doShowBar).
      const maskedLyric: boolean = await this.applyRoundedWindowMask(win, LYRIC_RADIUS, size, '显示后');
      if (!maskedLyric) {
        this.applyFallbackShape(win, LYRIC_RADIUS, '显示后');
      }
      this.lyricShown = true;
      state.lyricX = pos.x;
      state.lyricY = pos.y;
      state.hasLyric = true;
      AppLog.info('Float', '显示系统桌面歌词：' + pos.x + ',' + pos.y + ' 尺寸 ' + size.x + '×' + size.y + ' px');
      this.emitLyric(true);
      return true;
    } catch (e) {
      const reason: string = floatErrText(e as Object);
      this.lyricFailed = true;
      this.lyricFailReason = reason;
      this.lyricShown = false;
      const bad: window.Window | null = this.lyricWin;
      this.lyricWin = null;
      if (bad !== null) {
        await this.destroyFloatWindow(bad, '歌词显示失败');
      }
      AppLog.error('Float', '显示系统桌面歌词失败：' + reason);
      return false;
    }
  }

  hideLyrics(state: PersistedWindowState): Promise<void> {
    return this.runExclusive<void>((): Promise<void> => this.doHideLyrics(state));
  }

  private async doHideLyrics(state: PersistedWindowState): Promise<void> {
    const win: window.Window | null = this.lyricWin;
    if (win === null) {
      this.lyricShown = false;
      return;
    }
    if (this.lyricShown) {
      const r: window.Rect | null = this.readRect(win);
      if (r !== null) {
        state.lyricX = Math.round(r.left);
        state.lyricY = Math.round(r.top);
        state.hasLyric = true;
      }
    }
    this.lyricShown = false;
    this.lyricWin = null;
    this.lastLyricJson = '';
    await this.destroyFloatWindow(win, '桌面歌词');
    AppLog.info('Float', '已收起并销毁系统桌面歌词窗口');
  }

  pushBar(snap: FloatBarSnapshot): void {
    this.barSnapshot = snap;
    if (this.barShown) {
      this.emitBar(false);
    }
  }

  pushLyrics(snap: DesktopLyricSnapshot): void {
    this.lyricSnapshot = snap;
    if (this.lyricShown) {
      this.emitLyric(false);
    }
  }

  private emitBar(force: boolean): void {
    const snap: FloatBarSnapshot | null = this.barSnapshot;
    if (snap === null) { return; }
    snap.squareCorners = this.rectMode;
    let json: string = '';
    try {
      json = JSON.stringify(snap);
    } catch (e) {
      return;
    }
    if (!force && json === this.lastBarJson) { return; }
    this.lastBarJson = json;
    try {
      emitter.emit<string>(FloatEvents.BAR_STATE, { data: json });
    } catch (e) {
      // The page may not be subscribed yet; it requests the state again on appear.
    }
  }

  private emitLyric(force: boolean): void {
    const snap: DesktopLyricSnapshot | null = this.lyricSnapshot;
    if (snap === null) { return; }
    snap.squareCorners = this.rectMode;
    let json: string = '';
    try {
      json = JSON.stringify(snap);
    } catch (e) {
      return;
    }
    if (!force && json === this.lastLyricJson) { return; }
    this.lastLyricJson = json;
    try {
      emitter.emit<string>(FloatEvents.LYRIC_STATE, { data: json });
    } catch (e) {
      // The page may not be subscribed yet; it requests the state again on appear.
    }
  }

  // Destroys both floating windows (used when the main page goes away).
  dispose(): Promise<void> {
    this.disposed = true;
    try {
      emitter.off<string>(FloatEvents.COMMAND, this.cmdHandler);
    } catch (e) {
      // ignore
    }
    return this.runExclusive<void>((): Promise<void> => this.doDispose());
  }

  private async doDispose(): Promise<void> {
    const bar: window.Window | null = this.barWin;
    const lyric: window.Window | null = this.lyricWin;
    const video: window.Window | null = this.videoWin;
    this.barWin = null;
    this.lyricWin = null;
    this.videoWin = null;
    this.barShown = false;
    this.lyricShown = false;
    this.videoShown = false;
    this.lastBarJson = '';
    this.lastLyricJson = '';
    this.lastVideoJson = '';
    if (bar !== null) {
      await this.destroyFloatWindow(bar, '退出-小条');
    }
    if (lyric !== null) {
      await this.destroyFloatWindow(lyric, '退出-歌词');
    }
    if (video !== null) {
      await this.destroyFloatWindow(video, '退出-视频小窗');
    }
    AppLog.info('Float', '悬浮窗宿主已释放');
  }
}
