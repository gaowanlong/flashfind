import {
  IndexIssue,
  IndexRoot,
  IndexStats,
  ScanPhase,
  ScanProgress
} from '../core/Models';
import { formatNumber, friendlyPath } from '../core/Formatters';
import { describeFullScanAge } from '../core/ScanPolicy';
import { APPEARANCE_SYSTEM } from '../services/AppearanceService';
import {
  C_ACCENT,
  C_ACCENT_SOFT,
  C_BORDER_SOFT,
  C_FILL_1,
  C_OVERLAY,
  C_SHADOW_DRAWER,
  C_SURFACE,
  C_SURFACE_2,
  C_TEXT,
  C_TEXT_2,
  C_TEXT_3,
  C_TEXT_4
} from '../common/Theme';
import { STR_COPY_DIAGNOSTICS, STR_FULL_VERIFY, STR_INDEX_SETTINGS } from '../common/Strings';
import { SectionHeader } from './settings/SectionHeader';
import { RootsSection } from './settings/RootsSection';
import { ExcludeSection } from './settings/ExcludeSection';
import { IssuesSection } from './settings/IssuesSection';
import { AppearanceSection } from './settings/AppearanceSection';
import { AboutSection } from './settings/AboutSection';

/**
 * 索引设置抽屉（遮罩 + 右侧面板）
 * ------------------------------------------------------------------
 * 管理索引位置（添加 / 重新授权 / 重建 / 移除）、排除规则增删，
 * 查看扫描进度、异常列表与索引统计，底部「关于」展示版本、作者、版权与开源协议。
 * 各分区已拆分为独立子组件（P1-1）：RootsSection / ExcludeSection / IssuesSection /
 * AppearanceSection / AboutSection；面板自身只负责抽屉框架、扫描进度与索引统计。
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
  onFullRefresh: () => void = () => {
  };
  onCopyDiagnostics: () => void = () => {
  };

  @Builder
  Chip(label: string, disabled: boolean, a11y: string, action: () => void) {
    Text(label)
      .fontSize(11.5)
      .fontWeight(FontWeight.Medium)
      .fontColor(disabled ? C_TEXT_4 : C_ACCENT)
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .backgroundColor(disabled ? C_FILL_1 : C_ACCENT_SOFT)
      .borderRadius(8)
      .focusable(!disabled)
      .accessibilityLevel(disabled ? 'no' : 'yes')
      .accessibilityText(a11y)
      .onClick(() => {
        if (!disabled) {
          action();
        }
      })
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
    if (phase === ScanPhase.CANCELLED) {
      return '已停止';
    }
    return '准备扫描';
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

  @Builder
  Header() {
    Row() {
      Column() {
        Text(STR_INDEX_SETTINGS)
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
            RootsSection({
              roots: this.roots,
              scanning: this.scanning,
              scanningRootId: this.scanningRootId,
              nowMs: this.nowMs,
              onAddRoot: () => {
                this.onAddRoot();
              },
              onReauth: (rootId: string) => {
                this.onReauth(rootId);
              },
              onRebuild: (rootId: string) => {
                this.onRebuild(rootId);
              },
              onRemoveRoot: (rootId: string) => {
                this.onRemoveRoot(rootId);
              }
            })

            // ---------------- 排除规则 ----------------
            ExcludeSection({
              excludes: this.excludes,
              onAddExclude: (rule: string): boolean => {
                return this.onAddExclude(rule);
              },
              onRemoveExclude: (rule: string) => {
                this.onRemoveExclude(rule);
              }
            })

            // ---------------- 异常与提示 ----------------
            IssuesSection({
              issues: this.issues,
              saveOk: this.saveOk,
              saveMessage: this.saveMessage,
              nowMs: this.nowMs,
              onClearIssues: () => {
                this.onClearIssues();
              }
            })

            // ---------------- 扫描进度 ----------------
            if (this.scanning) {
              SectionHeader({ title: '扫描进度', sub: '' })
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
            AppearanceSection({
              appearance: this.appearance,
              onAppearanceChange: (mode: number) => {
                this.onAppearanceChange(mode);
              }
            })

            // ---------------- 索引统计 ----------------
            SectionHeader({
              title: '索引信息',
              sub: '索引仅保存在本机应用沙箱中，不会上传任何文件名或路径。'
            })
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

            Row() {
              Text(describeFullScanAge(this.roots, this.nowMs))
                .fontSize(11.5)
                .fontColor(C_TEXT_3)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .margin({ top: 10 })
            .alignItems(VerticalAlign.Center)

            Row() {
              this.Chip(STR_COPY_DIAGNOSTICS, false, '复制诊断信息到剪贴板', () => {
                this.onCopyDiagnostics();
              })
              Blank()
              if (this.roots.length > 0) {
                this.Chip(STR_FULL_VERIFY, this.scanning, this.scanning ? '正在更新索引，暂不可完整校验' : '忽略目录缓存，对全部位置执行完整校验', () => {
                  this.onFullRefresh();
                })
              }
            }
            .width('100%')
            .margin({ top: 8 })
            .alignItems(VerticalAlign.Center)

            Text('增量扫描只重新读取目录修改时间变化的文件夹；距上次完整校验超过 24 小时会自动升级为完整校验，最近 7 天内修改过的文件所在目录也会强制重新列举。仍可点「完整校验全部位置」或按 Shift + F5 立即完整校验。')
              .fontSize(11)
              .fontColor(C_TEXT_4)
              .lineHeight(17)
              .width('100%')
              .margin({ top: 9 })

            // ---------------- 关于 ----------------
            AboutSection()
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
