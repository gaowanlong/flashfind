import { FileRecord, SearchHit, TextSegment } from '../core/Models';
import { toTextSegments } from '../core/Highlights';
import { resultRowA11y, resultRowDesc } from '../core/A11y';
import {
  badgeText,
  formatListTime,
  formatSize,
  friendlyPath
} from '../core/Formatters';
import {
  C_ACCENT,
  C_ACCENT_DARK,
  C_HOVER,
  C_SELECTED_GRAD_END,
  C_SELECTED_GRAD_START,
  C_SURFACE,
  C_TEXT,
  C_TEXT_2,
  C_TEXT_3,
  C_TEXT_META,
  kindBadgeBg,
  kindBadgeFg
} from '../common/Theme';

/** 双击判定的最大时间间隔（毫秒）；2in1 触控板 / 鼠标均适用 */
const DOUBLE_CLICK_MS: number = 400;

/**
 * 结果行：类型徽标 + 高亮文件名 + 所在目录 + 修改时间 + 大小。
 * 单击选中，双击打开，右键自定义菜单（含重命名）；方向键移动选中由页面统一处理，
 * 列表通过 selectedPath 变化自动滚动到可见区域。
 *
 * 双击实现说明：不叠加 TapGesture({ count: 2 })，因为行上的 onClick 会与
 * 双击手势竞争，导致真机 / 2in1 上双击常常不触发。这里在 onClick 内用
 * 「同一行两次点击间隔 <= DOUBLE_CLICK_MS」判定双击，单击选中零延迟。
 */
@Component
export struct ResultRow {
  @Require @Prop hit: SearchHit;
  @Prop selected: boolean = false;
  /** 结果行时间基准（当天本地零点），只用于判断「今天 / 昨天 / 同年」 */
  @Prop dayAnchorMs: number = 0;
  onSelect: (rec: FileRecord) => void = () => {
  };
  onOpen: (rec: FileRecord) => void = () => {
  };
  onReveal: (rec: FileRecord) => void = () => {
  };
  onCopyPath: (rec: FileRecord) => void = () => {
  };
  onCopyName: (rec: FileRecord) => void = () => {
  };
  onCopyFile: (rec: FileRecord) => void = () => {
  };
  onRename: (rec: FileRecord) => void = () => {
  };
  @State private hovered: boolean = false;
  private lastClickAt: number = 0;
  private lastClickPath: string = '';

  private segments(): TextSegment[] {
    return toTextSegments(this.hit.record.name, this.hit.highlights);
  }

  private handleRowClick(rec: FileRecord): void {
    const now: number = Date.now();
    const isDouble: boolean =
      this.lastClickPath === rec.path && this.lastClickAt > 0 && now - this.lastClickAt <= DOUBLE_CLICK_MS;
    if (isDouble) {
      // 消费掉本次双击，避免连续三击被误判为第二次双击
      this.lastClickAt = 0;
      this.lastClickPath = '';
      this.onSelect(rec);
      this.onOpen(rec);
      return;
    }
    this.lastClickAt = now;
    this.lastClickPath = rec.path;
    this.onSelect(rec);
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
      MenuItem({ content: '打开', labelInfo: '双击 / Enter' })
        .onClick(() => {
          this.closeMenu();
          this.onOpen(this.hit.record);
        })
      MenuItem({ content: '在文件管理器中显示', labelInfo: 'Ctrl+Enter' })
        .onClick(() => {
          this.closeMenu();
          this.onReveal(this.hit.record);
        })
      MenuItem({ content: '重命名…', labelInfo: 'F2' })
        .onClick(() => {
          this.closeMenu();
          this.onRename(this.hit.record);
        })
      MenuItem({ content: this.hit.record.isDir ? '复制文件夹' : '复制文件', labelInfo: 'Ctrl+C' })
        .onClick(() => {
          this.closeMenu();
          this.onCopyFile(this.hit.record);
        })
      MenuItem({ content: '复制完整路径', labelInfo: 'Ctrl+Shift+C' })
        .onClick(() => {
          this.closeMenu();
          this.onCopyPath(this.hit.record);
        })
      MenuItem({ content: '复制文件名' })
        .onClick(() => {
          this.closeMenu();
          this.onCopyName(this.hit.record);
        })
    }
    .width(240)
  }

  @Builder
  Badge() {
    Stack() {
      if (this.hit.record.isDir) {
        Image($r('app.media.ic_folder'))
          .width(18)
          .height(18)
          .fillColor(kindBadgeFg(this.hit.record.kind))
      } else {
        Text(badgeText(this.hit.record))
          .fontSize(badgeText(this.hit.record).length >= 4 ? 8.5 : 10)
          .fontWeight(FontWeight.Bold)
          .fontColor(kindBadgeFg(this.hit.record.kind))
          .letterSpacing(0.2)
          .maxLines(1)
      }
    }
    .width(34)
    .height(34)
    .borderRadius(10)
    .backgroundColor(kindBadgeBg(this.hit.record.kind))
    .margin({ right: 12 })
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      // 选中：柔和蓝紫渐变底
      Row()
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: 90,
          colors: [[C_SELECTED_GRAD_START, 0.0], [C_SELECTED_GRAD_END, 1.0]]
        })
        .opacity(this.selected ? 1 : 0)

      // 悬停：浅色底（选中时让位于选中渐变）
      Row()
        .width('100%')
        .height('100%')
        .backgroundColor(this.hovered ? C_HOVER : C_SURFACE)
        .opacity(this.selected ? 0 : 1)

      Row() {
        Row()
          .width(3)
          .height(30)
          .borderRadius(2)
          .linearGradient({
            angle: 180,
            colors: [[C_SELECTED_GRAD_START, 0.0], [C_ACCENT, 1.0]]
          })
          .opacity(this.selected ? 1 : 0)
          .margin({ right: 10 })

        this.Badge()

        Column() {
          Text() {
            ForEach(this.segments(), (seg: TextSegment, index: number) => {
              Span(seg.text)
                .fontColor(seg.match ? C_ACCENT_DARK : C_TEXT)
                .fontWeight(seg.match ? FontWeight.Bold : FontWeight.Medium)
            }, (seg: TextSegment, index: number) => index.toString() + (seg.match ? 'm' : 'n') + seg.text.substring(0, 1))
          }
          .fontSize(14)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

          Text(friendlyPath(this.hit.record.dir))
            .fontSize(11.5)
            .fontColor(this.selected ? C_ACCENT_DARK : C_TEXT_3)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ right: 8 })

        Text(formatListTime(this.hit.record.mtime, this.dayAnchorMs))
          .fontSize(12.5)
          .fontColor(this.selected ? C_TEXT_2 : C_TEXT_META)
          .width(96)
          .maxLines(1)

        Text(formatSize(this.hit.record.size, this.hit.record.isDir))
          .fontSize(12.5)
          .fontWeight(this.selected ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.selected ? C_TEXT_2 : C_TEXT_META)
          .width(60)
          .textAlign(TextAlign.End)
          .maxLines(1)
      }
      .width('100%')
      .height(60)
      .padding({ left: 10, right: 16 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .height(60)
    .onHover((isHover: boolean) => {
      this.hovered = isHover;
    })
    .onClick(() => {
      this.handleRowClick(this.hit.record);
    })
    .onMouse((event: MouseEvent) => {
      if (event.button === MouseButton.Right) {
        this.onSelect(this.hit.record);
      }
    })
    .focusable(true)
    .accessibilityLevel('yes')
    .accessibilityText(resultRowA11y(this.hit.record, this.selected, this.dayAnchorMs))
    .accessibilityDescription(resultRowDesc(this.selected))
    .bindContextMenu(this.RowMenu, ResponseType.RightClick)
  }
}
