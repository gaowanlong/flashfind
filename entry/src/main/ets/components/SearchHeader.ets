import { LengthMetrics } from '@kit.ArkUI';
import { searchInputA11y, searchInputDesc } from '../core/A11y';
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
  C_BORDER_SOFT,
  C_FILL_1,
  C_ON_ACCENT,
  C_SHADOW_CARD,
  C_SHADOW_FOCUS,
  C_SHADOW_KNOB,
  C_SURFACE,
  C_TEXT,
  C_TEXT_2,
  C_TEXT_3,
  C_TEXT_4,
  C_TRACK,
  C_TRANSPARENT,
  SEARCH_INPUT_ID
} from '../common/Theme';

/**
 * 搜索与筛选头部
 * - TextInput 受 @Link query 控制，输入变化通过 onQueryChanged 通知页面做防抖搜索；
 * - 筛选/排序项用 bindMenu 下拉，选择后调用 onFiltersChanged / onPickSort 立即刷新；
 * - 输入框内按键交给页面的 handleKey 统一处理（来源标记为搜索框：存在文本选区时 Ctrl+C / Ctrl+Shift+C
 *   留给文本复制；无选区时仍按全局快捷键复制选中文件；方向键 / Enter / Esc / F2 / F5 / Ctrl+K 走快捷键路由），
 *   已处理的事件会 stopPropagation，避免根容器再按全局来源重复处理；
 * - 通过 onTextSelectionChanged 把「搜索框内是否有非空文本选区」上报给页面，供按键路由分流 Ctrl+C。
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
  /** 当前限定的索引位置名称（空串表示全部位置），仅用于无障碍语义描述 */
  @Prop scopeName: string = '';
  onQueryChanged: (value: string) => void = () => {
  };
  onFiltersChanged: () => void = () => {
  };
  onPickSort: (value: SortBy) => void = () => {
  };
  onKey: (event: KeyEvent) => boolean = () => false;
  onTextSelectionChanged: (hasSelection: boolean) => void = () => {
  };
  @State private focused: boolean = false;
  private hasTextSelection: boolean = false;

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
    this.setTextSelected(false);
    this.onQueryChanged('');
    focusControl.requestFocus(SEARCH_INPUT_ID);
  }

  /** 文本选区状态变化时同步给页面（只在变化时回调，避免频繁触发） */
  private setTextSelected(selected: boolean): void {
    if (this.hasTextSelection === selected) {
      return;
    }
    this.hasTextSelection = selected;
    this.onTextSelectionChanged(selected);
  }

  @Builder
  ScopeSwitch() {
    Row() {
      Row() {
        Text('文件名')
          .fontSize(12)
          .fontWeight(!this.matchPath ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(!this.matchPath ? C_ACCENT : C_TEXT_3)
          .height(26)
          .padding({ left: 6, right: 6 })
          .borderRadius(8)
          .backgroundColor(!this.matchPath ? C_SURFACE : Color.Transparent)
          .shadow(!this.matchPath ? { radius: 4, color: C_SHADOW_KNOB, offsetY: 1 } : { radius: 0, color: C_TRANSPARENT })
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
          .fontSize(12)
          .fontWeight(this.matchPath ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.matchPath ? C_ACCENT : C_TEXT_3)
          .height(26)
          .padding({ left: 6, right: 6 })
          .borderRadius(8)
          .backgroundColor(this.matchPath ? C_SURFACE : Color.Transparent)
          .shadow(this.matchPath ? { radius: 4, color: C_SHADOW_KNOB, offsetY: 1 } : { radius: 0, color: C_TRANSPARENT })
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
    .padding(2)
    .borderRadius(11)
    .backgroundColor(C_TRACK)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  KindChip() {
    Row() {
      Text(this.kindLabelText())
        .fontSize(12)
        .fontWeight(this.kindFilter !== FileKind.ANY ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.kindFilter !== FileKind.ANY ? C_ACCENT : C_TEXT_2)
        .maxLines(1)
      Image($r('app.media.ic_chevron_down'))
        .width(12)
        .height(12)
        .fillColor(this.kindFilter !== FileKind.ANY ? C_ACCENT : C_TEXT_3)
        .margin({ left: 1 })
    }
    .height(32)
    .padding({ left: 7, right: 5 })
    .borderRadius(10)
    .backgroundColor(this.kindFilter !== FileKind.ANY ? C_ACCENT_SOFT : C_FILL_1)
    .border({ width: 1, color: this.kindFilter !== FileKind.ANY ? C_ACCENT_BORDER : Color.Transparent })
    .bindMenu(this.kindMenu())
  }

  @Builder
  TimeChip() {
    Row() {
      Text(this.timeLabelText())
        .fontSize(12)
        .fontWeight(this.timeFilter !== TimeFilter.ANY ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.timeFilter !== TimeFilter.ANY ? C_ACCENT : C_TEXT_2)
        .maxLines(1)
      Image($r('app.media.ic_chevron_down'))
        .width(12)
        .height(12)
        .fillColor(this.timeFilter !== TimeFilter.ANY ? C_ACCENT : C_TEXT_3)
        .margin({ left: 1 })
    }
    .height(32)
    .padding({ left: 7, right: 5 })
    .borderRadius(10)
    .backgroundColor(this.timeFilter !== TimeFilter.ANY ? C_ACCENT_SOFT : C_FILL_1)
    .border({ width: 1, color: this.timeFilter !== TimeFilter.ANY ? C_ACCENT_BORDER : Color.Transparent })
    .bindMenu(this.timeMenu())
  }

  @Builder
  SizeChip() {
    Row() {
      Text(this.sizeLabelText())
        .fontSize(12)
        .fontWeight(this.sizeFilter !== SizeFilter.ANY ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.sizeFilter !== SizeFilter.ANY ? C_ACCENT : C_TEXT_2)
        .maxLines(1)
      Image($r('app.media.ic_chevron_down'))
        .width(12)
        .height(12)
        .fillColor(this.sizeFilter !== SizeFilter.ANY ? C_ACCENT : C_TEXT_3)
        .margin({ left: 1 })
    }
    .height(32)
    .padding({ left: 7, right: 5 })
    .borderRadius(10)
    .backgroundColor(this.sizeFilter !== SizeFilter.ANY ? C_ACCENT_SOFT : C_FILL_1)
    .border({ width: 1, color: this.sizeFilter !== SizeFilter.ANY ? C_ACCENT_BORDER : Color.Transparent })
    .bindMenu(this.sizeMenu())
  }

  @Builder
  SortChip() {
    Row() {
      Image($r('app.media.ic_sort'))
        .width(12)
        .height(12)
        .fillColor(this.sortBy !== SortBy.RELEVANCE ? C_ACCENT : C_TEXT_3)
        .margin({ right: 2 })
      Text(this.sortLabelText())
        .fontSize(12)
        .fontWeight(this.sortBy !== SortBy.RELEVANCE ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.sortBy !== SortBy.RELEVANCE ? C_ACCENT : C_TEXT_2)
        .maxLines(1)
      Image($r('app.media.ic_chevron_down'))
        .width(12)
        .height(12)
        .fillColor(this.sortBy !== SortBy.RELEVANCE ? C_ACCENT : C_TEXT_3)
        .margin({ left: 1 })
    }
    .height(32)
    .padding({ left: 6, right: 5 })
    .borderRadius(10)
    .backgroundColor(this.sortBy !== SortBy.RELEVANCE ? C_ACCENT_SOFT : Color.Transparent)
    .border({ width: 1, color: this.sortBy !== SortBy.RELEVANCE ? C_ACCENT_BORDER : Color.Transparent })
    .margin({ left: 4 })
    .bindMenu(this.sortMenu())
  }

  build() {
    Column() {
      Column() {
        // 搜索输入行
        Row() {
          Stack() {
            Image($r('app.media.ic_search'))
              .width(18)
              .height(18)
              .fillColor(this.focused ? C_ON_ACCENT : C_ACCENT)
          }
          .width(36)
          .height(36)
          .borderRadius(11)
          .backgroundColor(this.focused ? C_ACCENT : C_ACCENT_SOFT)
          .margin({ right: 11 })

          TextInput({
            text: this.query,
            placeholder: this.matchPath ? '搜索完整路径，空格分隔多个关键词同时匹配' :
              '搜索文件名，空格分隔多个关键词同时匹配'
          })
            .id(SEARCH_INPUT_ID)
            .focusable(true)
            .accessibilityLevel('yes')
            .accessibilityText(searchInputA11y(this.matchPath, this.scopeName))
            .accessibilityDescription(searchInputDesc())
            .layoutWeight(1)
            .height(52)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_TEXT)
            .placeholderColor(C_TEXT_4)
            .placeholderFont({ size: 15 })
            .backgroundColor(Color.Transparent)
            .borderWidth(0)
            .padding(0)
            .caretColor(C_ACCENT)
            .enterKeyType(EnterKeyType.Search)
            .onChange((value: string) => {
              this.query = value;
              // 文本变化后原选区已塌缩为光标，不再视为文本选区
              this.setTextSelected(false);
              this.onQueryChanged(value);
            })
            .onFocus(() => {
              this.focused = true;
            })
            .onBlur(() => {
              this.focused = false;
              this.setTextSelected(false);
            })
            .onTextSelectionChange((selectionStart: number, selectionEnd: number) => {
              this.setTextSelected(selectionEnd > selectionStart);
            })
            .onKeyEvent((event: KeyEvent) => {
              if (this.onKey(event)) {
                event.stopPropagation();
              }
            })

          if (this.query.length > 0) {
            Stack() {
              Image($r('app.media.ic_close'))
                .width(11)
                .height(11)
                .fillColor(C_TEXT_3)
            }
            .width(26)
            .height(26)
            .borderRadius(13)
            .backgroundColor(C_FILL_1)
            .margin({ left: 8 })
            .onClick(() => {
              this.clearAndFocus();
            })
          } else if (!this.focused) {
            Text('Ctrl K')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_TEXT_3)
              .backgroundColor(C_FILL_1)
              .border({ width: 1, color: C_BORDER_SOFT })
              .borderRadius(7)
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .margin({ left: 8 })
          }
        }
        .width('100%')
        .height(60)
        .padding({ left: 12, right: 14 })

        Divider()
          .color(C_BORDER_SOFT)
          .strokeWidth(1)
          .margin({ left: 14, right: 14 })

        // 范围 / 筛选 / 排序
        Row() {
          // 筛选组使用可换行的 Flex：窗口较窄时自动换行而不是互相挤压/重叠
          Flex({
            wrap: FlexWrap.Wrap,
            alignItems: ItemAlign.Center,
            space: { main: LengthMetrics.vp(5), cross: LengthMetrics.vp(4) }
          }) {
            this.ScopeSwitch()
            this.KindChip()
            this.TimeChip()
            this.SizeChip()
          }
          .layoutWeight(1)

          this.SortChip()
        }
        .width('100%')
        .padding({ left: 10, right: 8, top: 9, bottom: 10 })
        .alignItems(VerticalAlign.Top)

        if (this.queryErrors.length > 0) {
          Row() {
            Image($r('app.media.ic_warn'))
              .width(13)
              .height(13)
              .fillColor(C_AMBER)
              .margin({ right: 6 })
            Text('已忽略：' + this.queryErrors.join('；'))
              .fontSize(11.5)
              .fontColor(C_AMBER)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
          .padding({ left: 14, right: 14, bottom: 11 })
          .alignItems(VerticalAlign.Center)
        }
      }
      .width('100%')
      .backgroundColor(C_SURFACE)
      .borderRadius(18)
      .border({ width: 1, color: this.focused ? C_ACCENT_FOCUS_BORDER : C_BORDER })
      .shadow({
        radius: this.focused ? 22 : 16,
        color: this.focused ? C_SHADOW_FOCUS : C_SHADOW_CARD,
        offsetY: this.focused ? 6 : 4
      })
    }
    .width('100%')
    .padding({ left: 20, right: 14, top: 16 })
    .alignItems(HorizontalAlign.Start)
  }
}
