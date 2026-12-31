// Poster tile used by home page rows (最近更新 and per-library shelves).

import { MediaItem } from '../model/Types';
import { RemoteImage } from './RemoteImage';

@Component
export struct HomePosterCard {
  @Prop item: MediaItem = { id: '', sourceId: '', kind: '', title: '' };
  @Prop artUrl: string = '';
  @Prop artSourceId: string = '';
  @Prop cardWidth: number = 158;
  @Prop badge: string = '';
  @Prop subText: string = '';
  onTap: (item: MediaItem) => void = () => {};

  build() {
    Column() {
      Stack({ alignContent: Alignment.BottomEnd }) {
        RemoteImage({
          url: this.artUrl,
          sourceId: this.artSourceId,
          radius: 14,
          fallbackText: this.item.title
        })
          .width('100%')
          .height('100%')
        if (this.badge.length > 0) {
          Text(this.badge)
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .backgroundColor('#99000000')
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(8)
            .margin(8)
        }
      }
      .width('100%')
      .aspectRatio(2 / 3)
      .borderRadius(14)
      .clip(true)
      .shadow({ radius: 14, color: '#55000000', offsetX: 0, offsetY: 6 })

      Text(this.item.title)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor('#F2F5FF')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ top: 9 })
        .width('100%')
      Text(this.subText.length > 0 ? this.subText : ' ')
        .fontSize(11)
        .fontColor('#A7B2CE')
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
