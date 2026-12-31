// System-level desktop lyrics (WindowType.TYPE_FLOAT, top-most, transparent window).
// Loaded with window.setUIContent('pages/DesktopLyrics') by FloatingHost; shown whenever
// music is playing and the "音乐桌面歌词" setting is on, independent of the main window.
//
// Dragging uses touch coordinates and Window.moveWindowToGlobal() (the platform startMoving API
// is not reliable for TYPE_FLOAT windows here), clamped to the display; the final
// position is sent to the main page on touch up so it can be persisted. Opacity comes from
// snapshot.opacity (default 0.5).

import { window, display } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { BusinessError, emitter } from '@kit.BasicServicesKit';
import {
  DesktopLyricSnapshot, FloatCommands, FloatEvents, FloatWindows, WindowPoint,
  createDefaultLyricSnapshot, serializeFloatCommand, serializeFloatDrag,
  clampFloatOpacity, dragWindowTo, DEFAULT_FLOAT_OPACITY,
  LYRIC_WINDOW_W, LYRIC_WINDOW_H, LYRIC_RADIUS, FLOAT_CARD_PAD
} from '../floating/FloatingProtocol';

const TEXT: string = '#FFFFFF';
const MUTED: string = '#8E9AB8';
const CYAN: string = '#5EE6FF';
const GOLD: string = '#FFC46B';

@Entry
@Component
struct DesktopLyrics {
  @State snap: DesktopLyricSnapshot = createDefaultLyricSnapshot();
  private win: window.Window | null = null;
  private density: number = 1;
  private screenW: number = 1280;
  private screenH: number = 800;
  private dragging: boolean = false;
  private dragWin: window.Window | null = null;
  private dragStartLeft: number = 0;
  private dragStartTop: number = 0;
  private dragTouchX: number = 0;
  private dragTouchY: number = 0;
  private dragFinalX: number = 0;
  private dragFinalY: number = 0;

  private stateHandler: (ev: emitter.GenericEventData<string>) => void = (ev: emitter.GenericEventData<string>): void => {
    const payload: string | undefined = ev.data;
    if (payload === undefined || payload.length === 0) { return; }
    try {
      this.snap = JSON.parse(payload) as DesktopLyricSnapshot;
    } catch (e) {
      // ignore malformed snapshots
    }
  };

  aboutToAppear(): void {
    this.readDisplay();
    this.resolveOwnWindow();
    try {
      emitter.on<string>(FloatEvents.LYRIC_STATE, this.stateHandler);
    } catch (e) {
      // ignore
    }
    this.send(FloatCommands.REQUEST_LYRIC_STATE);
  }

  aboutToDisappear(): void {
    try {
      emitter.off<string>(FloatEvents.LYRIC_STATE, this.stateHandler);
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

  // Finds the window this page is rendered in: by its Configuration name first, with
  // getLastWindow() + name verification as a fallback.
  private async resolveOwnWindow(): Promise<void> {
    if (this.win !== null) { return; }
    try {
      this.win = window.findWindow(FloatWindows.LYRIC_NAME);
      return;
    } catch (e) {
      this.win = null;
    }
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const w: window.Window = await window.getLastWindow(ctx);
      const props: window.WindowProperties = w.getWindowProperties();
      if (props.name !== undefined && props.name === FloatWindows.LYRIC_NAME) {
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
        w = window.findWindow(FloatWindows.LYRIC_NAME);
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

  private sendDrag(x: number, y: number): void {
    try {
      emitter.emit<string>(FloatEvents.COMMAND, { data: serializeFloatDrag(FloatCommands.LYRIC_DRAG_END, x, y) });
    } catch (e) {
      // ignore
    }
  }

  private opacityValue(): number {
    return clampFloatOpacity(this.snap.opacity, DEFAULT_FLOAT_OPACITY);
  }

  private cardBackground(): string {
    return `rgba(16, 26, 48, ${this.opacityValue()})`;
  }

  // ------------------------------------------------------------------ manual window drag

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

  private readWindowRect(w: window.Window): WindowPoint {
    try {
      const props: window.WindowProperties = w.getWindowProperties();
      const r: window.Rect = props.windowRect;
      if (r !== undefined && r !== null) {
        const p: WindowPoint = { x: r.left, y: r.top };
        return p;
      }
    } catch (e) {
      // fall through
    }
    const fallback: WindowPoint = { x: 0, y: 0 };
    return fallback;
  }

  private moveTo(w: window.Window, x: number, y: number): void {
    try {
      w.moveWindowToGlobal(x, y).catch((err: BusinessError) => {
        try {
          w.moveWindowTo(x, y).catch((err2: BusinessError) => {
            // ignore
          });
        } catch (e) {
          // ignore
        }
      });
    } catch (e) {
      try {
        w.moveWindowTo(x, y).catch((err3: BusinessError) => {
          // ignore
        });
      } catch (e2) {
        // ignore
      }
    }
  }

  private onCardTouch(event: TouchEvent): void {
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
    if (this.snap.locked === true) { return; }
    const pt: WindowPoint | null = this.touchPoint(event);
    if (pt === null) { return; }
    const w: window.Window | null = this.resolveWin();
    if (w === null) { return; }
    const rect: WindowPoint = this.readWindowRect(w);
    this.dragWin = w;
    this.dragStartLeft = rect.x;
    this.dragStartTop = rect.y;
    this.dragTouchX = pt.x;
    this.dragTouchY = pt.y;
    this.dragFinalX = Math.round(rect.x);
    this.dragFinalY = Math.round(rect.y);
    this.dragging = true;
  }

  private updateDrag(event: TouchEvent): void {
    if (!this.dragging || this.snap.locked === true) { return; }
    const w: window.Window | null = this.dragWin;
    if (w === null) { return; }
    const pt: WindowPoint | null = this.touchPoint(event);
    if (pt === null) { return; }
    const wpx: number = Math.round(LYRIC_WINDOW_W * this.density);
    const hpx: number = Math.round(LYRIC_WINDOW_H * this.density);
    const pos: WindowPoint = dragWindowTo(this.dragStartLeft, this.dragStartTop,
      pt.x - this.dragTouchX, pt.y - this.dragTouchY, wpx, hpx, this.screenW, this.screenH);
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
    let fx: number = this.dragFinalX;
    let fy: number = this.dragFinalY;
    const pt: WindowPoint | null = this.touchPoint(event);
    if (pt !== null) {
      const wpx: number = Math.round(LYRIC_WINDOW_W * this.density);
      const hpx: number = Math.round(LYRIC_WINDOW_H * this.density);
      const pos: WindowPoint = dragWindowTo(this.dragStartLeft, this.dragStartTop,
        pt.x - this.dragTouchX, pt.y - this.dragTouchY, wpx, hpx, this.screenW, this.screenH);
      fx = pos.x;
      fy = pos.y;
      this.moveTo(w, fx, fy);
    }
    this.sendDrag(fx, fy);
  }

  private cardBorderColor(): string {
    return this.snap.locked === true ? '#66FFC46B' : '#4C6DE0';
  }

  private headerLine(): string {
    const src: string = this.snap.sourceText;
    return src.length > 0 ? '· ' + src : '';
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column() {
        Row() {
          // Press anywhere on the card (handle, title, lyric text) to drag the window.
          Row() {
            Text('⠿')
              .fontSize(14)
              .fontColor(this.snap.locked === true ? GOLD : MUTED)
            Text('桌面歌词')
              .fontSize(11)
              .fontWeight(FontWeight.Bold)
              .fontColor(CYAN)
              .margin({ left: 6 })
            Text(this.headerLine())
              .fontSize(10)
              .fontColor(MUTED)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ left: 6 })
              .layoutWeight(1)
          }
          .layoutWeight(1)
          .height(26)
          .alignItems(VerticalAlign.Center)

          Text(this.snap.locked === true ? '已锁定' : '锁定')
            .fontSize(10)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.snap.locked === true ? GOLD : TEXT)
            .padding({ left: 9, right: 9, top: 4, bottom: 4 })
            .borderRadius(8)
            .backgroundColor(this.snap.locked === true ? '#332B1B' : 'rgba(255, 255, 255, 0.12)')
            .onClick(() => {
              this.send(FloatCommands.TOGGLE_LYRIC_LOCK);
            })

          Text('关闭')
            .fontSize(10)
            .fontColor(MUTED)
            .padding({ left: 9, right: 9, top: 4, bottom: 4 })
            .borderRadius(8)
            .backgroundColor('rgba(255, 255, 255, 0.12)')
            .margin({ left: 6 })
            .onClick(() => {
              this.send(FloatCommands.DISABLE_LYRICS);
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Text(this.snap.text.length > 0 ? this.snap.text : '♪')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor(TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .textAlign(TextAlign.Center)
          .width('100%')
          .margin({ top: 6 })

        Text(this.snap.nextText)
          .fontSize(12)
          .fontColor('#AEBDE4')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .textAlign(TextAlign.Center)
          .width('100%')
          .margin({ top: 4 })
      }
      // The card fills the whole window (no inset ring, no shadow). On devices that support
      // shape masks the window is clipped to the rounded card; on devices where the mask API
      // is unsupported (snap.squareCorners === true, KaihongOS 801) the card fills the window
      // edge-to-edge with square corners so it covers the system's faint in-window backdrop
      // and no outer frame / corner box remains.
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 16, top: 10, bottom: 10 })
      .borderRadius(this.snap.squareCorners === true ? 0 : LYRIC_RADIUS)
      .backgroundColor(this.cardBackground())
      .border({ width: 1, color: this.cardBorderColor() })
      .onTouch((event: TouchEvent) => {
        this.onCardTouch(event);
      })
    }
    .width('100%')
    .height('100%')
    .padding(FLOAT_CARD_PAD)
    .backgroundColor('#00000000')
  }
}
