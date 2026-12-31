// Wide "continue watching" card with a progress bar, used by the home page 继续观看 row.

import { MediaItem } from '../model/Types';
import { RemoteImage } from './RemoteImage';

@Component
export struct ResumeCard {
  @Prop item: MediaItem = { id: '', sourceId: '', kind: '', title: '' };
  @Prop artUrl: string = '';
  @Prop artSourceId: string = '';
  @Prop cardWidth: number = 236;
  @Prop progressPct: number = 0;
  @Prop infoText: string = '';
  onTap: (item: MediaItem) => void = () => {};

  build() {
    Column() {
      Stack({ alignContent: Alignment.Bottom }) {
        RemoteImage({
          url: this.artUrl,
          sourceId: this.artSourceId,
          radius: 14,
          wide: true,
          fallbackText: this.item.title
        })
          .width('100%')
          .height('100%')
        Column() {
          if (this.infoText.length > 0) {
            Text(this.infoText)
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .backgroundColor('#8A000000')
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .borderRadius(6)
              .alignSelf(ItemAlign.End)
          }
          Row() {
            Row()
              .width(`${this.progressPct}%`)
              .height(4)
              .backgroundColor('#FF8A65')
              .borderRadius(2)
          }
          .width('100%')
          .height(4)
          .backgroundColor('#66FFFFFF')
          .borderRadius(2)
          .margin({ top: 6 })
        }
        .width('100%')
        .padding({ left: 8, right: 8, bottom: 8 })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .aspectRatio(16 / 9)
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
      Text(this.item.subtitle === undefined || this.item.subtitle.length === 0 ? ' ' : this.item.subtitle)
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
