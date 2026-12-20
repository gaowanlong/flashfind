import { FileRecord, SearchHit, TextSegment } from '../core/Models';
import { toTextSegments } from '../core/Highlights';
import {
  badgeText,
  formatListTime,
  formatSize,
  friendlyPath,
  kindBadgeBackground,
  kindBadgeColor
} from '../core/Formatters';
import { C_ACCENT, C_ACCENT_SOFT, C_HOVER, C_TEXT, C_TEXT_2, C_TEXT_3 } from '../common/Theme';

/**
 * 结果行：类型徽标 + 高亮文件名 + 所在目录 + 修改时间 + 大小。
 * 单击选中，双击打开，右键自定义菜单；方向键移动选中由页面统一处理，
 * 列表通过 selectedPath 变化自动滚动到可见区域。
 */
@Component
export struct ResultRow {
  @Require @Prop hit: SearchHit;
  @Prop selected: boolean = false;
  @Prop nowMs: number = 0;
  onSelect: (rec: FileRecord) => void = () => {
  };
  onOpen: (rec: FileRecord) => void = () => {
  };
  onReveal: (rec: FileRecord) => void = () => {
  };
  onCopyPath: (rec: FileRecord) => void = () => {
  };
  @State private hovered: boolean = false;

  private segments(): TextSegment[] {
    return toTextSegments(this.hit.record.name, this.hit.highlights);
  }

  private closeMenu(): void {
    try {
      this.getUIContext().getContextMenuController().close();
    } catch (error) {
      // 菜单控制器尚未就绪时忽略
    }
  }

  @Builder
  RowMenu() {
    Menu() {
      MenuItem({ content: '打开', labelInfo: 'Enter' })
        .onClick(() => {
          this.closeMenu();
          this.onOpen(this.hit.record);
        })
      MenuItem({ content: '在文件管理器中显示', labelInfo: 'Ctrl+Enter' })
        .onClick(() => {
          this.closeMenu();
          this.onReveal(this.hit.record);
        })
      MenuItem({ content: '复制完整路径', labelInfo: 'Ctrl+C' })
        .onClick(() => {
          this.closeMenu();
          this.onCopyPath(this.hit.record);
        })
    }
    .width(228)
  }

  @Builder
  Badge() {
    Stack() {
      if (this.hit.record.isDir) {
        Image($r('app.media.ic_folder'))
          .width(17)
          .height(17)
          .fillColor(kindBadgeColor(this.hit.record.kind))
      } else {
        Text(badgeText(this.hit.record))
          .fontSize(badgeText(this.hit.record).length >= 4 ? 8.5 : 10)
          .fontWeight(FontWeight.Bold)
          .fontColor(kindBadgeColor(this.hit.record.kind))
          .letterSpacing(0.2)
          .maxLines(1)
      }
    }
    .width(32)
    .height(32)
    .borderRadius(9)
    .backgroundColor(kindBadgeBackground(this.hit.record.kind))
    .margin({ right: 11 })
  }

  build() {
    Row() {
      Row()
        .width(3)
        .height(26)
        .borderRadius(2)
        .backgroundColor(this.selected ? C_ACCENT : Color.Transparent)
        .margin({ right: 9 })

      this.Badge()

      Column() {
        Text() {
          ForEach(this.segments(), (seg: TextSegment, index: number) => {
            Span(seg.text)
              .fontColor(seg.match ? '#1D4FD7' : C_TEXT)
              .fontWeight(seg.match ? FontWeight.Bold : FontWeight.Medium)
          }, (seg: TextSegment, index: number) => index.toString() + (seg.match ? 'm' : 'n') + seg.text.substring(0, 1))
        }
        .fontSize(14)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')

        Text(friendlyPath(this.hit.record.dir))
          .fontSize(11.5)
          .fontColor(this.selected ? '#5B7FC7' : C_TEXT_3)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 3 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ right: 12 })

      Text(formatListTime(this.hit.record.mtime, this.nowMs))
        .fontSize(12.5)
        .fontColor(this.selected ? C_TEXT_2 : '#5D6B80')
        .width(122)
        .maxLines(1)

      Text(formatSize(this.hit.record.size, this.hit.record.isDir))
        .fontSize(12.5)
        .fontColor(this.selected ? C_TEXT_2 : '#5D6B80')
        .width(76)
        .textAlign(TextAlign.End)
        .maxLines(1)
    }
    .width('100%')
    .height(56)
    .padding({ left: 9, right: 14 })
    .alignItems(VerticalAlign.Center)
    .backgroundColor(this.selected ? C_ACCENT_SOFT : (this.hovered ? C_HOVER : '#FFFFFF'))
    .onHover((isHover: boolean) => {
      this.hovered = isHover;
    })
    .onClick(() => {
      this.onSelect(this.hit.record);
    })
    .gesture(
      TapGesture({ count: 2 })
        .onAction(() => {
          this.onOpen(this.hit.record);
        })
    )
    .onMouse((event: MouseEvent) => {
      if (event.button === MouseButton.Right) {
        this.onSelect(this.hit.record);
      }
    })
    .bindContextMenu(this.RowMenu, ResponseType.RightClick)
  }
}
