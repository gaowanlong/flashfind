/**
 * AI 摘要偏好持久化（AiPrefsPort → @kit.ArkData preferences）
 * ------------------------------------------------------------------
 * 文件名 flashfind-ai-prefs；只存一个 JSON 字符串键（AI_PREFS_KEY），
 * 编解码统一走 services/AiSummaryPrefs.ets 的 serializePrefs / parsePrefs（容错回落默认值）。
 * 读取失败（无文件 / 内容损坏）返回默认偏好，不阻断启动。
 */
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import {
  AI_PREFS_FILE,
  AiPrefsPort,
  AiSummaryPrefs,
  parsePrefs,
  serializePrefs
} from './AiSummaryPrefs';
import { logWarn } from '../common/Log';

export const AI_PREFS_KEY: string = 'prefs';

export class PreferencesAiPrefsStore implements AiPrefsPort {
  private context: common.Context;
  private pref: preferences.Preferences | null = null;

  constructor(context: common.Context) {
    this.context = context;
  }

  private ensurePref(): preferences.Preferences {
    if (this.pref === null) {
      const options: preferences.Options = { name: AI_PREFS_FILE };
      this.pref = preferences.getPreferencesSync(this.context, options);
    }
    return this.pref;
  }

  async load(): Promise<AiSummaryPrefs> {
    try {
      const pref: preferences.Preferences = this.ensurePref();
      const raw: preferences.ValueType = pref.getSync(AI_PREFS_KEY, '');
      if (typeof raw !== 'string' || raw.length === 0) {
        return new AiSummaryPrefs();
      }
      return parsePrefs(raw);
    } catch (err) {
      logWarn('ai-prefs', '读取 AI 偏好失败，回落默认值');
      return new AiSummaryPrefs();
    }
  }

  async save(prefs: AiSummaryPrefs): Promise<void> {
    try {
      const pref: preferences.Preferences = this.ensurePref();
      pref.putSync(AI_PREFS_KEY, serializePrefs(prefs));
      await pref.flush();
    } catch (err) {
      logWarn('ai-prefs', '写入 AI 偏好失败');
    }
  }
}
