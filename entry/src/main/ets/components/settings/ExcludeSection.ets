import { SectionHeader } from './SectionHeader';
import {
  C_ACCENT,
  C_ACCENT_DISABLED,
  C_BORDER,
  C_FILL_1,
  C_ON_ACCENT,
  C_RED,
  C_RED_BG,
  C_RED_BORDER,
  C_SURFACE_3,
  C_TEXT,
  C_TEXT_2,
  C_TEXT_3,
  C_TEXT_4
} from '../../common/Theme';

/**
 * 索引设置 →「排除规则」分区（P1-1 从 SettingsPanel 拆出）
 * 输入新规则、展示已有规则标签，移除前需二次确认（移除后会全量重扫）。
 */
@Component
export struct ExcludeSection {
  @Prop excludes: string[] = [];
  onAddExclude: (rule: string) => boolean = () => false;
  onRemoveExclude: (rule: string) => void = () => {
  };
  @State newExclude: string = '';
  @State pendingRemoveRule: string = '';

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

  build() {
    Column() {
      SectionHeader({
        title: '排除规则',
        sub: '目录名（任意层级同名，忽略大小写）、绝对路径前缀，或含 / 的相对路径片段（如 build/output）。内置规则也可移除，移除后会全量重扫以重新收录。'
      })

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
    }
    .width('100%')
  }
}
