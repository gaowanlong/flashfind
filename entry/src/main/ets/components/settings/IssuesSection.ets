import { IndexIssue, IssueCode } from '../../core/Models';
import { formatRelativeTime, friendlyPath } from '../../core/Formatters';
import { isIssueWarningCode, issueCodeLabel } from '../../core/FileErrors';
import {
  C_AMBER,
  C_AMBER_BG,
  C_BORDER_SOFT,
  C_FILL_2,
  C_GREEN,
  C_GREEN_BG,
  C_RED,
  C_RED_BG,
  C_RED_BORDER,
  C_SURFACE_2,
  C_TEXT,
  C_TEXT_2,
  C_TEXT_3,
  C_TEXT_4
} from '../../common/Theme';
import { STR_CLEAR_ALL } from '../../common/Strings';

/**
 * 索引设置 →「异常与提示」分区（P1-1 从 SettingsPanel 拆出）
 * 展示保存失败横幅、空状态或异常条目列表，支持一键全部清除。
 */
@Component
export struct IssuesSection {
  @Prop issues: IndexIssue[] = [];
  @Prop saveOk: boolean = true;
  @Prop saveMessage: string = '';
  @Prop nowMs: number = 0;
  onClearIssues: () => void = () => {
  };

  private issueFg(code: IssueCode): Resource {
    return isIssueWarningCode(code) ? C_AMBER : C_RED;
  }

  private issueBg(code: IssueCode): Resource {
    return isIssueWarningCode(code) ? C_AMBER_BG : C_RED_BG;
  }

  @Builder
  IssueItem(issue: IndexIssue) {
    Column() {
      Row() {
        Text(issueCodeLabel(issue.code))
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

  build() {
    Column() {
      Row() {
        Text('异常与提示')
          .fontSize(13.5)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_TEXT)
          .layoutWeight(1)
        if (this.issues.length > 0) {
          Text(STR_CLEAR_ALL)
            .fontSize(12)
            .fontColor(C_TEXT_2)
            .padding({ left: 8, right: 8, top: 5, bottom: 5 })
            .borderRadius(7)
            .backgroundColor(C_FILL_2)
            .focusable(true)
            .accessibilityLevel('yes')
            .accessibilityText('清除全部异常与提示')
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
    }
    .width('100%')
  }
}
