import { FileRecord, SearchHit, SortBy } from '../core/Models';
import {
  C_ACCENT,
  C_ARROW_MUTED,
  C_BORDER,
  C_BORDER_SOFT,
  C_SHADOW_CARD,
  C_SURFACE,
  C_SURFACE_2,
  C_TEXT_3
} from '../common/Theme';
import { FileDataSource } from './FileDataSource';
import { ResultRow } from './ResultRow';

/**
 * 搜索结果表格：固定表头 + LazyForEach 虚拟列表。
 * 表头点击在「名称 / 修改时间 / 大小」间切换排序，再点一次反向；
 * selectedPath 变化时自动滚动到对应行（供方向键导航）。
 */
@Component
export struct ResultList {
  @Prop @Watch('onHitsChanged') hits: SearchHit[] = [];
  @Prop @Watch('onSelectedChanged') selectedPath: string = '';
  @Prop sortBy: SortBy = SortBy.RELEVANCE;
  @Prop sortDesc: boolean = true;
  /** 结果行时间基准（当天本地零点）：只有跨天才会变化，避免分钟级时钟重算全部可见行 */
  @Prop dayAnchorMs: number = 0;
  @Prop total: number = 0;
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
  onSortClick: (sortBy: SortBy) => void = () => {
  };
  private dataSource: FileDataSource = new FileDataSource();
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.dataSource.setData(this.hits);
  }

  onHitsChanged(): void {
    this.dataSource.setData(this.hits);
    if (this.hits.length > 0) {
      this.scroller.scrollToIndex(0);
    }
  }

  onSelectedChanged(): void {
    const index: number = this.dataSource.indexOfPath(this.selectedPath);
    if (index >= 0) {
      this.scroller.scrollToIndex(index, true, ScrollAlign.AUTO);
    }
  }

  private arrowColor(column: SortBy): Resource {
    return this.sortBy === column ? C_ACCENT : C_ARROW_MUTED;
  }

  build() {
    Column() {
      // 表头
      Row() {
        Row()
          .width(3)
          .margin({ right: 10 })
        Text('名称')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.sortBy === SortBy.NAME ? C_ACCENT : C_TEXT_3)
        if (this.sortBy === SortBy.NAME) {
          Image($r('app.media.ic_arrow_up'))
            .width(10)
            .height(10)
            .fillColor(C_ACCENT)
            .margin({ left: 3 })
            .rotate({ angle: this.sortDesc ? 180 : 0 })
        }
        Blank()
        Row() {
          Text('修改时间')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.sortBy === SortBy.MTIME ? C_ACCENT : C_TEXT_3)
          if (this.sortBy === SortBy.MTIME) {
            Image($r('app.media.ic_arrow_up'))
              .width(10)
              .height(10)
              .fillColor(C_ACCENT)
              .margin({ left: 3 })
              .rotate({ angle: this.sortDesc ? 180 : 0 })
          }
        }
        .width(96)
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.onSortClick(SortBy.MTIME);
        })

        Row() {
          Text('大小')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.sortBy === SortBy.SIZE ? C_ACCENT : C_TEXT_3)
          if (this.sortBy === SortBy.SIZE) {
            Image($r('app.media.ic_arrow_up'))
              .width(10)
              .height(10)
              .fillColor(C_ACCENT)
              .margin({ left: 3 })
              .rotate({ angle: this.sortDesc ? 180 : 0 })
          }
        }
        .width(60)
        .justifyContent(FlexAlign.End)
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.onSortClick(SortBy.SIZE);
        })
      }
      .width('100%')
      .height(40)
      .padding({ left: 12, right: 16 })
      .alignItems(VerticalAlign.Center)
      .backgroundColor(C_SURFACE_2)
      .border({ width: { bottom: 1 }, color: C_BORDER_SOFT })

      List({ scroller: this.scroller }) {
        LazyForEach(this.dataSource, (hit: SearchHit) => {
          ListItem() {
            ResultRow({
              hit: hit,
              selected: this.selectedPath === hit.record.path,
              dayAnchorMs: this.dayAnchorMs,
              onSelect: this.onSelect,
              onOpen: this.onOpen,
              onReveal: this.onReveal,
              onCopyPath: this.onCopyPath,
              onCopyName: this.onCopyName,
              onCopyFile: this.onCopyFile,
              onRename: this.onRename
            })
          }
        }, (hit: SearchHit) => hit.record.path)
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.None)
      .divider({ strokeWidth: 0.5, color: C_BORDER_SOFT, startMargin: 60, endMargin: 16 })
      .cachedCount(8)
    }
    .width('100%')
    .layoutWeight(1)
    .backgroundColor(C_SURFACE)
    .borderRadius(18)
    .border({ width: 1, color: C_BORDER })
    .shadow({ radius: 24, color: C_SHADOW_CARD, offsetY: 6 })
    .clip(true)
  }
}
