import { BusinessError } from '@kit.BasicServicesKit';
import { FileRecord } from '../core/Models';
import { formatSize, friendlyPath } from '../core/Formatters';
import { renameSelectionEnd, validateNewName } from '../core/RenameRules';
import { copyPercent } from '../core/RenameJournal';
import { RenameCopyHooks, RenameResult } from '../services/IndexService';
import {
  C_ACCENT,
  C_ACCENT_DISABLED,
  C_ACCENT_GRAD_END,
  C_ACCENT_GRAD_START,
  C_BORDER,
  C_BORDER_SOFT,
  C_FILL_1,
  C_ON_ACCENT,
  C_OVERLAY,
  C_RED,
  C_SHADOW_CARD,
  C_SHADOW_FLOAT,
  C_SURFACE,
  C_TEXT,
  C_TEXT_2,
  C_TEXT_3,
  C_TEXT_4,
  RENAME_INPUT_ID
} from '../common/Theme';

/**
 * 重命名弹窗（P1-1 从 Index 页面抽出）
 * ------------------------------------------------------------------
 * 弹窗自身持有输入值、实时校验错误、提交中状态与「复制回退」进度/取消状态；
 * 页面只保留重命名目标（renameTarget）与结果回调，不再承担弹窗内部状态。
 */
@Component
export struct RenameDialog {
  @Prop target: FileRecord | null = null;
  /** 实际执行重命名（页面注入 IndexService.renameRecord） */
  renameAction: (target: FileRecord, newName: string, hooks: RenameCopyHooks) => Promise<RenameResult> =
    (target: FileRecord, newName: string, hooks: RenameCopyHooks): Promise<RenameResult> => {
      return Promise.resolve(new RenameResult());
    };
  /** 重命名成功：页面负责关闭弹窗（清空目标）、同步选中项、刷新列表与提示 */
  onRenamed: (result: RenameResult, newName: string, target: FileRecord) => void = () => {
  };
  /** 非提交状态下关闭（遮罩 / 关闭按钮 / 取消 / Esc 由页面转调 requestClose） */
  onClosed: () => void = () => {
  };
  /** 提交中状态变化（页面据此决定 Esc 是否允许关闭） */
  onBusyChange: (busy: boolean) => void = () => {
  };

  @State value: string = '';
  @State error: string = '';
  @State busy: boolean = false;
  @State focused: boolean = false;
  // 系统拒绝直接改名时会退化为复制 + 删除原文件：展示复制进度并允许取消
  @State copying: boolean = false;
  @State copyDone: number = 0;
  @State copyTotal: number = 0;
  @State cancelRequested: boolean = false;
  private controller: TextInputController = new TextInputController();
  private focusTimer: number = -1;
  private selectTimer: number = -1;

  aboutToAppear(): void {
    const target: FileRecord | null = this.target;
    this.value = target !== null ? target.name : '';
    this.error = '';
    this.busy = false;
    this.focused = false;
    this.copying = false;
    this.copyDone = 0;
    this.copyTotal = 0;
    this.cancelRequested = false;
    const selectEnd: number = target !== null ? renameSelectionEnd(target.name, target.isDir) : 0;
    this.focusTimer = setTimeout(() => {
      this.focusTimer = -1;
      try {
        focusControl.requestFocus(RENAME_INPUT_ID);
      } catch (error) {
        // 输入框尚未挂载时忽略
      }
      // 焦点建立后再设置选区：默认选中主文件名（不选扩展名），方便直接输入新名称
      this.selectTimer = setTimeout(() => {
        this.selectTimer = -1;
        if (this.target === null) {
          return;
        }
        try {
          this.controller.setTextSelection(0, selectEnd);
        } catch (error) {
          // 输入框已卸载时忽略
        }
      }, 80);
    }, 90);
  }

  aboutToDisappear(): void {
    if (this.focusTimer >= 0) {
      clearTimeout(this.focusTimer);
      this.focusTimer = -1;
    }
    if (this.selectTimer >= 0) {
      clearTimeout(this.selectTimer);
      this.selectTimer = -1;
    }
    this.onBusyChange(false);
  }

  /** 非提交状态下关闭弹窗；提交中忽略（与原页面行为一致） */
  requestClose(): void {
    if (this.busy) {
      return;
    }
    this.onClosed();
  }

  private setBusy(busy: boolean): void {
    this.busy = busy;
    this.onBusyChange(busy);
  }

  /** 当前实时校验错误：服务端失败信息优先，其次静态规则；未修改时不报错 */
  private liveError(): string {
    if (this.error.length > 0) {
      return this.error;
    }
    const target: FileRecord | null = this.target;
    if (target === null || this.value === target.name) {
      return '';
    }
    return validateNewName(this.value, target.name);
  }

  private canSubmit(): boolean {
    const target: FileRecord | null = this.target;
    if (target === null || this.busy) {
      return false;
    }
    return validateNewName(this.value, target.name).length === 0;
  }

  private copyPercentValue(): number {
    return copyPercent(this.copyDone, this.copyTotal);
  }

  /** 复制回退进行中的提示文案：进度百分比 + 已复制 / 总量 */
  private copyHint(): string {
    const pct: number = this.copyPercentValue();
    const total: number = this.copyTotal;
    const done: number = this.copyDone;
    if (total <= 0) {
      return '系统授权不支持直接改名，正在创建新文件… ' + pct.toString() + '%';
    }
    return '系统授权不支持直接改名，正在复制为新文件 ' + pct.toString() + '%（' +
      formatSize(done, false) + ' / ' + formatSize(total, false) + '）';
  }

  private dialogTitle(): string {
    const target: FileRecord | null = this.target;
    return target !== null && target.isDir ? '重命名文件夹' : '重命名文件';
  }

  private dirLabel(): string {
    const target: FileRecord | null = this.target;
    return target !== null ? friendlyPath(target.dir) : '';
  }

  private originalLabel(): string {
    const target: FileRecord | null = this.target;
    return target !== null ? target.name : '';
  }

  private async confirmRename(): Promise<void> {
    const target: FileRecord | null = this.target;
    if (target === null || this.busy) {
      return;
    }
    const newName: string = this.value;
    const invalid: string = validateNewName(newName, target.name);
    if (invalid.length > 0) {
      this.error = invalid;
      return;
    }
    this.setBusy(true);
    this.error = '';
    this.copying = false;
    this.copyDone = 0;
    this.copyTotal = 0;
    this.cancelRequested = false;
    // 复制回退可能持续较久（大文件）：把进度与取消接入弹窗
    const hooks: RenameCopyHooks = new RenameCopyHooks();
    hooks.onCopyStart = (totalBytes: number): void => {
      this.copyTotal = totalBytes;
      this.copyDone = 0;
      this.copying = true;
    };
    hooks.onCopyProgress = (copied: number, total: number): void => {
      this.copyDone = copied;
      if (total > 0) {
        this.copyTotal = total;
      }
    };
    hooks.isCancelled = (): boolean => {
      return this.cancelRequested;
    };
    try {
      const res: RenameResult = await this.renameAction(target, newName, hooks);
      this.copying = false;
      this.cancelRequested = false;
      if (!res.ok) {
        this.error = res.message.length > 0 ? res.message : '重命名失败，请稍后重试';
        this.setBusy(false);
        return;
      }
      this.setBusy(false);
      this.onRenamed(res, newName, target);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      this.error = '重命名失败：' + (err.message !== undefined && err.message.length > 0 ? err.message : '未知错误');
      this.copying = false;
      this.cancelRequested = false;
      this.setBusy(false);
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(C_OVERLAY)
        .onClick(() => {
          this.requestClose();
        })

      Column() {
        Row() {
          Stack() {
            Image($r('app.media.ic_edit'))
              .width(20)
              .height(20)
              .fillColor(C_ON_ACCENT)
          }
          .width(44)
          .height(44)
          .borderRadius(14)
          .linearGradient({
            angle: 135,
            colors: [[C_ACCENT_GRAD_START, 0.0], [C_ACCENT_GRAD_END, 1.0]]
          })
          .shadow({ radius: 14, color: C_SHADOW_CARD, offsetY: 5 })

          Column() {
            Text(this.dialogTitle())
              .fontSize(17.5)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_TEXT)
            Text('所在位置：' + this.dirLabel())
              .fontSize(11.5)
              .fontColor(C_TEXT_3)
              .margin({ top: 3 })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .margin({ left: 13, right: 10 })

          Stack() {
            Image($r('app.media.ic_close'))
              .width(13)
              .height(13)
              .fillColor(C_TEXT_3)
          }
          .width(30)
          .height(30)
          .borderRadius(9)
          .backgroundColor(C_FILL_1)
          .onClick(() => {
            this.requestClose();
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Text('新名称')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT_2)
          .width('100%')
          .margin({ top: 22, bottom: 8 })

        TextInput({
          text: this.value,
          controller: this.controller,
          placeholder: '输入新的文件或文件夹名称'
        })
          .id(RENAME_INPUT_ID)
          .width('100%')
          .height(46)
          .fontSize(15)
          .fontColor(C_TEXT)
          .placeholderColor(C_TEXT_4)
          .placeholderFont({ size: 14 })
          .backgroundColor(C_FILL_1)
          .borderRadius(12)
          .border({
            width: 1.5,
            color: this.liveError().length > 0 ? C_RED :
              (this.focused ? C_ACCENT : C_BORDER)
          })
          .padding({ left: 14, right: 14 })
          .caretColor(C_ACCENT)
          .enterKeyType(EnterKeyType.Done)
          .onChange((value: string) => {
            this.value = value;
            if (this.error.length > 0) {
              this.error = '';
            }
          })
          .onFocus(() => {
            this.focused = true;
          })
          .onBlur(() => {
            this.focused = false;
          })
          .onSubmit((enterKey: EnterKeyType) => {
            this.confirmRename();
          })

        if (this.liveError().length > 0) {
          Text(this.liveError())
            .fontSize(12)
            .fontColor(C_RED)
            .lineHeight(17)
            .width('100%')
            .margin({ top: 9 })
        } else {
          Text('原名称：' + this.originalLabel() + ' · Enter 确认，Esc 取消')
            .fontSize(11.5)
            .fontColor(C_TEXT_3)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .margin({ top: 9 })
        }

        if (this.busy && this.copying) {
          Column() {
            Row() {
              Row()
                .width(this.copyPercentValue().toString() + '%')
                .height(6)
                .backgroundColor(C_ACCENT)
                .borderRadius(3)
            }
            .width('100%')
            .height(6)
            .backgroundColor(C_FILL_1)
            .borderRadius(3)
            .justifyContent(FlexAlign.Start)

            Text(this.copyHint())
              .fontSize(11.5)
              .fontColor(C_TEXT_3)
              .lineHeight(17)
              .width('100%')
              .margin({ top: 8 })
          }
          .width('100%')
          .margin({ top: 12 })
        }

        Row() {
          Text(this.busy ? (this.cancelRequested ? '正在取消…' : '取消复制') : '取消')
            .fontSize(13.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.busy && !this.copying ? C_TEXT_4 : C_TEXT_2)
            .textAlign(TextAlign.Center)
            .height(42)
            .layoutWeight(1)
            .backgroundColor(C_SURFACE)
            .border({ width: 1, color: C_BORDER })
            .borderRadius(11)
            .onClick(() => {
              if (this.busy) {
                if (this.copying) {
                  this.cancelRequested = true;
                }
                return;
              }
              this.requestClose();
            })

          Text(this.busy ? (this.copying ? '复制中…' : '重命名中…') : '重命名')
            .fontSize(13.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_ON_ACCENT)
            .textAlign(TextAlign.Center)
            .height(42)
            .layoutWeight(1)
            .backgroundColor(this.canSubmit() ? C_ACCENT : C_ACCENT_DISABLED)
            .borderRadius(11)
            .margin({ left: 10 })
            .onClick(() => {
              this.confirmRename();
            })
        }
        .width('100%')
        .margin({ top: 22 })
      }
      .width(484)
      .padding({ left: 24, right: 24, top: 22, bottom: 22 })
      .backgroundColor(C_SURFACE)
      .borderRadius(22)
      .border({ width: 1, color: C_BORDER_SOFT })
      .shadow({ radius: 48, color: C_SHADOW_FLOAT, offsetY: 18 })
      .onClick(() => {
      })
    }
    .width('100%')
    .height('100%')
  }
}
