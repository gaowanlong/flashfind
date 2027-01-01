import { IndexRoot, RootStatus, ScanProgress } from '../core/Models';
import { formatNumber, formatRelativeTime, friendlyPath } from '../core/Formatters';
import { addFolderA11y, allRootsItemA11y, rootItemA11y, rootItemDesc } from '../core/A11y';
import { STR_ADD_FOLDER, STR_INDEX_SETTINGS, STR_REFRESH_INDEX } from '../common/Strings';
import {
  C_ACCENT,
  C_ACCENT_BORDER,
  C_ACCENT_DASHED_BORDER,
  C_ACCENT_GRAD_END,
  C_ACCENT_GRAD_START,
  C_ACCENT_SOFT,
  C_ACCENT_SUB,
  C_AMBER,
  C_AMBER_BG,
  C_AMBER_STRONG,
  C_BORDER_SOFT,
  C_FILL_1,
  C_FILL_2,
  C_GREEN,
  C_HOVER_SOFT,
  C_ICON_MUTED,
  C_ON_ACCENT,
  C_RED,
  C_RED_BG,
  C_SHADOW_ACCENT,
  C_SHADOW_CARD,
  C_SIDEBAR_GRAD_END,
  C_SIDEBAR_GRAD_START,
  C_SURFACE,
  C_TEXT,
  C_TEXT_2,
  C_TEXT_3,
  C_TEXT_4,
  C_TRANSPARENT
} from '../common/Theme';

@Component
export struct Sidebar {
  @Prop roots: IndexRoot[] = [];
  @Prop activeRootId: string = '';
  @Prop totalCount: number = 0;
  @Prop issueCount: number = 0;
  @Prop scanning: boolean = false;
  @Prop scanningRootId: string = '';
  @Prop progress: ScanProgress | null = null;
  @Prop nowMs: number = 0;
  onSelectRoot: (rootId: string) => void = () => {
  };
  onAddRoot: () => void = () => {
  };
  onOpenSettings: () => void = () => {
  };
  onRefreshAll: () => void = () => {
  };
  @State private hoverKey: string = '';

  private rootCount(root: IndexRoot): number {
    return root.fileCount + root.folderCount;
  }

  private rootSub(root: IndexRoot): string {
    if (this.scanningRootId === root.id) {
      return '正在更新索引…';
    }
    if (root.status === RootStatus.UNAVAILABLE) {
      return '目录不可访问';
    }
    if (root.status === RootStatus.EMPTY) {
      return friendlyPath(root.path) + ' · 待扫描';
    }
    return friendlyPath(root.path);
  }

  private latestScanAt(): number {
    let latest: number = 0;
    for (let i = 0; i < this.roots.length; i++) {
      if (this.roots[i].lastScanAt > latest) {
        latest = this.roots[i].lastScanAt;
      }
    }
    return latest;
  }

  private healthTitle(): string {
    if (this.scanning) {
      return '正在更新索引';
    }
    if (this.issueCount > 0) {
      return '索引需关注';
    }
    if (this.roots.length === 0) {
      return '等待建立索引';
    }
    return '索引已就绪';
  }

  private healthSub(): string {
    if (this.scanning) {
      if (this.progress !== null) {
        return '已发现 ' + formatNumber(this.progress.filesSeen) + ' 项';
      }
      return '准备扫描…';
    }
    if (this.roots.length === 0) {
      return '添加文件夹后即可搜索';
    }
    if (this.issueCount > 0) {
      return '共 ' + formatNumber(this.totalCount) + ' 项 · ' + this.issueCount.toString() + ' 条异常';
    }
    return '共 ' + formatNumber(this.totalCount) + ' 项 · ' + formatRelativeTime(this.latestScanAt(), this.nowMs) + '更新';
  }

  private healthColor(): Resource {
    if (this.scanning) {
      return C_ACCENT;
    }
    if (this.issueCount > 0) {
      return C_AMBER_STRONG;
    }
    if (this.roots.length === 0) {
      return C_TEXT_4;
    }
    return C_GREEN;
  }

  @Builder
  Brand() {
    Row() {
      Stack() {
        Image($r('app.media.ic_bolt'))
          .width(20)
          .height(20)
          .fillColor(C_ON_ACCENT)
      }
      .width(38)
      .height(38)
      .borderRadius(12)
      .linearGradient({
        angle: 135,
        colors: [[C_ACCENT_GRAD_START, 0.0], [C_ACCENT_GRAD_END, 1.0]]
      })
      .shadow({ radius: 12, color: C_SHADOW_ACCENT, offsetY: 4 })

      Column() {
        Text('闪搜')
          .fontSize(18.5)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_TEXT)
          .letterSpacing(0.6)
        Text('FLASHFIND')
          .fontSize(9)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT_4)
          .letterSpacing(1.8)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 11 })
    }
    .width('100%')
    .padding({ left: 18, right: 16, top: 20, bottom: 16 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  SectionLabel(label: string) {
    Text(label)
      .fontSize(11)
      .fontWeight(FontWeight.Medium)
      .fontColor(C_TEXT_4)
      .letterSpacing(1)
      .width('100%')
      .padding({ left: 10, top: 6, bottom: 8 })
  }

  @Builder
  AllRow() {
    Row() {
      Stack() {
        Image($r('app.media.ic_grid'))
          .width(15)
          .height(15)
          .fillColor(this.activeRootId === '' ? C_ON_ACCENT : C_ICON_MUTED)
      }
      .width(30)
      .height(30)
      .borderRadius(10)
      .backgroundColor(this.activeRootId === '' ? C_ACCENT : C_FILL_1)
      .margin({ right: 9 })

      Column() {
        Text('全部位置')
          .fontSize(13.5)
          .fontWeight(this.activeRootId === '' ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.activeRootId === '' ? C_ACCENT : C_TEXT)
          .maxLines(1)
        Text(this.roots.length.toString() + ' 个索引位置')
          .fontSize(11)
          .fontColor(this.activeRootId === '' ? C_ACCENT_SUB : C_TEXT_3)
          .margin({ top: 2 })
          .maxLines(1)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(formatNumber(this.totalCount))
        .fontSize(11.5)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.activeRootId === '' ? C_ACCENT : C_TEXT_3)
    }
    .width('100%')
    .height(54)
    .padding({ left: 8, right: 10 })
    .borderRadius(14)
    .backgroundColor(this.activeRootId === '' ? C_SURFACE :
      (this.hoverKey === '__all__' ? C_HOVER_SOFT : Color.Transparent))
    .border({ width: 1, color: this.activeRootId === '' ? C_ACCENT_BORDER : Color.Transparent })
    .shadow(this.activeRootId === '' ? { radius: 12, color: C_SHADOW_CARD, offsetY: 3 } : { radius: 0, color: C_TRANSPARENT })
    .onHover((isHover: boolean) => {
      if (isHover) {
        this.hoverKey = '__all__';
      } else if (this.hoverKey === '__all__') {
        this.hoverKey = '';
      }
    })
    .onClick(() => {
      this.onSelectRoot('');
    })
    .focusable(true)
    .accessibilityLevel('yes')
    .accessibilityText(allRootsItemA11y(this.roots.length, this.totalCount, this.activeRootId === ''))
    .accessibilityDescription('按回车切换到全部位置的搜索结果')
  }

  @Builder
  RootRow(root: IndexRoot) {
    Row() {
      Stack() {
        Image($r('app.media.ic_folder'))
          .width(16)
          .height(16)
          .fillColor(this.activeRootId === root.id ? C_ON_ACCENT : C_ICON_MUTED)
      }
      .width(30)
      .height(30)
      .borderRadius(10)
      .backgroundColor(this.activeRootId === root.id ? C_ACCENT : C_FILL_1)
      .margin({ right: 9 })

      Column() {
        Text(root.name)
          .fontSize(13.5)
          .fontWeight(this.activeRootId === root.id ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.activeRootId === root.id ? C_ACCENT : C_TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.rootSub(root))
          .fontSize(11)
          .fontColor(this.activeRootId === root.id ? C_ACCENT_SUB : C_TEXT_3)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.scanningRootId === root.id) {
        LoadingProgress()
          .width(15)
          .height(15)
          .color(C_ACCENT)
          .margin({ left: 4 })
      } else if (root.status === RootStatus.NEEDS_AUTH) {
        Text('需授权')
          .fontSize(10)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_AMBER)
          .backgroundColor(C_AMBER_BG)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(6)
          .margin({ left: 4 })
      } else if (root.status === RootStatus.UNAVAILABLE) {
        Text('不可用')
          .fontSize(10)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_RED)
          .backgroundColor(C_RED_BG)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(6)
          .margin({ left: 4 })
      } else {
        Text(formatNumber(this.rootCount(root)))
          .fontSize(11.5)
          .fontWeight(this.activeRootId === root.id ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.activeRootId === root.id ? C_ACCENT : C_TEXT_3)
          .margin({ left: 4 })
      }
    }
    .width('100%')
    .height(54)
    .padding({ left: 8, right: 10 })
    .borderRadius(14)
    .backgroundColor(this.activeRootId === root.id ? C_SURFACE :
      (this.hoverKey === root.id ? C_HOVER_SOFT : Color.Transparent))
    .border({ width: 1, color: this.activeRootId === root.id ? C_ACCENT_BORDER : Color.Transparent })
    .shadow(this.activeRootId === root.id ? { radius: 12, color: C_SHADOW_CARD, offsetY: 3 } : { radius: 0, color: C_TRANSPARENT })
    .margin({ top: 4 })
    .onHover((isHover: boolean) => {
      if (isHover) {
        this.hoverKey = root.id;
      } else if (this.hoverKey === root.id) {
        this.hoverKey = '';
      }
    })
    .onClick(() => {
      this.onSelectRoot(root.id);
    })
    .focusable(true)
    .accessibilityLevel('yes')
    .accessibilityText(rootItemA11y(root, this.activeRootId === root.id, this.scanning && this.scanningRootId === root.id))
    .accessibilityDescription(rootItemDesc(this.activeRootId === root.id))
  }

  @Builder
  AddRootButton() {
    Row() {
      Stack() {
        Image($r('app.media.ic_plus'))
          .width(12)
          .height(12)
          .fillColor(C_ACCENT)
      }
      .width(20)
      .height(20)
      .borderRadius(6)
      .backgroundColor(C_ACCENT_SOFT)
      .margin({ right: 7 })
      Text(STR_ADD_FOLDER)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(C_ACCENT)
    }
    .width('100%')
    .height(40)
    .justifyContent(FlexAlign.Center)
    .borderRadius(12)
    .backgroundColor(this.hoverKey === '__add__' ? C_ACCENT_SOFT : C_SURFACE)
    .border({ width: 1, color: C_ACCENT_DASHED_BORDER, style: BorderStyle.Dashed })
    .margin({ top: 10 })
    .onHover((isHover: boolean) => {
      if (isHover) {
        this.hoverKey = '__add__';
      } else if (this.hoverKey === '__add__') {
        this.hoverKey = '';
      }
    })
    .onClick(() => {
      this.onAddRoot();
    })
    .focusable(true)
    .accessibilityLevel('yes')
    .accessibilityText(STR_ADD_FOLDER)
    .accessibilityDescription(addFolderA11y())
  }

  @Builder
  SettingsItem() {
    Row() {
      Image($r('app.media.ic_settings'))
        .width(16)
        .height(16)
        .fillColor(C_TEXT_2)
      Text(STR_INDEX_SETTINGS)
        .fontSize(13)
        .fontColor(C_TEXT_2)
        .margin({ left: 9 })
        .layoutWeight(1)
      if (this.issueCount > 0) {
        Text(this.issueCount.toString())
          .fontSize(10.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_AMBER)
          .backgroundColor(C_AMBER_BG)
          .padding({ left: 6, right: 6, top: 1, bottom: 1 })
          .borderRadius(8)
      }
    }
    .width('100%')
    .height(38)
    .padding({ left: 10, right: 10 })
    .borderRadius(10)
    .backgroundColor(this.hoverKey === '__settings__' ? C_HOVER_SOFT : Color.Transparent)
    .onHover((isHover: boolean) => {
      if (isHover) {
        this.hoverKey = '__settings__';
      } else if (this.hoverKey === '__settings__') {
        this.hoverKey = '';
      }
    })
    .onClick(() => {
      this.onOpenSettings();
    })
    .focusable(true)
    .accessibilityLevel('yes')
    .accessibilityText(STR_INDEX_SETTINGS + (this.issueCount > 0 ? '，' + this.issueCount.toString() + ' 条异常待查看' : ''))
    .accessibilityDescription('打开索引设置抽屉：索引位置、排除规则、异常与诊断信息')
  }

  @Builder
  RefreshItem() {
    Row() {
      Image($r('app.media.ic_refresh'))
        .width(16)
        .height(16)
        .fillColor(this.scanning ? C_TEXT_4 : C_TEXT_2)
      Text(this.scanning ? '正在更新索引' : STR_REFRESH_INDEX)
        .fontSize(13)
        .fontColor(this.scanning ? C_TEXT_4 : C_TEXT_2)
        .margin({ left: 9 })
        .layoutWeight(1)
      Text('F5')
        .fontSize(10)
        .fontWeight(FontWeight.Medium)
        .fontColor(C_TEXT_4)
        .backgroundColor(C_FILL_2)
        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
        .borderRadius(5)
    }
    .width('100%')
    .height(38)
    .padding({ left: 10, right: 10 })
    .borderRadius(10)
    .backgroundColor(this.hoverKey === '__refresh__' && !this.scanning ? C_HOVER_SOFT : Color.Transparent)
    .onHover((isHover: boolean) => {
      if (isHover) {
        this.hoverKey = '__refresh__';
      } else if (this.hoverKey === '__refresh__') {
        this.hoverKey = '';
      }
    })
    .onClick(() => {
      if (!this.scanning) {
        this.onRefreshAll();
      }
    })
    .focusable(true)
    .accessibilityLevel('yes')
    .accessibilityText(this.scanning ? '正在更新索引，请稍候' : STR_REFRESH_INDEX + '，快捷键 F5')
    .accessibilityDescription('对全部已授权位置执行增量刷新')
  }

  @Builder
  HealthCard() {
    Row() {
      if (this.scanning) {
        LoadingProgress()
          .width(12)
          .height(12)
          .color(C_ACCENT)
          .margin({ right: 6 })
      } else {
        Circle()
          .width(8)
          .height(8)
          .fill(this.healthColor())
          .margin({ right: 7 })
      }
      Column() {
        Text(this.healthTitle())
          .fontSize(12.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT)
          .maxLines(1)
        Text(this.healthSub())
          .fontSize(11)
          .fontColor(C_TEXT_3)
          .margin({ top: 3 })
          .maxLines(2)
          .lineHeight(15)
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 10, right: 8, top: 8, bottom: 6 })
    .alignItems(VerticalAlign.Top)
  }

  build() {
    Column() {
      this.Brand()

      Scroll() {
        Column() {
          this.SectionLabel('索引范围')
          this.AllRow()
          ForEach(this.roots, (root: IndexRoot) => {
            this.RootRow(root)
          }, (root: IndexRoot) => root.id + '|' + root.status + '|' + root.fileCount + '|' + root.folderCount + '|' +
          root.path + '|' + (this.scanningRootId === root.id ? '1' : '0'))
          this.AddRootButton()
          if (this.roots.length === 0) {
            Text('添加桌面、文档、下载等常用文件夹。闪搜只在您授权的目录内建立索引，数据全部留在本机。')
              .fontSize(11.5)
              .fontColor(C_TEXT_3)
              .lineHeight(18)
              .padding({ left: 10, right: 10, top: 12 })
              .width('100%')
          }
        }
        .width('100%')
        .padding({ left: 12, right: 12 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.None)

      Column() {
        this.SettingsItem()
        this.RefreshItem()
        Divider().color(C_BORDER_SOFT).strokeWidth(1).margin({ left: 8, right: 8, top: 4, bottom: 4 })
        this.HealthCard()
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 6, bottom: 8 })
      .backgroundColor(C_SURFACE)
      .borderRadius(16)
      .border({ width: 1, color: C_BORDER_SOFT })
      .shadow({ radius: 14, color: C_SHADOW_CARD, offsetY: 4 })
      .margin({ left: 12, right: 12, bottom: 14 })
    }
    .width('100%')
    .height('100%')
    .linearGradient({
      angle: 180,
      colors: [[C_SIDEBAR_GRAD_START, 0.0], [C_SIDEBAR_GRAD_END, 1.0]]
    })
    .border({ width: { right: 1 }, color: C_BORDER_SOFT })
  }
}
