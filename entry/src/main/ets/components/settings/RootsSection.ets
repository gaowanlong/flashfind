import { IndexRoot, RootStatus } from '../../core/Models';
import { formatNumber, formatRelativeTime, formatScanDuration, friendlyPath } from '../../core/Formatters';
import {
  rootReauthA11y,
  rootRebuildA11y,
  rootRemoveA11y,
  rootRemoveCancelA11y,
  rootRemoveConfirmA11y
} from '../../core/A11y';
import {
  STR_ADD_FOLDER,
  STR_CANCEL,
  STR_CONFIRM_REMOVE,
  STR_REAUTH,
  STR_REBUILD,
  STR_REMOVE
} from '../../common/Strings';
import {
  C_ACCENT,
  C_ACCENT_BORDER,
  C_ACCENT_SOFT,
  C_AMBER,
  C_AMBER_BG,
  C_AMBER_BORDER,
  C_BORDER,
  C_BORDER_SOFT,
  C_FILL_2,
  C_GREEN,
  C_GREEN_BG,
  C_ON_ACCENT,
  C_RED,
  C_RED_BG,
  C_RED_BORDER,
  C_SURFACE,
  C_SURFACE_2,
  C_TEXT,
  C_TEXT_2,
  C_TEXT_3,
  C_TEXT_4
} from '../../common/Theme';

/**
 * 索引设置 →「索引位置」分区（P1-1 从 SettingsPanel 拆出）
 * 展示已添加的索引位置卡片：状态、统计、授权说明、最近耗时与重建 / 重新授权 / 移除操作。
 */
@Component
export struct RootsSection {
  @Prop roots: IndexRoot[] = [];
  @Prop scanning: boolean = false;
  @Prop scanningRootId: string = '';
  @Prop nowMs: number = 0;
  onAddRoot: () => void = () => {
  };
  onReauth: (rootId: string) => void = () => {
  };
  onRebuild: (rootId: string) => void = () => {
  };
  onRemoveRoot: (rootId: string) => void = () => {
  };
  @State confirmRemoveId: string = '';

  private statusText(status: RootStatus): string {
    if (status === RootStatus.READY) {
      return '已就绪';
    }
    if (status === RootStatus.NEEDS_AUTH) {
      return '需授权';
    }
    if (status === RootStatus.UNAVAILABLE) {
      return '不可用';
    }
    return '待扫描';
  }

  private statusFg(status: RootStatus): Resource {
    if (status === RootStatus.READY) {
      return C_GREEN;
    }
    if (status === RootStatus.NEEDS_AUTH) {
      return C_AMBER;
    }
    if (status === RootStatus.UNAVAILABLE) {
      return C_RED;
    }
    return C_TEXT_3;
  }

  private statusBg(status: RootStatus): Resource {
    if (status === RootStatus.READY) {
      return C_GREEN_BG;
    }
    if (status === RootStatus.NEEDS_AUTH) {
      return C_AMBER_BG;
    }
    if (status === RootStatus.UNAVAILABLE) {
      return C_RED_BG;
    }
    return C_FILL_2;
  }

  @Builder
  SmallButton(label: string, fg: Resource, bg: Resource, borderColor: Resource, a11y: string, action: () => void) {
    Text(label)
      .fontSize(12)
      .fontWeight(FontWeight.Medium)
      .fontColor(fg)
      .backgroundColor(bg)
      .border({ width: 1, color: borderColor })
      .borderRadius(7)
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .onClick(() => {
        action();
      })
      .focusable(true)
      .accessibilityLevel('yes')
      .accessibilityText(a11y)
  }

  @Builder
  RootCard(root: IndexRoot) {
    Column() {
      Row() {
        Stack() {
          if (this.scanningRootId === root.id) {
            LoadingProgress()
              .width(16)
              .height(16)
              .color(C_ACCENT)
          } else {
            Image($r('app.media.ic_folder'))
              .width(16)
              .height(16)
              .fillColor(C_ACCENT)
          }
        }
        .width(34)
        .height(34)
        .borderRadius(10)
        .backgroundColor(C_ACCENT_SOFT)

        Column() {
          Row() {
            Text(root.name)
              .fontSize(13.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_TEXT)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: 230 })
            Text(this.statusText(root.status))
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.statusFg(root.status))
              .backgroundColor(this.statusBg(root.status))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(5)
              .margin({ left: 6 })
          }
          .alignItems(VerticalAlign.Center)

          Text(friendlyPath(root.path))
            .fontSize(11)
            .fontColor(C_TEXT_3)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 10 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row() {
        Text('文件 ' + formatNumber(root.fileCount) + ' · 文件夹 ' + formatNumber(root.folderCount))
          .fontSize(11.5)
          .fontColor(C_TEXT_2)
        Text('· 更新于 ' + formatRelativeTime(root.lastScanAt, this.nowMs))
          .fontSize(11.5)
          .fontColor(C_TEXT_3)
          .margin({ left: 6 })
        if (root.scanDurationMs > 0) {
          Text('· 耗时 ' + formatScanDuration(root.scanDurationMs))
            .fontSize(11.5)
            .fontColor(C_TEXT_3)
            .margin({ left: 6 })
        }
      }
      .width('100%')
      .margin({ top: 9 })
      .alignItems(VerticalAlign.Center)

      if (root.lastFullScanAt > 0) {
        Text('上次完整校验 ' + formatRelativeTime(root.lastFullScanAt, this.nowMs))
          .fontSize(11)
          .fontColor(C_TEXT_4)
          .width('100%')
          .margin({ top: 3 })
      }

      if (root.persistent) {
        Text(root.writable ? '读写授权已持久化（支持搜索与重命名），应用重启后自动激活' :
          '只读授权已持久化；重命名需点「重新授权」，应用重启后自动激活')
          .fontSize(11)
          .fontColor(root.writable ? C_TEXT_4 : C_AMBER)
          .width('100%')
          .margin({ top: 4 })
      } else {
        Text('仅本次会话有效，重启应用后需要重新授权')
          .fontSize(11)
          .fontColor(C_AMBER)
          .width('100%')
          .margin({ top: 4 })
      }

      if (root.error.length > 0) {
        Text(root.error)
          .fontSize(11.5)
          .fontColor(root.status === RootStatus.NEEDS_AUTH ? C_AMBER : C_RED)
          .lineHeight(17)
          .width('100%')
          .margin({ top: 6 })
          .padding({ left: 8, right: 8, top: 6, bottom: 6 })
          .backgroundColor(root.status === RootStatus.NEEDS_AUTH ? C_AMBER_BG : C_RED_BG)
          .borderRadius(7)
      }

      Row() {
        if (root.status === RootStatus.NEEDS_AUTH) {
          this.SmallButton(STR_REAUTH, C_ON_ACCENT, C_ACCENT, C_ACCENT, rootReauthA11y(root.name), () => {
            this.onReauth(root.id);
          })
        } else {
          this.SmallButton(STR_REAUTH, C_TEXT_2, C_SURFACE, C_BORDER, rootReauthA11y(root.name), () => {
            this.onReauth(root.id);
          })
        }
        this.SmallButton(STR_REBUILD, C_TEXT_2, C_SURFACE, C_BORDER, rootRebuildA11y(root.name), () => {
          this.onRebuild(root.id);
        })
        Blank()
        if (this.confirmRemoveId === root.id) {
          Text('移除后本地索引缓存一并删除')
            .fontSize(11)
            .fontColor(C_RED)
            .margin({ right: 6 })
          this.SmallButton(STR_CONFIRM_REMOVE, C_ON_ACCENT, C_RED, C_RED, rootRemoveConfirmA11y(root.name), () => {
            this.confirmRemoveId = '';
            this.onRemoveRoot(root.id);
          })
          Text(STR_CANCEL)
            .fontSize(12)
            .fontColor(C_TEXT_3)
            .padding({ left: 8, right: 4, top: 5, bottom: 5 })
            .focusable(true)
            .accessibilityLevel('yes')
            .accessibilityText(rootRemoveCancelA11y(root.name))
            .onClick(() => {
              this.confirmRemoveId = '';
            })
        } else if (this.scanning) {
          Text('更新索引中，暂不可移除')
            .fontSize(11)
            .fontColor(C_TEXT_4)
        } else {
          this.SmallButton(STR_REMOVE, C_RED, C_SURFACE, C_RED_BORDER, rootRemoveA11y(root.name), () => {
            this.confirmRemoveId = root.id;
          })
        }
      }
      .width('100%')
      .margin({ top: 10 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 11, bottom: 11 })
    .backgroundColor(C_SURFACE)
    .borderRadius(12)
    .border({ width: 1, color: root.status === RootStatus.NEEDS_AUTH ? C_AMBER_BORDER : C_BORDER_SOFT })
    .margin({ bottom: 8 })
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      Row() {
        Text('索引位置')
          .fontSize(13.5)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_TEXT)
          .layoutWeight(1)
        Text('+ ' + STR_ADD_FOLDER)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_ACCENT)
          .padding({ left: 8, right: 8, top: 5, bottom: 5 })
          .borderRadius(7)
          .backgroundColor(C_ACCENT_SOFT)
          .focusable(true)
          .accessibilityLevel('yes')
          .accessibilityText(STR_ADD_FOLDER)
          .onClick(() => {
            this.onAddRoot();
          })
      }
      .width('100%')
      .margin({ top: 8, bottom: 9 })
      .alignItems(VerticalAlign.Center)

      if (this.roots.length === 0) {
        Column() {
          Text('尚未添加索引位置')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_TEXT_2)
          Text('通过系统文件选择器选择要搜索的文件夹，闪搜只会在授权范围内建立只读索引。')
            .fontSize(11.5)
            .fontColor(C_TEXT_3)
            .lineHeight(17)
            .margin({ top: 5 })
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding({ top: 18, bottom: 18, left: 14, right: 14 })
        .backgroundColor(C_SURFACE_2)
        .borderRadius(12)
        .border({ width: 1, color: C_BORDER_SOFT, style: BorderStyle.Dashed })
      } else {
        ForEach(this.roots, (root: IndexRoot) => {
          this.RootCard(root)
        }, (root: IndexRoot) => root.id + '|' + root.status + '|' + root.uri + '|' + root.fileCount + '|' +
        root.folderCount + '|' + root.persistent + '|' + root.error + '|' + (this.scanningRootId === root.id ? '1' : '0') +
        '|' + (this.confirmRemoveId === root.id ? 'c' : 'n'))
      }
    }
    .width('100%')
  }
}
