import {
  C_ACCENT,
  C_ACCENT_DARK,
  C_ACCENT_SOFT,
  C_BORDER,
  C_ON_ACCENT,
  C_SURFACE,
  C_SURFACE_3,
  C_TEXT,
  C_TEXT_2,
  C_TEXT_3,
  C_TEXT_4
} from '../common/Theme';
import { STR_ADD_FOLDER, STR_INDEX_SETTINGS, STR_REFRESH_INDEX } from '../common/Strings';
import { formatNumber } from '../core/Formatters';

export enum EmptyMode {
  NO_ROOT = 0,
  SCANNING = 1,
  EMPTY_INDEX = 2,
  NO_RESULT = 3
}

/**
 * 主区域空状态：未添加文件夹、首次扫描中、索引为空、搜索无结果。
 * 每种状态都给出明确的下一步操作，避免桌面端出现「空白死胡同」。
 */
@Component
export struct EmptyState {
  @Prop mode: EmptyMode = EmptyMode.NO_ROOT;
  @Prop query: string = '';
  @Prop rootName: string = '';
  @Prop filesSeen: number = 0;
  @Prop dirsVisited: number = 0;
  @Prop hasActiveFilter: boolean = false;
  onAddRoot: () => void = () => {
  };
  onRefresh: () => void = () => {
  };
  onClearAll: () => void = () => {
  };
  onOpenSettings: () => void = () => {
  };

  private title(): string {
    if (this.mode === EmptyMode.SCANNING) {
      return '正在建立索引…';
    }
    if (this.mode === EmptyMode.EMPTY_INDEX) {
      return '索引中还没有文件';
    }
    if (this.mode === EmptyMode.NO_RESULT) {
      const q: string = this.query.trim();
      if (q.length > 0) {
        const short: string = q.length > 26 ? q.substring(0, 26) + '…' : q;
        return '没有找到与「' + short + '」匹配的文件';
      }
      return '当前筛选条件下没有文件';
    }
    return '先添加要索引的文件夹';
  }

  private desc(): string {
    if (this.mode === EmptyMode.SCANNING) {
      const name: string = this.rootName.length > 0 ? '「' + this.rootName + '」' : '文件夹';
      return '正在读取' + name + '的目录结构，完成后结果会立即出现。';
    }
    if (this.mode === EmptyMode.EMPTY_INDEX) {
      return '已添加的索引位置尚未完成扫描，或其中没有可索引的内容。可以刷新索引，或检查排除规则是否过滤了目录。';
    }
    if (this.mode === EmptyMode.NO_RESULT) {
      return this.hasActiveFilter ?
        '可以尝试更短的关键词、切换为「路径」范围，或清除类型 / 时间 / 大小筛选。' :
        '可以尝试更短的关键词、检查是否开启了「路径」范围，或使用 kind:、ext:、size:、date: 语法精确查找。';
    }
    return '闪搜只在您通过系统选择器授权的文件夹内建立本地索引，全程离线；文件保留在原位置，支持搜索、打开与在结果中直接重命名。';
  }

  private icon(): Resource {
    if (this.mode === EmptyMode.NO_RESULT) {
      return $r('app.media.ic_search');
    }
    if (this.mode === EmptyMode.SCANNING) {
      return $r('app.media.ic_bolt');
    }
    if (this.mode === EmptyMode.EMPTY_INDEX) {
      return $r('app.media.ic_empty');
    }
    return $r('app.media.ic_folder');
  }

  @Builder
  PrimaryButton(label: string, action: () => void) {
    Text(label)
      .fontSize(13.5)
      .fontWeight(FontWeight.Medium)
      .fontColor(C_ON_ACCENT)
      .backgroundColor(C_ACCENT)
      .borderRadius(10)
      .padding({ left: 18, right: 18, top: 10, bottom: 10 })
      .focusable(true)
      .accessibilityLevel('yes')
      .accessibilityText(label)
      .onClick(() => {
        action();
      })
  }

  @Builder
  GhostButton(label: string, action: () => void) {
    Text(label)
      .fontSize(13.5)
      .fontWeight(FontWeight.Medium)
      .fontColor(C_TEXT_2)
      .backgroundColor(C_SURFACE)
      .border({ width: 1, color: C_BORDER })
      .borderRadius(10)
      .padding({ left: 16, right: 16, top: 10, bottom: 10 })
      .margin({ left: 10 })
      .focusable(true)
      .accessibilityLevel('yes')
      .accessibilityText(label)
      .onClick(() => {
        action();
      })
  }

  build() {
    Column() {
      Stack() {
        Image(this.icon())
          .width(28)
          .height(28)
          .fillColor(C_ACCENT)
      }
      .width(64)
      .height(64)
      .borderRadius(20)
      .backgroundColor(C_ACCENT_SOFT)

      Text(this.title())
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_TEXT)
        .textAlign(TextAlign.Center)
        .margin({ top: 18 })
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Text(this.desc())
        .fontSize(13)
        .fontColor(C_TEXT_3)
        .lineHeight(21)
        .textAlign(TextAlign.Center)
        .margin({ top: 8 })
        .constraintSize({ maxWidth: 430 })

      if (this.mode === EmptyMode.SCANNING) {
        Row() {
          LoadingProgress()
            .width(16)
            .height(16)
            .color(C_ACCENT)
          Text('已发现 ' + formatNumber(this.filesSeen) + ' 项 · 已检查 ' + formatNumber(this.dirsVisited) + ' 个目录')
            .fontSize(12.5)
            .fontColor(C_TEXT_2)
            .margin({ left: 8 })
        }
        .alignItems(VerticalAlign.Center)
        .padding({ left: 14, right: 16, top: 9, bottom: 9 })
        .backgroundColor(C_SURFACE)
        .borderRadius(10)
        .border({ width: 1, color: C_BORDER })
        .margin({ top: 18 })

        Text('索引建立期间界面仍可正常操作，完成后无需刷新即可搜索。')
          .fontSize(11.5)
          .fontColor(C_TEXT_4)
          .margin({ top: 12 })
      } else if (this.mode === EmptyMode.NO_ROOT) {
        Row() {
          this.PrimaryButton(STR_ADD_FOLDER, this.onAddRoot)
          this.GhostButton(STR_INDEX_SETTINGS, this.onOpenSettings)
        }
        .margin({ top: 22 })

        Text('支持桌面、文档、下载等任意系统文件夹；也可直接拖入常搜的项目目录')
          .fontSize(11.5)
          .fontColor(C_TEXT_4)
          .margin({ top: 14 })
      } else if (this.mode === EmptyMode.EMPTY_INDEX) {
        Row() {
          this.PrimaryButton(STR_REFRESH_INDEX, this.onRefresh)
          this.GhostButton('检查索引设置', this.onOpenSettings)
        }
        .margin({ top: 22 })
      } else {
        Row() {
          this.PrimaryButton('清空搜索与筛选', this.onClearAll)
          this.GhostButton(STR_INDEX_SETTINGS, this.onOpenSettings)
        }
        .margin({ top: 22 })

        Column() {
          Text('试试这些写法')
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_TEXT_4)
            .margin({ bottom: 8 })
            .width('100%')
          Text('kind:image size:>100mb   ·   ext:pdf,docx date:7d')
            .fontSize(11.5)
            .fontColor(C_ACCENT_DARK)
            .margin({ bottom: 5 })
            .width('100%')
          Text('path:项目/2026 报告   ·   -node_modules -draft')
            .fontSize(11.5)
            .fontColor(C_ACCENT_DARK)
            .width('100%')
        }
        .width(360)
        .padding({ left: 14, right: 14, top: 11, bottom: 11 })
        .backgroundColor(C_SURFACE_3)
        .borderRadius(11)
        .margin({ top: 20 })
        .alignItems(HorizontalAlign.Center)
      }
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 24, right: 24, bottom: 24 })
  }
}
