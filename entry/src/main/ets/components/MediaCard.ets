// Poster / album card used in grids and horizontal shelves.

import { MediaItem, kindBadge, formatRuntime } from '../model/Types';
import { RemoteImage } from './RemoteImage';

@Component
export struct MediaCard {
  @Prop item: MediaItem = {
    id: '', sourceId: '', kind: '', title: ''
  };
  @Prop artUrl: string = '';
  @Prop artSourceId: string = '';
  @Prop cardWidth: Length = '100%';
  @Prop showProgress: boolean = false;
  onTap: (item: MediaItem) => void = () => {};

  private badgeText(): string {
    // Only show the human readable kind badge. item.tag carries internal metadata (Emby image
    // Primary image tag / local MIME type) and must never be rendered on the poster: movies
    // have no kind badge, so the old fallback printed the 32-char image hash over every poster.
    return kindBadge(this.item.kind);
  }

  private subText(): string {
    const bits: string[] = [];
    if (this.item.year !== undefined && this.item.year.length > 0) { bits.push(this.item.year); }
    if (this.item.subtitle !== undefined && this.item.subtitle.length > 0) { bits.push(this.item.subtitle); }
    if (bits.length === 0 && this.item.durationMs !== undefined && this.item.durationMs > 0) {
      const rt: string = formatRuntime(this.item.durationMs);
      if (rt.length > 0) { bits.push(rt); }
    }
    return bits.join(' · ');
  }

  private progressPct(): number {
    const p: number = this.item.progress === undefined ? 0 : this.item.progress;
    const v: number = p > 1 ? p / 100 : p;
    if (!(v > 0)) { return 0; }
    return v > 1 ? 100 : v * 100;
  }

  build() {
    Column() {
      Stack({ alignContent: Alignment.BottomEnd }) {
        RemoteImage({
          url: this.artUrl,
          sourceId: this.artSourceId,
          radius: 16,
          fallbackText: this.item.title
        })
        if (this.badgeText().length > 0) {
          Text(this.badgeText())
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .backgroundColor('#99000000')
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(8)
            .margin(8)
        }
        if (this.showProgress && this.progressPct() > 0) {
          Row() {
            Row()
              .width(`${this.progressPct()}%`)
              .height(3)
              .backgroundColor('#FF8A65')
              .borderRadius(2)
          }
          .width('100%')
          .height(3)
          .backgroundColor('#55FFFFFF')
          .borderRadius(2)
          .alignItems(VerticalAlign.Center)
        }
      }
      .width('100%')
      .aspectRatio(2 / 3)
      .borderRadius(16)
      .shadow({ radius: 18, color: '#33000000', offsetX: 0, offsetY: 8 })

      Text(this.item.title)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor('#F2F5FF')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ top: 10 })
        .width('100%')
      Text(this.subText().length > 0 ? this.subText() : ' ')
        .fontSize(12)
        .fontColor('#8E9AB8')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ top: 3 })
        .width('100%')
    }
    .width(this.cardWidth)
    .alignItems(HorizontalAlign.Start)
    .onClick(() => {
      this.onTap(this.item);
    })
  }
}
