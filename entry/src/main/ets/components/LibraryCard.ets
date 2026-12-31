// Gradient tile representing a server-side library (Movies / TV / Music ...).

import { LibraryInfo } from '../model/Types';

@Component
export struct LibraryCard {
  @Prop lib: LibraryInfo = { id: '', title: '', type: '' };
  @Prop accent: string = '#6C8CFF';
  onTap: (lib: LibraryInfo) => void = () => {};

  private glyph(): string {
    const t: string = this.lib.title.trim();
    if (t.length === 0) { return '库'; }
    return t.substring(0, 1).toUpperCase();
  }

  private caption(): string {
    let base: string = '媒体库';
    if (this.lib.type === 'music') { base = '音乐库'; }
    else if (this.lib.type === 'tvshows') { base = '剧集库'; }
    else if (this.lib.type === 'movies') { base = '电影库'; }
    let text: string = base;
    if (this.lib.itemCount !== undefined && this.lib.itemCount > 0) {
      text += ' · ' + this.lib.itemCount + ' 项';
    }
    if (this.lib.sourceName !== undefined && this.lib.sourceName.length > 0) {
      text += ' · ' + this.lib.sourceName;
    }
    return text;
  }

  build() {
    Stack({ alignContent: Alignment.BottomStart }) {
      Text(this.glyph())
        .fontSize(86)
        .fontWeight(FontWeight.Bold)
        .fontColor('#33FFFFFF')
        .position({ x: 18, y: 2 })
      Column() {
        Text(this.caption())
          .fontSize(11)
          .fontColor('#CCFFFFFF')
        Text(this.lib.title)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 3 })
      }
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 16, right: 12, bottom: 14 })
    }
    .width('100%')
    .height(112)
    .borderRadius(18)
    .clip(true)
    .linearGradient({
      angle: 135,
      colors: [[this.accent, 0.0], ['#1B2140', 0.75], ['#12172A', 1.0]]
    })
    .onClick(() => {
      this.onTap(this.lib);
    })
  }
}
