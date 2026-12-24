import { FileRecord } from '../core/Models';
import {
  badgeText,
  fileTypeText,
  formatFullTime,
  formatSize
} from '../core/Formatters';
import {
  C_ACCENT,
  C_ACCENT_DARK,
  C_ACCENT_SOFT,
  C_BORDER,
  C_BORDER_INPUT,
  C_BORDER_SOFT,
  C_DETAIL,
  C_FILL_1,
  C_HOVER,
  C_ON_ACCENT,
  C_SURFACE,
  C_SURFACE_3,
  C_TEXT,
  C_TEXT_2,
  C_TEXT_3,
  C_TEXT_4,
  C_TEXT_KBD,
  kindBadgeBg,
  kindBadgeFg
} from '../common/Theme';

class Shortcut {
  keys: string;
  desc: string;

  constructor(keys: string, desc: string) {
    this.keys = keys;
    this.desc = desc;
  }
}

class SyntaxTip {
  syntax: string;
  desc: string;

  constructor(syntax: string, desc: string) {
    this.syntax = syntax;
    this.desc = desc;
  }
}

const SHORTCUTS: Shortcut[] = [
  new Shortcut('Ctrl K', '聚焦搜索框'),
  new Shortcut('↑ / ↓', '切换选中项'),
  new Shortcut('Enter', '打开文件'),
  new Shortcut('Ctrl Enter', '在文件管理器中显示'),
  new Shortcut('Ctrl C', '复制文件（可直接粘贴发送）'),
  new Shortcut('Ctrl Shift C', '复制完整路径'),
  new Shortcut('Esc', '清空搜索 / 取消选中'),
  new Shortcut('F5', '增量刷新索引'),
  new Shortcut('Shift F5', '完整重建索引')
];

const SYNTAX_TIPS: SyntaxTip[] = [
  new SyntaxTip('年度 报告', '空格分隔多个关键词，需同时包含（与顺序无关）'),
  new SyntaxTip('kind:image size:>100mb', '大图片'),
  new SyntaxTip('ext:pdf,docx date:7d', '近 7 天的文档'),
  new SyntaxTip('path:项目/2026 报告', '在路径中限定范围'),
  new SyntaxTip('-node_modules -draft', '排除干扰目录与草稿')
];

@Component
export struct DetailPanel {
  @Prop record: FileRecord | null = null;
  @Prop rootName: string = '';
  @Prop nowMs: number = 0;
  onOpen: (rec: FileRecord) => void = () => {
  };
  onReveal: (rec: FileRecord) => void = () => {
  };
  onCopyFile: (rec: FileRecord) => void = () => {
  };
  onCopyPath: (rec: FileRecord) => void = () => {
  };
  onCopyName: (rec: FileRecord) => void = () => {
  };
  onClose: () => void = () => {
  };

  @Builder
  Badge(rec: FileRecord, size: number) {
    Stack() {
      if (rec.isDir) {
        Image($r('app.media.ic_folder'))
          .width(size * 0.46)
          .height(size * 0.46)
          .fillColor(kindBadgeFg(rec.kind))
      } else {
        Text(badgeText(rec))
          .fontSize(badgeText(rec).length >= 4 ? size * 0.24 : size * 0.29)
          .fontWeight(FontWeight.Bold)
          .fontColor(kindBadgeFg(rec.kind))
          .letterSpacing(0.4)
      }
    }
    .width(size)
    .height(size)
    .borderRadius(size * 0.27)
    .backgroundColor(kindBadgeBg(rec.kind))
  }

  @Builder
  MetaRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(12)
        .fontColor(C_TEXT_3)
        .width(64)
      Text(value)
        .fontSize(12.5)
        .fontColor(C_TEXT)
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .margin({ bottom: 10 })
  }

  @Builder
  SelectedView(rec: FileRecord) {
    Scroll() {
      Column() {
        Row() {
          Text('详细信息')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_TEXT_2)
            .layoutWeight(1)
          Stack() {
            Image($r('app.media.ic_close'))
              .width(13)
              .height(13)
              .fillColor(C_TEXT_3)
          }
          .width(26)
          .height(26)
          .borderRadius(8)
          .backgroundColor(C_FILL_1)
          .onClick(() => {
            this.onClose();
          })
        }
        .width('100%')
        .height(30)
        .margin({ bottom: 16 })

        this.Badge(rec, 58)

        Text(rec.name)
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_TEXT)
          .lineHeight(23)
          .maxLines(4)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 14 })

        Text(fileTypeText(rec))
          .fontSize(12)
          .fontColor(C_TEXT_3)
          .margin({ top: 5 })
          .width('100%')

        Row() {
          Row() {
            Image($r('app.media.ic_external'))
              .width(15)
              .height(15)
              .fillColor(C_ON_ACCENT)
              .margin({ right: 6 })
            Text(rec.isDir ? '打开' : '打开')
              .fontSize(13.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_ON_ACCENT)
          }
          .height(38)
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .backgroundColor(C_ACCENT)
          .borderRadius(10)
          .onClick(() => {
            this.onOpen(rec);
          })

          Row() {
            Image($r('app.media.ic_locate'))
              .width(15)
              .height(15)
              .fillColor(C_TEXT_2)
              .margin({ right: 6 })
            Text('定位')
              .fontSize(13.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_TEXT_2)
          }
          .height(38)
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .backgroundColor(C_SURFACE)
          .border({ width: 1, color: C_BORDER_INPUT })
          .borderRadius(10)
          .margin({ left: 8 })
          .onClick(() => {
            this.onReveal(rec);
          })
        }
        .width('100%')
        .margin({ top: 16 })

        Row() {
          Row() {
            Image($r('app.media.ic_copy'))
              .width(13)
              .height(13)
              .fillColor(C_ACCENT)
              .margin({ right: 5 })
            Text(rec.isDir ? '复制文件夹' : '复制文件')
              .fontSize(12.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_ACCENT)
              .maxLines(1)
          }
          .height(32)
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .borderRadius(8)
          .backgroundColor(C_ACCENT_SOFT)
          .onClick(() => {
            this.onCopyFile(rec);
          })

          Row() {
            Image($r('app.media.ic_copy'))
              .width(13)
              .height(13)
              .fillColor(C_TEXT_3)
              .margin({ right: 5 })
            Text('复制路径')
              .fontSize(12.5)
              .fontColor(C_TEXT_2)
              .maxLines(1)
          }
          .height(32)
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .borderRadius(8)
          .backgroundColor(C_HOVER)
          .margin({ left: 8 })
          .onClick(() => {
            this.onCopyPath(rec);
          })

          Row() {
            Image($r('app.media.ic_copy'))
              .width(13)
              .height(13)
              .fillColor(C_TEXT_3)
              .margin({ right: 5 })
            Text('复制文件名')
              .fontSize(12.5)
              .fontColor(C_TEXT_2)
              .maxLines(1)
          }
          .height(32)
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .borderRadius(8)
          .backgroundColor(C_HOVER)
          .margin({ left: 8 })
          .onClick(() => {
            this.onCopyName(rec);
          })
        }
        .width('100%')
        .margin({ top: 10 })

        Divider()
          .color(C_BORDER_SOFT)
          .strokeWidth(1)
          .margin({ top: 18, bottom: 16 })

        this.MetaRow('类型', fileTypeText(rec))
        this.MetaRow('大小', rec.isDir ? '—（文件夹）' : formatSize(rec.size, false))
        this.MetaRow('修改时间', formatFullTime(rec.mtime))
        this.MetaRow('索引位置', this.rootName.length > 0 ? this.rootName : '未知位置')

        Text('完整路径')
          .fontSize(12)
          .fontColor(C_TEXT_3)
          .width('100%')
          .margin({ top: 4, bottom: 7 })

        Text(rec.path)
          .fontSize(12)
          .fontColor(C_TEXT_2)
          .lineHeight(18)
          .copyOption(CopyOptions.LocalDevice)
          .wordBreak(WordBreak.BREAK_ALL)
          .width('100%')
          .padding(10)
          .backgroundColor(C_SURFACE_3)
          .borderRadius(10)

        Row() {
          Image($r('app.media.ic_info'))
            .width(13)
            .height(13)
            .fillColor(C_TEXT_4)
            .margin({ right: 5 })
          Text('文件保留在原位置，闪搜只建立索引，不移动也不修改文件；复制文件后可直接粘贴到聊天窗口发送。')
            .fontSize(11.5)
            .fontColor(C_TEXT_3)
            .lineHeight(17)
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .margin({ top: 14 })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 18, bottom: 20 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.None)
    .align(Alignment.Top)
  }

  @Builder
  EmptyView() {
    Scroll() {
      Column() {
        Text('详细信息')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT_2)
          .width('100%')

        Column() {
          Stack() {
            Image($r('app.media.ic_search'))
              .width(25)
              .height(25)
              .fillColor(C_ACCENT)
          }
          .width(58)
          .height(58)
          .borderRadius(18)
          .backgroundColor(C_ACCENT_SOFT)

          Text('选择一个文件查看详情')
            .fontSize(14.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_TEXT)
            .margin({ top: 14 })
          Text('双击或按 Enter 打开；按 Ctrl + C 复制文件，可直接粘贴发送。')
            .fontSize(12)
            .fontColor(C_TEXT_3)
            .lineHeight(18)
            .textAlign(TextAlign.Center)
            .margin({ top: 6 })
        }
        .width('100%')
        .padding({ top: 26, bottom: 22 })
        .alignItems(HorizontalAlign.Center)

        Divider()
          .color(C_BORDER_SOFT)
          .strokeWidth(1)

        Text('快捷键')
          .fontSize(11.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT_4)
          .letterSpacing(0.8)
          .width('100%')
          .margin({ top: 16, bottom: 8 })

        ForEach(SHORTCUTS, (item: Shortcut) => {
          Row() {
            Text(item.desc)
              .fontSize(12.5)
              .fontColor(C_TEXT_2)
              .layoutWeight(1)
            Text(item.keys)
              .fontSize(10.5)
              .fontColor(C_TEXT_KBD)
              .backgroundColor(C_FILL_1)
              .border({ width: 1, color: C_BORDER })
              .borderRadius(5)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .maxLines(1)
          }
          .width('100%')
          .height(31)
          .alignItems(VerticalAlign.Center)
        }, (item: Shortcut) => item.keys)

        Divider()
          .color(C_BORDER_SOFT)
          .strokeWidth(1)
          .margin({ top: 12, bottom: 14 })

        Text('搜索语法')
          .fontSize(11.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT_4)
          .letterSpacing(0.8)
          .width('100%')
          .margin({ bottom: 8 })

        ForEach(SYNTAX_TIPS, (tip: SyntaxTip) => {
          Column() {
            Text(tip.syntax)
              .fontSize(11.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_ACCENT_DARK)
              .lineHeight(16)
              .width('100%')
            Text(tip.desc)
              .fontSize(11.5)
              .fontColor(C_TEXT_3)
              .margin({ top: 2 })
              .width('100%')
          }
          .width('100%')
          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .backgroundColor(C_SURFACE_3)
          .borderRadius(9)
          .margin({ bottom: 7 })
          .alignItems(HorizontalAlign.Start)
        }, (tip: SyntaxTip) => tip.syntax)
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 18, bottom: 20 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.None)
    .align(Alignment.Top)
  }

  build() {
    Column() {
      if (this.record !== null) {
        this.SelectedView(this.record)
      } else {
        this.EmptyView()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_DETAIL)
    .border({ width: { left: 1 }, color: C_BORDER_SOFT })
  }
}
