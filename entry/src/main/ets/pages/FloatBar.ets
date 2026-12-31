// System-level floating mini bar (WindowType.TYPE_FLOAT, top-most, transparent window).
// Loaded with window.setUIContent('pages/FloatBar') by FloatingHost; receives snapshots and
// sends playback / lock / expand / close commands through the in-process emitter.
//
// Dragging: the platform startMoving API proved unreliable for TYPE_FLOAT windows here, so
// the card moves itself from touch coordinates (TouchObject.displayX/Y in vp -> global px via
// the display density) with Window.moveWindowToGlobal(), clamped to the screen, and reports the
// final position to the main page on touch up so it can be persisted in AppStore.
// Opacity: snapshot.opacity (0.2–1.0, default 0.5) drives the translucent card background.

import { window, display } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { BusinessError, emitter } from '@kit.BasicServicesKit';
import { RemoteImage } from '../components/RemoteImage';
import {
  FloatBarSnapshot, FloatCommands, FloatEvents, FloatModes, FloatWindows, WindowPoint,
  createDefaultBarSnapshot, serializeFloatCommand, serializeFloatDrag,
  clampFloatOpacity, dragWindowTo, DEFAULT_FLOAT_OPACITY,
  FLOAT_BAR_WINDOW_W, FLOAT_BAR_WINDOW_H, FLOAT_BAR_RADIUS, FLOAT_CARD_PAD
} from '../floating/FloatingProtocol';

const TEXT: string = '#F2F5FF';
const MUTED: string = '#8E9AB8';
const DIM: string = '#5F6B8A';
const CYAN: string = '#5EE6FF';
const GOLD: string = '#FFC46B';
const BTN_BG: string = 'rgba(255, 255, 255, 0.12)';

@Entry
@Component
struct FloatBar {
  @State snap: FloatBarSnapshot = createDefaultBarSnapshot();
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
      this.snap = JSON.parse(payload) as FloatBarSnapshot;
    } catch (e) {
      // ignore malformed snapshots
    }
  };

  aboutToAppear(): void {
    this.readDisplay();
    this.resolveOwnWindow();
    try {
      emitter.on<string>(FloatEvents.BAR_STATE, this.stateHandler);
    } catch (e) {
      // ignore
    }
    this.send(FloatCommands.REQUEST_BAR_STATE);
  }

  aboutToDisappear(): void {
    try {
      emitter.off<string>(FloatEvents.BAR_STATE, this.stateHandler);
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
      this.win = window.findWindow(FloatWindows.BAR_NAME);
      return;
    } catch (e) {
      this.win = null;
    }
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const w: window.Window = await window.getLastWindow(ctx);
      const props: window.WindowProperties = w.getWindowProperties();
      if (props.name !== undefined && props.name === FloatWindows.BAR_NAME) {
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
        w = window.findWindow(FloatWindows.BAR_NAME);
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
      emitter.emit<string>(FloatEvents.COMMAND, { data: serializeFloatDrag(FloatCommands.BAR_DRAG_END, x, y) });
    } catch (e) {
      // ignore
    }
  }

  private opacityValue(): number {
    return clampFloatOpacity(this.snap.opacity, DEFAULT_FLOAT_OPACITY);
  }

  private cardBackground(): string {
    return `rgba(16, 24, 43, ${this.opacityValue()})`;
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
    const wpx: number = Math.round(FLOAT_BAR_WINDOW_W * this.density);
    const hpx: number = Math.round(FLOAT_BAR_WINDOW_H * this.density);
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
      const wpx: number = Math.round(FLOAT_BAR_WINDOW_W * this.density);
      const hpx: number = Math.round(FLOAT_BAR_WINDOW_H * this.density);
      const pos: WindowPoint = dragWindowTo(this.dragStartLeft, this.dragStartTop,
        pt.x - this.dragTouchX, pt.y - this.dragTouchY, wpx, hpx, this.screenW, this.screenH);
      fx = pos.x;
      fy = pos.y;
      this.moveTo(w, fx, fy);
    }
    this.sendDrag(fx, fy);
  }

  private isAudio(): boolean {
    return this.snap.mode === FloatModes.AUDIO;
  }

  private lockedColor(): string {
    return this.snap.locked === true ? '#66FFC46B' : '#3D538E';
  }

  private stateLine(): string {
    const hint: string = this.snap.locked === true ? '位置已锁定' : '按住卡片拖动 · 可锁定位置';
    return this.snap.stateText.length > 0 ? this.snap.stateText + ' · ' + hint : hint;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column() {
        Row() {
          // Drag handle + artwork + title: pressing anywhere on the card drags the window.
          Row() {
            Text('⠿')
              .fontSize(17)
              .fontColor(this.snap.locked === true ? GOLD : MUTED)
              .width(18)
              .textAlign(TextAlign.Center)
            Stack() {
              RemoteImage({
                url: this.snap.artUrl,
                sourceId: '',
                headersJson: this.snap.artHeaders,
                radius: 10,
                fallbackText: this.snap.title
              })
            }
            .width(46)
            .height(46)
            .margin({ left: 6 })

            Column() {
              Row() {
                Text(this.snap.title.length > 0 ? this.snap.title : 'KgdPlayer')
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(TEXT)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 186 })
                if (this.snap.queueText.length > 0) {
                  Text(this.snap.queueText)
                    .fontSize(10)
                    .fontColor(DIM)
                    .margin({ left: 8 })
                }
              }
              Text(this.stateLine())
                .fontSize(10)
                .fontColor(this.snap.locked === true ? GOLD : DIM)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ top: 3 })
                .width('100%')
              Text(this.snap.subtitle)
                .fontSize(11)
                .fontColor(MUTED)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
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

          if (this.isAudio()) {
            Text('⏮')
              .fontSize(16)
              .fontColor(TEXT)
              .width(34)
              .height(34)
              .textAlign(TextAlign.Center)
              .borderRadius(10)
              .backgroundColor(BTN_BG)
              .margin({ left: 6 })
              .onClick(() => {
                this.send(FloatCommands.PREVIOUS);
              })
          } else {
            Text('−10')
              .fontSize(11)
              .fontColor(TEXT)
              .width(38)
              .height(34)
              .textAlign(TextAlign.Center)
              .borderRadius(10)
              .backgroundColor(BTN_BG)
              .margin({ left: 6 })
              .onClick(() => {
                this.send(FloatCommands.SEEK_BACK);
              })
          }

          Text(this.snap.glyph.length > 0 ? this.snap.glyph : '▸')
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
              this.send(FloatCommands.TOGGLE_PLAY);
            })

          if (this.isAudio()) {
            Text('⏭')
              .fontSize(16)
              .fontColor(TEXT)
              .width(34)
              .height(34)
              .textAlign(TextAlign.Center)
              .borderRadius(10)
              .backgroundColor(BTN_BG)
              .margin({ left: 6 })
              .onClick(() => {
                this.send(FloatCommands.NEXT);
              })
          } else {
            Text('+10')
              .fontSize(11)
              .fontColor(TEXT)
              .width(38)
              .height(34)
              .textAlign(TextAlign.Center)
              .borderRadius(10)
              .backgroundColor(BTN_BG)
              .margin({ left: 6 })
              .onClick(() => {
                this.send(FloatCommands.SEEK_FORWARD);
              })
          }

          Text(this.snap.locked === true ? '🔒' : '锁定')
            .fontSize(this.snap.locked === true ? 12 : 11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.snap.locked === true ? GOLD : TEXT)
            .width(48)
            .height(34)
            .textAlign(TextAlign.Center)
            .borderRadius(10)
            .backgroundColor(this.snap.locked === true ? 'rgba(255, 196, 107, 0.22)' : BTN_BG)
            .margin({ left: 6 })
            .onClick(() => {
              this.send(FloatCommands.TOGGLE_LOCK);
            })

          Text('展开')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(TEXT)
            .width(46)
            .height(34)
            .textAlign(TextAlign.Center)
            .borderRadius(10)
            .backgroundColor('rgba(91, 124, 255, 0.38)')
            .margin({ left: 6 })
            .onClick(() => {
              this.send(FloatCommands.EXPAND);
            })

          Text('✕')
            .fontSize(13)
            .fontColor('#FFD9D9')
            .width(34)
            .height(34)
            .textAlign(TextAlign.Center)
            .borderRadius(10)
            .backgroundColor('rgba(255, 122, 122, 0.20)')
            .margin({ left: 6 })
            .onClick(() => {
              this.send(FloatCommands.CLOSE);
            })
        }
        .width('100%')
        .height('100%')
        .padding({ left: 12, right: 12 })
        .alignItems(VerticalAlign.Center)

        Row() {
          Row()
            .width(`${this.snap.progress > 0 ? (this.snap.progress > 100 ? 100 : this.snap.progress) : 0}%`)
            .height(4)
            .backgroundColor(CYAN)
        }
        .width('100%')
        .height(4)
        .backgroundColor('rgba(255, 255, 255, 0.10)')
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .height('100%')
      .borderRadius(this.snap.squareCorners === true ? 0 : FLOAT_BAR_RADIUS)
      .clip(true)
      .backgroundColor(this.cardBackground())
      .border({ width: 1, color: this.lockedColor() })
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
