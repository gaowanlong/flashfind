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
  C_ACCENT_GRAD_END,
  C_ACCENT_GRAD_START,
  C_ACCENT_SOFT,
  C_BORDER,
  C_BORDER_INPUT,
  C_BORDER_SOFT,
  C_DETAIL,
  C_FILL_1,
  C_ON_ACCENT,
  C_SHADOW_CARD,
  C_SURFACE,
  C_SURFACE_2,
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
  new Shortcut('F2', '重命名选中项'),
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
  @Link record: FileRecord | null;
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
  onRename: (rec: FileRecord) => void = () => {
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
    .borderRadius(size * 0.28)
    .backgroundColor(kindBadgeBg(rec.kind))
  }

  @Builder
  MetaRow(label: string, value: string, last: boolean) {
    Row() {
      Text(label)
        .fontSize(12)
        .fontColor(C_TEXT_3)
        .width(62)
      Text(value)
        .fontSize(12.5)
        .fontWeight(FontWeight.Medium)
        .fontColor(C_TEXT)
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .margin({ bottom: last ? 0 : 9 })
  }

  @Builder
  HeaderBar(showRename: boolean, rec: FileRecord | null) {
    Row() {
      Text('详细信息')
        .fontSize(12.5)
        .fontWeight(FontWeight.Medium)
        .fontColor(C_TEXT_3)
        .letterSpacing(0.5)
        .layoutWeight(1)

      if (showRename && rec !== null) {
        Row() {
          Image($r('app.media.ic_edit'))
            .width(12)
            .height(12)
            .fillColor(C_ACCENT)
          Text('重命名')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_ACCENT)
            .margin({ left: 4 })
        }
        .height(28)
        .padding({ left: 8, right: 9 })
        .borderRadius(9)
        .backgroundColor(C_ACCENT_SOFT)
        .alignItems(VerticalAlign.Center)
        .margin({ right: 7 })
        .onClick(() => {
          if (rec !== null) {
            this.onRename(rec);
          }
        })
      }

      Stack() {
        Image($r('app.media.ic_close'))
          .width(13)
          .height(13)
          .fillColor(C_TEXT_3)
      }
      .width(28)
      .height(28)
      .borderRadius(9)
      .backgroundColor(C_FILL_1)
      .onClick(() => {
        this.onClose();
      })
    }
    .width('100%')
    .height(32)
    .alignItems(VerticalAlign.Center)
    .padding({ left: 18, right: 14, top: 14, bottom: 6 })
  }

  @Builder
  SelectedView(rec: FileRecord) {
    this.HeaderBar(true, rec)

    Scroll() {
      Column() {
        // 文件身份卡：徽标 + 名称 + 类型
        Row() {
          this.Badge(rec, 54)
          Column() {
            Text(rec.name)
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_TEXT)
              .lineHeight(23)
              .maxLines(3)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            Row() {
              Text(fileTypeText(rec))
                .fontSize(11.5)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_ACCENT_DARK)
                .backgroundColor(C_ACCENT_SOFT)
                .borderRadius(6)
                .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                .maxLines(1)
            }
            .margin({ top: 7 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .margin({ left: 14 })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding({ left: 14, right: 14, top: 14, bottom: 14 })
        .backgroundColor(C_SURFACE_2)
        .borderRadius(16)
        .border({ width: 1, color: C_BORDER_SOFT })

        Row() {
          Row() {
            Image($r('app.media.ic_external'))
              .width(15)
              .height(15)
              .fillColor(C_ON_ACCENT)
              .margin({ right: 6 })
            Text('打开')
              .fontSize(13.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_ON_ACCENT)
          }
          .height(42)
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .borderRadius(12)
          .linearGradient({
            angle: 135,
            colors: [[C_ACCENT_GRAD_START, 0.0], [C_ACCENT_GRAD_END, 1.0]]
          })
          .shadow({ radius: 10, color: C_SHADOW_CARD, offsetY: 4 })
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
          .height(42)
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .backgroundColor(C_SURFACE)
          .border({ width: 1, color: C_BORDER_INPUT })
          .borderRadius(12)
          .margin({ left: 9 })
          .onClick(() => {
            this.onReveal(rec);
          })
        }
        .width('100%')
        .margin({ top: 12 })

        Row() {
          Row() {
            Image($r('app.media.ic_copy'))
              .width(12)
              .height(12)
              .fillColor(C_ACCENT)
              .margin({ right: 4 })
            Text(rec.isDir ? '复制文件夹' : '复制文件')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_ACCENT)
              .maxLines(1)
          }
          .height(36)
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .borderRadius(10)
          .backgroundColor(C_ACCENT_SOFT)
          .onClick(() => {
            this.onCopyFile(rec);
          })

          Row() {
            Image($r('app.media.ic_copy'))
              .width(12)
              .height(12)
              .fillColor(C_TEXT_3)
              .margin({ right: 4 })
            Text('复制路径')
              .fontSize(12)
              .fontColor(C_TEXT_2)
              .maxLines(1)
          }
          .height(36)
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .borderRadius(10)
          .backgroundColor(C_FILL_1)
          .margin({ left: 7 })
          .onClick(() => {
            this.onCopyPath(rec);
          })

          Row() {
            Image($r('app.media.ic_copy'))
              .width(12)
              .height(12)
              .fillColor(C_TEXT_3)
              .margin({ right: 4 })
            Text('复制文件名')
              .fontSize(12)
              .fontColor(C_TEXT_2)
              .maxLines(1)
          }
          .height(36)
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .borderRadius(10)
          .backgroundColor(C_FILL_1)
          .margin({ left: 7 })
          .onClick(() => {
            this.onCopyName(rec);
          })
        }
        .width('100%')
        .margin({ top: 8 })

        Text('文件信息')
          .fontSize(11.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT_4)
          .letterSpacing(0.8)
          .width('100%')
          .margin({ top: 20, bottom: 8 })

        Column() {
          this.MetaRow('类型', fileTypeText(rec), false)
          this.MetaRow('大小', rec.isDir ? '—（文件夹）' : formatSize(rec.size, false), false)
          this.MetaRow('修改时间', formatFullTime(rec.mtime), false)
          this.MetaRow('索引位置', this.rootName.length > 0 ? this.rootName : '未知位置', true)
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })
        .backgroundColor(C_SURFACE_2)
        .borderRadius(14)
        .border({ width: 1, color: C_BORDER_SOFT })

        Text('完整路径')
          .fontSize(11.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT_4)
          .letterSpacing(0.8)
          .width('100%')
          .margin({ top: 16, bottom: 7 })

        Text(rec.path)
          .fontSize(12)
          .fontColor(C_TEXT_2)
          .lineHeight(18)
          .copyOption(CopyOptions.LocalDevice)
          .wordBreak(WordBreak.BREAK_ALL)
          .width('100%')
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .backgroundColor(C_SURFACE_3)
          .border({ width: 1, color: C_BORDER_SOFT })
          .borderRadius(12)

        Row() {
          Image($r('app.media.ic_info'))
            .width(14)
            .height(14)
            .fillColor(C_ACCENT)
            .margin({ top: 1, right: 7 })
          Text('文件保留在原位置，闪搜只建立索引、不改动文件内容；右键或按 F2 可直接重命名，复制文件后可直接粘贴到聊天窗口发送。')
            .fontSize(11.5)
            .fontColor(C_TEXT_3)
            .lineHeight(18)
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding({ left: 12, right: 12, top: 10, bottom: 10 })
        .backgroundColor(C_SURFACE_2)
        .borderRadius(12)
        .margin({ top: 12 })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 6, bottom: 18 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.None)
    .align(Alignment.Top)
  }

  @Builder
  EmptyView() {
    this.HeaderBar(false, null)

    Scroll() {
      Column() {
        Column() {
          Stack() {
            Image($r('app.media.ic_search'))
              .width(27)
              .height(27)
              .fillColor(C_ACCENT)
          }
          .width(64)
          .height(64)
          .borderRadius(20)
          .backgroundColor(C_ACCENT_SOFT)
          .shadow({ radius: 16, color: C_SHADOW_CARD, offsetY: 5 })

          Text('选择一个文件查看详情')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_TEXT)
            .margin({ top: 15 })
          Text('双击或按 Enter 打开；按 F2 重命名，Ctrl + C 复制文件，可直接粘贴发送。')
            .fontSize(12)
            .fontColor(C_TEXT_3)
            .lineHeight(18)
            .textAlign(TextAlign.Center)
            .margin({ top: 6 })
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 14, bottom: 20 })
        .alignItems(HorizontalAlign.Center)

        Text('快捷键')
          .fontSize(11.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT_4)
          .letterSpacing(0.8)
          .width('100%')
          .margin({ bottom: 8 })

        Column() {
          ForEach(SHORTCUTS, (item: Shortcut) => {
            Row() {
              Text(item.desc)
                .fontSize(12.5)
                .fontColor(C_TEXT_2)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(item.keys)
                .fontSize(10.5)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_TEXT_KBD)
                .backgroundColor(C_SURFACE)
                .border({ width: 1, color: C_BORDER })
                .borderRadius(6)
                .padding({ left: 6, right: 6, top: 3, bottom: 3 })
                .maxLines(1)
            }
            .width('100%')
            .height(32)
            .alignItems(VerticalAlign.Center)
          }, (item: Shortcut) => item.keys)
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .backgroundColor(C_SURFACE_2)
        .borderRadius(14)
        .border({ width: 1, color: C_BORDER_SOFT })

        Text('搜索语法')
          .fontSize(11.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT_4)
          .letterSpacing(0.8)
          .width('100%')
          .margin({ top: 18, bottom: 8 })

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
          .padding({ left: 11, right: 11, top: 8, bottom: 8 })
          .backgroundColor(C_SURFACE_2)
          .border({ width: 1, color: C_BORDER_SOFT })
          .borderRadius(10)
          .margin({ bottom: 7 })
          .alignItems(HorizontalAlign.Start)
        }, (tip: SyntaxTip) => tip.syntax)
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 6, bottom: 18 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.None)
    .align(Alignment.Top)
  }

  build() {
    Column() {
      Column() {
        if (this.record !== null) {
          // 以路径 / 修改时间 / 大小 / 根目录名为键：选中项变化时重建详情子树，
          // 避免 @Builder 按值传参导致的子节点不刷新。
          ForEach([this.record], (rec: FileRecord) => {
            Column() {
              this.SelectedView(rec)
            }
            .width('100%')
            .layoutWeight(1)
          }, (rec: FileRecord) => rec.path + '|' + rec.mtime + '|' + rec.size + '|' + this.rootName)
        } else {
          this.EmptyView()
        }
      }
      .width('100%')
      .layoutWeight(1)
      .backgroundColor(C_DETAIL)
      .borderRadius(20)
      .border({ width: 1, color: C_BORDER_SOFT })
      .shadow({ radius: 24, color: C_SHADOW_CARD, offsetY: 6 })
      .clip(true)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 0, right: 16, top: 14, bottom: 16 })
  }
}
