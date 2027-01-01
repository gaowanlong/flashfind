import { C_TEXT, C_TEXT_3 } from '../../common/Theme';

/** 设置抽屉内各分区统一样式的标题 + 说明（P1-1 拆分子面板共用） */
@Component
export struct SectionHeader {
  @Prop title: string = '';
  @Prop sub: string = '';

  build() {
    Column() {
      Text(this.title)
        .fontSize(13.5)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_TEXT)
        .width('100%')
      if (this.sub.length > 0) {
        Text(this.sub)
          .fontSize(11.5)
          .fontColor(C_TEXT_3)
          .lineHeight(17)
          .width('100%')
          .margin({ top: 3 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .margin({ top: 20, bottom: 9 })
  }
}
