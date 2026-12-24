import {
  FileKind,
  FilterOption,
  KIND_FILTER_OPTIONS,
  SIZE_FILTER_OPTIONS,
  SORT_OPTIONS,
  SizeFilter,
  SortBy,
  TIME_FILTER_OPTIONS,
  TimeFilter
} from '../core/Models';
import {
  C_ACCENT,
  C_ACCENT_BORDER,
  C_ACCENT_FOCUS_BORDER,
  C_ACCENT_SOFT,
  C_AMBER,
  C_BORDER,
  C_ELEVATED,
  C_FILL_1,
  C_SHADOW_BOX,
  C_SHADOW_FOCUS,
  C_SHADOW_KNOB,
  C_SURFACE,
  C_TEXT,
  C_TEXT_2,
  C_TEXT_3,
  C_TEXT_4,
  C_TRACK,
  SEARCH_INPUT_ID
} from '../common/Theme';

/**
 * 搜索与筛选头部
 * - TextInput 受 @Link query 控制，输入变化通过 onQueryChanged 通知页面做防抖搜索；
 * - 筛选/排序项用 bindMenu 下拉，选择后调用 onFiltersChanged / onPickSort 立即刷新；
 * - 输入框内按键交给页面的 handleKey 统一处理（方向键、Enter、Esc、Ctrl+K），
 *   已处理的事件会 stopPropagation，避免根容器重复触发。
 */
@Component
export struct SearchHeader {
  @Link query: string;
  @Link matchPath: boolean;
  @Link kindFilter: FileKind;
  @Link timeFilter: TimeFilter;
  @Link sizeFilter: SizeFilter;
  @Prop sortBy: SortBy = SortBy.RELEVANCE;
  @Prop queryErrors: string[] = [];
  onQueryChanged: (value: string) => void = () => {
  };
  onFiltersChanged: () => void = () => {
  };
  onPickSort: (value: SortBy) => void = () => {
  };
  onKey: (event: KeyEvent) => boolean = () => false;
  @State private focused: boolean = false;

  private labelOf(options: FilterOption[], value: number): string {
    for (let i = 0; i < options.length; i++) {
      if (options[i].value === value) {
        return options[i].label;
      }
    }
    return options.length > 0 ? options[0].label : '';
  }

  private kindLabelText(): string {
    return this.labelOf(KIND_FILTER_OPTIONS, this.kindFilter);
  }

  private timeLabelText(): string {
    return this.labelOf(TIME_FILTER_OPTIONS, this.timeFilter);
  }

  private sizeLabelText(): string {
    return this.labelOf(SIZE_FILTER_OPTIONS, this.sizeFilter);
  }

  private sortLabelText(): string {
    if (this.sortBy === SortBy.RELEVANCE && this.query.trim().length === 0) {
      return '最近修改';
    }
    return this.labelOf(SORT_OPTIONS, this.sortBy);
  }

  private kindMenu(): MenuElement[] {
    const items: MenuElement[] = [];
    for (let i = 0; i < KIND_FILTER_OPTIONS.length; i++) {
      const opt: FilterOption = KIND_FILTER_OPTIONS[i];
      const item: MenuElement = {
        value: opt.label,
        action: () => {
          const next: FileKind = opt.value as FileKind;
          if (next !== this.kindFilter) {
            this.kindFilter = next;
            this.onFiltersChanged();
          }
        }
      };
      items.push(item);
    }
    return items;
  }

  private timeMenu(): MenuElement[] {
    const items: MenuElement[] = [];
    for (let i = 0; i < TIME_FILTER_OPTIONS.length; i++) {
      const opt: FilterOption = TIME_FILTER_OPTIONS[i];
      const item: MenuElement = {
        value: opt.label,
        action: () => {
          const next: TimeFilter = opt.value as TimeFilter;
          if (next !== this.timeFilter) {
            this.timeFilter = next;
            this.onFiltersChanged();
          }
        }
      };
      items.push(item);
    }
    return items;
  }

  private sizeMenu(): MenuElement[] {
    const items: MenuElement[] = [];
    for (let i = 0; i < SIZE_FILTER_OPTIONS.length; i++) {
      const opt: FilterOption = SIZE_FILTER_OPTIONS[i];
      const item: MenuElement = {
        value: opt.label,
        action: () => {
          const next: SizeFilter = opt.value as SizeFilter;
          if (next !== this.sizeFilter) {
            this.sizeFilter = next;
            this.onFiltersChanged();
          }
        }
      };
      items.push(item);
    }
    return items;
  }

  private sortMenu(): MenuElement[] {
    const items: MenuElement[] = [];
    for (let i = 0; i < SORT_OPTIONS.length; i++) {
      const opt: FilterOption = SORT_OPTIONS[i];
      const item: MenuElement = {
        value: opt.label,
        action: () => {
          this.onPickSort(opt.value as SortBy);
        }
      };
      items.push(item);
    }
    return items;
  }

  private clearAndFocus(): void {
    this.query = '';
    this.onQueryChanged('');
    focusControl.requestFocus(SEARCH_INPUT_ID);
  }

  @Builder
  ScopeSwitch() {
    Row() {
      Row() {
        Text('文件名')
          .fontSize(12.5)
          .fontWeight(!this.matchPath ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(!this.matchPath ? C_ACCENT : C_TEXT_2)
          .height(26)
          .padding({ left: 10, right: 10 })
          .borderRadius(7)
          .backgroundColor(!this.matchPath ? C_ELEVATED : Color.Transparent)
          .shadow(!this.matchPath ? { radius: 3, color: C_SHADOW_KNOB, offsetY: 1 } : { radius: 0, color: '#00000000' })
          .onClick(() => {
            if (this.matchPath) {
              this.matchPath = false;
              this.onFiltersChanged();
            }
          })
      }
      .height(26)

      Row() {
        Text('路径')
          .fontSize(12.5)
          .fontWeight(this.matchPath ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.matchPath ? C_ACCENT : C_TEXT_2)
          .height(26)
          .padding({ left: 10, right: 10 })
          .borderRadius(7)
          .backgroundColor(this.matchPath ? C_ELEVATED : Color.Transparent)
          .shadow(this.matchPath ? { radius: 3, color: C_SHADOW_KNOB, offsetY: 1 } : { radius: 0, color: '#00000000' })
          .onClick(() => {
            if (!this.matchPath) {
              this.matchPath = true;
              this.onFiltersChanged();
            }
          })
      }
      .height(26)
    }
    .height(32)
    .padding(3)
    .borderRadius(9)
    .backgroundColor(C_TRACK)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  KindChip() {
    Row() {
      Text(this.kindLabelText())
        .fontSize(12.5)
        .fontWeight(this.kindFilter !== FileKind.ANY ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.kindFilter !== FileKind.ANY ? C_ACCENT : C_TEXT_2)
        .maxLines(1)
      Image($r('app.media.ic_chevron_down'))
        .width(13)
        .height(13)
        .fillColor(this.kindFilter !== FileKind.ANY ? C_ACCENT : C_TEXT_3)
        .margin({ left: 2 })
    }
    .height(32)
    .padding({ left: 10, right: 6 })
    .borderRadius(9)
    .backgroundColor(this.kindFilter !== FileKind.ANY ? C_ACCENT_SOFT : C_SURFACE)
    .border({ width: 1, color: this.kindFilter !== FileKind.ANY ? C_ACCENT_BORDER : C_BORDER })
    .bindMenu(this.kindMenu())
  }

  @Builder
  TimeChip() {
    Row() {
      Text(this.timeLabelText())
        .fontSize(12.5)
        .fontWeight(this.timeFilter !== TimeFilter.ANY ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.timeFilter !== TimeFilter.ANY ? C_ACCENT : C_TEXT_2)
        .maxLines(1)
      Image($r('app.media.ic_chevron_down'))
        .width(13)
        .height(13)
        .fillColor(this.timeFilter !== TimeFilter.ANY ? C_ACCENT : C_TEXT_3)
        .margin({ left: 2 })
    }
    .height(32)
    .padding({ left: 10, right: 6 })
    .borderRadius(9)
    .backgroundColor(this.timeFilter !== TimeFilter.ANY ? C_ACCENT_SOFT : C_SURFACE)
    .border({ width: 1, color: this.timeFilter !== TimeFilter.ANY ? C_ACCENT_BORDER : C_BORDER })
    .bindMenu(this.timeMenu())
  }

  @Builder
  SizeChip() {
    Row() {
      Text(this.sizeLabelText())
        .fontSize(12.5)
        .fontWeight(this.sizeFilter !== SizeFilter.ANY ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.sizeFilter !== SizeFilter.ANY ? C_ACCENT : C_TEXT_2)
        .maxLines(1)
      Image($r('app.media.ic_chevron_down'))
        .width(13)
        .height(13)
        .fillColor(this.sizeFilter !== SizeFilter.ANY ? C_ACCENT : C_TEXT_3)
        .margin({ left: 2 })
    }
    .height(32)
    .padding({ left: 10, right: 6 })
    .borderRadius(9)
    .backgroundColor(this.sizeFilter !== SizeFilter.ANY ? C_ACCENT_SOFT : C_SURFACE)
    .border({ width: 1, color: this.sizeFilter !== SizeFilter.ANY ? C_ACCENT_BORDER : C_BORDER })
    .bindMenu(this.sizeMenu())
  }

  @Builder
  SortChip() {
    Row() {
      Image($r('app.media.ic_sort'))
        .width(13)
        .height(13)
        .fillColor(this.sortBy !== SortBy.RELEVANCE ? C_ACCENT : C_TEXT_3)
        .margin({ right: 4 })
      Text(this.sortLabelText())
        .fontSize(12.5)
        .fontWeight(this.sortBy !== SortBy.RELEVANCE ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.sortBy !== SortBy.RELEVANCE ? C_ACCENT : C_TEXT_2)
        .maxLines(1)
      Image($r('app.media.ic_chevron_down'))
        .width(13)
        .height(13)
        .fillColor(this.sortBy !== SortBy.RELEVANCE ? C_ACCENT : C_TEXT_3)
        .margin({ left: 2 })
    }
    .height(32)
    .padding({ left: 8, right: 6 })
    .borderRadius(9)
    .backgroundColor(this.sortBy !== SortBy.RELEVANCE ? C_ACCENT_SOFT : Color.Transparent)
    .border({ width: 1, color: this.sortBy !== SortBy.RELEVANCE ? C_ACCENT_BORDER : Color.Transparent })
    .bindMenu(this.sortMenu())
  }

  build() {
    Column() {
      Row() {
        Image($r('app.media.ic_search'))
          .width(20)
          .height(20)
          .fillColor(this.focused ? C_ACCENT : C_TEXT_3)
          .margin({ right: 10 })

        TextInput({
          text: this.query,
          placeholder: this.matchPath ? '在完整路径中搜索，例如 项目/2026 报告' :
            '搜索文件名，或输入 kind:image、size:>100mb'
        })
          .id(SEARCH_INPUT_ID)
          .layoutWeight(1)
          .height(52)
          .fontSize(16)
          .fontColor(C_TEXT)
          .placeholderColor(C_TEXT_4)
          .placeholderFont({ size: 15.5 })
          .backgroundColor(Color.Transparent)
          .borderWidth(0)
          .padding(0)
          .caretColor(C_ACCENT)
          .enterKeyType(EnterKeyType.Search)
          .onChange((value: string) => {
            this.query = value;
            this.onQueryChanged(value);
          })
          .onFocus(() => {
            this.focused = true;
          })
          .onBlur(() => {
            this.focused = false;
          })
          .onKeyEvent((event: KeyEvent) => {
            if (this.onKey(event)) {
              event.stopPropagation();
            }
          })

        if (this.query.length > 0) {
          Stack() {
            Image($r('app.media.ic_close'))
              .width(12)
              .height(12)
              .fillColor(C_TEXT_3)
          }
          .width(24)
          .height(24)
          .borderRadius(12)
          .backgroundColor(C_TRACK)
          .margin({ left: 8 })
          .onClick(() => {
            this.clearAndFocus();
          })
        } else if (!this.focused) {
          Text('Ctrl K')
            .fontSize(11)
            .fontColor(C_TEXT_3)
            .backgroundColor(C_FILL_1)
            .border({ width: 1, color: C_BORDER })
            .borderRadius(6)
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
            .margin({ left: 8 })
        }
      }
      .width('100%')
      .height(54)
      .padding({ left: 16, right: 13 })
      .backgroundColor(C_SURFACE)
      .borderRadius(14)
      .border({ width: 1, color: this.focused ? C_ACCENT_FOCUS_BORDER : C_BORDER })
      .shadow(this.focused ? { radius: 12, color: C_SHADOW_FOCUS, offsetY: 3 } : { radius: 6, color: C_SHADOW_BOX, offsetY: 2 })

      Row() {
        Row() {
          this.ScopeSwitch()
          this.KindChip()
          this.TimeChip()
          this.SizeChip()
        }
        .layoutWeight(1)

        this.SortChip()
      }
      .width('100%')
      .margin({ top: 10 })
      .alignItems(VerticalAlign.Center)

      if (this.queryErrors.length > 0) {
        Row() {
          Image($r('app.media.ic_warn'))
            .width(13)
            .height(13)
            .fillColor(C_AMBER)
            .margin({ right: 5 })
          Text('已忽略：' + this.queryErrors.join('；'))
            .fontSize(11.5)
            .fontColor(C_AMBER)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .margin({ top: 7 })
        .alignItems(VerticalAlign.Center)
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 18 })
    .alignItems(HorizontalAlign.Start)
  }
}
