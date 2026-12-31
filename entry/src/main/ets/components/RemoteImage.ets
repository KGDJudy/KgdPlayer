// Artwork loader: downloads remote images with per-source headers, decodes them to a
// PixelMap and keeps a small in-memory LRU-ish cache.

import { image } from '@kit.ImageKit';
import { httpFetch, HttpResult } from '../core/Http';
import { SourceRegistry } from '../core/Registry';

const ART_CACHE: Map<string, image.PixelMap> = new Map<string, image.PixelMap>();
const MAX_CACHE: number = 64;

// Global download/decode concurrency cap. Long lists (all songs, all artists, home shelves)
// can mount dozens/hundreds of RemoteImage instances at once; without a queue every one of
// them starts an HTTP request and a PixelMap decode simultaneously, which exhausts memory
// and kills the app. Only a few images are fetched/decoded at a time; the rest wait in FIFO
// order and are skipped if their source changed while waiting.
const MAX_ACTIVE_LOADS: number = 4;
let activeLoads: number = 0;
const loadWaiters: Array<() => void> = [];

function acquireLoadSlot(): Promise<void> {
  if (activeLoads < MAX_ACTIVE_LOADS) {
    activeLoads++;
    return new Promise<void>((resolve: () => void) => {
      resolve();
    });
  }
  return new Promise<void>((resolve: () => void) => {
    loadWaiters.push(() => {
      resolve();
    });
  });
}

function releaseLoadSlot(): void {
  if (loadWaiters.length > 0) {
    const next: (() => void) | undefined = loadWaiters.shift();
    if (next !== undefined) {
      // Hand the slot straight to the next waiter (activeLoads stays unchanged).
      next();
      return;
    }
  }
  if (activeLoads > 0) {
    activeLoads--;
  }
}

function cachePut(key: string, pixmap: image.PixelMap): void {
  if (ART_CACHE.size >= MAX_CACHE) {
    const first: IteratorResult<string> = ART_CACHE.keys().next();
    if (first.value !== undefined) {
      ART_CACHE.delete(first.value);
    }
  }
  ART_CACHE.set(key, pixmap);
}

@Component
export struct RemoteImage {
  @Prop @Watch('onSourceChanged') url: string = '';
  @Prop @Watch('onSourceChanged') sourceId: string = '';
  // Optional JSON-encoded per-source headers. Used by system floating windows, where the
  // SourceRegistry module instance may live in a different UI context than the main page.
  @Prop @Watch('onSourceChanged') headersJson: string = '';
  @Prop radius: number = 14;
  @Prop wide: boolean = false;
  // Hero poster fallback: the artwork is a portrait poster, not a wide backdrop. Render it as a
  // contained poster card on the right over a blurred copy of itself instead of cropping it.
  @Prop posterMode: boolean = false;
  @Prop fallbackText: string = '';
  @State pixmap: image.PixelMap | undefined = undefined;
  @State failed: boolean = false;
  private loadToken: number = 0;

  aboutToAppear(): void {
    this.load();
  }

  onSourceChanged(): void {
    this.load();
  }

  private async load(): Promise<void> {
    const target: string = this.url;
    this.loadToken++;
    const myToken: number = this.loadToken;
    if (target.length === 0) {
      this.pixmap = undefined;
      this.failed = false;
      return;
    }
    const cached: image.PixelMap | undefined = ART_CACHE.get(target);
    if (cached !== undefined) {
      this.pixmap = cached;
      this.failed = false;
      return;
    }
    this.failed = false;
    await acquireLoadSlot();
    try {
      // The image may have been swapped, canceled or already cached while waiting in the queue.
      if (myToken !== this.loadToken) { return; }
      const cachedNow: image.PixelMap | undefined = ART_CACHE.get(target);
      if (cachedNow !== undefined) {
        this.pixmap = cachedNow;
        this.failed = false;
        return;
      }
      let headers: Record<string, string> = {};
      if (this.headersJson.length > 0) {
        try {
          headers = JSON.parse(this.headersJson) as Record<string, string>;
        } catch (e) {
          headers = {};
        }
      } else if (this.sourceId.length > 0) {
        headers = SourceRegistry.get(this.sourceId);
      }
      const res: HttpResult = await httpFetch(target, {
        headers: headers,
        binary: true,
        timeoutMs: 20000
      });
      if (myToken !== this.loadToken) { return; }
      if (res.status < 200 || res.status >= 300 || res.bytes.byteLength === 0) {
        this.failed = true;
        this.pixmap = undefined;
        return;
      }
      const src: image.ImageSource = image.createImageSource(res.bytes);
      // Decode inside a bounded box WITHOUT changing the source aspect ratio: a fixed
      // wide (960x540) or portrait (360x540) target used to stretch any image whose real aspect
      // differed (e.g. a portrait poster shown as the home hero came out squashed to 16:9).
      const boxW: number = this.wide ? 960 : 360;
      const boxH: number = 540;
      let tw: number = boxW;
      let th: number = boxH;
      try {
        const info: image.ImageInfo = await src.getImageInfo();
        const sw: number = info.size.width;
        const sh: number = info.size.height;
        if (sw > 0 && sh > 0) {
          const scale: number = Math.min(boxW / sw, boxH / sh);
          tw = Math.max(1, Math.round(sw * scale));
          th = Math.max(1, Math.round(sh * scale));
        }
      } catch (e) {
        // keep the box size when the metadata is unavailable
      }
      const opts: image.DecodingOptions = { desiredSize: { width: tw, height: th } };
      const pm: image.PixelMap = await src.createPixelMap(opts);
      cachePut(target, pm);
      if (myToken === this.loadToken) {
        this.pixmap = pm;
        this.failed = false;
      }
    } catch (e) {
      if (myToken === this.loadToken) {
        this.failed = true;
        this.pixmap = undefined;
      }
    } finally {
      releaseLoadSlot();
    }
  }

  private initial(): string {
    const t: string = this.fallbackText.trim();
    if (t.length === 0) { return '♪'; }
    return t.substring(0, 1);
  }

  build() {
    Stack() {
      if (this.pixmap !== undefined && this.posterMode) {
        Image(this.pixmap)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .blur(38)
          .opacity(0.62)
          .scale({ x: 1.25, y: 1.25 })
        Row() {
          Image(this.pixmap)
            .width('100%')
            .height('90%')
            .objectFit(ImageFit.Contain)
            .interpolation(ImageInterpolation.High)
            .borderRadius(14)
            .clip(true)
        }
        .width('46%')
        .height('100%')
        .justifyContent(FlexAlign.End)
        .alignItems(VerticalAlign.Center)
        .padding({ right: 34 })
        .position({ x: '54%', y: 0 })
        .hitTestBehavior(HitTestMode.None)
      } else if (this.pixmap !== undefined) {
        Image(this.pixmap)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .interpolation(ImageInterpolation.High)
      } else {
        Column() {
          Text(this.initial())
            .fontSize(this.wide ? 64 : 34)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .opacity(0.22)
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .linearGradient({
          angle: 145,
          colors: [['#2A3560', 0.0], ['#1B2140', 0.55], ['#2C1D45', 1.0]]
        })
      }
    }
    .width('100%')
    .height('100%')
    .borderRadius(this.radius)
    .clip(true)
    .backgroundColor('#141A2B')
  }
}
