import { SectionHeader } from './SectionHeader';
import {
  APPEARANCE_DARK,
  APPEARANCE_LIGHT,
  APPEARANCE_SYSTEM
} from '../../services/AppearanceService';
import {
  C_ACCENT,
  C_ACCENT_BORDER,
  C_ACCENT_SOFT,
  C_BORDER,
  C_SURFACE,
  C_TEXT_2
} from '../../common/Theme';

/**
 * 索引设置 →「外观」分区（P1-1 从 SettingsPanel 拆出）
 * 跟随系统 / 浅色 / 深色三选一，当前模式高亮显示。
 */
@Component
export struct AppearanceSection {
  @Prop appearance: number = APPEARANCE_SYSTEM;
  onAppearanceChange: (mode: number) => void = () => {
  };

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

  build() {
    Column() {
      SectionHeader({
        title: '外观',
        sub: '深色模式可跟随系统自动切换，也可以在这里固定为浅色或深色。'
      })
      Row() {
        this.AppearanceChip(APPEARANCE_SYSTEM, '跟随系统')
        this.AppearanceChip(APPEARANCE_LIGHT, '浅色')
        this.AppearanceChip(APPEARANCE_DARK, '深色')
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
  }
}
