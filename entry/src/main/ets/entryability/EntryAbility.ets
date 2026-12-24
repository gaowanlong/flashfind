import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { AppearanceService } from '../services/AppearanceService';

const DOMAIN: number = 0xF1F1;
const TAG: string = 'FlashFind';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onCreate');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load content: %{public}s', JSON.stringify(err));
        return;
      }
      try {
        // 外观偏好必须在窗口创建且页面加载完成后设置才会生效
        const mode: number = AppearanceService.load(this.context);
        AppearanceService.apply(this.context, mode);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'apply appearance skipped: %{public}s', JSON.stringify(error));
      }
      try {
        const mainWindow = windowStage.getMainWindowSync();
        mainWindow.setWindowLimits({ minWidth: 1024, minHeight: 640 });
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'setWindowLimits skipped: %{public}s', JSON.stringify(error));
      }
    });
  }
}
