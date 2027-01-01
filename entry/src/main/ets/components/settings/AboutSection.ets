import { bundleManager } from '@kit.AbilityKit';
import { SectionHeader } from './SectionHeader';
import {
  APP_AUTHOR,
  APP_AUTHOR_FULL,
  APP_COPYRIGHT_YEAR,
  APP_LICENSE_NAME,
  APP_LICENSE_TEXT,
  APP_NAME,
  APP_TAGLINE,
  APP_VERSION_FALLBACK
} from '../../common/AppInfo';
import {
  C_ACCENT,
  C_ACCENT_GRAD_END,
  C_ACCENT_GRAD_START,
  C_ACCENT_SOFT,
  C_BORDER_SOFT,
  C_ON_ACCENT,
  C_SHADOW_ACCENT,
  C_SURFACE_2,
  C_SURFACE_3,
  C_TEXT,
  C_TEXT_2,
  C_TEXT_3
} from '../../common/Theme';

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
 * 索引设置 →「关于」分区（P1-1 从 SettingsPanel 拆出）
 * 展示应用名、版本号、作者、版权与开源协议（可展开全文）。
 */
@Component
export struct AboutSection {
  @State appVersion: string = APP_VERSION_FALLBACK;
  @State licenseOpen: boolean = false;

  aboutToAppear(): void {
    this.appVersion = resolveAppVersion();
  }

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

  build() {
    Column() {
      SectionHeader({
        title: '关于',
        sub: '版本号来自应用包信息，作者、版权与许可信息随软件一同分发。'
      })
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
    .width('100%')
  }
}
