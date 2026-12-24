import { Notice, NoticeAction, NoticeTone } from '../common/Notice';
import {
  C_ACCENT,
  C_AMBER,
  C_AMBER_BG,
  C_AMBER_BORDER,
  C_RED,
  C_RED_BG,
  C_INFO_BG,
  C_INFO_BORDER,
  C_RED_BORDER,
  C_SURFACE,
  C_TEXT,
  C_TEXT_2,
  C_TEXT_3
} from '../common/Theme';

/**
 * 顶部异常/权限横幅：非阻断式提示权限失效、缓存损坏、写入失败与扫描异常。
 * 最多展示两条，其余聚合为「查看全部」入口（打开索引设置）。
 */
@Component
export struct NoticeBanner {
  @Prop notices: Notice[] = [];
  onAction: (notice: Notice) => void = () => {
  };
  onDismiss: (notice: Notice) => void = () => {
  };
  onOpenAll: () => void = () => {
  };

  private bgOf(tone: NoticeTone): Resource {
    if (tone === NoticeTone.ERROR) {
      return C_RED_BG;
    }
    if (tone === NoticeTone.WARN) {
      return C_AMBER_BG;
    }
    return C_INFO_BG;
  }

  private borderOf(tone: NoticeTone): Resource {
    if (tone === NoticeTone.ERROR) {
      return C_RED_BORDER;
    }
    if (tone === NoticeTone.WARN) {
      return C_AMBER_BORDER;
    }
    return C_INFO_BORDER;
  }

  private fgOf(tone: NoticeTone): Resource {
    if (tone === NoticeTone.ERROR) {
      return C_RED;
    }
    if (tone === NoticeTone.WARN) {
      return C_AMBER;
    }
    return C_ACCENT;
  }

  private iconOf(tone: NoticeTone): Resource {
    if (tone === NoticeTone.INFO) {
      return $r('app.media.ic_info');
    }
    return $r('app.media.ic_warn');
  }

  private shown(): Notice[] {
    if (this.notices.length <= 2) {
      return this.notices;
    }
    return this.notices.slice(0, 2);
  }

  private moreCount(): number {
    return Math.max(0, this.notices.length - 2);
  }

  @Builder
  NoticeRow(n: Notice) {
    Row() {
      Image(this.iconOf(n.tone))
        .width(16)
        .height(16)
        .fillColor(this.fgOf(n.tone))
        .margin({ top: 1 })

      Column() {
        Text(n.title)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fgOf(n.tone))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (n.detail.length > 0) {
          Text(n.detail)
            .fontSize(11.5)
            .fontColor(C_TEXT_2)
            .lineHeight(17)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .margin({ top: 2 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 9, right: 10 })

      if (n.action !== NoticeAction.NONE) {
        Text(n.actionLabel.length > 0 ? n.actionLabel : '查看')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fgOf(n.tone))
          .backgroundColor(C_SURFACE)
          .border({ width: 1, color: this.borderOf(n.tone) })
          .borderRadius(7)
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .margin({ right: 6 })
          .onClick(() => {
            this.onAction(n);
          })
      }

      Stack() {
        Image($r('app.media.ic_close'))
          .width(11)
          .height(11)
          .fillColor(C_TEXT_3)
      }
      .width(24)
      .height(24)
      .borderRadius(7)
      .onClick(() => {
        this.onDismiss(n);
      })
    }
    .width('100%')
    .padding({ left: 12, right: 8, top: 9, bottom: 9 })
    .borderRadius(11)
    .backgroundColor(this.bgOf(n.tone))
    .border({ width: 1, color: this.borderOf(n.tone) })
    .alignItems(VerticalAlign.Top)
  }

  build() {
    Column() {
      ForEach(this.shown(), (n: Notice) => {
        this.NoticeRow(n)
      }, (n: Notice) => n.id + '|' + n.title + '|' + n.detail)

      if (this.moreCount() > 0) {
        Text('还有 ' + this.moreCount().toString() + ' 条提示，打开索引设置查看全部')
          .fontSize(11.5)
          .fontColor(C_TEXT_2)
          .padding({ left: 12, top: 7, bottom: 2 })
          .width('100%')
          .onClick(() => {
            this.onOpenAll();
          })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
