/**
 * 统一轻量日志（P1-8 可观测性）
 * ------------------------------------------------------------------
 * - 固定 domain / tag，可用 `hdc shell hilog | grep FlashFind` 过滤；
 * - 只记录场景、错误码、rootId 与路径标识（core/FileClassifier 的 pathTag，稳定哈希前 8 位），
 *   不记录完整路径、文件名或文件内容，避免日志成为敏感元数据的第二份留存；
 * - 所有日志调用自身吞掉异常：日志失败绝不影响主流程；
 * - 预期内的失败（如目录列举遇到权限问题已登记异常）用 logWarn，未预期异常用 logError。
 *
 * 不在 core/ 中使用：core 保持纯逻辑、可被 Node 单测直接执行（无系统 Kit 依赖）。
 */
import { hilog } from '@kit.PerformanceAnalysisKit';

/** 固定日志域（项目自定义） */
export const LOG_DOMAIN: number = 0xF1A5;
/** 固定日志标签 */
export const LOG_TAG: string = 'FlashFind';

function line(scene: string, detail: string): string {
  return '[' + scene + '] ' + detail;
}

export function logInfo(scene: string, detail: string): void {
  try {
    hilog.info(LOG_DOMAIN, LOG_TAG, '%{public}s', line(scene, detail));
  } catch (error) {
    // 日志失败不影响主流程
  }
}

export function logWarn(scene: string, detail: string): void {
  try {
    hilog.warn(LOG_DOMAIN, LOG_TAG, '%{public}s', line(scene, detail));
  } catch (error) {
    // 日志失败不影响主流程
  }
}

export function logError(scene: string, detail: string): void {
  try {
    hilog.error(LOG_DOMAIN, LOG_TAG, '%{public}s', line(scene, detail));
  } catch (error) {
    // 日志失败不影响主流程
  }
}
