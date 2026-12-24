import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

/** 外观模式取值与 ConfigurationConstant.ColorMode 一致：-1 跟随系统 / 1 浅色 / 0 深色 */
export const APPEARANCE_SYSTEM: number = -1;
export const APPEARANCE_LIGHT: number = 1;
export const APPEARANCE_DARK: number = 0;

const STORE_NAME: string = 'flashfind_prefs';
const KEY_APPEARANCE: string = 'appearance';

/**
 * 外观（深浅色）设置
 * ------------------------------------------------------------------
 * 颜色本身由 resources/{base,dark}/element/color.json 提供，
 * 这里只负责三件事：
 *   1. 读取 / 保存用户偏好（Preferences，轻量键值，不写入索引快照）；
 *   2. 把偏好映射为系统 ColorMode（跟随系统 / 强制浅色 / 强制深色）；
 *   3. 调用 ApplicationContext.setColorMode 让资源限定词立即生效。
 */
export class AppearanceService {
  static load(context: common.Context): number {
    try {
      const store: preferences.Preferences = preferences.getPreferencesSync(context, { name: STORE_NAME });
      const raw: preferences.ValueType = store.getSync(KEY_APPEARANCE, APPEARANCE_SYSTEM);
      const mode: number = typeof raw === 'number' ? raw as number : APPEARANCE_SYSTEM;
      if (mode === APPEARANCE_LIGHT || mode === APPEARANCE_DARK) {
        return mode;
      }
      return APPEARANCE_SYSTEM;
    } catch (error) {
      return APPEARANCE_SYSTEM;
    }
  }

  static save(context: common.Context, mode: number): void {
    try {
      const store: preferences.Preferences = preferences.getPreferencesSync(context, { name: STORE_NAME });
      store.putSync(KEY_APPEARANCE, mode);
      store.flush();
    } catch (error) {
      // 偏好写入失败不阻断界面切换，下次启动回退为跟随系统
    }
  }

  static toColorMode(mode: number): ConfigurationConstant.ColorMode {
    if (mode === APPEARANCE_LIGHT) {
      return ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    }
    if (mode === APPEARANCE_DARK) {
      return ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    }
    return ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
  }

  static apply(context: common.Context, mode: number): void {
    try {
      context.getApplicationContext().setColorMode(AppearanceService.toColorMode(mode));
    } catch (error) {
      // 窗口尚未创建完成时忽略，由 EntryAbility 在页面加载后兜底应用
    }
  }

  static label(mode: number): string {
    if (mode === APPEARANCE_LIGHT) {
      return '浅色';
    }
    if (mode === APPEARANCE_DARK) {
      return '深色';
    }
    return '跟随系统';
  }
}
