import {
  IndexIssue,
  IndexRoot,
  IndexStats,
  IssueCode,
  RootStatus,
  ScanPhase,
  ScanProgress
} from '../core/Models';
import { formatNumber, formatRelativeTime, friendlyPath } from '../core/Formatters';
import {
  APPEARANCE_DARK,
  APPEARANCE_LIGHT,
  APPEARANCE_SYSTEM
} from '../services/AppearanceService';
import { bundleManager } from '@kit.AbilityKit';
import {
  APP_AUTHOR,
  APP_AUTHOR_FULL,
  APP_COPYRIGHT_YEAR,
  APP_LICENSE_NAME,
  APP_LICENSE_TEXT,
  APP_NAME,
  APP_TAGLINE,
  APP_VERSION_FALLBACK
} from '../common/AppInfo';
import {
  C_ACCENT,
  C_ACCENT_BORDER,
  C_ACCENT_DISABLED,
  C_ACCENT_GRAD_END,
  C_ACCENT_GRAD_START,
  C_ACCENT_SOFT,
  C_AMBER,
  C_AMBER_BG,
  C_AMBER_BORDER,
  C_BORDER,
  C_BORDER_SOFT,
  C_FILL_1,
  C_FILL_2,
  C_GREEN,
  C_GREEN_BG,
  C_ON_ACCENT,
  C_OVERLAY,
  C_RED,
  C_RED_BG,
  C_RED_BORDER,
  C_SHADOW_ACCENT,
  C_SHADOW_DRAWER,
  C_SURFACE,
  C_SURFACE_2,
  C_SURFACE_3,
  C_TEXT,
  C_TEXT_2,
  C_TEXT_3,
  C_TEXT_4
} from '../common/Theme';

/** 版本号以 AppScope/app.json5 的 versionName 为唯一来源，运行时从应用包信息读取 */
function resolveAppVersion(): string {
  try {
    const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
    if (info.versionName && info.versionName.length > 0) {
      return info.versionName;
    }
  } catch (error) {
    // 预览器等环境读取不到包信息时回退内置版本号
  }
  return APP_VERSION_FALLBACK;
}

/**
 * 索引设置抽屉（遮罩 + 右侧面板）
 * ------------------------------------------------------------------
 * 管理索引位置（添加 / 重新授权 / 重建 / 移除）、排除规则增删，
 * 查看扫描进度、异常列表与索引统计，底部「关于」展示版本、作者、版权与开源协议。
 * 所有实际操作由父页面通过回调执行，面板本身不直接调用服务，保证状态变更集中在页面一处刷新。
 */
@Component
export struct SettingsPanel {
  @Prop roots: IndexRoot[] = [];
  @Prop excludes: string[] = [];
  @Prop issues: IndexIssue[] = [];
  @Prop stats: IndexStats = new IndexStats();
  @Prop scanning: boolean = false;
  @Prop scanningRootId: string = '';
  @Prop progress: ScanProgress | null = null;
  @Prop nowMs: number = 0;
  @Prop saveOk: boolean = true;
  @Prop saveMessage: string = '';
  @Prop appearance: number = APPEARANCE_SYSTEM;
  onClose: () => void = () => {
  };
  onAppearanceChange: (mode: number) => void = () => {
  };
  onAddRoot: () => void = () => {
  };
  onReauth: (rootId: string) => void = () => {
  };
  onRebuild: (rootId: string) => void = () => {
  };
  onRemoveRoot: (rootId: string) => void = () => {
  };
  onAddExclude: (rule: string) => boolean = () => false;
  onRemoveExclude: (rule: string) => void = () => {
  };
  onClearIssues: () => void = () => {
  };
  @State newExclude: string = '';
  @State confirmRemoveId: string = '';
  @State pendingRemoveRule: string = '';
  @State hoverKey: string = '';
  @State appVersion: string = APP_VERSION_FALLBACK;
  @State licenseOpen: boolean = false;

  aboutToAppear(): void {
    this.appVersion = resolveAppVersion();
  }

  // ------------------------------------------------------------------
  // 文案/颜色辅助
  // ------------------------------------------------------------------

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

  private issueLabel(code: IssueCode): string {
    if (code === IssueCode.PERMISSION_DENIED) {
      return '权限';
    }
    if (code === IssueCode.NOT_FOUND) {
      return '路径不存在';
    }
    if (code === IssueCode.PERSIST_FAILED) {
      return '授权未持久化';
    }
    if (code === IssueCode.CACHE_CORRUPTED) {
      return '缓存损坏';
    }
    if (code === IssueCode.SCAN_LIMIT) {
      return '扫描受限';
    }
    return '读写异常';
  }

  private issueFg(code: IssueCode): Resource {
    if (code === IssueCode.CACHE_CORRUPTED || code === IssueCode.SCAN_LIMIT) {
      return C_AMBER;
    }
    return C_RED;
  }

  private issueBg(code: IssueCode): Resource {
    if (code === IssueCode.CACHE_CORRUPTED || code === IssueCode.SCAN_LIMIT) {
      return C_AMBER_BG;
    }
    return C_RED_BG;
  }

  private phaseLabel(phase: ScanPhase): string {
    if (phase === ScanPhase.ENUMERATING) {
      return '正在遍历目录';
    }
    if (phase === ScanPhase.APPLYING) {
      return '正在写入索引';
    }
    if (phase === ScanPhase.SAVING) {
      return '正在保存缓存';
    }
    if (phase === ScanPhase.DONE) {
      return '扫描完成';
    }
    return '准备扫描';
  }

  private submitExclude(): void {
    const rule: string = this.newExclude.trim();
    if (rule.length === 0) {
      return;
    }
    const accepted: boolean = this.onAddExclude(rule);
    if (accepted) {
      this.newExclude = '';
    }
  }

  // ------------------------------------------------------------------
  // 基础组件
  // ------------------------------------------------------------------

  @Builder
  SectionTitle(title: string, sub: string) {
    Column() {
      Text(title)
        .fontSize(13.5)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_TEXT)
        .width('100%')
      if (sub.length > 0) {
        Text(sub)
          .fontSize(11.5)
          .fontColor(C_TEXT_3)
          .lineHeight(17)
          .width('100%')
          .margin({ top: 3 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .margin({ top: 20, bottom: 9 })
  }

  @Builder
  AppearanceChip(mode: number, label: string) {
    Row() {
      Text(label)
        .fontSize(12.5)
        .fontWeight(this.appearance === mode ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.appearance === mode ? C_ACCENT : C_TEXT_2)
    }
    .height(34)
    .padding({ left: 14, right: 14 })
    .borderRadius(9)
    .backgroundColor(this.appearance === mode ? C_ACCENT_SOFT : C_SURFACE)
    .border({ width: 1, color: this.appearance === mode ? C_ACCENT_BORDER : C_BORDER })
    .margin({ right: 8 })
    .onClick(() => {
      if (this.appearance !== mode) {
        this.onAppearanceChange(mode);
      }
    })
  }

  @Builder
  SmallButton(label: string, fg: Resource, bg: Resource, borderColor: Resource, action: () => void) {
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
  }

  // ------------------------------------------------------------------
  // 索引位置卡片
  // ------------------------------------------------------------------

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
      }
      .width('100%')
      .margin({ top: 9 })
      .alignItems(VerticalAlign.Center)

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
          this.SmallButton('重新授权', C_ON_ACCENT, C_ACCENT, C_ACCENT, () => {
            this.onReauth(root.id);
          })
        } else {
          this.SmallButton('重新授权', C_TEXT_2, C_SURFACE, C_BORDER, () => {
            this.onReauth(root.id);
          })
        }
        this.SmallButton('重建索引', C_TEXT_2, C_SURFACE, C_BORDER, () => {
          this.onRebuild(root.id);
        })
        Blank()
        if (this.confirmRemoveId === root.id) {
          Text('移除后本地索引缓存一并删除')
            .fontSize(11)
            .fontColor(C_RED)
            .margin({ right: 6 })
          this.SmallButton('确认移除', C_ON_ACCENT, C_RED, C_RED, () => {
            this.confirmRemoveId = '';
            this.onRemoveRoot(root.id);
          })
          Text('取消')
            .fontSize(12)
            .fontColor(C_TEXT_3)
            .padding({ left: 8, right: 4, top: 5, bottom: 5 })
            .onClick(() => {
              this.confirmRemoveId = '';
            })
        } else if (this.scanning) {
          Text('更新索引中，暂不可移除')
            .fontSize(11)
            .fontColor(C_TEXT_4)
        } else {
          this.SmallButton('移除', C_RED, C_SURFACE, C_RED_BORDER, () => {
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

  // ------------------------------------------------------------------
  // 异常条目
  // ------------------------------------------------------------------

  @Builder
  IssueItem(issue: IndexIssue) {
    Column() {
      Row() {
        Text(this.issueLabel(issue.code))
          .fontSize(10)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.issueFg(issue.code))
          .backgroundColor(this.issueBg(issue.code))
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(5)
        Text(formatRelativeTime(issue.time, this.nowMs))
          .fontSize(11)
          .fontColor(C_TEXT_4)
          .margin({ left: 7 })
        Blank()
        Text(issue.path.length > 0 ? friendlyPath(issue.path) : '全局')
          .fontSize(11)
          .fontColor(C_TEXT_3)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: 200 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(issue.message)
        .fontSize(12.5)
        .fontColor(C_TEXT)
        .lineHeight(18)
        .width('100%')
        .margin({ top: 6 })

      if (issue.detail.length > 0) {
        Text(issue.detail)
          .fontSize(11)
          .fontColor(C_TEXT_3)
          .lineHeight(16)
          .width('100%')
          .margin({ top: 3 })
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width('100%')
    .padding({ left: 11, right: 11, top: 9, bottom: 9 })
    .backgroundColor(C_SURFACE_2)
    .borderRadius(10)
    .border({ width: 1, color: C_BORDER_SOFT })
    .margin({ bottom: 7 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  StatCell(label: string, value: string) {
    Column() {
      Text(value)
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_TEXT)
      Text(label)
        .fontSize(11)
        .fontColor(C_TEXT_3)
        .margin({ top: 2 })
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
  }

  // ------------------------------------------------------------------
  // 关于：版本号 / 作者 / 版权 / 开源协议
  // ------------------------------------------------------------------

  @Builder
  AboutRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(11.5)
        .fontColor(C_TEXT_3)
        .width(64)
      Text(value)
        .fontSize(12)
        .fontColor(C_TEXT)
        .layoutWeight(1)
        .copyOption(CopyOptions.LocalDevice)
    }
    .width('100%')
    .margin({ top: 7 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  AboutSection() {
    this.SectionTitle('关于', '版本号来自应用包信息，作者、版权与许可信息随软件一同分发。')
    Column() {
      Row() {
        Stack() {
          Image($r('app.media.ic_bolt'))
            .width(18)
            .height(18)
            .fillColor(C_ON_ACCENT)
        }
        .width(38)
        .height(38)
        .borderRadius(12)
        .linearGradient({
          angle: 135,
          colors: [[C_ACCENT_GRAD_START, 0.0], [C_ACCENT_GRAD_END, 1.0]]
        })
        .shadow({ radius: 10, color: C_SHADOW_ACCENT, offsetY: 3 })

        Column() {
          Row() {
            Text(APP_NAME)
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_TEXT)
            Text('v' + this.appVersion)
              .fontSize(10.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_ACCENT)
              .backgroundColor(C_ACCENT_SOFT)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(5)
              .margin({ left: 7 })
          }
          .alignItems(VerticalAlign.Center)

          Text(APP_TAGLINE)
            .fontSize(11.5)
            .fontColor(C_TEXT_3)
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 10 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Divider()
        .color(C_BORDER_SOFT)
        .strokeWidth(1)
        .margin({ top: 12, bottom: 4 })

      this.AboutRow('作者', APP_AUTHOR_FULL)
      this.AboutRow('版权', '© ' + APP_COPYRIGHT_YEAR.toString() + ' ' + APP_AUTHOR)

      Row() {
        Text('开源协议')
          .fontSize(11.5)
          .fontColor(C_TEXT_3)
          .width(64)
        Text(APP_LICENSE_NAME)
          .fontSize(12)
          .fontColor(C_TEXT)
          .layoutWeight(1)
        Row() {
          Text(this.licenseOpen ? '收起协议' : '查看全文')
            .fontSize(11.5)
            .fontColor(C_ACCENT)
          Image(this.licenseOpen ? $r('app.media.ic_chevron_down') : $r('app.media.ic_chevron_right'))
            .width(11)
            .height(11)
            .fillColor(C_ACCENT)
            .margin({ left: 3 })
        }
        .padding({ left: 7, right: 5, top: 4, bottom: 4 })
        .borderRadius(6)
        .backgroundColor(C_ACCENT_SOFT)
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.licenseOpen = !this.licenseOpen;
        })
      }
      .width('100%')
      .margin({ top: 7 })
      .alignItems(VerticalAlign.Center)

      if (this.licenseOpen) {
        Text(APP_LICENSE_TEXT)
          .fontSize(11)
          .fontColor(C_TEXT_2)
          .lineHeight(17)
          .width('100%')
          .copyOption(CopyOptions.LocalDevice)
          .padding({ left: 10, right: 10, top: 9, bottom: 9 })
          .backgroundColor(C_SURFACE_3)
          .border({ width: 1, color: C_BORDER_SOFT })
          .borderRadius(9)
          .margin({ top: 8 })
      }
    }
    .width('100%')
    .padding({ left: 13, right: 13, top: 12, bottom: 12 })
    .backgroundColor(C_SURFACE_2)
    .borderRadius(11)
    .border({ width: 1, color: C_BORDER_SOFT })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  Header() {
    Row() {
      Column() {
        Text('索引设置')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_TEXT)
        Text('管理索引位置、排除规则与异常提示')
          .fontSize(12)
          .fontColor(C_TEXT_3)
          .margin({ top: 3 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Stack() {
        Image($r('app.media.ic_close'))
          .width(14)
          .height(14)
          .fillColor(C_TEXT_2)
      }
      .width(30)
      .height(30)
      .borderRadius(9)
      .backgroundColor(C_FILL_1)
      .onClick(() => {
        this.onClose();
      })
    }
    .width('100%')
    .padding({ left: 22, right: 18, top: 20, bottom: 14 })
    .alignItems(VerticalAlign.Top)
  }

  build() {
    Stack({ alignContent: Alignment.End }) {
      // 遮罩：点击空白处关闭
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(C_OVERLAY)
        .onClick(() => {
          this.onClose();
        })

      Column() {
        this.Header()

        Scroll() {
          Column() {
            // ---------------- 索引位置 ----------------
            Row() {
              Text('索引位置')
                .fontSize(13.5)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_TEXT)
                .layoutWeight(1)
              Text('+ 添加文件夹')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_ACCENT)
                .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                .borderRadius(7)
                .backgroundColor(C_ACCENT_SOFT)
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

            // ---------------- 排除规则 ----------------
            this.SectionTitle('排除规则',
              '目录名（任意层级同名，忽略大小写）、绝对路径前缀，或含 / 的相对路径片段（如 build/output）。内置规则也可移除，移除后会全量重扫以重新收录。')

            Row() {
              TextInput({ text: this.newExclude, placeholder: '例如 node_modules、/storage/Users/currentUser/tmp 或 build/output' })
                .layoutWeight(1)
                .height(36)
                .fontSize(12.5)
                .fontColor(C_TEXT)
                .placeholderColor(C_TEXT_4)
                .placeholderFont({ size: 12 })
                .backgroundColor(C_SURFACE_3)
                .borderRadius(9)
                .border({ width: 1, color: C_BORDER })
                .padding({ left: 10, right: 10 })
                .caretColor(C_ACCENT)
                .onChange((value: string) => {
                  this.newExclude = value;
                })
                .onSubmit((enterKey: EnterKeyType) => {
                  this.submitExclude();
                })
              Text('添加')
                .fontSize(12.5)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_ON_ACCENT)
                .backgroundColor(this.newExclude.trim().length > 0 ? C_ACCENT : C_ACCENT_DISABLED)
                .borderRadius(9)
                .padding({ left: 14, right: 14, top: 9, bottom: 9 })
                .margin({ left: 8 })
                .onClick(() => {
                  this.submitExclude();
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            if (this.pendingRemoveRule.length > 0) {
              Row() {
                Text('移除「' + this.pendingRemoveRule + '」后将全量重扫相关目录，确认移除？')
                  .fontSize(11.5)
                  .fontColor(C_RED)
                  .lineHeight(17)
                  .layoutWeight(1)
                Text('移除')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(C_ON_ACCENT)
                  .backgroundColor(C_RED)
                  .borderRadius(7)
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .margin({ left: 8 })
                  .onClick(() => {
                    const rule: string = this.pendingRemoveRule;
                    this.pendingRemoveRule = '';
                    this.onRemoveExclude(rule);
                  })
                Text('取消')
                  .fontSize(12)
                  .fontColor(C_TEXT_3)
                  .padding({ left: 8, right: 4, top: 5, bottom: 5 })
                  .onClick(() => {
                    this.pendingRemoveRule = '';
                  })
              }
              .width('100%')
              .padding({ left: 10, right: 8, top: 8, bottom: 8 })
              .backgroundColor(C_RED_BG)
              .border({ width: 1, color: C_RED_BORDER })
              .borderRadius(9)
              .margin({ top: 8 })
              .alignItems(VerticalAlign.Center)
            }

            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.excludes, (rule: string) => {
                Row() {
                  Text(rule)
                    .fontSize(11.5)
                    .fontColor(C_TEXT_2)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .constraintSize({ maxWidth: 200 })
                  Image($r('app.media.ic_close'))
                    .width(10)
                    .height(10)
                    .fillColor(C_TEXT_3)
                    .margin({ left: 6 })
                }
                .height(28)
                .padding({ left: 9, right: 8 })
                .backgroundColor(C_FILL_1)
                .border({ width: 1, color: C_BORDER })
                .borderRadius(8)
                .margin({ right: 6, bottom: 6 })
                .alignItems(VerticalAlign.Center)
                .onClick(() => {
                  this.pendingRemoveRule = rule;
                })
              }, (rule: string) => rule)
            }
            .width('100%')
            .margin({ top: 10 })

            // ---------------- 异常与提示 ----------------
            Row() {
              Text('异常与提示')
                .fontSize(13.5)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_TEXT)
                .layoutWeight(1)
              if (this.issues.length > 0) {
                Text('全部清除')
                  .fontSize(12)
                  .fontColor(C_TEXT_2)
                  .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                  .borderRadius(7)
                  .backgroundColor(C_FILL_2)
                  .onClick(() => {
                    this.onClearIssues();
                  })
              }
            }
            .width('100%')
            .margin({ top: 20, bottom: 9 })
            .alignItems(VerticalAlign.Center)

            if (!this.saveOk) {
              Row() {
                Image($r('app.media.ic_warn'))
                  .width(14)
                  .height(14)
                  .fillColor(C_RED)
                  .margin({ top: 1 })
                Text('索引未能写入本地缓存' + (this.saveMessage.length > 0 ? '：' + this.saveMessage : '') +
                  '。当前会话仍可搜索，但重启后可能丢失本次更新，请检查可用存储空间。')
                  .fontSize(11.5)
                  .fontColor(C_RED)
                  .lineHeight(17)
                  .layoutWeight(1)
                  .margin({ left: 8 })
              }
              .width('100%')
              .padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .backgroundColor(C_RED_BG)
              .border({ width: 1, color: C_RED_BORDER })
              .borderRadius(10)
              .margin({ bottom: 8 })
              .alignItems(VerticalAlign.Top)
            }

            if (this.issues.length === 0) {
              Row() {
                Image($r('app.media.ic_check'))
                  .width(14)
                  .height(14)
                  .fillColor(C_GREEN)
                Text('没有异常，索引运行正常')
                  .fontSize(12.5)
                  .fontColor(C_TEXT_2)
                  .margin({ left: 7 })
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 11, bottom: 11 })
              .backgroundColor(C_GREEN_BG)
              .borderRadius(10)
              .alignItems(VerticalAlign.Center)
            } else {
              ForEach(this.issues, (issue: IndexIssue) => {
                this.IssueItem(issue)
              }, (issue: IndexIssue) => issue.id + '|' + issue.time + '|' + issue.code + '|' + issue.path + '|' + issue.message)
            }

            // ---------------- 扫描进度 ----------------
            if (this.scanning) {
              this.SectionTitle('扫描进度', '')
              Column() {
                Row() {
                  LoadingProgress()
                    .width(15)
                    .height(15)
                    .color(C_ACCENT)
                  Text(this.progress !== null ? '「' + this.progress.rootName + '」' + this.phaseLabel(this.progress.phase) :
                    '正在准备扫描…')
                    .fontSize(12.5)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(C_TEXT)
                    .margin({ left: 8 })
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                if (this.progress !== null) {
                  Text('已发现 ' + formatNumber(this.progress.filesSeen) + ' 项 · 已检查 ' + formatNumber(this.progress.dirsVisited) +
                    ' 个目录 · 跳过 ' + formatNumber(this.progress.dirsSkipped) + ' 个未变化或排除的目录 · 用时 ' +
                    (this.progress.elapsedMs / 1000).toFixed(1) + ' 秒')
                    .fontSize(11.5)
                    .fontColor(C_TEXT_2)
                    .lineHeight(17)
                    .width('100%')
                    .margin({ top: 7 })
                  if (this.progress.currentPath.length > 0) {
                    Text(friendlyPath(this.progress.currentPath))
                      .fontSize(11)
                      .fontColor(C_TEXT_3)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                      .margin({ top: 4 })
                  }
                }
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .backgroundColor(C_ACCENT_SOFT)
              .borderRadius(11)
              .alignItems(HorizontalAlign.Start)
            }

            // ---------------- 外观 ----------------
            this.SectionTitle('外观', '深色模式可跟随系统自动切换，也可以在这里固定为浅色或深色。');
            Row() {
              this.AppearanceChip(APPEARANCE_SYSTEM, '跟随系统')
              this.AppearanceChip(APPEARANCE_LIGHT, '浅色')
              this.AppearanceChip(APPEARANCE_DARK, '深色')
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            // ---------------- 索引统计 ----------------
            this.SectionTitle('索引信息', '索引仅保存在本机应用沙箱中，不会上传任何文件名或路径。')
            Row() {
              this.StatCell('索引条目', formatNumber(this.stats.total))
              this.StatCell('文件', formatNumber(this.stats.files))
              this.StatCell('文件夹', formatNumber(this.stats.folders))
              this.StatCell('三元组键', formatNumber(this.stats.trigrams))
            }
            .width('100%')
            .padding({ left: 13, right: 13, top: 12, bottom: 12 })
            .backgroundColor(C_SURFACE_2)
            .borderRadius(11)
            .border({ width: 1, color: C_BORDER_SOFT })

            Text('增量扫描只重新读取目录修改时间发生变化的文件夹；如需捕获目录内文件被原地改写等情况，请定期执行「重建索引」（Shift + F5）。')
              .fontSize(11)
              .fontColor(C_TEXT_4)
              .lineHeight(17)
              .width('100%')
              .margin({ top: 9 })

            // ---------------- 关于 ----------------
            this.AboutSection()
          }
          .width('100%')
          .padding({ left: 22, right: 22, bottom: 28 })
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.None)
        .align(Alignment.Top)
      }
      .width(500)
      .height('100%')
      .backgroundColor(C_SURFACE)
      .borderRadius({ topLeft: 16, bottomLeft: 16 })
      .shadow({ radius: 30, color: C_SHADOW_DRAWER, offsetX: -6 })
    }
    .width('100%')
    .height('100%')
  }
}
