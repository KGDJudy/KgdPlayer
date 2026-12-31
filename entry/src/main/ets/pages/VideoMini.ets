// Desktop-level video mini window (WindowType.TYPE_FLOAT, top-most, owned by FloatingHost).
// It is independent from the app's main window: the main window can be minimized while this
// window stays on the desktop and keeps playing. The video frames are rendered by the native
// player onto the XComponent surface of this page; the page reports the surface id / size and
// the window geometry to the main page through the in-process emitter so the main page can
// re-attach the engine surface and persist the position / size.
//
// Dragging: the header area moves the window itself from touch coordinates
// (TouchObject.displayX/Y in vp -> global px via the display density) with
// Window.moveWindowToGlobal(), clamped to the desktop; the resize grip at the bottom-right
// resizes the window (16:9, minimum 240x135 vp) with Window.resize().

import { window, display } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { BusinessError, emitter } from '@kit.BasicServicesKit';
import {
  VideoMiniSnapshot, FloatCommands, FloatEvents, FloatWindows, WindowPoint,
  createDefaultVideoMiniSnapshot, serializeFloatCommand, serializeVideoGeometry, serializeVideoSurface,
  clampCoord, dragWindowTo,
  VIDEO_MINI_MIN_W, VIDEO_MINI_MIN_H, VIDEO_MINI_MAX_W, VIDEO_MINI_MAX_H, VIDEO_MINI_RADIUS
} from '../floating/FloatingProtocol';

class MiniSurfaceController extends XComponentController {
  handler: ((surfaceId: string) => void) | null = null;

  onSurfaceCreated(surfaceId: string): void {
    const h: ((surfaceId: string) => void) | null = this.handler;
    if (h !== null && surfaceId !== undefined && surfaceId.length > 0) {
      h(surfaceId);
    }
  }
}

@Entry
@Component
struct VideoMini {
  @State snap: VideoMiniSnapshot = createDefaultVideoMiniSnapshot();
  @State viewW: number = 480;
  @State viewH: number = 270;
  private win: window.Window | null = null;
  private xController: MiniSurfaceController = new MiniSurfaceController();
  private density: number = 1;
  private screenW: number = 1280;
  private screenH: number = 800;
  private surfaceId: string = '';
  private surfacePxW: number = 0;
  private surfacePxH: number = 0;
  private lastSentSid: string = '';
  private lastSentW: number = 0;
  private lastSentH: number = 0;
  private miniFocusRequested: boolean = false;
  private surfaceRetry: number = 0;
  // drag state (global px)
  private dragging: boolean = false;
  private dragWin: window.Window | null = null;
  private dragStartLeft: number = 0;
  private dragStartTop: number = 0;
  private dragTouchX: number = 0;
  private dragTouchY: number = 0;
  private dragFinalX: number = 0;
  private dragFinalY: number = 0;
  private dragW: number = 0;
  private dragH: number = 0;
  // resize state (global px)
  private resizing: boolean = false;
  private resizeWin: window.Window | null = null;
  private resizeLeft: number = 0;
  private resizeTop: number = 0;
  private resizeStartW: number = 0;
  private resizeStartH: number = 0;
  private resizeTouchX: number = 0;
  private resizeTouchY: number = 0;
  private resizeFinalW: number = 0;
  private resizeFinalH: number = 0;
  private resizeFinalX: number = 0;
  private resizeFinalY: number = 0;

  private stateHandler: (ev: emitter.GenericEventData<string>) => void = (ev: emitter.GenericEventData<string>): void => {
    const payload: string | undefined = ev.data;
    if (payload === undefined || payload.length === 0) { return; }
    try {
      this.snap = JSON.parse(payload) as VideoMiniSnapshot;
    } catch (e) {
      // ignore malformed snapshots
    }
  };

  aboutToAppear(): void {
    this.readDisplay();
    this.resolveOwnWindow();
    this.xController.handler = (surfaceId: string): void => {
      this.onSurface(surfaceId, true);
    };
    try {
      emitter.on<string>(FloatEvents.VIDEO_STATE, this.stateHandler);
    } catch (e) {
      // ignore
    }
    this.send(FloatCommands.REQUEST_VIDEO_STATE);
    this.ensureMiniFocus();
  }

  aboutToDisappear(): void {
    this.xController.handler = null;
    try {
      emitter.off<string>(FloatEvents.VIDEO_STATE, this.stateHandler);
    } catch (e) {
      // ignore
    }
  }

  private readDisplay(): void {
    try {
      const d: display.Display = display.getDefaultDisplaySync();
      this.density = d.densityPixels !== undefined && d.densityPixels > 0 ? d.densityPixels : 1;
      this.screenW = d.width !== undefined && d.width > 0 ? d.width : 1280;
      this.screenH = d.height !== undefined && d.height > 0 ? d.height : 800;
    } catch (e) {
      this.density = 1;
      this.screenW = 1280;
      this.screenH = 800;
    }
  }

  private async resolveOwnWindow(): Promise<void> {
    if (this.win !== null) { return; }
    try {
      this.win = window.findWindow(FloatWindows.VIDEO_NAME);
      return;
    } catch (e) {
      this.win = null;
    }
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const w: window.Window = await window.getLastWindow(ctx);
      const props: window.WindowProperties = w.getWindowProperties();
      if (props.name !== undefined && props.name === FloatWindows.VIDEO_NAME) {
        this.win = w;
      }
    } catch (e) {
      this.win = null;
    }
  }

  private resolveWin(): window.Window | null {
    let w: window.Window | null = this.win;
    if (w === null) {
      try {
        w = window.findWindow(FloatWindows.VIDEO_NAME);
        this.win = w;
      } catch (e) {
        w = null;
      }
    }
    return w;
  }

  private send(cmd: string): void {
    try {
      emitter.emit<string>(FloatEvents.COMMAND, { data: serializeFloatCommand(cmd) });
    } catch (e) {
      // ignore
    }
  }

  // Best-effort keyboard focus for Enter-to-fullscreen inside the floating window.
  private ensureMiniFocus(): void {
    if (this.miniFocusRequested) { return; }
    this.miniFocusRequested = true;
    setTimeout(() => {
      try {
        focusControl.requestFocus('kgdMiniRoot');
      } catch (e) {
        // focus request is best-effort
      }
    }, 80);
  }

  // Enter (main keyboard / numpad) while the mini window has focus expands it to fullscreen.
  private onMiniKeyEvent(event: KeyEvent): void {
    if (event.type !== KeyType.Down) { return; }
    const code: number = event.keyCode;
    if (code === 2054 || code === 2119) {
      this.send(FloatCommands.VIDEO_EXPAND);
      try {
        event.stopPropagation();
      } catch (e) {
        // ignore
      }
    }
  }

  private sendGeometry(cmd: string, x: number, y: number, w: number, h: number): void {
    try {
      emitter.emit<string>(FloatEvents.COMMAND, { data: serializeVideoGeometry(cmd, x, y, w, h) });
    } catch (e) {
      // ignore
    }
  }

  // ------------------------------------------------------------------ surface reporting

  private onSurface(surfaceId: string, force: boolean): void {
    if (surfaceId === undefined || surfaceId.length === 0) { return; }
    this.surfaceId = surfaceId;
    this.reportSurface(force);
  }

  private reportSurface(force: boolean): void {
    if (this.surfaceId.length === 0) { return; }
    let w: number = Math.round(this.viewW * this.density);
    let h: number = Math.round(this.viewH * this.density);
    if (w <= 0 || h <= 0) {
      try {
        const win: window.Window | null = this.resolveWin();
        if (win !== null) {
          const r: window.Rect = win.getWindowProperties().windowRect;
          if (r !== undefined && r !== null && r.width > 0 && r.height > 0) {
            w = Math.round(r.width);
            h = Math.round(r.height);
          }
        }
      } catch (e) {
        // keep view size
      }
    }
    if (w <= 0 || h <= 0) { return; }
    this.surfacePxW = w;
    this.surfacePxH = h;
    if (!force && this.surfaceId === this.lastSentSid && w === this.lastSentW && h === this.lastSentH) { return; }
    this.lastSentSid = this.surfaceId;
    this.lastSentW = w;
    this.lastSentH = h;
    try {
      emitter.emit<string>(FloatEvents.COMMAND, { data: serializeVideoSurface(this.surfaceId, w, h) });
    } catch (e) {
      // ignore
    }
  }

  private tryPollSurface(): void {
    let id: string = '';
    try {
      id = this.xController.getXComponentSurfaceId();
    } catch (e) {
      id = '';
    }
    if (id.length > 0) {
      this.onSurface(id, false);
      return;
    }
    if (this.surfaceRetry < 40) {
      this.surfaceRetry++;
      setTimeout(() => {
        this.tryPollSurface();
      }, 120);
    }
  }

  private onSurfaceArea(wVp: number, hVp: number): void {
    if (wVp > 0) { this.viewW = wVp; }
    if (hVp > 0) { this.viewH = hVp; }
    this.reportSurface(false);
  }

  private lengthToNumber(v: Length): number {
    if (typeof v === 'number') {
      return v as number;
    }
    const n: number = parseFloat(`${v}`);
    return isNaN(n) ? 0 : n;
  }

  // ------------------------------------------------------------------ window geometry

  private touchPoint(event: TouchEvent): WindowPoint | null {
    const list: TouchObject[] = event.touches !== undefined && event.touches.length > 0 ?
      event.touches : event.changedTouches;
    if (list === undefined || list.length === 0) { return null; }
    const t: TouchObject = list[0];
    let vx: number = t.displayX;
    let vy: number = t.displayY;
    if (typeof vx !== 'number' || typeof vy !== 'number' || isNaN(vx) || isNaN(vy)) {
      vx = t.windowX;
      vy = t.windowY;
    }
    if (typeof vx !== 'number' || typeof vy !== 'number' || isNaN(vx) || isNaN(vy)) { return null; }
    const p: WindowPoint = { x: vx * this.density, y: vy * this.density };
    return p;
  }

  private moveTo(w: window.Window, x: number, y: number): void {
    try {
      const p: Promise<void> = w.moveWindowToGlobal(x, y);
      if (p !== undefined && p !== null) {
        p.catch((err: BusinessError) => {
          try {
            const p2: Promise<void> = w.moveWindowTo(x, y);
            if (p2 !== undefined && p2 !== null) {
              p2.catch((err2: BusinessError) => {
                // ignore
              });
            }
          } catch (e) {
            // ignore
          }
        });
      }
    } catch (e) {
      try {
        const p3: Promise<void> = w.moveWindowTo(x, y);
        if (p3 !== undefined && p3 !== null) {
          p3.catch((err3: BusinessError) => {
            // ignore
          });
        }
      } catch (e2) {
        // ignore
      }
    }
  }

  private readRect(w: window.Window): window.Rect | null {
    try {
      const r: window.Rect = w.getWindowProperties().windowRect;
      if (r !== undefined && r !== null) { return r; }
    } catch (e) {
      // ignore
    }
    return null;
  }

  // ---- drag (header bar) ----

  private onHeaderTouch(event: TouchEvent): void {
    if (event.type === TouchType.Down) {
      this.beginDrag(event);
    } else if (event.type === TouchType.Move) {
      this.updateDrag(event);
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.endDrag(event, event.type === TouchType.Cancel);
    }
  }

  private beginDrag(event: TouchEvent): void {
    this.dragging = false;
    const pt: WindowPoint | null = this.touchPoint(event);
    const w: window.Window | null = this.resolveWin();
    if (pt === null || w === null) { return; }
    const r: window.Rect | null = this.readRect(w);
    if (r === null) { return; }
    this.dragWin = w;
    this.dragStartLeft = r.left;
    this.dragStartTop = r.top;
    this.dragW = r.width;
    this.dragH = r.height;
    this.dragTouchX = pt.x;
    this.dragTouchY = pt.y;
    this.dragFinalX = Math.round(r.left);
    this.dragFinalY = Math.round(r.top);
    this.dragging = true;
  }

  private updateDrag(event: TouchEvent): void {
    if (!this.dragging) { return; }
    const w: window.Window | null = this.dragWin;
    const pt: WindowPoint | null = this.touchPoint(event);
    if (w === null || pt === null) { return; }
    const pos: WindowPoint = dragWindowTo(this.dragStartLeft, this.dragStartTop,
      pt.x - this.dragTouchX, pt.y - this.dragTouchY, this.dragW, this.dragH, this.screenW, this.screenH);
    if (pos.x === this.dragFinalX && pos.y === this.dragFinalY) { return; }
    this.dragFinalX = pos.x;
    this.dragFinalY = pos.y;
    this.moveTo(w, pos.x, pos.y);
  }

  private endDrag(event: TouchEvent, cancelled: boolean): void {
    if (!this.dragging) { return; }
    const w: window.Window | null = this.dragWin;
    this.dragging = false;
    this.dragWin = null;
    if (cancelled || w === null) { return; }
    const pt: WindowPoint | null = this.touchPoint(event);
    if (pt !== null) {
      const pos: WindowPoint = dragWindowTo(this.dragStartLeft, this.dragStartTop,
        pt.x - this.dragTouchX, pt.y - this.dragTouchY, this.dragW, this.dragH, this.screenW, this.screenH);
      this.dragFinalX = pos.x;
      this.dragFinalY = pos.y;
      this.moveTo(w, pos.x, pos.y);
    }
    this.sendGeometry(FloatCommands.VIDEO_DRAG_END, this.dragFinalX, this.dragFinalY, this.dragW, this.dragH);
  }

  // ---- resize (bottom-right grip) ----

  private onResizeTouch(event: TouchEvent): void {
    if (event.type === TouchType.Down) {
      this.beginResize(event);
    } else if (event.type === TouchType.Move) {
      this.updateResize(event);
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.endResize(event, event.type === TouchType.Cancel);
    }
  }

  private beginResize(event: TouchEvent): void {
    this.resizing = false;
    const pt: WindowPoint | null = this.touchPoint(event);
    const w: window.Window | null = this.resolveWin();
    if (pt === null || w === null) { return; }
    const r: window.Rect | null = this.readRect(w);
    if (r === null) { return; }
    this.resizeWin = w;
    this.resizeLeft = r.left;
    this.resizeTop = r.top;
    this.resizeStartW = r.width;
    this.resizeStartH = r.height;
    this.resizeFinalW = Math.round(r.width);
    this.resizeFinalH = Math.round(r.height);
    this.resizeFinalX = Math.round(r.left);
    this.resizeFinalY = Math.round(r.top);
    this.resizeTouchX = pt.x;
    this.resizeTouchY = pt.y;
    this.resizing = true;
  }

  private applyResizeSize(w: window.Window, wpx: number, hpx: number): void {
    const r: window.Rect | null = this.readRect(w);
    const left: number = r !== null ? r.left : this.resizeLeft;
    const top: number = r !== null ? r.top : this.resizeTop;
    try {
      const p: Promise<void> = w.resize(wpx, hpx);
      if (p !== undefined && p !== null) {
        p.catch((err: BusinessError) => {
          // ignore single resize failure
        });
      }
    } catch (e) {
      // ignore
    }
    // Keep the right / bottom edge inside the desktop after growing.
    const maxX: number = Math.max(0, this.screenW - wpx);
    const maxY: number = Math.max(0, this.screenH - hpx);
    const nx: number = clampCoord(Math.round(left), 0, maxX);
    const ny: number = clampCoord(Math.round(top), 0, maxY);
    if (nx !== Math.round(left) || ny !== Math.round(top)) {
      this.moveTo(w, nx, ny);
    }
    this.resizeFinalX = nx;
    this.resizeFinalY = ny;
  }

  private updateResize(event: TouchEvent): void {
    if (!this.resizing) { return; }
    const w: window.Window | null = this.resizeWin;
    const pt: WindowPoint | null = this.touchPoint(event);
    if (w === null || pt === null) { return; }
    const dx: number = pt.x - this.resizeTouchX;
    const dy: number = pt.y - this.resizeTouchY;
    const minW: number = Math.round(VIDEO_MINI_MIN_W * this.density);
    const minH: number = Math.round(VIDEO_MINI_MIN_H * this.density);
    const maxW: number = Math.min(Math.round(VIDEO_MINI_MAX_W * this.density), this.screenW - 16);
    let wpx: number = this.resizeStartW + dx;
    if (Math.abs(dy) > Math.abs(dx)) {
      wpx = (this.resizeStartH + dy) * 16 / 9;
    }
    if (wpx < minW) { wpx = minW; }
    if (wpx > maxW) { wpx = maxW; }
    let hpx: number = Math.round(wpx * 9 / 16);
    if (hpx < minH) {
      hpx = minH;
      wpx = Math.round(hpx * 16 / 9);
    }
    const maxH: number = Math.max(minH, this.screenH - 16);
    if (hpx > maxH) {
      hpx = maxH;
      wpx = Math.round(hpx * 16 / 9);
    }
    wpx = Math.round(wpx);
    if (Math.abs(wpx - this.resizeFinalW) < 4 && Math.abs(hpx - this.resizeFinalH) < 4 &&
      wpx === this.resizeFinalW && hpx === this.resizeFinalH) {
      return;
    }
    if (wpx === this.resizeFinalW && hpx === this.resizeFinalH) { return; }
    this.resizeFinalW = wpx;
    this.resizeFinalH = hpx;
    this.applyResizeSize(w, wpx, hpx);
  }

  private endResize(event: TouchEvent, cancelled: boolean): void {
    if (!this.resizing) { return; }
    const w: window.Window | null = this.resizeWin;
    this.resizing = false;
    this.resizeWin = null;
    if (cancelled || w === null) { return; }
    const pt: WindowPoint | null = this.touchPoint(event);
    if (pt !== null) {
      this.updateResizeFinal(pt);
    }
    this.sendGeometry(FloatCommands.VIDEO_RESIZE_END, this.resizeFinalX, this.resizeFinalY,
      this.resizeFinalW, this.resizeFinalH);
  }

  private updateResizeFinal(pt: WindowPoint): void {
    const w: window.Window | null = this.resizeWin;
    if (w === null || pt === null) { return; }
    const dx: number = pt.x - this.resizeTouchX;
    const dy: number = pt.y - this.resizeTouchY;
    const minW: number = Math.round(VIDEO_MINI_MIN_W * this.density);
    let wpx: number = this.resizeStartW + dx;
    if (Math.abs(dy) > Math.abs(dx)) {
      wpx = (this.resizeStartH + dy) * 16 / 9;
    }
    if (wpx < minW) { wpx = minW; }
    const maxW: number = Math.min(Math.round(VIDEO_MINI_MAX_W * this.density), this.screenW - 16);
    if (wpx > maxW) { wpx = maxW; }
    const hpx: number = Math.round(wpx * 9 / 16);
    if (wpx !== this.resizeFinalW || hpx !== this.resizeFinalH) {
      this.resizeFinalW = wpx;
      this.resizeFinalH = hpx;
      this.applyResizeSize(w, wpx, hpx);
    }
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      XComponent({ id: 'kgdMiniVideoSurface', type: XComponentType.SURFACE, controller: this.xController })
        .width('100%')
        .height('100%')
        .backgroundColor('#000000')
        .onLoad(() => {
          this.surfaceRetry = 0;
          this.tryPollSurface();
        })
        .onAreaChange((oldValue: Area, newValue: Area) => {
          this.onSurfaceArea(this.lengthToNumber(newValue.width), this.lengthToNumber(newValue.height));
        })

      Column() {
        // ---- header: drag to move, topmost / expand / close ----
        Row() {
          Text('⠿')
            .fontSize(13)
            .fontColor('#CFE0FF')
            .margin({ left: 2, right: 4 })
          Text(this.snap.title.length > 0 ? this.snap.title : 'KgdPlayer')
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
            .onClick(() => {
              this.send(FloatCommands.VIDEO_EXPAND);
            })
          Stack() {
            Image($r('app.media.ic_topmost'))
              .width(15)
              .height(15)
              .fillColor(this.snap.topmost ? '#FFE2B8' : '#CFE0FF')
          }
          .width(28)
          .height(26)
          .borderRadius(8)
          .backgroundColor(this.snap.topmost ? '#66573A1F' : '#33FFFFFF')
          .margin({ left: 4 })
          .onClick(() => {
            this.send(FloatCommands.VIDEO_TOPMOST);
          })
          Stack() {
            Image($r('app.media.ic_expand'))
              .width(14)
              .height(14)
              .fillColor('#FFFFFF')
          }
          .width(28)
          .height(26)
          .borderRadius(8)
          .backgroundColor('#33FFFFFF')
          .margin({ left: 4 })
          .onClick(() => {
            this.send(FloatCommands.VIDEO_EXPAND);
          })
          Stack() {
            Image($r('app.media.ic_close'))
              .width(13)
              .height(13)
              .fillColor('#FFD9D9')
          }
          .width(28)
          .height(26)
          .borderRadius(8)
          .backgroundColor('#33FF7A7A')
          .margin({ left: 4 })
          .onClick(() => {
            this.send(FloatCommands.VIDEO_CLOSE);
          })
        }
        .width('100%')
        .height(32)
        .padding({ left: 8, right: 6 })
        .alignItems(VerticalAlign.Center)
        .linearGradient({
          angle: 180,
          colors: [['#B3000000', 0.0], ['#33000000', 0.7], ['#00000000', 1.0]]
        })
        .onTouch((event: TouchEvent) => {
          this.onHeaderTouch(event);
        })
        .onClick(() => {
          // consume clicks so dragging / tapping the header never toggles playback
        })

        Blank()

        // ---- compact controls + progress ----
        Column() {
          Row() {
            Stack() {
              Image($r('app.media.ic_prev_ep'))
                .width(15)
                .height(15)
                .fillColor(this.snap.canPrev ? '#FFFFFF' : '#66FFFFFF')
            }
            .width(32)
            .height(30)
            .borderRadius(9)
            .backgroundColor('#55FFFFFF')
            .onClick(() => {
              this.send(FloatCommands.VIDEO_PREV);
            })
            Stack() {
              Image($r('app.media.ic_rew'))
                .width(15)
                .height(15)
                .fillColor('#FFFFFF')
            }
            .width(32)
            .height(30)
            .borderRadius(9)
            .backgroundColor('#55FFFFFF')
            .margin({ left: 6 })
            .onClick(() => {
              this.send(FloatCommands.VIDEO_SEEK_BACK);
            })
            Text(this.snap.glyph)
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
                this.send(FloatCommands.VIDEO_TOGGLE_PLAY);
              })
            Stack() {
              Image($r('app.media.ic_fwd'))
                .width(15)
                .height(15)
                .fillColor('#FFFFFF')
            }
            .width(32)
            .height(30)
            .borderRadius(9)
            .backgroundColor('#55FFFFFF')
            .onClick(() => {
              this.send(FloatCommands.VIDEO_SEEK_FORWARD);
            })
            Stack() {
              Image($r('app.media.ic_next_ep'))
                .width(15)
                .height(15)
                .fillColor(this.snap.canNext ? '#FFFFFF' : '#66FFFFFF')
            }
            .width(32)
            .height(30)
            .borderRadius(9)
            .backgroundColor('#55FFFFFF')
            .margin({ left: 6 })
            .onClick(() => {
              this.send(FloatCommands.VIDEO_NEXT);
            })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)

          Row() {
            Row()
              .width(`${this.snap.progress > 0 ? (this.snap.progress > 100 ? 100 : this.snap.progress) : 0}%`)
              .height(3)
              .backgroundColor('#6C8CFF')
          }
          .width('100%')
          .height(3)
          .backgroundColor('#33FFFFFF')
          .alignItems(VerticalAlign.Center)
          .margin({ top: 6 })
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .linearGradient({
          angle: 0,
          colors: [['#00000000', 0.0], ['#AA000000', 1.0]]
        })
        .hitTestBehavior(HitTestMode.Transparent)
        .onClick(() => {
          // consume clicks on the control strip
        })
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Transparent)
      .gesture(
        GestureGroup(GestureMode.Exclusive,
          TapGesture({ count: 2, fingers: 1 })
            .onAction((event: GestureEvent) => {
              // Double click / double tap on the mini window expands it to fullscreen playback.
              this.send(FloatCommands.VIDEO_EXPAND);
            }),
          TapGesture({ count: 1, fingers: 1 })
            .onAction((event: GestureEvent) => {
              // Tap on the video surface area toggles play / pause.
              this.send(FloatCommands.VIDEO_TOGGLE_PLAY);
            })
        )
      )

      // Resize grip (bottom-right corner).
      Stack() {
        Image($r('app.media.ic_resize'))
          .width(14)
          .height(14)
          .fillColor('#FFFFFF')
      }
      .width(28)
      .height(28)
      .borderRadius(8)
      .backgroundColor('#66000000')
      .margin({ right: 4, bottom: 4 })
      .position({ x: '100%', y: '100%' })
      .markAnchor({ x: 28, y: 28 })
      .onTouch((event: TouchEvent) => {
        this.onResizeTouch(event);
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
    .borderRadius(VIDEO_MINI_RADIUS)
    .clip(true)
    .id('kgdMiniRoot')
    .focusable(true)
    .onKeyEvent((event: KeyEvent) => {
      this.onMiniKeyEvent(event);
    })
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Down) {
        this.ensureMiniFocus();
      }
    })
  }
}
